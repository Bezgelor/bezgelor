#!/usr/bin/env python3
"""
Tests for decor_sources.py (how each housing decor can be had) and decor_plan.py (the two data files). Run:

    python3 -I tools/housing/test_decor_sources.py

The classes that read the extracted client tables are skipped without them, and the one that rebuilds the data files is
skipped without the database dumps (see the header of decor_plan.py).
"""
import collections
import contextlib
import io
import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import decor_plan as plan  # noqa: E402
import decor_sources as ds  # noqa: E402

FINDS = json.loads(plan.FINDS.read_text(encoding='utf8'))
VENDORS = json.loads(plan.VENDORS.read_text(encoding='utf8'))
TABLES = (ds.EXTRACTED / 'HousingDecorInfo.json').exists()
DUMPS = TABLES and all((plan.DATACUBE / (n + '.json.gz')).exists() for n in ('items', 'creatures', 'challenges'))


class Stub:
    """The tables of a made-up client: five decor, one item each but the last."""

    def __init__(self):
        text = {1: 'Chair', 2: 'PRP_Chair', 3: 'Lamp', 4: 'Party Hat', 5: 'Table', 6: ''}
        self.names = text
        row = {'flags': ds.HIDDEN, 'prerequisiteIdUnlock': 0}
        self.decor = {n: dict(row, localizedTextIdName=n) for n in text}
        self.decor[5]['flags'] = 0
        self.items_of = collections.defaultdict(list, {1: [10], 2: [20], 3: [30], 4: [73707], 5: [50], 6: [60]})
        self.items = {i: {'flags': 0, 'tooltip_text_id': 0} for items in self.items_of.values() for i in items}
        self.items[30]['flags'] = ds.RETIRED

    def text(self, text_id):
        return self.names.get(text_id, '')

    def decor_name(self, decor):
        return self.names[decor]

    live = ds.Data.live
    live_items = ds.Data.live_items


class Rules(unittest.TestCase):
    def test_why_a_decor_is_withheld(self):
        stub = Stub()
        self.assertEqual({d: ds.withheld(stub, d) for d in stub.decor}, {
            1: None, 2: 'a placeholder or a test row', 3: 'hidden and only retired items',
            4: 'the decor of a party or a holiday the server does not hold', 5: None, 6: 'no name'})

    def test_a_decor_that_never_was_an_item(self):
        stub = Stub()
        stub.items_of[1] = []
        self.assertEqual(ds.withheld(stub, 1), 'hidden and never made an item')

    def test_the_house_vendors_rows_that_never_unlock(self):
        stub = Stub()
        stub.decor[5]['prerequisiteIdUnlock'] = ds.NEVER
        self.assertIsNone(ds.withheld(stub, 5))
        stub.items_of[5] = []
        self.assertEqual(ds.withheld(stub, 5), 'never unlocked')

    def test_the_check(self):
        good = collections.Counter({'had': ds.COUNTS['had'] - 24, 'waiting': 24, 'withheld': ds.COUNTS['withheld']})
        self.assertEqual(ds.problems(good), [])
        # An expedition that starts to give its bag changes nothing.
        self.assertEqual(ds.problems(good + collections.Counter(had=24) - collections.Counter(waiting=24)), [])
        self.assertEqual(len(ds.problems(good + collections.Counter(had=1))), 1)
        self.assertEqual(len(ds.problems(good + collections.Counter(unknown=1) - collections.Counter(had=1))), 2)


class Files(unittest.TestCase):
    """The committed data, without the client."""

    def test_every_entry_says_how_sure_it_is(self):
        entries = [FINDS['world'], FINDS['home_challenges'], FINDS['matches'], *FINDS['bosses'], *FINDS['events'],
                   *FINDS['challenges'], *FINDS['chests'], *VENDORS['vendors'], *VENDORS['prices'],
                   FINDS['kits']['world'], FINDS['kits']['matches'], *FINDS['kits']['creatures']]
        self.assertEqual({e['provenance'] for e in entries}, {'reference', 'derived', 'guess'})
        self.assertTrue(all(len(e['basis']) > 20 for e in entries))

    def test_ratios_are_proportions(self):
        for entry in [FINDS['world'], *FINDS['bosses'], *FINDS['events'], FINDS['kits']['world'], *FINDS['kits']['creatures']]:
            self.assertTrue(0 < entry['ratio'] <= 1, entry['basis'])

    def test_a_good_has_one_price_of_ours(self):
        priced = [i for p in VENDORS['prices'] for i in p['item_ids']]
        self.assertEqual(len(priced), len(set(priced)))
        self.assertTrue(set(priced) <= {g['item_id'] for v in VENDORS['vendors'] for g in v['goods']})

    def test_only_a_holidays_vendor_sells_a_holidays_decor(self):
        for vendor in VENDORS['vendors']:
            for good in vendor['goods']:
                self.assertEqual(ds.block_of(good['item_id'], ds.HOLIDAYS), vendor.get('event'), good)
                self.assertIsNone(ds.block_of(good['item_id'], ds.PARTIES), good)


@unittest.skipUnless(TABLES, 'the extracted client tables are absent')
class Count(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.data = ds.Data()
        cls.result = ds.audit(cls.data)

    def test_each_decor_has_a_source_or_a_reason(self):
        self.assertEqual(len(self.result), len(self.data.decor))
        self.assertEqual(ds.problems(ds.counts(self.result)[0]), [])
        for decor, r in self.result.items():
            self.assertNotEqual(bool(r['sources']), bool(r['reason']), decor)

    def test_what_we_hand_out_is_live_decor_that_is_not_withheld(self):
        goods = {g['item_id'] for v in VENDORS['vendors'] for g in v['goods']}
        finds = {i for e in [FINDS['world'], FINDS['matches'], *FINDS['bosses'], *FINDS['events'], *FINDS['chests']]
                 for i, _n in e['items']}
        finds |= {i for c in FINDS['challenges'] for i in c['items']} | set(FINDS['home_challenges']['items'])
        for item in goods | finds:
            self.assertTrue(self.data.live(item), item)
            decor = self.data.decor_of.get(item)
            if decor:
                self.assertIsNone(ds.withheld(self.data, decor), item)

    def test_nobody_sells_a_waiting_bags_decor(self):
        goods = {self.data.decor_of.get(g['item_id']) for v in VENDORS['vendors'] for g in v['goods']}
        self.assertEqual([d for d, r in self.result.items() if r['group'] == 'waiting' and d in goods], [])


@unittest.skipUnless(DUMPS, 'the database dumps are absent')
class Generator(unittest.TestCase):
    def test_the_files_are_current(self):
        out, argv = io.StringIO(), sys.argv
        sys.argv = ['decor_plan.py', '--check']
        try:
            with contextlib.redirect_stdout(out):
                self.assertEqual(plan.main(), 0, out.getvalue())
        finally:
            sys.argv = argv


if __name__ == '__main__':
    unittest.main()
