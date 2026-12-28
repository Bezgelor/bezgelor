#!/usr/bin/env python3
"""Build docs/community/roadmap-state.json: the data of the Roadmap page (the Workshop's roadmap).

    python3 -I tools/community/roadmap.py                  # write the committed state
    python3 -I tools/community/roadmap.py --check          # exit 1 when the committed state is stale
    python3 -I tools/community/roadmap.py --preview-reached --out <file>
                                                           # a preview of the reached state of 1.0: never committed

The source is docs/community/roadmap.json (hand-written: milestones, their checklists, the hand-recorded states and the
text of each part). Every other state is derived here and nothing is typed in twice:

  * levels 3 to 15 and the 12 lanes of levelling, from the day-one reports (tools/day_one/levelling_pages.py:
    lane_levelling, the same rule as the testing status page);
  * the confirming runs of the release bar (levelling_pages.published_rounds and pooled_bar_round);
  * zones, instances and world bosses, from the fidelity ratings (tools/community/fidelity_map.py ZONES and
    tools/community/instance_results.py LEVELS, the same tables the fidelity map is built from);
  * systems and PvP rows, from the rating column of the fidelity map's own tables (checked by row name);
  * the counts shown as facts: quests on the 1 to 15 path, races in the runs, published reports.

Release 1.0 is reached only when `release.bar_met` is true: every class levelled from 3 to 15 in both factions on the
pooled evidence, a full run of every class and faction to the target level within the 8 h budget, and the maintainer's
sign-off (`reached_signoff` in roadmap.json) set to true. Nothing else can mark it reached. `--preview-reached` renders that state for review; it is refused for a committed write.

A state is one of: validated, in progress, untested. The mapping per kind is in STATE_RULES below and printed by
`--explain`.
"""
import glob
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'day_one'))
sys.path.insert(0, HERE)

import fidelity_map as fm  # noqa: E402  (ZONES: the zone ratings)
import fidelity_scale as fs  # noqa: E402  (NAMES: the fidelity level names)
import instance_results as ir  # noqa: E402  (LEVELS, WORLD_BOSS: the instance levels)
import levelling_pages as lp  # noqa: E402  (lanes, runs, the release bar's rounds)
import lane_assembly as la  # noqa: E402  (a lane assembled from segment reports)

SOURCE = os.path.join(ROOT, 'docs', 'community', 'roadmap.json')
OUT = os.path.join(ROOT, 'docs', 'community', 'roadmap-state.json')
FIDELITY = os.path.join(ROOT, 'docs', 'community', 'fidelity-map.md')
REPORTS = lp.REPORTS
COVERAGE = lp.COVERAGE

SCHEMA = 'bezgelor.roadmap.state.v1'
SOURCE_SCHEMA = 'bezgelor.roadmap.v1'
UNTESTED, PROGRESS, SIMULATED, VALIDATED = 'untested', 'in progress', 'simulated', 'validated'
PLAYED_THROUGH = 'played through'
STATES = (UNTESTED, PROGRESS, SIMULATED, PLAYED_THROUGH, VALIDATED)
LABELS = {UNTESTED: 'Untested', PROGRESS: 'In progress', SIMULATED: 'Simulated', PLAYED_THROUGH: 'Played through',
          VALIDATED: 'Validated'}

# How a fidelity level becomes a state. Zones and instances need their full content (Complete, 2) before they count
# as validated; systems count as validated at Working (1), because a system's rating is what the system test
# exercises over the wire. The `+` marks partway to the next level and is in progress.
STATE_RULES = {
    'zone': {'0': UNTESTED, '0+': PROGRESS, '1': PROGRESS, '1+': PROGRESS, '2': VALIDATED, '2+': VALIDATED,
             '3': VALIDATED},
    # Instances at Complete or Checked are proven by headless group tests and encounter simulations with bots, which no
    # test character has played through: they are simulated, not validated. One that players finish on the live server
    # (`played_through` in instance_results.LEVELS) is played through.
    'instance': {'0': UNTESTED, '0+': PROGRESS, '1': PROGRESS, '1+': PROGRESS, '1-2': PROGRESS, '2': SIMULATED,
                 '2+': SIMULATED, '3': SIMULATED},
    'system': {'0': UNTESTED, '0+': VALIDATED, '1': VALIDATED, '1+': VALIDATED, '2': VALIDATED, '2+': VALIDATED,
               '3': VALIDATED},
}

LINKS = {
    'level': '/community/docs/levelling',
    'confirming': '/community/docs/testing-status',
    'zone': '/community/docs/fidelity-map#zone-ratings',
    'instance': '/community/docs/fidelity-map#instances',
    'system': '/community/docs/fidelity-map',
}

PATH_LEVELS = (lp.START_LEVEL, lp.TARGET_LEVEL)


class RoadmapError(Exception):
    pass


def fail(msg):
    raise RoadmapError(msg)


def item(title, state, note='', link=None, validated_on=None, fidelity=None):
    if state not in STATES:
        fail('unknown state %r for %r' % (state, title))
    out = {'title': title, 'state': state, 'state_label': LABELS[state], 'note': note}
    if link:
        out['link'] = link
    if validated_on:
        out['validated_on'] = validated_on
    if fidelity is not None:
        out['fidelity'] = fidelity
    return out


def fidelity_rows():
    """{row name: level cell} from the rating column of the fidelity map's system tables."""
    rows = {}
    with open(FIDELITY, encoding='utf8') as f:
        for line in f:
            m = re.match(r'^\| ([^|]+?) \| ([^|]+?) \|', line)
            if m and m.group(1) not in ('System', 'Zone', 'Instance') and not m.group(1).startswith('-'):
                rows.setdefault(m.group(1).strip(), m.group(2).strip())
    return rows


# The method of each state, in fixed words (the owner's wording). A note says how an item was checked, then what its
# state rests on and what is missing; the words come from the evidence, not from a hand-written claim.
PLAYED = 'Run through by our test characters, or checked by a person.'
HEADLESS = 'Tested by an automated client over the real protocol.'
SIMULATED_METHOD = 'Proven by headless group tests and encounter simulations.'
PLAYED_THROUGH_METHOD = 'Players have finished it on the live server.'
PARTLY = 'Partly tested so far.'
NOT_TESTED = 'Not tested yet.'

PLAIN_LINK = re.compile(r'\[([^\]]*)\]\([^)]*\)')
ISSUE_NOTE = re.compile(r'\s*\((?:[^()]*#\d+[^()]*)\)')
ISSUE_BARE = re.compile(r'\s*#\d+')


def plain(text):
    """A fidelity-map cell as plain words: links keep their text, issue references are dropped."""
    t = PLAIN_LINK.sub(r'\1', text)
    t = ISSUE_NOTE.sub('', t)
    t = ISSUE_BARE.sub('', t)
    t = re.sub(r'\s+([,.;:])', r'\1', t)
    return re.sub(r'\s{2,}', ' ', t).strip()


def first_sentence(text, fallback):
    """The first sentence of a cell with at least five words, as plain words; `fallback` when the cell has none (a cell
    of issue references alone, for example)."""
    for sentence in re.split(r'(?<=[.!?])\s+(?=[A-Z])', plain(text)):
        sentence = sentence.strip()
        if len(re.findall(r'[A-Za-z]{2,}', sentence)) >= 5:
            return sentence if sentence.endswith(('.', '!', '?')) else sentence + '.'
    return fallback


def fidelity_system_rows():
    """{system row name: (why, gap, evidence)} from the fidelity map's system tables: 'Why' is what the rating rests on,
    'What it takes to reach the next level' is what is missing, 'Evidence' is where it is shown."""
    out = {}
    with open(FIDELITY, encoding='utf8') as f:
        for line in f:
            s = line.strip()
            if not (s.startswith('| ') and s.endswith(' |')):
                continue
            cells = [c.strip() for c in s[2:-2].split(' | ')]
            if len(cells) == 5 and cells[0] not in ('System',) and not cells[0].startswith('-'):
                out.setdefault(cells[0], (cells[2], cells[4], cells[3]))
    return out


def system_method(state, why, evidence):
    """Played when the fidelity map ties the rating to the day-one runs (test characters playing the levelling path)."""
    if state == VALIDATED:
        return PLAYED if 'day-one' in why or 'day-one' in evidence else HEADLESS
    return {PROGRESS: PARTLY, SIMULATED: SIMULATED_METHOD}.get(state, NOT_TESTED)


def check_played_through(entry, state):
    """An instance is told as played through only at Complete or above, and with the day the live record was read."""
    if state != SIMULATED:
        fail('%s is marked played through but its level %s is below Complete' % (entry['slug'], entry['level']))
    if not re.fullmatch(r'\d{4}-\d\d-\d\d', str(entry['played_through'])):
        fail('%s: played_through needs the day the live record was read, not %r' % (entry['slug'], entry['played_through']))


def open_note(entry):
    still_open = entry.get('still_open') or []
    return 'Still open: ' + ' '.join(still_open) if still_open else ''


def level_token(cell):
    m = re.match(r'(\d-\d|\d\+?)', cell)
    return m.group(1) if m else None


class Derive:
    """Holds the evidence once; every item asks it for its state."""

    def __init__(self, reports=None):
        reports = REPORTS if reports is None else reports
        self.runs = lp.load_runs(reports)
        self.evidence = lp.level_evidence(reports)
        self.assembly = la.assemble(lp.segment_records(reports))  # the same rule as the testing status page
        self.rounds = lp.published_rounds(self.runs)
        counted = [rd for rd in self.rounds if rd['counts'] and rd['revision'] >= lp.BAR_MIN_REVISION]
        self.bar = lp.pooled_bar_round(counted)
        # lane -> ('full', run) | ('assembled', entry): how each lane with a confirming run is confirmed
        self.bar_lanes = lp.bar_lanes_with_assembly(self.bar, self.assembly)
        self.zones = {z[0]: z for z in fm.ZONES}
        self.instances = {e['slug']: e for e in ir.LEVELS + [ir.WORLD_BOSS]}
        self.rows = fidelity_rows()
        self.system_notes = fidelity_system_rows()
        self.coverage = lp.load_coverage(COVERAGE)
        self._lanes = {}

    def lanes(self, start, top):
        key = (start, top)
        if key not in self._lanes:
            self._lanes[key] = {(e['lane'][0], e['lane'][1]): e
                                for e in lp.lane_levelling(self.evidence, start=start, top=top, assembly=self.assembly)}
        return self._lanes[key]

    def level(self, level, band):
        s, t = band
        lanes = self.lanes(s, t)
        ok = []
        for lane, e in lanes.items():
            if level == s:
                done = e['highest'] is not None  # the start level: a run reached it
            else:
                done = (level - 1) in range(s, t) and (level - 1) not in e['missing']
            if done:
                ok.append(lane)
        if len(ok) == len(lp.LANES):
            state = VALIDATED
        elif ok:
            state = PROGRESS
        else:
            state = UNTESTED
        if state == VALIDATED:
            note = 'Reached by every class in both factions.'
        elif ok:
            note = 'Reached by some classes and factions, not yet by every one.'
        else:
            note = 'No test character has reached this level yet.'
        method = {VALIDATED: PLAYED, PROGRESS: PARTLY}.get(state, NOT_TESTED)
        return item('Level %d' % level, state, note + ' ' + method, LINKS['level'])

    def lane(self, cls, faction, band):
        e = self.lanes(*band)[(cls, faction)]
        if e['clear']:
            state = VALIDATED
            note = 'Every transition from %d to %d is evidenced by a run.' % (band[0], band[1])
        elif e['evidenced']:
            state = PROGRESS
            note = '%d of %d transitions evidenced; missing: %s.' % (
                e['evidenced'], band[1] - band[0], ', '.join('%d to %d' % (l, l + 1) for l in e['missing'][:6]) +
                (' and more' if len(e['missing']) > 6 else ''))
        else:
            state = UNTESTED
            note = 'No run has evidenced a transition in this band.'
        stamp = (e['assembled'] or e['single_run']) if e['clear'] else None
        date = stamp[0] if stamp else None
        title = '%s, %s' % (lp.class_title(cls), faction)
        return item(title, state, note, '/community/docs/levelling-%s' % cls, validated_on=date)

    def confirming(self, cls, faction):
        how, r = self.bar_lanes.get((cls, faction), (None, None))
        title = '%s, %s' % (lp.class_title(cls), faction)
        if r is None:
            return item(title, UNTESTED, 'No confirming run in the counted rounds yet.', LINKS['confirming'])
        if how == 'assembled':
            return item(title, VALIDATED,
                        'Assembled from %d segment runs that together reached level %d (bot revision %s).' % (
                            len(r['used']), la.TOP_LEVEL, r['revision']),
                        LINKS['confirming'], validated_on=lp.assembled_stamp(r)[0] or None)
        if lp.reached_target(r):
            return item(title, VALIDATED,
                        'A full run reached level %d within %s.' % (
                            lp.target_of(r), lp.fmt_span(r.get('time_budget_s'))),
                        LINKS['confirming'], validated_on=lp.report_date(r))
        return item(title, PROGRESS, 'The newest full run stopped at level %s.' % lp.level_of(r),
                    LINKS['confirming'])

    def class_clear(self, cls, band):
        """A class is levelled when both of its faction lanes are clear over the band."""
        lanes = self.lanes(*band)
        return all(lanes[(cls, f)]['clear'] for f in lp.FACTIONS)

    def klass(self, cls, band):
        """One class, from its two faction lanes: validated only when both are; in progress when either is started;
        untested when neither has evidence. The note says which faction is where."""
        exile = self.lane(cls, 'Exile', band)
        dominion = self.lane(cls, 'Dominion', band)
        return self._class_item(cls, exile, dominion, '/community/docs/levelling-%s' % cls)

    def confirming_class(self, cls):
        exile = self.confirming(cls, 'Exile')
        dominion = self.confirming(cls, 'Dominion')
        return self._class_item(cls, exile, dominion, LINKS['confirming'])

    def _class_item(self, cls, exile, dominion, link):
        state = combine_states([exile['state'], dominion['state']])
        note = 'Exile: %s. Dominion: %s.' % (LABELS[exile['state']].lower(), LABELS[dominion['state']].lower())
        dates = [it['validated_on'] for it in (exile, dominion) if it.get('validated_on')]
        validated_on = max(dates) if state == VALIDATED and dates else None
        method = {VALIDATED: PLAYED, PROGRESS: PARTLY}.get(state, NOT_TESTED)
        return item(lp.class_title(cls), state, note + ' ' + method, link, validated_on=validated_on)

    def zone(self, name):
        z = self.zones.get(name)
        if z is None:
            fail('zone %r is not in fidelity_map.ZONES' % name)
        lvl = z[2]
        # The scale's own meaning of the rating (generated into the fidelity map), not a new claim.
        return item(name, STATE_RULES['zone'][lvl],
                    'Rated %s (%s): %s' % (lvl, fs.NAMES.get(lvl, lvl), fs.ZONE.get(lvl, '')), LINKS['zone'])

    def instance(self, slug):
        e = self.instances.get(slug)
        if e is None:
            fail('instance %r is not in instance_results' % slug)
        lvl = str(e['level'])
        state = STATE_RULES['instance'][lvl]
        if e.get('played_through'):
            check_played_through(e, state)
            state = PLAYED_THROUGH
        method = {PLAYED_THROUGH: PLAYED_THROUGH_METHOD, SIMULATED: SIMULATED_METHOD, PROGRESS: PARTLY}.get(state, NOT_TESTED)
        if '-' in lvl:  # between two levels: the words of the one in between ("1-2" is told as 1+)
            low, high = lvl.split('-')
            rated = 'Rated %s to %s (between %s and %s): %s' % (low, high, fs.NAMES[low], fs.NAMES[high], fs.INSTANCE[low + '+'])
        else:
            rated = 'Rated %s (%s): %s' % (lvl, fs.NAMES.get(lvl, lvl), fs.INSTANCE.get(lvl, ''))
        note = ' '.join([rated, method, open_note(e)])
        return item(e['title'], state, note.strip(), LINKS['instance'])

    def system(self, row, fidelity_cell=None):
        cell = self.rows.get(row)
        if cell is None:
            fail('system row %r is not in the fidelity map' % row)
        tok = level_token(cell)
        if tok is None or tok not in STATE_RULES['system']:
            fail('system row %r has an unreadable level %r' % (row, cell))
        state = STATE_RULES['system'][tok]
        notes = self.system_notes.get(row)
        if notes is None:
            fail('system row %r has no fidelity-map text' % row)
        why, gap, evidence = notes
        note = ' '.join([
            system_method(state, why, evidence),
            'Rests on: ' + first_sentence(why, 'the evidence linked from this item.'),
            'Missing: ' + first_sentence(gap, 'an open issue, see the evidence linked from this item.'),
        ])
        return item(row, state, note, LINKS['system'], fidelity=tok)

    # Counts shown as facts. Computed from the same inputs, never typed.
    def facts(self):
        lanes_clear = sum(1 for cls in lp.CLASSES if self.class_clear(cls, PATH_LEVELS))
        races = {lp.race_name(r) for r in self.runs if lp.is_strict(r) and not lp.scaled(r)}
        races.discard(None)
        runs = len(glob.glob(os.path.join(REPORTS, 'day-one-*.json')))
        path_quests = self.path_quests()
        return [
            {'value': '%d of %d' % (lanes_clear, len(lp.CLASSES)), 'label': 'classes levelled from level 3 to 15 in both factions on the automated runs'},
            {'value': path_quests, 'label': 'quests per faction on the levels 1 to 15 path (Exile / Dominion)'},
            {'value': str(len(races)), 'label': 'races played through in the levelling runs'},
            {'value': '{:,}'.format(runs), 'label': 'published day-one levelling reports'},
        ]

    def path_quests(self):
        if not self.coverage:
            fail('the coverage matrix data is missing (tools/day_one/coverage.json)')
        counts = {}
        for faction in lp.FACTIONS:
            n = 0
            for q in self.coverage['quests']:
                sts = [v['status'] for lane, v in q['lanes'].items() if lane.startswith(faction + '/')]
                if any(st != 'NOT-NEEDED' for st in sts):
                    n += 1
            counts[faction] = n
        return '%s / %s' % (counts['Exile'], counts['Dominion'])


def hand_state(entry):
    state = entry.get('state', UNTESTED)
    if state not in STATES:
        fail('unknown hand state %r for %r' % (state, entry.get('title')))
    return item(entry['title'], state, entry.get('note', ''), entry.get('link'), entry.get('validated_on'))


ORDER_STATES = STATES


def build_item(entry, d):
    """An item's state and note. An item may carry `completeness` in roadmap.json: a ceiling (the highest state its
    evidence can support) and the reason. Above the ceiling the state is capped and the reason leads the note, so an
    item whose content is partly unbuilt cannot read as fully validated."""
    it = _build_item(entry, d)
    cap = entry.get('completeness')
    if cap:
        ceiling = cap['ceiling']
        if ORDER_STATES.index(it['state']) > ORDER_STATES.index(ceiling):
            it['state'] = ceiling
            it['state_label'] = LABELS[ceiling]
            it['capped'] = True
        it['note'] = ('Not complete: ' + cap['reason'] + ' ' + it['note']).strip()
    return it


def _build_item(entry, d):
    src = entry.get('source')
    if src is None:
        fail('item %r has no source' % entry.get('title'))
    kind = src['kind']
    if kind == 'level':
        return d.level(src['level'], tuple(src['band']))
    if kind == 'lane':
        return d.lane(src['class'], src['faction'], tuple(src['band']))
    if kind == 'class':
        return d.klass(src['class'], tuple(src['band']))
    if kind == 'confirming_class':
        return d.confirming_class(src['class'])
    if kind == 'confirming':
        return d.confirming(src['class'], src['faction'])
    if kind == 'zone':
        return d.zone(src['name'])
    if kind == 'instance':
        return d.instance(src['slug'])
    if kind == 'system':
        return d.system(src['row'])
    if kind == 'hand':
        return hand_state(entry)
    fail('unknown source kind %r' % kind)


STAGES = ('release', 'done', 'current', 'next', 'later', 'parallel')
STAGE_LABELS = {'done': 'Done', 'current': 'In progress', 'next': 'Next', 'later': 'Later', 'parallel': 'In parallel'}


def stage_status(ms, bar_met):
    """A milestone's status from its explicit `stage` in roadmap.json (the plan order), never from the item states.
    `release` is the release milestone: reached when the bar is met, else a release candidate."""
    stage = ms.get('stage')
    if stage not in STAGES:
        fail('milestone %r needs a stage: one of %s' % (ms['id'], ', '.join(STAGES)))
    if stage == 'release':
        return ('reached', 'Reached') if bar_met else ('release candidate', 'Release candidate, final verification')
    return stage, STAGE_LABELS[stage]


def working_on_text(milestones):
    """The banner: the one current level-track milestone and the parallel track, read from the stage fields."""
    level = [m for m in milestones if m['stage'] == 'current' and m['track'] == 'pve']
    if len(level) > 1:
        fail('more than one level-track milestone is current: %s' % ', '.join(m['id'] for m in level))
    parallel = any(m['stage'] == 'parallel' for m in milestones)
    text = ' and '.join(m['range'] for m in level)
    if parallel:
        text = (text + ', with PvP in parallel') if text else 'PvP in parallel'
    return 'We are working on: %s.' % text if text else 'We are working on: nothing in progress.'


def next_item(components):
    """The first checklist item that is not validated yet, with its component: `{title, component}`, or None."""
    for comp in components:
        for it in comp['items']:
            if it['state'] != VALIDATED:
                return {'title': it['title'], 'component': comp['name']}
    return None


def combine_states(states):
    """A class's state from its faction states: validated only when every faction is validated; in progress when any
    faction has started (or is simulated); untested only when neither has evidence."""
    if all(s == VALIDATED for s in states):
        return VALIDATED
    if any(s != UNTESTED for s in states):
        return PROGRESS
    return UNTESTED


def row_state(items):
    """A checklist row's state: the least of its items' states when every item is at least simulated; in progress when
    any item has started; else untested."""
    states = [it['state'] for it in items]
    least = min(states, key=STATES.index) if states else UNTESTED
    if STATES.index(least) >= STATES.index(SIMULATED):
        return least
    if any(s != UNTESTED for s in states):
        return PROGRESS
    return UNTESTED


def short_label(title):
    """A chip's label: a level is its number ('Level 3' is '3'); a name drops its trailing kind and level note
    ('Protogames Academy (dungeon, level 10)' is 'Protogames Academy')."""
    m = re.match(r'^Level (\d+)$', title)
    if m:
        return m.group(1)
    return re.sub(r'\s*\([^()]*\)\s*$', '', title)


def poster_rows(components):
    """One group per checklist component for the poster: its name, its row state, and every item as a chip
    `{label, title, state, link}` (the link is the item's evidence, if it has one)."""
    rows = []
    for comp in components:
        items = comp['items']
        rows.append({
            'name': comp['name'], 'state': row_state(items),
            'items': [{'label': short_label(it['title']), 'title': it['title'], 'state': it['state'],
                       'link': it.get('link'), 'note': it.get('note', '')} for it in items],
        })
    return rows


def highlights(components, names, limit=3):
    """Up to `limit` validated items of the named components, in order: the accomplishments a card teases."""
    by_name = {comp['name']: comp for comp in components}
    out = [it['title'] for name in names if name in by_name
           for it in by_name[name]['items'] if it['state'] == VALIDATED]
    return out[:limit]


def challenges(entries, d):
    """The challenge lines of a milestone. A plain string always shows; {"text", "while": "classes_unlevelled"} shows
    only while some class is not levelled from level 3 to 15 in both factions (so it goes when the evidence says so)."""
    out = []
    for e in entries:
        if isinstance(e, str):
            out.append(e)
        elif e.get('while') == 'classes_unlevelled':
            if not all(d.class_clear(cls, PATH_LEVELS) for cls in lp.CLASSES):
                out.append(e['text'])
        else:
            fail('unknown challenge condition %r' % (e,))
    return out


def build(source, d, preview=False):
    if source.get('schema') != SOURCE_SCHEMA:
        fail('roadmap.json schema must be %s' % SOURCE_SCHEMA)
    bar_met, parts = release_parts(source, d)
    if preview:
        bar_met = True
    milestones = []
    seen = set()
    for ms in source['milestones']:
        if ms['id'] in seen:
            fail('duplicate milestone %r' % ms['id'])
        seen.add(ms['id'])
        components = []
        all_items = []
        for comp in ms['components']:
            items = [build_item(e, d) for e in comp['items']]
            all_items += items
            components.append({'name': comp['name'], 'items': items})
        progress = {s: sum(1 for it in all_items if it['state'] == s) for s in STATES}
        progress['total'] = len(all_items)
        status, label = stage_status(ms, bar_met)
        if ms['id'] == source['release_milestone']:
            reached_on = release_date(d, source) if bar_met else None
        else:
            reached_on = None
            if ms['stage'] == 'done':
                reached_on = max((it.get('validated_on') or '' for it in all_items), default='') or None
        out = {
            'id': ms['id'], 'track': ms['track'], 'stage': ms['stage'], 'title': ms['title'], 'range': ms['range'],
            'status': status, 'status_label': label, 'reached_on': reached_on,
            'summary': ms['summary'], 'covers': ms['covers'], 'how_tested': ms['how_tested'],
            'challenges': challenges(ms.get('challenges', []), d), 'progress': progress, 'components': components,
        }
        out['next'] = next_item(components)
        out['highlights'] = highlights(components, ms.get('teaser_components', []))
        out['poster'] = poster_rows(components)
        if ms['id'] == source['release_milestone']:
            out['facts'] = d.facts()
            out['accomplishments_note'] = ms.get('accomplishments_note', '')
        milestones.append(out)
    focus = [m['id'] for m in milestones if m['stage'] in ('current', 'parallel')]
    release = next(m for m in milestones if m['id'] == source['release_milestone'])
    return {
        'schema': SCHEMA,
        'generated_by': 'tools/community/roadmap.py',
        'preview': preview,
        'release': {'milestone': source['release_milestone'], 'bar_met': bar_met, 'parts': parts,
                    'status': release['status'], 'label': release['status_label'],
                    'reached_on': release_date(d, source) if bar_met else None},
        'working_on': working_on_text(milestones),
        'validated_through': validated_through(milestones, source),
        'tracks': source['tracks'],
        'focus': focus,
        'milestones': milestones,
    }


def release_parts(source, d):
    lanes = d.lanes(*PATH_LEVELS)
    levelling = all(e['clear'] for e in lanes.values())
    confirming = len(d.bar_lanes) == len(lp.LANES) and all(
        how == 'assembled' or lp.reached_target(r) for how, r in d.bar_lanes.values())
    signoff = source.get('reached_signoff')
    if not isinstance(signoff, bool):
        fail('roadmap.json reached_signoff must be true or false (the maintainer\'s go)')
    parts = {'levelling': levelling, 'confirming': confirming, 'signoff': signoff}
    met = levelling and confirming and signoff
    return met, parts


def release_date(d, source=None):
    """The day the release was reached: the newest confirming run, or the day of the maintainer's sign-off
    (`reached_signed_on` in roadmap.json) when that is later."""
    dates = [lp.assembled_stamp(r)[0] if how == 'assembled' else lp.report_date(r) for how, r in d.bar_lanes.values()]
    signed = (source or {}).get('reached_signed_on')
    if signed:
        dates.append(signed)
    return max(dates) if dates else None


def validated_through(milestones, source):
    """The highest level N such that every level from the start to N is validated (the automated levels)."""
    start = source['start_level']
    levels = {}
    for ms in milestones:
        for comp in ms['components']:
            for it in comp['items']:
                m = re.match(r'Level (\d+)$', it['title'])
                if m:
                    levels[int(m.group(1))] = it['state']
    top = start - 1
    lvl = start
    while levels.get(lvl) == VALIDATED:
        top = lvl
        lvl += 1
    return {'start_level': start, 'level': top,
            'note': 'Levels %d to %d are validated by the automated runs. Levels 1 and 2 are the new player experience and are not yet in those runs.' % (start, top) if top >= start else 'No level is validated yet.'}


def load_source(path=SOURCE):
    with open(path, encoding='utf8') as f:
        return json.load(f)


def render(state):
    return json.dumps(state, indent=2, ensure_ascii=False) + '\n'


def main(argv):
    if '--explain' in argv:
        print(json.dumps(STATE_RULES, indent=2))
        return 0
    preview = '--preview-reached' in argv
    out = None
    if '--out' in argv:
        out = argv[argv.index('--out') + 1]
    try:
        d = Derive()
        state = build(load_source(), d, preview=preview)
    except RoadmapError as e:
        print('roadmap: %s' % e, file=sys.stderr)
        return 1
    text = render(state)
    if preview:
        if out is None:
            print('--preview-reached writes a preview only: give --out <file>', file=sys.stderr)
            return 2
        with open(out, 'w', encoding='utf8') as f:
            f.write(text)
        print('wrote preview %s (not committed output)' % out)
        return 0
    if '--check' in argv:
        current = open(OUT, encoding='utf8').read() if os.path.exists(OUT) else None
        if current != text:
            print('docs/community/roadmap-state.json is stale: run python3 -I tools/community/roadmap.py',
                  file=sys.stderr)
            return 1
        return 0
    with open(OUT, 'w', encoding='utf8') as f:
        f.write(text)
    print('wrote %s' % os.path.relpath(OUT, ROOT))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
