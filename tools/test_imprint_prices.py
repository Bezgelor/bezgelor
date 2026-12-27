#!/usr/bin/env python3
"""
Tests for the imprint prices of the raid armor vendors (tools/vendor_inventory_generator.py `imprint_for` and
`price_in_imprints`). Needs no client data. Run:

    python3 -I tools/test_imprint_prices.py
"""
import copy
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import vendor_inventory_generator as gen  # noqa: E402


def row(power_level, category_id, type_id):
    return {'power_level': power_level, 'category_id': category_id, 'type_id': type_id}


# The imprint of every raid, armor weight and slot, written out: place head 0, shoulder 1, chest 2, legs 3,
# hands 4, feet 5; slots chest, legs, head, shoulder, feet, hands.
BLOCKS = {
    (100, 1): (60399, [60399 + p for p in (2, 3, 0, 1, 5, 4)]),
    (100, 2): (60405, [60405 + p for p in (2, 3, 0, 1, 5, 4)]),
    (100, 3): (60411, [60411 + p for p in (2, 3, 0, 1, 5, 4)]),
    (120, 1): (60417, [60417 + p for p in (2, 3, 0, 1, 5, 4)]),
    (120, 2): (60423, [60423 + p for p in (2, 3, 0, 1, 5, 4)]),
    (120, 3): (60429, [60429 + p for p in (2, 3, 0, 1, 5, 4)]),
}
SLOT_TYPES = (1, 8, 15)  # light, medium, heavy: chest is the first type id, then legs, head, shoulder, feet, hands


class ImprintFor(unittest.TestCase):
    def test_each_of_the_36_combinations(self):
        for (power_level, category), (_, expected) in BLOCKS.items():
            first_type = SLOT_TYPES[category - 1]
            for slot in range(6):
                self.assertEqual(gen.imprint_for(row(power_level, category, first_type + slot)), expected[slot],
                                 (power_level, category, slot))

    def test_light_chest_of_the_genetic_archives_is_60401(self):
        self.assertEqual(gen.imprint_for(row(100, 1, 1)), 60401)

    def test_other_levels_categories_and_types_give_none(self):
        self.assertIsNone(gen.imprint_for(row(50, 1, 1)))
        self.assertIsNone(gen.imprint_for(row(150, 1, 1)))
        self.assertIsNone(gen.imprint_for(row(100, 0, 1)))
        self.assertIsNone(gen.imprint_for(row(100, 4, 1)))
        self.assertIsNone(gen.imprint_for(row(100, 1, 0)))
        self.assertIsNone(gen.imprint_for(row(100, 1, 7)))
        self.assertIsNone(gen.imprint_for(row(100, 2, 1)))
        self.assertIsNone(gen.imprint_for(row(100, 3, 14)))
        self.assertIsNone(gen.imprint_for(row(100, 1, 16)))
        self.assertIsNone(gen.imprint_for({'power_level': 100, 'category_id': 1}))
        self.assertIsNone(gen.imprint_for({}))


class PriceInImprints(unittest.TestCase):
    def setUp(self):
        self.items_by_id = {
            69808: row(100, 1, 1),  # light chest, 100: 60401
            69766: row(120, 3, 15),  # heavy chest, 120: 60431
            10: row(50, 1, 1),  # not a raid piece
        }

    def record(self):
        return {
            'creature_id': 70002,
            'basis': 'Archived Jabbithole vendor page.',
            'items': [
                {'item_id': 60399, 'quantity': -1, 'price_multiplier': 1.0},
                {'item_id': 60418, 'quantity': -1, 'price_multiplier': 1.0},
                {'item_id': 69808, 'quantity': -1, 'price_multiplier': 1.0, 'retail_price_copper': 5},
                {'item_id': 10, 'quantity': -1, 'price_multiplier': 1.0},
                {'item_id': 69766, 'quantity': -1, 'price_multiplier': 1.0},
            ],
        }

    def test_pieces_get_their_imprint_and_the_imprints_leave(self):
        out = gen.price_in_imprints(self.record(), self.items_by_id)
        self.assertEqual([e['item_id'] for e in out['items']], [69808, 10, 69766])
        self.assertEqual(out['items'][0]['retail_costs'], [{'item': 60401, 'amount': 1}])
        self.assertNotIn('retail_costs', out['items'][1])
        self.assertEqual(out['items'][2]['retail_costs'], [{'item': 60431, 'amount': 1}])
        self.assertEqual(out['basis'].count('Each piece costs one imprint of its slot, armor weight and raid, as the '
                                            'page shows. The page also lists the 36 imprints; they are left off here '
                                            '(designed).'), 1)

    def test_twice_changes_nothing(self):
        once = gen.price_in_imprints(self.record(), self.items_by_id)
        twice = gen.price_in_imprints(copy.deepcopy(once), self.items_by_id)
        self.assertEqual(once, twice)

    def test_an_imprint_sold_for_glory_keeps_its_glory_price(self):
        saved = gen.IMPRINT_GLORY
        try:
            gen.IMPRINT_GLORY = {60418: 250}
            out = gen.price_in_imprints(self.record(), self.items_by_id)
            self.assertEqual([e['item_id'] for e in out['items']], [60418, 69808, 10, 69766])
            self.assertEqual(out['items'][0]['retail_costs'], [{'currency': 7, 'amount': 250}])
            again = gen.price_in_imprints(copy.deepcopy(out), self.items_by_id)
            self.assertEqual(out, again)
        finally:
            gen.IMPRINT_GLORY = saved

    def test_other_vendors_pass_unchanged(self):
        rec = self.record()
        rec['creature_id'] = 12345
        self.assertEqual(gen.price_in_imprints(rec, self.items_by_id), rec)


if __name__ == '__main__':
    unittest.main()
