#!/usr/bin/env python3
"""Where idle creatures may walk (issue 1291): checked against the client's own floors, walls, props and water.

usage: python -I tools/idle_wander/generate.py --index ClientData.index [--world N ...] [--part FILE] [--merge FILE ...]
           [--prune] [--add] [--check]

choose.py says which captured units wander and how far. For each this tool looks at the client's collision geometry
(tools/placement_check/geometry.py) round the unit's captured spot, its home, and writes `idle_wander.json`:

  * `points`: up to POINTS places within its circle, spread evenly over it;
  * `legs`: straight walks between two of those places, or home (0) and one of them. The unit's whole body clears every
    wall and prop on the way, no step is higher than STEP or slope steeper than SLOPE, and the ground is never under more
    than WADE of water. A leg lists the heights it bends at. Every place has a leg from home, so the way back is always known.

A walk also keeps clear of the units that stand (around.py), no two walkers share a place, and one that starts fights keeps
its distance from the people players come to. A unit choose.py picks stands all the same when its home is not on the ground, is
on top of a prop, lies in water, or has no place to go to; `stands.json` beside this file lists each with the reason.

The server walks only these legs; nothing is looked up while it runs.

Heavy: about 1 GB and more than an hour for all worlds. `--part` writes the units of the given worlds to a file of its own,
`--merge` puts such files together. `--prune` needs no geometry: after a change that makes fewer units walk (a stricter rule, a
unit that a script now names or that is gone) it takes those out of both files, and the walks that lead through them where they
now stand, through a designed unit that is new, or (of those that start fights) too near to a new one players come to. When the units left in a camp are picked anew because of it, `--check`
says so and `--add` looks at the new ones. `--check` needs no geometry: every unit choose.py picks now is in one of
the two files, with the kind and circle it has now, and no other; else it exits 1. `--add` looks only at units choose.py
picks now that are in neither file and keeps every row that is there: the new walkers keep off the old rows' places, and
the old walks are settled against the new stands. In place of a picked unit without a way to go the nearest of its camp is
asked (choose.py, `neighbors`), so it looks in rounds until nobody is left to ask: run it after a full run too. It needs `--index` like the full run and is refused with `--world`,
`--part`, `--merge` or `--prune`.
"""

import argparse
import collections
import json
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
for d in (HERE, os.path.join(ROOT, 'tools', 'placement_check'), os.path.join(ROOT, 'tools', 'terrain')):
    sys.path.insert(0, d)
import around  # noqa: E402
import captured  # noqa: E402
import choose  # noqa: E402

OUT = os.path.join(captured.DATA, 'idle_wander.json')
STANDS = choose.STANDS
TILE = 128.0
MARGIN = 16.0
NEAR = 4.0           # how far beyond its circle a unit's ground must be known
TRIED, POINTS = 16, 6
NO_WAY, NOWHERE = choose.NO_WAY, choose.NOWHERE
DOOR = re.compile('door|gate|airlock|hatch|forcefield')      # a prop of several shapes with such a name opens and shuts
NEAREST = 2.5        # a place nearer home than this is no walk
STEP, SLOPE, HEIGHT = 0.5, 40.0, 1.8
CLIMB = 4.0          # the most a place may lie above or below home
WADE = 0.3
DEEPEST = 1.2        # one captured standing in the water wades, no deeper than there, and never deeper than this or its body's radius
SHALLOW = 1.5        # in water no deeper than this one that can walk belongs on the bed, not over it
SWUM = 1.0           # one that is so deep at home and at all its places is in the client's Swim mode there (`ServerEntityCreate.walk_mode/2`)
AFLOAT = 1.0         # who swims higher than this over the bed keeps its level; nearer to it, its height over the bed
UNDER = 0.5          # and stays so much below the surface, or as much as at home if that is less
UNDER_SEA = 2.0      # the same in the sea, where nothing was captured higher
DOWN, DOWN_SEA = 25, 60      # how far below the units of an area its shapes are read: the bed of the sea lies deep
OFF_FLOOR = (-0.6, 1.0)      # how far from its floor a unit that stands on it was captured
LOWERED = 2.0        # over terrain up to so far: the client draws a unit in Walk mode on the terrain it is so much above
SUNK = 0.5           # so far over the terrain may a walk on the ground go: over a curb or a step, for the client draws it on the terrain
NARROW = 0.4         # one captured touching a wall may keep as near to it on its way, down to this
FLIGHT = 7.0         # a flyer (choose.FLYER) hangs in the air up to so high over the floor it is checked above
LOW = 2.5            # and comes down to so much over it on its flights, for a player on the ground to reach it
ON_PROP = 0.3        # one that walks on a prop was captured so far from its floor at most: the client draws it at the height it is sent at
REACH = 3.5          # a melee player on the terrain reaches one that hovers so high over it
BEND = 0.15
GOLDEN = math.pi * (3 - math.sqrt(5))
COMMENT = ('Where idle creatures may walk (BezgelorData.IdleWander, issue 1291): generated by tools/idle_wander/generate.py. '
           'Units by world: [creature, home x, y, z, kind, evidence, circle in m, '
           '[x, y, z of each place, cm from home], [[from, to, [x, y, z of each bend, cm from home]]]]; place 0 is home. '
           'The sixth value is \'name\', \'race\' or \'ours\': \'name\' and \'race\' say whose figures the kind has, '
           'and \'ours\' has no evidence, or against it: we chose it. A 1 behind the legs: it walks on a prop of the map, at the heights given. A 2: so do its ways in deep water, and it swims. A kind with `post` paces at a post, one with `fly` flies, one with `quick` rests shortly and goes fast, one with `restless` hardly rests (all four our choice). `kinds`: the share of a kind that was seen at home on archived '
           'pages (kinds.json), and of how many units; a kind with `stood` had that share at home, only a part of its units '
           'walks (choose.py), and `home` is the median of the kinds that moved. `speeds`: how fast the creatures walk (m/s) '
           'whose row in the client names no model; worked out from the look of each by tools/idle_wander (captured.py, `looks`).')


class Water:
    """The water surfaces of one world's map files."""

    def __init__(self, geo, world):
        self.geo, self.tiles, self.cells = geo, geo.maps.tiles(world), collections.OrderedDict()

    def _tile(self, key):
        from extract_terrain import parse_area
        if key not in self.cells:
            while len(self.cells) >= 6:
                self.cells.popitem(last=False)
            found, sea, path = {}, set(), self.tiles.get(key)
            if path:
                parse_area(self.geo._asset(path), None, found, sea)
            self.cells[key] = {
                i: [tuple(vs[t] for t in ts[k:k + 3]) for k in range(0, len(ts), 3)] for i, (vs, ts) in found.items()}, sea
        return self.cells[key]

    def _cell(self, x, z):
        """(the water surfaces of the cell, does it lie in the sea) at a point."""
        tx, tz = x + 64 * 512, z + 64 * 512
        cells, sea = self._tile((int(tx // 512), int(tz // 512)))
        i = int(tz % 512 // 32) * 16 + int(tx % 512 // 32)
        return cells.get(i, ()), i in sea

    def depth(self, x, y, z):
        """Metres of water over the point (0: none)."""
        top = y
        for a, b, c in self._cell(x, z)[0]:
            d = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2])
            if abs(d) < 1e-9:
                continue
            u = ((b[2] - c[2]) * (x - c[0]) + (c[0] - b[0]) * (z - c[2])) / d
            v = ((c[2] - a[2]) * (x - c[0]) + (a[0] - c[0]) * (z - c[2])) / d
            if u >= -1e-6 and v >= -1e-6 and u + v <= 1 + 1e-6:
                top = max(top, u * a[1] + v * b[1] + (1 - u - v) * c[1])
        return top - y


class Sea(Water):
    """The same with the sea, which is in no file: the client has it in its code, at one height for every map (README.md, "The sea").
    Only the sea creatures (`choose.FISH`) are asked with it."""

    def depth(self, x, y, z):
        from extract_terrain import SEA_LEVEL
        return max(super().depth(x, y, z), SEA_LEVEL - y if self._cell(x, z)[1] else 0.0)


def bends(path, most=BEND):
    """The points of a walk on a straight line that its height needs to be off by `most` at the most, both ends left out."""
    def split(i, j):
        if j - i < 2:
            return []
        far, at = 0, None
        for k in range(i + 1, j):
            t = (k - i) / (j - i)
            off = abs(path[k][1] - path[i][1] - t * (path[j][1] - path[i][1]))
            if off > far:
                far, at = off, k
        return [] if far <= most else split(i, at) + [at] + split(at, j)
    return [path[k] for k in split(0, len(path) - 1)]


class Walks:
    """The walks round one unit in a scene. `lift`: how high over its floor one that flies is at home (0 for all others). Its places are
    LOW over the floor, or as high as home if that is less. The way is looked for on the floor, for a body that reaches over its head.
    One captured with its body in a wall or a prop gets away from it: past that one it goes as near as it stands to it at home, no nearer."""
    BEND = BEND

    def __init__(self, scene, water, home, radius, width, height, seed, unit, others, hostile, lift=0.0, wade=WADE):
        from walk import Body
        self.lift, self.wade = lift, wade
        self.scene, self.water, self.home, self.radius, self.seed = scene, water, home, radius, seed
        self.unit, self.others, self.hostile, self.width = unit, others, hostile, width
        self.body = Body(radius=width, step=STEP, height=height, slope=SLOPE)
        self.beside(radius)

    def beside(self, radius):
        """What its body touches at home: `whole` is its body for all the rest (`apart`), `body` one narrow enough for what it touches."""
        import numpy as np
        from dataclasses import replace
        x, _, z = self.home
        reach, low, high = radius + 2 * self.width + 1, self.scene.low, self.scene.high
        self.near = np.flatnonzero((low[:, 0] <= x + reach) & (high[:, 0] >= x - reach) & (low[:, 2] <= z + reach) & (high[:, 2] >= z - reach))
        self.whole, self.apart, touched, at = self.body, None, set(), np.array([self.home], dtype=float)
        left = self.near
        while hit := self.scene._obstruction(at, left, self.whole):
            touched.add(hit[1])
            left = left[self.scene.ids[left] != hit[1]]
        if touched:
            self.apart = left
            while self.body.radius > NARROW and self.scene._obstruction(at, self.near, self.body):
                self.body = replace(self.body, radius=max(self.body.radius - 0.1, NARROW))

    def clear(self, path):
        """Does its whole body get by what it didn't touch at home?"""
        import numpy as np
        return self.apart is None or not self.scene._obstruction(np.array(path, dtype=float), self.apart, self.whole)

    def leg(self, a, b):
        """The walk from a to b ([x, y, z] on the floor), or None."""
        result, path = self.scene.project([(a[0], a[2]), (b[0], b[2])], start_y=a[1], body=self.body)
        if result.status != 'clear' or abs(path[-1][1] - self.home[1]) > CLIMB or not self.clear(path):
            return None
        if any(self.water.depth(*p) > self.wade for p in (*path[::5], path[-1])) or self.sinks(path):
            return None
        way, home = self.flown(path), (self.home[0], self.home[1] + self.lift, self.home[2])
        if not self.others.free(home, way, self.width) or self.hostile and not self.others.quiet(home, way):
            return None
        return path

    def sinks(self, path):
        """Does it go over a rock, a stair or a floor so high that the client draws it in there, on the terrain below it?"""
        import numpy as np
        if self.lift:
            return False
        for p, column in zip(path, self.scene._support(np.array([(p[0], p[2]) for p in path], dtype=float), self.near, self.body)):
            land = [h for h, source, _ in column if source == 0 and h <= p[1] + 0.05]
            if land and p[1] - max(land) > SUNK:
                return True
        return False

    def flown(self, path):
        """The way as the unit goes it: over the floor for one that flies, down from its height at home to that of its places."""
        if not self.lift:
            return path
        low = min(self.lift, LOW)
        first = self.lift if math.hypot(path[0][0] - self.home[0], path[0][2] - self.home[2]) < 0.1 else low
        return [(p[0], p[1] + first + (low - first) * i / max(len(path) - 1, 1), p[2]) for i, p in enumerate(path)]

    def all(self):
        x, y, z = self.home
        places, legs = [], []
        for i in range(TRIED):
            if len(places) == POINTS:
                break
            # The circle's edge first, then evenly over its area (the bits of i mirrored: 1/2, 1/4, 3/4, ...).
            r = max(self.radius * math.sqrt(1 - 0.85 * int(format(i, '04b')[::-1], 2) / 16), NEAREST)
            t = self.seed + i * GOLDEN
            path = self.leg(self.home, (x + r * math.sin(t), y, z + r * math.cos(t)))
            if path and all(math.dist(path[-1], p) >= NEAREST for p in places) and \
                    self.others.own(self.unit, self.flown(path)[-1], self.width):
                places.append(path[-1])
                self.others.take(self.unit, self.flown(path)[-1], self.width)
                legs.append((0, len(places), bends(self.flown(path), self.BEND)))
        order = sorted(range(len(places)), key=lambda i: math.atan2(places[i][0] - x, places[i][2] - z))
        for i, j in zip(order, order[1:] + order[:1]):
            if i != j and (j + 1, i + 1) not in {leg[:2] for leg in legs}:
                path = self.leg(places[i], places[j])
                # (the walk ends on the same floor the place is on)
                if path and abs(path[-1][1] - places[j][1]) < 0.1:
                    legs.append((i + 1, j + 1, bends(self.flown(path), self.BEND)))
        low = min(self.lift, LOW)
        return [(p[0], p[1] + low, p[2]) if low else p for p in places], legs


class Raised(Walks):
    """The walks of a unit that stands on a prop of the map (a rock, a deck, a platform) or on a house's floor
    over the terrain: as on the ground, and every place is on one too. The way between them may cross the ground. Nothing sets
    it on its floor in the client, so its height follows it closely."""
    BEND = 0.05

    def sinks(self, path):
        return False

    def leg(self, a, b):
        path = super().leg(a, b)
        return path if path and self.on_prop(path[-1]) else None

    def on_prop(self, p):
        import numpy as np
        near = self.scene._near((*np.floor(np.array([p[0], p[2]]) / 4).astype(int), self.body.radius))
        return any(source != 0 and abs(h - p[1]) < 0.05
                   for h, source, _ in self.scene._support(np.array([[p[0], p[2]]], dtype=float), near, self.body)[0])


class Open(Walks):
    """The ways of a unit that hovers, by the client's row: through the air, `lift` over the ground or the water below it, which may
    be as steep and as rough as it likes. One that starts fights comes down to LOW over it at its places, within a player's reach.
    A crag or a tree is ground too, so its places also lie at most REACH over the terrain; so do those of one that hung in reach at home."""
    SAMPLE, SMOOTH, UP, STEEP = 0.25, 4, 1.0, 1.0

    def __init__(self, scene, water, home, radius, width, height, seed, unit, others, hostile):
        import numpy as np
        super().__init__(scene, water, home, radius, width, height, seed, unit, others, hostile)
        from walk import Body
        self.at = {}
        self.body = Body(radius=width, slope=89.0)
        self.ground = self.below([(home[0], home[2])], home[1] + 0.6 - self.UP)
        self.high = self.ground and home[1] - self.ground[0]
        self.reach = self.ground and self.most(self.over(home))
        # (one that hangs close over the ground glides over what a walker steps over)
        self.body = Body(radius=width, step=STEP if (self.high or 0) < STEP else 0.05, height=height, slope=89.0)
        self.beside(radius)

    def over(self, p):
        """How high a point is over the terrain, or the water on it; None where there is no terrain below it, as in a cave."""
        import numpy as np
        column, = self.scene._support(np.array([(p[0], p[2])], dtype=float), self.near, self.body)
        land = [h for h, source, _ in column if source == 0 and h <= p[1] + self.UP]
        return p[1] - max(land) - self.water.depth(p[0], max(land), p[2]) if land else None

    def most(self, home):
        """How high over the terrain its places may lie (None: as high as they come), for one that is `home` over it at home."""
        if home is None:
            return None
        # (one that hangs low over a deck or a rock is met by who stands on that)
        deck = home - self.high > OFF_FLOOR[1] and self.high <= REACH
        return REACH if home <= REACH or self.hostile and not deck else None

    def below(self, line, ground):
        """What a unit is above at each point of a line that starts over `ground`: the highest floor it needn't climb to, or water."""
        import numpy as np
        out = []
        for (x, z), column in zip(line, self.scene._support(np.array(line, dtype=float), self.near, self.body)):
            floors = [h for h, _, _ in column if h <= ground + self.UP]
            if not floors:
                return None
            ground = max(floors)
            out.append(ground + self.water.depth(x, ground, z))
        return out

    def leg(self, a, b):
        import numpy as np
        far = math.hypot(b[0] - a[0], b[2] - a[2])
        n = max(math.ceil(far / self.SAMPLE), 2)
        line = [(a[0] + (b[0] - a[0]) * i / n, a[2] + (b[2] - a[2]) * i / n) for i in range(n + 1)]
        ends = [self.high if p is self.home else self.low for p in (a, b)]
        ground = self.below(line, a[1] - ends[0])
        if not ground:
            return None
        # Evenly over the bumps, never nearer to them than its own height: the mean of what is highest around.
        k = self.SMOOTH
        top = [max(ground[max(i - k, 0):i + k + 1]) for i in range(n + 1)]
        top = [sum(top[max(i - k, 0):i + k + 1]) / len(top[max(i - k, 0):i + k + 1]) for i in range(n + 1)]
        ys = [top[i] + ends[0] + (self.low - ends[0]) * i / n for i in range(n + 1)]
        # It starts where it is, and ends at the place as that was found.
        end = self.at.get((b[0], b[2]), ys[-1])
        if abs(end - ys[-1]) > 0.5 or abs(end - self.home[1]) > CLIMB + self.high - self.low:
            return None
        if self.reach and b is not self.home and (self.over((b[0], end, b[2])) or 0) > self.reach:
            return None
        start, last = a[1] - ys[0], end - ys[-1]
        ys = [y + start * max(1 - i / k, 0) + last * max(1 - (n - i) / k, 0) for i, y in enumerate(ys)]
        if any(abs(q - p) > self.STEEP * far / n + 0.05 for p, q in zip(ys, ys[1:])):
            return None
        path = [[x, y, z] for (x, z), y in zip(line, ys)]
        if self.scene._obstruction(np.array(path), self.near, self.body) or not self.clear(path):
            return None
        if not self.others.free(self.home, path, self.width) or self.hostile and not self.others.quiet(self.home, path):
            return None
        self.at.setdefault((b[0], b[2]), end)
        return path

    @property
    def low(self):
        return min(self.high, LOW) if self.hostile else self.high


class Swim(Open):
    """The ways of one that swims, in the water: level, clear of the bed, or over the bed at its own height when it is captured near it."""

    def __init__(self, scene, water, home, radius, width, height, seed, unit, others, hostile, under=UNDER):
        super().__init__(scene, water, home, radius, width, height, seed, unit, others, hostile)
        if self.ground:
            self.margin = min(self.surface(home[0], self.ground[0], home[2]) - home[1], under)

    def surface(self, x, bed, z):
        return bed + self.water.depth(x, bed, z)

    def below(self, line, ground):
        import numpy as np
        beds = []
        for column in self.scene._support(np.array(line, dtype=float), self.near, self.body):
            floors = [h for h, _, _ in column if h <= (beds[-1] if beds else ground) + max(self.UP, getattr(self, 'high', 0) or 0)]
            if not floors:
                return None
            beds.append(max(floors))
        high = getattr(self, 'high', None)
        if high is None or high <= AFLOAT:
            return beds
        level = self.home[1] - high
        return None if any(bed > self.home[1] - UNDER for bed in beds) else [level] * len(beds)

    def leg(self, a, b):
        path = super().leg(a, b)
        if not path:
            return None
        beds = [self.home[1] - self.high - 0.5] * len(path)
        if any(self.surface(p[0], min(bed, p[1]), p[2]) - p[1] < self.margin - 0.05 for p, bed in zip(path, beds)):
            return None
        return path

    @property
    def low(self):
        return self.high


def floor_at(patch, p):
    from geometry import look
    seen = look(patch, p)
    return seen['floor'], seen['floor_source'], seen['inside']


def under_terrain(scene, near, p, width):
    """Is there terrain over the floor at `p` (a cave's)? If not, the client takes a unit in Walk mode down from it by up to 2 m, however
    deep the terrain lies: also deeper than the scene shows."""
    import numpy as np
    from walk import Body
    column, = scene._support(np.array([(p[0], p[2])], dtype=float), np.flatnonzero(near), Body(radius=width, slope=89.0))
    return any(source == 0 and h >= p[1] for h, source, _ in column)


def headroom(body):
    """The height a unit's way needs, by its whole body, also where the way itself is narrow (`Rules.width`)."""
    return max(HEIGHT, 2 * body)


def unit_walks(scene, names, water, unit, radius, width, height, others, hostile, flies=False, hovers=False, swims=False, fish=False):
    """((places, legs) or (places, legs, 1) or None, why it stands). One that `flies` comes down from its height at home to that of its places (`Walks.flown`).
    One that `hovers` goes through the air (`Open`) when it was captured there, or over a prop or water; the client draws it at the height it
    is sent at, any other one it draws on the terrain."""
    import numpy as np
    from geometry import Patch
    x, y, z = unit['position']
    near = ((scene.low[:, 0] <= x + 4) & (scene.high[:, 0] >= x - 4) & (scene.low[:, 2] <= z + 4) & (scene.high[:, 2] >= z - 4))
    if not np.any(near):
        return None, 'no floor'
    floor, source, inside = floor_at(Patch(scene.faces[near], scene.ids[near], names), (x, y, z))
    seed = (x * 12.9898 + z * 78.233) % (2 * math.pi)
    if hovers and (floor is None or y - floor > OFF_FLOOR[1] or source > 0 or water.depth(x, floor, z) > WADE) and not inside:
        ways = Open(scene, water, (x, y, z), radius, width, height, seed, unit, others, hostile)
        if not ways.ground:
            return None, 'no floor'
        if ways.high < OFF_FLOOR[0]:
            return None, 'in the water'
        places, legs = ways.all()
        return written((x, y, z), places, legs)
    depth = water.depth(x, floor, z) if floor is not None else 0.0
    if fish and (floor is None or inside):
        return None, 'inside a prop' if inside else 'no floor'
    if fish and depth <= WADE:
        return None, 'its water is not on the map'
    if swims and depth > WADE and not inside:
        ways = Swim(scene, water, (x, y, z), radius, width, height, seed, unit, others, hostile, UNDER_SEA if fish else UNDER)
        if not ways.ground or not OFF_FLOOR[0] <= ways.high:
            return None, 'not on the ground'
        if not fish and ON_PROP < ways.high <= AFLOAT and depth < SHALLOW:
            return None, 'over the bed of shallow water'
        places, legs = ways.all()
        return written((x, y, z), places, legs, 2 if deep(water, [(x, y, z), *places]) else 1)
    if floor is None or not OFF_FLOOR[0] <= y - floor <= (FLIGHT if flies else LOWERED if source == 0 else OFF_FLOOR[1]):
        return None, 'not on the ground'
    if inside:
        return None, 'inside a prop'
    if depth > (WADE if flies else max(WADE, min(width, DEEPEST))):
        return None, 'in the water'
    wade = max(WADE, depth + 0.05)
    # (the floor of a building is no terrain either)
    if source > 0 or source < 0 and not flies and not under_terrain(scene, near, (x, floor, z), width):
        if flies:
            return None, 'on a prop'
        if abs(y - floor) > ON_PROP:
            return None, 'not on the ground'
        places, legs = Raised(scene, water, (x, floor, z), radius, width, height, seed, unit, others, hostile, wade=wade).all()
        return written((x, y, z), places, legs, 1)
    lift = max(y - floor, 0.0) if flies else 0.0
    places, legs = Walks(scene, water, (x, floor, z), radius, width, height + lift, seed, unit, others, hostile, lift, wade).all()
    return written((x, floor + lift, z), places, legs)


def deep(water, points):
    """Is each of these so far under water that whoever goes there swims?"""
    return all(water.depth(*p) >= SWUM for p in points)


def written(home, places, legs, mark=0):
    """The places and legs in cm from home, as the file has them, and behind them a 1 for walks on a prop or a 2 for ways in deep water."""
    if not places:
        return None, NO_WAY

    def rel(p):
        return [round((p[k] - home[k]) * 100) for k in range(3)]
    return ([v for p in places for v in rel(p)], [[a, b, [v for p in ps for v in rel(p)]] for a, b, ps in legs], *([mark] if mark else [])), None


def way(row, leg):
    """The points of a written leg, a quarter of a metre apart at most."""
    x, y, z, places = *row[1:4], [0, 0, 0] + row[7]
    a, b, between = leg
    line = [[x + v[0] / 100, y + v[1] / 100, z + v[2] / 100]
            for v in (places[3 * a:3 * a + 3], *(between[k:k + 3] for k in range(0, len(between), 3)), places[3 * b:3 * b + 3])]
    out = [line[0]]
    for p, q in zip(line, line[1:]):
        n = max(1, math.ceil(math.dist(p, q) * 4))
        out += [[p[k] + (q[k] - p[k]) * i / n for k in range(3)] for i in range(1, n + 1)]
    return out


def clear(row, others, body, hostile=False):
    """A row without the legs that a standing unit is in the way of, or, when it starts fights, that come too near to the people
    players come to; None when no place is left."""
    legs = [leg for leg in row[8] if others.free(row[1:4], way(row, leg), body) and
            (not hostile or others.quiet(row[1:4], way(row, leg)))]
    kept = [0] + sorted({b for a, b, _ in legs if a == 0})
    if len(kept) == 1:
        return None
    number = {old: new for new, old in enumerate(kept)}
    return row[:7] + [[v for i in kept[1:] for v in row[7][3 * i - 3:3 * i]],
                      [[number[a], number[b], between] for a, b, between in legs if a in number and b in number]] + row[9:]


def settle(rows, stands, others, rules):
    """Units that stand are in the way of walks found before: drop those legs, until nothing changes. Every walk is looked at
    once, also when nobody turned out to stand: a designed unit may be new there, also one players come to, whom those that start
    fights keep away from. Who stands is in the way with its whole body, who walks needs the width of its way."""
    new = stands
    while True:
        for r in new:
            others.stands({'position': r[1:4]}, rules.body({'creature': r[0]}))
        kept, new = [], []
        for row in rows:
            hostile = rules.hostile({'creature': row[0], 'faction': others.factions.get(tuple(row[:4]), 0)})
            left = clear(row, others, rules.width({'creature': row[0]}), hostile)
            if left:
                kept.append(left)
            else:
                new.append([*row[:4], 'a standing unit is in the way'])
        rows, stands = kept, stands + new
        if not new:
            return rows, stands


def claim(rows, others, body):
    """Every place of the rows that are there is taken, so that no new walker gets one."""
    for w, rs in rows.items():
        world = int(w)
        if world not in others:
            continue
        for r in rs:
            who = {'world': world, 'creature': r[0], 'position': r[1:4]}
            x, y, z = r[1:4]
            reach = body(r)
            for i in range(0, len(r[7]), 3):
                p = (x + r[7][i] / 100, y + r[7][i + 1] / 100, z + r[7][i + 2] / 100)
                others[world].take(who, p, reach)


def fresh(units, rows, stands):
    """The chosen units that are in neither file."""
    there = {(int(w), *r[:4]) for w, rs in (*rows.items(), *stands.items()) for r in rs}
    return [u for u in units if around.key(u) not in there]


def unasked(rules, units, stands):
    """The keys of those that have no way to go in the circle of their kind and are to have one close by (`choose.CLOSE`) now."""
    none = {(int(w), *r[:4]) for w, rs in stands.items() for r in rs if r[4] == NO_WAY}
    return {around.key(u) for u in units if around.key(u) in none and rules.kind(u)[0] == choose.CLOSE}


def without(stands, keys):
    return {w: [r for r in rs if (int(w), *r[:4]) not in keys] for w, rs in stands.items()}


def told(rules, unit, reason):
    """The reason for the file: who was asked close by and has no way to go there either is not asked again."""
    return NOWHERE if reason == NO_WAY and rules.kind(unit)[0] == choose.CLOSE else reason


def geometry(index):
    """The client's collision shapes. The rotation of some props can be read in two ways; both count, for a way clear of both is clear.
    In a world of `choose.SHUT` the doors are walls, open or not: nobody walks through an air lock out of a dome, or in."""
    import numpy as np
    from extract_floors import readings
    from geometry import Geometry
    from world_geometry import UncertainRotation, _crop

    class Both(Geometry):
        shut = False

        def scene(self, world_id, *box, **more):
            self.shut = world_id in choose.SHUT
            return super().scene(world_id, *box, **more)

        def _asset(self, name):
            shapes = super()._asset(name)
            return (np.concatenate(shapes),) if self.shut and name.endswith('.m3') and len(shapes) > 1 and DOOR.search(name) else shapes

        def _mesh(self, mesh, transforms, lower, upper):
            try:
                return super()._mesh(mesh, transforms, lower, upper)
            except UncertainRotation:
                return _crop(np.concatenate(readings(mesh, transforms)), lower, upper)

    return Both(index)


def circles(rules, unit):
    """The circles a unit's ways are looked for in, one after the other: its own, and for the people a small one."""
    own = rules.radius(unit)
    return (own, choose.CLOSE_BY) if unit.get('race') in choose.PEOPLE and own > choose.CLOSE_BY else (own,)


def look_at(args, worlds, units=None, rows=None, stands=None, rules=None):
    if units is None:
        rules, units, _ = choose.chosen()
    elif rules is None:
        rules, _, _ = choose.chosen()
    old = {int(w): list(rs) for w, rs in (rows or {}).items()}
    old_stands = {int(w): list(rs) for w, rs in (stands or {}).items()}
    walkers = {around.key(u) for u in units if u['world'] in worlds}
    for w, rs in old.items():
        walkers |= {(w, *r[:4]) for r in rs}
    others = {w: around.Around(w, captured.units(rules.table, {w}), walkers, rules.body, rules.serves) for w in worlds}
    claim(old, others, lambda r: rules.width({'creature': r[0]}))
    for w, around_there in others.items():
        around_there.settled = {(w, *r[:4]) for r in old.get(w, ())}
    boxes = collections.defaultdict(list)
    for u in units:
        if u['world'] in worlds:
            # (the sea creatures after all others, so that nobody else's walk depends on them)
            boxes[(u['creature'] in choose.FISH, u['world'], math.floor(u['position'][0] / TILE), math.floor(u['position'][2] / TILE))].append(u)
    out = {w: list(old.get(w, ())) for w in worlds}
    stands_new = {w: [] for w in worlds}
    why, bad = collections.Counter(), set()
    with geometry(args.index) as geo:
        waters = {(kind is Sea, w): kind(geo, w) for w in worlds for kind in (Water, Sea)}
        for n, ((fish, world, bx, bz), group) in enumerate(sorted(boxes.items())):
            ys, down = [u['position'][1] for u in group], DOWN_SEA if fish else DOWN
            scene, names, unread = geo.scene(
                world, [bx * TILE - MARGIN, min(ys) - down, bz * TILE - MARGIN],
                [(bx + 1) * TILE + MARGIN, max(ys) + 25, (bz + 1) * TILE + MARGIN])
            bad.update(unread)
            for u in group:
                row = [u['creature'], *(float(v) for v in u['position'])]
                if others[world].second(u):
                    why['second'] += 1
                    stands_new[world].append([*row, 'another that walks was captured on its spot'])
                    continue
                here, called = scene, names
                if here is None or unread:
                    # Something in the area cannot be read: is it near this one?
                    (x, y, z), r = u['position'], rules.radius(u) + NEAR
                    here, called, unread_here = geo.scene(world, [x - r, y - down, z - r], [x + r, y + 25, z + r])
                    if here is None or unread_here:
                        here = None
                for circle in circles(rules, u):
                    got, reason = (None, 'the map could not be read') if here is None else unit_walks(
                        here, called, waters[fish, world], u, circle, rules.width(u), headroom(max(rules.body(u), rules.width(u))), others[world],
                        rules.hostile(u), rules.kind(u)[0] == choose.FLYER, rules.hovers(u), rules.swims(u), fish)
                    if reason != NO_WAY:
                        break
                why[reason or 'wanders'] += 1
                if got:
                    out[world].append([*row, rules.kind(u)[0], rules.evidence(u), rules.radius(u), *got])
                else:
                    stands_new[world].append([*row, told(rules, u, reason)])
            if n % 25 == 0:
                print('%d of %d areas, %s' % (n + 1, len(boxes), dict(why)), file=sys.stderr, flush=True)
    for name, error in sorted({(u.name, str(u.why)) for u in bad})[:20]:
        print('not read: %s: %s' % (name, error), file=sys.stderr)
    print(why.most_common(), file=sys.stderr)
    for w in worlds:
        out[w], stands_new[w] = settle(out[w], stands_new[w], others[w], rules)
        total = old_stands.get(w, []) + stands_new[w]
        print('world %d: %d walk, %d stand' % (w, len(out[w]), len(total)), file=sys.stderr)
    return {str(w): r for w, r in out.items()}, {str(w): old_stands.get(w, []) + r for w, r in stands_new.items()}


def prune():
    """(walks, stands) of the two files without the units that choose.py no longer picks, or that are gone."""
    rules, units, _ = choose.chosen()
    now, placed = {around.key(u) for u in units}, captured.placed(rules.table)
    with open(OUT) as f:
        worlds = json.load(f)['worlds']
    with open(STANDS) as f:
        stands = json.load(f)['worlds']
    for w, rows in worlds.items():
        captured_there = captured.units(rules.table, {int(w)})
        there = {around.key(u) for u in captured_there + placed}
        others = around.Around(int(w), captured_there, {(int(w), *r[:4]) for r in rows}, rules.body, rules.serves)
        left = [r for r in rows if (int(w), *r[:4]) in now]
        gone = [r for r in rows if (int(w), *r[:4]) not in now and (int(w), *r[:4]) in there]
        kept, blocked = settle(left, gone, others, rules)
        stands[w] = [r for r in stands[w] if (int(w), *r[:4]) in now] + blocked[len(gone):]
        worlds[w] = kept
        print('world %s: %d walked, %d walk, %d stand' % (w, len(rows), len(kept), len(stands[w])), file=sys.stderr)
    return worlds, stands


def write(path, worlds, kinds, looks=None):
    """`looks` (captured.looks): the file names the speed of those that walk and whose row names no model."""
    used = {row[4] for rows in worlds.values() for row in rows}
    speeds = {str(c): looks[c][0] for c in sorted({row[0] for rows in worlds.values() for row in rows})
              if c in (looks or {}) and choose.CRITTERS.get(c) in (None, choose.RESTLESS)}
    figures = {**{k: v for k, v in kinds['names'].items()}, **{'race ' + k: v for k, v in kinds['races'].items()}}

    def figures_of(k):
        home, units = max(figures[k]['home'], 0.0), figures[k]['units']
        # Of a kind part of which stood only the others walk: those are home as seldom as the kinds that moved.
        return {'home': home, 'units': units} if home < choose.MOVED else \
            {'home': choose.OURS_HOME, 'stood': home, 'units': units}

    def kind_entry(k):
        if k in choose.FIGURES:
            ours = {x: v for x, v in choose.FIGURES[k].items() if x != 'radius'}
            why = 'none' if k == choose.OURS else 'none, or its kind stood at home'
            marks = {choose.POST: {'post': True}, choose.FLYER: {'fly': True}, choose.RESTLESS: {'restless': True}}
            return {**ours, **marks.get(k, {}), 'evidence': '%s, %s' % (why, k),
                    'provenance': 'designed'}
        return figures_of(k)

    def quick(k):
        return {'quick': True} if choose.QUICK.match(k) else {}

    lines = ['{"_comment": %s,' % json.dumps(COMMENT), ' "provenance": "derived",',
             ' "basis": %s,' % json.dumps(kinds['source'] + '; walks from the client\'s collision geometry'), ' "kinds": {']
    lines.append(',\n'.join('  %s: %s' % (json.dumps(k), json.dumps({**kind_entry(k), **quick(k)})) for k in sorted(used)))
    lines += [' },', ' "speeds": %s,' % json.dumps(speeds)] + by_world(worlds) + ['}']
    with open(path, 'w') as f:
        f.write('\n'.join(lines) + '\n')


def by_world(worlds):
    parts = []
    for world in sorted(worlds, key=int):
        rows = sorted(worlds[world], key=lambda r: r[:4])
        parts.append('  "%s": [\n%s\n  ]' % (world, ',\n'.join('   ' + json.dumps(r, separators=(',', ':')) for r in rows)))
    return [' "worlds": {', ',\n'.join(parts), ' }']


def write_stands(path, worlds):
    comment = ('Units whose kind moved about, or that walk by our choice, and that stand all the same: '
               '[creature, x, y, z, why] by world (generate.py, with idle_wander.json).')
    with open(path, 'w') as f:
        f.write('\n'.join(['{"_comment": %s,' % json.dumps(comment)] + by_world(worlds) + ['}']) + '\n')


def check():
    """Every unit choose.py picks now walks, with the same kind and circle, or stands for a reason; and no other does."""
    rules, units, _ = choose.chosen()
    now = {(u['world'], u['creature'], *(float(v) for v in u['position'])):
           (rules.kind(u)[0], rules.evidence(u), rules.radius(u)) for u in units}
    with open(OUT) as f:
        rows = {(int(w), *r[:4]): tuple(r[4:7]) for w, rs in json.load(f)['worlds'].items() for r in rs}
    with open(STANDS) as f:
        stands = json.load(f)['worlds']
    again = sorted(unasked(rules, units, stands))
    stands = {(int(w), *r[:4]): r[4] for w, rs in stands.items() for r in rs}
    print('%d chosen: %d walk (idle_wander.json), %d stand (stands.json)' % (len(now), len(rows), len(stands)))
    for reason, n in collections.Counter(stands.values()).most_common():
        print('%6d  %s' % (n, reason))
    wrong = {'walk, but not as chosen now': [k for k, v in rows.items() if now.get(k) != v],
             'stand, but are not chosen now': [k for k in stands if k not in now],
             'both walk and stand': [k for k in stands if k in rows],
             'chosen, but in neither file': [k for k in now if k not in rows and k not in stands],
             'not asked close by yet': again,
             'stand without a reason': [k for k, v in stands.items() if not v]}
    for what, keys in wrong.items():
        if keys:
            print('%d %s, for example %s' % (len(keys), what, keys[0]))
    return 1 if any(wrong.values()) else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--index', default=os.environ.get('WILDSTAR_CLIENT_INDEX'))
    ap.add_argument('--world', type=int, action='append')
    ap.add_argument('--part')
    ap.add_argument('--merge', nargs='+')
    ap.add_argument('--prune', action='store_true')
    ap.add_argument('--add', action='store_true')
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    if args.check:
        return check()
    if args.add and (args.world or args.part or args.merge or args.prune):
        ap.error('--add cannot be used with --world, --part, --merge or --prune')
    with open(choose.KINDS) as f:
        kinds = json.load(f)
    if args.add:
        if not args.index:
            ap.error('--index or WILDSTAR_CLIENT_INDEX')
        while True:
            rules, units, _ = choose.chosen()
            with open(OUT) as f:
                rows = json.load(f)['worlds']
            with open(STANDS) as f:
                stands = json.load(f)['worlds']
            stands = without(stands, unasked(rules, units, stands))
            new = fresh(units, rows, stands)
            print('%d new to look at' % len(new), file=sys.stderr, flush=True)
            if not new:
                return 0
            worlds = sorted(set(map(int, rows)) | {u['world'] for u in new})
            worlds_out, stands_out = look_at(args, worlds, new, rows, stands, rules)
            write(OUT, worlds_out, kinds, rules.looks)
            write_stands(STANDS, stands_out)
    if args.prune:
        worlds, stands = prune()
    elif args.merge:
        worlds, stands = {}, {}
        for path in args.merge:
            with open(path) as f:
                worlds.update(json.load(f)['worlds'])
            with open(path + '.stands') as f:
                stands.update(json.load(f)['worlds'])
    else:
        if not args.index:
            ap.error('--index or WILDSTAR_CLIENT_INDEX')
        if args.world and not args.part:
            ap.error('--world needs --part')
        worlds, stands = look_at(args, args.world or (*choose.OPEN_WORLDS, *choose.SIGHTED_WORLDS, choose.STATION))
    write(args.part or OUT, worlds, kinds, captured.looks(captured.creatures(choose.COLUMNS)))
    write_stands(args.part + '.stands' if args.part else STANDS, stands)
    return 0


if __name__ == '__main__':
    sys.exit(main())
