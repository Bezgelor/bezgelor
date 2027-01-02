#!/usr/bin/env python3
"""Tests for generate.py (the quest vehicles' routes). Run:

    python3 -I tools/vehicle_routes/test_generate.py
"""
import math
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import generate as gen  # noqa: E402

TERRAIN = os.environ.get('BEZGELOR_TERRAIN_DIR') or os.path.join(gen.DATA_HOME, 'terrain')


class DesignedRoute(unittest.TestCase):
    def test_cruises_above_the_terrain_and_ends_over_both_ends(self):
        # A ridge 60 m high halfway between the vehicle and its destination.
        def height(x, z):
            return 60.0 if 140.0 <= x <= 160.0 else 0.0

        at, dest = (0.0, 0.0, 0.0), (300.0, 5.0, 0.0)
        points = gen.designed_points(at, dest, height)

        self.assertEqual(len(points), 31)
        self.assertEqual((points[0][0], points[0][2]), (0.0, 0.0))
        self.assertEqual((points[-1][0], points[-1][2]), (300.0, 0.0))
        for (x, y, z), (x2, _y2, z2) in zip(points, points[1:]):
            self.assertAlmostEqual(math.hypot(x2 - x, z2 - z), gen.STEP)
        # Never closer than CRUISE to the terrain within CLEARANCE of the line.
        for x, y, z in points:
            ground = max(height(x + dx, z) for dx in (-gen.CLEARANCE, 0.0, gen.CLEARANCE))
            self.assertGreaterEqual(y, ground + gen.CRUISE - 1e-6)
        # The ends are above the vehicle and the destination.
        self.assertGreaterEqual(points[0][1], at[1] + gen.CRUISE)
        self.assertGreaterEqual(points[-1][1], dest[1] + gen.CRUISE)
        # Smoothed: the climb to the ridge starts before it.
        self.assertGreater(points[10][1], gen.CRUISE)

    def test_off_the_map_no_route(self):
        self.assertIsNone(gen.designed_points((0.0, 0.0, 0.0), (100.0, 0.0, 0.0), lambda x, z: None))

    def test_destination_receiver_first_never_back_to_the_vehicle(self):
        goals = [('own marker', 1, (0.0, 0.0, 0.0), 3), ('next quest', 2, (9.0, 0.0, 0.0), 2),
                 ('later objective', 3, (5.0, 0.0, 0.0), 1), ('receiver', 4, (7.0, 0.0, 0.0), 0)]
        self.assertEqual(gen.designed_goal(goals)[0], 'receiver')
        self.assertEqual(gen.designed_goal(goals[:3])[0], 'later objective')
        self.assertEqual(gen.designed_goal(goals[:2])[0], 'next quest')
        self.assertIsNone(gen.designed_goal(goals[:1]))


class Speed(unittest.TestCase):
    class Tables:
        creatures = {1: {'creature2ModelInfoId': 9}, 2: {'creature2ModelInfoId': 0}}
        models = {9: {'ID': 9, 'runLand': 16.0, 'runAir': 12.0}}

    def test_on_the_ground_runland_in_the_air_runair(self):
        flat = lambda x, z: 100.0  # noqa: E731
        ground = [(0.0, 100.0, 0.0), (10.0, 100.4, 0.0), (20.0, 99.9, 0.0)]
        speed, basis = gen.route_speed(self.Tables, 1, ground, flat)
        self.assertEqual(speed, {'speed': 16.0, 'ground': True})
        self.assertIn('runLand 16', basis)
        air = [(x, y + 60.0, z) for x, y, z in ground]
        self.assertEqual(gen.route_speed(self.Tables, 1, air, flat)[0], {'speed': 12.0, 'ground': False})

    def test_the_median_ignores_a_tunnel_or_a_hole_in_the_terrain(self):
        # A city street's nodes off the heightmap (a tunnel, a bridge) don't make the route fly.
        height = lambda x, z: 4000.0 if x == 20.0 else (None if x == 30.0 else 0.0)  # noqa: E731
        points = [(0.0, 0.0, 0.0), (10.0, 0.2, 0.0), (20.0, 0.0, 0.0), (30.0, 0.0, 0.0), (40.0, 0.1, 0.0)]
        self.assertAlmostEqual(gen.above_ground(points, height), 0.05)
        self.assertTrue(gen.route_speed(self.Tables, 1, points, height)[0]['ground'])

    def test_no_terrain_or_no_model_no_speed(self):
        self.assertEqual(gen.route_speed(self.Tables, 1, [(0.0, 0.0, 0.0)], None), ({}, ''))
        self.assertEqual(gen.route_speed(self.Tables, 1, [(0.0, 0.0, 0.0)], lambda x, z: None), ({}, ''))
        self.assertEqual(gen.route_speed(self.Tables, 2, [(0.0, 0.0, 0.0)], lambda x, z: 0.0), ({}, ''))


class RideEnd(unittest.TestCase):
    class Tables:
        def __init__(self, spawns=(), locations=None):
            self.spawns = list(spawns)
            self.locations = locations or {}

        def location(self, wid):
            w = self.locations.get(wid)
            return (w['worldId'], gen.pos(w)) if w else None

        def receivers(self, _qid):
            return []

        def quest_objectives(self, _qid):
            return [1, 2]

        def markers(self, oid):
            return {1: [11], 2: [12]}[oid]

        next_quests = {}

    def test_a_ride_that_ends_in_the_air_lets_its_rider_off_at_the_last_numbered_node(self):
        def node(ordinal, event=0):
            return {'ordinal': ordinal, 'eventId': event, 'position0': 10.0 * ordinal, 'position1': 30.0,
                    'position2': 0.0}

        nodes = [node(0), node(1, 7), node(2), node(3, 1), node(4), node(5), node(6)]
        end = (50.0, 30.0, 0.0)
        self.assertEqual(gen.let_off(nodes, end, lambda x, z: 5.0), (1, (30.0, 5.0, 0.0), 25.0))
        # A platform's height over the terrain is an ordinary end, and so is one with no terrain known.
        self.assertIsNone(gen.let_off(nodes, end, lambda x, z: 16.0))
        self.assertIsNone(gen.let_off(nodes, end, None))
        self.assertIsNone(gen.let_off([node(i) for i in range(7)], end, lambda x, z: 5.0))

    def test_a_rider_is_never_set_down_under_the_terrain(self):
        # Two units a few metres off on the slope below the end, 9 and 12 m under it.
        t = self.Tables(spawns=[(51, 1, (4.0, 11.0, 0.0)), (51, 2, (9.0, 8.0, 0.0))])
        end = (0.0, 20.0, 0.0)
        self.assertEqual(gen.ground_under(t, 51, end, lambda x, z: 11.3), (0.0, 11.3, 0.0))
        # A platform the terrain does not know, and a world with no terrain file: the unit's height.
        self.assertEqual(gen.ground_under(t, 51, end, lambda x, z: 5.0), (0.0, 11.0, 0.0))
        self.assertEqual(gen.ground_under(t, 51, end, lambda x, z: None), (0.0, 11.0, 0.0))
        self.assertEqual(gen.ground_under(t, 51, end), (0.0, 11.0, 0.0))

    def test_a_marker_counts_in_its_own_circle(self):
        def at(radius):
            return {'worldId': 51, 'position0': 0.0, 'position1': 0.0, 'position2': 0.0, 'radius': radius}

        t = self.Tables(locations={11: at(1.0), 12: at(75.0)})
        self.assertEqual([(g[1], g[4]) for g in gen.targets(t, 51, 10587, 1)], [(11, gen.MARKER_RADIUS), (12, 75.0)])


class EndZone(unittest.TestCase):
    """A spline that ends far from every place the quest goes, in the receiver's own WorldZone (18515, quest 4930)."""

    class Tables:
        taxi_splines = entity_splines = ()
        locations = {1: {'worldZoneId': 979}, 2: {'worldZoneId': 975}}

        def __init__(self, ends):
            self.splines = {sid: {'worldId': 51} for sid in ends}
            self.nodes = {sid: [{'ordinal': i, 'position0': x, 'position1': 0.0, 'position2': 0.0}
                                for i, x in enumerate((start, start, end, end))]
                          for sid, (start, end) in ends.items()}

    RECEIVER = ('the receiver of 4930', 1, (1000.0, 0.0, 0.0), 0, 0.0)
    MARKER = ('a marker of objective 8156', 2, (5000.0, 0.0, 0.0), 3, 15.0)

    @staticmethod
    def zone(x, _z):
        return 979 if 850.0 < x < 2000.0 else 975 if x < 6000.0 else None

    def found(self, ends, zone=None, goals=(RECEIVER, MARKER)):
        return [(c['spline_id'], c['zone_id'])
                for c in gen.candidates(self.Tables(ends), 51, (0.0, 0.0, 0.0), goals, zone=zone)]

    def test_the_nearest_start_of_those_that_end_in_the_receivers_zone(self):
        # 3 ends in the zone of a marker, 4 off the map: neither is where the receiver is.
        ends = {1: (16.0, 1090.0), 2: (1.4, 896.0), 3: (0.5, 600.0), 4: (0.2, 7000.0)}
        self.assertEqual(self.found(ends, self.zone), [(2, 979), (1, 979)])
        self.assertEqual(self.found(ends), [])

    def test_one_that_ends_by_the_receiver_comes_before_them(self):
        self.assertEqual(self.found({1: (1.4, 896.0), 2: (20.0, 970.0)}, self.zone), [(2, None)])

    def test_the_zone_of_the_quests_receiver_only(self):
        self.assertEqual(self.found({1: (1.4, 896.0)}, self.zone, [('a later receiver', 1, (1000.0, 0.0, 0.0), 2, 0.0)]),
                         [])


@unittest.skipUnless(os.path.exists(os.path.join(gen.data_dir(None), 'Spline2.json')) and os.path.exists(TERRAIN),
                     'needs the client tables and the terrain')
class StingerToSkywatch(unittest.TestCase):
    def test_the_stinger_of_getting_out_alive_ends_in_skywatch(self):
        d = gen.data_dir(None)
        t = gen.Tables(d)
        worlds = {w['ID']: w for w in gen.load(d, 'World.json')}
        at = next(p for w, c, p in t.spawns if (w, c) == (51, 18515))
        found = gen.candidates(t, 51, at, gen.targets(t, 51, 4930, 8156), zone=gen.zone_for(51, TERRAIN, worlds))
        # (10717 and 10715, beside it: the two Stingers that fly along on the recordings)
        self.assertEqual([(c['spline_id'], c['zone_id']) for c in found], [(4758, 979), (10717, 979), (10715, 979)])

    def test_its_committed_record_is_the_recordings_ride(self):
        route = next(r for r in gen.read_json(gen.OUT)['vehicle_routes'] if r['creature_id'] == 18515)
        self.assertEqual((route['spline_ids'], route['speed'], route['from_start'], route['counts_at_end']),
                         ([4758], 15.0, True, True))
        # The rider drops from the spline's end to the ground of Skywatch.
        self.assertAlmostEqual(route['seat_height'], 3.6, places=1)
        self.assertEqual(route['provenance'], 'derived')


@unittest.skipUnless(os.path.exists(os.path.join(gen.data_dir(None), 'Spline2.json')), 'needs the client tables')
class RealData(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.built = gen.build(gen.data_dir(None), '/nonexistent')['vehicle_routes']
        routes = {r['creature_id']: r for r in cls.built}
        # (the rides back after a path mission belong to no quest)
        cls.mission_rides = {c: routes.pop(c) for c in gen.MISSION_RIDES}
        cls.routes = routes

    def test_every_1_15_quest_vehicle_has_its_spline(self):
        expected = {20169: 5470, 30875: 9066, 31734: 9447, 34026: 10208, 34027: 10209,
                    69653: 22053, 69654: 22091, 69655: 22092, 69791: 22113, 69795: 22114, 69796: 22115,
                    69943: 22144}
        self.assertEqual({c: r['spline_ids'] for c, r in self.routes.items() if c not in gen.TOURS},
                         {c: [s] for c, s in expected.items()})
        for r in self.routes.values():
            self.assertEqual(r['provenance'], 'derived')

    def test_a_vehicle_of_several_stands_flies_from_the_one_with_a_way(self):
        # Three Deadrock Patrol Copters; the first in the spawns has no spline by it.
        copter = self.routes[37464]
        self.assertEqual((copter['spline_ids'], copter['at']), ([11288], [1465.5, -997.28, -200.5]))

    def test_one_vehicle_takes_its_rider_in_the_air(self):
        taken = [r for r in self.routes.values() if r.get('taken_in_air') and 'hover_ms' not in r]
        self.assertEqual([(r['creature_id'], r['spline_ids'], r['speed'], r['objective_id'], r['passenger_spell4_id'])
                          for r in taken], [(58809, [20031], gen.OWN_TIMES, 13779, 69791)])

    def test_the_choppers_of_junction_snowshadow(self):
        # In: boarded on the pad, named by the step's reward pane alone. Out: seated by the scene, no unit of its own.
        chopper_in, chopper_out = self.routes[20221], self.routes[20367]
        self.assertEqual((chopper_in['spline_ids'], chopper_in['objective_id'], chopper_in.get('taken_in_air')),
                         ([5468], 7319, None))
        self.assertEqual((chopper_out['spline_ids'], chopper_out['objective_id'], chopper_out['hover_ms'], chopper_out['speed']),
                         ([17636], 7357, 2000, 28.3))

    def test_the_two_blimps_fly_to_a_camp_whose_marker_is_75_m_wide(self):
        self.assertEqual([self.routes[c]['spline_ids'] for c in (75500, 75504)], [[22896], [22897]])

    def test_the_starship_flies_as_its_recordings_show_it(self):
        ship = self.routes[27757]
        self.assertEqual((ship['spline_ids'], ship['speed'], ship['hover_ms'], ship['taken_in_air']),
                         ([7892], 55.0, 500, True))
        self.assertEqual((ship['quest_id'], ship['objective_id'], ship['provenance']), (6181, 9467, 'derived'))

    @unittest.skipUnless(os.path.isdir(TERRAIN), 'needs the terrain heights')
    def test_the_blimps_riders_are_let_off_in_the_air_a_guess(self):
        routes = {r['creature_id']: r for r in gen.build(gen.data_dir(None), TERRAIN)['vehicle_routes']}
        self.assertEqual({c: (r['let_off_event'], r['provenance']) for c, r in routes.items() if 'let_off_event' in r},
                         {20221: (2, 'reference'), 75500: (1, 'guess'), 75504: (1, 'guess')})
        self.assertEqual(routes[20169]['provenance'], 'derived')
        self.assertEqual([c for c, r in routes.items() if gen.LET_OFF_BASIS in r['basis']], [75500, 75504])

    def test_the_stinger_lands_at_tempest_refuge_not_on_the_camera_spline(self):
        stinger = self.routes[20169]
        x, y, z = stinger['destination']
        # Quest 4767's receiver, WorldLocation2 12912, at Tempest Refuge.
        self.assertLess(math.hypot(x - 5182.5, z + 2302.0), 30.0)
        self.assertNotIn('6560', stinger['basis'].split('Also matching')[0])

    def test_a_ride_ends_by_its_receiver_not_on_it(self):
        # Unused splines that start at their vehicle and end 39.0, 38.1 and 31.7 m from the receiver: the ship to
        # Gildgrass Airfield (6562) over its landing pad, the hoverbike and the mount of "Priorities" (5529, 5716).
        self.assertEqual({c: self.routes[c].get('spline_ids') for c in (29977, 25119, 25120) if c in self.routes},
                         {29977: [9513], 25119: [10591], 25120: [10590]})

    def test_the_vehicles_of_priorities_ride_as_recorded(self):
        for cid in (25119, 25120):
            route = self.routes[cid]
            self.assertEqual((route['speed'], route['from_start'], route['seat_height'], route['provenance']),
                             (30.0, True, 2.0, 'guess'), cid)

    def test_a_hovering_end_lands_on_the_units_ground(self):
        # 9066 ends 8.7 m above the Shrine of the Guardian: the captured 69093 stands on its ground, at -879.148.
        self.assertAlmostEqual(self.routes[30875]['destination'][1], -879.148, places=2)

    @unittest.skipUnless(os.path.isdir(TERRAIN), 'needs the terrain heights')
    def test_ground_routes_at_the_models_land_speed_flights_at_its_air_speed(self):
        routes = {r['creature_id']: r for r in gen.build(gen.data_dir(None), TERRAIN)['vehicle_routes']}
        speeds = {c: (r['speed'], r['ground']) for c, r in routes.items()}
        # The Stinger flies (runAir 30), and so does the Fire Suppressor, at the pace of its recordings; the Greenbough
        # Guardian walks (runLand 10); the hoverbikes and the tour Grinders and Hot Rods drive (model 1913, runLand 16).
        self.assertEqual(speeds[20169], (30.0, False))
        self.assertEqual(speeds[30875], (19.7, False))
        self.assertEqual(speeds[31734], (10.0, True))
        for cid in (34026, 34027, 69653, 69654, 69655, 69791, 69795, 69796):
            self.assertEqual(speeds[cid], (16.0, True), cid)

    def test_the_level_tells_the_two_lopp_caravans_apart(self):
        # 51507 "[Exiles] Ravel Spawn" and 51506 "[Dominion] Ravel Spawn" share their name, model and display.
        boarded = {c: (r['boarded_from'], r['spline_ids'], r['quest_id'], r['objective_id'])
                   for c, r in self.routes.items() if c in (51506, 51507)}
        self.assertEqual(boarded, {51506: (25417, [7050], 5669, 8437), 51507: (25221, [7009], 5669, 8437)})

    def test_the_caravan_kurg_is_the_yes_to_the_dealers_question(self):
        # 34531 has no spawn; the step of its quest (7006) is the talk to 35625, and Spell4 56766 asks and counts it.
        asked = {c: (r['boarded_from'], r['asked_by']) for c, r in self.routes.items() if 'asked_by' in r}
        self.assertEqual({c: a for c, a in asked.items() if c not in gen.TOURS},
                         {34531: (35625, 56766), 33559: (34088, 38238)})
        # Rio's ravenok, back from the race of Challenge 511, is no quest's.
        self.assertEqual(self.routes[33559]['spline_ids'], [10266])
        self.assertNotIn('quest_id', self.routes[33559])
        kurg = self.routes[34531]
        self.assertEqual((kurg['spline_ids'], kurg['objective_id']), ([10473], 12987))
        # As the recording has it, not the model's runLand 10.
        self.assertEqual((kurg['speed'], kurg['from_start']), (15.0, True))

    def test_the_ikthian_controls_send_a_disc_off_from_either_end(self):
        # Two copies of one unit: each disc starts at the one beside its spline.
        lower, upper = self.routes[36693], self.routes[36696]
        self.assertEqual((lower['boarded_from'], lower['spline_ids'], lower['at']),
                         (34958, [10535], [-1124.975, -739.411, -3566.684]))
        self.assertEqual((upper['boarded_from'], upper['spline_ids'], upper['at']),
                         (34958, [10536], [-966.927, -641.202, -3436.564]))
        self.assertEqual((lower['also_from'], upper.get('also_from')), ([30844], None))
        self.assertEqual((lower['also_quest_id'], lower['also_objective_id']), (6635, 10395))
        for route in (lower, upper):
            self.assertNotIn('quest_id', route)
            self.assertEqual(route['speed'], gen.OWN_TIMES)

    def test_two_hoverbikes_are_rides_of_no_quest(self):
        # Their questions name the WorldZone where the spline ends: the Gas 'n' Guzzle (1092), Grimveil Enclave (1577).
        free = {c: (r['boarded_from'], r['spline_ids']) for c, r in self.routes.items()
                if 'quest_id' not in r and 'asked_by' not in r and r['boarded_from'] != 34958}
        self.assertEqual(free, {54751: (20136, [5457]), 60248: (60247, [20065])})
        # As the recorded ride of the same model (25119), not its runLand 16.
        for c in free:
            self.assertEqual((self.routes[c]['speed'], self.routes[c]['from_start']), (30.0, True))

    def test_each_housing_tram_takes_its_own_timed_path(self):
        # {the Taxi: (the tram it is boarded from, the Spline2)}
        expected = {56215: (54143, 20339), 56232: (54179, 20338), 56233: (54192, 20340), 56234: (54193, 20337),
                    56239: (54251, 20325), 56240: (54252, 20330), 56241: (54254, 20328)}
        for cid, (tram, spline) in expected.items():
            route = self.routes[cid]
            self.assertEqual((route['boarded_from'], route['spline_ids']), (tram, [spline]))
            self.assertEqual(route['speed'], gen.OWN_TIMES)

    def test_the_platforms_of_the_bio_domes_fly_the_spline_beside_their_panel(self):
        # {the platform: (the panel that asks, its question, the Spline2, how sure)}
        expected = {45469: (45490, 44552, 13767, 'derived'), 45642: (45644, 44552, 13795, 'reference'),
                    45649: (45652, 44622, 13796, 'reference'), 45650: (45651, 44622, 13797, 'reference')}
        # One record each: the rule for a vehicle that a script brings would give 45469 another spline as well.
        self.assertEqual([r['creature_id'] for r in self.built if r['creature_id'] in expected], sorted(expected))
        tables = gen.Tables(gen.data_dir(None))
        committed = {r['creature_id']: r for r in gen.read_json(gen.OUT)['vehicle_routes']}
        for cid, (panel, question, spline, provenance) in expected.items():
            route = self.routes[cid]
            self.assertEqual((route['boarded_from'], route['asked_by'], route['spline_ids'], route['provenance']),
                             (panel, question, [spline], provenance))
            # It is flown for whoever says yes: no quest, and no step that boarding would count.
            self.assertFalse({'quest_id', 'objective_id'} & set(route))
            # Each starts beside its own panel and ends on the ledge's floor, never on the ground of the dome far below.
            points = [gen.pos(n) for n in gen.travelled(tables.nodes[spline])]
            self.assertLess(gen.h(route['at'], points[0]), 20.0)
            self.assertAlmostEqual(route['destination'][1] + route['seat_height'], points[-1][1], places=2)
            self.assertTrue(2.0 < route['seat_height'] < 6.5)
            self.assertEqual(committed[cid], route)
        # The four are flown at the numbered nodes the Caretaker calls at: 1 the step's, 2 and up his.
        for spline, events in ((13767, 7), (13795, 7), (13796, 8), (13797, 8)):
            self.assertEqual(sorted(n['eventId'] for n in tables.nodes[spline] if n.get('eventId')),
                             list(range(1, events + 1)))

    def test_a_vehicle_that_is_called_starts_from_its_steps_marker(self):
        # The Greenbough Guardian of 6805 stands nowhere until the quest's script brings it: its place is WorldLocation2
        # 24672, the marker of the climb. The one brought for another call, 47728, has no route of its own.
        guardian = self.routes[31734]
        self.assertEqual((guardian['at'], guardian['called_again']), ([1568.969, -879.082, -3033.37], 47728))
        self.assertEqual((guardian['spline_ids'], guardian['seat_height']), ([9447], 4.0))
        self.assertNotIn(47728, self.routes)
        self.assertEqual([c for c, r in self.routes.items() if 'called_again' in r], [31734])

    @unittest.skipUnless(os.path.isdir(TERRAIN), 'needs the terrain heights')
    def test_the_committed_records_of_the_two_rides_of_celestion_are_the_generators(self):
        routes = {r['creature_id']: r for r in gen.build(gen.data_dir(None), TERRAIN)['vehicle_routes']}
        committed = {r['creature_id']: r for r in gen.read_json(gen.OUT)['vehicle_routes']}
        for cid in (30875, 31734):
            self.assertEqual(committed[cid], routes[cid])

        # The Fire Suppressor's rider stands on the terrain of Point Firestorm, 0.27 m over the unit beside it.
        fire_suppressor = routes[30875]
        self.assertEqual(fire_suppressor['destination'], [1572.421, -878.814, -3036.699])
        self.assertEqual((fire_suppressor['speed'], fire_suppressor['descent_speed']), (19.7, 14.0))

    def test_a_tour_stop_has_two_lines_when_it_waits_for_two(self):
        tables = gen.Tables(gen.data_dir(None))
        for spline_id, lines in gen.LINES.items():
            events = {n['eventId']: n['delay'] for n in gen.travelled(tables.nodes[spline_id]) if n['eventId']}
            self.assertLessEqual(set(lines), set(events))
            for event, delay in events.items():
                if delay:
                    self.assertEqual(len(lines[event]), 2 if delay >= 12 else 1, (spline_id, event))
            for text_id in (t for ids in lines.values() for t in ids):
                self.assertTrue(self.texts(tables, text_id), text_id)

    @staticmethod
    def texts(tables, text_id):
        return tables.texts.get(str(text_id))

    def test_the_butterfly_takes_its_rider_back_after_the_path_mission(self):
        butterfly = self.mission_rides[26513]
        self.assertEqual((butterfly['spline_ids'], butterfly['speed'], butterfly['taken_in_air']), ([7408], 20.0, True))
        self.assertNotIn('quest_id', butterfly)


if __name__ == '__main__':
    unittest.main()
