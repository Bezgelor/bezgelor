#!/usr/bin/env python3
"""Build the community site's levelling pages from the published day-one reports.

    python3 -I tools/day_one/levelling_pages.py            # (re)write the pages
    python3 -I tools/day_one/levelling_pages.py --check    # exit 1 when a page is stale

The pages are docs/community/levelling.md (whose hand-written text stays as it is;
only the block between its markers is replaced) and one page per class under
docs/community/levelling/. The generator only counts and ranks the runs in
docs/community/test-reports/day-one-*.json; it does no analysis of its own.

Only strict runs count for the leaderboards. Each run records the bot's revision
in config.bot_revision; reports without one come from older bots. A band's latest
round is the strict runs in that band with the highest revision present, and only
those runs are ranked, awarded or totalled. Older runs stay in the class histories.
The same reports and the same files give the same bytes.
"""
import datetime
import glob
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import lane_assembly as la  # noqa: E402

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
REPORTS = os.path.join(ROOT, 'docs', 'community', 'test-reports')
DOCS = os.path.join(ROOT, 'docs', 'community')
PAGE = os.path.join(DOCS, 'levelling.md')
CLASS_DIR = os.path.join(DOCS, 'levelling')
TESTING_PAGE = os.path.join(DOCS, 'testing-status.md')
COVERAGE = os.path.join(ROOT, 'tools', 'day_one', 'coverage.json')
TESTING_START = '<!-- testing-status:generated:start -->'
TESTING_END = '<!-- testing-status:generated:end -->'

SCHEMA = 'bezgelor.day_one.v1'
START = '<!-- levelling:generated:start -->'
END = '<!-- levelling:generated:end -->'

CLASSES = ['warrior', 'engineer', 'esper', 'medic', 'spellslinger', 'stalker']
FACTIONS = ['Exile', 'Dominion']
BANDS = [(1, 15), (15, 30), (30, 50)]
DEFAULT_BAND = (1, 15)

# Tags the client puts between the words of a spell name; they are not the ability.
SPELL_TAGS = {'normal', 'dot', 'base', 'proc', 'hidden'}

BLOCKER_LABELS = {
    'quest_item_missing': 'a quest item never arrived',
    'objective_stuck': 'an objective would not count',
    'path_mission_stuck': 'a path mission would not finish',
    'teleport_failed': 'a teleport failed',
    'no_heal': 'no heal to hand',
    'unsupported_objective': "a kind of objective the bot can't do yet",
    'spell_not_known': 'a quest ability was missing',
    'gm_command_refused': 'a test command was refused',
}

PLACEHOLDER = (
    'This page is built from the published day-one run reports. The tables below are '
    'generated; the method above is written by hand.'
)

TESTING_PLACEHOLDER = (
    'This page is built from the published day-one run reports. The block below is '
    'generated; the text around it is written by hand.'
)

# The release bar's levelling lanes: every class on both factions.
LANES = [(cls, faction) for cls in CLASSES for faction in FACTIONS]

# The full automated runs start at level 3, the veteran start. Levels 1 and 2 (the New Player Experience) are played
# by short novice runs (`--start novice --target-level 3`). The bar is level 15.
START_LEVEL = 3
TARGET_LEVEL = 15


# The confirming run of a lane (part 2 of the release bar) has this budget (8 h). A round with a shorter budget
# is a regression check: it compares builds quickly and is not a confirming run.
BAR_BUDGET_S = 8 * 3600
# Bot revisions from this one on are the same test player as far as the release bar goes: the revisions after it
# changed only how the test player plays (its own bookkeeping, death handling, retreats), not what the server
# does, so a full-length run on any of them still checks the release candidate. A change that touched the server
# for players would raise this number and start the confirming runs again. Revision 13 is the first whose runs
# were taken with no player-facing server change since.
BAR_MIN_REVISION = 13


def class_title(cls):
    return cls[:1].upper() + cls[1:]


def faction_name(r):
    f = (r.get('faction') or '').lower()
    return {'exile': 'Exile', 'dominion': 'Dominion'}.get(f, r.get('faction') or '')


def race_name(r):
    return r.get('race') or 'human'


def report_date(r):
    if r.get('date'):
        return r['date']
    m = re.search(r'\d{4}-\d{2}-\d{2}', r.get('_file') or '')
    return m.group(0) if m else ''


def level_of(r):
    v = r.get('level_reached')
    if v is None:
        v = r.get('final_level')
    return v


def target_of(r):
    return r.get('target_level')


def band_of(r):
    target = target_of(r)
    if target is None:
        return None
    for band in BANDS:
        if target == band[1] or band[0] <= target < band[1]:
            return band
    return None


def band_label(band):
    # a band starts one level above the previous band's last level: 1-15, 16-30, 31-50
    return '%d\u2013%d' % ((band[0] + 1 if band[0] > 1 else band[0]), band[1])


def in_band(r, band):
    return band_of(r) == band


def is_strict(r):
    return (r.get('mode') or '').lower() == 'strict'


def bot_revision(r):
    """The bot revision that made the run, or None for a run of an older bot."""
    config = r.get('config') or {}
    v = config.get('bot_revision')
    if v is None:
        v = r.get('bot_revision')
    return v if isinstance(v, int) and not isinstance(v, bool) else None


def run_oracle(r):
    """The run's oracle setting (`config.oracle`, or the top-level field in old reports)."""
    config = r.get('config') or {}
    return config.get('oracle') if 'oracle' in config else r.get('oracle')


def level_at(r, level):
    """The first time the run reached `level`, in seconds, or None."""
    times = [l['at_s'] for l in r.get('levels') or [] if l.get('level') == level and l.get('at_s') is not None]
    return min(times) if times else None


def target_at(r):
    return level_at(r, target_of(r))


def reached_target(r):
    level = level_of(r)
    target = target_of(r)
    return level is not None and target is not None and level >= target


def deaths_value(r):
    d = r.get('deaths')
    return d if isinstance(d, int) and not isinstance(d, bool) else None


def death_cell(r):
    d = deaths_value(r)
    return '\u2014' if d is None else str(d)


def quests_completed(r):
    v = r.get('quests_completed')
    if isinstance(v, int):
        return v
    return sum(1 for q in r.get('quests') or [] if q.get('state') == 'completed')


def quests_attempted(r):
    v = r.get('quests_attempted')
    if isinstance(v, int):
        return v
    return len(r.get('quests') or [])


def kills(r):
    v = (r.get('counters') or {}).get('kills')
    return v if isinstance(v, int) else 0


def runtime(r):
    v = r.get('runtime_s')
    return v if isinstance(v, (int, float)) else 0


def fmt_span(seconds):
    """A length of time in plain words: '3 h 14 min', '45 min', '12 s'."""
    if seconds is None:
        return '\u2014'
    total = int(round(seconds))
    hours, rest = divmod(total, 3600)
    minutes, secs = divmod(rest, 60)
    parts = []
    if hours:
        parts.append('%d h' % hours)
    if minutes:
        parts.append('%d min' % minutes)
    if not parts:
        return '%d s' % secs
    return ' '.join(parts)


def fmt_hours(seconds):
    return '%.1f h' % (seconds / 3600.0)


def fmt_crit(crits, hits):
    if not hits:
        return '\u2014'
    return '%d%%' % round(100.0 * crits / hits)


def fmt_number(v):
    return '\u2014' if v is None else str(v)


def cell(text):
    """A table cell: no pipes or line breaks, so a title cannot break the table."""
    return ('' if text is None else str(text)).replace('|', '/').replace('\n', ' ').strip()


def plain_spell(name):
    """A spell name as text: the client's names carry `[AUTO-ATTACK](ct)` and the like."""
    return re.sub(r'\[([^\]]*)\](\([^)]*\))?', r'\1', name or '')


def spell_name(name, cls=None):
    """An ability's short name: no class prefix, tier or internal client tags.

    The reports name abilities like "Spellslinger - Ignite - Normal - DoT - Tier 1"
    or "Esper - Mind Burst - Tier 1"; those become "Ignite" and "Mind Burst".
    """
    parts = plain_spell(name).split(' - ')
    known = {class_title(c).lower() for c in CLASSES}
    if parts:
        first = parts[0].strip().lower()
        if (cls and first == class_title(cls).lower()) or (not cls and first in known):
            parts = parts[1:]
    parts = [p for p in parts if p.strip().lower() not in SPELL_TAGS]
    while parts and re.match(r'^Tier \d+$', parts[-1].strip(), re.I):
        parts = parts[:-1]
    return ' - '.join(parts).strip() or plain_spell(name)


def result_words(r):
    target = target_of(r)
    if reached_target(r):
        at = target_at(r)
        if at is not None:
            return 'reached %d in %s' % (target, fmt_span(at))
        return 'reached %d' % target
    level = level_of(r)
    return 'stopped at level %s' % (level if level is not None else '?')


def leaderboard_result(r):
    """A result for the class-against-class table: '15 in 3 h 14 min' or 'stopped at 13'."""
    if r is None:
        return 'not run yet'
    target = target_of(r)
    if reached_target(r):
        at = target_at(r)
        return '%d in %s' % (target, fmt_span(at)) if at is not None else str(target)
    level = level_of(r)
    return 'stopped at %s' % (level if level is not None else '?')


def bot_label(r):
    rev = bot_revision(r)
    return 'older bot' if rev is None else 'bot %d' % rev


def blocker_label(kind):
    return BLOCKER_LABELS.get(kind, (kind or '').replace('_', ' '))


def blocker_count(b):
    v = b.get('count')
    return v if isinstance(v, int) else 1


def quest_name(qid, title):
    if title:
        return title
    return 'quest %s' % qid if qid is not None else None


# ---------------------------------------------------------------- reports

def scaled(run):
    """True for a run made with the test-only time scale (config.time_scale above 1)."""
    factor = (run.get('config') or {}).get('time_scale', 1)
    return isinstance(factor, (int, float)) and factor != 1


def overkill(run):
    """True for a run made with overkill gear (config.gear): a mechanic test, not a statement about the level."""
    return (run.get('config') or {}).get('gear') == 'overkill'


def load_runs(reports_dir=REPORTS):
    """Every bezgelor.day_one.v1 report in `reports_dir`, with its file name."""
    runs = []
    for path in sorted(glob.glob(os.path.join(reports_dir, 'day-one-*.json'))):
        try:
            with open(path, encoding='utf8') as f:
                run = json.load(f)
        except (OSError, ValueError):
            continue
        if run.get('schema') != SCHEMA:
            continue
        if run.get('segment'):
            continue  # a segment of a lane is not a full run: lane_assembly puts the lane together from them (segment_records)
        if overkill(run):
            continue  # an overkill run (DAY_ONE_GEAR) shows that a mechanic works, not that it is doable at the level
        if scaled(run):
            continue  # a time-scaled run (DAY_ONE_TIME_SCALE) is a drill, never a levelling result
        run['_file'] = os.path.basename(path)
        run.setdefault('date', report_date(run))
        runs.append(run)
    return runs


def segment_records(reports_dir=REPORTS):
    """The segment reports of `reports_dir` as lane_assembly records (overkill and time-scaled runs are left out, as
    they are for full runs). Empty without any segment report."""
    out = []
    for path in sorted(glob.glob(os.path.join(reports_dir, 'day-one-*.json'))):
        try:
            with open(path, encoding='utf8') as f:
                run = json.load(f)
        except (OSError, ValueError):
            continue
        if run.get('schema') != SCHEMA or not run.get('segment') or overkill(run) or scaled(run) or not is_strict(run):
            continue
        out.append(la.from_report(run, os.path.splitext(os.path.basename(path))[0]))
    return out


def segment_cell(entry):
    """The segments of an assembled lane, each with what it did, for a table cell."""
    words = {'used': 'reached', 'counts': 'reached', 'not reached': 'stopped short'}
    parts = []
    for s in entry['segments']:
        if s['status'] == 'superseded':
            continue
        word = ('reached on bot revision %s' % s['bot_revision']) if s['status'] == 'older bot' else words[s['status']]
        parts.append('%s %s' % (la.span(s['from'], s['to']), word))
    return ', '.join(parts)


def assembly_intro(assembly):
    rev = next(iter(assembly.values()))['revision']
    return ['A lane run as segments is proven from level %d to %d when each contiguous segment covering that range has a '
            'run on the current bot revision (%s) that reached its end level; the newest such run of a segment is used. '
            'Each segment was run by a character raised to its start level by a test command. An assembled lane counts '
            'with the lanes that can level and the lanes with a confirming run.'
            % (la.START_LEVEL, la.TOP_LEVEL, rev if rev is not None else 'none recorded'), '']


def assembly_table(assembly):
    lines = ['| Class | Faction | Segments | Bot revision | Verdict |', '|---|---|---|---:|---|']
    for cls, faction in LANES:
        e = assembly.get(la.lane_name(cls, faction))
        if e:
            lines.append('| %s | %s | %s | %s | %s |' % (class_title(cls), faction, cell(segment_cell(e)),
                                                      e['revision'] if e['revision'] is not None else '\u2014', e['verdict']))
    return lines + ['']


def assembled_lanes(assembly):
    """{(class, Faction)} of the lanes of LANES that are assembled 3 to 15 from segments."""
    return {(c, f) for c, f in LANES if (assembly or {}).get(la.lane_name(c, f), {}).get('assembled')}


def assembled_words(n):
    """Words after a count of lanes with a confirming run, naming those assembled from segments (nothing for none)."""
    return ' (%d of them assembled from segments)' % n if n else ''


def assembly_lines(assembly):
    """The testing status section for lanes run as segments (nothing without any)."""
    if not assembly:
        return []
    return ['### Lanes assembled from segments', ''] + assembly_intro(assembly) + assembly_table(assembly)


def bar_lanes_with_assembly(bar_round, assembly):
    """{lane: ('full', run) | ('assembled', entry)} of the lanes with a confirming run, and how each is confirmed. A
    full run that reached the target stays the confirmation; an assembled lane replaces a full run that stopped short
    (the rule of the testing status page)."""
    out = {}
    for lane, r in ((bar_round or {}).get('lanes') or {}).items():
        out[lane] = ('full', r)
    for lane in assembled_lanes(assembly):
        if lane not in out or not reached_target(out[lane][1]):
            out[lane] = ('assembled', assembly[la.lane_name(*lane)])
    return out


def class_assembly_lines(assembly, cls):
    mine = {k: v for k, v in (assembly or {}).items() if k.endswith('-' + cls)}
    if not mine:
        return []
    return ['## Segment runs', ''] + assembly_intro(mine) + assembly_table(mine)


def runs_in(runs, band=None, cls=None):
    out = [r for r in runs if is_strict(r)]
    if band is not None:
        out = [r for r in out if in_band(r, band)]
    if cls is not None:
        out = [r for r in out if r.get('class') == cls]
    return out


def newest_run(rs):
    return max(rs, key=lambda r: (report_date(r), r['_file'])) if rs else None


def latest_round_runs(runs, band=DEFAULT_BAND):
    """The strict runs of the newest bot revision present in `band`."""
    rs = runs_in(runs, band)
    revisions = [bot_revision(r) for r in rs if bot_revision(r) is not None]
    if not revisions:
        return []
    newest = max(revisions)
    return [r for r in rs if bot_revision(r) == newest]


def round_newest(runs, band=DEFAULT_BAND):
    return newest_run(latest_round_runs(runs, band))


def round_oracle(runs, band=DEFAULT_BAND):
    r = round_newest(runs, band)
    return run_oracle(r) if r else None


def round_runs(runs, band=DEFAULT_BAND):
    """Every run of the round that has the newest run's oracle setting."""
    rr = latest_round_runs(runs, band)
    newest = newest_run(rr)
    if newest is None:
        return []
    oracle = run_oracle(newest)
    return [r for r in rr if run_oracle(r) == oracle]


def round_latest_runs(runs, band=DEFAULT_BAND):
    """The newest run of each class and faction at the round's oracle setting."""
    latest = {}
    for r in round_runs(runs, band):
        key = (r.get('class'), faction_name(r))
        cur = latest.get(key)
        if cur is None or (report_date(r), r['_file']) > (report_date(cur), cur['_file']):
            latest[key] = r
    order = {f: i for i, f in enumerate(FACTIONS)}
    return [latest[k] for k in sorted(latest, key=lambda k: (k[0] or '', order.get(k[1], len(order))))]


def class_round_runs(runs, band=DEFAULT_BAND):
    """{class: {faction: the round's newest run}} for every class."""
    groups = {cls: {} for cls in CLASSES}
    for r in round_latest_runs(runs, band):
        groups.setdefault(r.get('class'), {})[faction_name(r)] = r
    return groups


def ranking_key(item):
    cls, by_faction = item
    rs = list(by_faction.values())
    reached = [r for r in rs if reached_target(r)]
    if reached:
        times = [target_at(r) for r in reached if target_at(r) is not None]
        mean_time = sum(times) / float(len(times)) if times else float('inf')
        level_key = 0.0
    else:
        levels = [level_of(r) for r in rs if level_of(r) is not None]
        mean_level = sum(levels) / float(len(levels)) if levels else None
        mean_time = float('inf')
        level_key = -mean_level if mean_level is not None else float('inf')
    deaths = sum(deaths_value(r) or 0 for r in rs)
    return (-len(reached), mean_time, level_key, deaths, cls or '')


def leaderboard_rows(runs, band=DEFAULT_BAND):
    """Every class, ranked; a class with no run in the round is listed with 'not run yet'."""
    groups = class_round_runs(runs, band)
    return sorted(groups.items(), key=ranking_key)


def round_has_runs(runs, band=DEFAULT_BAND):
    return bool(latest_round_runs(runs, band))


# ---------------------------------------------------------------- pieces

def report_link(r, prefix=''):
    """A link to the run's published readable copy (the .md beside its .json)."""
    name = r['_file']
    if name.endswith('.json'):
        name = name[:-len('.json')]
    return '[report](%stest-reports/%s.md)' % (prefix, name)


def leaderboard_table(runs, band=DEFAULT_BAND):
    lines = [
        '| Rank | Class | Exile | Dominion | Deaths | Quests completed |',
        '|---:|---|---|---|---:|---:|',
    ]
    for i, (cls, by_faction) in enumerate(leaderboard_rows(runs, band), 1):
        rs = list(by_faction.values())
        deaths = sum(deaths_value(r) or 0 for r in rs)
        quests = sum(quests_completed(r) for r in rs)
        lines.append('| %d | %s | %s | %s | %s | %s |' % (
            i, class_title(cls or ''), leaderboard_result(by_faction.get('Exile')),
            leaderboard_result(by_faction.get('Dominion')),
            str(deaths) if rs else '\u2014', str(quests) if rs else '\u2014'))
    return lines


def award_entry(label, r, detail):
    return '* **%s:** %s (%s), %s. %s' % (
        label, class_title(r.get('class') or ''), faction_name(r), detail, report_link(r))


def awards_lines(runs, band=DEFAULT_BAND):
    rs = round_latest_runs(runs, band)
    lines = []

    fastest = [r for r in rs if reached_target(r) and target_at(r) is not None]
    if fastest:
        r = min(fastest, key=lambda r: (target_at(r), r.get('class') or '', faction_name(r),
                                       report_date(r), r['_file']))
        lines.append(award_entry('Fastest to %d' % target_of(r), r, 'in %s' % fmt_span(target_at(r))))

    killers = [r for r in rs if kills(r) > 0]
    if killers:
        r = max(killers, key=lambda r: (kills(r), r.get('class') or '', faction_name(r),
                                        report_date(r), r['_file']))
        lines.append(award_entry('Most kills', r, '%d kills' % kills(r)))

    fewest = [r for r in rs if reached_target(r) and deaths_value(r) is not None]
    if fewest:
        r = min(fewest, key=lambda r: (deaths_value(r), target_at(r) if target_at(r) is not None else float('inf'),
                                       r.get('class') or '', faction_name(r), report_date(r), r['_file']))
        lines.append(award_entry('Fewest deaths (on a run that reached %d)' % target_of(r), r,
                                 '%d deaths' % deaths_value(r)))

    questers = [r for r in rs if quests_completed(r) > 0]
    if questers:
        r = max(questers, key=lambda r: (quests_completed(r), r.get('class') or '', faction_name(r),
                                         report_date(r), r['_file']))
        lines.append(award_entry('Quest machine', r, '%d quests completed' % quests_completed(r)))

    hitters = []
    for r in rs:
        for d in r.get('damage') or []:
            if d.get('dir') == 'dealt' and d.get('kind') == 'damage' and isinstance(d.get('total'), (int, float)):
                hitters.append((d['total'], d.get('spell') or '', r))
    if hitters:
        total, spell, r = max(hitters, key=lambda e: (e[0], e[1], e[2].get('class') or '',
                                                      faction_name(e[2]), e[2]['_file']))
        detail = '%s, %d damage' % (spell_name(spell, r.get('class')), total)
        lines.append(award_entry('Hardest hitter', r, detail))

    healers = []
    for r in rs:
        healing = sum(d.get('total') or 0 for d in r.get('damage') or []
                      if d.get('dir') == 'dealt' and d.get('kind') == 'heal')
        if healing > 0:
            healers.append((healing, r))
    if healers:
        healing, r = max(healers, key=lambda e: (e[0], e[1].get('class') or '', faction_name(e[1])))
        lines.append(award_entry('Healer of the round', r, '%d healing done' % healing))

    unlucky = [r for r in rs if deaths_value(r) is not None]
    if unlucky:
        r = max(unlucky, key=lambda r: (deaths_value(r), r.get('class') or '', faction_name(r),
                                        report_date(r), r['_file']))
        lines.append(award_entry('Unluckiest', r, '%d deaths' % deaths_value(r)))
    return lines


def fun_facts_lines(runs, band=DEFAULT_BAND, prefix=''):
    rows = round_latest_runs(runs, band)
    lines = []
    if not rows:
        return ['No runs of the current bot yet, so no facts to tell.']

    damage = [(r.get('class'), d) for r in rows for d in r.get('damage') or []
              if d.get('dir') == 'dealt' and d.get('kind') == 'damage' and d.get('spell')]
    if damage:
        hits = {}
        totals = {}
        for cls, d in damage:
            key = (cls, d['spell'])
            hits[key] = hits.get(key, 0) + (d.get('hits') or 0)
            totals[key] = totals.get(key, 0) + (d.get('total') or 0)
        key = max(hits.items(), key=lambda kv: (kv[1], kv[0][1]))[0]
        lines.append('The ability that hit the most times was %s, with %d hits.' % (
            spell_name(key[1], key[0]), hits[key]))
        key = max(totals.items(), key=lambda kv: (kv[1], kv[0][1]))[0]
        lines.append('The ability that did the most damage in total was %s, with %d damage.' % (
            spell_name(key[1], key[0]), totals[key]))

    rates = {}
    for r in rows:
        cls = r.get('class')
        crits, hits = rates.get(cls, (0, 0))
        for d in r.get('damage') or []:
            if d.get('dir') == 'dealt' and d.get('kind') == 'damage':
                crits += d.get('crits') or 0
                hits += d.get('hits') or 0
        rates[cls] = (crits, hits)
    eligible = [(crits / float(hits), crits, hits, cls) for cls, (crits, hits) in rates.items() if hits >= 500]
    if eligible:
        rate, crits, hits, cls = max(eligible, key=lambda e: (e[0], e[3] or ''))
        lines.append('The best critical-hit rate was %s, at %s of %d hits.' % (
            class_title(cls or ''), fmt_crit(crits, hits), hits))

    won = {}
    for r in rows:
        for f in r.get('fights') or []:
            if f.get('outcome') == 'died' and f.get('creature') is not None:
                won[f['creature']] = won.get(f['creature'], 0) + 1
    if won:
        creature = max(won.items(), key=lambda kv: (kv[1], kv[0]))[0]
        names = {}
        for r in rows:
            for note in r.get('notes') or []:
                for cid, name in re.findall(r'creature (\d+) "([^"]+)"', note):
                    names.setdefault(int(cid), name)
        name = names.get(creature, 'creature %d' % creature)
        lines.append('%s won the most fights against the bots, %d of them.' % (name, won[creature]))

    quests = [(q.get('duration_s'), q.get('title'), r) for r in rows for q in r.get('quests') or []
              if isinstance(q.get('duration_s'), (int, float)) and q.get('title')]
    if quests:
        secs, title, r = max(quests, key=lambda e: (e[0], e[1], report_date(e[2]), e[2]['_file']))
        lines.append('The quest that took longest was %s, at %s (%s, %s).' % (
            title, fmt_span(secs), class_title(r.get('class') or ''), faction_name(r)))

    gaps = []
    for r in rows:
        levels = sorted((l for l in r.get('levels') or [] if l.get('at_s') is not None),
                        key=lambda l: (l['at_s'], l.get('level') or 0))
        for a, b in zip(levels, levels[1:]):
            gap = b['at_s'] - a['at_s']
            if gap > 0:
                gaps.append((gap, a.get('level'), b.get('level'), r))
    if gaps:
        gap, low, high, r = min(gaps, key=lambda e: (e[0], report_date(e[3]), e[3].get('class') or '',
                                                     faction_name(e[3])))
        lines.append('The fastest level-up was %s (%s), from level %s to %s in %s.' % (
            class_title(r.get('class') or ''), faction_name(r), low, high, fmt_span(gap)))

    quests_total = sum(quests_completed(r) for r in rows)
    kills_total = sum(kills(r) for r in rows)
    hours = sum(runtime(r) for r in rows)
    parts = []
    if quests_total:
        parts.append('%d quests completed' % quests_total)
    if kills_total:
        parts.append('%d creatures killed' % kills_total)
    if hours:
        parts.append('%s played' % fmt_hours(hours))
    if parts:
        lines.append('Across these runs: %s.' % ', '.join(parts))
    return lines


def band_section(runs, band):
    lines = ['## Levels %s' % band_label(band), '']
    if not runs_in(runs, band):
        lines += ['No full runs of this band yet. The [roadmap](roadmap.md) shows how far it has been tested.', '',
                  'Runs of a few levels each, where there are any, are listed as segments on the '
                  '[testing status](testing-status.md) page.', '']
        return lines

    if not round_has_runs(runs, band):
        lines += ['### Class against class', '']
        lines += ['The first round of the current bot is under way: no run has recorded a bot revision yet.', '']
        lines += ['### Fun facts from the latest runs', '']
        lines += ['No runs of the current bot yet, so no facts to tell.', '']
        return lines

    lines += ['### Leaderboard', '']
    lines += ['The latest round of the current bot, class against class.', '']
    lines += leaderboard_table(runs, band)
    lines += ['', '### Awards', '']
    awards = awards_lines(runs, band)
    lines += awards if awards else ['No run of the current bot qualifies for an award yet.']
    lines += ['', '### Fun facts from the latest runs', '']
    lines += fun_facts_lines(runs, band)
    lines += ['']
    return lines


def generated_block(runs):
    lines = []
    for band in BANDS:
        lines += band_section(runs, band)
    lines += ['## The classes', '']
    lines += ['| Class | Page | Latest report |', '|---|---|---|']
    for cls in CLASSES:
        latest = newest_run(runs_in(runs, cls=cls))
        lines.append('| %s | [%s](levelling/%s.md) | %s |' % (
            class_title(cls), class_title(cls), cls, report_link(latest) if latest else '\u2014'))
    lines.append('')
    return '\n'.join(lines)


# ---------------------------------------------------------------- class pages

def faction_latest(runs, cls, faction, band=DEFAULT_BAND):
    rs = [r for r in runs_in(runs, band, cls) if faction_name(r) == faction]
    return newest_run(rs)


def class_latest(runs, cls, band=DEFAULT_BAND):
    return newest_run(runs_in(runs, band, cls))


def class_current_runs(runs, cls, band=DEFAULT_BAND):
    """The class's runs of the newest bot revision with its latest run's budget and start."""
    latest = class_latest(runs, cls, band)
    if latest is None:
        return []
    matching = [r for r in runs_in(runs, band, cls)
                if r.get('time_budget_s') == latest.get('time_budget_s')
                and r.get('start') == latest.get('start')]
    revisions = [bot_revision(r) for r in matching if bot_revision(r) is not None]
    if not revisions:
        return []
    rev = max(revisions)
    return [r for r in matching if bot_revision(r) == rev]


def totals_table(runs, cls, band=DEFAULT_BAND):
    current = class_current_runs(runs, cls, band)
    if not current:
        return ['No runs of the current bot yet.']
    lines = ['Totals across %d %s of the current bot.' % (
        len(current), 'run' if len(current) == 1 else 'runs'), '']
    lines += [
        '| Faction | Runs | Reached %s | Mean time to it | Deaths | Quests completed | Kills | Hours played |' % (
            target_of(current[0])),
        '|---|---:|---:|---|---:|---:|---:|---:|',
    ]
    for faction in FACTIONS:
        rs = [r for r in current if faction_name(r) == faction]
        if not rs:
            lines.append('| %s | 0 | \u2014 | \u2014 | \u2014 | \u2014 | \u2014 | \u2014 |' % faction)
            continue
        reached = [target_at(r) for r in rs if reached_target(r) and target_at(r) is not None]
        mean = fmt_span(sum(reached) / float(len(reached))) if reached else '\u2014'
        deaths = [deaths_value(r) for r in rs if deaths_value(r) is not None]
        lines.append('| %s | %d | %d | %s | %s | %d | %d | %s |' % (
            faction, len(rs), len([r for r in rs if reached_target(r)]), mean,
            str(sum(deaths)) if deaths else '\u2014',
            sum(quests_completed(r) for r in rs), sum(kills(r) for r in rs),
            fmt_hours(sum(runtime(r) for r in rs))))
    return lines


def level_times_table(runs, cls, band=DEFAULT_BAND):
    latest = {f: faction_latest(runs, cls, f, band) for f in FACTIONS}
    if not any(latest.values()):
        return ['No strict run yet.']
    levels = sorted({l.get('level') for r in latest.values() if r for l in r.get('levels') or []
                     if l.get('level') is not None})
    lines = ['| Level | %s | %s |' % (FACTIONS[0], FACTIONS[1]), '|---:|---:|---:|']
    for level in levels:
        cells = [fmt_span(level_at(latest[f], level)) if latest.get(f) else '\u2014' for f in FACTIONS]
        lines.append('| %d | %s | %s |' % (level, cells[0], cells[1]))
    return lines


def blockers_lines(runs, cls, band=DEFAULT_BAND):
    lines = []
    for faction in FACTIONS:
        r = faction_latest(runs, cls, faction, band)
        if r is None:
            lines.append('**%s.** No strict run yet.' % faction)
            lines.append('')
            continue
        groups = {}
        for b in r.get('blockers') or []:
            kind = b.get('kind') or 'other'
            group = groups.setdefault(kind, {'count': 0, 'titles': []})
            group['count'] += blocker_count(b)
            name = quest_name(b.get('quest'), b.get('quest_title'))
            if name and name not in group['titles']:
                group['titles'].append(name)
        if not groups:
            lines.append('**%s.** No blockers recorded.' % faction)
            lines.append('')
            continue
        parts = []
        for kind, group in sorted(groups.items(), key=lambda kv: (-kv[1]['count'], kv[0])):
            text = '%s: %d %s' % (blocker_label(kind), group['count'],
                                  'time' if group['count'] == 1 else 'times')
            if group['titles']:
                text += ' (%s)' % ', '.join(group['titles'][:3])
            parts.append(text[:1].upper() + text[1:])
        lines.append('**%s.** %s.' % (faction, '. '.join(parts)))
        lines.append('')
    return lines


def ability_tables(runs, cls, band=DEFAULT_BAND):
    lines = []
    for faction in FACTIONS:
        r = faction_latest(runs, cls, faction, band)
        if r is None:
            continue
        entries = [d for d in r.get('damage') or []
                   if d.get('dir') == 'dealt' and d.get('kind') in ('damage', 'heal') and d.get('spell')]
        lines.append('**%s**' % faction)
        lines.append('')
        if not entries:
            lines.append('This run recorded no ability use.')
            lines.append('')
            continue
        lines.append('| Spell | Kind | Hits | Crit rate | Total |')
        lines.append('|---|---|---:|---:|---:|')
        for d in sorted(entries, key=lambda d: (-(d.get('total') or 0), d.get('spell') or '')):
            lines.append('| %s | %s | %d | %s | %d |' % (
                cell(spell_name(d.get('spell'), cls)), 'heal' if d.get('kind') == 'heal' else 'damage',
                d.get('hits') or 0, fmt_crit(d.get('crits') or 0, d.get('hits') or 0),
                d.get('total') or 0))
        lines.append('')
    return lines


def history_table(runs, cls, prefix='../'):
    rs = [r for r in runs if r.get('class') == cls]
    rs = sorted(rs, key=lambda r: (report_date(r), r['_file']), reverse=True)
    lines = [
        '| Date | Bot | Commit | Faction | Race | Mode | Time budget | Result | Level | Deaths | Quests | Blockers | Report |',
        '|---|---|---|---|---|---|---|---|---:|---:|---:|---:|---|',
    ]
    for r in rs:
        lines.append('| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %d | %d | %s |' % (
            report_date(r), bot_label(r), cell((r.get('commit') or '')[:8]), faction_name(r), race_name(r),
            r.get('mode') or '', fmt_span(r.get('time_budget_s')), result_words(r),
            fmt_number(level_of(r)), death_cell(r), quests_completed(r),
            len(r.get('blockers') or []), report_link(r, prefix)))
    return lines


def class_records_lines(runs, cls, band=DEFAULT_BAND):
    rs = class_current_runs(runs, cls, band)
    if not rs:
        return ['No runs of the current bot, so no records yet.']
    reached = [r for r in rs if reached_target(r) and target_at(r) is not None]
    target = target_of(rs[0])
    lines = ['* **Best time to %d:** ' % target]
    if reached:
        r = min(reached, key=lambda r: (target_at(r), report_date(r), faction_name(r), r['_file']))
        lines[0] += '%s (%s) on %s, in %s. %s' % (
            class_title(cls), faction_name(r), report_date(r), fmt_span(target_at(r)), report_link(r, '../'))
    else:
        lines[0] += 'no run of the current bot has reached it yet.'

    missed = [r for r in rs if not reached_target(r) and level_of(r) is not None]
    if missed:
        r = max(missed, key=lambda r: (level_of(r), report_date(r), faction_name(r), r['_file']))
        lines.append('* **Best level when it never reached %d:** %d (%s) on %s. %s' % (
            target_of(r), level_of(r), faction_name(r), report_date(r), report_link(r, '../')))
    else:
        lines.append('* **Best level when it never reached %d:** every run of the current bot reached it.' % target)
    return lines


def recurring_lines(runs, cls, band=DEFAULT_BAND):
    rs = class_current_runs(runs, cls, band)
    if not rs:
        return ['No runs of the current bot, so nothing has come back yet.']
    seen = {}
    for r in rs:
        keys = set()
        for b in r.get('blockers') or []:
            name = quest_name(b.get('quest'), b.get('quest_title'))
            if name:
                keys.add((b.get('kind') or 'other', name))
        for key in keys:
            seen.setdefault(key, []).append(r)
    recurring = [(key, rs2) for key, rs2 in seen.items() if len(rs2) >= 2]
    if not recurring:
        return ['Nothing has come back in two runs of the current bot yet.']
    recurring.sort(key=lambda item: (-len(item[1]), item[0][0], item[0][1]))
    lines = ['| Blocker | Quest | Runs |', '|---|---|---:|']
    for (kind, name), rs2 in recurring:
        lines.append('| %s | %s | %d |' % (cell(blocker_label(kind)), cell(name), len(rs2)))
    return lines


def class_page(runs, cls, band=DEFAULT_BAND, assembly=None):
    lines = [
        '<!-- Generated by python3 -I tools/day_one/levelling_pages.py. Do not edit by hand. -->',
        '',
        '# %s' % class_title(cls),
        '',
        'Every run of the %s in the day-one test, and what its latest runs did. Only strict runs count '
        'for the leaderboards; fast runs, which use a test command to raise the level, are listed in the '
        'history and never ranked. The totals and records use the current bot only; older runs stay in the '
        'history, marked "older bot".' % class_title(cls).lower(),
        '',
        '## Current bot in levels %s' % band_label(band),
        '',
    ]
    lines += totals_table(runs, cls, band)
    lines += ['', '## Time to each level', '']
    lines += level_times_table(runs, cls, band)
    lines += ['', '## What stopped it', '']
    lines += blockers_lines(runs, cls, band)
    lines += ['## Abilities', '']
    lines += ability_tables(runs, cls, band)
    if lines[-1] != '':
        lines.append('')
    lines += ['## History', '']
    lines += history_table(runs, cls)
    seg = class_assembly_lines(assembly, cls)
    if seg:
        lines += [''] + seg[:-1]
    lines += ['', '## Records', '']
    lines += class_records_lines(runs, cls, band)
    lines += ['', '## What keeps coming back', '']
    lines += recurring_lines(runs, cls, band)
    lines += ['', '[All classes and their leaderboards](../levelling.md)', '']
    return '\n'.join(lines)


# ---------------------------------------------------------------- testing status

def lane_runs(runs, band=DEFAULT_BAND):
    """{(class, faction): the round's newest run} for each lane that ran in the round."""
    return {(r.get('class'), faction_name(r)): r for r in round_latest_runs(runs, band)}


def long_date(iso):
    """'2026-10-24' as '24 October 2026'; the text as it is when it is not an ISO date."""
    try:
        return datetime.date.fromisoformat(iso).strftime('%d %B %Y').lstrip('0')
    except (TypeError, ValueError):
        return iso or '\u2014'


def published_rounds(runs, band=DEFAULT_BAND):
    """One entry per bot revision, oldest first: its newest run of each lane, its time budget as the
    reports record it (`time_budget_s`) and whether it counts toward the release bar."""
    by_revision = {}
    for r in runs_in(runs, band):
        rev = bot_revision(r)
        if rev is not None:
            by_revision.setdefault(rev, []).append(r)
    rounds = []
    for rev in sorted(by_revision):
        latest = {}
        for r in by_revision[rev]:
            key = (r.get('class'), faction_name(r))
            cur = latest.get(key)
            if cur is None or (report_date(r), r['_file']) > (report_date(cur), cur['_file']):
                latest[key] = r
        lane_rs = list(latest.values())
        budgets = sorted({r.get('time_budget_s') for r in lane_rs if r.get('time_budget_s') is not None})
        dates = sorted(report_date(r) for r in lane_rs)
        rounds.append({
            'revision': rev, 'lanes': latest, 'budgets': budgets,
            'first': dates[0], 'last': dates[-1],
            'reached': sum(1 for lane in LANES if lane in latest and reached_target(latest[lane])),
            'counts': bool(budgets) and min(budgets) >= BAR_BUDGET_S,
        })
    return rounds


def pooled_bar_round(counted):
    """The confirming runs as one round: the newest full-length run of each lane across the counted bot revisions
    (see BAR_MIN_REVISION). None when no round counts."""
    if not counted:
        return None
    latest = {}
    for rd in counted:
        for lane, r in rd['lanes'].items():
            cur = latest.get(lane)
            if cur is None or (report_date(r), r['_file']) > (report_date(cur), cur['_file']):
                latest[lane] = r
    revs = sorted(rd['revision'] for rd in counted)
    return {'revision': revs[-1], 'revisions': revs, 'lanes': latest,
            'reached': sum(1 for lane in LANES if lane in latest and reached_target(latest[lane]))}


def revisions_words(revs):
    return ('bot revision %d' % revs[0]) if len(revs) == 1 else ('bot revisions %d to %d' % (revs[0], revs[-1]))


def load_coverage(path=COVERAGE):
    """The coverage matrix data (tools/day_one/coverage.json), or None when it is not there."""
    if not os.path.exists(path):
        return None
    with open(path, encoding='utf8') as f:
        return json.load(f)


def coverage_standing(coverage):
    """The counts the release bar's part 1 reports, from the coverage matrix data: completed, stuck and total cells
    (all, and per faction) and the lanes whose every cell is completed. None without data."""
    if not coverage:
        return None
    totals = coverage['totals']
    lane_cells = {}
    for q in coverage['quests']:
        for lane, v in q['lanes'].items():
            if v['status'] != 'NOT-NEEDED':
                lane_cells.setdefault(lane, []).append(v['status'])
    done = sum(1 for sts in lane_cells.values() if all(st == 'COMPLETED' for st in sts))
    return {
        'completed': totals['all']['COMPLETED'], 'stuck': totals['all']['ATTEMPTED-STUCK'],
        'total': totals['all']['total'],
        'factions': [(f, totals['factions'][f]['COMPLETED'], totals['factions'][f]['total']) for f in FACTIONS],
        'lanes_done': done, 'lanes': len(LANES),
    }


def bug_budget_counts(coverage):
    """{faction: number of quests} for the bug budget, from the coverage matrix data: a quest counts for a faction when
    one of its classes has the quest attempted and stuck and none of them has completed it. None without data."""
    if not coverage:
        return None
    out = {f: 0 for f in FACTIONS}
    for q in coverage['quests']:
        for faction in FACTIONS:
            states = [v['status'] for lane, v in q['lanes'].items() if lane.startswith(faction + '/')]
            if 'COMPLETED' not in states and 'ATTEMPTED-STUCK' in states:
                out[faction] += 1
    return out


def level_evidence(reports_dir=REPORTS, ledger=None):
    """The runs that can evidence level transitions: every strict day-one report in `reports_dir` (overkill runs
    included, time-scaled runs are dropped later by lane_levelling) and the digests of the coverage ledger that
    carry their levels, in the shape of a report."""
    out = []
    for path in sorted(glob.glob(os.path.join(reports_dir, 'day-one-*.json'))):
        try:
            with open(path, encoding='utf8') as f:
                run = json.load(f)
        except (OSError, ValueError):
            continue
        if run.get('schema') == SCHEMA:
            out.append(run)
    if ledger is None:
        ledger = os.path.join(ROOT, 'tools', 'day_one', 'coverage_runs.json')
    if os.path.exists(ledger):
        with open(ledger, encoding='utf8') as f:
            for d in json.load(f).get('runs') or []:
                if d.get('levels'):
                    out.append({'class': d.get('class'), 'faction': d.get('faction'), 'mode': 'strict',
                                'levels': [{'level': l} for l in d['levels']], 'date': d.get('date'),
                                'config': {'gear': d.get('gear'), 'bot_revision': d.get('bot_revision')}})
    return out


def run_levels(r):
    """The set of levels a run reached, and the level it started at (None for a run without a levels list)."""
    levels = {l.get('level') for l in r.get('levels') or []
              if isinstance(l, dict) and isinstance(l.get('level'), int) and not isinstance(l.get('level'), bool)}
    return levels, (min(levels) if levels else None)


def assembled_stamp(entry):
    """(date, bot revision) of an assembled lane: the date of its newest used segment, as for a single run."""
    used = set(entry['used'])
    dates = [(s['when'] or '').split('|')[0] for s in entry['segments'] if (s['from'], s['to']) in used and s['status'] == 'used']
    return (max(dates) if dates else '', entry.get('revision') or 0)


def lane_levelling(reports, start=START_LEVEL, top=TARGET_LEVEL, assembly=None):
    """Part 1 of the release bar: for each lane of LANES, which level transitions (level L to L + 1, for L from `start`
    up to `top` - 1) a run evidences. Reports made with the test-only time scale never count, nor do fast runs (a test
    command raises their level); a run that starts at a level (a drill) does not evidence the transition into it. A
    transition has `levelling` evidence when a run with levelling gear made it (also reports that predate the gear
    modes) and `overkill` evidence when only runs with overkill gear did. A lane is clear when no transition is missing.
    Returns one dict per lane: lane, start, highest (the highest evidenced level, None without a run), missing (the
    levels L), evidenced (how many transitions), overkill_only (the levels L), clear and runs. A lane assembled from segments (`assembly`, see lane_assembly.py) has every transition
    from la.START_LEVEL to la.TOP_LEVEL evidenced with levelling gear, so a band inside that range is clear for it
    (a band that reaches below it, the first levels, is not: segments start at level 3)."""
    gears = {lane: {} for lane in LANES}
    runs = {lane: 0 for lane in LANES}
    latest = {lane: None for lane in LANES}
    single = {lane: None for lane in LANES}
    seg_stamp = {lane: None for lane in LANES}
    for r in reports:
        lane = (r.get('class'), faction_name(r))
        if lane not in gears or scaled(r) or (r.get('mode') or 'strict').lower() != 'strict':
            continue
        levels, first = run_levels(r)
        if first is None:
            continue
        runs[lane] += 1
        stamp = (str(r.get('date') or report_date(r) or ''), bot_revision(r) or 0)
        if latest[lane] is None or stamp > latest[lane]:
            latest[lane] = stamp
        gear = 'overkill' if overkill(r) else 'levelling'
        if first <= start and all(l in levels for l in range(start, top + 1)):
            # one run that made the whole climb from the start level to the top
            if single[lane] is None or stamp > single[lane]:
                single[lane] = stamp
        for level in range(start, top):
            if level + 1 in levels and level + 1 != first:
                if gear == 'levelling' or level not in gears[lane]:
                    gears[lane][level] = gear
    out = []
    assembled = assembled_lanes(assembly)
    for lane in LANES:
        ev = gears[lane]
        if lane in assembled and start >= la.START_LEVEL and top <= la.TOP_LEVEL:
            for l in range(start, top):
                ev[l] = 'levelling'
            runs[lane] += 1
            stamp = assembled_stamp(assembly[la.lane_name(*lane)])
            if latest[lane] is None or stamp > latest[lane]:
                latest[lane] = stamp
            seg_stamp[lane] = stamp  # not a single run: "newest full climb" stays the newest single run
        missing = [l for l in range(start, top) if l not in ev]
        highest = max([l + 1 for l in ev]) if ev else (start if runs[lane] else None)
        out.append({'lane': lane, 'start': start, 'highest': highest, 'missing': missing,
                    'evidenced': len(ev), 'overkill_only': [l for l in sorted(ev) if ev[l] == 'overkill'],
                    'clear': not missing, 'runs': runs[lane], 'latest': latest[lane], 'single_run': single[lane],
                    'assembled': seg_stamp[lane]})
    return out


def transitions_words(levels):
    """[7, 9] as '7 to 8, 9 to 10'."""
    return ', '.join('%d to %d' % (l, l + 1) for l in levels)


def gear_words(entry):
    """The gear label of a lane's evidence: 'levelling', 'overkill (mechanic works)' or the two mixed."""
    only = entry['overkill_only']
    if not entry['evidenced']:
        return '\u2014'
    if len(only) == entry['evidenced']:
        return 'overkill (mechanic works)'
    if only:
        return 'levelling; overkill (mechanic works) for %s' % transitions_words(only)
    return 'levelling'


def latest_words(entry):
    """The newest run behind a lane's evidence: its date and bot revision ('2026-10-25, bot 11')."""
    stamp = entry.get('latest')
    if not stamp:
        return '\u2014'
    date, rev = stamp
    return '%s%s' % (date or 'undated', ', bot %d' % rev if rev else '')


def budget_words(budgets):
    return ' / '.join(fmt_span(b) for b in budgets) if budgets else '\u2014'


def date_span(first, last):
    return long_date(first) if first == last else '%s to %s' % (long_date(first), long_date(last))


SIGNOFF = os.path.join(DOCS, 'release-signoff.json')


def load_signoff(path=None):
    """The recorded sign-off of release conditions 3 and 4 (release-signoff.json): {key: {met, date}}, or {}."""
    try:
        with open(path or SIGNOFF, encoding='utf-8') as f:
            data = json.load(f)
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def signoff_words(signoff, key):
    """'Met, recorded by the maintainers on 28 November 2026.' when KEY is signed off, else the not-recorded line."""
    e = signoff.get(key)
    if isinstance(e, dict) and e.get('met') is True and e.get('date'):
        return 'Met, recorded by the maintainers on %s.' % long_date(e['date'])
    return 'not yet recorded on this page.'


def testing_status_block(runs, band=DEFAULT_BAND, coverage=None, evidence=None, assembly=None, signoff=None):
    """The generated part of testing-status.md: the state, the bar and the lane table. `coverage` is the
    coverage matrix data (see load_coverage); `evidence` the reports behind part 1 (see level_evidence), by default
    `runs`."""
    signoff = signoff or {}
    rr = latest_round_runs(runs, band)
    lines = []
    if not rr:
        lines += ['No round of the current bot has been published yet, so no lane has a result.', '']
        return lines + assembly_lines(assembly)

    newest = newest_run(rr)
    lanes = lane_runs(runs, band)
    total = len(LANES)
    reached = [lane for lane in LANES if lane in lanes and reached_target(lanes[lane])]
    date = long_date(report_date(newest))
    budget = fmt_span(newest.get('time_budget_s'))
    target = target_of(newest)

    rounds = published_rounds(runs, band)
    latest_round = rounds[-1]
    counted = [rd for rd in rounds if rd['counts'] and rd['revision'] >= BAR_MIN_REVISION]
    bar_round = pooled_bar_round(counted)
    bar_hours = fmt_span(BAR_BUDGET_S)

    levelling = lane_levelling(runs if evidence is None else evidence, assembly=assembly)
    assembled = assembled_lanes(assembly)
    clear = sum(1 for e in levelling if e['clear'])
    budget_counts = bug_budget_counts(coverage)
    confirmed = bar_round['reached'] if bar_round else 0
    unrun = total - len(bar_round['lanes']) if bar_round else total
    below = len(bar_round['lanes']) - bar_round['reached'] if bar_round else 0
    # A lane assembled from segments (lane_assembly.py) is a lane with a confirming run: it adds to the lanes that
    # reached the level, takes a lane out of "not yet run" or "stopped below", and is named in the counts.
    full_reached = {lane for lane in LANES if bar_round and lane in bar_round['lanes'] and reached_target(bar_round['lanes'][lane])}
    extra = assembled - full_reached
    if extra:
        in_round = set(bar_round['lanes']) if bar_round else set()
        confirmed += len(extra)
        unrun -= len(extra - in_round)
        below -= len(extra & in_round)
    first, last = START_LEVEL, TARGET_LEVEL

    lines += ['Strict runs of the current bot, one per lane. The latest round used a time budget of %s per lane. '
              'The newest run is dated %s.' % (budget, date), '']
    state = ['%d of %d lanes can level from level %d to %d' % (clear, total, first, last),
             '%d of %d lanes have a confirming run that reached level %d within %s%s' % (
                 confirmed, total, target, bar_hours, assembled_words(len(extra)))]
    met = (clear == total and confirmed == total and signoff_words(signoff, 'no_blockers').startswith('Met')
           and signoff_words(signoff, 'manual_retest').startswith('Met'))
    lines += ['**State:** release 1.0 is %s. ' % ('met' if met else 'not yet met') + '; '.join(state) + '.', '']

    lines += ['### The release bar for 1.0', '',
              'Release 1.0 is met when each of the four parts below is true. A bug budget, reported after them, is '
              'information and not a condition.', '']
    # Part 1: levelling.
    lines += ['**1. Levelling.** Every class of both factions can get from the start level to level %d. For each of the '
              '%d lanes (%d classes on %d factions) there is evidence of every level transition, from level L to level '
              'L + 1 for every L from the start level up to %d, from full runs or from drills. A lane is clear when all '
              'its transitions are evidenced. Runs made with the test-only time scale never count. A transition that '
              'only a run with overkill gear made is shown as "mechanic works": it counts toward clearing the lane, '
              'and the table says which transitions have no evidence at level. A stuck main-story quest, or a quest '
              'that is the only way forward in a level band, appears here as a gap: a transition that no run could '
              'make.' % (last, total, len(CLASSES), len(FACTIONS), last - 1), '',
              'The evidence is pooled across runs of all bot versions, and the newest run behind each lane is shown; the confirming runs (part 2) check the release candidate itself. '
              'The full runs start at level %d, the veteran start, so this part measures levels %d to %d. Levels 1 and 2 '
              '(the New Player Experience) are played by short separate runs of a new level 1 character of each class '
              'and faction up to level %d; they are on the roadmap and in the level pages.' % (first, first, last, first), '']
    whole = sum(1 for e in levelling if e.get('single_run'))
    lines += ['**Where it stands:** %d of %d lanes can level from level %d to %d on the pooled evidence; %d of %d have '
              'done the whole climb in a single run (the newest of those is dated in the table below). %s' % (
                  clear, total, first, last, whole, total,
                  'Met on the pooled evidence; the confirming runs in part 2 check it on the release candidate.'
                  if clear == total else 'Not yet met.'), '']
    lines += ['| Class | Faction | Start level | Highest evidenced level | Missing transitions | Gear of the evidence '
              '| Latest evidence | Newest full climb | Lane |', '|---|---|---:|---:|---|---|---|---|---|']
    for e in levelling:
        cls, faction = e['lane']
        lines.append('| %s | %s | %d | %s | %s | %s | %s | %s | %s |' % (
            class_title(cls), faction, e['start'], e['highest'] if e['highest'] is not None else '—',
            transitions_words(e['missing']) or 'none', gear_words(e), latest_words(e), latest_words({'latest': e.get('single_run')}), 'clear' if e['clear'] else 'not yet'))
    lines += ['']
    # Part 2: the confirming runs.
    lines += ['**2. Confirming runs.** Each of the %d levelling lanes (%d classes on %d factions) then has one full '
              'run that reaches level %d within a time budget of %s, at the final release candidate. A lane that does '
              'not is acceptable only when each miss is attributed, with evidence, to the test bot, the test hosts or '
              'the time budget, never to the game and never left unexplained. Runs with a shorter budget, such as the '
              '%s regression check, do not count toward this part.' % (
                  total, len(CLASSES), len(FACTIONS), target, bar_hours, fmt_span(4 * 3600)), '']
    if bar_round is None:
        lines += ['**Where it stands:** %d of %d lanes have a confirming run%s. No published round has a budget of at '
                  'least %s. %s' % (confirmed, total, assembled_words(len(extra)), bar_hours,
                                    'Met.' if confirmed == total else 'Not yet met.'), '']
    else:
        met = confirmed == total
        lines += ['**Where it stands:** %d of %d lanes have a confirming run that reached level %d (%s, '
                  'budget of at least %s)%s. %s%s%s' % (
                      confirmed, total, target, revisions_words(bar_round['revisions']), bar_hours,
                      assembled_words(len(extra)),
                      'Met.' if met else 'Not yet met.',
                      ' %d lane(s) are not yet run.' % unrun if unrun else '',
                      ' %d lane(s) stopped below level %d and are not yet attributed to the test bot, the test hosts '
                      'or the time budget.' % (below, target) if below else ''), '']
    lines += ['**3. No blockers.** No open priority-one server bug, and no stuck quest that is the main story or the '
              'only way forward in a level band. The second condition is covered by part 1, where it shows as a lane '
              'gap.', '',
              '**Where it stands:** %s' % signoff_words(signoff, 'no_blockers'), '',
              "**4. Manual retest.** The maintainers' manual client retest of quests, combat and travel is clean.",
              '',
              '**Where it stands:** %s' % signoff_words(signoff, 'manual_retest'), '']
    lines += ['**Bug budget (information, not a condition).** The number of quests on the 1 to 15 path that are '
              'attempted and stuck in the [coverage matrix](coverage-matrix.md) and that no run has completed, per '
              'faction. The matrix lists them under "Known broken quests (bug budget)". The matrix itself is detailed '
              'evidence and is not the release bar.', '']
    if budget_counts:
        lines += ['**Where it stands:** %s; %d in all.' % (
            '; '.join('%s %d' % (f, budget_counts[f]) for f in FACTIONS), sum(budget_counts.values())), '']
    else:
        lines += ['**Where it stands:** the coverage matrix is not available to this page.', '']

    lines += ['### Published rounds', '',
              'A round is one bot revision, with its newest run of each lane. Only a round with a time budget of at '
              'least %s counts as a confirming run (part 2); a shorter round is a regression check for comparing '
              'builds.' % bar_hours,
              '', '| Bot revision | Dates | Lanes run | Time budget | Lanes at level %d | Confirming run |' % target,
              '|---:|---|---:|---|---:|---|']
    for rd in reversed(rounds):
        lines.append('| %d | %s | %d | %s | %d | %s |' % (
            rd['revision'], date_span(rd['first'], rd['last']), len(rd['lanes']), budget_words(rd['budgets']),
            rd['reached'], 'yes' if rd['counts'] else 'no, regression check'))
    lines += ['']

    lines += ['### Lanes in the latest round', '',
              'Time budget %s per lane%s.' % (budget, '' if latest_round['counts'] else ', regression check'), '']
    lines += ['| Class | Faction | Result | Time to %d | Blockers recorded | Report |' % target,
              '|---|---|---|---:|---:|---|']
    for cls, faction in LANES:
        r = lanes.get((cls, faction))
        if r is None:
            lines.append('| %s | %s | not run in this round | \u2014 | \u2014 | \u2014 |' % (
                class_title(cls), faction))
            continue
        at = target_at(r) if reached_target(r) else None
        lines.append('| %s | %s | %s | %s | %d | %s |' % (
            class_title(cls), faction, cell(result_words(r)), fmt_span(at) if at is not None else '\u2014',
            sum(blocker_count(b) for b in r.get('blockers') or []), report_link(r, '')))
    lines.append('')
    lines += assembly_lines(assembly)
    return lines


# ---------------------------------------------------------------- files

def render_block(existing, block, start, end, default_text):
    """`existing` with the text between `start` and `end` replaced by `block`."""
    if existing is None:
        existing = ('%s\n\n%s\n\n%s\n' % (default_text, start, end))
    pattern = re.compile(r'(%s)(.*?)(%s)' % (re.escape(start), re.escape(end)), re.S)
    if not pattern.search(existing):
        existing = existing.rstrip('\n') + '\n\n' + start + '\n\n' + end + '\n'
    replacement = start + '\n\n' + block.strip('\n') + '\n\n' + end
    return pattern.sub(lambda _m: replacement, existing, count=1)


def render_levelling(existing, block):
    """`existing` with the text between the markers replaced by `block`."""
    return render_block(existing, block, START, END,
                        '# How we test levelling\n\n%s' % PLACEHOLDER)


def build(reports_dir=REPORTS):
    """{absolute path: contents} for every levelling page."""
    runs = load_runs(reports_dir)
    assembly = la.assemble(segment_records(reports_dir))
    block = generated_block(runs)
    existing = open(PAGE, encoding='utf8').read() if os.path.exists(PAGE) else None
    out = {PAGE: render_levelling(existing, block)}
    testing = open(TESTING_PAGE, encoding='utf8').read() if os.path.exists(TESTING_PAGE) else None
    out[TESTING_PAGE] = render_block(testing, '\n'.join(testing_status_block(runs, coverage=load_coverage(), evidence=level_evidence(), assembly=assembly, signoff=load_signoff())), TESTING_START, TESTING_END,
                                     '# Testing status\n\n%s' % TESTING_PLACEHOLDER)
    for cls in CLASSES:
        out[os.path.join(CLASS_DIR, '%s.md' % cls)] = class_page(runs, cls, assembly=assembly)
    return out


def main(argv):
    pages = build()
    if '--check' in argv[1:]:
        stale = []
        for path, text in pages.items():
            current = open(path, encoding='utf8').read() if os.path.exists(path) else None
            if current != text:
                stale.append(os.path.relpath(path, ROOT))
        if stale:
            print('stale levelling pages: %s' % ', '.join(stale), file=sys.stderr)
            print('run python3 -I tools/day_one/levelling_pages.py to rebuild them', file=sys.stderr)
            return 1
        return 0
    for path, text in pages.items():
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w', encoding='utf8') as f:
            f.write(text)
        print('wrote %s' % os.path.relpath(path, ROOT))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
