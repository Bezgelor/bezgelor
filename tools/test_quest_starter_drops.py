#!/usr/bin/env python3
"""
Tests for quest_starter_drops.py: the sources it picks and the shape of the generated file
(apps/bezgelor_data/priv/data/quest_starter_drops.json). Run:

    python3 -I tools/test_quest_starter_drops.py
"""
import json
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE / 'ground_truth'))
import quest_starter_drops as gen  # noqa: E402
import build_facts as bf  # noqa: E402
import jabbithole as jh  # noqa: E402
import scope  # noqa: E402

OUT = gen.OUT


def load():
    with open(OUT, encoding='utf8') as f:
        return json.load(f)


class Output(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.doc = load()
        cls.entries = {e['quest_id']: e for e in cls.doc['drops']}
        cls.unplaced = {u['quest_id']: u for u in cls.doc['unplaced']}

    def test_shape(self):
        self.assertIn('_comment', self.doc)
        for e in self.doc['drops']:
            self.assertEqual(set(e), {'quest_id', 'item_id', 'creature_ids', 'basis', 'provenance'})
            self.assertIsInstance(e['quest_id'], int)
            self.assertIsInstance(e['item_id'], int)
            self.assertTrue(e['creature_ids'])
            self.assertTrue(all(isinstance(c, int) for c in e['creature_ids']))
            self.assertIn(e['provenance'], ('reference', 'derived'))
            self.assertTrue(e['basis'])
        for u in self.doc['unplaced']:
            self.assertEqual(set(u), {'quest_id', 'item_id', 'reason'})
            self.assertTrue(u['reason'])
            self.assertNotIn(u['quest_id'], self.entries)

    def test_every_starter_quest_is_placed_or_unplaced(self):
        quests = gen.table('quests.json', 'quest2')
        activations = gen.table('Item2QuestActivation.json', 'item2questactivation')
        creatures = [c for part in range(1, 5) for c in gen.table('creatures_part%d.json' % part, 'creature2')]
        givers, _receivers = gen.relations(creatures)
        starters = {qid for qid, _item in gen.starter_quests(quests, activations) + gen.linked_quests(quests, activations, givers)}
        placed = set(self.entries)
        unplaced = set(self.unplaced)
        self.assertEqual(placed | unplaced, starters)
        self.assertEqual(placed & unplaced, set())

    def test_a_unit_whose_gate_names_the_item_hands_it_out(self):
        # The Alchemist's Notes of Warning Signs (6658, GitHub #2752), the Mask of Life (7987).
        self.assertEqual(self.entries[6658]['creature_ids'], [31162])
        self.assertEqual(self.entries[6658]['provenance'], 'derived')
        self.assertEqual(self.entries[7987]['creature_ids'], [39756])

    def test_no_client_text_in_the_file(self):
        texts = gen.table('texts.json', 'texts')
        strings = set(texts.values())

        def walk(v):
            if isinstance(v, str):
                yield v
            elif isinstance(v, list):
                for x in v:
                    yield from walk(x)
            elif isinstance(v, dict):
                for x in v.values():
                    yield from walk(x)

        copied = [s for s in walk(self.doc) if len(s) >= 4 and s in strings]
        self.assertEqual(copied, [])

    def test_20848_drops_from_gloomstone_attested(self):
        # "You've recovered a Soul Stone from Gloomstone's pile of rubble" (7620, item 20848):
        # the archived Gloomstone the Stranded page lists the item among its drops.
        entry = self.entries[7620]
        self.assertEqual(entry['item_id'], 20848)
        self.assertEqual(entry['provenance'], 'reference')
        self.assertEqual(entry['creature_ids'], [37343])
        self.assertIn('gloomstone-the-stranded-17', entry['basis'])

    def test_a_quest_only_its_item_names_drops_from_the_page_s_creature(self):
        # Quest2 has no preq_item for these; the item's quest2IdActivation is the only link (#233).
        for quest_id, item_id, creature_id in [(4968, 12648, 19167), (4988, 12758, 19377),
                                               (8958, 29667, 20416), (8959, 30396, 23391)]:
            entry = self.entries[quest_id]
            self.assertEqual((entry['item_id'], entry['creature_ids'], entry['provenance']),
                             (item_id, [creature_id], 'reference'))
        # The page tells the creature; the drop at the first kill is ours, with what the page recorded beside it.
        for quest_id, recorded, of in [(4968, 195, 258), (4988, 366, 886), (8958, 6, 402), (8959, 6, 449)]:
            basis = self.entries[quest_id]['basis']
            self.assertIn('(%d of the %d drops recorded there)' % (recorded, of), basis)
            self.assertIn('is our choice', basis)
        # Without a page nothing is read from the quest's text.
        self.assertIn('only item 15393 names the quest', self.unplaced[1177]['reason'])

    def test_derived_from_the_quest_text(self):
        # 6386 (item 15996): no archived page lists the item; the quest text names creature 28433.
        entry = self.entries[6386]
        self.assertEqual(entry['item_id'], 15996)
        self.assertEqual(entry['provenance'], 'derived')
        self.assertEqual(entry['creature_ids'], [28433])

    def test_item_page_reference(self):
        # Items whose archived Jabbithole ITEM page has a Dropped-by table (no NPC page lists them).
        skeech = self.entries[5863]
        self.assertEqual((skeech['item_id'], skeech['creature_ids'], skeech['provenance']), (15028, [26620], 'reference'))
        self.assertIn('Jabbithole item page skeech-hags-head-15028', skeech['basis'])
        self.assertIn('snapshot 2017', skeech['basis'])
        self.assertEqual(self.entries[5967]['creature_ids'], [25989])  # Eldan Augmentor
        self.assertEqual(self.entries[5601]['creature_ids'], [28163, 28479, 28480, 28518])  # the airdropped family
        self.assertEqual(self.entries[5307]['creature_ids'], [18934, 19184, 19185, 61655, 61731, 61733])  # Razorbeak
        self.assertEqual(self.entries[5939]['creature_ids'], [26099])
        self.assertEqual(self.entries[6798]['creature_ids'], [31260])

    def test_unspawned_dropper_is_still_listed(self):
        # Erudion Bit 33672 (item 18075, quest 7037) has no spawn anywhere: listed all the same.
        doc, spawned = gen.build()
        self.assertEqual(self.entries[7037]['creature_ids'], [33672])
        self.assertNotIn(33672, spawned)
        self.assertIn(26620, spawned)
        self.assertEqual(doc, self.doc)

    def test_known_non_goals_stay_unplaced_with_a_reason(self):
        self.assertIn('probably cut content', self.unplaced[3895]['reason'])
        self.assertIn('mail', self.unplaced[9760]['reason'])
        self.assertIn('mail', self.unplaced[9761]['reason'])


ITEM_PAGE = '''<html><body><h1 class="q1">Skeech Hag's Head <span>&#8249;&#8249;</span> <a href="/items">Items</a></h1>
<ul><li><a href="#tab-vdrop">Dropped by</a></li><li><a href="#tab-q">Starts quest (1)</a></li></ul>
<div class="tabcontents">    <div id="tab-vdrop">
  Show drops since <select class="drop-versions-list"><option>Drop 5</option><option>launch</option></select>
<table class="datalist"><tbody>
  <tr><td><a href="/npcs/skeech-hag-59">Skeech Hag</a></td><td class="center">5<br><span class="small">Superior</span></td>
      <td><a href="/zones/engineering-sublevel-theta-59">Engineering Sublevel Theta</a></td><td></td><td></td>
      <td class="center">51.72%<br><span class="small">(75/145)</span></td></tr>
</tbody></table>
<table class="datalist dataTableHidden"><tbody>
  <tr><td><a href="/npcs/skeech-hag-59">Skeech Hag</a></td><td class="center">5</td>
      <td><a href="/zones/engineering-sublevel-theta-59">Engineering Sublevel Theta</a></td><td></td><td></td>
      <td class="center">50.00%<br><span class="small">(100/200)</span></td></tr>
  <tr><td><a href="/npcs/razorbeak-chick-16">Razorbeak Chick &lt;Flock&gt;</a></td><td class="center">14 - 15</td>
      <td><a href="/zones/galeras-16">Galeras</a></td><td></td><td></td>
      <td class="center">7.0%<br><span class="small">(514/7303)</span></td></tr>
</tbody></table>
    </div>
    <div id="tab-q"><a href="/quests/skeech-5863">x</a></div>
</div></body></html>'''


class ItemPage(unittest.TestCase):
    def test_parse_keeps_the_largest_sample(self):
        p = jh.parse_item(ITEM_PAGE)
        self.assertEqual(p['since'], 'launch')
        self.assertEqual([(d['npc_slug'], d['zone'], d['level'], d['recorded'], d['of']) for d in p['droppers']],
                         [('skeech-hag-59', 'Engineering Sublevel Theta', [5, 5], 100, 200),
                          ('razorbeak-chick-16', 'Galeras', [14, 15], 514, 7303)])

    def test_page_without_a_dropped_by_tab(self):
        p = jh.parse_item('<h1 class="q1">X <span>y</span></h1><div id="tab-q">z</div>')
        self.assertEqual(p['droppers'], [])
        self.assertIsNone(jh.parse_item('<html></html>'))

    def test_guild_tag_is_not_part_of_the_name(self):
        self.assertEqual(bf.dropper_name('Crimson Supply Operator <Crimson Legion>'), 'Crimson Supply Operator')

    def test_dropper_maps_to_a_creature_id(self):
        ours = scope.Ours()
        p = jh.parse_item(ITEM_PAGE)
        p['slug'] = 'skeech-hags-head-15028'
        res = bf.match_droppers({p['slug']: p}, ours)
        self.assertEqual(res[('skeech-hag-59', 'Engineering Sublevel Theta')], ([26620], 'name-unique'))
        self.assertEqual(res[('razorbeak-chick-16', 'Galeras')][0], [19184])

    def test_reference_basis_from_item_facts(self):
        facts = {'items': {'15028': {'page': 'skeech-hags-head-15028', 'droppers': {
            'snapshot': '2017-09-02T12:23:07Z',
            'value': {'since': 'launch', 'rows': [{'creature_ids': [26620]}, {'creature_ids': []}, {'creature_ids': [26620, 5]}]}}},
            '99': {'page': 'x-99', 'droppers': {'snapshot': 's', 'value': {'rows': [{'creature_ids': []}]}}}}}
        self.assertEqual(gen.item_page_droppers(facts), {15028: ('skeech-hags-head-15028', '2017-09-02T12:23:07Z', [5, 26620])})


class Sources(unittest.TestCase):
    def test_a_quest_only_its_item_names(self):
        # 1 has a preq_item, 2 a giver, 3 is a task the map offers; 5 is no quest's.
        quests = [{'ID': 1, 'preq_item': 10}, {'ID': 2}, {'ID': 3, 'type': 11}, {'ID': 4, 'type': 9}]
        activations = [{'ID': 10 * q, 'quest2IdActivation': q} for q in range(6)]
        self.assertEqual(gen.linked_quests(quests, activations, {2: {77}}), [(4, 40)])

    def test_a_page_s_recorded_drops(self):
        rec = {'drops': {'source': 'https://example.org/npcs/a-beast-1/', 'snapshot': 's', 'value': {'items': [[20, 3], [21, 5]], 'of': 9}}}
        self.assertEqual(dict(gen.drop_pages({'creatures': {'7': rec}})),
                         {20: [(7, 'a-beast-1', 's', 3, 9)], 21: [(7, 'a-beast-1', 's', 5, 9)]})

    def test_gated_givers(self):
        # 1: quest 10 untaken (QuestState equal 0) and item 20 not held; 2: the same through a nested row;
        # 3: the item only; 4: alternatives (flags bit 0).
        both = {'prerequisiteTypeId0': 6, 'prerequisiteComparisonId0': 1, 'objectId0': 10,
                'prerequisiteTypeId1': 14, 'prerequisiteComparisonId1': 2, 'value1': 20}
        prerequisites = {1: both, 2: {'prerequisiteTypeId0': 11, 'prerequisiteComparisonId0': 1, 'objectId0': 1},
                         3: {'prerequisiteTypeId0': 14, 'prerequisiteComparisonId0': 2, 'value0': 20}, 4: dict(both, flags=1)}
        creatures = [{'ID': 100 + i, 'prerequisiteIdActivateSpell00': i} for i in range(5)]
        self.assertEqual(gen.gated_givers(creatures, prerequisites, [(10, 20)]), {10: [101, 102]})

    def test_creature_text_markup(self):
        text = 'a $p(creature= 1), $m(creature=2 ) and $(creature=3 ) walk in'
        self.assertEqual(gen.derived_creatures(text, set()), [1, 2, 3])

    def test_quest_npcs_are_dropped(self):
        # A creature that gives or receives any quest is someone the item is taken to.
        text = '$(creature=1) sent you to $(creature=2)'
        self.assertEqual(gen.derived_creatures(text, {1, 2}), [])
        self.assertEqual(gen.derived_creatures(text, {1}), [2])

    def test_the_housing_deed_names_no_dropper(self):
        # 6013's text names the Housing Specialist 3090, who receives the Exile deed quest 1177.
        drops, _spawned = gen.build()
        self.assertNotIn(6013, [e['quest_id'] for e in drops['drops']])
        self.assertIn(6013, [u['quest_id'] for u in drops['unplaced']])

    def test_repeats_keep_one_id_in_text_order(self):
        self.assertEqual(gen.derived_creatures('$(creature=2) $(creature=1) $(creature=2)', set()), [2, 1])


if __name__ == '__main__':
    unittest.main()
