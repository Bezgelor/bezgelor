#!/usr/bin/env python3
"""Tests for what a captured creature gets of its page (creature_abilities.py `from_pages`), on made-up creatures. Run:

    python3 -I tools/ground_truth/test_creature_abilities.py
"""
import os
import sys
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import creature_abilities as lists  # noqa: E402
import creature_ability_kits as kits  # noqa: E402

YETI, GIRROK = 1, 2
OWN, OTHER, FAR = 100, 101, 102  # creatures: the one asked about, a recorded one like it, one of another race
SPELLS = {10: 'Yeti (Base - Tank) - Ice Breath - CAE', 11: 'Yeti (Base - Tank) - Boom Slap - CAE',
          12: 'Yeti (Base - Tank) - Roar - PBAE', 13: 'Yeti (Boss) - Avalanche - CAE',
          14: 'Yeti (Frost) - Hail - CAE', 15: 'Girrok (Rockpaw) - Rampage - Complex',
          16: 'Yeti (Base - Tank) - Last Gasp - Death', 17: 'Yeti (Base - Tank) - Ice Breath - CAE'}


class Spells:
    """What `from_pages` asks of the client tables; every spell is fine but for what a test says."""
    hidden, silent, unbearable, held_, hasty, cc = (), (), (), (), (), {}

    def __init__(self, *_):
        self.telegraphs = {s: [{'telegraphDamageId': s}] for s in SPELLS}
        self.telegraph_damage = {s: {'telegraphDamageFlags': 0x40 if s in self.hidden else 0} for s in SPELLS}

    def warning(self, s):
        return 1000

    def unwarned(self, s):
        return s in self.silent

    def bearable(self, s):
        return s not in self.unbearable

    def held(self, cid, s):
        return 'one hit takes too much' if s in self.held_ else None

    def beside(self, cid, s, others):
        return None

    def own_levels(self, cid):
        return [3]

    def cast(self, cid, level, s):
        return {'cc': self.cc.get(s, 0)}

    def too_much_at_first(self, cid, abilities, first_use):
        assert first_use == kits.ALONE_FIRST_USE_MS
        return {s: 'the first 12 s' for s in abilities if s in self.hasty}


def page(own, listed, other=(10,), far=(15,), **stub):
    """The record of OWN, captured with `own`, after its page's `listed`; OTHER and FAR are captured with theirs."""
    def rec(ids, **more):
        return dict(abilities=list(ids), source='both', provenance='reference', basis='Seen cast.', **more)

    creatures = {str(OWN): rec(own, jabbithole_only=sorted(listed)), str(OTHER): rec(other), str(FAR): rec(far)}
    rows = [dict(ID=i, unitRaceId=race, itemIdDisplayItemRight=0, creature2DifficultyId=3, description='')
            for i, race in ((OWN, YETI), (OTHER, YETI), (FAR, GIRROK))]
    spells = {i: dict(id=i, description='[TELEGRAPH](ct)(tut) ' + d, base_spell_id=10 if i == 17 else i,
                      tier_index=2 if i == 17 else 1) for i, d in SPELLS.items()}
    effects = {i: [{'effectType': 8}] for i in SPELLS}
    with mock.patch.multiple(kits, Spells=type('Stub', (Spells,), stub), group_boss=lambda row: False,
                             load_table=lambda db, name: rows if name == 'Creature2' else [],
                             open_world_creatures=lambda db: {OWN, OTHER, FAR}, scripted_creatures=set,
                             spawned_units=lambda rows: [], neighbours=lambda *_: {}):
        out = lists.from_pages(creatures, spells, effects, '', '')
    return creatures[str(OWN)], out.get(OWN, {})


class FromPages(unittest.TestCase):
    def test_a_spell_recorded_of_one_like_it(self):
        rec, _ = page([12], [10])
        self.assertEqual((rec['abilities'], rec['from_page'], rec['provenance']), ([10, 12], [10], 'derived'))
        self.assertIn('10: not in the recordings of it', rec['basis'])
        self.assertIn(str(OTHER), rec['basis'])
        self.assertNotIn('jabbithole_only', rec)
        self.assertEqual(lists.recorded(rec), [12])

    def test_a_spell_of_a_kit_recorded_of_one_like_it(self):
        self.assertEqual(page([12], [11])[0]['from_page'], [11])
        rec, out = page([12], [14])
        self.assertNotIn('from_page', rec)
        self.assertEqual((rec['jabbithole_only'], list(out)), ([14], [14]))

    def test_the_basis_never_names_the_creature_itself(self):
        # The first recorded one of the kit is the creature itself (11 is of the kit of 12).
        rec, _ = page([12], [11])
        self.assertIn('others of its race and weapon cast it or spells of its kit (%d)' % OTHER, rec['basis'])
        # Nobody else like it has the kit.
        rec, _ = page([12], [11], other=(15,))
        self.assertEqual(rec['from_page'], [11])
        self.assertIn('recordings show it cast other spells of the same kit', rec['basis'])
        self.assertNotIn('others of its race', rec['basis'])

    def test_nothing_of_a_page_that_mixes_bodies(self):
        rec, out = page([12], [10, 15])
        self.assertNotIn('from_page', rec)
        self.assertEqual(out[10], 'its page mixes creatures: Girrok')

    def test_two_at_most_and_those_recorded_first(self):
        rec, out = page([13], [10, 11, 12], other=(10, 12))
        self.assertEqual((rec['from_page'], list(out)), ([10, 12], [11]))

    def test_one_tier(self):
        self.assertEqual(page([12], [10, 17], other=(10, 17))[0]['from_page'], [10])
        self.assertNotIn('from_page', page([10], [17], other=(17,))[0])

    def test_what_is_left_out(self):
        for stub in ('hidden', 'silent', 'unbearable', 'held_', 'hasty'):
            rec, _ = page([12], [10], **{stub: (10,)})
            self.assertEqual((rec['abilities'], rec.get('from_page')), ([12], None), stub)
        self.assertNotIn('from_page', page([12], [16])[0])

    def test_control_together(self):
        self.assertEqual(page([12], [10, 11], cc={12: 1000, 10: 2000, 11: 2500})[0]['from_page'], [10])
        # What the recordings show stays, whatever it does.
        self.assertEqual(page([12], [10], cc={12: 5000})[0]['abilities'], [10, 12])


if __name__ == '__main__':
    unittest.main()
