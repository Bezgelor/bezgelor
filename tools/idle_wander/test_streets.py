#!/usr/bin/env python3
"""Tests for the walks along whole streets (streets.py). Run:

    python3 -I tools/idle_wander/test_streets.py

No client files are needed.
"""
import json
import math
import os
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import around  # noqa: E402
import generate as gen  # noqa: E402
import streets  # noqa: E402

sys.path.insert(0, os.path.join(gen.ROOT, 'tools', 'traversal'))
HOME = (0.0, 0.0, 0.0)
END = (30, 0, 30)


def floor(x0, x1, z0, z1, y=0.0):
    return [((x0, y, z0), (x0, y, z1), (x1, y, z1)), ((x0, y, z0), (x1, y, z1), (x1, y, z0))]


def wall(x0, x1, z, high=4.0):
    """A wall along x at z, to be met from both sides."""
    a, b, c, d = (x0, 0, z), (x0, high, z), (x1, high, z), (x1, 0, z)
    return [(a, b, c), (a, c, d), (c, b, a), (d, c, a)]


def corner(x, z):
    """A road 4 m wide: along x to 30, then along z."""
    return 1.0 if -2 <= z <= 2 and -5 <= x <= 32 or 28 <= x <= 32 and -2 <= z <= 40 else 0.0


class Pool:
    """Water a metre deep between two x."""

    def __init__(self, x0=0.0, x1=0.0):
        self.x0, self.x1 = x0, x1

    def depth(self, x, _y, _z):
        return 1.0 if self.x0 < x < self.x1 else 0.0


class Ways(unittest.TestCase):
    def street(self, faces=(), road=corner, water=None, stands=()):
        from walk import Scene
        ground = floor(-10, 40, -10, 45)
        units = [{'world': 1, 'creature': 2 + i, 'position': list(p), 'type': 0, 'yaw': 0.0, 'faction': 1, 'display': 0, 'route': False}
                 for i, p in enumerate(stands)]
        scene = Scene([*ground, *faces], [0] * len(ground) + [5] * len(faces), (-20, -20, -20), (50, 20, 50))
        others = around.Around(1, units, frozenset(), lambda _u: 0.4, lambda _u: False)
        return streets.Street(scene, water or Pool(), road, HOME, 0.4, 1.8, others)

    def path(self, street, *points):
        walks, wrong = street.way(points or (END,))
        self.assertIsNone(wrong)
        for a, b in zip(walks, walks[1:]):
            self.assertLess(math.dist(a[-1], b[0]), 1e-6)
        return [p for walk in walks for p in walk], walks

    def test_the_way_keeps_to_the_road(self):
        path, walks = self.path(self.street())
        self.assertLess(math.dist(path[0], HOME), 1e-6)
        self.assertLessEqual(math.dist(path[-1], END), streets.REACH)
        self.assertGreater(sum(corner(p[0], p[2]) for p in path) / len(path), 0.9)
        # It goes on straight where it can.
        self.assertLessEqual(len(walks), 6)

    def test_with_no_road_it_goes_across(self):
        path, _ = self.path(self.street(road=lambda _x, _z: 0.0))
        self.assertLess(streets.long(path), 1.1 * math.dist(HOME, END))

    def test_it_goes_round_a_wall_and_round_who_stands(self):
        path, _ = self.path(self.street(faces=wall(25, 33, 15)))
        crossing = [p[0] for p, q in zip(path, path[1:]) if p[2] <= 15 <= q[2]]
        self.assertTrue(crossing and all(x < 25 or x > 33 for x in crossing), crossing)
        path, _ = self.path(self.street(stands=[(15, 0, 0)]))
        self.assertGreaterEqual(min(math.hypot(p[0] - 15, p[2]) for p in path), 1.39)       # two bodies of 0.4 m, and 0.6 m more

    def test_a_wall_or_water_across_the_whole_ground_is_no_way(self):
        for street in (self.street(faces=wall(-10, 40, 15)), self.street(water=Pool(10, 14))):
            walks, wrong = street.way([END])
            self.assertIsNone(walks)
            self.assertIn('no way to', wrong)

    def test_it_does_not_go_over_a_floor_the_client_would_draw_it_under(self):
        # A deck 0.9 m high across, with steps up and down that a body can take.
        deck = [f for i, y in enumerate((0.45, 0.9, 0.9, 0.9, 0.45)) for f in floor(-10, 40, 10 + 2 * i, 12 + 2 * i, y)]
        walks, _ = self.street(faces=deck).way([END])
        self.assertIsNone(walks)

    def test_it_comes_by_every_point_drawn(self):
        path, _ = self.path(self.street(road=lambda _x, _z: 0.0), (0, 0, 30), END)
        self.assertLessEqual(min(math.dist(p, (0, 0, 30)) for p in path), streets.BY)
        self.assertGreater(streets.long(path), 1.2 * math.dist(HOME, END))


class Painted(unittest.TestCase):
    @staticmethod
    def picture(color):
        """A picture of one color."""
        return struct.pack('<HHI', color, color, 0) * 17 * 17

    def paint(self, layers, picture, roads):
        paint = streets.Paint.__new__(streets.Paint)
        paint.roads = set(roads)
        paint.cells = {(64, 64): {1: (layers, picture)}}
        paint.tiles, paint.geo = {}, None
        return paint

    def test_red_green_and_blue_are_the_first_three_layers_and_the_rest_is_the_fourth(self):
        for color, layer in ((0xF800, 0), (0x07E0, 1), (0x001F, 2), (0x0000, 3)):
            for i in range(4):
                paint = self.paint((10, 11, 12, 13), self.picture(color), {10 + i})
                self.assertAlmostEqual(paint.at(40, 5), float(i == layer), msg=(hex(color), i))

    def test_a_cell_without_paint_is_no_road(self):
        paint = self.paint((10, 11, 12, 13), self.picture(0xF800), {10})
        self.assertEqual((paint.at(5, 5), paint.at(5, 40), paint.at(-5, 5)), (0.0, 0.0, 0.0))

    def test_a_dot_is_half_a_metre_behind_a_border_of_two(self):
        # Only the block of dots 4 to 7 by 0 to 3 is red: from 1 m to 3 m in x, and to 1 m in z.
        blocks = [struct.pack('<HHI', 0xF800 if k == 1 else 0, 0xF800 if k == 1 else 0, 0) for k in range(17 * 17)]
        paint = self.paint((10, 11, 12, 13), b''.join(blocks), {10})
        self.assertEqual([paint.at(32 + x, 0.2) for x in (0.8, 1.2, 2.8, 3.2)], [0, 1, 1, 0])
        self.assertEqual([paint.at(34, z) for z in (0.8, 1.2)], [1, 0])

    def test_which_layers_are_roads(self):
        for name in ('Exile_CobbleStone', 'DirtRoad_01', 'Grass_Path'):
            self.assertTrue(streets.ROAD.search(name), name)
        for name in ('Grass_01', 'Rock_Cliff', 'Sand'):
            self.assertIsNone(streets.ROAD.search(name), name)


class Rows(unittest.TestCase):
    DRAWN = {'what': 'a street', 'world': 1, 'creature': 7, 'home': [0, 0, 0],
             'ways': [[[20, 0, 0], [40, 0, 0]], [[-30, 0, 0]]], 'through': [[1, 2]]}

    def row(self):
        def walk(a, b, n=40):
            return [tuple(p + (q - p) * i / n for p, q in zip(a, b)) for i in range(n + 1)]
        return streets.row_of(self.DRAWN, [[walk(HOME, (20, 1, 0)), walk((20, 1, 0), (40, 0, 0))], [walk(HOME, (-30, 0, 0))]])

    def wrong(self, drawn=None, row=None, walks=frozenset({(1, 7, 0.0, 0.0, 0.0)}), stands=()):
        units = [{'world': 1, 'creature': 9, 'position': list(p), 'type': 0, 'yaw': 0.0, 'faction': 1, 'display': 0, 'route': False}
                 for p in stands]
        others = around.Around(1, units, frozenset(), lambda _u: 0.4, lambda _u: False)
        return streets.wrong_with(drawn or self.DRAWN, row or self.row(), walks, others, 0.4)

    def test_a_row_has_a_place_at_each_end_and_a_leg_past_home(self):
        self.assertEqual(self.row(), [7, 0.0, 0.0, 0.0, streets.KIND, 'ours', 40.0, [4000, 0, 0, -3000, 0, 0],
                                      [[0, 1, [2000, 100, 0]], [0, 2, []], [1, 2, [2000, 100, 0, 0, 0, 0]]]])

    def test_a_whole_street_has_nothing_wrong(self):
        self.assertEqual(self.wrong(), [])

    def test_what_the_check_finds(self):
        self.assertIn('does not walk about', self.wrong(walks=frozenset())[0])
        self.assertEqual(streets.wrong_with(self.DRAWN, None, {(1, 7, 0.0, 0.0, 0.0)}, None, 0.4), ['has no walks: run streets.py'])
        blocked = self.wrong(stands=[(30, 0, 0)])
        self.assertEqual(['somebody in the way' in w for w in blocked], [True, True], blocked)
        moved = {**self.DRAWN, 'ways': [[[20, 0, 0], [40, 0, 9]], [[-30, 0, 0]]]}
        self.assertIn('[40, 0, 9] any more', self.wrong(drawn=moved)[0])
        self.assertIn('drawn anew', self.wrong(drawn={**self.DRAWN, 'through': []})[0])
        far = self.row()
        far[7][0] = 14000
        self.assertTrue(any('in one go' in w for w in self.wrong(row=far)))

    def test_the_file_has_the_shape_of_the_other(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'streets.json')
            streets.write(path, {'1': [self.row()]}, {7: (3.0, 1.0), 8: (4.0, 1.0)})
            with open(path) as f:
                data = json.load(f)
        self.assertEqual(data['worlds'], {'1': [self.row()]})
        self.assertLess(data['kinds'][streets.KIND]['home'], 0.5)
        self.assertEqual(data['provenance'], 'guess')
        # Its row in the client names no model: without this it would walk slower here than in its circle.
        self.assertEqual(data['speeds'], {'7': 3.0})

    def test_nobody_is_in_ones_own_way(self):
        others = around.Around(1, [{'world': 1, 'creature': c, 'position': p, 'type': 0, 'yaw': 0.0, 'faction': 1, 'display': 0, 'route': False}
                                   for c, p in ((7, [0, 0, 0]), (9, [3, 0, 0]))], frozenset(), lambda _u: 0.4, lambda _u: False)
        streets.without(others, self.DRAWN)
        self.assertEqual([p for spots in others.stand.values() for p, _ in spots], [(3, 0, 0)])


if __name__ == '__main__':
    unittest.main()
