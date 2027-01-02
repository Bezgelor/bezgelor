#!/usr/bin/env python3
"""Tests for generate.py (the escort and tour objectives' routes). Run:

    python3 -I tools/escort_routes/test_generate.py
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import generate as gen  # noqa: E402

TERRAIN = os.environ.get('BEZGELOR_TERRAIN_DIR') or os.path.join(gen.vr.DATA_HOME, 'terrain')


class Text(unittest.TestCase):
    class Tables:
        texts = {}

        def text(self, tid):
            return self.texts.get(tid, '')

    def kind(self, text, otype=5, oid=1, boarding=()):
        t = self.Tables()
        t.texts = {7: text}
        return gen.escort_kind(t, {'ID': oid, 'type': otype, 'localizedTextIdFull': 7}, set(boarding))

    def test_escorts_follows_and_tours(self):
        self.assertEqual(self.kind('Escort $(creature=32509) as he explores the excavation site'), 'escort')
        self.assertEqual(self.kind('Follow $(creature=19728) to the Hologram Base'), 'escort')
        self.assertEqual(self.kind('Join $creature=53147 as he gives you a tour of Woodhaven'), 'escort')

    def test_a_watch_is_waiting_for_a_unit_to_do_something(self):
        self.assertEqual(self.kind('Wait for a $(creature=19387) to detonate antitank mines'), 'watch')
        # Waiting for a race or an ambusher is not watching a unit go somewhere.
        self.assertIsNone(self.kind('Ride your hoverboard to the Starting Line and wait for the race to start'))
        self.assertIsNone(self.kind('Commune with the $(creature=30920) and wait for a $(creature=31245) in a Burrow'))

    def test_a_protect_as_he_objective_is_an_escort(self):
        # "Truffle Sniffer" (5064): "Protect $(creature=19936) as he digs for truffles" (7237), whose quest
        # has the walker "Pathing Mr. Wiggles Q5064" (Creature2 20357).
        self.assertEqual(
            self.kind('Protect $(creature=19936) as he digs for truffles near Snowfade Grounds'), 'escort')
        self.assertEqual(self.kind('Defend $(creature=19936) while she digs'), None)

    def test_not_escorts(self):
        self.assertIsNone(self.kind('Follow the Scent Trail from the poacher camp to the den'))
        self.assertIsNone(self.kind('Follow the power cables that lead north'))
        self.assertIsNone(self.kind('Secure the prisoner $(creature=71178) for escort to $(creature=51115)', 12))
        # Credited by arriving or talking already, or a kill, or a checklist.
        for otype in (3, 17, 18, 22, 2, 14):
            self.assertIsNone(self.kind('Follow $(creature=1) to the camp', otype), otype)
        # The boarding of a vehicle: "Hop on ... for a tour" is done by boarding.
        self.assertIsNone(self.kind('Hop on $(creature=69653) for a tour of Thayd', 5, 18895, {18895}))


class Designed(unittest.TestCase):
    def test_on_the_ground_when_both_ends_are(self):
        height = lambda x, z: x / 10.0  # noqa: E731
        points, on_ground = gen.designed_points((0.0, 0.0, 0.0), (100.0, 10.0, 0.0), height)
        self.assertTrue(on_ground)
        self.assertEqual(len(points), 11)
        for x, y, _z in points:
            self.assertAlmostEqual(y, x / 10.0)

    def test_in_a_cave_straight_between_the_ends(self):
        # Both ends 100 m under the height map: the line keeps between their heights.
        points, on_ground = gen.designed_points((0.0, -100.0, 0.0), (50.0, -80.0, 0.0), lambda x, z: 0.0)
        self.assertFalse(on_ground)
        self.assertEqual([p[1] for p in points], [-100.0, -96.0, -92.0, -88.0, -84.0, -80.0])

    def test_off_the_map_none(self):
        self.assertEqual(gen.designed_points((0.0, 0.0, 0.0), (50.0, 0.0, 0.0), lambda x, z: None), (None, None))


@unittest.skipUnless(os.path.exists(os.path.join(gen.vr.data_dir(None), 'Spline2.json')), 'needs the client tables')
class RealData(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        terrain = TERRAIN if os.path.isdir(TERRAIN) else '/nonexistent'
        cls.records = {r['objective_id']: r for r in gen.build(gen.vr.data_dir(None), terrain)['escort_routes']}

    def test_the_escorts_and_watches_and_their_splines(self):
        escorts = {o: (r['quest_id'], r['kind'], r['creature_id'], r.get('spline_ids'))
                   for o, r in self.records.items() if r['kind'] != 'ride'}
        self.assertEqual(escorts, {
            6165: (4526, 'escort', 12535, [3377]),    # the Spatial Anomaly, from the ship wreckage
            6604: (4749, 'escort', 17499, [4323]),    # the Pack Kurg, to Tempest Refuge's Supply Handlers
            7116: (4762, 'watch', 19387, [5038]),     # the Crimson Siege Tank, onto the mines
            7035: (4945, 'escort', 52088, [4821]),    # the Exile Field Agent, to the Rear Entrance
            7169: (5014, 'escort', 19720, [6129]),    # Sera Melfield, to the Hologram Base
            7305: (5101, 'escort', 20035, [5447]),    # the Exile Tank, to its post
            10421: (6588, 'escort', 31223, [9065]),   # the Lifter's escort, to Lightreach Mission
            12598: (6878, 'escort', 32509, [9681]),   # Calidor, through the excavation site
            15832: (8816, 'escort', 46664, None),     # Myyn Longweed: no spline, designed
            16462: (9087, 'escort', 53147, [17362]),  # Rogum's tour of Woodhaven
            16591: (9170, 'escort', 54707, [17712]),  # Demydra's tour of Bloodfire Village
            # "Truffle Sniffer" (5064): Mr. Wiggles' "Pathing" unit walks a loop out of the camp.
            7237: (5064, 'escort', 20357, [5502]),
            17791: (9306, 'escort', 54896, [17765]),  # the Ghost of Lady Maxia, to the graveyard
        })
        for o, r in self.records.items():
            if r.get('spline_ids'):
                self.assertEqual(r['provenance'], 'derived', o)

    def test_truffle_sniffers_escort_names_its_attacker(self):
        # "Truffle Sniffer" (5064): "Protect $(creature=19936) as he digs for truffles" (7237). The walker is
        # the quest's "Pathing" copy (20357), the first unit of the objective whose name the quest marks; the
        # quest's other named unit that is not the walker's copy, the item's or a giver's is the attacker.
        r = self.records[7237]
        self.assertEqual(r['creature_id'], 20357)
        self.assertEqual(r['attackers']['creature_ids'], [20914])
        self.assertEqual(r['attackers']['group'], gen.ATTACKER_GROUP)
        self.assertGreaterEqual(len(r['attackers']['nodes']), 1)
        # The truffles are the collect step's unit, dug up at points along the route.
        self.assertEqual((r['truffles']['creature_id'], r['truffles']['objective_id']), (20356, 7238))
        self.assertEqual(len(r['truffles']['nodes']), min(r['truffles']['count'], len(gen.TRUFFLE_FRACTIONS)))

    def test_the_whole_list_of_protect_escorts_above_the_band_is_quest_5064(self):
        # The rule was written for "Truffle Sniffer" and is meant to stay a rule, not a one-off: every quest
        # above MAX_LEVEL whose protect-text objective it reads is listed here, one row each. It is the list
        # the rule adds, and it is short because the client has few "protect <unit> as he ..." objectives
        # with a "Pathing <unit> - Q<quest>" walker row for them ("Nexus Foretold" 9011, level 40, has one
        # but says "Follow ... as she scans"). A quest appearing here is a quest the generator now ships.
        t = gen.Tables(gen.vr.data_dir(None))
        boarding = {r['objective_id'] for r in gen.vehicle_records()}
        added = [qid for qid in sorted(t.quests)
                 if (t.quests[qid].get('conLevel') or 0) > gen.MAX_LEVEL and gen.in_band(t, qid, boarding)]
        self.assertEqual(added, [5064])

    def test_the_rides(self):
        rides = {o: r['vehicle_creature_id'] for o, r in self.records.items() if r['kind'] == 'ride'}
        # 12933 and 16393 joined with the Reaper's Harvest speeder and the hoverboard routes (7f249fd26).
        # 8156 (4930, level 21) is a boarding step: the recordings have it done as the Stinger sets its rider down.
        self.assertEqual(rides, {8156: 18515, 11579: 31734, 12933: 33812, 12984: 34026, 12986: 34027, 16393: 34531,
                                 18896: 69653, 18898: 69654, 18900: 69655, 18913: 69791, 18915: 69795,
                                 18917: 69796})

    def test_calidors_node_events_check_off_the_five_strange_panels(self):
        events = self.records[12598]['events']
        self.assertEqual([e['event_id'] for e in events], [1, 2, 3, 4, 5])
        self.assertEqual({(e['creature_id'], e['objective_id']) for e in events}, {(32742, 12698)})
        self.assertEqual(len({tuple(e['at']) for e in events}), 5)

    def test_the_copies_of_an_npc_for_its_steps(self):
        # Rogum gives "Touring Woodhaven"; his "Escort Target" copy walks the tour.
        self.assertEqual(self.records[16462]['copies'], [53295])
        # The Exile Tank: its "Personal" unit walks; the stuck one gave the quest, the third waits at the post.
        self.assertEqual((self.records[7305]['creature_id'], self.records[7305]['copies']), (20035, [20036, 20063]))

    def test_speeds_from_the_model(self):
        self.assertEqual(self.records[7305]['speed'], 4.0)    # the Exile Tank's walkLand
        self.assertEqual(self.records[7169]['speed'], 4.2)    # Sera Melfield: walkLand 3 x MoveSpeedMultiplier 1.4
        self.assertEqual(self.records[6604]['speed'], 5.0)    # the Pack Kurg: measured on a recording
        self.assertEqual(self.records[12598]['speed'], gen.WALK)

    def test_the_pack_kurg_starts_by_its_use_and_has_a_scene(self):
        self.assertEqual([oid for oid, r in self.records.items() if r.get('starts_on_use')], [6604])
        self.assertEqual([a['node'] for a in self.records[6604]['scene']['ambushes']], [7, 10, 15])

    @unittest.skipUnless(os.path.isdir(TERRAIN), 'needs the terrain heights')
    def test_myyn_walks_to_the_pad_out_of_the_cave_and_stops_before_it(self):
        r = self.records[15832]
        self.assertEqual(r['provenance'], 'guess')
        # From where the player finds him (WorldLocation2 37990) to the pad inside (38139), outside its 4 m trigger.
        self.assertLess(gen.vr.h(r['start'], (2568.0, -1039.0, -1351.0)), 2.0)
        pad = (2441.527, -1037.144, -1432.612)
        self.assertAlmostEqual(gen.vr.h(r['destination'], pad), 8.0, delta=0.1)
        self.assertTrue(all(abs(p[1] - pad[1]) < 3.0 and gen.vr.h(p, pad) > 5.0 for p in r['points']))
        self.assertTrue(all(gen.vr.h(a, b) <= gen.STEP + 0.1 for a, b in zip(r['points'], r['points'][1:])))
        # The step's own marker (WorldLocation2 38007), at the surface: a player who waits there is waiting for him.
        self.assertGreater(r['marker'][1] - pad[1], 100.0)


if __name__ == '__main__':
    unittest.main()
