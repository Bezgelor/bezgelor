#!/usr/bin/env python3
"""The level a challenge's medals are paid by (apps/bezgelor_data/priv/data/designed_challenge_levels.json).

    python3 -I tools/research/challenge_levels.py           write the file, and say how near the rule comes to the recordings
    python3 -I tools/research/challenge_levels.py --check   fail when the file is not what this script writes

Bronze of three medals pays (minutes of the time limit) x level^2 / 8 copper, silver 3 and gold 12 times that; two medals pay 4 and 12 times,
a single one 16 times it (BezgelorWorld.PublicEvent.Rewards). The level stands in no client table. For the challenges in READ it follows
from the money in the chat of a retail recording. For the others it is estimated from the creatures at the challenge's place: the median of
their middle levels within 80 m of the challenge's indicator (150 m when fewer than three stand there), rounded up. A capital's guards say
nothing about its challenges, so there the recorded challenge of the same city stands for the others. Housing challenges, those without a
place and those with fewer than three creatures with a level of their own within 150 m of it are left out: they are paid by the player's level.

Needs the client's tables (BEZGELOR_DATA_DIR, else ~/.local/share/bezgelor/data) and priv/data/creature_spawns.json. Run it again when that
file changes.
"""
import json
import math
import os
import statistics
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PRIV = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
OUT = os.path.join(PRIV, 'designed_challenge_levels.json')
TABLES = os.environ.get('BEZGELOR_DATA_DIR') or os.path.expanduser('~/.local/share/bezgelor/data')

HOUSING_ZONE = 1480
CAPITALS = {122: 1002, 2191: 710}  # Thayd, Illium: the recorded challenge of each
NEAR, FAR, ENOUGH = 80, 150, 3

# id: (level, what the chat said, video, second, date)
READ = {
    50: (21, '2 silver 75, 8 silver 26, 33 silver 7 copper; 130, 260, 390 experience', 'bMhf3yv4yYI', 1636, '2018-11-28'),
    105: (5, '2 silver 50 copper; 20 experience', '8erG0E3TwxI', 1805, '2018-11-21'),
    107: (5, '2 silver 50 copper; 20 experience', '8erG0E3TwxI', 2648, '2018-11-21'),
    117: (8, '6 silver 40 copper; 30 experience', 'xBaVscrTvhg', 1868, '2018-11-22'),
    119: (13, 'silver 95 copper; 120 experience', 'sVtq91ypp1s', 5390, '2018-11-23'),
    154: (15, '56 copper, 1 silver 68, 6 silver 75; 70, 140, 210 experience', 'jraZCSa5L7s', 2060, '2018-11-26'),
    172: (15, '1 silver 12, 3 silver 37 copper; 70, 140 experience', 'zu0BlT9GGKI', 302, '2018-11-26'),
    182: (23, '2 silver 64, 7 silver 93 copper; 200, 400 experience', 'docx-U2J2H0', 559, '2018-12-02'),
    185: (21, '1 silver 65, 4 silver 96, 19 silver 84 copper; 130, 260, 390 experience', 'f94Z51rNdSU', 458, '2018-11-28'),
    211: (23, '1 silver 98 copper; 200 experience', 'bKAnlVVyyy8', 1529, '2018-12-02'),
    213: (23, '1 silver 98 copper; 200 experience', 'bKAnlVVyyy8', 1489, '2018-12-02'),
    263: (25, 'silver 400 experience; gold 28 silver 12 copper, 600 experience', 'uueIsInCGe8', 1927, '2018-10-28'),
    286: (25, '2 silver 34, 7 silver 3, 28 silver 12 copper; 200, 400, 600 experience', 'iL367Ypmmvw', 2965, '2018-12-02'),
    439: (37, '10 silver 26, 30 silver 80, 1 gold 23 silver 21 copper; gold 1260 experience, 1178 without this player\'s 7 percent more',
          'WDD2vA74cy4', 3795, 'uploaded 2015-03-21'),
    450: (8, '6 silver 40 copper; 30 experience', 'DmPXlaJapXs', 991, '2018-11-25'),
    473: (8, '7 silver 4 copper; 30 experience', '3a2IxXzyYhM', 1346, '2018-11-24'),
    493: (8, '6 silver 40 copper; 30 experience', 'DmPXlaJapXs', 648, '2018-11-25'),
    520: (13, '1 silver 5, 3 silver 16, 12 silver 67 copper; 60, 120, 180 experience', 'ZPpJ3bG75ac', 1790, '2018-11-25'),
    525: (11, '1 silver 81 copper; 40, 80 experience', 'RbVgbQDsVh8', 2886, '2018-11-25'),
    531: (11, '1 silver 21 copper; 40 experience', 'DmPXlaJapXs', 1749, '2018-11-25'),
    532: (11, '60 copper; 40 experience', 'jI__2rhHVUw', 8786, 'uploaded 2025-01-02'),
    701: (23, '99 copper, 2 silver 97, 11 silver 90 copper; 200, 400, 600 experience', 'dW2jEQ4te-E', 1608, '2018-12-01'),
    710: (1, 'nothing for bronze and silver, 3 copper for gold; no experience', 'Umk6iB4Wt4s', 664, '2018-10-20'),
    979: (25, 'gold 1 gold 87 silver 50 copper; 600 experience', 'xSTOGTGlFzc', 166, 'uploaded 2014-06-08'),
    980: (37, '5 silver 13, 15 silver 40, 61 silver 60 copper; 419, 839, 1260 experience, 392, 785, 1178 without this player\'s 7 percent more',
          'WDD2vA74cy4', 3007, 'uploaded 2015-03-21'),
    981: (25, 'gold 1 gold 87 silver 50 copper; 600 experience', 'hYQkXU7SPCY', 96, 'uploaded 2014-07-12'),
    983: (37, 'gold 1 gold 2 silver 67 copper; 1260 experience, 1178 without this player\'s 7 percent more', 'WDD2vA74cy4', 4135, 'uploaded 2015-03-21'),
    1002: (5, 'bronze 6 copper; 20 experience', 'CSj0qk4vakM', 2432, '2018-11-23'),
}

COMMENT = [
    'The level a challenge\'s medals are paid by (BezgelorWorld.Challenge.level/1, PublicEvent.Rewards.medal_amounts/3). Written by',
    'tools/research/challenge_levels.py, which says how: do not edit by hand. reference: the level that gives the money a retail recording',
    'shows; derived: from the levels of the creatures at the challenge\'s place; guess: a capital\'s challenge, by the recorded one of its city.',
    'A challenge not listed is paid by the player\'s level.',
]


def rows(path):
    with open(path, encoding='utf-8') as file:
        data = json.load(file)
    return data if isinstance(data, list) else max((v for v in data.values() if isinstance(v, list)), key=len)


def key(row):
    return row.get('ID') or row.get('id')


def table(name):
    return {key(r): r for r in rows(os.path.join(TABLES, name + '.json'))}


def spawns():
    """{world: [(creature, x, z)]} of the captured spawns."""
    found = {}

    def walk(node, world):
        if isinstance(node, dict):
            world = node.get('world_id', world)
            if 'creature_id' in node and 'position' in node:
                at = node['position']
                found.setdefault(world, []).append((node['creature_id'], at[0], at[2]))
            else:
                for value in node.values():
                    walk(value, world)
        elif isinstance(node, list):
            for value in node:
                walk(value, world)

    with open(os.path.join(PRIV, 'creature_spawns.json'), encoding='utf-8') as file:
        walk(json.load(file), None)
    return found


def middle_levels():
    """{creature: middle level} of those that have a level of their own: not 1 (things), not one for every player (12 to 50)."""
    levels = {}
    for name in ['creatures'] + ['creatures_part%d' % n for n in (1, 2, 3, 4)]:
        for creature, row in table(name).items():
            low, high = row.get('minLevel') or 0, row.get('maxLevel') or 0
            if low > 0 and high > 1 and high - low <= 8:
                levels[creature] = (low + high) / 2
    return levels


def estimate(place, here, levels):
    """(level, creatures, metres) from the creatures round a place, or None."""
    x, z = place['position0'], place['position2']
    near = [(math.hypot(sx - x, sz - z), levels[c]) for c, sx, sz in here if c in levels]
    for metres in (NEAR, FAR):
        found = [level for distance, level in near if distance <= metres]
        if len(found) >= ENOUGH:
            return math.ceil(statistics.median(found)), len(found), metres
    return None


def build():
    challenges, places, texts = table('challenges'), table('world_locations'), texts_en()
    here, levels = spawns(), middle_levels()
    out, errors = [], {}
    for cid, row in sorted(challenges.items()):
        place = places.get(row['worldLocation2IdIndicator'])
        capital = CAPITALS.get(row['worldZoneId'])
        rule = estimate(place, here.get(place['worldId'], []), levels) if place and row['worldZoneId'] != HOUSING_ZONE else None
        entry = {'id': cid, 'name': texts.get(row['localizedTextIdName'], '')}
        if cid in READ:
            level, said, video, second, date = READ[cid]
            entry.update(level=level, provenance='reference', basis='Retail recording, %s, https://www.youtube.com/watch?v=%s&t=%d. Chat: %s.'
                         % (date, video, second, said))
            if rule and not capital:
                errors[cid] = rule[0] - level
        elif capital:
            entry.update(level=READ[capital][0], provenance='guess', basis='As challenge %d of the same city, the only one recorded.' % capital)
        elif rule:
            entry.update(level=rule[0], provenance='derived', basis='Median level of %d creatures within %d m of its place, rounded up.' % rule[1:])
        else:
            continue
        out.append(entry)
    return out, errors


def texts_en():
    with open(os.path.join(TABLES, 'texts.json'), encoding='utf-8') as file:
        data = json.load(file)
    data = data.get('texts', data) if isinstance(data, dict) else {str(key(r)): r.get('text') for r in data}
    return {int(k): v if isinstance(v, str) else v.get('text') for k, v in data.items() if str(k).isdigit()}


def main():
    out, errors = build()
    lines = ',\n'.join('  ' + json.dumps(row, ensure_ascii=False) for row in out)
    comment = ',\n'.join('  ' + json.dumps(line, ensure_ascii=False) for line in COMMENT)
    text = '{\n "_comment": [\n%s\n ],\n "challenges": [\n%s\n ]\n}\n' % (comment, lines)
    kinds = {kind: sum(r['provenance'] == kind for r in out) for kind in ('reference', 'derived', 'guess')}
    off = [abs(e) for e in errors.values()]
    print('%d challenges: %s' % (len(out), ', '.join('%d %s' % (n, k) for k, n in kinds.items())))
    print('the rule against %d recorded ones: off by %.2f levels on average, %d at most; %d exact; %s'
          % (len(off), sum(off) / len(off), max(off), off.count(0), {k: e for k, e in errors.items() if e}))
    if '--check' in sys.argv[1:]:
        with open(OUT, encoding='utf-8') as file:
            if file.read() != text:
                sys.exit('%s is stale: run python3 -I tools/research/challenge_levels.py' % os.path.relpath(OUT, ROOT))
        return
    with open(OUT, 'w', encoding='utf-8') as file:
        file.write(text)


if __name__ == '__main__':
    main()
