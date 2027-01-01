#!/usr/bin/env python3
"""Tests for the gestures of the people nobody recorded (generate.py). Run:

    python3 -I tools/ambient_gestures/test_ambient_gestures.py

No client files are needed.
"""
import collections
import importlib.util
import json
import math
import os
import re
import types
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location('ambient_gestures', os.path.join(HERE, 'generate.py'))
gen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen)
choose = gen.choose

TALK, LAUGH, NO, WAVE, WORK, KNEEL, READY, DRINK = 75, 113, 116, 124, 35, 42, 43, 381
BAR = ('Bar Flavor Vignette', 'Ellevar T1', 'KLW')


def entry(*emotes, gap=9000):
    return {'gap_ms': gap, 'emotes': [list(e) for e in emotes]}


def pools(*more):
    """Ten recorded people of race 69 who talk and ten townsfolk of race 70 who talk and laugh, and `more`."""
    return gen.Pools([(*kind, None)[:4] for kind in [('Camp Trader', 69, entry((TALK, 50))) for _ in range(10)] +
                     [('Camp Citizen', 70, entry((TALK, 50), (LAUGH, 50), gap=12000)) for _ in range(10)] + list(more)])


class Roles(unittest.TestCase):
    def test_roles(self):
        for name, role in (('Thayd Citizen', 'folk'), ('XAS Scientist', 'folk'), ('Greenfield Estate Farmer', 'folk'), ('Lord Benevolo', None),
                           ('Hycrest Guard', None)):
            self.assertEqual(gen.role(name), role, name)

    def test_who_guards_or_fights_is_on_duty(self):
        for name, words in (('Hycrest Guard', ''), ('Everstar Queensguard', ''), ('Thayd Guardsman', ''), ('Dominion Soldier', ''), ('Firestorm Sentry', ''),
                            ('Hill Watchman', ''), ('Hycrest Militia', ''), ('Captain Daresh', ''), ('Legion General', ''), ('Granok Mercenary', ''),
                            ('Settler\'s Reach Protector', ''), ('Otho Domitius', 'Dominion Soldier Flavor NPC'), ('Aethros', 'Camp Guard'),
                            ('Bonerazer Brute', 'D5 HackSlash'), ('Jagged Rock Thug', 'RangedDPS DR1 CBC'),
                            ('Vandarin Reaper', 'Female Fodder Claws Horde'), ('Megatech Scientist', 'Fodder Claws')):
            self.assertTrue(gen.on_duty(name, words), (name, words))

    def test_who_works_trades_or_rests_is_not(self):
        for name, words in (('Miner Harlow', 'Algoroc Quest Giver'), ('Loftite Miner', 'Human M Rifle'), ('Thayd Citizen', 'Soldier s Wife'),
                            ('Firewalker Scout', 'Flavor NPC'), ('Scout Hazira', 'Auroria T4E2 HCon'), ('Keeper Lomem', 'keeper lomem settler'),
                            ('Off-duty Guard', 'Off-duty Guard'), ('Excavation General Goods Vendor', 'General Goods Vendor'),
                            ('Supply Officer Acro', 'Supply Officer Acro'), ('Supervisor Renla', ''), ('Vigilant Gossiper', '')):
            self.assertFalse(gen.on_duty(name, words), (name, words))
        for name, words, on in (('Legion Captain', 'Illium Soldier Mess Hall Flavor', False), ('Legion General', 'Illium Officer s Lounge', False),
                                ('Legion Guard', 'Illium Soldier Mess Hall Flavor', True), ('Bouncer', 'Illium Officer s Lounge Bouncer', True)):
            self.assertEqual(gen.on_duty(name, words), on, (name, words))
        self.assertTrue(gen.on_duty('Drezrak', 'Melee Weapons Vendor'))
        self.assertFalse(gen.on_duty('Drezrak', 'Melee Weapons Vendor', sells=True))


class Like(unittest.TestCase):
    def test_first_the_name_then_the_role_then_all(self):
        some = pools(('Hill Peddler', 69, entry((LAUGH, 30))), ('Hill Peddler', 69, entry((LAUGH, 30))))
        self.assertEqual(some.like('Hill Peddler', 69), ('name Hill Peddler, race 69', {'gap_ms': 9000, 'emotes': [[LAUGH, 100]]}))
        self.assertEqual(some.like('Thayd Citizen', 70), ('folk, race 70', {'gap_ms': 12000, 'emotes': [[TALK, 50], [LAUGH, 50]]}))
        self.assertEqual(some.like('Lord Benevolo', 70)[0], 'people, race 70')

    def test_only_what_somebody_of_the_race_was_seen_doing(self):
        some = pools(('A', 71, entry((TALK, 99))), ('B', 71, entry((TALK, 99))), ('C', 72, entry((TALK, 99))))
        self.assertEqual(some.like('Thayd Citizen', 71)[1]['emotes'], [[TALK, 100]])
        self.assertIsNone(some.like('Thayd Citizen', 72), 'one recorded kind is not enough')

    def test_a_name_that_works_or_kneels_gets_nothing(self):
        some = pools(('Digger Joe', 69, entry((WORK, 90), (TALK, 10))))
        self.assertIsNone(some.like('Digger Joe', 69))

    def test_a_kind_counts_only_when_it_stands_and_gestures(self):
        for kind in (entry((TALK, 60), (KNEEL, 40)), entry((TALK, 10)), entry((READY, 500))):
            self.assertEqual(len(pools(('X', 69, kind)).good), 20, kind)
        self.assertEqual(len(pools(('X', 69, entry((TALK, 60), (READY, 60)))).good), 21)

    def test_the_gap_counts_only_the_gestures_and_has_bounds(self):
        # Half of what it did was plain standing: a gesture every other time.
        for gap, want in ((6000, 12000), (1000, 8000), (90000, 30000)):
            self.assertEqual(pools(('X', 69, entry((TALK, 60), (READY, 60), gap=gap))).like('X', 69)[1]['gap_ms'], want)

    def test_never_an_emote_that_is_no_standing_gesture(self):
        some = pools(('X', 69, entry((TALK, 90), (WORK, 5), (KNEEL, 5))))
        self.assertEqual(some.like('X', 69)[1]['emotes'], [[TALK, 100]])

    def test_a_name_that_drinks_does_as_the_recorded_of_its_own_series(self):
        drinks = entry((DRINK, 90), (TALK, 10))
        some = pools(('Bar Patron', 69, drinks, BAR), ('Bar Patron', 70, entry((DRINK, 9)), None), ('Elsewhere', 70, entry((DRINK, 9)), None))
        self.assertEqual(some.like('Bar Patron', 70, BAR), ('series %s, race 70' % ' - '.join(BAR), {'gap_ms': 9000, 'emotes': [[DRINK, 90], [TALK, 10]]}))
        self.assertEqual(some.like('Bar Patron', 69, BAR)[1]['emotes'], [[TALK, 100]], 'one recorded kind of the race that drinks is not enough')
        for group in (('Bar', 'Whitevale', 'KLW'), None):
            self.assertIsNone(some.like('Bar Patron', 70, group), group)
        self.assertEqual(some.like('Thayd Citizen', 70, BAR)[0], 'folk, race 70', 'only for a name recorded at something else')

    def test_a_series_that_works_or_was_hardly_recorded_gives_nothing(self):
        for kind in (entry((WORK, 90), (TALK, 40)), entry((TALK, 19))):
            self.assertIsNone(pools(('Bar Patron', 69, kind, BAR), ('Bar Patron', 69, entry((WORK, 90)))).like('Bar Patron', 69, BAR), kind)

    def test_the_series_is_the_end_of_the_description(self):
        for words, group in (('Lightreach Patron - Human Female - Bar Flavor Vignette - Ellevar T1 - KLW', BAR), ('Bar Flavor Vignette - Ellevar T1 - KLW', None),
                             ('XAS Researcher Male - Thayd', None), (None, None)):
            self.assertEqual(gen.series({'description': words}), group, words)


def row(**more):
    return {**collections.defaultdict(int), **{c: 0 for c in choose.COLUMNS}, 'description': '', **more}


def unit(creature, name='Hycrest Trader', x=0, race=69):
    return {'world': 1, 'creature': creature, 'position': [x, 0, 0], 'type': 0, 'yaw': 0.0, 'faction': 1, 'display': 0, 'route': False,
            'name': name, 'race': race}


def rules(table, **more):
    r = types.SimpleNamespace(table=table, squaring=set(), ringed=set(), staged=set(), moved=set(), lifeless=set(), asleep=set(), told=set(),
                              scripted=set(), attending=set(), vendors=set(), asked=set(),
                              factions=types.SimpleNamespace(enemies=lambda *two: set(two) == {1, 9}))
    vars(r).update(more)
    r.parade = lambda u: id(u) in vars(r).get('row', ())
    r.held = lambda u: bool(choose.HELD.search(u['name']))
    r.gives = lambda u: bool(table[u['creature']]['questIdGiven00'])
    r.sells = lambda u: u['creature'] in r.vendors
    r.scene = lambda u: r.held(u) or u['creature'] in r.asked | r.vendors or any(table[u['creature']][c] for c in choose.GIVEN + choose.PRESSED)
    return r


def pair(one, other, apart=2.0, **more):
    """Two units who face each other, `apart` metres from each other."""
    return [{**unit(**one), 'yaw': -math.pi / 2}, {**unit(**other, x=apart), 'yaw': math.pi / 2, **more}]


class May(unittest.TestCase):
    def reason(self, name='Hycrest Trader', of=None, race=69, **columns):
        u = unit(1, name, race=race)
        return gen.Who(rules({1: row(**columns)}, **(of or {}))).never(u)

    def test_a_quest_giver_and_a_vendor_may(self):
        self.assertIsNone(self.reason())
        self.assertIsNone(self.reason(questIdGiven00=7))
        self.assertIsNone(self.reason(tradeSkillIdTrainer=3, of={'vendors': {1}}))
        self.assertIsNone(self.reason(description='Melee Weapons Vendor', of={'vendors': {1}}))
        self.assertEqual(self.reason('Hycrest Guard', questIdGiven00=7), 'on duty')

    def test_who_may_not(self):
        for why, columns in (('a pose of its own', {'modelSequenceIdAnimationPriority00': 5}), ('a quest scene', {'questAnimStateId': 5}),
                             ('dead, asleep or drawn as a thing', {'uiFlags': choose.DEAD}), ('staged', {'description': 'Trader - fighting'}),
                             ('used', {'spell4IdActivate00': 5}), ('used', {'taxiNodeId': 5}), ('a boss or a group\'s', {'creature2DifficultyId': 9}),
                             ('used', {'questIdGiven00': 7, 'spell4IdActivate00': 5})):
            self.assertEqual(self.reason('Lord Benevolo', **columns), why, columns)
        self.assertEqual(self.reason('Wounded Soldier'), 'held, kept or hurt')
        for name, words in (('Grimhold Survivor', ''), ('Ravenous Freak', ''), ('Writhing Soldier', ''), ('Insane Ranger', ''),
                            ('Governor Aluviel', 'Torture Version'), ('Post Trooper', 'Human Female (KneelUse)'), ('Draken Huntress', 'Female sit lt')):
            self.assertEqual(self.reason(name, description=words), 'in no mood for it, or busy')
        for words in ('Everstar_Mourning', 'Invis', 'Pie Eating Contest', 'Vending Kiosk'):
            self.assertEqual(self.reason(description=words), 'in no mood for it, or busy', words)
        self.assertEqual(self.reason(prerequisiteIdAnimState=5), 'a quest scene')
        for name in ('Wounded Soldier', 'Hycrest Guard'):
            self.assertIsNotNone(self.reason(name, prerequisiteIdVisibility=5), name)
        self.assertIsNone(self.reason('Illium Visitor', description='Chua_Citizen'))
        self.assertEqual(self.reason(of={'scripted': {1}}), 'named by a script, or read by hand')
        self.assertEqual(self.reason(of={'asleep': {1}}), 'dead, asleep or drawn as a thing')
        self.assertEqual(self.reason(race=259), 'no name, or nobody')

    def test_what_is_no_reason(self):
        for name, words in (('Bluff Citizen', 'PC Vingette 2'), ('Swordmaker', 'Swordmaker - Vignette - Celestion'), ('Exile Refugee', ''),
                            ('Hill Vagrant', ''), ('Merchant Mizz', 'Merchant Mizz - Rented Mount Vendor'),
                            ('Importer Ardax', 'Universal Mount Flair Vendor')):
            self.assertIsNone(self.reason(name, description=words), (name, words))
        self.assertEqual(self.reason('Rider', description='Rider on a mount'), 'held, kept or hurt')
        self.assertIsNone(self.reason(creature2ArcheTypeId=choose.OBJECT))
        self.assertIsNone(self.reason(**{choose.LINES: 5}, of={'told': {5}}))
        self.assertIsNone(self.reason(prerequisiteIdVisibility=5), 'only some players see them')

    def test_two_who_face_each_other_talk_unless_they_quarrel(self):
        def why(name, faction, turned=math.pi / 2, squaring=True):
            some = pair({'creature': 1}, {'creature': 2, 'name': name}, faction=faction)
            some[1]['yaw'] = turned
            who = gen.Who(rules({1: row(), 2: row()}, squaring={id(u) for u in some} if squaring else set()), units=some)
            return who.never(some[0])
        self.assertIsNone(why('Camp Citizen', 2))
        self.assertEqual(why('Camp Citizen', 9), 'staged', 'their factions are enemies')
        self.assertEqual(why('Hycrest Guard', 2), 'staged', 'one is on duty')
        self.assertIsNone(why('Camp Citizen', 9, turned=-math.pi / 2), 'one has the other at the back')
        self.assertIsNone(why('Hycrest Guard', 1), 'of one faction')

    def test_who_faces_a_vendor_or_a_quest_giver_talks(self):
        def why(name='Camp Trader', race=70, of=None, posed=frozenset(), **columns):
            some = pair({'creature': 1}, {'creature': 2, 'name': name, 'race': race})
            return gen.Who(rules({1: row(), 2: row(**columns)}, **(of or {})), posed, units=some[:1], objects=some).here(some[0])
        self.assertIsNone(why())
        self.assertIsNone(why(questIdGiven00=7))
        self.assertIsNone(why(of={'vendors': {2}}))
        self.assertIsNone(why(**{choose.LINES: 5}))
        self.assertIsNone(why(questIdGiven00=7, modelSequenceIdAnimationPriority00=gen.STAND))
        for seen in (why(questIdGiven00=7, modelSequenceIdAnimationPriority00=5), why(posed={2}, questIdGiven00=7), why(spell4IdActivate00=5),
                     why('Wounded Soldier'), why(of={'asked': {2}}), why(race=259, questIdGiven00=7), why('', questIdGiven00=7),
                     why(of={'lifeless': {2}, 'vendors': {2}}), why(questIdGiven00=7, uiFlags=choose.DEAD)):
            self.assertEqual(seen, 'at a corpse, a captive or something used')

    def test_one_staged_unit_keeps_the_whole_kind_out(self):
        some = [unit(1, x=20 * x) for x in range(8)] + pair({'creature': 1}, {'creature': 2}, faction=9)
        some[8]['position'], some[9]['position'] = [400, 0, 0], [402, 0, 0]
        who = gen.Who(rules({1: row(), 2: row()}, squaring={id(u) for u in some[8:]}), units=some)
        some = some[:9]
        self.assertEqual(who.may(some), ({}, {'staged': 9}))

    def test_a_few_at_a_corpse_do_not(self):
        some = [{**unit(1, x=10 * x), 'yaw': -math.pi / 2} for x in range(8)]
        for n, may in ((2, True), (3, False)):
            corpses = [unit(2, 'Wounded Soldier', x=10 * x + 2) for x in range(n)]
            who = gen.Who(rules({1: row(), 2: row()}), units=some, objects=some + corpses)
            self.assertEqual(bool(who.may(some)[0]), may, n)

    def test_soldiers_on_parade_do_not(self):
        some = [unit(1, x=x) for x in range(4)]
        self.assertEqual(gen.Who(rules({1: row()}, row={id(u) for u in some})).may(some), ({}, {'on parade': 4}))

    def test_who_an_effect_holds_in_a_pose_or_gives_something_does_not(self):
        shows = {7: ({1215}, ''), 8: ({278}, ''), 9: ({150}, ''), 10: (set(), ''), 12: (set(), 'UI\\Overheads\\Sign.m3'), 13: (set(), 'Art\\Crate.m3'),
                 14: (set(), 'UI\\Overheads\\Sign_Injured.m3')}
        self.assertEqual(gen.posed({1: [7], 2: [9, 10, 12], 3: [9, 8], 4: [11], 5: [10, 13], 6: [12, 14]}, shows), {1, 3, 5, 6})
        self.assertEqual(gen.Who(rules({1: row()}), {1}).never(unit(1)), 'a pose, or something in hand, by its effect')

    def test_what_the_client_plays_by_itself_counts_as_an_effect(self):
        client, load = gen.client, gen.captured.load
        gen.client = {'Creature2Action.tbl': [{'creatureActionSetId': 5, 'visualEffectId': 7}, {'creatureActionSetId': 6, 'visualEffectId': 8}],
                      'Spell4VisualGroup.tbl': [{'ID': 3, 'spell4VisualIdVisual00': 40, 'spell4VisualIdVisual01': 0}],
                      'Spell4Visual.tbl': [{'ID': 40, 'visualEffectId': 11}]}.get
        gen.captured.load = lambda name: {'creature_visual_effects': {'1': [9]}}
        try:
            got = gen.effects({i: {'creature2ActionSetId': a, 'spell4VisualGroupIdAttached': g} for i, a, g in ((1, 5, 0), (2, 6, 3), (3, 0, 0), (4, 0, 3))})
        finally:
            gen.client, gen.captured.load = client, load
        self.assertEqual(dict(got), {1: [9, 7], 2: [8, 11], 4: [11]})

    def test_who_holds_a_drawn_weapon_gestures_seldom(self):
        def unit_of(creature, *stats):
            return {'creature_id': creature, 'stat_overrides': [{'stat_id': i, 'value': v} for i, v in stats]}
        spawns = [unit_of(1, (15, 1.0)), unit_of(1, (0, 0.0), (15, 0.0)), unit_of(2, (15, 1.0)), unit_of(3, (15, 0.0)), unit_of(4),
                  {'creature_id': 5, 'stat_overrides': None}]
        load = gen.captured.load
        gen.captured.load = lambda name, columns: {'zone_spawns': [{'creature_spawns': spawns}]}
        try:        # 1 has one unit with it drawn, 2 has it put away, 3 has none, and the captures say nothing of 4 and 5
            got = gen.armed({i: {'itemIdDisplayItemRight': 0 if i == 3 else 8} for i in range(1, 6)})
        finally:
            gen.captured.load = load
        self.assertEqual(got, {1})
        self.assertEqual(gen.seldom(('folk, race 70', {'gap_ms': 8000, 'emotes': [[75, 100]]})), ('folk, race 70, armed', {'gap_ms': 45000, 'emotes': [[75, 100]]}))

    def test_who_was_placed_by_us_gestures_when_a_quest_has_players_speak_with_them(self):
        def placed(creature, role='giver', **more):
            return {**unit(creature), 'world': 51, 'for': role, 'blind': True, **more}

        def got(*some, seen=(), table=None):
            return sorted({u['creature'] for u in gen.ours(some, [unit(i) for i in seen], table or {})})
        self.assertEqual(got(placed(1), placed(2, 'receiver'), placed(3, 'talk')), [1, 2, 3])
        self.assertEqual(got(placed(1), seen=[1]), [], 'one that was captured too is judged by the captured units')
        for what, one in (('whom players kill', placed(1, 'kill')), ('whom players use', placed(1, 'activate')),
                          ('a pose, a height, a walk of its own, or an event', placed(1, None)), ('an object', placed(1, type=10)),
                          ('in an instance', placed(1, world=1271)), ('nobody', placed(1, race=0)), ('without a name', placed(1, name=''))):
            self.assertEqual(got(one), [], what)
        self.assertEqual(got(placed(1), placed(1, 'kill'), placed(2)), [2], 'one unit of another kind keeps the creature out')
        self.assertEqual(got(placed(1), placed(2), table={1: {'itemIdDisplayItemRight': 149}, 2: {'itemIdDisplayItemRight': 0}}), [2], 'a weapon')
        self.assertEqual(got(placed(1), placed(2), table={1: {'prerequisiteIdVisibility': 5}, 2: {'prerequisiteIdVisibility': 0}}), [2], 'only some see them')

    def test_who_is_always_on_a_round_has_no_row(self):
        who = gen.Who(rules({1: row(), 2: row()}))
        out, why = who.may([dict(unit(1), route=True), dict(unit(2), route=True), unit(2)])
        self.assertEqual((set(out), dict(why)), ({2}, {'always on its way': 1}))


class TheFile(unittest.TestCase):
    KEY = r'(folk|people), race \d+(, armed)?|creature \d+'

    def test_no_key_holds_a_name(self):
        keys = gen.unnamed({'31': 'name Hill Watchman, race 69', '7': 'name Hill Watchman, race 69', '5': 'folk, race 70', '9': 'series Bar - KLW, race 69'})
        self.assertEqual(keys, {'name Hill Watchman, race 69': 'creature 7', 'folk, race 70': 'folk, race 70', 'series Bar - KLW, race 69': 'creature 9'})
        with open(gen.OUT) as f:
            text = f.read()
        for key in json.loads(text)['pools']:
            self.assertRegex(key, '^(%s)$' % self.KEY)
        words = set(re.findall(r'[A-Za-z_]+', text))
        self.assertEqual(words, {'range_m', 'pools', 'creatures', 'creature', 'gap_ms', 'emotes', 'folk', 'people', 'race', 'armed'})

    # Read by hand in the first version of the file: wounded on the ground, caged, tortured, kneeling, eating, at work,
    # carrying, aiming, crouching, boxing, on the shooting range, on parade, in a film, ravenous, writhing, insane, shouting inmates.
    NEVER = {17055, 17057, 17058, 17060, 18706, 18707, 20264, 25394, 34557, 18705, 11704, 19450, 47936, 47181, 47183, 27386, 15588, 31007,
             23307, 47725, 47726, 23367, 40552, 40620, 40626, 40545, 40553, 40554, 40556, 40557, 40558, 40595, 51154, 29887, 54777, 54778,
             32502, 32814, 32843, 32844, 32845, 33059, 33233, 33234, 58790, 58792, 58794, 62239, 50141, 50143, 62203,
             23098, 37421, 37423, 37428, 37430, 37433, 36847, 36848,
             # The client plays it for them by itself: asleep, wounded, on a throne, in tears, on their knees, with a crate, with a rifle raised.
             18708, 25257, 12317, 26873, 16667, 19290, 17311, 9612, 22913, 22759, 26228, 40629, 47101, 47599, 40524, 50437, 22076,
             # A robot, a hologram; on trial, chased, in a riot, cloned.
             70427, 66036, 48657, 48659, 48384, 49055, 37593, 32789, 32790,
             # At work, in a staged fight, over captives, beside the wounded, over a dead beast, at their drink, on the run, at a gun.
             47850, 17327, 17328, 17539, 19015, 27481, 20901, 38410, 35657, 37319, 32386, 22364, 30511, 32488, 58612, 31830, 23831, 37604,
             # Under the client's sign for the injured.
             38974, 38978,
             # On duty: queen's guards, militia, a captain, soldiers, a camp's fighters.
             51499, 54735, 25395, 32781, 17539, 22495, 25998, 27682, 40522, 40649,
             # A gang, a fighter, bandits.
             38472, 38475, 38478, 9605, 25243,
             # A horde, an enemy camp's scouts, who is killed for a quest, whose part is unclear.
             24176, 21876, 24046, 35744, 56908, 24305, 12930, 27442, 34446, 55079, 48891, 13424, 17348, 44693, 40084,
             22821, 23931, 21302,
             # Shade's Eve's people in Thayd; a priest over the dead, saboteurs, over a prisoner, before a corpse, at a device, at a ball game,
             # out of her mind, on a round.
             66008, 66009, 66011, 66012, 65078, 23768, 17913, 53933, 30530, 47391, 35546, 35547, 35548, 30574, 37581,
             # At a grave, throwing somebody out, beside the wounded, a commander, before a queen on the ground.
             44323, 42153, 17681, 53435, 34591,
             # Placed by us: a clan's lord, among fighters, twice at one spot, beside a poisoned farmer, nearly frozen, beside a cage, at a prison.
             10476, 11904, 16814, 17498, 22695, 31234, 40432,
             # Hunters alone round a refuge, the weapon drawn; beside a stunned patient.
             36329, 22933}
    # At work or in trade, with a tool or a weapon in the hand.
    ARMED = {19584, 13366, 16687}

    def test_nobody_read_by_hand_as_out_of_place(self):
        with open(gen.OUT) as f:
            data = json.load(f)
        ids = {i for some in data['creatures'].values() for i in some}
        self.assertEqual(self.NEVER & ids, set())
        self.assertEqual(self.ARMED & ids, self.ARMED)
        for pool, some in data['creatures'].items():
            if pool.endswith(', armed') or self.ARMED & set(some):
                self.assertEqual(data['pools'][pool]['gap_ms'], gen.ARMED_GAP, pool)

    def test_who_was_placed_by_us(self):
        """The six at the landing sites of the starting areas gesture, and nobody we placed for players to kill or to use, or for an event."""
        with open(gen.OUT) as f:
            ids = {i for some in json.load(f)['creatures'].values() for i in some}
        self.assertEqual({71085, 71086, 71088, 71137, 71138, 71139} - ids, set())
        with open(os.path.join(gen.captured.DATA, 'designed_spawns.json')) as f:
            placed = [s for s in json.load(f)['spawns'] if s['creature_id'] in ids]
        self.assertLessEqual({(s['entity_type'], s['role'], 'switch' in s) for s in placed},
                             {(0, role, False) for role in (*gen.SPOKEN, 'citizen', 'talker')})

    def test_what_is_written(self):
        with open(gen.OUT) as f:
            data = json.load(f)
        self.assertEqual(set(data['pools']), set(data['creatures']))
        ids = [i for some in data['creatures'].values() for i in some]
        self.assertEqual(len(ids), len(set(ids)))
        drink = {i for name, some in data['creatures'].items() if any(e == DRINK for e, _ in data['pools'][name]['emotes']) for i in some}
        self.assertEqual(drink, {34277, 36628}, 'archaeologists in Celestion, women at the bar of Lightreach')
        for name, pool in data['pools'].items():
            self.assertLessEqual({e for e, _ in pool['emotes']}, {*gen.GESTURES, DRINK}, name)
            self.assertAlmostEqual(sum(w for _, w in pool['emotes']), 100, delta=3, msg=name)
        recorded = gen.captured.load('creature_ambient_emotes.json')['creature_ambient_emotes']
        self.assertFalse({str(i) for i in ids} & set(recorded))


if __name__ == '__main__':
    unittest.main()
