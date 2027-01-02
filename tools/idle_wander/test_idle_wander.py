#!/usr/bin/env python3
"""Tests for the idle creatures' walks (kinds.py, choose.py, around.py, generate.py). Run:

    python3 -I tools/idle_wander/test_idle_wander.py

No client files are needed; the test of the written data file is skipped while there is none.
"""
import collections
import importlib.util
import json
import math
import os
import sys
import tempfile
import types
import unittest
import unittest.mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import around  # noqa: E402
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


class Held(unittest.TestCase):
    def test_who_is_held_kept_or_hurt(self):
        for name in ('Loyal Companion', 'Captured Rockside Digger', 'Neutral_Broken Probe', 'Tamed Roan', 'Caged Girrok',
                     'Chained Pumera', 'Sleeping Ravenok', 'Wounded Moodie', 'Kneeling Cultist', 'Praying Falkrin',
                     'Corralled Redfeather', 'Stolen Galehorn Roan', 'Trained Ravenok', 'Site 14 Analyzer - vignette fodder'):
            self.assertTrue(choose.HELD.search(name.replace('_', ' ')), name)
        for name in ('Domesticated Roan', 'Brokenhorn Jabbit', 'Petal Skeech', 'Deadly Deadrock Inmate'):
            self.assertIsNone(choose.HELD.search(name), name)


def unit(creature, x, z, faction=1, yaw=0.0, kind=0, y=0.0):
    return {'world': 1, 'creature': creature, 'position': [x, y, z], 'type': kind, 'yaw': yaw, 'faction': faction,
            'display': 0, 'route': False}


class Staged(unittest.TestCase):
    # A unit faces atan2(dx, dz) = yaw + 180 degrees: the first looks along +z, the second back at it.
    ONE, OTHER = unit(1, 0, 0, 1, math.pi), unit(2, 0, 5, 2, 0.0)

    def test_two_enemies_that_face_each_other(self):
        self.assertEqual(around.staged([self.ONE, self.OTHER]), {0, 1})

    def test_not_of_one_faction_nor_far_apart_nor_looking_away(self):
        for other in ({**self.OTHER, 'faction': 1}, {**self.OTHER, 'position': [0, 0, 7]}, {**self.OTHER, 'yaw': math.pi},
                      {**self.OTHER, 'route': True}, {**self.OTHER, 'type': 10}):
            self.assertEqual(around.staged([self.ONE, other]), set())


class Scenes(unittest.TestCase):
    # Three round a unit of another faction at (0, 0), 3 m from it and facing it: from the south, the north and the east.
    ENEMY = {**unit(9, 0, 0, 2), 'name': 'guard'}
    RING = [{**u, 'name': 'inmate'} for u in (unit(1, 0, -3, 1, math.pi), unit(1, 0, 3, 1, 0.0), unit(2, 3, 0, 1, math.pi / 2))]

    def test_a_ring_round_an_enemy(self):
        self.assertEqual(around.ringed([self.ENEMY, *self.RING]), {1, 2, 3})

    def test_no_ring_of_two_nor_round_a_friend_nor_looking_away(self):
        self.assertEqual(around.ringed([self.ENEMY, *self.RING[:2]]), set())
        self.assertEqual(around.ringed([{**self.ENEMY, 'faction': 1}, *self.RING]), set())
        self.assertEqual(around.ringed([self.ENEMY, *self.RING[:2], {**self.RING[2], 'yaw': 0.0}]), set())

    def test_two_who_talk(self):
        one, other = unit(1, 0, 0, 1, math.pi), unit(2, 0, 3, 1, 0.0)
        self.assertEqual(around.talking([one, other]), {0, 1})
        for far in ({**other, 'position': [0, 0, 4]}, {**other, 'yaw': math.pi}, {**other, 'display': around.INVISIBLE}):
            self.assertEqual(around.talking([one, far]), set())

    def test_two_who_stand_close_talk_a_little_turned_away_too(self):
        for z, off, talk in ((1.5, 40, {0, 1}), (1.5, 50, set()), (3, 40, set())):
            other = unit(2, 0, z, 1, math.radians(off))
            self.assertEqual(around.talking([unit(1, 0, 0, 1, math.pi), other]), talk, (z, off))

    def test_four_who_all_face_one_are_its_audience(self):
        speaker = unit(9, 0, 0, 4)
        ring = [unit(i, 8 * math.sin(i), 8 * math.cos(i), 1, i) for i in range(1, 5)]
        self.assertEqual(around.audience([*ring, speaker], [speaker]), {around.key(u) for u in ring})
        self.assertEqual(around.audience(ring[:3], [speaker]), set())
        self.assertEqual(around.audience([*ring[:3], {**ring[3], 'yaw': ring[3]['yaw'] + 0.2}], [speaker]), set())
        self.assertEqual(around.audience([*ring[:3], unit(5, 0, 12.1, 1, 0)], [speaker]), set())

    def test_beside_someone_who_gives_a_quest(self):
        units = [unit(1, 0, 0), unit(2, 4.9, 0), unit(3, 0, 5.1)]
        self.assertEqual(around.beside(units, lambda u: u['creature'] == 1), {1})


class Attending(unittest.TestCase):
    # It looks along +z.
    EATER = unit(1, 0, 0, yaw=math.pi)

    def test_who_faces_a_corpse_or_the_like_from_near(self):
        self.assertEqual(around.attending([self.EATER], [self.EATER, unit(2, 0.5, 2.9, kind=10)]), {around.key(self.EATER)})

    def test_not_from_further_nor_looking_away_nor_at_what_nobody_sees(self):
        for other in (unit(2, 0, 3.1), unit(2, 0, -2), unit(2, 2, 2), {**unit(2, 0, 2), 'display': around.INVISIBLE}):
            self.assertEqual(around.attending([self.EATER], [other]), set())

    def test_what_it_stays_at(self):
        rules = choose.Rules.__new__(choose.Rules)
        rules.table = {2: {'description': 'Oxian Corpse - Scavenger Food'}, 3: {'spell4IdActivate00': 5}, 4: {'questIdGiven01': 6}}
        rules.asked = {5}
        self.assertEqual([i for i in range(1, 8) if rules.scene({'creature': i, 'name': 'Webbed Captive' if i == 6 else 'Oxian'})],
                         [2, 3, 4, 5, 6])


class Enemies(unittest.TestCase):
    def test_two_factions_are_enemies_when_either_says_so_for_itself_or_its_parent(self):
        some = around.Factions.__new__(around.Factions)
        some.parent = {1: 0, 2: 0, 3: 1, 4: 0, 0: None}
        some.rows = collections.defaultdict(dict, {1: {2: around.HOSTILE - 1, 4: around.HOSTILE}})
        for one, other, are in ((1, 2, True), (2, 1, True), (3, 2, True), (1, 4, False), (2, 4, False), (1, 1, False), (1, 77, False)):
            self.assertEqual(some.enemies(one, other), are, (one, other))


class Blind(unittest.TestCase):
    """Units placed by players' sightings: nobody knows where they look, so a yaw of 0 says nothing."""

    def blind(self, *units, race=0):
        return [{**u, 'blind': True, 'race': race, 'name': 'inmate'} for u in units]

    def test_neither_a_fight_nor_a_ring_nor_an_audience_can_be_told(self):
        self.assertEqual(around.staged(self.blind(Staged.ONE, Staged.OTHER)), set())
        self.assertEqual(around.ringed([Scenes.ENEMY, *self.blind(*Scenes.RING)]), set())
        listeners = self.blind(*(unit(i, 0, 5 + i) for i in range(1, 5)))
        self.assertEqual(around.audience(listeners, [unit(9, 0, 0, 4)]), set())

    def test_who_is_near_a_corpse_stays_at_it_wherever_it_looks(self):
        eater, = self.blind(unit(1, 0, 0))
        self.assertEqual(around.attending([eater], [unit(2, 0, -2.9), eater]), {around.key(eater)})
        self.assertEqual(around.attending([eater], [unit(2, 0, -3.1)]), set())

    def test_two_people_close_together_talk_and_two_animals_do_not(self):
        two = unit(1, 0, 0), unit(2, 2.4, 0)
        self.assertEqual(around.talking(self.blind(*two, race=69), choose.PEOPLE), {0, 1})
        self.assertEqual(around.talking(self.blind(*two, race=31), choose.PEOPLE), set())
        self.assertEqual(around.talking(self.blind(two[0], unit(2, 2.6, 0), race=69), choose.PEOPLE), set())

    def test_a_world_without_a_capture_has_its_sighted_units(self):
        spawn = {'creature_id': 1, 'entity_type': 0, 'position': [1.0, 2.0, 3.0], 'rotation': [0.0, 0.0, 0.0]}
        files = {'texts.json': {}, 'creature_spawns.json': {'zone_spawns': [{'world_id': 1, 'creature_spawns': [spawn], 'object_spawns': []}]},
                 'designed_spawn_moves.json': {'moves': []}, gen.captured.SIGHTED: {'zone_spawns': [{'world_id': w, 'creature_spawns': [spawn], 'object_spawns': []} for w in (1, 2)]}}
        with unittest.mock.patch.object(gen.captured, 'load', lambda name, _columns=None: files[name]), \
                unittest.mock.patch.object(gen.captured, 'routes', set):
            self.assertEqual([(u['world'], u.get('blind')) for u in gen.captured.units({1: {}}, {1, 2})], [(1, None), (2, True)])
            self.assertEqual([u['world'] for u in gen.captured.units({1: {}})], [1])


class Lowered(unittest.TestCase):
    """Units that hung in the air, or were captured twice (designed_spawn_moves.json, `one_unit`), and those moved for a quest."""

    def units(self, moves, **asked):
        spawn = {'entity_type': 0, 'rotation': [0.0, 0.0, 0.0]}
        spawns = [{**spawn, 'creature_id': c, 'position': [x, 9.0, 3.0]} for c, x in ((1, 1.0), (1, 5.0), (2, 1.0))]
        files = {'texts.json': {}, 'creature_spawns.json': {'zone_spawns': [{'world_id': 1, 'creature_spawns': spawns, 'object_spawns': []}]},
                 'designed_spawn_moves.json': {'moves': [{'world_id': 1, 'creature_id': 1, 'from': [1.0, 9.0, 3.0], **m} for m in moves]}}
        with unittest.mock.patch.object(gen.captured, 'load', lambda name, _columns=None: files[name]), \
                unittest.mock.patch.object(gen.captured, 'routes', set):
            return [(u['creature'], u['position'][0], u['position'][1]) for u in gen.captured.units({1: {}, 2: {}}, **asked)]

    def test_the_unit_is_where_it_was_put_and_nobody_else_is_moved(self):
        self.assertEqual(self.units([{'to': [1.0, 7.0, 3.0], 'one_unit': True}]), [(1, 1.0, 7.0), (1, 5.0, 9.0), (2, 1.0, 9.0)])
        self.assertEqual(self.units([{'retire': True, 'one_unit': True}]), [(1, 5.0, 9.0), (2, 1.0, 9.0)])
        self.assertEqual(self.units([{'to': [1.0, 7.0, 3.0], 'one_unit': True}], as_captured=True)[0], (1, 1.0, 9.0))

    def test_one_moved_for_a_quest_is_left_where_it_was_captured(self):
        # All of its creature stand, so it has no walk whose place could be wrong.
        self.assertEqual(self.units([{'to': [1.0, 7.0, 3.0]}])[0], (1, 1.0, 9.0))

    def test_only_who_was_moved_for_a_quest_makes_all_of_its_creature_stand(self):
        moves = gen.captured.load('designed_spawn_moves.json')['moves']
        rules = choose.Rules(gen.captured.creatures(choose.COLUMNS), [])
        self.assertIn(39962, rules.moved, 'the Ship Controls of a quest, lowered onto the dock')
        for creature in (46459, 52840, 48145, 27505, 36127):
            self.assertNotIn(creature, rules.moved, 'one of a plain kind that hung in the air makes all of them stand')
        self.assertEqual(rules.moved, {m['creature_id'] for m in moves if not m.get('one_unit')})


class Mixed(unittest.TestCase):
    def test_a_race_counts_only_when_more_of_it_moved_than_stood(self):
        rules = choose.Rules.__new__(choose.Rules)
        rules.races, rules.units = None, [{'name': n, 'race': r} for n, r in (('A', 1), ('B', 1), ('B', 1), ('C', 2), ('D', 2))]
        rules.kinds = {'names': {'a': {'units': 9, 'home': 0.8}, 'c': {'units': 6, 'home': 0.9}},
                       'few': {'b': {'units': 5, 'home': 0.0}, 'd': {'units': 1, 'home': 0.1}}}
        self.assertTrue(rules.mixed(1))
        rules.races, rules.kinds['few']['b']['units'] = None, 10
        self.assertFalse(rules.mixed(1))
        self.assertTrue(rules.mixed(2))
        # A race none of whose names has figures says nothing.
        self.assertTrue(rules.mixed(3))


class Animals(unittest.TestCase):
    NAME = 'Razorback Cuboar'

    def rules(self, names=None, races=None, few=None, races_units=()):
        rules = choose.Rules.__new__(choose.Rules)
        rules.kinds = {'names': names or {}, 'races': races or {}, 'few': few or {}}
        rules.units = list(races_units)
        rules.races = None
        rules.named = {}
        rules.squaring, rules.ringed, rules.company = set(), set(), set()
        rules.attending = set()
        return rules

    def test_an_unrecorded_animal_walks_by_our_choice(self):
        rules = self.rules()
        unit = {'name': self.NAME, 'race': 142}
        self.assertEqual(rules.kind(unit), (choose.OURS, {'home': choose.OURS_HOME, 'units': 0}))
        self.assertEqual(rules.evidence(unit), 'ours')
        # The same name of another race is not on the list.
        self.assertIsNone(rules.kind({'name': self.NAME, 'race': 999}))
        # Figures of the name come first, then of the race.
        named = self.rules(names={self.NAME.lower(): {'home': 0.9, 'units': 9}})
        self.assertEqual(named.kind(unit), (self.NAME.lower(), {'home': 0.9, 'units': 9}))
        self.assertEqual(named.evidence(unit), 'name')
        raced = self.rules(races={'142': {'home': 0.8, 'units': 20}})
        self.assertEqual(raced.kind(unit), ('race 142', {'home': 0.8, 'units': 20}))
        self.assertEqual(raced.evidence(unit), 'race')

    def test_what_stands_an_animal_of_our_choice(self):
        rules = self.rules(few={self.NAME.lower(): {'home': 0.8, 'units': 3}})

        seen = {'creature': 1, 'world': 1, 'position': [0, 0, 0], 'name': self.NAME, 'race': 142, 'route': False}
        rules.table = {1: {'flags': 0}}
        # Its few sightings were at home.
        rules.races = {142: [1, 2]}
        self.assertEqual(rules.stands(seen), 'its name stood, whatever its race did')
        # The units of its race the archive has stood, or as many of them stood as moved.
        for stood, moved in ((8, 0), (3, 3)):
            rules.races = {142: [stood, moved]}
            self.assertEqual(rules.stands(seen), 'as many of its race stood as moved')
        # A route. That nobody saw its race says nothing against it.
        few = self.rules(few={})
        few.table, few.races = {1: {'flags': 0}}, {142: [0, 0]}
        self.assertEqual(few.stands({**seen, 'route': True}), 'a captured route')
        # One of a kind.
        rules = self.rules()
        rules.table, rules.races = {1: {'flags': 0}}, {142: [0, 0]}
        rules.named = {self.NAME: 1}
        self.assertEqual(rules.stands(seen), 'one of a kind (no figures of its own)')

    def test_the_part_of_a_kind_that_moved_walks(self):
        def rules(home, few=None, races=(0, 9)):
            out = choose.Rules.__new__(choose.Rules)
            out.kinds = {'names': {}, 'few': {'x': {'home': few, 'units': 2}} if few is not None else {},
                         'races': {'5': {'home': home, 'units': 20}}}
            out.races = {5: list(races)}
            return out
        one = {'creature': 1, 'name': 'X', 'race': 5}
        for of, share in ((rules(0.2), 1), (rules(0.34), 1), (rules(0.35), 0.65), (rules(0.6), 0.4), (rules(0.79), 0.21),
                          (rules(0.8), 0), (rules(1.0), 0),
                          # Its name's own few sightings, when they were at home more often than its race.
                          (rules(0.2, few=0.5), 0.5), (rules(0.6, few=0.1), 0.4), (rules(0.2, few=1.0), 0),
                          # As many units of its race stood as moved.
                          (rules(0.3, races=(9, 9)), 0.7), (rules(-0.1, races=(9, 9)), 1)):
            self.assertAlmostEqual(of.share(one), share)

    def test_who_keeps_its_place_although_part_of_its_kind_moved(self):
        rules = choose.Rules.__new__(choose.Rules)
        rules.table = {1: {'description': 'Boar'}, 2: {'description': 'Spider Burrow'}, 3: {'factionId': 170},
                       4: {'description': 'Rusher_Battlefield Rushers'}}

        def keeps(name, race=31, creature=1):
            return rules.keeps({'creature': creature, 'name': name, 'race': race})
        for name in ('Rockhound Burrower', 'Big Birther', 'Protostar Employee', 'Hoverboard Rocker', 'Scorchwing Feast',
                     'Soulrot Slave'):
            self.assertTrue(keeps(name), name)
        for name in ('Undergrove Sporeling', 'Warpwood Splintertooth', 'Toxic Stumpkin', 'Shifty Stoneback', 'Nursery Defender'):
            self.assertFalse(keeps(name), name)
        self.assertTrue(keeps('Ice Blizzard', race=270))
        self.assertTrue(keeps('Nightfang Weaver', race=149, creature=2))
        self.assertTrue(keeps('Blackheart Rusher', race=34, creature=4))
        rules.talking = {id(pair := {'creature': 1, 'name': 'Undergrove Sporeling', 'race': 31})}
        self.assertTrue(rules.keeps(pair))
        # In the ranks, or fighting for a side; not its machines, nor the people of neither.
        self.assertTrue(keeps('Radiant Sniper', race=76))
        self.assertTrue(keeps('Dominion Basher', race=76, creature=3))
        self.assertFalse(keeps('Collegium Researcher', race=76, creature=3))
        self.assertFalse(keeps('Crimson Spiderbot', race=206, creature=3))
        self.assertFalse(keeps('Bonerazer Bloodmauler', race=76))
        # Busy at its spot: more than half of what it was seen to do is kneeling, lying hurt or the like, or it dances.
        rules.plays = {1: [[42, 6], [43, 4]]}
        self.assertTrue(keeps('Forge Laborer'))
        rules.plays = {1: [[42, 5], [43, 5]]}
        self.assertFalse(keeps('Forge Laborer'))
        # Asleep for the most part, or at work with its hands.
        rules.plays = {1: [[82, 6], [43, 4]], 4: [[35, 6], [43, 4]]}
        self.assertTrue(keeps('Warpwood Splintertooth'))
        rules.table[4] = {}
        self.assertEqual([keeps('X', race=race, creature=4) for race in (34, 31)], [True, False])
        rules.plays = {}
        rules.table[1]['modelSequenceIdAnimationPriority00'] = 1480
        self.assertTrue(keeps('Lopp Treasure Hunter'))

    def test_a_camp_is_picked_evenly_and_always_the_same(self):
        line = [{**unit(1, 10 * i, 0), 'name': 'X'} for i in range(20)]
        far = [{**unit(1, 500 + 10 * i, 0), 'name': 'X'} for i in range(3)]
        found = choose.camps([*far, *line[::-1]])
        self.assertEqual(found, [line, far])
        for share, least, most in ((0.5, 10, 10), (0.4, 8, 8), (0.25, 5, 5), (0.33, 6, 7)):
            got = choose.picked(line, share)
            self.assertEqual(got, choose.picked(line, share))
            self.assertTrue(least <= len(got) <= most, (share, len(got)))
            gaps = [b['position'][0] - a['position'][0] for a, b in zip(got, got[1:])]
            self.assertLessEqual(max(gaps) - min(gaps), 10, share)

    def test_a_camp_of_one_walks_as_often_as_its_share_says(self):
        got = sum(len(choose.picked([{**unit(1, 60 * i, 0), 'name': 'X'}], 0.4)) for i in range(2000))
        self.assertTrue(720 < got < 880, got)

    def test_the_list_holds_no_double_and_no_posted_or_held_name(self):
        seen = []
        for race, names in choose.ANIMALS.items():
            seen += list(names)
            self.assertEqual(len(names), len(set(names)), race)
        self.assertEqual(len(seen), len(set(seen)))
        for name in seen:
            self.assertIsNone(choose.POSTED.search(name), name)
            self.assertIsNone(choose.HELD.search(name.replace('_', ' ')), name)


class OurChoice(unittest.TestCase):
    """Guards, those whose kind stood and those no page shows: about half of each camp walks."""
    ROW = {c: 0 for c in choose.COLUMNS} | {'description': '', 'creature2DifficultyId': 2, 'creature2ModelInfoId': 7}

    def rules(self, units, **row):
        rules = choose.Rules.__new__(choose.Rules)
        rules.kinds = {'names': {'settled boar': {'home': 0.9, 'units': 9}, 'roaming boar': {'home': 0.1, 'units': 9}},
                       'races': {}, 'few': {}}
        rules.units, rules.races = units, None
        rules.table = {u['creature']: {**self.ROW, **row} for u in units}
        rules.named = choose.collections.Counter(u['name'] for u in units)
        rules.squaring, rules.ringed, rules.company, rules.attending = set(), set(), set(), set()
        rules.asked, rules.scripted, rules.staged, rules.moved, rules.vendors, rules.sold_at = (set() for _ in range(6))
        rules.walk = {7: {'walkLand': 3.0}}
        rules.hostile = lambda u: True
        return rules

    @staticmethod
    def some(name, n=2, race=31, apart=30.0, yaw=None):
        return [{**unit(1, apart * i, 0, yaw=1.7 * i if yaw is None else yaw), 'name': name, 'race': race} for i in range(n)]

    def may(self, name, race=31, **row):
        units = self.some(name, race=race)
        return self.rules(units, **row).may(units[0])

    def test_who_may_walk_and_who_paces(self):
        for name in ('Settled Boar', 'Unseen Boar', 'Voreth Slave Master', 'Jagged Rock Miner', 'Thayd Citizen', 'Megatech Scientist'):
            self.assertEqual(self.may(name), choose.OTHERS, name)
        for name in ('Exile Soldier', 'Illium Guardsman', 'Crimson Legionnaire', 'Poxbrew Sentry'):
            self.assertEqual(self.may(name), choose.POST, name)
        # One of a side's fighters, whatever the name says.
        self.assertEqual(self.may('Dominion Basher', race=76, factionId=170), choose.POST)
        # The archive decides about this one.
        self.assertIsNone(self.may('Roaming Boar'))

    def test_who_stands_all_the_same(self):
        for name in ('Ice Blizzard', 'Invis Unit - Observe Node', 'Snap Trap', 'Rolling Earth', 'Merchant Boar', 'Ulgar Forger',
                     'Battalion Sniper', 'Darkspur Loader', 'Big Birther', 'Hibernating Silversnout', 'Captured Boar',
                     'Primal Torrent', 'Clone of Stormtalon', "Daggerbeak's Phalanx", 'Dominion Defender Projection',
                     'Ulgar Soulslave', 'Unacclimated Girrok'):
            self.assertIsNone(self.may(name), name)
        for race in (270, 61):
            self.assertIsNone(self.may('Unseen Boar', race=race))
        for row in ({'questIdGiven00': 5}, {'taxiNodeId': 5}, {'prerequisiteIdVisibility': 5}, {'description': 'Boar [BAM]'},
                    {'creature2DifficultyId': 8}, {'modelSequenceIdAnimationPriority01': 5555}, {'creature2ModelInfoId': 8},
                    {'description': 'Boar Burrow'}, {'description': 'Boar- Gorganoth - Boss'}, {'description': '[Rare] Boar'},
                    {'description': 'Boar_Attacking Miners'}, {'uiFlags': 0x100}, {'uiFlags': 0xAF}, {'questAnimStateId': 5},
                    {'activationFlags': 0x80}, {'genericStringGroupsIdInteractContext': 5}):
            self.assertIsNone(self.may('Unseen Boar', **row), row)
        # A line or two hold nobody, unless they are a quest's.
        self.assertEqual(self.may('Thayd Guardsman', gossipSetId=5), choose.POST)
        units = self.some('Thayd Guardsman')
        rules = self.rules(units, gossipSetId=5)
        self.assertEqual(rules.busy(units[0]), 'used or talked to')
        rules.told = {5}
        self.assertIsNone(rules.may(units[0]))
        for name in ('Deadrock Inmate', 'Hellrose Bowl Spectator'):
            self.assertIsNone(self.may(name, gossipSetId=5), name)
        # A city guard, whom players only ask the way, paces; a raised flag beside that one is a use.
        self.assertEqual(self.may('Illium Guardsman', activationFlags=0x800000), choose.POST)
        self.assertIsNone(self.may('Illium Guardsman', activationFlags=0x800080))
        for what in ('lifeless', 'asleep'):
            units = self.some('Unseen Boar')
            rules = self.rules(units)
            setattr(rules, what, {1})
            self.assertIsNone(rules.may(units[0]), what)
        units = self.some('Unseen Boar')
        rules = self.rules(units)
        rules.talking = {id(units[0])}
        self.assertEqual([rules.may(u) for u in units], [None, choose.OTHERS])
        # Asleep more often than not; and at work, but only one with hands or tools: a beast that paws the ground walks.
        for emote, race, kind in ((82, 31, None), (43, 31, choose.OTHERS), (35, 31, choose.OTHERS), (35, 76, None), (35, 62, None)):
            units = self.some('Unseen Boar', race=race)
            rules = self.rules(units)
            rules.plays = {1: [[emote, 6], [50, 4]]}
            self.assertEqual(rules.may(units[0]), kind, (emote, race))
        # Of the group ranks only the watch.
        self.assertEqual(self.may('Illium Guardsman', creature2DifficultyId=8), choose.POST)
        self.assertIsNone(self.may('Corrupted Warden', creature2DifficultyId=8))
        # One of a kind.
        alone = self.some('Unseen Boar', n=1)
        self.assertIsNone(self.rules(alone).may(alone[0]))

    def test_two_people_in_a_talk_stand_whatever_their_kind_did(self):
        for race, why in ((76, 'one of two people in a talk'), (31, None)):
            units = self.some('Roaming Boar', race=race)
            rules = self.rules(units)
            rules.talking = {id(units[0])}
            self.assertEqual(rules.stands(units[0]), why)
        units = self.some('Roaming Boar')
        self.assertEqual(self.rules(units, questAnimStateId=5).stands(units[0]), 'a quest scene')

    def test_a_city_guard_walks_as_wide_as_a_person(self):
        rules = self.rules(self.some('Illium Guardsman'))
        rules.walk = {7: {'walkLand': 3.0, 'hitRadius': 1.2}}
        self.assertEqual((rules.body({'creature': 1}), rules.width({'creature': 1})), (1.2, 1.2))
        rules.slim = {1}
        self.assertEqual((rules.body({'creature': 1}), rules.width({'creature': 1})), (1.2, choose.SLIM))
        for name in ('Thayd Guardsman', 'Illium Guardsman', 'Radiant Guardsman'):
            self.assertTrue(choose.CITY.match(name), name)
        for name in ('Illium Traveler', 'Radiant Legionnaire', 'Radiant Medic Vacuna', 'Thayd Logistics Officer', 'Exile Soldier'):
            self.assertIsNone(choose.CITY.match(name), name)

    def test_an_audience_stands(self):
        units = self.some('Thayd Citizen')
        rules = self.rules(units)
        rules.audience = {choose.around.key(units[0])}
        self.assertEqual([rules.may(u) for u in units], [None, choose.OTHERS])

    def test_a_row_is_a_parade(self):
        for n, apart, yaw, stand in ((3, 4.0, 0.5, 3), (5, 4.0, 0.5, 5), (2, 4.0, 0.5, 0), (3, 4.0, None, 0), (3, 9.0, 0.5, 0)):
            units = self.some('Exile Soldier', n=n, apart=apart, yaw=yaw)
            self.assertEqual(len(choose.parades(units)), stand, (n, apart, yaw))
        # Unevenly spaced, and a grid of two rows of two: no three of it are a line.
        self.assertEqual(choose.parades([{**unit(1, x, 0), 'name': 'X', 'race': 31} for x in (0, 2, 7)]), set())
        # Who stands beside one of the row the same way belongs to it.
        block = [{**unit(1, x, z), 'name': 'X', 'race': 31} for x in (0, 3, 6) for z in (0, 4)]
        self.assertEqual(len(choose.parades(block)), 6)

    def test_in_place_of_one_that_cannot_walk_its_nearest_neighbor_is_asked(self):
        def asked(units, stuck, crowd=()):
            rules = self.rules(units)
            half = choose.ours(rules, units, list(crowd))
            stuck = {choose.around.key(u) for u in (half if stuck == 'half' else units if stuck else ())}
            return rules, half, choose.neighbors(rules, [*crowd, *half], stuck)
        herd = self.some('Settled Boar', n=20)
        # Nobody more when all have a way to go, and never one twice.
        self.assertEqual(asked(herd, None)[2], [])
        rules, half, more = asked(herd, 'half')
        self.assertEqual(len(more), 10)
        self.assertEqual({id(u) for u in half + more}, {id(u) for u in herd})
        self.assertEqual({rules.kind(u)[0] for u in more}, {choose.OTHERS})
        self.assertEqual(len(asked(herd, 'all')[2]), 10)
        one = self.some('Settled Boar', n=20)
        rules = self.rules(one)
        half = choose.ours(rules, one, [])
        got = choose.neighbors(rules, half, {choose.around.key(half[4])})
        self.assertEqual(len(got), 1)
        self.assertEqual(math.dist(got[0]['position'], half[4]['position']), 30.0)
        # Of two posts side by side one stays also here: the next free one is further off.
        guards = self.some('Exile Soldier', n=4, apart=5.0)
        rules = self.rules(guards)
        rules.camps, rules.chose = [(guards, [guards[1], guards[3]], {id(u): choose.POST for u in guards})], {}
        got = choose.neighbors(rules, [guards[1], guards[3]], {choose.around.key(guards[1])})
        self.assertEqual([guards.index(u) for u in got], [0])
        # And within the 14 m of a gate, with nobody else to ask: no one.
        guards = self.some('Exile Soldier', n=3, apart=13.0)
        rules = self.rules(guards)
        rules.camps, rules.chose = [(guards[:2], guards[:1], {id(u): choose.POST for u in guards})], {id(guards[2]): choose.POST}
        self.assertEqual(choose.neighbors(rules, [guards[0], guards[2]], {choose.around.key(guards[0])}), [])
        # Nobody where so many walk already.
        crowd = [{**unit(1, 1.0 * i, 60), 'name': 'Roaming Boar', 'race': 31} for i in range(choose.CROWD)]
        rules = self.rules(herd)
        rules.camps, rules.chose = [(herd[:4], herd[:1], {id(u): choose.OTHERS for u in herd})], {}
        self.assertEqual(choose.neighbors(rules, [*crowd, herd[0]], {choose.around.key(herd[0])}), [])
        # Nor where the crowd is in sight only of a walker between it and them, one of no camp.
        for n, more in ((choose.CROWD - 1, 0), (choose.CROWD - 2, 1)):
            crowd = [{**unit(1, 0, 150 if i == 0 else 300 + 0.5 * i), 'name': 'Roaming Boar', 'race': 31} for i in range(n + 1)]
            rules.camps, rules.chose = [(herd[:4], herd[:1], {id(u): choose.OTHERS for u in herd})], {}
            self.assertEqual(len(choose.neighbors(rules, [*crowd, herd[0]], {choose.around.key(herd[0])})), more)

    def test_half_of_a_camp_walks_with_the_kind_of_our_choice(self):
        units = self.some('Settled Boar', n=20)
        rules = self.rules(units)
        got = choose.ours(rules, units, [])
        self.assertEqual(len(got), 10)
        self.assertEqual(got, choose.ours(self.rules(units), units, []))
        for u in got:
            self.assertEqual(rules.kind(u), (choose.OTHERS, choose.FIGURES[choose.OTHERS]))
            self.assertEqual(rules.evidence(u), 'ours')

    def test_three_quarters_of_the_plain_monsters_nobody_recorded_walk(self):
        def walk(name, n, race=31):
            units = self.some(name, n=n, race=race)
            return len(choose.ours(self.rules(units), units, []))
        self.assertEqual(walk('Unseen Boar', 20), 15)
        # Those whose kind stood, the watch and the people keep the half.
        self.assertEqual(walk('Settled Boar', 20), 10)
        self.assertEqual(walk('Thayd Citizen', 20, race=76), 10)
        self.assertEqual(walk('Exile Soldier', 20, race=76), 10)
        # So do a monster that guards by its name or its row, one that was seen standing a few times, and a race seen only standing.
        self.assertEqual(walk('Unseen Sentry', 20), 10)
        units = self.some('Unseen Boar', n=20)
        few = {'unseen boar': {'home': 0.7, 'units': 4}}
        for row, kinds, races, count in (({}, {}, {}, 15), ({'description': 'Tower Guard'}, {}, {}, 10), ({}, few, {}, 10),
                                         ({}, {}, {31: [6, 0]}, 10), ({}, {}, {31: [5, 0]}, 15), ({}, {}, {31: [6, 1]}, 15)):
            rules = self.rules(units, **row)
            rules.kinds['few'] = kinds
            rules.mixed(31)
            rules.races.update(races)
            self.assertEqual(len(choose.ours(rules, units, [])), count, (row, kinds, races))
        # Of a small camp one always stands.
        for n in (2, 3):
            for i in range(20):
                camp = [{**unit(1, 300 * i + 9 * j, 0), 'name': 'Unseen Boar', 'race': 31} for j in range(n)]
                self.assertIn(len(choose.ours(self.rules(camp), camp, [])), range(1, n), (n, i))

    def test_who_joins_as_the_second_half_comes_last(self):
        units = self.some('Unseen Boar', n=20, apart=3.0)
        half, more = choose.seats(units, True)
        self.assertEqual((len(half), len(more)), (10, 5))
        crowd, choose.CROWD = choose.CROWD, 12
        try:
            walk = choose.ours(self.rules(units), units, [])
        finally:
            choose.CROWD = crowd
        self.assertTrue(all(any(u is w for w in walk) for u in half), len(walk))
        self.assertLess(len(walk), 15)

    def test_the_two_of_a_staged_battle_stand(self):
        units = [{**u, 'world': 1061, 'position': (x, 0.0, z)} for u, (x, z) in
                 zip(self.some('Vilelimb Crawler', n=3), ((2438.753, -122.5931), (2497.167, -196.9077), (2400.0, -100.0)))]
        rules = self.rules(units)
        self.assertEqual([rules.may(u) for u in units], [None, None, choose.OTHERS])

    def test_a_group_s_creature_walks_when_the_list_names_it(self):
        for name in sorted(choose.GROUPS):
            self.assertEqual(self.may(name, creature2DifficultyId=8), choose.OTHERS, name)
        self.assertIsNone(self.may('Unseen Boar', creature2DifficultyId=8))
        self.assertIsNone(self.may('Fetid Glider', creature2DifficultyId=8, description='Fetid Glider [BAM]'))

    def test_two_at_a_gate_never_leave_it_both(self):
        for i in range(40):
            gate = [{**unit(1, 60 * i + x, 0, yaw=0.3), 'name': name, 'race': 76}
                    for x, name in ((0, 'Exile Guard'), (13.6, 'Exile Soldier'))]
            more = [{**unit(1, 60 * i + 5000 + x, 0, yaw=2 * x), 'name': name, 'race': 76}
                    for x, name in ((0, 'Exile Guard'), (30, 'Exile Soldier'))]
            rules = self.rules(gate + more)
            self.assertLessEqual(sum(u in gate for u in choose.ours(rules, gate + more, [])), 1)

    def test_a_post_has_a_short_circle(self):
        units = self.some('Exile Soldier', n=2)
        rules = self.rules(units)
        got = choose.ours(rules, units, [])
        self.assertEqual([rules.radius(u) for u in got], [5.5])

    def test_nobody_is_added_where_a_crowd_walks(self):
        old = [{**unit(2, 0.5 * i, 40), 'name': 'Y', 'race': 31} for i in range(choose.CROWD - 2)]
        near = self.some('Settled Boar', n=20, apart=5.0)
        far = [{**u, 'position': [u['position'][0] + 1000, 0, 0]} for u in near]
        got = choose.ours(self.rules(near + far), near + far, old)
        self.assertEqual(sum(u['position'][0] < 500 for u in got), 2)
        self.assertEqual(sum(u['position'][0] > 500 for u in got), 10)


class Critters(unittest.TestCase):
    """Small animals that players click, catch or kill move, by a list."""
    USE = {'spell4IdActivate00': 5, 'localizedTextIdActivateSpellText': 6, 'questAnimStateId': 7, 'creature2ArcheTypeId': choose.OBJECT,
           'uiFlags': choose.THING}
    FLY, JABBIT = 28977, 65448
    ROW, rules = OurChoice.ROW, OurChoice.rules

    def small(self, creature, n=2, x=0, apart=30.0):
        return [{**unit(creature, x + apart * i, 0), 'name': 'Lively Jabbit', 'race': 259} for i in range(n)]

    def test_one_of_the_list_moves_although_it_is_used(self):
        units = self.small(self.JABBIT)
        rules = self.rules(units, **self.USE)
        self.assertEqual(sorted(choose.critters(rules, units, [], set()), key=around.key), units)
        self.assertEqual((rules.kind(units[0])[0], rules.evidence(units[0])), (choose.CRITTER, 'ours'))
        # One that is not on the list stands.
        others = self.small(19950)
        self.assertEqual(choose.critters(self.rules(others, **self.USE), others, [], set()), [])

    def test_a_restless_one_moves_without_a_model_row(self):
        units = self.small(31054)
        rules = self.rules(units, **self.USE)
        rules.walk.clear()
        self.assertEqual(sorted(choose.critters(rules, units, [], set()), key=around.key), units)
        self.assertEqual((rules.kind(units[0]), rules.evidence(units[0])),
                         ((choose.RESTLESS, choose.FIGURES[choose.RESTLESS]), 'ours'))
        self.assertIsNone(choose.QUICK.match(choose.RESTLESS))

    def test_one_in_a_scene_or_without_a_speed_stands(self):
        for change in (lambda r, u: r.squaring.add(id(u)), lambda r, u: r.ringed.add(id(u)), lambda r, u: r.company.add(id(u)),
                       lambda r, u: r.attending.add(around.key(u)), lambda r, u: r.staged.add(u['creature']),
                       lambda r, u: r.vendors.add(u['creature']), lambda r, u: u.update(route=True),
                       lambda r, u: r.table[u['creature']].update(description='Captured Jabbit'),
                       lambda r, u: r.table[u['creature']].update(questIdGiven00=3), lambda r, u: r.walk.clear()):
            units = self.small(self.JABBIT, n=1)
            rules = self.rules(units, **self.USE)
            change(rules, units[0])
            self.assertEqual(choose.critters(rules, units, [], set()), [])
        # A flitterfly has no model with a speed: it flies all the same.
        flies = self.small(self.FLY, n=1)
        rules = self.rules(flies, **self.USE)
        rules.walk.clear()
        self.assertEqual(choose.critters(rules, flies, [], set()), flies)
        self.assertEqual(rules.kind(flies[0])[0], choose.FLYER)

    def test_no_more_than_a_crowd_the_flyers_first_and_one_without_a_way_takes_no_room(self):
        old = [{**unit(2, 0.5 * i, 40), 'name': 'Y', 'race': 31} for i in range(choose.CROWD - 3)]
        jabbits, flies = self.small(self.JABBIT, n=9, apart=2.0), self.small(self.FLY, n=2, x=1, apart=2.0)
        units = jabbits + flies
        got = choose.critters(self.rules(units, **self.USE), units, old, set())
        self.assertEqual((len(got), [u for u in got if u in flies]), (3, got[:2]))
        stuck = {around.key(flies[0]), around.key(old[0])}
        got = choose.critters(self.rules(units, **self.USE), units, old, stuck)
        self.assertEqual((len(got), sum(around.key(u) not in stuck for u in got)), (5, 4))


class Lookers(unittest.TestCase):
    """Creatures whose row names no model walk at the speed of their look, chosen after everybody else."""
    ROW, rules_of = {**OurChoice.ROW, 'creature2ModelInfoId': 0}, OurChoice.rules

    def boars(self, name='Roaming Boar', n=4, creature=1, x=0, apart=30.0):
        return [{**unit(creature, x + apart * i, 0, yaw=1.7 * i), 'name': name, 'race': 31} for i in range(n)]

    def rules(self, units, **row):
        rules = self.rules_of(units, **row)
        rules.looks = {u['creature']: (2.5, 1.4) for u in units}
        return rules

    def test_they_stand_until_their_look_counts_and_then_walk_by_the_same_rules(self):
        for name, walk, kind in (('Roaming Boar', 4, 'roaming boar'), ('Settled Boar', 2, choose.OTHERS), ('Exile Soldier', 2, choose.POST)):
            units = self.boars(name)
            rules = self.rules(units)
            self.assertEqual((rules.speed(units[0]), rules.busy(units[0]), rules.may(units[0])), (0, 'no walking speed', None))
            got = choose.lookers(rules, units, [], set())
            self.assertEqual((len(got), {rules.kind(u)[0] for u in got}), (walk, {kind}), name)
            # Afterwards everything is asked as before.
            self.assertEqual((rules.speed(units[0]), rules.by_look), (0, False))
        for change in (lambda r, u: r.looks.clear(), lambda r, u: r.scripted.add(1), lambda r, u: r.table[1].update(questIdGiven00=3),
                       lambda r, u: r.table[1].update(description='Captured Boar'), lambda r, u: [x.update(route=True) for x in u]):
            units = self.boars()
            rules = self.rules(units)
            change(rules, units)
            self.assertEqual(choose.lookers(rules, units, [], set()), [])

    def test_the_list_picked_by_hand_stands(self):
        for creature in (52367, 31562, 59261, 74814, 62722, 62379, 40618, 47976, 59263):
            units = self.boars(creature=creature)
            rules = self.rules(units)
            self.assertEqual((choose.lookers(rules, units, [], set()), rules.looked(creature)), ([], False))
        # Those who wait for help and those of the small animals' list have their own rule.
        self.assertFalse(choose.LOOK_STANDS & set(choose.CRITTERS))
        self.assertFalse((choose.STILL | choose.AT_REST) & (choose.USABLE | set(choose.CRITTERS) | choose.BIRDS))
        self.assertFalse(self.rules(self.boars(creature=28977)).looked(28977))

    def test_nobody_chosen_before_is_asked_again_and_a_crowd_is_kept_by_evidence_too(self):
        old = [{**unit(2, 0.5 * i, 40), 'name': 'Y', 'race': 31} for i in range(choose.CROWD - 3)]
        units = self.boars(n=9, apart=2.0)
        rules = self.rules(units)
        rules.camps, rules.chose = ['before'], {5: choose.POST}
        got = choose.lookers(rules, old + units, old, set())
        self.assertEqual((len(got), [u for u in got if u in old]), (3, []))
        self.assertEqual((rules.camps[0], rules.chose[5]), ('before', choose.POST))
        # Of the old ones, who has no way to go takes no room.
        self.assertEqual(len(choose.lookers(self.rules(units), old + units, old, {around.key(old[0])})), 4)

    def test_two_at_a_gate_stay_one_when_the_other_was_chosen_before(self):
        units = self.boars('Exile Soldier', n=2, apart=5.0)
        there = [{**unit(2, 2, 0), 'name': 'Exile Guard', 'race': 31}]
        rules = self.rules(units)
        rules.chose = {id(there[0]): choose.POST}
        self.assertEqual(choose.lookers(rules, units, there, set()), [])
        rules.chose = {}
        self.assertEqual(len(choose.lookers(rules, units, there, set())), 1)

    def test_a_part_of_a_kind_walks_and_the_next_is_asked_where_one_has_no_way(self):
        units = self.boars('Grazing Boar', n=10)
        rules = self.rules(units)
        rules.kinds['names']['grazing boar'] = {'home': 0.5, 'units': 9}
        got = choose.lookers(rules, units, [], set())
        self.assertEqual((len(got), len(rules.camps)), (5, 1))
        gone = {around.key(got[0])}
        rules = self.rules(units)
        rules.kinds['names']['grazing boar'] = {'home': 0.5, 'units': 9}
        again = choose.lookers(rules, units, [], gone)
        self.assertEqual((sum(around.key(u) not in gone for u in again), gone <= {around.key(u) for u in again}), (5, True))

    def test_who_has_a_model_or_walks_already_is_not_asked(self):
        units = self.boars(n=4)
        self.assertEqual(choose.lookers(self.rules(units, creature2ModelInfoId=7), units, [], set()), [])
        got = choose.lookers(self.rules(units), units, units[:2], set())
        self.assertEqual(got, units[2:])

    def test_the_trades_of_the_looks(self):
        for name in ('Illium Visitor', 'Thayd Dweller', 'Dominion Worker', 'Lowborn Servant', 'Skywatch Personnel', 'Exile Physician',
                     'XAS Physicist', 'XAS Excavator', 'XAS Cryptographer', 'XAS Archaeologist'):
            self.assertTrue(choose.FOLK.search(name), name)

    def test_it_walks_as_wide_as_its_look_and_is_in_the_way_as_before(self):
        rules = self.rules(self.boars(), modelScale=0.5)
        self.assertEqual((rules.width({'creature': 1}), rules.body({'creature': 1})), (0.7, 0.4))
        rules.looks = {1: (2.5, 8.0)}
        self.assertEqual(rules.width({'creature': 1}), 1.5)
        rules.looks = {}
        self.assertEqual(rules.width({'creature': 1}), rules.body({'creature': 1}))

    def test_what_the_looks_say(self):
        def shown(i, speed, radius, scale):
            return {'ID': i, 'walkLand': speed, 'hitRadius': radius, 'scale': scale}
        reader = types.SimpleNamespace(TblExtractor=lambda _path: types.SimpleNamespace(extract=lambda: [
            shown(1, 3.0, 1.0, 1.0), shown(2, 1.0, 2.0, 1.5), shown(3, 0.0, 1.0, 1.0)]))
        groups = [{'ID': 10, 'entries': [[1, 1]]}, {'ID': 11, 'entries': [[1, 1], [2, 1]]}, {'ID': 12, 'entries': [[1, 1], [3, 1]]},
                  {'ID': 13, 'entries': [[1, 1], [4, 1]]}]
        table = {i: {'creature2DisplayGroupId': g, 'creature2ModelInfoId': m} for i, (g, m) in enumerate(
            ((10, 0), (11, 0), (12, 0), (13, 0), (0, 0), (10, 7)))}
        with unittest.mock.patch.dict(sys.modules, tbl_extractor=reader), unittest.mock.patch.object(gen.captured, 'rows', lambda *_: groups):
            # The slowest and the widest look; none when a look has no speed or is unknown, nor for one that has a model.
            self.assertEqual(gen.captured.looks(table), {0: (3.0, 1.0), 1: (1.0, 3.0)})

    def test_the_file_names_the_speed_of_who_walks_by_its_look(self):
        rows = [[i, 0.0, 0.0, 0.0, 'a', 'name', 8, [100, 0, 0], [[0, 1, []]]] for i in (1, 2, 28977)]
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'out.json')
            gen.write(path, {'1': rows}, {'names': {'a': {'home': 0.2, 'units': 9}}, 'races': {}, 'source': 'test'},
                      {1: (2.5, 1.0), 3: (1.0, 1.0), 28977: (3.0, 1.0)})
            with open(path) as f:
                self.assertEqual(json.load(f)['speeds'], {'1': 2.5})


class People(unittest.TestCase):
    """The people who still stand walk by our choice too, chosen after everybody else."""
    ROW, rules_of = OurChoice.ROW, OurChoice.rules

    def folk(self, name='Thayd Citizen', n=8, creature=1, x=0, apart=30.0, race=76):
        return [{**unit(creature, x + apart * i, 0, yaw=1.7 * i), 'name': name, 'race': race} for i in range(n)]

    def rules(self, units, hostile=False, **row):
        rules = self.rules_of(units, **row)
        rules.hostile, rules.watching, rules.told, rules.looks, rules.chose = lambda u: hostile, set(), set(), {}, {}
        return rules

    def walk(self, units, hostile=False, before=(), stuck=(), **row):
        return choose.people(self.rules(units, hostile, **row), units, list(before), set(stuck))

    def test_three_quarters_of_a_camp_walk_and_who_walks_already_counts(self):
        units = self.folk(n=20)
        self.assertEqual(len(self.walk(units)), 15)
        before = units[::2]
        got = self.walk(units, before=before)
        self.assertEqual((len(got), [u for u in got if any(u is b for b in before)]), (5, []))
        # Of a small camp one always stands; one alone may walk.
        for n in (2, 3):
            for i in range(20):
                self.assertIn(len(self.walk(self.folk(n=n, x=300 * i))), range(1, n))
        # Animals are none of this rule's.
        self.assertEqual(self.walk(self.folk('Unseen Boar', race=31)), [])
        # (nor do they count in a camp of people who have the same name)
        beasts = [{**u, 'race': 31} for u in self.folk(n=20, x=15)]
        self.assertEqual(len(self.walk(units + beasts, before=beasts)), 15)

    def test_the_share_of_a_kind_that_was_seen(self):
        # A kind part of which stood walks by its own figures, at least the half; one of the wild ones by the race's figures as all others do.
        names = {'seen folk': {'home': 0.7, 'units': 9}, 'moving folk': {'home': 0.4, 'units': 9}, 'still folk': {'home': 0.9, 'units': 9}}
        for name, hostile, home, count in (('Seen Folk', True, None, 10), ('Moving Folk', True, None, 12), ('Still Folk', True, None, 10),
                                           ('Still Folk', False, None, 15), ('Vandarin Reaper', True, 0.7, 15), ('Vandarin Reaper', False, 0.7, 10),
                                           ('Thayd Citizen', True, None, 15)):
            units = self.folk(name, n=20)
            rules = self.rules(units, hostile, factionId=218)
            rules.kinds['names'] = names
            rules.kinds['races'] = {'76': {'home': home, 'units': 40}} if home else {}
            self.assertEqual(len(choose.people(rules, units, [], set())), count, (name, hostile))

    def test_who_stands_all_the_same(self):
        for name in ('Merchant Sam', 'Wounded Trooper', 'Ulgar Soulslave', 'Battalion Sniper'):
            self.assertEqual(self.walk(self.folk(name)), [], name)
        for row in ({'questIdGiven00': 5}, {'spell4IdActivate00': 5}, {'prerequisiteIdVisibility': 5}, {'description': 'Thug [BAM]'},
                    {'description': 'Illium Traveler - Barfly'}, {'creature2DifficultyId': 8}, {'modelSequenceIdAnimationPriority01': 55}):
            self.assertEqual(self.walk(self.folk(), **row), [], row)
            # (nor when the figures of its kind say that part of it moved)
            units = self.folk('Seen Folk')
            rules = self.rules(units, **row)
            rules.kinds['names'] = {'seen folk': {'home': 0.5, 'units': 9}}
            self.assertEqual(choose.people(rules, units, [], set()), [], row)
        for creature in (12658, 41287, 47599, 17058):
            self.assertEqual(self.walk(self.folk(creature=creature)), [], creature)
        for what in ('squaring', 'ringed', 'company', 'talking'):
            units = self.folk()
            rules = self.rules(units)
            setattr(rules, what, {id(u) for u in units})
            self.assertEqual(choose.people(rules, units, [], set()), [], what)

    def test_who_was_read_by_hand_stands(self):
        for creature, world, x, z, does in ((17058, 1, 0, 0, True), (22076, 1, 0, 0, True), (1, 1061, 2494.6123, -197.4456, True),
                                            (1, 51, 2494.6123, -197.4456, False), (1, 1061, 2496.6, -197.4, False)):
            self.assertEqual(choose.Rules.by_hand({'creature': creature, 'world': world, 'position': (x, 5.0, z)}), does, (creature, world, x, z))

    def test_who_has_a_name_of_its_own_takes_a_few_steps(self):
        def one(name, **row):
            units = self.folk(name, n=1)
            rules = self.rules(units, **row)
            return [(rules.kind(u)[0], rules.radius(u)) for u in choose.people(rules, units, [], set())]
        self.assertEqual(one('Lady Marcia', description='Lady Marcia - Illium Flavor'), [(choose.NAMED, 5.0)])
        self.assertEqual(one('Dominion Sergeant'), [(choose.POST, 5.5)])
        for words in ('Agent Vivax - F&F Questgiver', 'Hecate - M1645', 'Lord Venator - Q5922', 'Luktor [AG2-CBC]', 'Illium - Museum Curator',
                      'Zhur - Speech - Levian Bay', 'Ullana - RangedDPS', 'Agent Tychon - Shiphand: Void Hunter'):
            self.assertEqual(one('Lady Marcia', description=words), [], words)
        for row in ({'questIdGiven00': 5}, {'taxiNodeId': 5}, {'spell4IdActivate00': 5}):
            self.assertEqual(one('Lady Marcia', **row), [], row)
        self.assertIsNone(self.rules(self.folk('Lady Marcia', n=1)).may(self.folk('Lady Marcia', n=1)[0]))

    def test_healthy_people_a_quest_uses_walk_when_the_list_names_them(self):
        for creature, count in ((53063, 6), (39026, 6), (17214, 0), (31211, 0)):
            units = self.folk(creature=creature)
            rules = self.rules(units, spell4IdActivate00=5, prerequisiteIdAnimState=6, activationFlags=0x80)
            rules.asked = {creature}
            self.assertEqual(len(choose.people(rules, units, [], set())), count, creature)
            # (by the other rules they stand as before)
            self.assertEqual({rules.busy(u, ours=True) for u in units}, {'used or talked to'})
            rules.scripted = {creature}
            rules.chose = {}
            self.assertEqual(choose.people(rules, units, [], set()), [])

    def test_to_face_somebody_with_a_line_to_say_holds_nobody_here(self):
        units = self.folk()
        rules = self.rules(units)
        rules.attending, rules.watching = {around.key(u) for u in units}, set()
        self.assertEqual((rules.may(units[0]), len(choose.people(rules, units, [], set()))), (None, 6))
        rules.watching = rules.attending
        rules.chose = {}
        self.assertEqual(choose.people(rules, units, [], set()), [])
        rules.told, rules.table = {9}, {1: {**OurChoice.ROW, 'gossipSetId': 5}, 2: {**OurChoice.ROW, 'gossipSetId': 9},
                                        3: {**OurChoice.ROW, 'spell4IdActivate00': 5}}
        said = [(rules.scene(u), rules.scene(u, lines=False)) for u in ({'creature': i, 'name': 'X'} for i in (1, 2, 3))]
        self.assertEqual(said, [(True, False), (True, True), (True, True)])

    def test_people_have_their_own_room_and_each_counts_once(self):
        beasts = [{**unit(2, 0.5 * i, 40), 'name': 'Y', 'race': 31} for i in range(120)]
        near = self.folk(n=60, apart=2.0)
        self.assertEqual(len(self.walk(near + beasts, before=beasts)), choose.PEOPLE_CROWD)
        there = [{**unit(3, 0.5 * i, 30), 'name': 'Z', 'race': 76} for i in range(30)]
        self.assertEqual(len(self.walk(near + there, before=there, stuck=())), choose.PEOPLE_CROWD - 30)
        # One without a way to go takes no room.
        self.assertEqual(len(self.walk(near + there, before=there, stuck={around.key(u) for u in there[:10]})), choose.PEOPLE_CROWD - 20)

    def test_where_one_has_no_way_to_go_the_next_is_asked(self):
        units = self.folk(n=8)
        first = self.walk(units)
        gone = {around.key(first[0]), around.key(first[1])}
        again = self.walk(units, stuck=gone)
        self.assertEqual((len(first), sum(around.key(u) not in gone for u in again)), (6, 6))
        self.assertTrue(gone <= {around.key(u) for u in again})

    def test_of_the_posts_at_a_gate_one_stays(self):
        for i in range(30):
            gate = [{**unit(1, 60 * i + x, 0, yaw=0.3), 'name': name, 'race': 76} for x, name in ((0, 'Exile Guard'), (13, 'Exile Soldier'))]
            self.assertLessEqual(len(self.walk(gate)), 1)
            self.assertEqual(self.walk(gate, before=gate[:1]) if self.paced(gate) else [], [])
        # Of more than two at one place more than one may pace, but not two side by side, and not all.
        row = [{**unit(1, 9.0 * i, 9.0 * (i % 2), yaw=2.1 * i), 'name': 'Exile Guard', 'race': 76} for i in range(8)]
        got = self.walk(row)
        self.assertIn(len(got), range(3, 7))
        close = [{**unit(1, 5.0 * i, 0, yaw=2.1 * i), 'name': 'Exile Guard', 'race': 76} for i in range(4)]
        self.assertTrue(all(abs(a['position'][0] - b['position'][0]) >= choose.PAIR / 2 for a in self.walk(close)
                            for b in self.walk(close) if a['position'] != b['position']))

    def paced(self, gate):
        rules = self.rules(gate)
        rules.chose = {id(gate[0]): choose.POST}
        self.assertEqual(choose.people(rules, gate, gate[:1], set()), [])
        return False

    def test_a_camp_s_first_comes_before_another_s_second(self):
        big, small = self.folk('Exile Explorer', n=56, apart=1.0), self.folk('Thayd Citizen', n=4, creature=2, x=10.5, apart=3.0)
        got = self.walk(big + small)
        self.assertEqual((len(got), sum(u['creature'] == 2 for u in got)), (choose.PEOPLE_CROWD, 3))

    def test_the_birds_over_greenfield_fly_among_a_crowd(self):
        beasts = [{**unit(2, 0.5 * i, 40), 'name': 'Y', 'race': 31} for i in range(100)]
        birds = self.folk('Ripbeak Slayer', n=4, creature=24108, race=38)
        self.assertEqual(self.walk(birds + beasts, before=beasts), birds)
        self.assertEqual(self.walk(birds + beasts, before=beasts, questIdGiven00=3), [])

    def test_nobody_else_is_asked_and_the_looks_count_only_meanwhile(self):
        units = self.folk()
        rules = self.rules(units, creature2ModelInfoId=0)
        self.assertEqual(choose.people(rules, units, [], set()), [])
        rules.looks = {1: (2.5, 1.4)}
        rules.chose = {5: choose.POST}
        self.assertEqual((len(choose.people(rules, units, [], set())), rules.by_look, rules.chose[5]), (6, False, choose.POST))

    def test_people_without_a_way_are_tried_in_a_small_circle(self):
        rules = types.SimpleNamespace(radius=lambda u: u['r'])
        for race, r, circles in ((76, 10.0, (10.0, 4.0)), (76, 5.5, (5.5, 4.0)), (31, 10.0, (10.0,)), (76, 4.0, (4.0,))):
            self.assertEqual(gen.circles(rules, {'race': race, 'r': r}), circles)


class Elsewhere(unittest.TestCase):
    """The units of a place that came later are chosen after everybody else."""
    ROW, rules = OurChoice.ROW, OurChoice.rules

    def boars(self, creature, x, n):
        return [{**unit(creature, x + 2.0 * i, 0), 'name': 'Roaming Boar', 'race': 31, 'blind': True} for i in range(n)]

    def test_they_keep_the_crowd_whatever_the_evidence_says_and_nobody_else_s_kind_changes(self):
        old = [{**unit(1, 0.5 * i, 40), 'name': 'Y', 'race': 31} for i in range(choose.FULL - choose.PEOPLE_CROWD - 3)]
        new = self.boars(1, 0, 9)
        rules = self.rules(old)
        rules.camps, rules.chose = ['before'], {5: choose.POST}
        got = choose.elsewhere(rules, new, new, old, set())
        self.assertEqual((len(got), [u for u in got if u in old]), (3, []))
        self.assertEqual((rules.camps[0], rules.chose[5]), ('before', choose.POST))
        self.assertEqual(rules.named['Roaming Boar'], 9)

    def test_a_rare_seen_in_several_places_and_those_read_by_hand_stand_where_nobody_was_captured(self):
        for creature in (62104, 32538):         # (Cerebros, an asteroid)
            new = [{**u, 'world': choose.FARSIDE} for u in self.boars(creature, 0, 3)]
            self.assertEqual(choose.elsewhere(self.rules(new), new, new, [], set()), [])
            seen = [{k: v for k, v in u.items() if k != 'blind'} for u in new]
            self.assertEqual(len(choose.elsewhere(self.rules(seen), seen, seen, [], set())), 3)

    def test_nobody_walks_in_the_place_of_who_was_read_by_hand(self):
        camp = [{**u, 'creature': 32538 if i < 4 else 1} for i, u in enumerate(self.boars(1, 0, 8))]
        with unittest.mock.patch.object(choose, 'added', lambda *_: []), unittest.mock.patch.object(choose, 'critters', lambda *_: []), \
                unittest.mock.patch.object(choose, 'lookers', lambda *_: []), unittest.mock.patch.object(choose, 'people', lambda *_: []):
            rules = self.rules(camp)
            rules.most = lambda _u: (choose.OTHERS, choose.THREE_QUARTERS)
            got = choose.elsewhere(rules, camp, camp, [], set())
        self.assertEqual([u['creature'] for u in got], [1, 1])      # three quarters of the eight, of whom four stand by hand

    def test_one_placed_by_hand_is_asked_only_when_it_is_there_to_be_fought_and_stands_as_any_other(self):
        entry = {'world_id': 51, 'creature_id': 1, 'entity_type': 0, 'position': [0, 0, 0], 'rotation': [0, 0, 0], 'role': 'kill'}
        load, given = gen.captured.load, [entry, {**entry, 'keep_height': True}, {**entry, 'wander': 5},
                                          {**entry, 'rotation': [1, 0, 0]}, {**entry, 'role': 'talk'}]
        with unittest.mock.patch.object(gen.captured, 'load', lambda name, *more: {'spawns': given}
                                        if name == 'designed_spawns.json' else load(name, *more)):
            got = [(u['for'], u.get('blind', False)) for u in gen.captured.placed({})]
        self.assertEqual(got, [('kill', True), (None, True), (None, True), ('kill', False), ('talk', True)])

    def test_what_moved_is_said_by_the_captured_ones_alone(self):
        rules = self.rules([])
        units = list(rules.units)
        rules.join(self.boars(1, 0, 3), [])
        self.assertEqual(rules.units, units)


class Round(unittest.TestCase):
    WALKER, STANDS, FAR = unit(1, 0, 0), unit(2, 4, 0), unit(3, 0, 20)

    class Sizes:
        body = width = staticmethod(lambda _u: 0.4)
        hostile = staticmethod(lambda _u: False)

    def around(self, *units, walkers=(), people=()):
        return around.Around(1, list(units), {around.key(u) for u in walkers}, lambda _u: 0.4, lambda u: u['creature'] in people)

    @staticmethod
    def line(x, z, n=20):
        return [(x * i / n, 0, z * i / n) for i in range(n + 1)]

    def test_no_walk_leads_through_a_unit_that_stands(self):
        others = self.around(self.WALKER, self.STANDS, walkers=[self.WALKER])
        self.assertFalse(others.free((0, 0, 0), self.line(8, 0), 0.4))
        self.assertFalse(others.free((0, 0, 0), self.line(8, 1), 0.4))
        self.assertTrue(others.free((0, 0, 0), self.line(8, 3), 0.4))
        self.assertTrue(others.free((0, 0, 0), self.line(3, 0), 0.4))
        # On the floor above it, it is in nobody's way.
        above = self.around(self.WALKER, unit(2, 4, 0, y=5.0), walkers=[self.WALKER])
        self.assertTrue(above.free((0, 0, 0), self.line(8, 0), 0.4))

    def test_one_captured_beside_another_may_leave_it_but_come_no_nearer(self):
        others = self.around(self.WALKER, unit(2, 0.5, 0), walkers=[self.WALKER])
        self.assertTrue(others.free((0, 0, 0), self.line(-4, 0), 0.4))
        self.assertFalse(others.free((0, 0, 0), self.line(4, 0), 0.4))

    def test_a_place_is_one_walkers(self):
        other = unit(2, 6, 0)
        others = self.around(self.WALKER, other, walkers=[self.WALKER, other])
        self.assertFalse(others.own(self.WALKER, (6, 0, 0.3), 0.4))
        self.assertTrue(others.own(self.WALKER, (3, 0, 0), 0.4))
        others.take(self.WALKER, (3, 0, 0), 0.4)
        self.assertFalse(others.own(other, (3, 0, 0.2), 0.4))
        self.assertTrue(others.own(self.WALKER, (3, 0, 0.2), 0.4))

    def test_of_two_captured_on_one_spot_the_first_walks(self):
        other = unit(2, 0.2, 0)
        others = self.around(self.WALKER, other, walkers=[self.WALKER, other])
        self.assertEqual([others.second(u) for u in (self.WALKER, other)], [False, True])
        # The other one was looked at in an earlier round and walks: it keeps its place.
        others.settled = {around.key(other)}
        self.assertEqual([others.second(u) for u in (self.WALKER, other)], [True, False])

    def test_who_starts_fights_keeps_away_from_the_people_players_come_to(self):
        others = self.around(self.WALKER, self.FAR, walkers=[self.WALKER], people=[3])
        self.assertTrue(others.quiet((0, 0, 0), self.line(0, 4.9)))
        self.assertFalse(others.quiet((0, 0, 0), self.line(0, 6)))
        # Captured nearer than that: it does not come nearer still.
        near = self.around(self.WALKER, unit(3, 0, 10), walkers=[self.WALKER], people=[3])
        self.assertTrue(near.quiet((0, 0, 0), self.line(0, -6)))
        self.assertFalse(near.quiet((0, 0, 0), self.line(0, 2)))

    def test_a_walker_that_turned_out_to_stand_is_in_the_way_of_the_others(self):
        other = unit(2, 4, 0)
        others = self.around(self.WALKER, other, walkers=[self.WALKER, other])
        # Two places, 8 m east past the other one and 4 m north, and a leg between them.
        row = [1, 0.0, 0.0, 0.0, 'race 1', 'race', 8, [800, 0, 0, 0, 0, 400], [[0, 1, []], [0, 2, []], [1, 2, []]]]
        rows, stands = gen.settle([row], [[2, 4.0, 0.0, 0.0, 'no way to go']], others, self.Sizes)
        self.assertEqual(rows, [row[:7] + [[0, 0, 400], [[0, 1, []]]]])
        self.assertEqual(len(stands), 1)
        rows, stands = gen.settle([row[:7] + [[800, 0, 0], [[0, 1, []]]]], [[2, 4.0, 0.0, 0.0, 'x']], others, self.Sizes)
        self.assertEqual((rows, len(stands)), ([], 2))

    def test_who_stands_is_in_the_way_with_its_whole_body_however_narrow_its_own_way(self):
        class Guards(self.Sizes):
            body = staticmethod(lambda _u: 1.2)

        row = [1, 0.0, 0.0, 0.0, choose.POST, 'ours', 5.5, [800, 0, 200], [[0, 1, []]]]
        for sizes, walks in ((self.Sizes, 1), (Guards, 0)):
            other = unit(2, 4, 0)
            others = self.around(self.WALKER, other, walkers=[self.WALKER, other])
            # The way passes 0.97 m from the one that turned out to stand, whose body reaches 1.2 m.
            rows, _stands = gen.settle([row], [[2, 4.0, 0.0, 0.0, 'x']], others, sizes)
            self.assertEqual(len(rows), walks)

    def test_a_narrow_way_has_the_headroom_of_the_whole_body(self):
        self.assertEqual((gen.headroom(0.4), gen.headroom(1.2)), (1.8, 2.4))

    def flight(self, lift, home=(0.0, 0.0, 0.0)):
        walks = gen.Walks.__new__(gen.Walks)
        walks.lift, walks.home = lift, home
        return walks

    def test_one_that_flies_comes_down_to_where_a_player_reaches_it(self):
        way = [(i, 0.1 * i, 0) for i in range(6)]
        self.assertIs(self.flight(0.0).flown(way), way)
        high = self.flight(6.0).flown(way)
        self.assertEqual((high[0][1], round(high[-1][1], 6)), (6.0, 0.5 + gen.LOW))
        self.assertEqual([p[1] for p in high], sorted((p[1] for p in high), reverse=True))
        # Between two places it stays low, and one that hung lower than that keeps its height.
        self.assertTrue(all(abs(q[1] - p[1] - gen.LOW) < 1e-9 for p, q in zip(way, self.flight(6.0, (9.0, 0, 9.0)).flown(way))))
        self.assertTrue(all(abs(q[1] - p[1] - 1.8) < 1e-9 for p, q in zip(way, self.flight(1.8).flown(way))))

    def test_a_new_walker_cannot_take_a_place_of_a_row_that_is_there(self):
        old, new = unit(1, 0, 0), unit(2, 6, 0)
        others = self.around(old, new, walkers=[old, new])
        row = [1, 0.0, 0.0, 0.0, choose.OURS, 'ours', 8, [300, 0, 200], [[0, 1, []]]]
        gen.claim({'1': [row]}, {1: others}, lambda _r: 0.4)
        self.assertFalse(others.own(new, (3, 0, 2), 0.4))
        self.assertTrue(others.own(new, (6, 0, 4), 0.4))

    def test_every_walk_is_looked_at_also_when_nobody_turned_out_to_stand(self):
        # A designed unit placed on the way after the walks were made.
        others = self.around(self.WALKER, self.STANDS, walkers=[self.WALKER])
        row = [1, 0.0, 0.0, 0.0, 'race 1', 'race', 8, [800, 0, 0, 0, 0, 400], [[0, 1, []], [0, 2, []]]]
        rows, stands = gen.settle([row], [], others, self.Sizes)
        self.assertEqual((rows, stands), ([row[:7] + [[0, 0, 400], [[0, 1, []]]]], []))

    def test_who_starts_fights_gives_up_the_walks_too_near_to_someone_new(self):
        # A designed unit players come to, placed 14.5 m away after the walks were made.
        row = [1, 0.0, 0.0, 0.0, 'race 1', 'race', 8, [0, 0, 400, 0, 0, -400], [[0, 1, []], [0, 2, []]]]
        for fights, left in ((True, row[:7] + [[0, 0, -400], [[0, 1, []]]]), (False, row)):
            seen, sizes = [], types.SimpleNamespace(body=lambda _u: 0.4, width=lambda _u: 0.4)
            sizes.hostile = lambda u: seen.append(u) or fights
            others = self.around({**self.WALKER, 'faction': 7}, unit(3, 0, 14.5), walkers=[self.WALKER], people=[3])
            self.assertEqual(gen.settle([row], [], others, sizes), ([left], []))
            # By the faction it was captured with, as when its walk was made.
            self.assertEqual(seen, [{'creature': 1, 'faction': 7}])


@unittest.skipIf(importlib.util.find_spec('numpy') is None, 'needs numpy, as the geometry does')
class Hovering(unittest.TestCase):
    """`Open` over a floor at height 0 with a hill, a wall or a hole."""
    FLOOR = [((-20, 0, -20), (-20, 0, 20), (20, 0, 20)), ((-20, 0, -20), (20, 0, 20), (20, 0, -20))]

    class Dry:
        def __init__(self, top=None):
            self.top = top

        def depth(self, x, y, z):
            return max(self.top - y, 0) if self.top is not None and x > 2 else 0

    @staticmethod
    def flat(x0, x1, y0, y1=None):
        """Two triangles over x0 to x1, from height y0 to y1."""
        y1 = y0 if y1 is None else y1
        return [((x0, y0, -20), (x0, y0, 20), (x1, y1, 20)), ((x0, y0, -20), (x1, y1, 20), (x1, y1, -20))]

    @staticmethod
    def scene(floor, faces=(), source=5):
        sys.path.insert(0, os.path.join(gen.ROOT, 'tools', 'traversal'))
        from walk import Scene
        return Scene([*floor, *faces], [0] * len(floor) + [source] * len(faces), (-30, -30, -30), (30, 30, 30))

    def open(self, y, faces=(), hostile=False, top=None, floor=FLOOR, units=(), people=()):
        scene = self.scene(floor, faces)
        others = Round.around(Round(), unit(1, 0, 0), *units, walkers=[unit(1, 0, 0)], people=people)
        return gen.Open(scene, self.Dry(top), (0.0, y, 0.0), 8.0, 0.4, 1.8, 0.0, unit(1, 0, 0), others, hostile)

    def test_it_keeps_its_height_and_one_that_fights_comes_down(self):
        for hostile, low in ((False, 6.0), (True, gen.LOW)):
            ways = self.open(6.0, hostile=hostile)
            path = ways.leg(ways.home, (6.0, 6.0, 0.0))
            self.assertEqual((path[0][1], round(path[-1][1], 3)), (6.0, low))
            places, legs = ways.all()
            self.assertEqual(len(places), gen.POINTS)
            self.assertTrue(all(abs(p[1] - low) < 0.01 for p in places))
            self.assertGreater(len(legs), gen.POINTS)

    def test_it_goes_over_a_rock_and_not_through_a_wall(self):
        rock = [((3, 0.8, -9), (3, 0.8, 9), (4, 0.8, 9)), ((3, 0.8, -9), (4, 0.8, 9), (4, 0.8, -9))]
        ways = self.open(1.5, rock)
        path = ways.leg(ways.home, (7.0, 1.5, 0.0))
        # (as high over the rock as over the floor, already before it)
        self.assertTrue(all(y >= 0.8 + 1.5 - 0.01 for x, y, _ in path if 3 <= x <= 4))
        wall = [((3, 0, -9), (3, 9, 9), (3, 0, 9)), ((3, 0, -9), (3, 9, -9), (3, 9, 9))]
        ways = self.open(1.5, wall)
        self.assertIsNone(ways.leg(ways.home, (7.0, 1.5, 0.0)))
        self.assertIsNotNone(ways.leg(ways.home, (-7.0, 1.5, 0.0)))

    def test_water_is_its_floor_and_over_nothing_it_does_not_go(self):
        lake = [((2, -9, -20), (2, -9, 20), (20, -9, 20)), ((2, -9, -20), (20, -9, 20), (20, -9, -20))]
        shore = [((-20, 0, -20), (-20, 0, 20), (2, 0, 20)), ((-20, 0, -20), (2, 0, 20), (2, 0, -20))]
        ways = self.open(1.5, lake, top=-0.5, floor=shore)
        self.assertAlmostEqual(ways.leg(ways.home, (7.0, 1.5, 0.0))[-1][1], 1.0)
        ways = self.open(1.5, floor=shore)
        self.assertIsNone(ways.leg(ways.home, (7.0, 1.5, 0.0)))

    def test_who_stands_on_a_prop_stays_on_props(self):
        sys.path.insert(0, os.path.join(gen.ROOT, 'tools', 'traversal'))
        from walk import Scene
        low = [((-3, 0.4, -9), (-3, 0.4, 9), (3, 0.4, 9)), ((-3, 0.4, -9), (3, 0.4, 9), (3, 0.4, -9))]
        scene = Scene([*self.FLOOR, *low], [0, 0, 7, 7], (-30, -30, -30), (30, 30, 30))
        others = Round.around(Round(), unit(1, 0, 0), walkers=[unit(1, 0, 0)])
        args = scene, self.Dry(), (0.0, 0.4, 0.0), 8.0, 0.4, 1.8, 0.0, unit(1, 0, 0), others, False
        self.assertTrue(any(abs(p[0]) > 3 for p in gen.Walks(*args).all()[0]))
        others.places.clear()
        places, legs = gen.Raised(*args).all()
        self.assertTrue(places and legs)
        self.assertTrue(all(abs(p[0]) <= 3 and abs(p[1] - 0.4) < 0.01 for p in places))
        # (on it, not over or under it)
        self.assertEqual([gen.Raised(*args).on_prop((1.0, y, 1.0)) for y in (0.3, 0.4, 0.5)], [False, True, False])

    def test_a_walk_on_the_ground_goes_onto_no_rock_or_floor_the_client_would_draw_it_in(self):
        for top, goes in ((0.4, True), (0.9, False)):
            # A ramp up to a rock's top at 3 to 5 m, and down again behind it.
            rock = [*self.flat(1, 3, 0, top), *self.flat(3, 5, top), *self.flat(5, 7, top, 0)]
            for walks in (gen.Walks, gen.Raised):
                others = Round.around(Round(), unit(1, 0, 0), walkers=[unit(1, 0, 0)])
                ways = walks(self.scene(self.FLOOR, rock), self.Dry(), (0.0, 0.0, 0.0), 8.0, 0.2, 1.8, 0.0, unit(1, 0, 0), others, False)
                ways.on_prop = lambda p: True
                onto, over, off = (ways.leg(ways.home, (x, 0.0, 0.0)) is not None for x in (4.0, 8.0, -4.0))
                self.assertEqual((onto, over, off), (goes or walks is gen.Raised,) * 2 + (True,), (top, walks))

    def test_the_height_of_a_walk_on_a_prop_follows_it_closely(self):
        hump = [(x / 4, 0.1 if 8 <= x <= 12 else 0.0, 0.0) for x in range(21)]
        self.assertEqual(gen.bends(hump, gen.Walks.BEND), [])
        self.assertTrue(gen.bends(hump, gen.Raised.BEND))
        # A ridge of 0.1 m across a deck: the ways over it, from home and between two places, have it when nothing else sets the unit down.
        deck = [t for x0, x1, y0, y1 in ((-20, 2, 0.4, 0.4), (2, 2.5, 0.4, 0.5), (2.5, 3.5, 0.5, 0.5), (3.5, 4, 0.5, 0.4), (4, 20, 0.4, 0.4))
                for t in self.flat(x0, x1, y0, y1)]
        for walks, bent in ((gen.Walks, {False}), (gen.Raised, {False, True})):
            others = Round.around(Round(), unit(1, 0, 0), walkers=[unit(1, 0, 0)])
            _places, legs = walks(self.scene((), deck), self.Dry(), (0.0, 0.4, 0.0), 8.0, 0.4, 1.8, 0.0, unit(1, 0, 0), others, False).all()
            self.assertEqual({bool(way) for at, _, way in legs if at == 0}, bent)
            self.assertEqual({bool(way) for at, _, way in legs if at > 0}, bent)

    def test_a_walk_on_a_prop_is_marked_in_the_file(self):
        got, _why = gen.written((0.0, 0.0, 0.0), [(3.0, 0.0, 0.0)], [(0, 1, [])], mark=1)
        self.assertEqual(got, ([300, 0, 0], [[0, 1, []]], 1))
        row = [1, 0.0, 0.0, 0.0, choose.OURS, 'ours', 8, *got]
        others = Round.around(Round(), unit(1, 0, 0), walkers=[unit(1, 0, 0)])
        self.assertEqual(gen.clear(row, others, 0.4), row)

    def test_a_hostile_one_stays_in_reach_from_the_terrain_and_so_does_one_that_was(self):
        # Up a crag at 1.7 in 2, 3.4 m high: a prop, which a player on the terrain does not stand on.
        crag = [*self.flat(3, 7, 0, 3.4), *self.flat(7, 15, 3.4)]
        there = (7.5, 0.0, 0.0)
        for y, hostile, goes in ((6.0, False, True), (6.0, True, False), (3.0, True, False), (3.0, False, False)):
            ways = self.open(y, crag, hostile)
            self.assertEqual((y, hostile, ways.leg(ways.home, there) is not None), (y, hostile, goes))
            self.assertIsNotNone(ways.leg(ways.home, (-7.5, 0.0, 0.0)))
        # On the terrain itself it may go up as high.
        ways = self.open(3.0, hostile=True, floor=[*self.flat(-20, 3, 0), *crag])
        self.assertIsNotNone(ways.leg(ways.home, there))
        # One that hangs low over a deck goes about on it, and one over a cave's floor has no terrain below.
        deck = self.flat(-20, 20, 6)
        self.assertIsNotNone(self.open(8.0, deck, hostile=True).leg((0.0, 8.0, 0.0), there))
        self.assertIsNone(self.open(12.0, deck, hostile=True).leg((0.0, 12.0, 0.0), there))
        cave = gen.Open(self.scene((), deck, source=-3), self.Dry(), (0.0, 12.0, 0.0), 8.0, 0.4, 1.8, 0.0, unit(1, 0, 0),
                        Round.around(Round(), unit(1, 0, 0), walkers=[unit(1, 0, 0)]), True)
        self.assertIsNotNone(cave.leg(cave.home, there))

    def test_it_goes_neither_too_steep_nor_too_far_up_or_down(self):
        ridge = [*self.flat(2, 4, 0, 3), *self.flat(4, 4.5, 3), *self.flat(4.5, 6.5, 3, 0)]
        ways = self.open(6.0, ridge)
        self.assertIsNone(ways.leg(ways.home, (8.0, 6.0, 0.0)))
        self.assertIsNotNone(ways.leg(ways.home, (-8.0, 6.0, 0.0)))
        for fall, goes in ((-3.5, True), (-5.0, False)):
            ways = self.open(6.0, floor=self.flat(-20, 1, 0) + self.flat(1, 7, 0, fall) + self.flat(7, 20, fall))
            self.assertEqual(ways.leg(ways.home, (8.0, 6.0, 0.0)) is not None, goes)

    def test_it_goes_round_who_stands_and_keeps_away_from_the_people(self):
        ways = self.open(1.5, units=[unit(2, 4, 0, y=1.5)])
        self.assertIsNone(ways.leg(ways.home, (8.0, 1.5, 0.0)))
        self.assertIsNotNone(ways.leg(ways.home, (0.0, 1.5, 8.0)))
        for hostile in (False, True):
            ways = self.open(1.5, hostile=hostile, units=[unit(3, 18, 0)], people=[3])
            self.assertEqual(ways.leg(ways.home, (8.0, 1.5, 0.0)) is None, hostile)

    def looked(self, y, faces=(), source=5, floor=FLOOR, **how):
        """What `unit_walks` says of a unit at that height: on what it walks, or why it stands."""
        sys.path.insert(0, os.path.join(gen.ROOT, 'tools', 'placement_check'))
        this = unit(1, 0, 0, y=y)
        found, why = gen.unit_walks(self.scene(floor, faces, source), {source: 'a prop'}, self.Dry(), this, 8.0, 0.4, 1.8,
                                    Round.around(Round(), this, walkers=[this]), False, **how)
        return why or ('a prop' if len(found) == 3 else True)

    def test_on_what_a_unit_walks_and_when_it_goes_through_the_air(self):
        walks, prop, air, deck = True, 'a prop', 'not on the ground', self.flat(-20, 20, 0)
        self.assertEqual([self.looked(y) for y in (0.5, 1.8, 2.2)], [walks, walks, air])
        self.assertEqual([self.looked(y, hovers=True) for y in (0.5, 1.8, 6.0)], [walks] * 3)
        # The client lowers a unit onto the terrain only: over the floor of a cave or a house 2 m are too many.
        under = self.flat(-20, 20, 9)
        self.assertEqual([self.looked(y, deck, -3, floor=under) for y in (0.5, 1.8)], [walks, air])
        # One on a prop is drawn at the height it is sent at: it stands on it, near enough.
        self.assertEqual([self.looked(y, deck, 5, floor=()) for y in (-0.4, -0.2, 0.2, 0.4)], [air, prop, prop, air])
        # So is one on a house's floor over the terrain, however far: the client takes it down by up to 2 m. Not so under the terrain.
        self.assertEqual([self.looked(y, self.flat(-20, 20, y), -3) for y in (1.0, 2.5, 9.0, -9.0)], [prop, prop, prop, walks])
        # One that flies is never taken down, but doesn't walk on props.
        self.assertEqual([self.looked(5.0, self.flat(-20, 20, 4), source, flies=True) for source in (-3, 5)], [walks, 'on a prop'])
        self.assertEqual(self.looked(0.5, deck, 5, floor=(), hovers=True), walks)
        # (the terrain may lie deeper than the scene shows)
        self.assertEqual(self.looked(2.5, self.flat(-20, 20, 2.5), -3, floor=()), prop)
        # In a crate of 2 m on each side.
        c = [(x, y, z) for x in (-1, 1) for y in (-0.5, 3) for z in (-1, 1)]
        sides = ((0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3))
        crate = [t for i, j, k, m in sides for t in ((c[i], c[j], c[k]), (c[i], c[k], c[m]))]
        self.assertEqual(self.looked(1.5, crate, hovers=True), 'inside a prop')

    @staticmethod
    def wall(x, z0=-20, z1=20):
        """A wall 3 m high along x, from z0 to z1."""
        return [((x, -0.5, z0), (x, 3, z1), (x, -0.5, z1)), ((x, -0.5, z0), (x, 3, z0), (x, 3, z1))]

    def beside(self, *props, ways=gen.Walks, width=1.5):
        """The ways of a unit with a body of 1.5 m at 0, 0 among props with the ids 5, 6, ..."""
        sys.path.insert(0, os.path.join(gen.ROOT, 'tools', 'traversal'))
        from walk import Scene
        faces, ids = list(self.FLOOR), [0] * len(self.FLOOR)
        for i, prop in enumerate(props, 5):
            faces, ids = faces + prop, ids + [i] * len(prop)
        this = unit(1, 0, 0)
        return ways(Scene(faces, ids, (-30, -30, -30), (30, 30, 30)), self.Dry(), (0.0, 0.0, 0.0), 8.0, width, 3.0, 0.0, this,
                    Round.around(Round(), this, walkers=[this]), False)

    def test_one_captured_against_a_wall_gets_away_from_it(self):
        for kind in (gen.Walks, gen.Open):
            goes = lambda ways, x, z: ways.leg(ways.home, (x, 0.0, z)) is not None  # noqa: E731
            # 0.8 m from its middle to the wall at home: away from it, along it, but no nearer to it.
            ways = self.beside(self.wall(-0.8), ways=kind)
            self.assertEqual([goes(ways, *p) for p in ((7, 0), (0, 7), (-0.3, 7), (-7, 0))], [True, True, False, False])
            # Past anything else it needs the room of its whole body, here between two walls 2 m apart, and none at home is as before.
            gap = self.wall(5, -20, -1) + self.wall(5, 1, 20)
            self.assertFalse(goes(self.beside(self.wall(-0.8), gap, ways=kind), 7, 0))
            self.assertFalse(goes(self.beside(gap, ways=kind), 7, 0))
            self.assertTrue(goes(self.beside(gap, ways=kind, width=0.8), 7, 0))
            # With the wall through its middle it stays.
            self.assertFalse(goes(self.beside(self.wall(-0.2), ways=kind), 7, 0))

    def test_a_prop_that_can_lie_two_ways_counts_in_both(self):
        sys.path.insert(0, os.path.join(gen.ROOT, 'tools', 'placement_check'))
        import numpy as np
        import geometry
        with unittest.mock.patch.object(geometry.Geometry, '__init__', lambda _self, _index: None):
            geo = gen.geometry('')
        mesh, box = np.array([[(0, 0, 0), (4, 0, 0), (4, 0, 1)]], dtype=float), (np.full(3, -9.0), np.full(3, 9.0))
        half = math.sqrt(0.5)
        self.assertEqual(len(geo._mesh(mesh, ((1.0, (0, 0, 0), (0, half, 0, half)),), *box)), 1)
        both = geo._mesh(mesh, ((1.0, (0, 0, 0), (0, 0.5, 0, 0.5)),), *box)
        self.assertEqual(len(both), 2)
        self.assertGreater(np.abs(both[0] - both[1]).max(), 1.0)

    def test_a_door_is_a_wall_where_it_leads_out_of_the_air(self):
        sys.path.insert(0, os.path.join(gen.ROOT, 'tools', 'placement_check'))
        import numpy as np
        import geometry
        shapes = {'dome_airlock.m3': (np.zeros((2, 3, 3)), np.ones((1, 3, 3))), 'lamp.m3': (np.zeros((2, 3, 3)), np.ones((1, 3, 3)))}
        with unittest.mock.patch.object(geometry.Geometry, '__init__', lambda _self, _index: None), \
                unittest.mock.patch.object(geometry.Geometry, 'scene', lambda _self, *_: None), \
                unittest.mock.patch.object(geometry.Geometry, '_asset', lambda _self, name: shapes[name]):
            geo = gen.geometry('')
            for world, door in ((choose.FARSIDE, [3]), (51, [2, 1])):
                geo.scene(world, None, None)
                self.assertEqual([len(s) for s in geo._asset('dome_airlock.m3')], door)
                self.assertEqual([len(s) for s in geo._asset('lamp.m3')], [2, 1])

    def test_the_places_of_one_on_a_prop_are_on_it_and_counted_from_its_own_height(self):
        this = unit(1, 0, 0, y=0.6)
        hump = [*self.flat(-3, 1, 0.4), *self.flat(1, 1.5, 0.4, 0.5), *self.flat(1.5, 3, 0.5)]
        got, _why = gen.unit_walks(self.scene(self.FLOOR, hump), {5: 'a prop'}, self.Dry(), this, 8.0, 0.4, 1.8,
                                   Round.around(Round(), this, walkers=[this]), False)
        places, _legs, raised = got
        self.assertEqual(raised, 1)
        self.assertTrue(places and all(abs(x) <= 300 for x in places[::3]))
        self.assertTrue(set(places[1::3]) <= set(range(-20, -9)), places[1::3])

    def swim(self, y, top, faces=(), floor=FLOOR, radius=8.0, under=gen.UNDER):
        sys.path.insert(0, os.path.join(gen.ROOT, 'tools', 'traversal'))
        from walk import Scene

        class Lake:
            def depth(self, x, y, z):
                return max(top(x) - y, 0)
        faces = [*floor, *faces]
        scene = Scene(faces, [0] * len(faces), (-30, -30, -30), (30, 30, 30))
        others = Round.around(Round(), unit(1, 0, 0), walkers=[unit(1, 0, 0)])
        return gen.Swim(scene, Lake(), (0.0, y, 0.0), radius, 0.4, 1.8, 0.0, unit(1, 0, 0), others, True, under)

    def test_who_swims_stays_in_the_water(self):
        # Level at 5 m over the bed, 2 m under the surface, and not where the water is too low.
        ways = self.swim(5.0, lambda x: 7.0 if x < 4 else 5.2)
        self.assertTrue(all(p[1] == 5.0 for p in ways.leg(ways.home, (-6.0, 5.0, 0.0))))
        self.assertIsNone(ways.leg(ways.home, (6.0, 5.0, 0.0)))
        places, legs = ways.all()
        self.assertTrue(places and legs and all(p[0] < 4 and p[1] == 5.0 for p in places))
        # Not into a shore that rises to it.
        shore = [((3, 4.8, -9), (3, 4.8, 9), (9, 4.8, 9)), ((3, 4.8, -9), (9, 4.8, 9), (9, 4.8, -9))]
        ways = self.swim(5.0, lambda x: 7.0, shore)
        self.assertIsNone(ways.leg(ways.home, (6.0, 5.0, 0.0)))
        # Near the bed it follows it.
        bump = [((-7, 0.8, -9), (-7, 0.8, 9), (-3, 0.8, 9)), ((-7, 0.8, -9), (-3, 0.8, 9), (-3, 0.8, -9))]
        ways = self.swim(0.2, lambda x: 7.0, bump)
        self.assertAlmostEqual(ways.leg(ways.home, (-5.0, 0.2, 0.0))[-1][1], 1.0)
        # At the surface it stays as deep as it was captured.
        ways = self.swim(6.9, lambda x: 7.0)
        self.assertEqual(ways.leg(ways.home, (5.0, 6.9, 0.0))[-1][1], 6.9)

    def test_a_sea_creature_stays_two_metres_under(self):
        # Near the bed it follows it, but not up to where less than 2 m of water is left; another swimmer does.
        bump = [((-7, 0.8, -9), (-7, 0.8, 9), (-3, 0.8, 9)), ((-7, 0.8, -9), (-3, 0.8, 9), (-3, 0.8, -9))]
        for under, goes in ((gen.UNDER, True), (gen.UNDER_SEA, False)):
            ways = self.swim(0.2, lambda x: 2.5, bump, under=under)
            self.assertEqual(ways.leg(ways.home, (-5.0, 0.2, 0.0)) is not None, goes)
            self.assertIsNotNone(ways.leg(ways.home, (5.0, 0.2, 0.0)))
        for fish, under in ((False, 0.5), (True, 2.0)):
            with unittest.mock.patch.object(gen, 'Swim', wraps=gen.Swim) as swim:
                self.in_a_pond(5.0, y=3.0, swims=True, fish=fish)
            self.assertEqual(swim.call_args.args[-1], under)

    def test_the_sea_is_where_its_cells_are(self):
        # Two cells side by side in one area, only the first in the sea; the second has a pond.
        def parse(_data, _zones, water, sea):
            sea.add(0)
            water[1] = ([(32.0, -990.0, 0.0), (64.0, -990.0, 0.0), (32.0, -990.0, 32.0), (64.0, -990.0, 32.0)], [0, 1, 2, 1, 3, 2])
        sys.path.insert(0, os.path.join(gen.ROOT, 'tools', 'terrain'))
        import extract_terrain
        geo = unittest.mock.MagicMock()
        geo.maps.tiles.return_value = {(64, 64): 'an area'}
        with unittest.mock.patch.object(extract_terrain, 'parse_area', parse):
            sea, water = gen.Sea(geo, 22), gen.Water(geo, 22)
            self.assertEqual([sea.depth(x, -1010.0, 9.0) for x in (5.0, 40.0, 70.0)], [10.0, 20.0, 0.0])
            self.assertEqual([water.depth(x, -1010.0, 9.0) for x in (5.0, 40.0, 70.0)], [0.0, 20.0, 0.0])
            self.assertEqual(sea.depth(5.0, -999.0, 9.0), 0.0)

    def test_one_that_stands_in_the_water_wades_no_deeper(self):
        class Shelf:
            def depth(self, x, y, z):
                return max((0.6 if x < 3 else 0.9) - y, 0)
        sys.path.insert(0, os.path.join(gen.ROOT, 'tools', 'traversal'))
        from walk import Scene
        scene = Scene(list(self.FLOOR), [0, 0], (-30, -30, -30), (30, 30, 30))
        others = Round.around(Round(), unit(1, 0, 0), walkers=[unit(1, 0, 0)])
        ways = gen.Walks(scene, Shelf(), (0.0, 0.0, 0.0), 8.0, 0.4, 1.8, 0.0, unit(1, 0, 0), others, False, wade=0.65)
        self.assertIsNotNone(ways.leg(ways.home, (-6.0, 0.0, 0.0)))
        self.assertIsNone(ways.leg(ways.home, (6.0, 0.0, 0.0)))

    def in_a_pond(self, deep, body=0.8, y=0.0, floor=FLOOR, **how):
        class Pond:
            def depth(self, x, y, z):
                return max(deep - y, 0)
        this = unit(1, 0, 0, y=y)
        found, why = gen.unit_walks(self.scene(floor), {}, Pond(), this, 8.0, body, 1.8, Round.around(Round(), this, walkers=[this]),
                                    False, **how)
        return why or ({1: 'raised', 2: 'swims'}[found[2]] if len(found) == 3 else True)

    def test_one_that_stands_deeper_than_its_body_is_wide_stays(self):
        for deep, body, does in ((0.6, 0.8, True), (0.6, 0.5, 'in the water'), (0.25, 0.2, True), (1.3, 1.5, 'in the water')):
            self.assertEqual(self.in_a_pond(deep, body), does, (deep, body))
        self.assertEqual(self.in_a_pond(0.6, flies=True), 'in the water')

    def test_a_swimmer_walks_on_the_bed_of_shallow_water_or_swims_or_stands(self):
        over, dry = 'over the bed of shallow water', 'its water is not on the map'
        for deep, y, does in ((0.0, 0.0, True), (1.0, 0.1, 'raised'), (1.0, 0.6, over), (1.4, 0.6, over), (3.0, 0.6, 'swims'),
                              (5.0, 3.0, 'swims')):
            self.assertEqual(self.in_a_pond(deep, y=y, swims=True), does, (deep, y))
        for deep, y, does in ((0.0, 0.0, dry), (1.4, 0.6, 'raised'), (5.0, 3.0, 'swims')):
            self.assertEqual(self.in_a_pond(deep, y=y, swims=True, fish=True), does, (deep, y))
        # In a rock, however high over its floor, it is in the rock; and over no floor at all it stands.
        seen = {'floor': 0.0, 'floor_source': 0, 'inside': [('a rock', 9.0)]}
        import geometry
        with unittest.mock.patch.object(geometry, 'look', lambda *_: seen):
            self.assertEqual(self.in_a_pond(9.0, y=5.0, swims=True, fish=True), 'inside a prop')
            seen = {'floor': None, 'floor_source': None, 'inside': []}
            self.assertEqual(self.in_a_pond(9.0, y=5.0, swims=True, fish=True), 'no floor')

    def test_only_ways_that_are_deep_all_along_are_swum(self):
        class Slope:
            def depth(self, x, y, z):
                return max(x - y, 0)
        self.assertTrue(gen.deep(Slope(), [(3.0, 0.0, 0.0), (1.0, 0.0, 0.0)]))
        self.assertFalse(gen.deep(Slope(), [(3.0, 0.0, 0.0), (0.9, 0.0, 0.0)]))

    def test_the_sea_creatures_are_told_to_the_search(self):
        self.assertEqual(choose.FISH, {9608, 9609, 19249, 19879, 19885, 22610, 22611, 26045, 34811, 34964, 50812})
        asked, one = {}, lambda _u: 1.0  # noqa: E731

        def walks(_scene, _names, water, this, *_args):
            asked[this['creature']] = (*_args[-2:], type(water))
            return None, 'told'
        rules = types.SimpleNamespace(table={}, body=one, width=one, radius=one, serves=lambda _u: False, hostile=lambda _u: False,
                                      kind=lambda _u: ('kind', 0), hovers=lambda _u: False, swims=lambda u: u['creature'] != 1)
        geo = unittest.mock.MagicMock()
        geo.__enter__.return_value.scene.return_value = (object(), {}, ())
        with unittest.mock.patch.multiple(gen, geometry=lambda _index: geo, unit_walks=walks, settle=lambda out, new, *_: (out, new)), \
                unittest.mock.patch.object(gen.captured, 'units', lambda *_: []):
            gen.look_at(types.SimpleNamespace(index=''), {1}, [{**u, 'race': 31} for u in (unit(50812, 20, 0), unit(1, 0, 0), unit(2, 9, 0))], rules=rules)
        self.assertEqual(asked, {1: (False, False, gen.Water), 2: (True, False, gen.Water), 50812: (True, True, gen.Sea)})
        # After all others, and with the bed far below it.
        self.assertEqual(list(asked), [1, 2, 50812])
        self.assertEqual([call.args[1][1] for call in geo.__enter__.return_value.scene.call_args_list], [-25, -60])

    def test_a_search_leaves_who_walks_its_place_and_asks_for_room_over_the_look(self):
        asked = {}

        def walks(_scene, _names, _water, this, *args):
            asked[this['creature']] = args[1:3]
            return None, 'told'
        rules = types.SimpleNamespace(table={}, body=lambda _u: 0.5, width=lambda u: 1.5 if u['creature'] == 3 else 0.4, radius=lambda _u: 8.0,
                                      serves=lambda _u: False, hostile=lambda _u: False, kind=lambda _u: ('kind', 0),
                                      hovers=lambda _u: False, swims=lambda _u: False)
        geo = unittest.mock.MagicMock()
        geo.__enter__.return_value.scene.return_value = (object(), {}, ())
        there = [2, 0.0, 0.0, 0.0, 'kind', 'name', 8, [100, 0, 0], [[0, 1, []]]]
        with unittest.mock.patch.multiple(gen, geometry=lambda _index: geo, unit_walks=walks, settle=lambda out, new, *_: (out, new)), \
                unittest.mock.patch.object(gen.captured, 'units', lambda *_: [unit(1, 0, 0), unit(2, 0, 0), unit(3, 30, 0)]):
            _, stands = gen.look_at(types.SimpleNamespace(index=''), {1}, [unit(1, 0, 0), unit(3, 30, 0)], rows={1: [there]}, rules=rules)[:2]
        # The first one's spot belongs to the second, which walks already, though its id is the lower one.
        self.assertEqual(asked, {3: (1.5, gen.headroom(1.5))})
        self.assertEqual([r[-1] for r in stands['1'] if r[0] == 1], ['another that walks was captured on its spot'])

    def test_people_without_a_way_get_the_small_circle_and_no_other_reason_does(self):
        asked = []

        def walks(_scene, _names, _water, this, circle, *_args):
            asked.append((this['creature'], circle))
            if this['creature'] == 3:
                return None, 'no floor'
            return (None, gen.NO_WAY) if circle > 4 else (([100, 0, 0], [[0, 1, []]]), None)
        one = lambda _u: 1.0  # noqa: E731
        rules = types.SimpleNamespace(table={}, body=one, width=one, radius=lambda _u: 10.0, serves=lambda _u: False, hostile=lambda _u: False,
                                      kind=lambda _u: ('kind', 0), evidence=lambda _u: 'ours', hovers=lambda _u: False, swims=lambda _u: False)
        geo = unittest.mock.MagicMock()
        geo.__enter__.return_value.scene.return_value = (object(), {}, ())
        units = [{**unit(i, 50 * i, 0), 'race': race} for i, race in ((1, 76), (2, 31), (3, 76), (4, 76))]
        with unittest.mock.patch.multiple(gen, geometry=lambda _index: geo, unit_walks=walks, settle=lambda out, new, *_: (out, new)), \
                unittest.mock.patch.object(gen.captured, 'units', lambda *_: []):
            out, stands = gen.look_at(types.SimpleNamespace(index=''), {1}, units, rules=rules)[:2]
        self.assertEqual(sorted(asked), [(1, 4.0), (1, 10.0), (2, 10.0), (3, 10.0), (4, 4.0), (4, 10.0)])
        self.assertEqual((sorted(r[0] for r in out['1']), sorted(r[0] for r in stands['1'])), ([1, 4], [2, 3]))
        # Who was to walk close by and has no way there either is named so in the file, and is not asked again.
        rules.kind = lambda u: (choose.CLOSE if u['creature'] == 5 else 'kind', 0)
        with unittest.mock.patch.multiple(gen, geometry=lambda _index: geo, unit_walks=lambda *_args: (None, gen.NO_WAY),
                                          settle=lambda out, new, *_: (out, new)), \
                unittest.mock.patch.object(gen.captured, 'units', lambda *_: []):
            stands = gen.look_at(types.SimpleNamespace(index=''), {1}, [{**unit(i, 50 * i, 0), 'race': 31} for i in (5, 6)], rules=rules)[1]
        self.assertEqual({r[0]: r[-1] for r in stands['1']}, {5: gen.NOWHERE, 6: gen.NO_WAY})

    def test_who_hovers(self):
        table = {i: {'flags': f, 'creature2ArcheTypeId': a} for i, (f, a) in enumerate(
            ((0x1000, 0), (0, 0), (0x1200, 0), (0x1000, choose.OBJECT)))}
        rules = choose.Rules.__new__(choose.Rules)
        rules.table = table
        self.assertEqual([rules.hovers({'creature': i}) for i in range(5)], [True, False, False, False, False])


class Kinds(unittest.TestCase):
    def setUp(self):
        with open(choose.KINDS) as f:
            self.kinds = json.load(f)

    def test_write_marks_our_choice_as_designed(self):
        kinds = {'names': {}, 'races': {}, 'source': 'test'}
        row = [1, 0.0, 0.0, 0.0, choose.OURS, 'ours', 8, [100, 0, 0], [[0, 1, []]]]
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'out.json')
            gen.write(path, {'1': [row]}, kinds)
            with open(path) as f:
                ours = json.load(f)
            self.assertEqual(ours['kinds'][choose.OURS],
                             {'home': choose.OURS_HOME, 'units': 0, 'evidence': 'none, our choice: animal',
                              'provenance': 'designed'})
            gen.write(path, {}, kinds)
            with open(path) as f:
                self.assertEqual(json.load(f)['kinds'], {})

    def test_the_small_animals_are_quick(self):
        for kind in (choose.CRITTER, choose.FLYER, 'race 259', 'softsnow jabbit'):
            self.assertTrue(choose.QUICK.match(kind), kind)
        for kind in (choose.OURS, choose.OTHERS, choose.POST, 'race 25', 'race 260', 'jabbitron 800', 'roan'):
            self.assertIsNone(choose.QUICK.match(kind), kind)
        rows = [[1, 0.0, 0.0, 0.0, k, 'name', 5.5, [100, 0, 0], [[0, 1, []]]] for k in ('roan', 'wired jabbit')]
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'out.json')
            figures = {'home': 0.2, 'units': 9}
            gen.write(path, {'1': rows}, {'names': {'roan': figures, 'wired jabbit': figures}, 'races': {}, 'source': 'test'})
            with open(path) as f:
                self.assertEqual({k: v.get('quick') for k, v in json.load(f)['kinds'].items()}, {'roan': None, 'wired jabbit': True})

    def test_write_marks_a_post_and_who_flies(self):
        rows = [[1, 0.0, 0.0, 0.0, k, 'ours', 5.5, [100, 0, 0], [[0, 1, []]]] for k in (choose.POST, choose.OTHERS, choose.FLYER)]
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'out.json')
            gen.write(path, {'1': rows}, {'names': {}, 'races': {}, 'source': 'test'})
            with open(path) as f:
                kinds = json.load(f)['kinds']
        self.assertEqual({k: (v['home'], v.get('post'), v.get('fly')) for k, v in kinds.items()},
                         {choose.POST: (0.5, True, None), choose.OTHERS: (choose.OURS_HOME, None, None),
                          choose.FLYER: (choose.OURS_HOME, None, True)})
        self.assertEqual({v['provenance'] for v in kinds.values()}, {'designed'})

    def test_of_a_kind_part_of_which_stood_the_walkers_are_home_as_seldom_as_those_that_moved(self):
        kinds = {'names': {'a': {'home': 0.6, 'units': 9}, 'b': {'home': 0.2, 'units': 9}}, 'races': {}, 'source': 'test'}
        rows = [[1, 0.0, 0.0, 0.0, k, 'name', 8, [100, 0, 0], [[0, 1, []]]] for k in ('a', 'b')]
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'out.json')
            gen.write(path, {'1': rows}, kinds)
            with open(path) as f:
                self.assertEqual(json.load(f)['kinds'], {'a': {'home': choose.OURS_HOME, 'stood': 0.6, 'units': 9},
                                                         'b': {'home': 0.2, 'units': 9}})

    def test_the_reported_animal_walks_and_the_figures_are_shares(self):
        self.assertLess(self.kinds['names']['bloodstone oxian']['home'], choose.MOVED)
        for figures in (*self.kinds['names'].values(), *self.kinds['races'].values()):
            self.assertLessEqual(figures['home'], 1)


@unittest.skipUnless(os.path.exists(gen.OUT), 'idle_wander.json is not there')
class Written(unittest.TestCase):
    def setUp(self):
        with open(gen.OUT) as f:
            self.data = json.load(f)
        with open(gen.STANDS) as f:
            self.stands = json.load(f)['worlds']

    def test_every_place_has_a_way_home(self):
        for rows in self.data['worlds'].values():
            for creature, _x, _y, _z, kind, evidence, radius, places, legs, *raised in rows:
                self.assertIn(kind, self.data['kinds'])
                self.assertEqual(evidence, 'ours' if kind in choose.FIGURES else
                                 ('race' if kind.startswith('race ') else 'name'))
                self.assertEqual(len(places) % 3, 0)
                self.assertEqual({b for a, b, _ in legs if a == 0}, set(range(1, len(places) // 3 + 1)), creature)
                self.assertLessEqual(radius, choose.RADII[1])
                self.assertIn(raised, ([], [1], [2]))

    def test_nobody_read_by_hand_to_stand_walks_whichever_pass_chose_it(self):
        self.assertEqual([(w, r[:4]) for rows in (self.data['worlds'], self.stands) for w, rs in rows.items() for r in rs
                          if choose.Rules.by_hand({'world': int(w), 'creature': r[0], 'position': r[1:4]})], [])

    def test_no_two_walkers_share_a_place(self):
        for world, rows in self.data['worlds'].items():
            seen = {}
            for row in rows:
                x, y, z, p = *row[1:4], [0, 0, 0] + row[7]
                for i in range(0, len(p), 3):
                    at = (x + p[i] / 100, y + p[i + 1] / 100, z + p[i + 2] / 100)
                    cx, cz = math.floor(at[0]), math.floor(at[2])
                    for a in (-1, 0, 1):
                        for b in (-1, 0, 1):
                            for who, other in seen.get((cx + a, cz + b), ()):
                                self.assertTrue(who == row[:4] or math.dist(at, other) > around.LEAST - 0.02, (world, row[:4], who))
                    seen.setdefault((cx, cz), []).append((row[:4], at))

    def test_who_stands_has_a_reason_and_no_walk(self):
        for world, rows in self.stands.items():
            walk = {tuple(r[:4]) for r in self.data['worlds'][world]}
            for row in rows:
                self.assertTrue(row[4])
                self.assertNotIn(tuple(row[:4]), walk)


class Fuller(unittest.TestCase):
    """The last pass: 150 walkers in sight, three quarters of every camp, and a small circle for who found no way."""
    folk, rules, ROW, rules_of = People.folk, People.rules, OurChoice.ROW, OurChoice.rules

    def fuller(self, units, before=(), stuck=(), none=(), close=(), hostile=True, names=None, still=(), **row):
        rules = self.rules(units, hostile, **row)
        rules.kinds['names'] = names or {}
        for u in before:
            rules.chose[id(u)] = rules.critter(u) or rules.may(u, person=True) or choose.OTHERS
        with unittest.mock.patch.object(choose, 'close_by', lambda: (set(none), set(close))):
            return rules, choose.fuller(rules, units, list(before), set(stuck), still)

    @staticmethod
    def crowd(name, n, creature=1, z=0, race=31):
        """All of them in sight of each other, 5 m apart."""
        return [{**unit(creature, i % 20 * 5, z + i // 20 * 5, yaw=1.7 * i), 'name': name, 'race': race} for i in range(n)]

    def test_three_quarters_of_every_camp_walk(self):
        seen = {'seen boar': {'home': 0.7, 'units': 9}, 'busy boar': {'home': 0.1, 'units': 9}, 'still boar': {'home': 0.9, 'units': 9}}
        for name, hostile, count in (('Seen Boar', True, 15), ('Still Boar', True, 15), ('Unseen Boar', True, 15), ('Unseen Boar', False, 15),
                                     ('Merchant Boar', True, 0)):
            units = self.folk(name, n=20, race=31)
            rules, got = self.fuller(units, hostile=hostile, names=seen)
            self.assertEqual(len(got), count, (name, hostile))
            # Those that walk already count, and none of them is named again.
            rules, got = self.fuller(units, before=units[:9] if count else (), hostile=hostile, names=seen)
            self.assertEqual((len(got), [u for u in got if any(u is v for v in units[:9])]), (max(count - 9, 0), []), name)
        # Rounded down, but for the people; a kind that was seen on the move goes as a whole.
        self.assertEqual(len(self.fuller(self.folk('Unseen Boar', n=5, race=31))[1]), 3)
        self.assertEqual(len(self.fuller(self.folk('Busy Boar', n=5, race=31), names=seen)[1]), 5)
        self.assertEqual(len(self.fuller(self.folk('Thayd Citizen', n=5))[1]), 4)
        # Of the small animals picked by hand all go.
        small = self.folk('Everstar Flitterfly', n=5, race=31, creature=next(c for c, k in choose.CRITTERS.items() if k == choose.CRITTER))
        self.assertEqual(len(self.fuller(small)[1]), 5)

    def test_sea_creatures_that_live_alone_go_by_three_quarters_too(self):
        # Eight 100 m apart: each is a camp of one, of which three quarters are nobody. Of all eight of the name six go.
        lone = self.folk('Unseen Shellark', n=8, race=31, creature=22611, apart=100.0)
        rules, got = self.fuller(lone)
        self.assertEqual(got, [])
        self.assertEqual(len(choose.shoals(rules, lone, [], set())), 6)
        # Who swims already counts, one that has no way to go doesn't, and nobody who is no sea creature is asked.
        for stuck, count in ((set(), 3), ({choose.around.key(lone[0])}, 4)):
            rules = self.fuller(lone)[0]
            for u in lone[:3]:
                rules.chose[id(u)] = choose.OTHERS
            more = choose.shoals(rules, lone, lone[:3], stuck)
            self.assertEqual((len(more), [u for u in more if any(u is v for v in lone[:3])]), (count, []))
        boars = self.folk('Unseen Boar', n=8, race=31, apart=100.0)
        self.assertEqual(choose.shoals(self.fuller(boars)[0], boars, [], set()), [])

    def test_nobody_walks_in_the_place_of_who_was_read_by_hand(self):
        units = self.folk('Unseen Boar', n=20, race=31)
        # Four stand by hand: of the 15 of the camp that would walk 11 do, and none of the four. They take no room in sight.
        got = self.fuller(units[4:], still=units[:4])[1]
        self.assertEqual((len(got), [u for u in got if any(u is v for v in units[:4])]), (11, []))
        self.assertEqual(len(self.fuller(units[4:], before=units[4:12], still=units[:4])[1]), 3)
        self.assertEqual(len(self.fuller(units[4:])[1]), 12)        # a camp of 16
        beasts = self.crowd('Unseen Boar', 300)
        others = self.crowd('Other Boar', 40, 3)
        self.assertEqual(len(self.fuller(beasts, still=others)[1]), choose.FULL - choose.PEOPLE_CROWD)

    def test_the_kind_of_each(self):
        # Only a kind that was seen on the move as a whole walks by figures of its own.
        seen = {'seen boar': {'home': 0.7, 'units': 9}, 'busy boar': {'home': 0.1, 'units': 9}}
        units = [u for i, n in enumerate(('Seen Boar', 'Unseen Boar', 'Busy Boar')) for u in self.folk(n, 4, i, 2000 * i, race=31)]
        rules, got = self.fuller(units, names=seen)
        self.assertEqual({(u['name'], rules.kind(u)[0]) for u in got}, {('Seen Boar', choose.OTHERS), ('Unseen Boar', choose.OTHERS), ('Busy Boar', 'busy boar')})

    def test_who_is_for_a_group_walks_only_where_its_kind_was_seen_walking(self):
        key, row = choose.around.key, dict(creature2DifficultyId=choose.SOLO + 1)
        seen = {'seen boar': {'home': 0.7, 'units': 9}, 'busy boar': {'home': 0.1, 'units': 9}}
        for strong in (row, dict(description='[BAM] Boar')):
            for name, count in (('Unseen Boar', 0), ('Seen Boar', 0), ('Busy Boar', 4)):
                self.assertEqual(len(self.fuller(self.folk(name, 4, race=31), names=seen, **strong)[1]), count, (name, strong))
            units = self.folk('Busy Boar', 4, race=31)
            rules, _ = self.fuller(units, before=units[1:], stuck=[key(units[1])], none=[key(units[1])], names=seen, **strong)
            self.assertNotEqual(rules.kind(units[1])[0], choose.CLOSE)
        # Not so a guard by its name, nor one of the plain ones picked by hand.
        for name in ('Exile Soldier', sorted(choose.GROUPS)[0]):
            self.assertGreater(len(self.fuller(self.folk(name, 4, race=31), **row)[1]), 0, name)

    def test_a_hundred_and_fifty_in_sight_and_room_for_people(self):
        beasts = self.crowd('Unseen Boar', 300)
        self.assertEqual(len(self.fuller(beasts)[1]), choose.FULL - choose.PEOPLE_CROWD)
        self.assertEqual(len(self.fuller(beasts, before=beasts[:100])[1]), 10)
        # People who walk there already have taken of their own room, and may fill the place.
        folk = self.crowd('Thayd Citizen', 300, 2, z=80, race=76)
        got = self.fuller(beasts + folk, before=beasts[:100] + folk[:30])[1]
        self.assertEqual(sum(u['race'] == 31 for u in got), 10)
        self.assertEqual(len(got), 20)
        self.assertEqual(len(self.fuller(folk, before=folk[:60])[1]), 90)
        # Out of sight of each other each place has its own.
        far = self.crowd('Other Boar', 300, 3, z=1000)
        self.assertEqual(len(self.fuller(beasts + far)[1]), 220)

    def test_who_found_no_way_gets_one_close_by(self):
        units = self.folk('Unseen Boar', n=4, race=31)
        key = choose.around.key
        rules, _ = self.fuller(units, before=units, stuck=[key(units[0])], none=[key(units[0])])
        self.assertEqual([rules.kind(u)[0] for u in units], [choose.CLOSE] + [choose.OTHERS] * 3)
        self.assertEqual((rules.radius(units[0]), rules.radius(units[1]) > 4), (4.0, True))
        # Once it walks there it keeps its kind.
        rules, _ = self.fuller(units, before=units, close=[key(units[0])])
        self.assertEqual(rules.kind(units[0])[0], choose.CLOSE)
        # Who stands for another reason is not asked again, nor are people, posts and small animals.
        rules, _ = self.fuller(units, before=units, stuck=[key(units[0])])
        self.assertEqual(rules.kind(units[0])[0], choose.OTHERS)
        for name, race, kind in (('Thayd Citizen', 76, choose.OTHERS), ('Exile Soldier', 31, choose.POST)):
            folk = self.folk(name, n=4, race=race)
            rules, _ = self.fuller(folk, before=folk, stuck=[key(folk[0])], none=[key(folk[0])])
            self.assertEqual(rules.kind(folk[0])[0], kind)
        small = self.folk('Everstar Flitterfly', n=4, race=31, creature=next(iter(choose.CRITTERS)))
        rules, _ = self.fuller(small, before=small, stuck=[key(small[0])], none=[key(small[0])])
        self.assertNotEqual(rules.kind(small[0])[0], choose.CLOSE)

    def test_who_walks_close_by_takes_room_too(self):
        crowd = self.crowd('Unseen Boar', 109)
        more = self.crowd('Other Boar', 40, 2, z=60)
        key = choose.around.key
        self.assertEqual(len(self.fuller(crowd + more, before=crowd)[1]), 1)
        self.assertEqual(len(self.fuller(crowd + more, before=crowd + more[:1], close=[key(more[0])])[1]), 0)
        # Each counts once for the next who is to have one (they are asked in an order of their own).
        order = lambda u: choose.zlib.crc32(json.dumps([u['world'], u['creature'], *u['position']]).encode())      # noqa: E731
        walks, stands = sorted(more[:2], key=order)
        for n, kind in ((108, choose.CLOSE), (109, choose.OTHERS)):
            rules, _ = self.fuller(crowd[:n] + more, before=crowd[:n] + [walks, stands], stuck=[key(stands)], none=[key(stands)], close=[key(walks)])
            self.assertEqual([rules.kind(u)[0] for u in (walks, stands)], [choose.CLOSE, kind], n)
        # Where it is full nobody gets a try.
        full = self.crowd('Unseen Boar', 111)
        rules, _ = self.fuller(full, before=full, stuck=[key(full[0])], none=[key(full[0])])
        self.assertEqual(rules.kind(full[0])[0], choose.OTHERS)

    def test_the_files_name_who_found_no_way(self):
        with tempfile.TemporaryDirectory() as d:
            for name, rows in (('stands.json', [[1, 2.0, 3.0, 4.0, 'no way to go'], [2, 2.0, 3.0, 4.0, 'in the water'],
                                               [5, 2.0, 3.0, 4.0, choose.NOWHERE]]),
                               ('idle_wander.json', [[3, 2.0, 3.0, 4.0, choose.CLOSE, 'ours'], [4, 2.0, 3.0, 4.0, choose.OTHERS, 'ours']])):
                with open(os.path.join(d, name), 'w') as f:
                    json.dump({'worlds': {'51': rows}}, f)
            with unittest.mock.patch.multiple(choose, STANDS=os.path.join(d, 'stands.json'), WALKS=os.path.join(d, 'idle_wander.json')):
                self.assertEqual(choose.close_by(), ({(51, 1, 2.0, 3.0, 4.0), (51, 5, 2.0, 3.0, 4.0)}, {(51, 3, 2.0, 3.0, 4.0)}))

    def test_each_is_asked_close_by_once(self):
        units = self.folk('Unseen Boar', n=3, race=31)
        rules = self.rules(units)
        rules.chose = {id(units[0]): choose.CLOSE, id(units[1]): choose.OTHERS, id(units[2]): choose.CLOSE}
        stands = {'1': [[u['creature'], *u['position'], why] for u, why in zip(units, (gen.NO_WAY, gen.NO_WAY, gen.NOWHERE))]}
        self.assertEqual(gen.unasked(rules, units, stands), {choose.around.key(units[0])})
        left = gen.without(stands, gen.unasked(rules, units, stands))
        self.assertEqual((left['1'], gen.fresh(units, {}, left)), (stands['1'][1:], units[:1]))
        self.assertEqual([gen.told(rules, u, gen.NO_WAY) for u in units], [gen.NOWHERE, gen.NO_WAY, gen.NOWHERE])
        self.assertEqual(gen.told(rules, units[0], 'in the water'), 'in the water')


class Misread(unittest.TestCase):
    """Creatures a script names only by a coincidence of numbers walk, after everybody else; those one means stand."""
    folk, rules, ROW, rules_of = People.folk, People.rules, OurChoice.ROW, OurChoice.rules
    crowd = staticmethod(Fuller.crowd)

    def test_a_spell_a_time_and_a_coordinate_are_no_creatures(self):
        for text in ('(Spell4 31098), an aura', '@fast_from_ms 55_000', 'every_ms: 26_000,', '{1985.78, -1530.79, -4148.74}', '{4148.012, 5.0, 1.0}',
                     '# WorldLocation2 32588, the marker', 'use BezgelorWorld.Script, spell: 35_940', '# prerequisite 24216'):
            self.assertEqual(choose.creatures_in(text, 'any'), set(), text)
        for text, found in (('@peeps [58_557, 46_330]', {58557, 46330}), ('Creature2 36165', {36165}), ('@crawler 46_330', {46330}),
                            ('Enum.to_list(54_840..54_845)', set(range(54840, 54846))), ('(Spell4 31098) at 58557', {58557}), ('{58557, -1530.79}', {58557}),
                            ('Enum.random(2_000..5_000)', {2000, 5000}), ('quest: 24216, spells: [24_217]', {24217}),
                            ('# keyed by quest: 24216', {24216}), ('@doc "The caster of this spell: 46_286"', {46286}),
                            ('@doc """\nEach state of the quest: 24216\n"""\nquest: 24217', {24216})):
            self.assertEqual(choose.creatures_in(text, 'any'), found, text)

    def test_digits_behind_a_decimal_point_are_no_id(self):
        self.assertEqual(choose.numbers_in('@frame_height -495.32764'), set())
        self.assertEqual(choose.numbers_in('spawn(32_764, {1344.0, -495.3, 336.0}) # and 46330.'), {32764, 1344, 46330})

    def test_a_creature_at_the_end_of_a_sentence_counts(self):
        """The Anti-Air Cannon, in a doc: "one to each state of the quest: 21012". And of the squirg's soldiers those within the ranges."""
        def of(script):
            path, = choose.glob.glob(os.path.join(choose.SCRIPTS, '**', script + '.ex'), recursive=True)
            with open(path) as f:
                return choose.creatures_in(f.read(), script)
        self.assertIn(21012, of('anti_air_support'))
        self.assertLessEqual({*range(54824, 54830), *range(54834, 54846), *range(54850, 54856)}, of('squirg_attack'))

    def test_the_list_holds_in_the_scripts_that_were_read_and_nowhere_else(self):
        text = '@shape 9_603'
        self.assertEqual(choose.creatures_in(text, 'dreamspore'), set())
        self.assertEqual(choose.creatures_in(text, 'a_new_script'), {9603})

    def test_every_entry_of_the_list_is_still_needed(self):
        found = {}
        for path in choose.glob.glob(os.path.join(choose.SCRIPTS, '**', '*.ex'), recursive=True):
            with open(path) as f:
                found.setdefault(os.path.splitext(os.path.basename(path))[0], []).append(f.read())
        for n, (what, *scripts) in choose.MISREAD.items():
            self.assertTrue(what and scripts, n)
            for script in scripts:
                self.assertEqual(len(found.get(script, ())), 1, script)
                self.assertIn(n, choose.creatures_in(found[script][0], 'any other name'), (n, script))

    def misread(self, units, before=(), chance=(1,), scripted=(1, 2), stuck=(), none=(), names=None, still=()):
        rules = self.rules(units)
        rules.kinds['names'], rules.scripted, rules.meant = names or {}, set(scripted), set(scripted) - set(chance)
        for u in before:
            rules.chose[id(u)] = choose.OTHERS
        with unittest.mock.patch.object(choose, 'close_by', lambda: (set(none), set())):
            return rules, choose.misread(rules, units, list(before), set(stuck), still)

    def test_who_shares_a_number_walks_and_whom_a_script_means_stands(self):
        beasts = [{**u, 'creature': c} for c in (1, 2) for u in self.crowd('Boar %d' % c, 8, z=100 * c)]
        rules, got = self.misread(beasts)
        self.assertEqual(choose.collections.Counter(u['creature'] for u in got), {1: 6})       # three quarters of the camp
        self.assertEqual({rules.busy(u, ours=True) for u in beasts if u['creature'] == 2}, {'named by a script'})
        rules, got = self.misread(beasts, chance=())
        self.assertEqual(got, [])

    def test_nobody_else_is_asked_again(self):
        """One of the same camp that no script names, and that the passes before left standing, stays standing."""
        camp = self.crowd('Unseen Boar', 8)
        for u in camp[4:]:
            u['creature'] = 3
        _, got = self.misread(camp)
        self.assertEqual({u['creature'] for u in got}, {1})
        self.assertEqual(len(self.misread(camp, before=camp[4:])[1]), 2)        # who walks there already counts
        camp = self.crowd('Unseen Boar', 8)
        self.assertEqual(len(self.misread(camp[4:], still=camp[:4])[1]), 2)     # and who stands by the lists read by hand

    def test_the_limits_hold(self):
        beasts, folk = self.crowd('Unseen Boar', 200), self.crowd('Thayd Citizen', 200, creature=1, race=76)
        self.assertEqual(len(self.misread(beasts)[1]), choose.FULL - choose.PEOPLE_CROWD)
        walk = self.crowd('Busy Boar', 100, creature=3, race=32)
        self.assertEqual(len(self.misread(beasts + walk, before=walk)[1]), 10)
        self.assertEqual(len(self.misread(folk + walk, before=walk)[1]), 50)

    def test_who_finds_no_way_is_asked_close_by(self):
        beasts = self.crowd('Unseen Boar', 8)
        lost = around.key(self.misread(beasts)[1][0])
        rules, got = self.misread(beasts, stuck=[lost], none=[lost])
        self.assertEqual({rules.kind(u)[0] for u in got if around.key(u) == lost}, {choose.CLOSE})
        self.assertNotIn(choose.CLOSE, {rules.kind(u)[0] for u in got if around.key(u) != lost})


class Citizens(unittest.TestCase):
    """The plain people of the capital cities: all who may walk, after everybody else."""
    folk, rules, ROW, rules_of = People.folk, People.rules, OurChoice.ROW, OurChoice.rules
    crowd = staticmethod(Fuller.crowd)
    SIDE = min(choose.SIDES)

    def city(self, name, n=8, creature=1, race=76, far=0):
        """A camp in the middle of Illium, or `far` metres from it."""
        world, x, z, _ = choose.CITIES[0]
        return [{**u, 'world': world, 'position': [u['position'][0] + x + far, u['position'][1], u['position'][2] + z]}
                for u in self.crowd(name, n, creature, race=race)]

    def citizens(self, units, before=(), stuck=(), still=(), side=SIDE):
        rules = self.rules(units, factionId=side)
        for u in before:
            rules.chose[id(u)] = choose.OTHERS
        return rules, choose.citizens(rules, units, list(before), set(stuck), still)

    def test_all_of_them_walk_and_only_in_the_city(self):
        camp = self.city('Illium Citizen')
        rules, got = self.citizens(camp)
        self.assertEqual((len(got), {rules.kind(u)[0] for u in got}), (8, {choose.OTHERS}))
        self.assertEqual(len(self.citizens(camp, before=camp[:6])[1]), 2)       # beside the three quarters that walk already
        self.assertEqual(self.citizens(self.city('Illium Citizen', far=choose.CITIES[0][3] + 200))[1], [])

    def test_guards_enemies_and_beasts_are_not_asked(self):
        self.assertEqual(self.citizens(self.city('Illium Guard'))[1], [])
        self.assertEqual(self.citizens(self.city('Illium Citizen'), side=219)[1], [])
        self.assertEqual(self.citizens(self.city('Illium Boar', race=31))[1], [])

    def test_who_was_read_by_hand_stands_and_the_limits_hold(self):
        camp = self.city('Illium Citizen')
        self.assertEqual(len(self.citizens(camp[2:], still=camp[:2])[1]), 6)
        many = self.city('Illium Citizen', 200)
        self.assertEqual(len(self.citizens(many)[1]), choose.FULL)

    def test_of_our_own_citizens_the_strollers_walk_and_who_talks_stands(self):
        entry = {'world_id': 51, 'creature_id': 1, 'entity_type': 0, 'position': [0, 0, 0], 'rotation': [1, 0, 0]}
        load, given = gen.captured.load, [{**entry, 'role': r} for r in ('citizen', 'talker', 'kill', 'citizen')]
        rules = self.rules([])
        with unittest.mock.patch.object(gen.captured, 'load', lambda name, *more: {'spawns': given}
                                        if name == 'designed_spawns.json' else load(name, *more)):
            got = choose.strollers(rules, {})
        self.assertEqual([(u['for'], rules.kind(u)[0], rules.evidence(u)) for u in got], [('citizen', choose.OTHERS, 'ours')] * 2)


if __name__ == '__main__':
    unittest.main()
