"""Tests of tools/placement_check. Run: python -I -m unittest discover -s tools/placement_check -v

The geometry and verdict tests use small hand-made scenes and need only NumPy. The control-point test reads
the client archive and runs only when WILDSTAR_CLIENT_INDEX names a build 16042 ClientData.index.
"""

import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import numpy as np  # noqa: E402

import placement_check as pc  # noqa: E402
import units  # noqa: E402
from geometry import Patch, Scene, look, spots  # noqa: E402


def square(y, size=10.0, src=0, flip=False):
    """Two triangles of a level square at height y around the origin, facing up (or down)."""
    a, b, c, d = (-size, y, -size), (size, y, -size), (size, y, size), (-size, y, size)
    tris = [(a, d, c), (a, c, b)] if not flip else [(a, c, d), (a, b, c)]
    return [list(t) for t in tris], [src, src]


def box(lo, hi, src):
    """A closed box prop: twelve triangles, normals out."""
    (x0, y0, z0), (x1, y1, z1) = lo, hi
    p = [(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1), (x0, y1, z0), (x1, y1, z0), (x1, y1, z1), (x0, y1, z1)]
    quads = [(0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    tris = []
    for a, b, c, d in quads:
        tris += [(p[a], p[b], p[c]), (p[a], p[c], p[d])]
    return [list(t) for t in tris], [src] * 12


def patch(*parts, names=None):
    faces = np.array([t for f, _ in parts for t in f], float)
    ids = np.array([i for _, s in parts for i in s], np.int64)
    return Patch(faces, ids, names or {7: 'Art/Prop/crate.m3'})


def judge(p, pos):
    u = {'pos': pos}
    seen = look(p, pos)
    found = spots(p, pos) if pc.suspect(u, seen) else []
    return pc.verdict(u, seen, found[0] if found else None)


class Verdicts(unittest.TestCase):
    def test_a_unit_on_the_ground_is_fine(self):
        self.assertEqual(judge(patch(square(0.0)), (0.0, 0.0, 0.0))[0], 'fine')

    def test_a_unit_two_metres_up_floats(self):
        v, why = judge(patch(square(0.0)), (0.0, 2.0, 0.0))
        self.assertEqual(v, 'floating')
        self.assertIn('2.00 m above the floor', why)

    def test_a_unit_just_over_the_ground_is_fine(self):
        self.assertEqual(judge(patch(square(0.0)), (0.0, 0.9, 0.0))[0], 'fine')

    def test_a_unit_half_a_metre_under_the_ground_is_sunk(self):
        self.assertEqual(judge(patch(square(0.0)), (0.0, -0.5, 0.0))[0], 'sunk')

    def test_a_unit_buried_a_metre_under_the_ground_is_sunk_not_fine(self):
        p = patch(square(0.0))
        for y in (-0.65, -1.0, -1.4):
            v, why = judge(p, (0.0, y, 0.0))
            self.assertEqual(v, 'sunk', (y, why))
        self.assertEqual(judge(p, (0.0, -3.0, 0.0))[0], 'no surface', 'deeper than the check looks')

    def test_a_unit_with_no_readable_ground_under_a_surface_a_metre_over_it_is_sunk_though_a_spot_lies_by(self):
        # the surface a metre up is also the nearest standing spot, so the "ground not readable" exception must not
        # excuse a unit that is buried under it
        v, why = judge(patch(square(1.0)), (0.0, 0.0, 0.0))
        self.assertEqual(v, 'sunk', why)

    def test_a_unit_inside_a_crate_is_inside_a_prop_and_gets_a_spot_beside_it(self):
        p = patch(square(0.0), box((-1, 0, -1), (1, 1.5, 1), 7))
        v, why = judge(p, (0.0, 0.0, 0.0))
        self.assertEqual(v, 'inside a prop')
        self.assertIn('crate.m3', why)
        spot = spots(p, (0.0, 0.0, 0.0))[0]
        self.assertGreater(spot[0], 1.0, 'the nearest free spot is off the crate, more than a metre away')

    def test_a_unit_inside_an_invisible_collision_volume_is_told_apart_from_a_prop(self):
        names = {7: 'Art/Prop/Collision/collision_cube_equal_000.m3', 8: 'Art/Prop/crate.m3'}
        alone = patch(square(0.0), box((-1, 0, -1), (1, 1.5, 1), 7), names=names)
        self.assertEqual(judge(alone, (0.0, 0.0, 0.0))[0], 'inside a collision volume')
        both = patch(square(0.0), box((-1, 0, -1), (1, 1.5, 1), 7), box((-0.5, 0, -0.5), (0.5, 1, 0.5), 8), names=names)
        v, why = judge(both, (0.0, 0.0, 0.0))
        self.assertEqual(v, 'inside a prop', 'a visible prop around the unit still counts as a prop')
        self.assertIn('crate.m3', why)

    def test_a_unit_far_below_a_platform_with_an_inner_face_is_not_inside_it(self):
        # a closed platform 30 m up plus one inner face: three crossings above the unit, none below
        p = patch(square(0.0), box((-2, 30, -2), (2, 31, 2), 7), (square(30.5, 2.0, 7)[0], [7, 7]))
        self.assertEqual(judge(p, (0.0, 0.0, 0.0))[0], 'fine')

    def test_a_unit_on_a_crate_floats_over_nothing_but_stands_on_its_top(self):
        p = patch(square(0.0), box((-1, 0, -1), (1, 1.5, 1), 7))
        self.assertEqual(judge(p, (0.0, 1.5, 0.0))[0], 'fine')

    def test_a_unit_over_a_hole_has_no_surface(self):
        self.assertEqual(judge(patch(square(-50.0, size=2.0)), (8.0, 0.0, 8.0))[0], 'no surface')

    def test_a_downward_face_is_no_floor(self):
        self.assertEqual(judge(patch(square(0.0, flip=True)), (0.0, 0.0, 0.0))[0], 'no surface')


class BoundUnits(unittest.TestCase):
    def check(self, prop, at=(0.0, 0.0, 0.0), retail=False):
        faces, ids = [np.concatenate(v) for v in zip(square(0.0), box((-1, 0, -1), (1, 1.5, 1), 7),
                                                     box((3, 0, 3), (5, 1.5, 5), 8))]
        lo, hi = np.full(3, -20.0), np.full(3, 20.0)

        class Client:
            origins = {7: (0.0, 0.7, 0.0), 8: (4.0, 0.0, 4.0), 9: (0.0, 0.7, 0.0)}

            def scene(self, world, lower, upper):
                return (Scene(faces.astype(float), ids.astype(np.int64), lo, hi),
                        {7: 'a/crate.m3', 8: 'a/crate.m3', 9: 'a/door.m3'}, [])
        unit = {'id': 'a#0', 'source': 'a', 'world': 1, 'creature': 2, 'pos': list(at), 'label': '', 'prop': prop,
                'retail': retail}
        return pc.check_world(Client(), 1, [unit], {})[0]['verdict']

    def test_a_unit_drawn_in_place_of_a_prop_is_not_inside_it(self):
        self.assertEqual(self.check(None), 'inside a prop')
        self.assertEqual(self.check(7), 'fine')

    def test_a_bound_unit_inside_another_prop_is_still_a_fault(self):
        self.assertEqual(self.check(7, (4.0, 0.0, 4.0)), 'inside a prop')

    def test_a_unit_at_its_own_props_origin_is_right_whatever_is_around_it(self):
        """The panel of an elevator is set into the elevator's door, and a door's origin lies below its floor."""
        self.assertEqual(self.check(None, (0.0, 0.7, 0.0)), 'inside a prop')
        self.assertEqual(self.check(9, (0.0, 0.7, 0.0)), 'fine')
        self.assertEqual(self.check(9, (0.0, 0.7, 0.3)), 'inside a prop', 'beside its prop it is judged like any unit')

    def test_only_a_floating_unit_is_excused_by_a_height_seen_in_retail(self):
        self.assertEqual(self.check(None, (-4.0, 3.0, -4.0)), 'floating')
        self.assertEqual(self.check(None, (-4.0, 3.0, -4.0), retail=True), 'fine')
        self.assertEqual(self.check(None, (-4.0, 5.0, -4.0), retail=True), 'floating', 'too high to be a hover of retail')
        self.assertEqual(self.check(None, retail=True), 'inside a prop')
        self.assertEqual(self.check(None, (-4.0, -1.0, -4.0), retail=True), 'sunk')


class Units(unittest.TestCase):
    def write(self, root, path, doc):
        full = os.path.join(root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        json.dump(doc, open(full, 'w'))

    def test_every_source_is_read_and_captured_data_is_not(self):
        with tempfile.TemporaryDirectory() as root:
            d = units.DATA
            self.write(root, d + 'designed_spawns.json', {'spawns': [
                {'world_id': 22, 'creature_id': 1, 'position': [1, 2, 3], 'active_prop_id': 7}]})
            self.write(root, d + 'designed_scenery.json', {'spawns': [
                {'world_id': 22, 'creature_id': 2, 'position': [1, 2, 3]}]})
            self.write(root, d + 'designed_live_event_spawns.json', {'events': {'winterfest': {'spawns': [
                {'world_id': 51, 'creature_id': 3, 'position': [4, 5, 6]}]}}})
            self.write(root, d + 'designed_spawn_moves.json', {'moves': [
                {'world_id': 51, 'creature_id': 4, 'from': [0, 0, 0], 'to': [7, 8, 9]}]})
            self.write(root, d + 'creature_spawns.json', {'zone_spawns': [
                {'world_id': 22, 'creature_spawns': [{'creature_id': 9, 'position': [0, 0, 0]}]}]})
            self.write(root, d + 'instances/a.json', {'world_id': 3094, 'spawns': [
                {'id': 'x', 'creature_id': {'normal': 5}, 'position': [1, 1, 1]},
                {'id': 'no creature', 'position': [2, 2, 2]}],
                'instances': [{'world_id': 3095, 'doors': [{'creature_id': 6, 'position': [3, 3, 3]}]}]})
            got = units.collect(units.working_tree(root))
        self.assertEqual(sorted((u['source'], u['world'], u['creature']) for u in got), [
            ('designed_scenery', 22, 2), ('designed_spawns', 22, 1), ('instances/a.json', 3094, 5),
            ('instances/a.json', 3095, 6), ('live_event:winterfest', 51, 3), ('spawn_moves', 51, 4)])
        self.assertEqual([u['source'] for u in got if u['prop']], ['designed_spawns'], 'the prop a unit stands for')
        moved = next(u for u in got if u['source'] == 'spawn_moves')
        self.assertEqual(moved['pos'], [7.0, 8.0, 9.0], 'a moved unit is checked where it is moved to')

    def test_an_entrance_is_drawn_in_place_of_the_prop_of_the_unit_it_names(self):
        with tempfile.TemporaryDirectory() as root:
            d = units.DATA
            self.write(root, d + 'designed_scenery.json', {'spawns': [
                {'world_id': 22, 'creature_id': 2, 'position': [1, 2, 3], 'active_prop_id': 7}]})
            self.write(root, d + 'creature_spawns.json', {'zone_spawns': [{'world_id': 51, 'creature_spawns': [
                {'creature_id': 9, 'position': [4, 5, 6], 'active_prop_id': 8}]}]})
            self.write(root, d + 'instances/a.json', {'world_id': 3094, 'entrances': [
                {'world_id': 22, 'creature_id': 2, 'position': [1, 2, 3]},
                {'world_id': 51, 'creature_id': 9, 'position': [4, 5, 6]},
                {'world_id': 51, 'creature_id': 9, 'position': [4, 5, 9]}],
                'doors': [{'creature_id': 6, 'position': [3, 3, 3], 'active_prop_id': 10}]})
            got = units.collect(units.working_tree(root))
        self.assertEqual([(u['source'], u['world'], u['prop']) for u in got], [
            ('designed_scenery', 22, 7), ('instances/a.json', 22, 7), ('instances/a.json', 51, 8),
            ('instances/a.json', 51, None), ('instances/a.json', 3094, 10)])

    def test_a_height_is_retails_only_when_it_was_seen_there_and_is_sent(self):
        seen = {'creature_id': 1, 'position': [1, 2, 3], 'keep_height': True, 'provenance': 'reference'}
        rows = [seen, dict(seen, provenance='guess'), dict(seen, provenance='derived'), dict(seen, keep_height=False),
                dict(seen, height={'provenance': 'derived'}), dict(seen, position=[4, 5, 6], in_prop=7)]
        with tempfile.TemporaryDirectory() as root:
            self.write(root, units.DATA + 'instances/a.json', {'world_id': 1, 'spawns': rows})
            got = units.collect(units.working_tree(root))
        self.assertEqual([u['retail'] for u in got], [True, False, False, False, False, True])
        self.assertEqual([u['prop'] for u in got], [None] * 5 + [7], 'the prop a unit is set into')

    def test_a_unit_counts_as_changed_only_when_it_moves(self):
        a = {'world': 51, 'creature': 1, 'pos': [1.0, 2.0, 3.0]}
        self.assertEqual(units.key(a), units.key(dict(a, pos=[1.001, 2.0, 3.0])))
        self.assertNotEqual(units.key(a), units.key(dict(a, pos=[1.0, 2.5, 3.0])))

    def test_a_unit_bound_to_another_prop_is_checked_again(self):
        a = {'world': 51, 'creature': 1, 'pos': [1.0, 2.0, 3.0], 'prop': 7}
        self.assertEqual(units.changed([a], [dict(a)]), [])
        for now in (dict(a, prop=8), dict(a, prop=None), dict(a, pos=[1.0, 2.5, 3.0]), dict(a, retail=True)):
            self.assertEqual(units.changed([now], [a]), [now])


class Baseline(unittest.TestCase):
    def result(self, world, verdict, pos=(1.0, 2.0, 3.0)):
        return {'source': 'designed_spawns', 'world': world, 'creature': 5, 'pos': list(pos), 'verdict': verdict,
                'judged': True}

    def test_a_finding_in_the_baseline_is_known_and_a_new_one_is_not(self):
        with tempfile.TemporaryDirectory() as root:
            path = os.path.join(root, 'baseline.json')
            pc.write_baseline(path, [self.result(51, 'floating'), self.result(51, 'fine', (9, 9, 9))], {51})
            known = pc.load_baseline(path)
            self.assertIn(pc.baseline_key(self.result(51, 'floating', (1.001, 2.0, 3.0))), known)
            self.assertNotIn(pc.baseline_key(self.result(51, 'sunk')), known, 'another verdict is a new finding')
            self.assertNotIn(pc.baseline_key(self.result(51, 'floating', (1.0, 2.5, 3.0))), known, 'a moved unit')
            self.assertEqual(len(known), 1, 'a fine unit is not recorded')

    def test_a_unit_nobody_could_read_is_a_finding_but_a_fine_or_unjudged_one_is_not(self):
        unread = dict(self.result(51, 'unknown'), judged=False)
        self.assertTrue(pc.is_finding(unread), 'a new unreadable unit fails the check')
        self.assertFalse(pc.is_finding(self.result(51, 'fine')))
        self.assertFalse(pc.is_finding(dict(self.result(51, 'floating'), judged=False)), 'a light or a flyer')
        with tempfile.TemporaryDirectory() as root:
            path = os.path.join(root, 'baseline.json')
            pc.write_baseline(path, [unread], {51})
            self.assertIn(pc.baseline_key(unread), pc.load_baseline(path))

    def test_writing_replaces_only_the_worlds_checked(self):
        with tempfile.TemporaryDirectory() as root:
            path = os.path.join(root, 'baseline.json')
            pc.write_baseline(path, [self.result(51, 'floating'), self.result(22, 'sunk')], {51, 22})
            pc.write_baseline(path, [], {51})
            self.assertEqual({k[1] for k in pc.load_baseline(path)}, {22})

    def test_the_baseline_holds_only_our_unit_ids_and_verdicts(self):
        path = os.path.join(HERE, 'baseline.json')
        if not os.path.exists(path):
            self.skipTest('no baseline.json yet')
        for f in json.load(open(path))['findings']:
            self.assertEqual(set(f), {'source', 'world', 'creature', 'position', 'verdict'}, f)
            self.assertIn(f['verdict'], (set(pc.VERDICTS) | {'unknown'}) - {'fine'}, f)


class Controls(unittest.TestCase):
    def test_the_control_file_holds_only_our_positions_and_verdicts(self):
        doc = json.load(open(os.path.join(HERE, 'controls.json')))
        for c in doc['controls']:
            self.assertEqual(set(c) - {'world', 'creature', 'label', 'position', 'expect'}, set(), c['label'])
            self.assertIn(c['expect'], pc.VERDICTS, c['label'])

    @unittest.skipUnless(os.environ.get('WILDSTAR_CLIENT_INDEX'), 'needs build 16042 (WILDSTAR_CLIENT_INDEX)')
    def test_every_control_point_comes_out_as_listed(self):
        from geometry import Geometry
        controls = json.load(open(os.path.join(HERE, 'controls.json')))['controls']
        with Geometry(os.environ['WILDSTAR_CLIENT_INDEX']) as geo:
            runs = pc.run_controls(geo, controls, {c['world'] for c in controls}, {})
        wrong = ['%s: expected %s, got %s (%s)' % (c['label'], c['expect'], c['verdict'], c['why'])
                 for _, cs in runs.values() for c in cs if not c['passed']]
        self.assertEqual(wrong, [])


if __name__ == '__main__':
    unittest.main()
