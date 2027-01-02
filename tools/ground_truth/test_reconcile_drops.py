#!/usr/bin/env python3
"""What a kill can give here, and what a recorded drop is today, in the comparison with the archived drop lists.

    python3 -I tools/ground_truth/test_reconcile_drops.py
"""
import os
import sys
import types
import unittest

from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import reconcile  # noqa: E402

RETIRED = reconcile.RETIRED
TABLES = {
    'quest_objectives.json': {'questobjective': [
        {'ID': 1, 'type': 4, 'data': 900, 'targetGroupIdRewardPane': 70},
        {'ID': 2, 'type': 2, 'data': 901, 'targetGroupIdRewardPane': 70}]},
    'TargetGroup.json': {'targetgroup': [{'ID': 70, 'type': 10, 'data0': 71}, {'ID': 71, 'type': 1, 'data0': 10}]},
    'designed_collect_drops.json': {'drops': [{'item_id': 902, 'creature_id': 11}]},
    'quest_starter_drops.json': {'drops': [{'item_id': 903, 'creature_id': 11}]},
    'designed_item_drops.json': {'drops': [{'item_id': 904, 'creature_ids': [10, 12]}]},
}
LOOT = {
    'families': {'models': {'5': 'boar', '6': 'humanoid', '7': 'bare'},
                 'families': {'boar': {'body': 'beast', 'junk': [{'id': 100}]}, 'bare': {'body': 'beast', 'junk': []}},
                 'generic_junk': {'beast': [{'id': 101}], 'humanoid': [{'id': 102}]}},
    'materials': {'body_materials': {'beast': ['leather'], 'humanoid': ['cloth']},
                  'tiers': {'leather': [{'id': 200}], 'cloth': [{'id': 201}]},
                  'family_meat': {'boar': [{'id': 202}]}, 'signs': [{'id': 300}]},
}


def context(creatures=None, items=None, own=None, settler=None):
    ours = types.SimpleNamespace(creatures=creatures or {}, items=items or {}, creature_name=str)
    return types.SimpleNamespace(ours=ours, _loot=LOOT, _gear_ids={400}, _signs={300}, _own=own or {},
                                 _settler=settler or {}, _successor={1: 2, 3: 4})


def page(**recorded):
    return {'drops': {'source': 'page'}, 'recorded': {int(k[1:]): v for k, v in recorded.items()}}


def rows(rec):
    return [{'item_id': i, 'recorded': n} for i, n in rec['recorded'].items()]


class Pool(unittest.TestCase):
    def pool(self, creature, **drops):
        return reconcile.our_pool(context({10: creature}, **drops), 10)

    def test_junk_materials_meat_and_a_sign(self):
        self.assertEqual(self.pool({'model_info_id': 5, 'difficulty_id': 3}), ({100, 200, 202, 300}, 'boar'))

    def test_a_family_without_junk_drops_its_body_s(self):
        self.assertEqual(self.pool({'model_info_id': 7, 'difficulty_id': 3})[0], {101, 200, 300})

    def test_a_humanoid_drops_cloth(self):
        self.assertEqual(self.pool({'model_info_id': 6, 'difficulty_id': 3})[0], {102, 201, 300})

    def test_a_ranked_creature_without_a_model_is_a_humanoid(self):
        self.assertEqual(self.pool({'model_info_id': 0, 'difficulty_id': 3}), ({102, 201, 300}, 'humanoid'))
        self.assertEqual(self.pool({'model_info_id': 0, 'difficulty_id': 0}), (set(), None))

    def test_its_quest_items_need_no_family(self):
        self.assertEqual(self.pool({'model_info_id': 0, 'difficulty_id': 0}, own={10: {900}}), ({900}, None))

    def test_a_settler_resource_needs_a_family_and_a_tier(self):
        settler = {10: {905}}
        self.assertEqual(self.pool({'model_info_id': 5, 'difficulty_id': 3}, settler=settler)[0], {100, 200, 202, 300, 905})
        self.assertEqual(self.pool({'model_info_id': 5, 'difficulty_id': 0}, settler=settler), (set(), 'boar'))
        self.assertEqual(self.pool({'model_info_id': 9, 'difficulty_id': 3}, settler=settler), (set(), None))

    def test_own_drops(self):
        with mock.patch.object(reconcile.g, 'jload', TABLES.__getitem__):
            own = reconcile.own_drops()
        self.assertEqual(dict(own), {10: {900, 904}, 11: {902, 903}, 12: {904}})
        self.assertEqual(dict(reconcile.settler_drops({'905': {'sources': [10, 12]}})), {10: {905}, 12: {905}})


@mock.patch.object(reconcile, 'drop_rows', rows)
class Recorded(unittest.TestCase):
    ITEMS = {1: {'flags': RETIRED}, 3: {'flags': RETIRED}, 4: {'flags': RETIRED}, 5: {'flags': RETIRED}, 6: {'flags': 1}}

    def test_a_retired_material_counts_as_its_successor_and_other_retired_items_not_at_all(self):
        live, retired = reconcile.live_drops(context(items=self.ITEMS), page(i1=5, i2=7, i3=1, i5=1, i6=2))
        self.assertEqual((dict(live), retired), ({2: 12, 6: 2}, [3, 5]))

    def status(self, **recorded):
        ctx = context({10: {'model_info_id': 5, 'difficulty_id': 3}}, items=self.ITEMS)
        ctx.sc, ctx.fd = [10], {'10': page(**recorded)}
        return reconcile.reconcile_drops(ctx)[0]

    def test_a_page_is_judged_by_its_live_items(self):
        row = self.status(i100=3, i400=1, i5=9)
        self.assertEqual((row['status'], row['retired'], row['share_in_pool']), ('confirmed', 1, 0.75))
        self.assertEqual(self.status(i100=3, i999=1)['status'], 'contradicted')

    def test_a_page_of_retired_items_only_says_nothing(self):
        self.assertEqual(self.status(i5=9)['status'], 'no source')


if __name__ == '__main__':
    unittest.main()
