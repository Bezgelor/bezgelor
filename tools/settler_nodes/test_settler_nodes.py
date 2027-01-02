#!/usr/bin/env python3
"""Tests for the places of Settler resources (generate.py). Run with a Python that has NumPy:

    python3 -I tools/settler_nodes/test_settler_nodes.py

No client files are needed: the ground is built here.
"""
import json
import math
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
try:
    import numpy as np
    import generate as gen
except ImportError:
    np = None


def quad(x0, x1, z0, z1, y, slope=0.0):
    """Two triangles facing up, `slope` metres higher for each metre of x."""
    a, b, c, d = ((x, y + slope * (x - x0), z) for x, z in ((x0, z0), (x0, z1), (x1, z1), (x1, z0)))
    return [[a, b, c], [a, c, d]]


def roof(x0, x1, y):
    """A roof 0.3 m thick: it faces up above and down below."""
    return quad(x0, x1, -50, 50, y + .3) + [f[::-1] for f in quad(x0, x1, -50, 50, y)]


def land(*parts):
    """The floors of quads round the depot at (0, y, 0): (faces, whether they are terrain, or their kind)."""
    faces = [f for quads, _ in parts for f in quads]
    kind = {True: gen.TERRAIN, False: gen.PROP}
    kinds = [kind[own] if isinstance(own, bool) else own for quads, own in parts for _ in quads]
    return gen.Land(np.asarray(faces, float), np.asarray(kinds), -gen.HALF, -gen.HALF)


def rings(ground, y, slots, units=(), points=(), dry=None):
    dry = np.ones(len(ground.x), bool) if dry is None else dry
    return gen.rings(ground, (0.0, y, 0.0), slots, dry, list(units), list(points))


def spread(ground, radius, slots, units=(), dry=None):
    dry = np.ones(len(ground.x), bool) if dry is None else dry
    return gen.spread(ground, (0.0, 0.0, 0.0), radius, slots, dry, list(units))


@unittest.skipIf(np is None, 'needs NumPy')
class Areas(unittest.TestCase):
    GROUND = (quad(-50, 50, -50, 50, 0.0), True)

    def apart(self, found):
        places = [p for of in found.values() for p in of]
        for i, a in enumerate(places):
            for b in places[i + 1:]:
                self.assertGreaterEqual(math.hypot(a[0] - b[0], a[2] - b[2]), 12.0)

    def test_twelve_lie_all_over_the_area(self):
        found = spread(land(self.GROUND), 45.0, [0])
        self.assertEqual(len(found['0']), 12)
        away = [math.hypot(x, z) for x, _, z in found['0']]
        self.assertLess(away[0], 1.0)
        self.assertLessEqual(max(away), 45.0)
        for east, south in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            self.assertGreaterEqual(sum(x * east + z * south > 10 for x, _, z in found['0']), 3)
        self.apart(found)

    def test_two_resources_of_one_area_do_not_stand_on_each_other(self):
        found = spread(land(self.GROUND), 49.0, [0, 1])
        self.assertGreaterEqual(min(len(p) for p in found.values()), 9)
        self.apart(found)

    def test_on_the_ground_the_units_stand_on_and_out_of_the_water(self):
        # a plateau, larger than the ground under it that everybody stands on
        cliff = land((quad(-50, -5, -50, 50, 0.0), True), (quad(-4, 50, -50, 50, 30.0), True))
        self.assertEqual({y for _, y, _ in spread(cliff, 45.0, [0])['0']}, {30.0})
        self.assertEqual({y for _, y, _ in spread(cliff, 45.0, [0], units=[(-20.0, 0.0, 0.0)])['0']}, {0.0})
        flat = land(self.GROUND)
        self.assertTrue(all(x <= 20 for x, _, _ in spread(flat, 45.0, [0], dry=flat.x <= 20)['0']))


@unittest.skipIf(np is None, 'needs NumPy')
class Rings(unittest.TestCase):
    GROUND = (quad(-50, 50, -50, 50, 0.0), True)

    def test_on_flat_ground_they_are_the_ring(self):
        found = rings(land(self.GROUND), 0.0, {0: 35.0, 1: 35.0})
        self.assertEqual([len(found[s]) for s in '01'], [6, 6])
        for slot in (0, 1):
            for k, (x, y, z) in enumerate(found[str(slot)]):
                angle = 2 * math.pi * (k + slot * .5) / 6
                self.assertLess(math.hypot(x - 35 * math.cos(angle), z - 35 * math.sin(angle)), 1.0)
                self.assertEqual(y, 0.0)

    def test_round_a_platform_they_stand_on_the_ground_under_it(self):
        # 26 m up, 8 m wide: too small for a ground of its own
        found = rings(land(self.GROUND, (quad(-4, 4, -4, 4, 26.0), False)), 26.0, {0: 35.0})
        self.assertEqual([y for _, y, _ in found['0']], [0.0] * 6)

    def test_small_ground_is_shared_by_the_resources(self):
        # a platform a player lives on, with nothing round it
        found = rings(land((quad(-8, 8, -8, 8, 88.0), False)), 88.0, {0: 35.0, 1: 35.0, 2: 35.0})
        counts = [len(found[s]) for s in '012']
        self.assertGreaterEqual(min(counts), 2)
        self.assertLessEqual(max(counts) - min(counts), 1)
        places = [p for s in '012' for p in found[s]]
        for i, a in enumerate(places):
            for b in places[i + 1:]:
                self.assertGreaterEqual(math.hypot(a[0] - b[0], a[2] - b[2]), 4.0)

    def test_none_across_a_cliff_in_water_on_a_steep_slope_or_on_anybody(self):
        # x < 20 is the depot's ground; a cliff of 10 m; behind it more ground
        cliff = land((quad(-50, 20, -50, 50, 0.0), True), (quad(21, 50, -50, 50, 10.0), True))
        self.assertTrue(all(x <= 20 for x, _, _ in rings(cliff, 0.0, {0: 35.0})['0']))
        steep = land((quad(-50, 20, -50, 50, 0.0), True), (quad(20, 50, -50, 50, 0.0, 1.5), True))
        self.assertTrue(all(x <= 20 for x, _, _ in rings(steep, 0.0, {0: 35.0})['0']))
        flat = land(self.GROUND)
        self.assertTrue(all(x <= 20 for x, _, _ in rings(flat, 0.0, {0: 35.0}, dry=flat.x <= 20)['0']))
        x, _, z = rings(flat, 0.0, {0: 35.0}, units=[(35.0, 0.0, 0.0)])['0'][0]
        self.assertGreaterEqual(math.hypot(x - 35, z), 3.0)
        x, _, z = rings(flat, 0.0, {0: 35.0}, points=[(35.0, 0.0, 0.0)])['0'][0]
        self.assertGreaterEqual(math.hypot(x - 35, z), 5.0)

    def test_not_under_a_roof_unless_the_depot_is(self):
        found = rings(land(self.GROUND, (roof(20, 50, 5.0), False)), 0.0, {0: 35.0})['0']
        self.assertTrue(all(x < 20 for x, _, _ in found), found)
        found = rings(land(self.GROUND, (roof(-50, 50, 5.0), False)), 0.0, {0: 35.0})['0']
        self.assertEqual([y for _, y, _ in found], [0.0] * 6)

    def test_none_on_a_walkway_beside_it_or_on_a_prop_where_ground_is_near(self):
        walkway = (quad(30, 40, -5, 5, 0.2), gen.PASSAGE)
        x, y, z = rings(land(self.GROUND, walkway), 0.0, {0: 35.0})['0'][0]
        self.assertEqual(y, 0.0)
        self.assertTrue(x <= 28 or x >= 42 or abs(z) >= 7, (x, z))
        slab = (quad(33.5, 36.5, -1.5, 1.5, 0.3), False)
        self.assertEqual(rings(land(self.GROUND, slab), 0.0, {0: 35.0})['0'][0][1], 0.0)
        # on nothing but a walkway they stand on it
        self.assertEqual(len(rings(land((quad(-50, 50, -50, 50, 0.0), gen.PASSAGE)), 0.0, {0: 35.0})['0']), 6)

    def test_none_at_a_door_or_far_above_the_depot_where_ground_is_near(self):
        ground = land(self.GROUND)
        ground.shun([(35.0, 0.0, 0.0)])
        x, _, z = rings(ground, 0.0, {0: 35.0})['0'][0]
        self.assertGreaterEqual(math.hypot(x - 35, z), 3.0)
        # a slope that one can walk up leads past the first point 29 m over the depot; 5 m beside it the ground is low
        hill = land((quad(-50, 50, -50, -5, 0.0), True), (quad(-50, -16, -5, 50, 0.0), True),
                    (quad(-16, 24, -5, 50, 0.0, .95), True))
        found = gen.rings(hill, (-20.0, 0.0, 0.0), {0: 35.0}, np.ones(len(hill.x), bool), [], [])['0']
        self.assertEqual(len(found), 6)
        self.assertEqual(found[0][1], 0.0)

    def test_what_a_face_belongs_to(self):
        names = {1: 'Art/Prop/PRP_Stairs_Wood_000.m3', 2: 'art/stairs/PRP_Rock_000.m3', 3: 'PRP_Fort_Rampart_000.m3'}
        self.assertEqual(gen.kinds(np.array([0, 1, 2, 3]), names).tolist(), [0, 2, 1, 1])


class TheFile(unittest.TestCase):
    def test_it_is_what_the_generator_writes(self):
        root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
        with open(os.path.join(root, 'apps/bezgelor_data/priv/data/settler_resource_places.json'), encoding='utf-8') as f:
            body = f.read()
        doc = json.loads(body)
        self.assertEqual(doc['provenance'], 'derived')
        if np is not None:
            self.assertEqual(gen.text(doc['depots'], doc['areas']), body)


if __name__ == '__main__':
    unittest.main()
