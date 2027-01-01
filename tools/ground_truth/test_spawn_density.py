#!/usr/bin/env python3
"""Tests for spawn_density.py, on made-up steps and places. Run:

    python3 -I tools/ground_truth/test_spawn_density.py
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spawn_density as sd  # noqa: E402


def step(**over):
    return dict(dict(quest=1, objective=1, kind='kill', source='captured', count=5, supply=3.0, spacing=10.0, pack=1,
                     captured=15, designed=0, units=[1], world=51), **over)


class StepUnits(unittest.TestCase):
    groups = {7: dict(ID=7, type=1, data0=101, data1=102), 8: dict(ID=8, type=11, data0=7, data1=9),
              9: dict(ID=9, type=9, data0=103), 10: dict(ID=10, type=10, data0=10, data1=7), 11: dict(ID=11, type=3, data0=101)}
    creatures = {101, 102, 103}

    def units(self, **o):
        return sd.step_units(dict(dict(ID=1, count=5), **o), self.groups, self.creatures)

    def test_a_kill_step_names_its_creature_or_a_group(self):
        self.assertEqual(self.units(type=2, data=101), ('kill', [101]))
        self.assertEqual(self.units(type=8, data=7), ('kill', [101, 102]))
        self.assertEqual(self.units(type=5, data=0, targetGroupIdRewardPane=7), ('use', [101, 102]))

    def test_nested_groups_are_read_and_a_group_that_holds_itself_ends(self):
        self.assertEqual(self.units(type=16, data=8), ('kill', [101, 102, 103]))
        self.assertEqual(self.units(type=16, data=10), ('kill', [101, 102]))

    def test_a_group_of_another_kind_names_no_creature(self):
        self.assertEqual(self.units(type=8, data=11), ('kill', []))

    def test_a_step_for_one_unit_a_checklist_and_a_communitys_step_are_not_read(self):
        self.assertEqual(self.units(type=2, data=101, count=1), (None, []))
        self.assertEqual(self.units(type=14, data=7), (None, []))
        self.assertEqual(self.units(type=2, data=101, count=1000), (None, []))


class Measures(unittest.TestCase):
    row = [(0.0, 0.0, 0.0), (10.0, 0.0, 0.0), (20.0, 0.0, 0.0), (100.0, 0.0, 0.0)]

    def test_spacing_is_the_median_distance_to_the_nearest_other_unit(self):
        self.assertEqual(sd.spacing(self.row), 10.0)
        self.assertIsNone(sd.spacing(self.row[:1]))

    def test_a_pack_is_a_chain_of_near_units(self):
        self.assertEqual(sd.packs(self.row), [3, 1])
        self.assertEqual(sd.packs(self.row, reach=5.0), [1, 1, 1, 1])

    def test_a_step_is_measured_in_the_world_where_most_of_its_units_stand(self):
        captured = {1: [(51, p) for p in self.row], 2: [(22, self.row[0])]}
        m = sd.measure([1, 2], 2, captured, {2: [(22, self.row[1])]})
        self.assertEqual((m['world'], m['captured'], m['designed'], m['supply'], m['source']), (51, 4, 0, 2.0, 'captured'))

    def test_who_placed_the_units_names_the_source(self):
        place = [(51, self.row[0])]
        self.assertEqual(sd.measure([1], 2, {}, {1: place})['source'], 'designed')
        self.assertEqual(sd.measure([1], 2, {1: place}, {1: [(51, self.row[1])]})['source'], 'mixed')
        self.assertIsNone(sd.measure([1], 2, {}, {}))


class Range(unittest.TestCase):
    steps = [step(supply=float(n), spacing=float(n + 4)) for n in range(1, 21)]

    def test_only_captured_steps_make_the_range(self):
        limits = sd.ranges(self.steps + [step(source='designed', supply=0.1), step(source='mixed', supply=90.0)])
        self.assertEqual(limits['kill', 'supply'], (2.0, 10.5, 20.0))
        self.assertNotIn(('use', 'supply'), limits)

    def test_a_low_supply_and_a_spacing_on_either_side_are_told(self):
        limits = sd.ranges(self.steps)
        self.assertEqual(sd.outside(step(supply=1.0), limits), [('supply', 'below')])
        self.assertEqual(sd.outside(step(spacing=1.0), limits), [('spacing', 'below')])
        self.assertEqual(sd.outside(step(spacing=90.0), limits), [('spacing', 'above')])

    def test_more_units_than_the_captures_have_is_no_finding(self):
        self.assertEqual(sd.outside(step(supply=90.0), sd.ranges(self.steps)), [])

    def test_a_kind_without_captures_has_no_range(self):
        self.assertEqual(sd.outside(step(kind='use', supply=0.1), sd.ranges(self.steps)), [])


class Page(unittest.TestCase):
    def test_a_designed_step_outside_the_range_is_a_row(self):
        text = sd.page(Range.steps + [step(quest=77, objective=88, source='designed', supply=0.5, captured=0, designed=3)])
        self.assertIn('| 77 | 88 | kill | 5 | 0 | 3 | 0.5 | 10.0 | supply below |', text)
        self.assertIn('Steps with fewer units than they ask for: 1.', text)

    def test_a_step_two_quests_share_is_told_once(self):
        objectives = {5: dict(ID=5, type=2, data=101, count=2)}
        quests = [dict(ID=2, objective0=5), dict(ID=1, objective0=5)]
        steps = sd.quest_steps(quests, objectives, {}, {101}, {101: [(51, (0.0, 0.0, 0.0))]}, {})
        self.assertEqual([s['quest'] for s in steps], [1])


if __name__ == '__main__':
    unittest.main()
