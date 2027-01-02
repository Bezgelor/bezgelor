#!/usr/bin/env python3
"""Tests of floor_heights.py. Run: python3 -I tools/spawn_importer/test_floor_heights.py (no client files needed)."""

import json
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import floor_heights as fh  # noqa: E402


def spawn(creature=1, position=(10.0, -900.5, 20.0), kind=0):
    return {'id': 1, 'entity_type': kind, 'creature_id': creature, 'position': list(position), 'area_id': 0}


class Wanted(unittest.TestCase):
    def test_a_creature_with_the_archive_s_height(self):
        self.assertTrue(fh.wanted(1421, spawn(), {}, set()))
        self.assertFalse(fh.wanted(1421, spawn(position=(10.0, -900.31, 20.0)), {}, set()), 'was put on its floor before')
        self.assertFalse(fh.wanted(1421, spawn(kind=10), {}, set()), 'an object')

    def test_not_what_hovers_or_swims(self):
        for flag in (fh.HOVERS, fh.SWIMMER):
            self.assertFalse(fh.wanted(1421, spawn(), {1: flag}, set()))

    def test_not_what_is_named_by_its_place(self):
        self.assertFalse(fh.wanted(1421, spawn(), {}, {(10.0, 20.0)}))
        self.assertFalse(fh.wanted(1421, spawn(38170), {}, set()))
        self.assertIn((1.0, 3.0), set(fh.triples({'a': [{'position': [1.0, 2.0, 3.0]}], 'b': [1, 2]})))


class Things(unittest.TestCase):
    def test_a_thing_with_the_archive_s_height(self):
        self.assertTrue(fh.thing(1421, spawn(kind=fh.THING), set()))
        self.assertFalse(fh.thing(1421, spawn(), set()), 'a creature')
        self.assertFalse(fh.thing(1421, spawn(kind=fh.THING, position=(10.0, -900.31, 20.0)), set()), 'was put on its floor before')
        self.assertFalse(fh.thing(1421, spawn(kind=fh.THING), {(10.0, 20.0)}), 'named by its place')

    def test_only_what_the_floor_hides_by_half(self):
        self.assertTrue(fh.buried(-964.5, -964.0, 0.13), 'a severed arm, covered whole')
        self.assertTrue(fh.buried(-964.5, -964.25, 0.5), 'half')
        self.assertFalse(fh.buried(-964.5, -964.0, 2.0), 'a console')
        self.assertFalse(fh.buried(-964.5, -964.9, 0.13), 'hangs over its floor: the client lowers it')
        self.assertFalse(fh.buried(-964.5, -964.0, None), 'its height is not known')


class Height(unittest.TestCase):
    def test_the_floor_when_it_is_near(self):
        self.assertEqual(fh.height(-900.5, -900.1234), -900.12)
        self.assertEqual(fh.height(-900.5, -901.0), -901.0)

    def test_else_it_stays(self):
        self.assertIsNone(fh.height(-900.5, None))
        self.assertIsNone(fh.height(-900.5, -901.2))

    def test_a_building_or_a_prop_only_within_the_archive_s_own_error(self):
        self.assertEqual(fh.height(-900.5, -900.0, terrain=False), -900.0)
        self.assertIsNone(fh.height(-900.5, -899.95, terrain=False))
        self.assertEqual(fh.height(-900.5, -899.95), -899.95)

    def test_a_kind_floats_when_more_than_half_of_it_has_no_floor(self):
        self.assertEqual(fh.floating([1, 1, 1, 2, 2, 3], [1, 2]), {1, 3})
        self.assertEqual(fh.floating([25403, 25403, 25403], [25403]), set())


class Lift(unittest.TestCase):
    def test_nothing_but_the_height_changes(self):
        doc = {'comment': ['x'], 'zone_spawns': [
            {'world_id': w, 'zone_name': 'Z', 'creature_spawns': [spawn(1), spawn(2, (1.0, -5.5, 2.0))],
             'object_spawns': [spawn(3, kind=8)]} for w in (1421, 1658)]}
        text = json.dumps(doc, indent=1) + '\n'
        self.assertEqual(fh.lift(text, {}), text)
        out = fh.lift(text, {(1658, 1): -5.25})
        doc['zone_spawns'][1]['creature_spawns'][1]['position'][1] = -5.25
        self.assertEqual(out, json.dumps(doc, indent=1) + '\n')

    def test_the_file_is_written_as_the_importer_writes_it(self):
        with open(fh.FILE) as f:
            text = f.read()
        self.assertEqual(fh.lift(text, {}), text)
        self.assertEqual(json.dumps(json.loads(text), indent=1) + '\n', text)


if __name__ == '__main__':
    unittest.main()
