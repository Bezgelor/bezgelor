"""Tests of tools/community/roadmap.py: the state rules, the release gate and the source checks.

    python3 -m unittest test_roadmap        (from tools/community)
"""
import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import roadmap as rm  # noqa: E402


def _browser_available():
    import shutil
    return any(shutil.which(n) for n in ('chromium', 'chromium-browser', 'google-chrome', 'chrome'))


class LevelTokenTests(unittest.TestCase):
    def test_reads_the_rating_column(self):
        self.assertEqual(rm.level_token('1 (Exile)'), '1')
        self.assertEqual(rm.level_token('1+'), '1+')
        self.assertEqual(rm.level_token('1-2'), '1-2')
        self.assertEqual(rm.level_token('0'), '0')
        self.assertIsNone(rm.level_token('—'))


class StateRuleTests(unittest.TestCase):
    def test_zones_need_complete_to_be_validated(self):
        rules = rm.STATE_RULES['zone']
        self.assertEqual(rules['0'], rm.UNTESTED)
        self.assertEqual(rules['1+'], rm.PROGRESS)
        self.assertEqual(rules['2'], rm.VALIDATED)

    def test_systems_count_working_as_validated(self):
        self.assertEqual(rm.STATE_RULES['system']['1'], rm.VALIDATED)
        self.assertEqual(rm.STATE_RULES['system']['0'], rm.UNTESTED)

    def test_every_rule_value_is_a_state(self):
        for rules in rm.STATE_RULES.values():
            for state in rules.values():
                self.assertIn(state, rm.STATES)


class ItemTests(unittest.TestCase):
    def test_unknown_state_fails_loudly(self):
        with self.assertRaises(rm.RoadmapError):
            rm.item('x', 'done')

    def test_item_keeps_optional_fields_only_when_given(self):
        plain = rm.item('x', rm.UNTESTED)
        self.assertNotIn('link', plain)
        self.assertNotIn('validated_on', plain)
        full = rm.item('x', rm.VALIDATED, link='/a', validated_on='2026-10-26')
        self.assertEqual(full['link'], '/a')
        self.assertEqual(full['validated_on'], '2026-10-26')


class StageTests(unittest.TestCase):
    def test_status_comes_from_the_stage_not_the_items(self):
        ms = {'id': 'x', 'stage': 'current'}
        self.assertEqual(rm.stage_status(ms, False), ('current', 'In progress'))
        self.assertEqual(rm.stage_status({'id': 'x', 'stage': 'parallel'}, False), ('parallel', 'In parallel'))

    def test_release_is_reached_only_when_the_bar_is_met(self):
        ms = {'id': '1-15', 'stage': 'release'}
        self.assertEqual(rm.stage_status(ms, False), ('release candidate', 'Release candidate, final verification'))
        self.assertEqual(rm.stage_status(ms, True), ('reached', 'Reached'))

    def test_unknown_stage_fails(self):
        with self.assertRaises(rm.RoadmapError):
            rm.stage_status({'id': 'x', 'stage': 'soon'}, False)

    def test_banner_lists_only_the_current_level_milestone_and_the_parallel_track(self):
        milestones = [
            {'id': '1-15', 'track': 'pve', 'stage': 'release', 'range': 'Levels 1 to 15'},
            {'id': '16-30', 'track': 'pve', 'stage': 'current', 'range': 'Levels 16 to 30'},
            {'id': '31-50', 'track': 'pve', 'stage': 'next', 'range': 'Levels 31 to 50'},
            {'id': 'pvp-matches', 'track': 'pvp', 'stage': 'parallel', 'range': 'PvP, in parallel'},
        ]
        self.assertEqual(rm.working_on_text(milestones), 'We are working on: Levels 16 to 30, with PvP in parallel.')

    def test_two_current_level_milestones_fail(self):
        milestones = [
            {'id': 'a', 'track': 'pve', 'stage': 'current', 'range': 'Levels 16 to 30'},
            {'id': 'b', 'track': 'pve', 'stage': 'current', 'range': 'Levels 31 to 50'},
        ]
        with self.assertRaises(rm.RoadmapError):
            rm.working_on_text(milestones)

    def test_the_committed_source_has_one_current_level_milestone(self):
        source = rm.load_source()
        current = [m['id'] for m in source['milestones'] if m['track'] == 'pve' and m['stage'] == 'current']
        self.assertEqual(len(current), 1, current)


class ReleaseGateTests(unittest.TestCase):
    """Reached needs the derived evidence (levelling and the full runs) and the maintainer's sign-off."""

    class Fake:
        bar_lanes = {}
        bar = None

        def lanes(self, start, top):
            return {}

    def test_the_signoff_flag_alone_does_not_reach_the_release(self):
        # With no lanes there is no evidence of the full runs, so the gate stays closed whatever the sign-off says.
        met, parts = rm.release_parts({'reached_signoff': True}, self.Fake())
        self.assertFalse(met)
        self.assertTrue(parts['signoff'])

    def test_the_signoff_day_sets_the_release_date_when_it_is_later(self):
        class D:
            bar_lanes = {}
        self.assertIsNone(rm.release_date(D(), {'reached_signed_on': None}))
        self.assertEqual(rm.release_date(D(), {'reached_signed_on': '2026-11-28'}), '2026-11-28')

    def test_the_committed_release_is_dated_at_the_signoff(self):
        import json
        with open(rm.STATE_PATH if hasattr(rm, 'STATE_PATH') else
                  __import__('os').path.join(__import__('os').path.dirname(rm.__file__), '..', '..', 'docs',
                                             'community', 'roadmap-state.json'), encoding='utf-8') as f:
            state = json.load(f)
        self.assertEqual(state['release']['status'], 'reached')
        self.assertEqual(state['release']['reached_on'], '2026-11-28')

    def test_the_signoff_must_be_true_or_false(self):
        with self.assertRaises(rm.RoadmapError):
            rm.release_parts({'reached_signoff': 'yes'}, self.Fake())

    def test_the_committed_signoff_is_the_maintainers_go(self):
        # Set to true on 2026-11-28 at the maintainer's go for release 1.0 (levels 1 to 15).
        self.assertIs(rm.load_source()['reached_signoff'], True)

    def test_preview_needs_an_output_file(self):
        self.assertEqual(rm.main(['roadmap.py', '--preview-reached']), 2)


class ClassTests(unittest.TestCase):
    """The levelling and confirming lists name the six classes; a class is validated only when both factions are."""

    def test_a_class_needs_both_factions_to_be_validated(self):
        v, p, u = rm.VALIDATED, rm.PROGRESS, rm.UNTESTED
        self.assertEqual(rm.combine_states([v, v]), v)
        self.assertEqual(rm.combine_states([v, p]), p)
        self.assertEqual(rm.combine_states([v, u]), p)  # one faction done, the other not: in progress
        self.assertEqual(rm.combine_states([u, u]), u)

    def test_the_committed_source_lists_classes_not_lanes(self):
        for ms in rm.load_source()['milestones']:
            for comp in ms['components']:
                kinds = {it['source']['kind'] for it in comp['items']}
                self.assertNotIn('lane', kinds, ms['id'])
                self.assertNotIn('confirming', kinds, ms['id'])

    def test_a_class_note_names_each_faction(self):
        with open(rm.OUT, encoding='utf8') as f:
            state = json.load(f)
        comp = next(c for c in state['milestones'][0]['components'] if c['name'] == 'Full playthroughs')
        self.assertEqual(len(comp['items']), 6)
        for it in comp['items']:
            self.assertIn('Exile:', it['note'])
            self.assertIn('Dominion:', it['note'])


LAYOUT_JS = os.path.join(HERE, 'roadmap_layout_check.js')


def layout_report(page_html):
    """Load a page in a headless browser with the chip layout check (roadmap_layout_check.js) and return its report."""
    import re
    import shutil
    import subprocess
    import tempfile
    from html import unescape
    import roadmap_poster as rp
    with open(LAYOUT_JS, encoding='utf8') as f:
        script = f.read()
    workdir = tempfile.mkdtemp(prefix='roadmap-layout-')
    try:
        path = os.path.join(workdir, 'page.html')
        with open(path, 'w', encoding='utf8') as f:
            f.write(page_html + '<script>' + script + '</script>')
        dom = subprocess.run([rp.browser(), '--headless', '--no-sandbox', '--disable-gpu', '--hide-scrollbars',
                              '--window-size=1600,1200', '--virtual-time-budget=3000', '--dump-dom',
                              'file://' + path], check=True, capture_output=True, text=True, timeout=180,
                             env=rp.browser_env()).stdout
    finally:
        shutil.rmtree(workdir, ignore_errors=True)
    found = re.findall(r'<pre id="rm-layout-report">([^<]*)</pre>', dom)
    if not found:
        raise AssertionError('the layout check did not report')
    return json.loads(unescape(found[-1]))


@unittest.skipUnless(_browser_available(), 'needs a headless browser (chromium)')
class LayoutChipTests(unittest.TestCase):
    """Every chip of the poster sits in a row of one top, one height and one centre, and every icon box is the same size
    and sits at the same offset from its chip's centre, whatever the state."""

    def test_the_committed_poster_chips_line_up(self):
        import roadmap_poster as rp
        with open(rm.OUT, encoding='utf8') as f:
            state = json.load(f)
        report = layout_report(rp.poster_html(state, rp.HEIGHT))
        self.assertEqual(report['problems'], [], report)
        self.assertGreater(report['rows'], 5, report)
        self.assertEqual(set(report['states']), {'validated', 'played-through', 'simulated', 'in-progress', 'untested'}, report)

    def test_a_misaligned_chip_is_reported(self):
        # The check must fail on a chip that is taller than its row, or the passing result proves nothing.
        import roadmap_poster as rp
        with open(rm.OUT, encoding='utf8') as f:
            state = json.load(f)
        page = rp.poster_html(state, rp.HEIGHT).replace('</head>', '<style>.chip.lvl{height:30px!important}</style></head>')
        report = layout_report(page)
        self.assertTrue(report['problems'], report)


class PosterChipTests(unittest.TestCase):
    def test_a_level_chip_is_its_number(self):
        self.assertEqual(rm.short_label('Level 3'), '3')

    def test_a_name_drops_its_kind_and_level_note(self):
        self.assertEqual(rm.short_label('Protogames Academy (dungeon, level 10)'), 'Protogames Academy')
        self.assertEqual(rm.short_label('Gargantua'), 'Gargantua')

    def test_every_item_is_a_chip_with_its_state(self):
        comps = [{'name': 'Zones', 'items': [rm.item('Algoroc', rm.VALIDATED, link='/x'), rm.item('Galeras', rm.UNTESTED)]}]
        row = rm.poster_rows(comps)[0]
        self.assertEqual([c['label'] for c in row['items']], ['Algoroc', 'Galeras'])
        self.assertEqual(row['items'][0]['link'], '/x')
        self.assertEqual(row['items'][1]['state'], rm.UNTESTED)


@unittest.skipUnless(_browser_available(), 'needs a headless browser (chromium)')
class PosterOverflowTests(unittest.TestCase):
    """The poster export fails when content is clipped by its frame; the committed poster fits."""

    def _measure(self, state, height):
        import tempfile
        import roadmap_poster as rp
        with tempfile.TemporaryDirectory() as d:
            page = os.path.join(d, 'poster.html')
            with open(page, 'w', encoding='utf8') as f:
                f.write(rp.poster_html(state, height))
            return rp.measure(page)

    def test_a_clipped_column_is_reported(self):
        with open(rm.OUT, encoding='utf8') as f:
            state = json.load(f)
        release = state['milestones'][0]
        release['poster'][0]['items'] += [
            {'label': 'x%d' % i, 'title': 'x', 'state': rm.UNTESTED, 'link': None} for i in range(160)]
        _, over = self._measure(state, 720)
        self.assertTrue(any('Levels 1 to 15' in t for t in over), over)

    def test_the_committed_poster_fits_its_frame(self):
        with open(rm.OUT, encoding='utf8') as f:
            state = json.load(f)
        needed, _ = self._measure(state, 720)
        _, over = self._measure(state, max(720, needed))
        self.assertEqual(over, [])


class NoteTests(unittest.TestCase):
    """Every item says what its state rests on and what is missing, and no content gap reads as fully validated."""

    def _items(self):
        with open(rm.OUT, encoding='utf8') as f:
            state = json.load(f)
        for ms in state['milestones']:
            for comp in ms['components']:
                for it in comp['items']:
                    yield ms['id'], it

    def test_every_item_has_a_note(self):
        for ms_id, it in self._items():
            self.assertTrue(it['note'].strip(), (ms_id, it['title']))

    def test_public_events_is_in_progress_with_its_reason(self):
        items = {it['title']: it for _, it in self._items()}
        public = items['Public events']
        self.assertEqual(public['state'], rm.PROGRESS)
        self.assertTrue(public['capped'])
        self.assertIn('69 of the 115 open-world events', public['note'])

    def test_group_finder_and_pets_stay_validated(self):
        # Their gaps are rules audits. Mannequins are built, so the pets note no longer names them.
        items = {it['title']: it for _, it in self._items()}
        self.assertEqual(items['Group finder']['state'], rm.VALIDATED)
        self.assertEqual(items['Pets and costumes']['state'], rm.VALIDATED)
        self.assertIn('Missing: A rules audit', items['Pets and costumes']['note'])
        self.assertNotIn('mannequins', items['Pets and costumes']['note'])

    def test_a_gap_that_is_only_issue_references_falls_back(self):
        self.assertEqual(rm.first_sentence('[#100](x).', 'fallback.'), 'fallback.')

    def test_the_first_sentence_has_at_least_five_words(self):
        text = 'At the top. Still open: the 118 captures the rule does not give.'
        self.assertEqual(rm.first_sentence(text, 'fallback.'), 'Still open: the 118 captures the rule does not give.')

    def test_issue_references_are_dropped_from_the_text(self):
        self.assertEqual(rm.plain('The thing [#97](https://example.org) is missing ([#98](x)).'),
                         'The thing is missing.')


class SimulatedTests(unittest.TestCase):
    """Simulation evidence (headless group tests, encounter simulations with bots) is not play evidence."""

    def test_an_instance_at_complete_is_simulated_not_validated(self):
        self.assertEqual(rm.STATE_RULES['instance']['2'], rm.SIMULATED)
        self.assertEqual(rm.STATE_RULES['instance']['3'], rm.SIMULATED)
        self.assertEqual(rm.STATE_RULES['instance']['1'], rm.PROGRESS)

    def test_a_zone_with_quests_played_stays_validated(self):
        self.assertEqual(rm.STATE_RULES['zone']['2'], rm.VALIDATED)

    def test_a_real_instance_row_comes_out_simulated(self):
        it = rm.Derive().instance('skullcano')
        self.assertEqual(it['state'], rm.SIMULATED)
        self.assertEqual(it['state_label'], 'Simulated')

    def test_row_state_mixes_validated_and_simulated(self):
        v, s, u = rm.item('a', rm.VALIDATED), rm.item('b', rm.SIMULATED), rm.item('c', rm.UNTESTED)
        self.assertEqual(rm.row_state([v, v]), rm.VALIDATED)
        self.assertEqual(rm.row_state([v, s]), rm.SIMULATED)
        self.assertEqual(rm.row_state([s, s]), rm.SIMULATED)
        self.assertEqual(rm.row_state([v, s, u]), rm.PROGRESS)
        t = rm.item('d', rm.PLAYED_THROUGH)
        self.assertEqual(rm.row_state([v, t]), rm.PLAYED_THROUGH)
        self.assertEqual(rm.row_state([v, t, s]), rm.SIMULATED)
        self.assertEqual(rm.row_state([t, u]), rm.PROGRESS)
        self.assertEqual(rm.row_state([u]), rm.UNTESTED)


class PlayedThroughTests(unittest.TestCase):
    """Played through: players have finished the instance on the live server, as instance_results.LEVELS records."""

    NAMED = ['stormtalons-lair', 'ruins-of-kel-voreth', 'protogames-academy', 'fragment-zero', 'infestation']

    def test_only_the_named_instances_are_played_through_and_say_who_played(self):
        d = rm.Derive()
        got = [slug for slug in d.instances if d.instance(slug)['state'] == rm.PLAYED_THROUGH]
        self.assertEqual(got, self.NAMED)
        for slug in got:
            it = d.instance(slug)
            self.assertEqual(it['state_label'], 'Played through')
            self.assertIn('Players have finished it on the live server.', it['note'])

    def test_what_is_still_open_stands_beside_the_state(self):
        d = rm.Derive()
        for slug, words in (('fragment-zero', 'Captain Hugo'), ('infestation', 'medbay')):
            self.assertRegex(d.instance(slug)['note'], r'Still open: .*' + words)
        self.assertNotIn('Still open', d.instance('ruins-of-kel-voreth')['note'])

    def test_an_instance_without_the_mark_stays_simulated(self):
        for slug in ('hycrest-insurrection', 'skullcano', 'ultimate-protogames'):
            it = rm.Derive().instance(slug)
            self.assertEqual(it['state'], rm.SIMULATED, slug)
            self.assertNotIn('live server', it['note'])

    def _entry(self, **over):
        entry = dict(next(e for e in rm.ir.LEVELS if e['slug'] == 'ruins-of-kel-voreth'))
        entry.update(over)
        return entry

    def test_a_level_below_complete_and_a_missing_day_are_refused(self):
        rm.check_played_through(self._entry(), rm.SIMULATED)
        with self.assertRaises(rm.RoadmapError):
            rm.check_played_through(self._entry(level=1), rm.PROGRESS)
        with self.assertRaises(rm.RoadmapError):
            rm.check_played_through(self._entry(played_through=True), rm.SIMULATED)
        # and the check runs where a row is made
        d = rm.Derive()
        d.instances = dict(d.instances, **{'ruins-of-kel-voreth': self._entry(level=1)})
        with self.assertRaises(rm.RoadmapError):
            d.instance('ruins-of-kel-voreth')


class NobodyPlayedTests(unittest.TestCase):
    def test_no_note_says_that_nobody_played(self):
        with open(rm.OUT, encoding='utf8') as f:
            self.assertNotIn('no person has played', f.read())


class AssembledLaneTests(unittest.TestCase):
    """A lane proven by segment reports counts like a full run (the rule of the testing status page)."""

    def _reports(self, d, segments):
        for i, (a, b) in enumerate(segments):
            with open(os.path.join(d, 'day-one-spellslinger-strict-2026-10-28-seg%d.json' % i), 'w') as f:
                json.dump({'schema': rm.lp.SCHEMA, 'class': 'Spellslinger', 'faction': 'Exile', 'mode': 'strict',
                           'date': '2026-10-28', 'target_level': b, 'final_level': b, 'segment': {'from': a, 'to': b},
                           'levels': [{'level': l} for l in range(a, b + 1)],
                           'config': {'bot_revision': 14}}, f)

    def _derive(self, segments):
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            self._reports(d, segments)
            old = rm.lp.level_evidence
            # the committed coverage ledger must not stand in for the fixture
            rm.lp.level_evidence = lambda reports, ledger=None: old(reports, os.path.join(d, 'none.json'))
            try:
                return rm.Derive(reports=d)
            finally:
                rm.lp.level_evidence = old

    def test_four_segments_make_the_lane_clear_and_confirming(self):
        d = self._derive([(3, 6), (6, 9), (9, 12), (12, 15)])
        e = d.lanes(*rm.PATH_LEVELS)[('spellslinger', 'Exile')]
        self.assertTrue(e['clear'])
        self.assertEqual(e['missing'], [])
        item = d.confirming('spellslinger', 'Exile')
        self.assertEqual(item['state'], rm.VALIDATED)
        self.assertEqual(item['validated_on'], '2026-10-28')
        self.assertEqual(d.lane('spellslinger', 'Exile', rm.PATH_LEVELS)['state'], rm.VALIDATED)
        # the first levels are not in the segments
        self.assertFalse(d.lanes(1, 15)[('spellslinger', 'Exile')]['clear'])

    def test_a_gap_keeps_the_lane_open(self):
        d = self._derive([(3, 6), (6, 9), (12, 15)])
        e = d.lanes(*rm.PATH_LEVELS)[('spellslinger', 'Exile')]
        self.assertFalse(e['clear'])
        self.assertNotIn(('spellslinger', 'Exile'), d.bar_lanes)
        self.assertEqual(d.confirming('spellslinger', 'Exile')['state'], rm.UNTESTED)


class CommittedSourceTests(unittest.TestCase):
    def test_the_committed_state_is_current(self):
        d = rm.Derive()
        state = rm.build(rm.load_source(), d)
        with open(rm.OUT, encoding='utf8') as f:
            self.assertEqual(rm.render(state), f.read())

    def test_the_committed_release_is_not_reached_while_the_bar_is_open(self):
        state = rm.build(rm.load_source(), rm.Derive())
        self.assertFalse(state['preview'])
        if not state['release']['bar_met']:
            self.assertEqual(state['milestones'][0]['status_label'], 'Release candidate, final verification')


if __name__ == '__main__':
    unittest.main()
