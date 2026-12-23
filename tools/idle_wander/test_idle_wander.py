#!/usr/bin/env python3
"""Tests for the idle creatures' walks (kinds.py, choose.py, generate.py). Run:

    python3 -I tools/idle_wander/test_idle_wander.py

No client files are needed; the test of the written data file is skipped while there is none.
"""
import json
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import choose  # noqa: E402
import generate as gen  # noqa: E402


class Bends(unittest.TestCase):
    def test_a_level_or_even_way_has_none(self):
        self.assertEqual(gen.bends([(i, 0, 0) for i in range(9)]), [])
        self.assertEqual(gen.bends([(i, i * 0.5, 0) for i in range(9)]), [])

    def test_a_bump_is_kept_and_every_height_is_met(self):
        path = [(i, h, 0) for i, h in enumerate((0, 0, 0, 1, 1.05, 1, 0, 0))]
        line = [path[0], *gen.bends(path), path[-1]]
        self.assertIn(path[3], line)
        for x, h, _ in path:
            a, b = next((a, b) for a, b in zip(line, line[1:]) if a[0] <= x <= b[0])
            self.assertLessEqual(abs(a[1] + (b[1] - a[1]) * (x - a[0]) / (b[0] - a[0]) - h), gen.BEND + 1e-9)


class Posted(unittest.TestCase):
    def test_who_keeps_a_post(self):
        for name in ('Exile Guard', 'Dominion Soldier', 'Rockhide Miner', 'Thayd Citizen'):
            self.assertTrue(choose.POSTED.search(name), name)
        for name in ('Crystal Guardian', 'Bloodstone Oxian', 'Softsnow Jabbit'):
            self.assertIsNone(choose.POSTED.search(name), name)


class Kinds(unittest.TestCase):
    def setUp(self):
        with open(choose.KINDS) as f:
            self.kinds = json.load(f)

    def test_the_reported_animal_walks_and_the_figures_are_shares(self):
        self.assertLess(self.kinds['names']['bloodstone oxian']['home'], choose.MOVED)
        for figures in (*self.kinds['names'].values(), *self.kinds['races'].values()):
            self.assertLessEqual(figures['home'], 1)


@unittest.skipUnless(os.path.exists(gen.OUT), 'idle_wander.json is not there')
class Written(unittest.TestCase):
    def test_every_place_has_a_way_home(self):
        with open(gen.OUT) as f:
            data = json.load(f)
        for rows in data['worlds'].values():
            for creature, _x, _y, _z, kind, radius, places, legs in rows:
                self.assertIn(kind, data['kinds'])
                self.assertEqual(len(places) % 3, 0)
                self.assertEqual({b for a, b, _ in legs if a == 0}, set(range(1, len(places) // 3 + 1)), creature)
                self.assertLessEqual(radius, choose.RADII[1])


if __name__ == '__main__':
    unittest.main()
