#!/usr/bin/env python3
"""Tests for the rule of creature_ability_kits.py, on made-up creatures. Run:

    python3 -I tools/ground_truth/test_creature_ability_kits.py
"""
import math
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import creature_ability_kits as kits  # noqa: E402
import creature_damage as damage  # noqa: E402

GIRROK, HUMAN, MORDESH = 1, 2, 3


class Spells:
    """Spell id -> (body, bearable, unwarned)."""
    table = {10: ('Girrok', True, False), 11: ('Girrok', True, False), 12: ('Girrok', True, False),
             13: ('Girrok', False, False), 14: ('Girrok', True, True), 20: ('Humanoid 2H Sword', True, False)}

    def kit(self, s):
        return (self.table[s][0], 'Base - DPS')

    def bearable(self, s):
        return self.table[s][1]

    def unwarned(self, s):
        return self.table[s][2]


def creature(name, race=GIRROK, weapon=None, role='melee', rank=3, level=20):
    return dict(name=name, race=race, weapon=weapon, role=role, rank=rank, level=level)


def abilities(asked, known, captured=(), held=()):
    """The kit of `asked`, among the known [(creature, spells)] numbered from 1."""
    creatures = {i: c for i, (c, _) in enumerate(known, 1)}
    creatures[99] = asked
    lists = {i: frozenset(s) for i, (_, s) in enumerate(known, 1)}
    return kits.Kits(creatures, lists, set(captured), Spells(), {99: set(held)}).abilities(99)


class Rule(unittest.TestCase):
    def test_two_names_have_to_cast_it(self):
        one = [(creature('a'), {10}), (creature('a'), {10}), (creature('b'), {11})]
        self.assertEqual(abilities(creature('x'), one), {})
        self.assertEqual(abilities(creature('x'), one + [(creature('c'), {10})]), {10: [1, 4]})

    def test_its_own_name_is_no_evidence(self):
        self.assertEqual(abilities(creature('b'), [(creature('a'), {10}), (creature('b'), {10})]), {})

    def test_a_captured_caster_is_named_first(self):
        known = [(creature(n), {10}) for n in 'abc']
        self.assertEqual(abilities(creature('x'), known, captured={3}), {10: [3, 1]})

    def test_another_role_gives_nothing(self):
        known = [(creature(n, role='healer'), {10}) for n in 'ab']
        self.assertEqual(abilities(creature('x'), known), {})
        self.assertEqual(abilities(creature('x', role=None), known), {})

    def test_a_kit_of_stronger_creatures_only_is_left_out(self):
        self.assertEqual(abilities(creature('x'), [(creature(n, rank=5), {10}) for n in 'ab']), {})
        self.assertEqual(abilities(creature('x'), [(creature(n, level=26), {10}) for n in 'ab']), {})
        self.assertEqual(abilities(creature('x'), [(creature(n, level=25), {10}) for n in 'ab']), {10: [1, 2]})

    def test_heavy_and_unwarned_spells_are_left_out(self):
        self.assertEqual(abilities(creature('x'), [(creature(n), {13, 14}) for n in 'ab']), {})

    def test_a_spell_held_back_from_the_creature_makes_room_for_the_next(self):
        known = [(creature('a'), {10, 11, 12}), (creature('b'), {10, 11, 12}), (creature('c'), {11, 12})]
        self.assertEqual(sorted(abilities(creature('x'), known, held={12})), [10, 11])
        self.assertEqual(abilities(creature('x'), known[:2], held={10, 11, 12}), {})

    def test_at_most_two_the_most_common_ones(self):
        known = [(creature('a'), {10, 11, 12}), (creature('b'), {10, 11, 12}), (creature('c'), {11, 12})]
        self.assertEqual(sorted(abilities(creature('x'), known)), [11, 12])

    def test_a_humanoid_takes_its_weapons_kit_from_other_humanoids(self):
        known = [(creature(n, race=HUMAN, weapon='sword'), {20}) for n in 'ab'] + [
            (creature('c', race=MORDESH, weapon='pistols'), {20})]
        self.assertEqual(abilities(creature('x', race=MORDESH, weapon='sword'), known), {20: [1, 2]})
        self.assertEqual(abilities(creature('x', race=MORDESH, weapon='staff'), known), {})
        self.assertEqual(abilities(creature('x', race=GIRROK, weapon='sword'), known), {})


def circle(i, x=0, phases=0xFFFFFFFF):
    return dict(ID=i, damageShapeEnum=0, param00=5, param01=0, param02=0, rotationDegrees=0, xPositionOffset=x,
                zPositionOffset=0, phaseFlags=phases, telegraphDamageFlags=0)


def effect(kind=0x08, delay=0, power=5 * kits.SWING, **more):
    row = dict(ID=1, spellId=1, effectType=kind, delayTime=delay, tickTime=0, durationTime=0, phaseFlags=0xFFFFFFFF, targetFlags=4)
    row.update({'parameterType0%d' % i: 12 if i == 0 else 0 for i in range(4)})
    row.update({'parameterValue0%d' % i: power if i == 0 else 0 for i in range(4)})
    row.update(more)
    return row


def spell(effects, areas=(), cooldown=0, rank=3, levels=(20, 20), warning=None):
    """A `Spells` with one spell and one creature, 1: every effect lands at its delay, in the phase named by `phase`, and
    takes `share` of the health."""
    out = object.__new__(kits.Spells)
    out._places, out._spots, out._runs, out.cooldowns, out.spells = {}, {}, {}, {1: cooldown}, {1: {}}
    out.effects = {1: effects}
    out.telegraphs = {1: [{'telegraphDamageId': a['ID']} for a in areas]}
    out.telegraph_damage = {a['ID']: a for a in areas}
    out.executions = lambda s, rank=None: [(e['delayTime'], e, None, tuple(filter(None, [out.lands(s, e.get('phase', -1), e)])))
                                           for e in out.effects[s]]
    out.models, out.displays, out.display_groups = {}, {}, {}
    out.creatures = {1: dict(creature2DifficultyId=rank, creature2ModelInfoId=0, minLevel=levels[0], maxLevel=levels[1])}
    out.players = lambda level: [level]
    out.late = lambda s, e: 0
    out.hit = lambda cid, level, e, player: e['share'] * level / levels[1]
    out.warning = lambda s: warning
    return out


class Damage(unittest.TestCase):
    """What a cast hits a player for that stays where it hits hardest, in swings."""

    def lands(self, effects, areas=()):
        return tuple(round(n, 3) for n in spell(effects, areas).swings(1))

    def test_hits_within_a_second_and_in_all(self):
        self.assertEqual(self.lands([effect(delay=t) for t in (0, 500, 1000, 3000)], [circle(1)]), (10, 20))

    def test_every_stat_of_a_row_counts(self):
        def row(*types):
            return effect(**{'parameterType0%d' % i: t for i, t in enumerate(types)},
                          **{'parameterValue0%d' % i: kits.SWING / 2 for i in range(len(types))})
        # A primary stat (Technology) with assault power, twice Brutality, and Grit with Moxie.
        for types in ((3, 12), (1, 1), (11, 4)):
            self.assertEqual(self.lands([row(*types)], [circle(1)]), (1, 1))
        self.assertEqual(self.lands([row(3)], [circle(1)]), (0.5, 0.5))

    def test_phases_on_the_same_place_add_up(self):
        phases = [effect(delay=50 * i, phase=i, phaseFlags=1 << i) for i in range(4)]
        self.assertEqual(self.lands(phases, [circle(i, phases=1 << i) for i in range(4)]), (20, 20))

    def test_phases_on_different_places_do_not(self):
        phases = [effect(delay=50 * i, phase=i, phaseFlags=1 << i) for i in range(4)]
        self.assertEqual(self.lands(phases, [circle(i, x=20 * i, phases=1 << i) for i in range(4)]), (5, 5))
        # Neighbours that overlap: a player between two of them takes both.
        self.assertEqual(self.lands(phases, [circle(i, x=8 * i, phases=1 << i) for i in range(4)]), (10, 10))

    def test_a_hit_on_the_target_lands_wherever_it_stands(self):
        hits = [effect(phase=0, phaseFlags=1), effect(targetFlags=2, phase=0, phaseFlags=1)]
        self.assertEqual(self.lands(hits, [circle(1)]), (10, 10))
        # Aimed at the target and the telegraph, it lands in the telegraph only, unless the spell has a row for the target alone.
        both = [effect(targetFlags=6, phase=i, phaseFlags=1 << i) for i in range(2)]
        apart = [circle(i, x=20 * i, phases=1 << i) for i in range(2)]
        self.assertEqual(self.lands(both, apart), (5, 5))
        self.assertEqual(self.lands(both + [effect(kind=0x04, targetFlags=2)], apart), (10, 10))

    def test_a_burst_is_out_and_the_same_damage_spread_over_the_cast_is_not(self):
        self.assertFalse(spell([effect(delay=50 * i) for i in range(4)], [circle(1)]).bearable(1))
        self.assertTrue(spell([effect(delay=1000 * i) for i in range(4)], [circle(1)]).bearable(1))
        self.assertFalse(spell([effect(delay=1000 * i) for i in range(5)], [circle(1)]).bearable(1))

    def test_crowd_control_that_outlasts_the_wait_is_out(self):
        def snare(ms, cooldown=0):
            return spell([effect(kind=0x04, durationTime=ms)], [circle(1)], cooldown).bearable(1)
        self.assertTrue(snare(7_000))
        self.assertFalse(snare(8_000))
        self.assertTrue(snare(12_000, cooldown=15_000))


class GroupBosses(unittest.TestCase):
    """Bosses made for a group get no kit."""

    def test_by_the_words_of_the_description_and_from_rank_7_on_by_boss_too(self):
        for words, rank, out in (('[BAM] Sigma Destroyer', 3, True), ('Q1 - Group Boss', 5, True),
                                 ('D6 Stemdragon Boss', 11, True), ('D6 Stemdragon Boss', 5, False),
                                 ('Embossed Shield Bearer', 11, False), ('[SUPERRARE] Karnox', 12, True), ('', 12, False)):
            row = dict(description=words, creature2DifficultyId=rank)
            self.assertIs(kits.group_boss(row), out, words)


class Health(unittest.TestCase):
    """What a creature does not get because of what it takes from a player of its level."""

    def held(self, shares, rank=3, warning=2000, apart=1000, **more):
        effects = [effect(delay=apart * i, share=s) for i, s in enumerate(shares)]
        return spell(effects, [circle(1)], rank=rank, warning=warning, **more).held(1, 1)

    def test_an_ordinary_creature_takes_a_quarter_a_hit_and_half_a_cast(self):
        self.assertIsNone(self.held([0.25]))
        self.assertEqual(self.held([0.26]), 'one hit takes 26 % of the health at level 20')
        self.assertIsNone(self.held([0.25, 0.25]))
        self.assertEqual(self.held([0.2, 0.2, 0.195]), 'a whole cast takes 60 % of the health at level 20')
        self.assertIsNotNone(self.held([0.26], rank=5))

    def test_rows_that_land_together_are_one_hit(self):
        self.assertIsNotNone(self.held([0.15, 0.15], apart=0))
        self.assertIsNotNone(self.held([0.15, 0.15], apart=199))
        self.assertIsNone(self.held([0.15, 0.15], apart=200))

    def test_a_prime_and_a_group_creature_take_40_and_80(self):
        for rank in (6, 7, 12):
            self.assertIsNone(self.held([0.4, 0.4], rank=rank))
            self.assertIsNotNone(self.held([0.41], rank=rank))
            self.assertIsNotNone(self.held([0.3, 0.3, 0.3], rank=rank))

    def test_a_hurried_cast_is_out_above_40_percent_only(self):
        self.assertEqual(self.held([0.21, 0.205], warning=1100),
                         'a whole cast takes 42 % of the health at level 20 and leaves 0.9 s to get out')
        self.assertIsNone(self.held([0.21, 0.21], warning=1200))
        self.assertIsNone(self.held([0.2, 0.2], warning=1100))
        self.assertIsNone(self.held([0.21, 0.21], warning=None))

    def test_the_level_that_takes_the_most_counts_and_a_player_has_50_at_most(self):
        self.assertEqual(self.held([0.26], levels=(18, 20)), 'one hit takes 26 % of the health at level 20')
        spells = spell([effect(share=0.26)], [circle(1)], levels=(50, 52))
        del spells.players
        spells._players = {50: [50]}
        self.assertIn('at level 52', spells.held(1, 1))

    def test_phases_on_different_places_do_not_add_up(self):
        phases = [effect(delay=50 * i, phase=i, phaseFlags=1 << i, share=0.2) for i in range(4)]
        there = [circle(i, x=20 * i, phases=1 << i) for i in range(4)]
        self.assertIsNone(spell(phases, there, warning=2000).held(1, 1))
        self.assertIsNotNone(spell(phases, [circle(i, phases=1 << i) for i in range(4)], warning=2000).held(1, 1))


class Runner(unittest.TestCase):
    """A player who runs straight away at the first hit, 7 m a second: a wave that moves outward goes with them."""

    def wave(self, rank, step=3.5, share=0.3):
        # A circle of 2 m, then rings 1 m wide, each `step` metres farther out, every half second.
        areas = [dict(circle(i, phases=1 << i), damageShapeEnum=1, param00=max(step * i - 0.5, 0), param01=step * i + 0.5)
                 for i in range(4)]
        hits = [effect(delay=500 * i, phase=i, phaseFlags=1 << i, share=share) for i in range(4)]
        return spell(hits, areas, rank=rank, warning=2000).held(1, 1)

    def test_a_prime_and_a_group_creature_lose_a_wave_that_keeps_up_with_a_runner(self):
        for rank in (6, 7, 12):
            self.assertEqual(self.wave(rank), 'a cast takes 120 % of the health at level 20 from a player who runs along with it')
            self.assertIsNone(self.wave(rank, share=0.2))   # 80 % with all four
            self.assertIsNone(self.wave(rank, step=12))     # far too fast for them

    def test_an_ordinary_creature_has_the_same_limit_for_it(self):
        self.assertIsNone(self.wave(5, share=0.2))              # 80 %, though a whole cast may take 50 where one stays
        self.assertEqual(self.wave(5, share=0.225), 'a cast takes 90 % of the health at level 20 from a player who runs along with it')


class Beside(unittest.TestCase):
    """A neighbour with a recorded list, which casts whenever it likes."""

    def pair(self, mine, theirs, levels=(20, 20)):
        out = spell([effect(share=mine)], [circle(1)])
        out.creatures[2] = dict(out.creatures[1], minLevel=levels[0], maxLevel=levels[1])
        out.effects[2], out.spells[2] = [effect(share=theirs)], {}
        out.telegraphs[2] = out.telegraphs[1]
        return out.beside(1, 1, {2: [2]})

    def test_two_casts_that_take_the_whole_health_are_too_much(self):
        self.assertIsNone(self.pair(0.24, 0.75))
        self.assertEqual(self.pair(0.25, 0.75), 'a cast and one of creature 2 beside it take 100 % of the health at level 20 '
                                                'from a player who gets out of neither')
        self.assertIsNone(self.pair(0.25, 1.01))    # that one kills by itself, whatever this one does
        self.assertIsNone(spell([effect(share=0.9)], [circle(1)]).beside(1, 1, {}))

    def test_they_are_measured_at_the_level_they_share(self):
        self.assertIsNotNone(self.pair(0.25, 0.75, levels=(10, 20)))
        self.assertIsNone(self.pair(0.25, 0.75, levels=(10, 19)))

    def near(self, units):
        return dict(kits.neighbours(units, {1}, {2}, lambda faction: {faction}))

    def test_a_neighbour_stands_within_the_range_a_creature_notices_a_player_at(self):
        self.assertEqual(self.near([(1, 1, (0, 0, 0), 5), (1, 2, (12, 0, 0), 5)]), {1: [2]})
        self.assertEqual(self.near([(1, 1, (0, 0, 0), 5), (1, 2, (12.1, 0, 0), 5)]), {})
        self.assertEqual(self.near([(1, 1, (0, 0, 0), 5), (2, 2, (1, 0, 0), 5)]), {})     # another world
        self.assertEqual(self.near([(1, 1, (0, 0, 0), 5), (1, 2, (1, 0, 0), 6)]), {})     # a foe of other players

    def test_it_has_to_stand_there_at_a_quarter_of_the_places(self):
        alone = [(1, 1, (100 * i, 0, 0), 5) for i in range(1, 5)]
        pair = [(1, 1, (0, 0, 0), 5), (1, 2, (5, 0, 0), 5), (1, 2, (0, 0, 5), 5)]
        self.assertEqual(self.near(alone[:3] + pair), {1: [2]})
        self.assertEqual(self.near(alone + pair), {})


class Place(unittest.TestCase):
    """Where a telegraph hits (creature_damage.inside, as BezgelorCore.Telegraph has it for the server's casts)."""

    def test_a_cone_grows_by_half_the_casters_hit_radius_as_far_as_it_is_drawn(self):
        arcs = [dict(ID=i, damageShapeEnum=4, param00=near, param01=near + 4, param02=90) for i, near in enumerate((2, 7.5))]
        middle = [(0, z / 4) for z in range(60)]

        def both(caster):
            return any(all(damage.inside(a, x, z, caster) for a in arcs) for x, z in middle)
        # 6 to 7.5 m apart, a player 0.5 wide to each side: they meet from a hit radius of 0.5 on.
        self.assertFalse(both(0.0))
        self.assertTrue(both(0.25))
        # The client draws them 1 m farther out and nearer: 6 to 9 m apart they never meet, however large the caster.
        arcs[1].update(param00=9, param01=13)
        self.assertFalse(both(1.0))
        self.assertFalse(both(6.0))

    def test_a_player_beside_the_edge_of_a_cone_is_hit(self):
        cone = dict(ID=1, damageShapeEnum=4, param00=0, param01=10, param02=90)
        self.assertTrue(damage.inside(cone, 5.4, 5, 0))   # 0.28 m from the row's edge
        self.assertFalse(damage.inside(cone, 5.5, 5, 0))  # 0.35 m: past the 47.5 degrees the client draws to a side

    def test_a_cone_takes_nobody_beside_what_the_client_draws(self):
        def at(area, away, degrees):
            return damage.inside(area, away * math.sin(math.radians(degrees)), away * math.cos(math.radians(degrees)), 0)
        cone = dict(ID=1, damageShapeEnum=4, param00=0, param01=10, param02=60)
        self.assertEqual([at(cone, 2, d) for d in (35.2, 35.3)], [True, False])  # drawn 35.25 degrees to a side
        far = dict(ID=2, damageShapeEnum=4, param00=28, param01=40, param02=40)  # it starts far out: Electrostatic Pulse
        self.assertEqual([at(far, 34, d) for d in (20.8, 20.9, 24.7)], [True, False, False])
        narrow = dict(ID=3, damageShapeEnum=4, param00=18, param01=25, param02=1)  # Burst Fire: half a hit radius beside it
        self.assertEqual([at(narrow, 21.5, d) for d in (1.8, 1.9)], [True, False])
        ends = [[damage.inside(dict(far, telegraphDamageFlags=f), 0, z, 6.0) for z in (26.9, 27.1, 27.9, 28.1, 39.9, 40.1, 40.9, 41.1)]
                for f in (0, 0x200)]  # the drawn radii of a caster with a hit radius of 12 m, and the bare ones
        self.assertEqual(ends, [[False] + [True] * 6 + [False], [False] * 3 + [True] * 2 + [False] * 3])
        for row in (dict(far, telegraphDamageFlags=0x200), dict(far, damageShapeEnum=8)):
            self.assertEqual([at(row, 34, d) for d in (19.9, 20.1)], [True, False])

    def test_a_square_and_a_rectangle_are_as_wide_as_the_client_draws_them(self):
        square, lane = dict(damageShapeEnum=2, param00=10, param02=6), dict(damageShapeEnum=7, param00=5, param02=20)
        self.assertEqual([damage.inside(square, x, z, 0) for x, z in ((5.4, 0), (5.6, 0), (0, -3.4), (0, 3.6))],
                         [True, False, True, False])
        self.assertEqual([damage.inside(lane, x, z, 0) for x, z in ((2.9, 10), (3.1, 10), (0, 20.4), (0, -0.6))],
                         [True, False, True, False])
        self.assertAlmostEqual(damage.reach(square, 0), 5.831 + 0.5, 3)
        self.assertAlmostEqual(damage.reach(lane, 0), 20.156 + 0.5, 3)  # a creature's lane: half the hit radius

    def test_a_lane_that_goes_off_piece_after_piece(self):
        """Furious Charge (53506): 5 m pieces, 1 m apart. Half the hit radius at their ends and sides."""
        def piece(n, z, phase, **more):
            return dict(ID=n, damageShapeEnum=7, param00=3, param02=5, zPositionOffset=z, phaseFlags=phase,
                        telegraphDamageFlags=0x4040, **more)
        a, b = piece(1, 0, 4), piece(2, 6, 8)
        self.assertTrue(damage.follows(a, b))
        self.assertFalse(damage.follows(b, a))
        for other in (piece(2, 6, 4), piece(2, 8, 8), piece(2, 6, 8, xPositionOffset=1), piece(2, 6, 8, rotationDegrees=9),
                      {**b, 'telegraphDamageFlags': 0x4020}, {**b, 'damageShapeEnum': 2}):
            self.assertFalse(damage.follows(a, other), other)
        rows = [{**t, 'segment': True} for t in (a, b)]
        self.assertEqual([sum(damage.inside(t, 0, z, 0) for t in rows) for z in (-0.6, -0.4, 5.4, 5.6, 11.4, 11.6)],
                         [0, 1, 1, 1, 1, 0])
        self.assertEqual([damage.inside(rows[0], x, 3, 0) for x in (1.9, 2.1)], [True, False])

    def test_the_hit_radius_comes_from_the_model_or_the_display(self):
        spells = spell([], [])
        spells.models, spells.displays = {7: {'hitRadius': 2.0}}, {8: {'hitRadius': 1.5, 'scale': 2.0}}
        spells.display_groups = {9: {'entries': [[8, 1], [5, 1]]}}
        spells.creatures = {1: dict(creature2ModelInfoId=7, modelScale=1.5), 2: dict(creature2ModelInfoId=0, creature2DisplayGroupId=9),
                            3: dict(creature2ModelInfoId=0)}
        self.assertEqual([spells.radius(c) for c in (1, 2, 3)], [3.0, 3.0, 1.0])


class Rank(unittest.TestCase):
    """The rows of a spell that run for the caster's rank only (creature_damage.Model.applies)."""

    def test_the_rows_for_one_and_for_groups_exclude_each_other(self):
        def condition(kind, how, wanted):
            return dict(flags=0, prerequisiteTypeId0=kind, prerequisiteComparisonId0=how, objectId0=wanted,
                        **{k + str(i): 0 for i in (1, 2) for k in ('prerequisiteTypeId', 'prerequisiteComparisonId', 'objectId')})
        model = object.__new__(kits.Spells)
        model.prerequisites = {30526: condition(179, 6, 6), 30527: condition(179, 4, 7), 5: condition(1, 4, 30)}

        def ranks(prerequisite):
            return [rank for rank in range(1, 13) if model.applies({'prerequisiteIdCasterApply': prerequisite}, rank)]
        self.assertEqual(ranks(30526), [1, 2, 3, 4, 5, 6])
        self.assertEqual(ranks(30527), [7, 8, 9, 10, 11, 12])
        # No condition, and one the tool does not know.
        self.assertEqual((len(ranks(0)), len(ranks(5))), (12, 12))


def model(spells, effects, telegraphs=()):
    """A bare model with the client rows that a cast's timing needs."""
    out = object.__new__(kits.Spells)
    out.spells = {i: dict(id=i, base_spell_id=i, cast_time=ms) for i, ms in spells.items()}
    out.effects, out.bases, out.phases, out.by_base, out.prerequisites = effects, {}, {}, {}, {}
    out.telegraphs = {i: [{'telegraphDamageId': 1}] for i in telegraphs}
    out.telegraph_damage = {1: circle(1)}
    return out


class Delay(unittest.TestCase):
    """When the rows of a cast land (creature_damage.Model.late)."""

    def test_a_later_row_lands_later_and_takes_who_stood_there_at_the_first(self):
        rows = [effect(delay=d) for d in (200, 240, 600)]
        cast = model({1: 1000}, {1: rows}, telegraphs=[1])
        self.assertEqual([(ms, since) for ms, _, since, _ in cast.executions(1)], [(1200, 1200), (1200, 1200), (1600, 1200)])
        self.assertEqual(cast.warning(1), 1200)

    def test_the_named_spells_land_with_their_first_row(self):
        for spell_id in (75924, 46801, 46802, 86857, 52952, 39998):
            cast = model({spell_id: 0}, {spell_id: [effect(spellId=spell_id, delay=d) for d in (0, 3000)]})
            self.assertEqual([ms for ms, *_ in cast.executions(spell_id)], [0, 0])

    def test_a_follow_up_comes_at_once_and_one_that_repeats_starts_its_ticks_later(self):
        first, hit = effect(kind=0x04), effect(spellId=2)
        proxy = dict(kind=0x1A, delay=3000, dataBits00=2, dataBits01=2, targetFlags=2)
        cast = model({1: 0, 2: 0}, {1: [first, effect(**proxy)], 2: [hit]})
        self.assertEqual([ms for ms, e, _, _ in cast.executions(1) if e is hit], [0])
        cast = model({1: 0, 2: 0}, {1: [first, effect(tickTime=1000, durationTime=2000, **proxy)], 2: [hit]})
        self.assertEqual([ms for ms, e, _, _ in cast.executions(1) if e is hit], [0, 4000, 5000])


class Beginners(unittest.TestCase):
    """What the first 12 s take from a new player in starting gear, up to level 6."""

    def spells(self, abilities, levels=(3, 3), rank=3, swing=0.05):
        """Spell 9 is the swing; each ability takes its share once, at once."""
        takes = {9: swing, **abilities}
        out = object.__new__(kits.Spells)
        out.creatures = {1: dict(creature2DifficultyId=rank, creature2ModelInfoId=1, minLevel=levels[0], maxLevel=levels[1])}
        out.auto_attacks = {1: {'spell4Id': 9}}
        out.spells = {s: dict(base_spell_id=0, cast_time=0) for s in takes}
        out.effects, out.bases, out.cooldowns = {s: [] for s in takes}, {}, {}
        out.new_players = lambda level: [1, 2]
        # The second player is the weaker one, and a higher level hits harder.
        out.cast_hits = lambda cid, level, s, player: [(0, takes[s] * player / 2 * level / levels[0])]
        return out

    def test_swings_alone(self):
        # One at most 1 s in, then every 2.5 s: five within 12 s.
        average, worst = self.spells({}).first_seconds(1, 3, [], 2)
        self.assertAlmostEqual(average, 0.25)
        self.assertAlmostEqual(worst, 0.25)

    def test_an_ability_takes_the_place_of_a_swing_and_a_prime_waits(self):
        average, _ = self.spells({10: 0.3}).first_seconds(1, 3, [10], 2)
        self.assertAlmostEqual(average, 4 * 0.05 + 0.3)
        self.assertLess(self.spells({10: 0.3}, rank=6).first_seconds(1, 3, [10], 2)[0], average)

    def test_the_heaviest_goes_until_it_is_bearable(self):
        self.assertEqual(self.spells({10: 0.3}).too_much_at_first(1, [10]), {})
        self.assertEqual(self.spells({10: 0.61}).too_much_at_first(1, [10]),
                         {10: 'the first 12 s take 81 % of the health at level 3 in starting gear'})
        self.assertEqual(list(self.spells({10: 0.3, 11: 0.7}).too_much_at_first(1, [10, 11])), [11])
        self.assertEqual(list(self.spells({10: 0.65, 11: 0.7}).too_much_at_first(1, [10, 11])), [11, 10])

    def test_only_up_to_level_6(self):
        self.assertEqual(self.spells({10: 0.9}, levels=(7, 9)).too_much_at_first(1, [10]), {})
        # A creature of level 6 to 9 is measured at 6.
        self.assertEqual(self.spells({10: 0.5}, levels=(6, 9)).too_much_at_first(1, [10]), {})
        self.assertEqual(self.spells({10: 0.7}, levels=(6, 9)).too_much_at_first(1, [10]),
                         {10: 'the first 12 s take 90 % of the health at level 6 in starting gear'})


if __name__ == '__main__':
    unittest.main()
