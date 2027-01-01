#!/usr/bin/env python3
"""
Tests for objective_lint.py: which creatures credit an objective, the faction levels, the zone chain, and the findings for the
cases the lint exists to find, against the real tables when they are present. Run:

    python3 -I tools/day_one/test_objective_lint.py
"""
import os
import re
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import objective_lint as ol  # noqa: E402
import quest_path as qp  # noqa: E402

HAVE_DATA = os.path.exists(os.path.join(qp.PRIV, 'quests.json')) or os.path.exists(os.path.join(qp.data_dir(), 'quests.json'))


class FakeGame:
    """The group and creature tables `credited/2` reads."""
    group_creatures = qp.Game.group_creatures

    def __init__(self, groups, creatures):
        self.groups = groups
        self.creature_ids = set(creatures)


def group(gid, type_, *members):
    row = {'ID': gid, 'type': type_}
    for i in range(7):
        row['data%d' % i] = members[i] if i < len(members) else 0
    return gid, row


def objective(type_, data=0, tg=0, flags=0):
    return {'ID': 1, 'type': type_, 'data': data, 'targetGroupIdRewardPane': tg, 'flags': flags}


class CreditedTest(unittest.TestCase):
    def setUp(self):
        groups = dict([group(10, 1, 100, 101), group(11, 10, 10, 12), group(12, 1, 102), group(13, 3, 100)])
        self.g = FakeGame(groups, [100, 101, 102, 200])

    def test_kill_creature_is_its_data(self):
        self.assertEqual(ol.credited(self.g, objective(2, data=200)), {200})

    def test_kill_target_group_is_the_groups_creatures(self):
        self.assertEqual(ol.credited(self.g, objective(8, data=10)), {100, 101})

    def test_groups_of_groups_are_followed(self):
        self.assertEqual(ol.credited(self.g, objective(16, data=11)), {100, 101, 102})

    def test_a_faction_group_holds_no_creature(self):
        self.assertEqual(ol.credited(self.g, objective(8, data=13)), set())

    def test_a_unit_name_group_stands_for_the_units_the_server_counts(self):
        # Yeti Extermination (4536): group 1584 lists three "Cave Entrance" units, the server counts the Icemaw yetis.
        self.assertIn(1584, qp.STATED_UNITS)
        self.g.groups.update([group(1584, 9, 16040, 16041, 16042), group(14, 9, 103), group(15, 11, 1584, 14)])
        self.assertEqual(ol.credited(self.g, objective(8, data=1584)), {16630, 16631, 16632})
        self.assertEqual(ol.credited(self.g, objective(8, data=14)), {103})
        self.assertEqual(ol.credited(self.g, objective(16, data=15)), {16630, 16631, 16632, 103})

    def test_a_kill_cluster_is_its_group_or_the_creatures_its_text_names(self):
        self.g.text = {5: 'Kill $(creature=100)', 6: 'Kill $(creature=102) and $(creature=200)'}.get
        # `data` 200 is the number of a cluster, not the creature 200
        self.assertEqual(ol.credited(self.g, objective(15, data=200, tg=10)), {100, 101})
        self.assertEqual(ol.credited(self.g, {**objective(15, data=200, tg=10), 'localizedTextIdFull': 5}), {100})
        self.assertEqual(ol.credited(self.g, {**objective(15, data=9), 'localizedTextIdFull': 6}), {102, 200})

    def test_activate_entity_uses_creature_data_and_the_target_group(self):
        self.assertEqual(ol.credited(self.g, objective(5, data=200, tg=12)), {200, 102})

    def test_activate_entity_reads_a_non_creature_data_as_a_group(self):
        self.assertEqual(ol.credited(self.g, objective(5, data=10)), {100, 101})
        self.assertEqual(ol.credited(self.g, objective(5, data=999)), set())

    def test_talk_to_uses_the_group_only_without_data(self):
        self.assertEqual(ol.credited(self.g, objective(3, data=0, tg=10)), {100, 101})
        self.assertEqual(ol.credited(self.g, objective(3, data=200, tg=10)), {200})

    def test_virtual_collect_and_csi_group_use_the_target_group(self):
        self.assertEqual(ol.credited(self.g, objective(32, data=907, tg=12)), {102})
        self.assertEqual(ol.credited(self.g, objective(28, data=217, tg=10)), {100, 101})

    def test_other_types_have_no_creatures(self):
        self.assertIsNone(ol.credited(self.g, objective(22)))
        self.assertIsNone(ol.credited(self.g, objective(4, data=55)))


class SeverityTest(unittest.TestCase):
    def test_optional_and_hidden_objectives_only_note(self):
        self.assertEqual(ol.severity_for(objective(2, flags=ol.OPTIONAL), ol.BLOCKER), ol.NOTE)
        self.assertEqual(ol.severity_for(objective(2, flags=ol.HIDDEN), ol.BLOCKER), ol.NOTE)
        self.assertEqual(ol.severity_for(objective(2, flags=0x02), ol.BLOCKER), ol.BLOCKER)
        self.assertEqual(ol.severity_for(objective(2, flags=ol.OPTIONAL), ol.WARNING), ol.WARNING)


class FactionTest(unittest.TestCase):
    def faction(self):
        f = ol.Faction.__new__(ol.Faction)
        f.parent = {165: 0, 166: 165, 167: 165, 300: 165, 301: 300}
        f.rows = {167: [(166, 0)], 300: [(165, 9)]}
        return f

    def test_levels_follow_the_client(self):
        f = self.faction()
        self.assertEqual(f.level(167, 166), 0)      # a row: hostile
        self.assertEqual(f.level(300, 167), 9)      # a row towards the parent of the player's side: friendly
        self.assertEqual(f.level(167, 301), 5)      # no row anywhere: neutral
        self.assertEqual(f.level(167, 167), 10)     # the unit's own faction

    def test_ancestors_stop_on_cycles(self):
        f = self.faction()
        f.parent[165] = 166
        self.assertEqual(f.ancestors(167), [167, 165, 166])


class ZoneChainTest(unittest.TestCase):
    def test_chain_climbs_to_the_root(self):
        g = FakeGame({}, [])
        g.zones = {1: {'parent_zone_id': 2}, 2: {'parent_zone_id': 3}, 3: {'parent_zone_id': None}}
        self.assertEqual(ol.zone_chain(g, 1), [1, 2, 3])
        self.assertEqual(ol.zone_chain(g, 9), [])


class TextTest(unittest.TestCase):
    def test_creature_and_location_references(self):
        text = 'Kill $(creature=13147) and heal $m(creature=70967) at <text Link="Location:50308">here</text>'
        self.assertEqual(ol.CREATURE_IN_TEXT.findall(text), ['13147', '70967'])
        self.assertEqual(ol.LOCATION_IN_TEXT.findall(text), ['50308'])


@unittest.skipUnless(HAVE_DATA, 'the quest tables are not present')
class RealDataTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lint = ol.Lint()
        cls.findings = cls.lint.run()

    def has(self, rule, quest, objective):
        return any(f['rule'] == rule and f['quest'] == quest and f['objective'] == objective for f in self.findings)

    def test_the_server_rules_are_mirrored(self):
        self.assertEqual(ol.mirror_problems(), [])

    def test_marker_in_another_world_than_the_creature(self):
        self.assertTrue(self.has('marker-world', 3770, 4869))

    def test_text_names_a_creature_the_group_does_not_hold(self):
        self.assertTrue(self.has('text-names-other', 4766, 7525))

    def test_zone_with_another_zone_inside_its_place(self):
        self.assertTrue(self.has('zone-split', 6969, 12714))

    def test_named_creature_without_a_spawn(self):
        # Marvelous Mimicry names the Astrovoid Prisoner 47365; three Rioting Prisoners of its group stand in the world.
        self.assertTrue(self.has('named-no-spawn', 8833, 15863))
        # Spawned Out names the Site 14 Augmentor 20996, which stands in the world.
        self.assertFalse(self.has('named-no-spawn', 4987, 7111))

    def test_a_unit_placed_only_in_designed_scenery_has_a_spawn(self):
        # The Leg Bone of Shala-Boog Display (53703) of objective 16488 stands only in
        # designed_scenery.json, which the server loads with designed_spawns.json (#964).
        self.assertFalse(self.has('no-spawn', 9129, 16488))

    def test_units_a_map_script_spawns_for_the_quest(self):
        # The Purifiers of Breaching Security, and the prisoner and the Caretaker of Caretaker Showdown.
        for quest, objective_id, creatures in ((4828, 6883, {21009, 21571}), (6972, 12840, {33720}), (6972, 12918, {33720}),
                                               (6972, 13061, {33887})):
            with self.subTest(objective=objective_id):
                g = self.lint.g
                self.assertEqual(ol.credited(g, g.objectives[objective_id]), creatures)
                self.assertEqual({c for c in creatures if (c, quest) in g.script_spawned}, creatures)
                self.assertFalse(self.has('no-spawn', quest, objective_id))

    def test_a_script_said_to_spawn_a_unit_names_it(self):
        # The exception above rests on what `designed_spawns.json` says; the script itself must agree.
        scripts = {}
        for path in (Path(qp.ROOT) / 'apps/bezgelor_world/lib/bezgelor_world/scripts').rglob('*.ex'):
            source = path.read_text(encoding='utf-8')
            for module in re.findall(r'^defmodule (\S+) do', source, re.M):
                scripts[module] = source.replace('_', '')
        self.assertTrue(self.lint.g.script_spawned)
        for (creature, quest), module in sorted(self.lint.g.script_spawned.items()):
            with self.subTest(creature=creature, quest=quest):
                self.assertIn(module, scripts)
                self.assertRegex(scripts[module], r'\b%d\b' % creature)

    def test_every_finding_is_complete_and_sorted(self):
        order = {key: i for i, (key, *_rest) in enumerate(ol.RULES)}
        keys = [(order[f['rule']], f['quest'], f['objective'] or 0) for f in self.findings]
        self.assertEqual(keys, sorted(keys))
        for f in self.findings:
            self.assertIn(f['severity'], ol.SEVERITIES)
            self.assertTrue(f['evidence'])

    def test_generated_page_is_current_and_public(self):
        findings, page = ol.generate()
        self.assertEqual(page, Path(ol.DOC).read_text(encoding='utf-8'))
        self.assertNotIn('tmp/', page)
        self.assertIsNone(re.search(r'\bbez-[a-z0-9]{4}\b', page))


class TextNamesOtherTest(unittest.TestCase):
    """`text_names_other` compares the name the player reads, not the name text id."""

    TEXTS = {501: 'Research Assistant Jayna', 502: 'Research Assistant Jayna', 503: 'Boss Xagg'}

    def run_rule(self, named, credited):
        texts = self.TEXTS

        class G:
            quests = {1: {}}
            objectives = {}
            givers, receivers = {}, {}
            creature_ids = {10, 11, 12}
            creature_name = {10: 501, 11: 502, 12: 503}
            spawn_worlds = {}

            def text(self, text_id):
                return '$(creature=%d)' % named if text_id == 900 else texts.get(text_id, '') if text_id else ''

            def title(self, qid):
                return 'q'

        lint = ol.Lint.__new__(ol.Lint)
        lint.g, lint.findings = G(), []
        o = {'ID': 5, 'localizedTextIdFull': 900, 'localizedTextIdShort': 0, 'targetGroupIdRewardPane': 0, 'data': 0}
        lint.text_names_other(1, o, set(credited))
        return lint.findings

    def test_two_rows_with_one_name_string_are_one_character(self):
        self.assertEqual(self.run_rule(10, [11]), [])

    def test_a_different_name_is_still_flagged(self):
        self.assertEqual([f['rule'] for f in self.run_rule(10, [12])], ['text-names-other'])


if __name__ == '__main__':
    unittest.main()
