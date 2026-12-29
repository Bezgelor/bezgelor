"""Tests of tools/placement_check. Run: python -I -m unittest discover -s tools/placement_check -v

The geometry and verdict tests use small hand-made scenes and need only NumPy. The control-point test reads
the client archive and runs only when WILDSTAR_CLIENT_INDEX names a build 16042 ClientData.index.
"""

import json
import os
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import numpy as np  # noqa: E402

import placement_check as pc  # noqa: E402
import units  # noqa: E402
import geometry  # noqa: E402
from geometry import Geometry, Patch, Scene, Unread, look, spots  # noqa: E402
from ground import blend  # noqa: E402
from placements import Placement  # noqa: E402
from world_geometry import UncertainRotation  # noqa: E402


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


def judge(p, pos, **unit):
    u = dict(unit, pos=pos)
    seen = look(p, pos)
    found = spots(p, pos) if pc.suspect(u, seen) else []
    return pc.verdict(u, seen, found[0] if found else None)


class Verdicts(unittest.TestCase):
    def test_a_unit_on_the_ground_is_fine(self):
        self.assertEqual(judge(patch(square(0.0)), (0.0, 0.0, 0.0))[0], 'fine')

    def test_a_unit_three_metres_up_floats(self):
        v, why = judge(patch(square(0.0)), (0.0, 3.0, 0.0))
        self.assertEqual(v, 'floating')
        self.assertIn('3.00 m above the floor', why)

    def test_a_unit_just_over_the_ground_is_fine(self):
        self.assertEqual(judge(patch(square(0.0)), (0.0, 0.9, 0.0))[0], 'fine')

    def test_a_unit_half_a_metre_under_the_ground_is_sunk(self):
        self.assertEqual(judge(patch(square(0.0)), (0.0, -0.5, 0.0))[0], 'sunk')

    def test_a_unit_buried_a_metre_under_the_ground_is_sunk_not_fine(self):
        p = patch(square(0.0))
        for y in (-0.65, -1.0, -1.4):
            v, why = judge(p, (0.0, y, 0.0))
            self.assertEqual(v, 'sunk', (y, why))

    def test_a_unit_deep_under_the_terrain_is_sunk_with_or_without_a_far_floor_below(self):
        v, why = judge(patch(square(0.0)), (0.0, -3.0, 0.0))
        self.assertEqual(v, 'sunk', why)
        far = patch(square(0.0), square(-20.0, src=-5))
        v, why = judge(far, (0.0, -3.0, 0.0))
        self.assertEqual(v, 'sunk', why)
        self.assertIn('3.00 m below the terrain', why)

    def test_a_unit_in_a_cave_under_the_terrain_is_judged_by_the_cave(self):
        cave = patch(square(0.0), square(-8.0, src=-5))
        self.assertEqual(judge(cave, (0.0, -8.0, 0.0))[0], 'fine')
        self.assertEqual(judge(cave, (0.0, -5.5, 0.0))[0], 'floating', 'nearer to the cave floor than to the ground')

    def test_terrain_far_over_a_hall_does_not_bury_a_unit_in_it(self):
        ground = patch(square(0.0))
        self.assertEqual(judge(ground, (0.0, -9.9, 0.0))[0], 'sunk')
        self.assertEqual(judge(ground, (0.0, -37.0, 0.0))[0], 'no surface')

    def test_a_building_floor_over_a_unit_is_not_the_terrain(self):
        house = patch(square(0.0, src=-5))
        self.assertEqual(judge(house, (0.0, -3.0, 0.0))[0], 'no surface')

    def test_a_unit_up_to_two_metres_over_the_terrain_is_lowered_onto_it(self):
        self.assertEqual(judge(patch(square(0.0)), (0.0, 1.9, 0.0))[0], 'fine')
        self.assertEqual(judge(patch(square(0.0)), (0.0, 2.1, 0.0))[0], 'floating')
        self.assertEqual(judge(patch(square(0.0)), (0.0, 1.9, 0.0), keep_height=True)[0], 'floating')
        self.assertEqual(judge(patch(square(0.0, src=-5)), (0.0, 1.9, 0.0))[0], 'floating', 'a building floor')

    def test_a_unit_that_does_not_walk_is_not_lowered(self):
        for how in ('tipped', 'off_ground'):
            self.assertEqual(judge(patch(square(0.0)), (0.0, 1.9, 0.0), **{how: True})[0], 'floating', how)

    def test_a_lowered_unit_in_a_scene_with_an_unreadable_piece_is_unknown(self):
        faces, ids = square(0.0)
        scene = Scene(np.array(faces, float), np.array(ids, np.int64), [-10] * 3, [10] * 3)

        class Geo:
            bad = []

            def scene(self, *_):
                return scene, {}, self.bad

        unit = {'creature': 1, 'pos': [0.0, 1.5, 0.0]}
        geo = Geo()
        self.assertEqual(pc.check_world(geo, 1, [unit], {})[0]['verdict'], 'fine')
        geo.bad = [Unread('Art/house.m3', 'unreadable')]
        got = pc.check_world(geo, 1, [unit], {})[0]
        self.assertEqual((got['verdict'], got['judged']), ('unknown', False), 'the floor may be the missing piece')
        self.assertIn('house.m3', got['why'])

    def test_a_piece_that_cannot_reach_the_unit_leaves_it_judged(self):
        faces, ids = square(0.0)
        scene = Scene(np.array(faces, float), np.array(ids, np.int64), [-10] * 3, [10] * 3)
        geo = mock.Mock()
        unit = {'creature': 1, 'pos': [0.0, 3.0, 0.0]}
        for x, want in ((60.0, 'floating'), (11.0, 'unknown')):
            # (5 m round its centre, and the unit's own 7 m)
            geo.scene.return_value = scene, {}, [Unread('Art/beam.m3', 'uncertain rotation', (x, 0.0, 0.0), 5.0)]
            self.assertEqual(pc.check_world(geo, 1, [unit], {})[0]['verdict'], want, x)

    def test_hovering_and_swimming_creatures_are_known_from_their_flags(self):
        with tempfile.TemporaryDirectory() as data, mock.patch.dict(os.environ, {'BEZGELOR_DATA_DIR': data}):
            self.assertIsNone(pc.creatures())
            rows = [{'ID': 1, 'flags': 0, 'description': 'a'}, {'ID': 2, 'flags': 0x1000},
                    {'ID': 3, 'flags': 0x1000, 'creature2ArcheTypeId': 29}, {'ID': 4, 'flags': 0x200}]
            with open(os.path.join(data, 'creatures_part1.json'), 'w') as f:
                json.dump({'creature2': rows}, f)
            names, off_ground = pc.creatures()
        self.assertEqual((names[1], off_ground), ('a', {2, 4}))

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


CHAIR = ((1, 'chair.m3', 1.0, (0.0, 0.0, 9.0), (0.0, 0.0, 0.0, 1.0)),)


class Decoration(unittest.TestCase):
    """A plug of 2 by 1 map cells laid on a city of flat ground: `Geometry` over made-up maps and tables."""
    ROW = {'world_id': 1, 'socket_id': 5, 'plug_id': 9, 'flags': 63, 'area': [0, 0, 64, 32]}
    TABLES = {'world': {9: {'chunkBounds00': 100, 'chunkBounds01': 200, 'chunkBounds02': 102, 'chunkBounds03': 201,
                            'plugAverageHeight': 8000}},
              'worldsocket': {5: {'bounds0': 1024, 'bounds1': 1024, 'bounds2': 1026, 'bounds3': 1025,
                                  'averageHeight': 8080}}}

    def scene(self, flags, broken=None, house=False):
        """The city's ground is at 0 m, the plug's at 6 m; its weight is 1 for x under 32 and 0 beyond."""
        geo = Geometry.__new__(Geometry)
        geo.maps = mock.Mock()
        geo._resolve = lambda path, dressing: (('a.i3', 'b.i3'), CHAIR)
        geo.maps.tiles = {1: {(64, 64): 'city'}, 9: {(6, 12): 'plugs'}}.get
        grid = np.full((17, 17), 16384)
        cells = {'city': [(0, grid, None), (1, grid, None), (2, grid, None)],
                 'plugs': [(8 * 16 + 4, grid + 48 - 80, np.ones((17, 17))),
                           (8 * 16 + 5, grid + 48 - 80, np.zeros((17, 17)))]}

        def prop(uid, name, x, z, cells, flags=0):
            return Placement(uid, name, 0, ((1.0, (x, 0.0, z), (0.0, 0.0, 0.0, 1.0)),), cells, flags)
        shift = (-924 * 32.0, -824 * 32.0)
        props = {'city': [prop(7, 'lamp.m3', 20, 20, (1024, 1024, 1025, 1025), 2),
                          prop(8, 'bench.m3', 10, 20, (1024, 1024, 1025, 1025)),
                          prop(9, 'far_lamp.m3', 80, 20, (1026, 1024, 1027, 1025), 2),
                          prop(10, 'west_lamp.m3', -5, 20, (1023, 1024, 1024, 1025), 2)],
                 'plugs': [prop(8, 'tree.m3', 5 + shift[0], 5 + shift[1], (100, 200, 101, 201)),
                           prop(6, 'next_door.m3', 90 + shift[0], 5 + shift[1], (102, 200, 103, 201))]}
        if house:
            props['plugs'].append(prop(8, 'house.dgn', 40 + shift[0], 5 + shift[1], (101, 200, 102, 201)))
        crate = np.array(box((-1, 0, -1), (1, 9, 1), 0)[0], float)

        def asset(name):
            if name == broken:
                raise UncertainRotation(np.array([5.0 + shift[0], 0.0, 5.0 + shift[1]]), 2.0)
            return [crate] if name.endswith(('.m3', '.i3')) else name
        with mock.patch.object(geometry.ground, 'cells', cells.get), \
                mock.patch.object(geometry, 'nearby', lambda data, lo, hi: props[data]), \
                mock.patch.object(geo, '_asset', asset), \
                mock.patch.object(geo, 'rows', self.TABLES.get):
            return geo.scene(1, [-10, -50, -10], [100, 50, 40], [dict(self.ROW, flags=flags)] if flags else [])

    def judge(self, flags, pos):
        scene, names, bad = self.scene(flags)
        self.assertEqual(bad, [])
        return judge(Patch(scene.faces, scene.ids, names), pos)[0]

    def names(self, flags):
        scene, names, _ = self.scene(flags)
        return sorted(names[i] for i in set(scene.ids.tolist()) - {0})

    def test_the_place_is_the_rule_of_the_two_rows(self):
        plug = {'chunkBounds00': 67, 'chunkBounds01': 52, 'chunkBounds02': 77, 'chunkBounds03': 59,
                'plugAverageHeight': 8188}
        socket = {'bounds0': 1142, 'bounds1': 958, 'bounds2': 1152, 'bounds3': 965, 'averageHeight': 9831}
        self.assertEqual(list(geometry.Laid(self.ROW, plug, socket).shift), [34400.0, 205.375, 28992.0])

    def test_its_ground_counts_by_its_weight(self):
        self.assertEqual(self.judge(63, (15.0, 6.0, 15.0)), 'fine')
        self.assertEqual(self.judge(63, (15.0, 0.0, 15.0)), 'sunk')
        self.assertEqual(self.judge(63, (45.0, 0.0, 15.0)), 'fine', 'weight 0: the city as it was')
        self.assertEqual(self.judge(63, (75.0, 0.0, 15.0)), 'fine', 'outside the rectangle')

    def test_a_half_weight_is_half_way_and_a_hole_is_blended_too(self):
        got = blend(np.array([16384, 16384, 16384]), np.array([16384 + 48, 16384, 0x8000 | 16384]),
                    np.array([.5, 0, 1]), 8)
        self.assertEqual(got.tolist(), [16384 + 28, 16384, 0x8000 | 16392])

    def test_without_the_ground_flag_the_citys_ground_stays(self):
        self.assertEqual(self.judge(62, (15.0, 0.0, 15.0)), 'fine')

    def test_its_props_come_and_the_citys_marked_ones_on_its_cells_go(self):
        self.assertEqual(self.names(0), ['bench.m3', 'far_lamp.m3', 'lamp.m3', 'west_lamp.m3'])
        self.assertEqual(self.names(63), ['bench.m3', 'far_lamp.m3', 'tree.m3', 'west_lamp.m3'])
        self.assertEqual(self.names(63 - 16), ['bench.m3', 'far_lamp.m3', 'lamp.m3', 'west_lamp.m3'])
        self.assertEqual(self.judge(62, (5.0, 11.0, 5.0)), 'inside a prop', '10 m up with the socket')

    def test_props_of_both_maps_with_one_number_are_told_apart_and_a_building_is_no_prop(self):
        scene, names, _ = self.scene(63, house=True)
        ids = {names[i]: i for i in set(scene.ids.tolist()) - {0}}
        self.assertEqual(sorted(ids), ['bench.m3', 'chair.m3', 'far_lamp.m3', 'house.dgn', 'tree.m3', 'west_lamp.m3'])
        self.assertEqual([n for n, i in ids.items() if i < 0], ['house.dgn'])

    def test_an_unread_part_of_a_building_leaves_its_other_parts_there(self):
        scene, names, (bad,) = self.scene(63, house=True, broken='a.i3')
        self.assertEqual(bad.name, 'a.i3')
        there = [names[i] for i in scene.ids.tolist() if i]
        self.assertEqual((there.count('house.dgn'), there.count('chair.m3')), (12, 12))

    def test_an_unread_piece_of_a_plug_is_told_where_it_is_laid(self):
        _, _, (bad,) = self.scene(63, broken='tree.m3')
        self.assertEqual((bad.name, bad.center.tolist(), bad.radius), ('tree.m3', [5.0, 10.0, 5.0], 2.0))


class Worlds(unittest.TestCase):
    """`check_world` over a made-up scene."""

    def check(self, *units, scene=None):
        seen = []

        def flat(world, lower, upper, plugs):
            seen.append(plugs)
            part = square(-float(sum(p['plug_id'] for p in plugs)), 40)
            return Scene(np.array(part[0], float), np.array(part[1]), lower, upper), {}, []
        geo = mock.Mock(scene=scene or flat)
        todo = [dict({'world': 1, 'creature': 5, 'pos': [1.0, 0.0, 1.0], 'keep_height': True}, **u) for u in units]
        return pc.check_world(geo, 1, todo, {}), seen

    def test_units_of_one_place_are_judged_each_with_the_plugs_of_their_event(self):
        plug = {'socket_id': 5, 'plug_id': 3, 'flags': 63}
        got, seen = self.check({}, {'plugs': [plug]}, {'plugs': [dict(plug, plug_id=0)]})
        self.assertEqual(sorted(r['verdict'] for r in got), ['fine', 'fine', 'floating'])
        self.assertEqual(sorted(len(p) for p in seen), [0, 1, 1])

    def test_a_creature_that_floats_on_purpose_is_fine_in_the_air_but_not_in_a_prop(self):
        got, _ = self.check(*[{'creature': c, 'pos': [1.0, 6.0, 1.0]} for c in (72269, 72283, 5)])
        self.assertEqual([r['verdict'] for r in got], ['fine', 'fine', 'floating'])
        self.assertTrue(all(r['judged'] for r in got))

        def crate(world, lower, upper, plugs):
            parts = square(0.0, 40), box((-5, 1, -5), (7, 12, 7), 9)
            return Scene(np.array(parts[0][0] + parts[1][0], float), np.array(parts[0][1] + parts[1][1]),
                         lower, upper), {9: 'crate.m3'}, []
        got, _ = self.check({'creature': 72269, 'pos': [1.0, 6.0, 1.0]}, scene=crate)
        self.assertEqual(got[0]['verdict'], 'inside a prop')


class BoundUnits(unittest.TestCase):
    def check(self, prop, at=(0.0, 0.0, 0.0), retail=False):
        faces, ids = [np.concatenate(v) for v in zip(square(0.0), box((-1, 0, -1), (1, 1.5, 1), 7),
                                                     box((3, 0, 3), (5, 1.5, 5), 8))]
        lo, hi = np.full(3, -20.0), np.full(3, 20.0)

        class Client:
            origins = {7: (0.0, 0.7, 0.0), 8: (4.0, 0.0, 4.0), 9: (0.0, 0.7, 0.0)}

            def scene(self, world, lower, upper, plugs):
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

    def test_the_height_and_prop_marks_of_an_entry_are_read(self):
        with tempfile.TemporaryDirectory() as root:
            at = {'world_id': 22, 'creature_id': 1, 'position': [1, 2, 3]}
            self.write(root, units.DATA + 'designed_spawns.json', {'spawns': [
                at, dict(at, keep_height=True), dict(at, role='display'), dict(at, active_prop_id=77),
                dict(at, roll=-90.0)]})
            self.write(root, units.DATA + 'instances/a.json', {'world_id': 3, 'spawns': [
                dict(at, world_id=3, keep_height=True, active_prop_id=78)]})
            got = units.collect(units.working_tree(root))
        self.assertEqual([(u['keep_height'], u['on_prop']) for u in got],
                         [(False, False), (True, False), (True, False), (False, True), (False, False), (True, True)])
        self.assertEqual([u['tipped'] for u in got], [False] * 4 + [True, False])
        self.assertTrue(pc.not_judged(got[3]))
        self.assertFalse(pc.not_judged(got[0]))

    def test_an_events_units_stand_as_they_do_with_its_decoration(self):
        plug = {'world_id': 22, 'socket_id': 5, 'plug_id': 9, 'flags': 63, 'area': [0, 0, 32, 32], 'units': [
            {'creature_id': 1, 'at': [1, 2, 3], 'gone': True}, {'creature_id': 2, 'at': [1, 2, 3], 'to': [1, 5, 3]}]}
        rows = [{'world_id': w, 'creature_id': c, 'position': p}
                for w, c, p in ((22, 1, [1, 2, 3]), (22, 2, [1.04, 2, 3]), (22, 1, [9, 2, 3]), (51, 1, [1, 2, 3]))]
        with tempfile.TemporaryDirectory() as root:
            self.write(root, units.DATA + 'designed_live_event_spawns.json', {'events': {'a': {'spawns': rows}}})
            before = units.collect(units.working_tree(root))
            self.write(root, units.DATA + 'designed_live_event_plugs.json', {'events': {'a': {'plugs': [plug]}}})
            got = units.collect(units.working_tree(root))
        self.assertEqual([(u['world'], u['creature'], u['pos'], bool(u.get('plugs'))) for u in got], [
            (22, 2, [1.0, 5.0, 3.0], True), (22, 1, [9.0, 2.0, 3.0], True), (51, 1, [1.0, 2.0, 3.0], False)])
        known = {units.key(u) for u in before}
        self.assertEqual([units.key(u) in known for u in got], [False, False, True],
                         'a unit under a new decoration is checked again')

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
            self.assertEqual(set(c) - {'world', 'creature', 'label', 'position', 'expect', 'event'}, set(), c['label'])
            self.assertIn(c['expect'], pc.VERDICTS, c['label'])

    @unittest.skipUnless(os.environ.get('WILDSTAR_CLIENT_INDEX'), 'needs build 16042 (WILDSTAR_CLIENT_INDEX)')
    def test_every_control_point_comes_out_as_listed(self):
        controls = pc.with_plugs(json.load(open(os.path.join(HERE, 'controls.json')))['controls'],
                                 units.working_tree())
        with Geometry(os.environ['WILDSTAR_CLIENT_INDEX']) as geo:
            runs = pc.run_controls(geo, controls, {c['world'] for c in controls}, {})
        wrong = ['%s: expected %s, got %s (%s)' % (c['label'], c['expect'], c['verdict'], c['why'])
                 for _, cs in runs.values() for c in cs if not c['passed']]
        self.assertEqual(wrong, [])


if __name__ == '__main__':
    unittest.main()
