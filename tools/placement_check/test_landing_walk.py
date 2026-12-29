"""Tests of landing_walk.py. Run: python -I -m unittest discover -s tools/placement_check -v

The walks use small hand-made rooms and need only NumPy. The control landings read the client archive and run only
when WILDSTAR_CLIENT_INDEX names a build 16042 ClientData.index.
"""

import math
import os
import sys
import unittest
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import landing_walk as lw  # noqa: E402

import numpy as np  # noqa: E402

INDEX = os.environ.get('WILDSTAR_CLIENT_INDEX')
TABLES = os.environ.get('BEZGELOR_DATA_DIR') or os.path.expanduser('~/.local/share/bezgelor/data')


def floor(x0, z0, x1, z1, y=0.0):
    return [[(x0, y, z0), (x0, y, z1), (x1, y, z1)], [(x0, y, z0), (x1, y, z1), (x1, y, z0)]]


def wall(x0, z0, x1, z1, y0=0.0, y1=4.0):
    return [[(x0, y0, z0), (x1, y0, z1), (x1, y1, z1)], [(x0, y0, z0), (x1, y1, z1), (x0, y1, z0)]]


# A room of 10 x 10 m, its south wall with an opening of 4 m, and a doorstep of 3 m outside it.
ROOM = floor(-5, -5, 5, 5) + wall(-5, -5, 5, -5) + wall(-5, -5, -5, 5) + wall(5, -5, 5, 5)
OPEN = ROOM + wall(-5, 5, -2, 5) + wall(2, 5, 5, 5) + floor(-2, 5, 2, 8)


class Walk(unittest.TestCase):
    def test_a_closed_room(self):
        self.assertIsNone(lw.void_at(lw.Mesh(ROOM + wall(-5, 5, 5, 5)), 0, 0, 0))

    def test_a_doorstep_over_nothing(self):
        self.assertLess(lw.void_at(lw.Mesh(OPEN), 0, 0, 7), 4)

    def test_the_way_through_an_open_door(self):
        self.assertIsNotNone(lw.void_at(lw.Mesh(OPEN), 0, 0, 0))

    def test_a_door_unit_shuts_the_opening_from_both_sides(self):
        door = [(0.0, 0.0, 5.0)]
        self.assertIsNone(lw.void_at(lw.Mesh(OPEN), 0, 0, 0, door))
        self.assertIsNotNone(lw.void_at(lw.Mesh(OPEN), 0, 0, 7, door))

    def test_no_floor_at_all(self):
        self.assertEqual(lw.void_at(lw.Mesh(ROOM), 20, 0, 0), 0.0)

    def test_a_ledge_to_a_lower_floor_is_not_the_void(self):
        room = floor(-5, -5, 5, 5) + floor(-30, -30, 30, 30, -10.0)
        self.assertIsNone(lw.void_at(lw.Mesh(room), 0, 0, 0))


class Sight(unittest.TestCase):
    ROOF = floor(-90, -90, 90, 90, 30.0)

    def test_a_doorstep_sees_the_void(self):
        self.assertGreaterEqual(lw.Mesh(OPEN + self.ROOF).open_sides(0, 0, 7), lw.SIDES)

    def test_a_room_does_not(self):
        self.assertLess(lw.Mesh(OPEN + self.ROOF).open_sides(0, 0, -3), lw.SIDES)

    def test_a_place_under_the_open_sky_is_not_judged(self):
        self.assertIsNone(lw.Mesh(OPEN).open_sides(0, 0, 7))


class Judge(unittest.TestCase):
    """The verdicts, on hand-made scenes in place of the client's."""

    ROOF = Sight.ROOF
    CLOSED = ROOM + wall(-5, 5, 5, 5)

    def verdict(self, faces, at, units=(), unread=(), wide=True):
        def scene(_, world, low, high):
            near = high[0] - low[0] < 100
            shown = SimpleNamespace(faces=np.array(faces, float)) if near or wide else None
            return shown, {}, list(unread)

        with mock.patch.object(lw, 'Geometry') as geometry:
            geometry.return_value.__enter__.return_value.scene = lambda *a: scene(None, *a)
            return lw.judge((None, 1, at, list(units)))

    def test_closed(self):
        self.assertEqual(self.verdict(self.CLOSED, (0, 0, 0)), ('closed', None, []))

    def test_void_in_sight_under_a_roof(self):
        self.assertEqual(self.verdict(OPEN + self.ROOF, (0, 0, 7))[0], 'void')

    def test_a_walk_to_a_void_that_is_not_in_sight(self):
        self.assertEqual(self.verdict(OPEN + self.ROOF, (0, 0, -3))[0], 'closed')

    def test_no_floor_under_the_landing_is_void_with_and_without_a_roof(self):
        self.assertEqual(self.verdict(self.CLOSED, (20, 0, 0))[:2], ('void', 0.0))
        self.assertEqual(self.verdict(self.CLOSED + self.ROOF, (20, 0, 0))[:2], ('void', 0.0))

    def test_open_under_the_sky(self):
        self.assertEqual(self.verdict(OPEN, (0, 0, 7))[0], 'open')
        self.assertEqual(self.verdict(OPEN, (0, 0, 7), wide=False)[0], 'open')

    def test_unread(self):
        piece = [SimpleNamespace(near=lambda x, z, reach: True)]
        for faces, at in ((OPEN + self.ROOF, (0, 0, 7)), (OPEN, (0, 0, 7)), (self.CLOSED, (20, 0, 0))):
            self.assertEqual(self.verdict(faces, at, unread=piece)[0], 'unread')
        self.assertEqual(self.verdict(self.CLOSED, (0, 0, 0), unread=piece)[0], 'closed')

    def test_a_ceiling_below_is_no_floor(self):
        ceiling = [t[::-1] for t in floor(-90, -90, 90, 90, -20.0)]
        self.assertEqual(self.verdict(OPEN + self.ROOF + ceiling, (0, 0, 7))[0], 'void')

    def test_the_unit_that_alone_closes_a_landing_is_named(self):
        self.assertEqual(self.verdict(OPEN + self.ROOF, (0, 0, 0), units=[(62189, (0.0, 0.0, 5.0))]),
                         ('closed', None, [62189]))


class Arguments(unittest.TestCase):
    def fails(self, argv, index):
        with mock.patch.dict(os.environ, {'WILDSTAR_CLIENT_INDEX': index}), mock.patch('sys.stderr'), \
                mock.patch.object(lw, 'landings', return_value=({(1, (0, 0, 0)): [(5, 'a door')]}, {})):
            with self.assertRaises(SystemExit) as stop:
                lw.main(argv)
        self.assertEqual(stop.exception.code, 2)

    def test_no_index(self):
        self.fails(['--all'], '')

    def test_an_id_without_a_destination(self):
        self.fails(['--creature', '999999'], __file__)


@unittest.skipUnless(INDEX and os.path.exists(INDEX), 'WILDSTAR_CLIENT_INDEX is not set')
@unittest.skipUnless(os.path.exists(os.path.join(TABLES, 'world_locations.json')), 'no extracted tables')
class Controls(unittest.TestCase):
    """The doors under Illium and Thayd, seen in the client: two exit markers outside, the table's landings inside."""

    @classmethod
    def setUpClass(cls):
        places, cls.units = lw.landings(TABLES)
        cls.at = {n: place for place, names in places.items() for n, _ in names}

    def judge(self, world, at):
        return lw.judge((INDEX, world, at, [u for u in self.units[world] if math.dist(u[1], at) < lw.RADIUS + lw.DOOR]))

    def test_the_exit_markers(self):
        self.assertEqual(self.judge(22, (-3156.07, -1036.549, -1759.796))[0], 'void')
        self.assertEqual(self.judge(22, (-3252.357, -1028.603, -1785.089))[0], 'void')

    def test_the_tables_landings(self):
        self.assertEqual(self.judge(*self.at[62188]), ('closed', None, [62189]))
        for unit in (62186, 62142):
            self.assertEqual(self.judge(*self.at[unit])[0], 'closed')


if __name__ == '__main__':
    unittest.main()
