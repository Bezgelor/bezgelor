#!/usr/bin/env python3
"""
Tests for plug_sources.py (how each plug of a home and each remodel option can be had). Run:

    python3 -I tools/housing/test_plug_sources.py

The class that reads the extracted client tables is skipped without them.
"""
import collections
import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import decor_plan as plan  # noqa: E402
import decor_sources as ds  # noqa: E402
import plug_sources as ps  # noqa: E402

FINDS = json.loads(plan.FINDS.read_text(encoding='utf8'))
VENDORS = json.loads(plan.VENDORS.read_text(encoding='utf8'))
TABLES = (ds.EXTRACTED / 'HousingPlugItem.json').exists()

KIT, UNLOCK, GONE = 100, 200, 300       # a FABkit, an unlock item, an item nothing hands out
TRADER, PLUG_OF_TRADER = 900, 3


class Stub(ps.Housing):
    """The tables of a made-up client: four plugs (free, a FABkit, the trader's own, sold by that trader) and options."""

    def __init__(self):
        self.data = self
        self.events = {648}
        self.achievements = {50: ps.CONSUMED, 51: 9}
        self.consumed = collections.defaultdict(list, {50: [UNLOCK], 51: [GONE]})
        self.prices = {0: None, 1: self.price(KIT), 2: self.price(GONE), 3: self.price(KIT + 1)}
        self.prerequisites = {
            10: self.row((ps.ACHIEVEMENT, 1, 50, 1)), 11: self.row((ps.ACHIEVEMENT, 1, 51, 1)),
            12: self.row((ps.LIVE_EVENT, 1, 648, 0)), 13: self.row((ps.LIVE_EVENT, 1, 999, 0)),
            14: self.row((1, ps.LESS, 0, 1)), 15: self.row((ps.FACTION, 1, 0, 166)),
            16: self.row((ps.OTHER, 1, 10, 0)), 17: self.row((ps.IN_BAGS, ps.EQUAL, 0, KIT))}
        self.plugs = {i: self.plug(i, price) for i, price in ((1, 0), (2, 1), (PLUG_OF_TRADER, 1), (4, 3))}
        self.options = {}

    @staticmethod
    def price(item):
        return dict({'item2IdTier0%d' % t: 0 for t in range(5)}, item2IdTier00=item, housingContributionTypeId=2)

    @staticmethod
    def row(condition):
        row = {n + str(k): 0 for n in ('prerequisiteTypeId', 'prerequisiteComparisonId', 'objectId', 'value') for k in range(3)}
        row.update(zip(('prerequisiteTypeId0', 'prerequisiteComparisonId0', 'objectId0', 'value0'), condition))
        return row

    @staticmethod
    def plug(row_id, price, unlock=0):
        return {'ID': row_id, 'flags': 0, 'housingPlotTypeId': 1, 'housingPlugItemIdNextUpgrade': 0,
                'prerequisiteId00': 0, 'prerequisiteId01': 0, 'prerequisiteId02': 0, 'prerequisiteIdUnlock': unlock,
                **{'housingContributionInfoId0%d' % k: price if k == 0 else 0 for k in range(5)}}

    @staticmethod
    def option(row_id, unlock=0, flags=0x40):
        return {'ID': row_id, 'flags': flags, 'prerequisiteIdUnlock': unlock}

    def live(self, item):
        return item != GONE + 1


def audit(stub, works):
    sides, ps.creature_sides = ps.creature_sides, lambda: {7: 'Exile', 8: 'Dominion'}
    vendors, ps.PLUG_VENDORS = ps.PLUG_VENDORS, {TRADER: PLUG_OF_TRADER}
    try:
        return ps.audit(stub, works)
    finally:
        ps.creature_sides, ps.PLUG_VENDORS = sides, vendors


class Rules(unittest.TestCase):
    def test_a_plug_that_asks_for_a_fabkit(self):
        stub = Stub()
        result = audit(stub, {KIT: {'world': ['x']}})
        self.assertEqual([result[('plug', i)]['group'] for i in (1, 2, 4)], ['had', 'had', 'missing'])
        self.assertEqual(result[('plug', 1)]['sources'], ['open'])
        self.assertEqual(result[('plug', 2)]['sources'], ['world'])
        self.assertEqual(result[('plug', 4)]['missing'], [KIT + 1])

    def test_a_trader_on_a_plug_counts_once_that_plug_can_be_had_without_it(self):
        stub = Stub()
        works = {KIT + 1: {'vendor': [TRADER]}}
        self.assertEqual(audit(stub, {**works, KIT: {'vendor': [TRADER]}})[('plug', 4)]['group'], 'missing')
        self.assertEqual(audit(stub, {**works, KIT: {'vendor': [1]}})[('plug', 4)]['group'], 'had')

    def test_what_a_prerequisite_asks_for(self):
        stub = Stub()
        self.assertEqual({i: stub.asks(i) for i in sorted(stub.prerequisites)}, {
            10: [('item', UNLOCK)], 11: [], 12: [('event', 648)], 13: [('event', 999)], 14: [('never', 14)],
            15: [('side', 'Dominion')], 16: [('item', UNLOCK)], 17: [('item', KIT)]})
        self.assertEqual(stub.asks(ds.NEVER), [('never', ds.NEVER)])
        # A plug that asks for its FABkit in the bags too asks for it once.
        plug = stub.plug(5, 1, unlock=17)
        self.assertEqual(stub.needs(plug), ([[KIT]], []))

    def test_an_option_that_an_item_unlocks(self):
        stub = Stub()
        stub.options = {1: stub.option(1), 2: stub.option(2, 10), 3: stub.option(3, 12), 4: stub.option(4, 13),
                        5: stub.option(5, 14), 6: stub.option(6, 0, ps.TEST_ROW), 7: stub.option(7, 0, 0)}
        groups = {i: audit(stub, {})[('option', i)]['group'] for i in stub.options}
        self.assertEqual(groups, {1: 'had', 2: 'missing', 3: 'had', 4: 'withheld', 5: 'withheld', 6: 'withheld', 7: 'withheld'})
        self.assertEqual(audit(stub, {UNLOCK: {'store': [1]}})[('option', 2)]['group'], 'had')

    def test_a_held_back_item_and_a_partys_are_withheld_not_missing(self):
        stub = Stub()
        for item, said in ((85125, 'held back'), (86219, 'a party')):
            stub.consumed[50] = [item]
            stub.options = {2: stub.option(2, 10)}
            r = audit(stub, {})[('option', 2)]
            self.assertEqual(r['group'], 'withheld')
            self.assertIn(said, r['reason'])

    def test_which_faction_can_have_a_plug(self):
        stub = Stub()
        one = lambda works: ps.one_side(audit(stub, works))
        self.assertEqual(one({KIT: {'vendor': [7]}}), {2: 'Exile', PLUG_OF_TRADER: 'Exile'})
        self.assertEqual(one({KIT: {'vendor': [7, 8]}}), {})
        self.assertEqual(one({KIT: {'vendor': [7], 'match': ['x']}}), {})
        stub.plugs[1]['prerequisiteIdUnlock'] = 15
        self.assertEqual(one({}), {1: 'Dominion'})


@unittest.skipUnless(TABLES, 'the extracted client tables are absent')
class Count(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.data = ds.Data()
        cls.housing = ps.Housing(cls.data)
        cls.works = ds.sources(cls.data)[0]

    def test_each_plug_and_option_has_a_source_or_a_reason(self):
        self.assertEqual(ps.problems(ps.audit(self.housing, self.works)), [])

    def test_the_check_names_a_plug_that_loses_its_source(self):
        # The Halon Ring biome's FABkit, sold by one vendor.
        found = ps.problems(ps.audit(self.housing, {i: w for i, w in self.works.items() if i != 90492}))
        self.assertEqual(len(found), 2)
        self.assertIn('[90492]', found[0])

    def test_what_we_give_is_live_and_not_held_back(self):
        given = {g['item_id'] for v in VENDORS['vendors'] for g in v['goods']}
        given |= {i for e in (FINDS['kits']['world'], FINDS['kits']['matches'], *FINDS['kits']['creatures']) for i, _n in e['items']}
        for item in given - set(self.data.decor_of):
            self.assertTrue(self.data.live(item), item)
            self.assertNotIn(item, ps.HELD_BACK)
            self.assertIsNone(ds.block_of(item, ds.PARTIES), item)

    def test_an_elite_fabkit_comes_from_the_boom_box_alone(self):
        for item in (44805, 44806, 44807, 44808):
            self.assertEqual({k: list(v) for k, v in self.works[item].items()}, {'chest': [ds.BOOM_BOX]})


if __name__ == '__main__':
    unittest.main()
