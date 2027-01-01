#!/usr/bin/env python3
"""Write docs/community/status.md: where Bezgelor stands, in plain words.

    python -I tools/status/build.py            # (re)write the page
    python -I tools/status/build.py --check    # exit 1 when the committed copy is stale

Reads the published test reports in docs/community/test-reports/:
  * the newest quest data check (coverage-audit-<date>.json): for every quest and path
    mission in the release's zones, whether the server has what it needs to run it;
  * the newest sweep of each zone (coverage-sweep-<zone>-<date>.json): a test character
    that accepts and plays each quest against a running server.
The page names no quest and quotes no game text: only zone names and counts. The same
reports give the same bytes.
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
REPORTS = os.path.join(ROOT, 'docs', 'community', 'test-reports')
OUT = os.path.join(ROOT, 'docs', 'community', 'status.md')

FACTION = {'exile': 'Exile', 'dominion': 'Dominion'}

# Data-check reason codes -> what they mean for a player, in the page's order.
# A code missing here falls into "other" (the --check run says which).
CHECK_GROUPS = [
    ('missing', 'Someone or something the quest needs is not placed in the world yet',
     ('giver_no_spawn', 'receiver_no_spawn', 'target_no_spawn', 'no_giver', 'collect_no_source')),
    ('rule', 'An objective of a kind the server does not understand yet', ('no_rule',)),
    ('few', 'Too few of the creatures or objects to use, so it can take a while', ('target_too_few_spawns',)),
    ('effect', 'A spell effect the quest relies on that the server does not run yet',
     ('quest_ability_unhandled_effect', 'activate_spell_unhandled_effect', 'activate_prereq_unhandled')),
]
RETIRED = 'accept_prereq_unsatisfiable'

# Sweep failure keys -> plain words.
SWEEP_WORDS = [
    ('accept', 'the quest could not be accepted'),
    ('achieved', 'the objectives were done but the quest did not become ready to hand in'),
    ('objective', 'an objective did not count when it was done'),
    ('item_use', 'a quest item was not used up as it should be'),
]


def newest(pattern):
    """The report matching `pattern` with the latest date in its name (YYYY-MM-DD), or None."""
    files = glob.glob(os.path.join(REPORTS, pattern))
    dated = [(m.group(0), f) for f in files if (m := re.search(r'\d{4}-\d{2}-\d{2}', os.path.basename(f)))]
    return max(dated)[1] if dated else None


def code_of(reason):
    return reason['code'] if isinstance(reason, dict) else str(reason)


def check_group(code):
    for key, _words, codes in CHECK_GROUPS:
        if code in codes:
            return key
    return 'other'


def sweep_words(key):
    for prefix, words in SWEEP_WORDS:
        if key.startswith(prefix):
            return words
    return 'something else went wrong (see the zone report)'


def build():
    audit_file = newest('coverage-audit-*.json')
    if not audit_file:
        sys.exit('no coverage-audit-*.json in %s' % REPORTS)
    audit = json.load(open(audit_file))
    zones = audit['scope']['zones']
    max_level = audit['scope']['max_level']
    quests = audit['quests']

    sweeps = {}
    for z in zones:
        f = newest('coverage-sweep-%s-*.json' % z['key'])
        if f:
            sweeps[z['key']] = (f, json.load(open(f)))

    retired = {q['id'] for q in quests if q['status'] == 'blocked'
               and all(code_of(r) == RETIRED for r in q.get('reasons', []))}
    live = [q for q in quests if q['id'] not in retired]

    out = []
    w = out.append
    w('# Where Bezgelor stands')
    w('')
    w('This page is rebuilt from our automated tests each time they are published, so it says what the tests '
      'saw, not what we hope. It covers levels 1 to %d, the end-to-end tested part of release 1.0: both factions, '
      'every class and every path. What exists beyond, and how well it is tested, is on the '
      '[roadmap](roadmap.md).' % max_level)
    w('')
    played_on = sorted({s['meta']['date'] for _f, s in sweeps.values() if s['meta'].get('date')})
    checked_on = re.search(r'\d{4}-\d{2}-\d{2}', os.path.basename(audit_file)).group(0)
    if played_on:
        span = played_on[0] if len(played_on) == 1 else '%s to %s' % (played_on[0], played_on[-1])
        w('**How old the numbers are.** The play-through below is of %s and the data check of %s. Releases after those '
          'dates have repaired quests that this page still counts as open: see the '
          '[release notes](../players/release-notes.md).' % (span, checked_on))
        w('')
    w('Two kinds of test feed it:')
    w('')
    w('* **The data check** reads every quest in these zones and asks whether the server has everything the '
      'quest needs: the person who gives it, the creatures and objects of each objective, a rule for each kind '
      'of objective and the spell effects it uses.')
    w('* **The play-through** starts a real server, makes a test character of the right faction, class and '
      'path, takes it to the quest giver and plays the quest to the hand-in, sending the messages the game '
      'client would.')
    w('')
    w('A quest that fails either is on our list below. Passing both shows that the server can run the quest, '
      'not yet that you can: the game client makes its own checks before it sends anything (whether it lets you '
      'talk to someone, click an object or use an ability), and the test character skips them. Only people '
      'playing find those, so if something in a quest won\'t respond, please tell us.')
    w('')

    ok = sum(1 for q in live if q['status'] == 'ok')
    w('## In numbers')
    w('')
    w('* **%d quests** in the release zones; the data check finds everything needed for **%d** of them.'
      % (len(live), ok))
    if retired:
        w('* %d more quests are left out: the game itself stopped offering them to characters of these levels.'
          % len(retired))
    pm = audit['summary']
    w('* **%d path missions**; the data check finds everything needed for **%d** of them.'
      % (pm['path_missions'], pm['path_missions'] - pm['path_missions_blocked']))
    runs = sum(s['summary']['runs'] for _f, s in sweeps.values())
    passed = sum(s['summary']['pass'] for _f, s in sweeps.values())
    failed = sum(s['summary']['fail'] for _f, s in sweeps.values())
    w('* The play-through covered **%d** quests: **%d** played to the end, %d stopped part way and %d were not '
      'tried (the data check had already found a gap, or another test plays them, as for the tutorial).'
      % (runs, passed, failed, runs - passed - failed))
    w('')

    w('## Zone by zone')
    w('')
    w('| Zone | Faction | Quests | Data check finds all it needs | Played to the end | Stopped part way | Not tried | Play-through |')
    w('|---|---|---:|---:|---:|---:|---:|---|')
    for z in zones:
        zq = [q for q in live if q['zone'] == z['key']]
        zok = sum(1 for q in zq if q['status'] == 'ok')
        faction = ' and '.join(FACTION.get(f, f) for f in z['factions'])
        if z['key'] in sweeps:
            f, s = sweeps[z['key']]
            slug = os.path.basename(f)[:-len('.json')]
            sm = s['summary']
            played, stopped, untried = str(sm['pass']), str(sm['fail']), str(sm['runs'] - sm['pass'] - sm['fail'])
            when = '[%s](test-reports/%s.md)' % (s['meta'].get('date', ''), slug)
        else:
            played, stopped, untried, when = '', '', '', 'not run yet'
        w('| %s | %s | %d | %d | %s | %s | %s | %s |' % (z['name'], faction, len(zq), zok, played, stopped, untried, when))
    w('')

    w('## What is not done yet')
    w('')
    w('What the data check found, by kind. A quest can be in more than one line.')
    w('')
    counts = {}
    others = set()
    for q in live:
        if q['status'] == 'ok':
            continue
        codes = {code_of(r) for r in q.get('reasons', [])}
        for o in q.get('objectives', []):
            codes |= {code_of(r) for r in o.get('reasons', [])}
        codes.discard(RETIRED)
        for g in {check_group(c) for c in codes}:
            counts[g] = counts.get(g, 0) + 1
        others |= {c for c in codes if check_group(c) == 'other'}
    for key, words, _codes in CHECK_GROUPS:
        if counts.get(key):
            w('* %s: %d quests.' % (words, counts[key]))
    if counts.get('other'):
        w('* Other gaps: %d quests.' % counts['other'])
    w('')
    reasons = {}
    for _f, s in sweeps.values():
        for r in s['summary'].get('failure_reasons', []):
            words = sweep_words(r['key'])
            reasons[words] = reasons.get(words, 0) + r['quests']
    if reasons:
        w('Where the play-through stopped:')
        w('')
        for words, n in sorted(reasons.items(), key=lambda kv: (-kv[1], kv[0])):
            w('* %s: %d quests.' % (words[0].upper() + words[1:], n))
        w('')
    w('Each zone report lists the quests one by one, with what the test character did and saw.')
    w('')

    w('## Help us find the rest')
    w('')
    w('The tests only find what they know to look for. If something in the game does not work as you remember '
      'it, or as the quest text says, please open an issue on '
      '[GitHub](https://github.com/Bezgelor/bezgelor/issues): where you were, what you did and what happened. '
      'Every report helps.')
    w('')
    w('For the release bar, the platforms and how to help test, see [testing status](testing-status.md).')
    w('')
    w('All published reports: [test reports](test-reports/README.md). Data check of %s: '
      '[report](test-reports/%s.md).'
      % (audit_file and re.search(r'\d{4}-\d{2}-\d{2}', os.path.basename(audit_file)).group(0),
         os.path.basename(audit_file)[:-len('.json')]))
    w('')
    return '\n'.join(out), sorted(others)


def main():
    text, others = build()
    if others:
        print('reason codes with no plain words (counted as "other"): %s' % ', '.join(others), file=sys.stderr)
    if '--check' in sys.argv[1:]:
        current = open(OUT).read() if os.path.exists(OUT) else ''
        if current != text:
            print('%s is stale: run python -I tools/status/build.py' % os.path.relpath(OUT, ROOT), file=sys.stderr)
            sys.exit(1)
        return
    with open(OUT, 'w') as f:
        f.write(text)
    print('wrote %s' % os.path.relpath(OUT, ROOT))


if __name__ == '__main__':
    main()
