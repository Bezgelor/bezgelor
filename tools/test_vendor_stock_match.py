#!/usr/bin/env python3
"""
Tests for how a vendor of ours gets a list from Jabbithole's database (tools/ground_truth/jabbithole_dump_vendors.py
`pick`) and how the generator writes it (tools/vendor_inventory_generator.py). Needs no dump and no client data.
Run:

    python3 -I tools/test_vendor_stock_match.py
"""
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE / 'ground_truth'))
import jabbithole_dump_vendors as dump  # noqa: E402
import vendor_inventory_generator as gen  # noqa: E402


def vendor(jid, world):
    return {'id': str(jid), 'worldid': str(world), 'slug': 'v-%d' % jid}


def rows(*item_ids):
    return [{'id': str(n), 'game_id_item': str(i)} for n, i in enumerate(item_ids, 1)]


# The three Tech-Totems every Jabbithole "Settler Tech-Totem Vendor" sold.
TOTEMS = (14724, 14726, 14727)


class Pick(unittest.TestCase):
    def test_the_one_vendor_of_the_name_in_its_spawn_world(self):
        cands = [vendor(1, 22), vendor(2, 51)]
        stock = {'1': rows(1), '2': rows(2)}
        self.assertEqual(dump.pick(cands, {51}, 2, stock), (cands[1], 'world'))

    def test_a_unique_name_with_no_spawn_takes_the_one_vendor(self):
        cands = [vendor(7, 22)]
        self.assertEqual(dump.pick(cands, set(), 1, {'7': rows(5)}), (cands[0], 'name'))

    def test_a_settler_vendor_takes_the_list_all_vendors_of_its_name_sold(self):
        # Put up beside a depot by the server: no captured spawn, and six vendors of ours share the name,
        # so neither the world nor the name picks one; all ten Jabbithole vendors sold the same three items.
        cands = [vendor(jid, 1061) for jid in (26556, 1490, 5474, 8379)]
        stock = {c['id']: rows(*TOTEMS) for c in cands}
        stock['5474'] = rows(14727, 14724, 14726)  # the same items in another order
        picked, match = dump.pick(cands, set(), 6, stock)
        self.assertEqual(match, 'stock')
        self.assertEqual(picked['id'], '1490', 'the lowest Jabbithole id')

    def test_vendors_of_one_name_with_different_lists_give_none(self):
        # "Armor Vendbot": 12, 12 and 19 items, so which one is ours cannot be told.
        cands = [vendor(1, 22), vendor(2, 51)]
        stock = {'1': rows(1, 2), '2': rows(1, 2, 3)}
        self.assertIsNone(dump.pick(cands, set(), 2, stock))

    def test_no_vendor_of_the_name_gives_none(self):
        self.assertIsNone(dump.pick([], set(), 1, {}))

    def test_a_world_match_wins_over_the_stock_rule(self):
        cands = [vendor(1, 22), vendor(2, 51)]
        stock = {'1': rows(*TOTEMS), '2': rows(*TOTEMS)}
        self.assertEqual(dump.pick(cands, {22}, 3, stock), (cands[0], 'world'))


class Generator(unittest.TestCase):
    def rec(self, match, vendors=10):
        return {'name': 'Settler Tech-Totem Vendor', 'jabbithole_id': 1490, 'jabbithole_slug': 'settler-totem-1490',
                'world': 1061, 'match': match, 'vendors': vendors, 'items': [[i, 20] for i in TOTEMS]}

    def from_dump(self, rec):
        out, _ = gen.database_from_dump([{'creature_id': 25931}], {'25931': rec}, {i: {'id': i} for i in TOTEMS})
        return out[25931]

    def test_a_stock_match_is_derived_and_its_basis_says_so(self):
        items_by_id = {i: {'id': i} for i in TOTEMS}
        out, dropped = gen.database_from_dump([{'creature_id': 25931}], {'25931': self.rec('stock')}, items_by_id)
        provenance, basis, items = out[25931]
        self.assertEqual(dropped, 0)
        self.assertEqual(provenance, 'derived')
        self.assertTrue(basis.startswith(gen.DATABASE_BASIS))
        self.assertIn('matched by stock', basis)
        self.assertIn('10 vendors', basis)
        self.assertNotIn('http', basis)
        self.assertEqual([i['item_id'] for i in items], list(TOTEMS))
        self.assertEqual({i['retail_price_copper'] for i in items}, {20})

    def test_a_list_that_rests_on_one_vendor_of_the_name_is_a_guess(self):
        provenance, basis, items = self.from_dump(self.rec('stock', vendors=1))
        self.assertEqual(provenance, 'guess')
        self.assertTrue(basis.startswith(gen.DATABASE_BASIS))
        self.assertIn('one vendor of the same name', basis)
        self.assertIn('creature 1490, world 1061', basis)
        self.assertNotIn('http', basis)
        self.assertEqual([i['item_id'] for i in items], list(TOTEMS), 'the label changes, not the list')
        # No client text: neither the name nor the slug, which spells it.
        self.assertNotIn('Tech-Totem', basis)
        self.assertNotIn('settler', basis)

    def test_two_vendors_of_the_name_that_agree_are_derived(self):
        provenance, basis, _ = self.from_dump(self.rec('stock', vendors=2))
        self.assertEqual(provenance, 'derived')
        self.assertNotIn('one vendor of the same name', basis)

    def test_one_vendor_picked_by_its_world_or_unique_name_stays_reference(self):
        for match in ('world', 'name'):
            self.assertEqual(self.from_dump(self.rec(match, vendors=1))[0], 'reference', match)

    def test_a_world_match_stays_reference(self):
        out, _ = gen.database_from_dump([{'creature_id': 1}], {'1': self.rec('world')}, {i: {} for i in TOTEMS})
        self.assertEqual(out[1][0], 'reference')
        self.assertIn('matched by world', out[1][1])

    def test_a_committed_guess_is_kept_only_when_it_came_from_the_database(self):
        one = self.from_dump(self.rec('stock', vendors=1))
        doc = {'vendor_stock': [
            {'creature_id': 25931, 'provenance': one[0], 'basis': one[1], 'items': one[2]},
            {'creature_id': 7, 'provenance': 'guess', 'basis': gen.guess_basis(), 'items': [{'item_id': 1}]},
        ]}
        self.assertEqual(gen.database_from_stock(doc), {25931: one})

    def test_a_committed_derived_database_record_is_kept_without_the_dump(self):
        doc = {'vendor_stock': [
            {'creature_id': 25931, 'provenance': 'derived', 'basis': gen.DATABASE_BASIS + ' ... matched by stock',
             'items': [{'item_id': 14724}]},
            {'creature_id': 38259, 'provenance': 'reference', 'basis': gen.DATABASE_BASIS + ' ... matched by world',
             'items': []},
            {'creature_id': 312, 'provenance': 'reference', 'basis': 'Archived Jabbithole vendor page', 'items': []},
            {'creature_id': 999, 'provenance': 'derived', 'basis': 'The stock of X from the NexusForever world',
             'items': []},
        ]}
        kept = gen.database_from_stock(doc)
        self.assertEqual(sorted(kept), [25931, 38259])
        self.assertEqual(kept[25931][0], 'derived')
        self.assertEqual(kept[38259][0], 'reference')


class RecordedLists(unittest.TestCase):
    # 14881 is one of the added goods; 48108 and 48214 are not; 12044 is on the list of the type.
    recorded = ('reference', gen.DATABASE_BASIS + ' ... matched by world',
                [dict(gen.plain_entry(i), retail_price_copper=5) for i in (48108, 14881, 48214, 12044)])
    own = [gen.plain_entry(12044)]

    def test_the_added_goods_join_the_list_of_the_type(self):
        provenance, basis, items, record = gen.keep_recorded_list(self.recorded, self.own)
        self.assertEqual([e['item_id'] for e in items], [12044, 14881])
        self.assertEqual(provenance, 'guess', 'a list the rules chose in part')
        self.assertTrue(basis.startswith(gen.GUESS_BASIS))
        self.assertIn('Added: 1 of the 4 goods ', basis)
        self.assertIn('The recorded list stays in the file for later.', basis)
        self.assertEqual((record['provenance'], record['basis'], record['items']), self.recorded)

    def test_the_recorded_list_is_read_back_whole(self):
        provenance, basis, items, record = gen.keep_recorded_list(self.recorded, self.own)
        doc = {'vendor_stock': [{'creature_id': 56787, 'provenance': provenance, 'basis': basis, 'items': items,
                                 'recorded': record}]}
        self.assertEqual(gen.database_from_stock(doc), {56787: self.recorded})

    def test_the_committed_stock_has_the_added_goods_of_each_recorded_list(self):
        records = [r for r in gen.load_json(gen.STOCK_FILE)['vendor_stock'] if 'recorded' in r]
        self.assertTrue(records)
        self.assertEqual({r['vendor_type'] for r in records}, set(gen.REPUTATION_TYPES))
        for r in records:
            offered = [e['item_id'] for e in r['items']]
            recorded = [e['item_id'] for e in r['recorded']['items']]
            own = [i for i in offered if i not in gen.ADDED_GOODS]
            self.assertTrue(own, 'creature %d keeps the list of its type' % r['creature_id'])
            self.assertEqual(set(recorded) - set(offered), set(recorded) - gen.ADDED_GOODS - set(own), r['creature_id'])
            self.assertLessEqual(set(offered) - set(own), set(recorded), r['creature_id'])


if __name__ == '__main__':
    unittest.main()
