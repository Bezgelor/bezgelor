#!/usr/bin/env python3
"""The kill scales of Combat challenges (apps/bezgelor_data/priv/data/designed_challenge_kill_scales.json), fitted to retail recordings.

    python3 -I tools/research/challenge_kill_scales.py          the range of scales that comes nearest to each recorded run
    python3 -I tools/research/challenge_kill_scales.py --check  fail when a number of the data file lies outside its range

A kill counts the creature's XpMultiplier over the challenge's scale. Every scale from 0.3 to 5 in steps of 0.005 is run through the kills
of the recording as the server counts them (BezgelorWorld.Challenge: one medal per kill, ObjectiveCompletion cut to a whole percent) and
through the client's own arithmetic (WildStar64.exe 0x14048f9f0, single precision), and compared with what the HUD showed. A medal that
does not match rules the scale out; the rest is ranked by the sum of the differences in points. The numbers kept are chosen by hand inside
the range. Needs no client tables: the weights below are XpMultiplier (UnitProperty2 131) by rank. A row with `like` has the numbers of another
challenge and no run of its own.
"""
import json
import os
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data', 'designed_challenge_kill_scales.json')

FODDER, MINION, GRUNT, CHALLENGER, SUPERIOR = 0.2, 0.3, 0.5, 1.0, 1.75
# A rank's cluster contribution (Creature2Difficulty) where it is not its XpMultiplier: the runs of the rows with `weights` "cluster".
CLUSTER_CHALLENGER, CLUSTER_SUPERIOR = 0.8, 1.25
ALPHA = 0.4  # Vishal-Dagh Alpha, a Superior with an XpMultiplier of its own
DONE = 'done'

# id: (tiers, [(creatures that died together, medals held, percent of the next medal: a number, a (low, high) range, or None for not read)])
RUNS = {
    48: ((4, 6, 8), [([SUPERIOR], 0, 82), ([GRUNT], 1, 15)]),
    50: ((3, 6, 9), [([MINION], 0, 24), ([CHALLENGER], 0, 93), ([SUPERIOR], 1, 100), ([ALPHA], 2, 51), ([MINION] * 2, 2, 93), ([MINION], DONE, None)]),
    77: ((3, 6, 8), [([CHALLENGER], 0, 25), ([CHALLENGER], 0, 51), ([CHALLENGER], 0, 76)]),
    105: ((5,), [([CHALLENGER], 0, 34), ([CHALLENGER], 0, 68), ([CHALLENGER], DONE, None)]),
    178: ((4, 6, 10), [([MINION], 0, 14), ([MINION] * 2, 0, 45), ([SUPERIOR], 1, 64), ([SUPERIOR], 2, 77)]),
    206: ((4, 6, 8), [([GRUNT], 0, 24), ([GRUNT], 0, 48), ([GRUNT], 0, 72), ([GRUNT], 0, 96), ([GRUNT], 1, 39)]),
    211: ((7, 12, 24), [([CHALLENGER], 0, 31), ([CHALLENGER], 0, 63), ([CHALLENGER], 1, 0)]),
    252: ((4,), [([GRUNT], 0, None)] + [([GRUNT], 0, p) for p in (6, 9, 13, 16, 19, 22)]),
    268: ((4, 6, 12), [([CHALLENGER], 0, 33)]),
    454: ((8,), [([CHALLENGER], 0, 21), ([SUPERIOR], 0, 56), ([MINION] * 3, 0, 75)]),
    459: ((4, 8, 12), [([MINION], 0, 10)]),
    487: ((3, 5, 7), [([MINION], 0, 12)]),
    520: ((3, 5, 7), [([CHALLENGER], 0, 88), ([CHALLENGER], 1, 100), ([CHALLENGER], 2, 100), ([CHALLENGER], DONE, None)]),
    # ChallengeTier.tbl has 0 for the goals of 693: these come nearest to the run, of all whole goals up to 60.
    693: ((5, 13, 29), [([FODDER], 0, 11), ([MINION], 0, 28), ([MINION], 0, 46), ([MINION], 0, 63), ([CLUSTER_CHALLENGER], 1, 6),
                        ([CLUSTER_CHALLENGER], 1, 35), ([CLUSTER_CHALLENGER], 1, 64), ([CLUSTER_CHALLENGER], 1, 93),
                        ([CLUSTER_SUPERIOR], 2, 18), ([CLUSTER_SUPERIOR], 2, 42)]),
    1044: ((6, 10, 20), [([FODDER], 0, (6 * n, 7 * n)) for n in (1, 2, 3, 4)]),
    1086: ((5, 10, 20), [([FODDER] * 2, 0, 16), ([GRUNT], 0, 32), ([FODDER], 0, 39)]),
    1127: ((7, 14, 21), [([CHALLENGER], 0, 33), ([GRUNT], 0, 51), ([GRUNT], 0, 68), ([CHALLENGER], 1, 1), ([SUPERIOR], 1, 55),
                         ([CHALLENGER], 1, 88), ([SUPERIOR], 2, 42), ([GRUNT], 2, 61), ([GRUNT], 2, 79)]),
    1128: ((7, 14, 21), [([SUPERIOR], 0, 33), ([MINION], 0, 42), ([MINION] * 2, 0, 59), ([CHALLENGER], 0, 84), ([MINION], 0, 93),
                         ([MINION], 1, 1), ([SUPERIOR, CHALLENGER], 1, 65), ([CHALLENGER], 1, 85), ([SUPERIOR], 2, 27),
                         ([SUPERIOR], 2, 69), ([CHALLENGER], 2, 93), ([MINION], DONE, None)]),
    1130: ((7, 14, 21), [([SUPERIOR], 0, 53)]),
}


def f32(x):
    return struct.unpack('f', struct.pack('f', x))[0]


def drawn(completion, tiers, medals):
    """The percentage the client draws for an ObjectiveCompletion while the medal after `medals` is worked on."""
    inverse = f32(1 / tiers[-1])
    before = f32((tiers[medals - 1] if medals else 0) * inverse)
    part = f32(f32(f32(completion * f32(0.01)) - before) / f32(f32(tiers[medals] * inverse) - before))
    return int(f32(min(max(part, 0.0), 1.0) * 100))


def whole(count):
    return float(round(count)) if abs(count - round(count)) < 1e-6 else count


def replay(tiers, kills, scale):
    """[(medals held or DONE, percent drawn)] after each group of kills."""
    count, medals, seen = 0.0, 0, []
    for creatures, _, _ in kills:
        for weight in creatures:
            if medals == DONE:
                break
            count = whole(count + weight / scale)
            medals = min(sum(count >= goal for goal in tiers), medals + 1)
            if medals == len(tiers):
                medals = DONE
        if medals == DONE:
            seen.append((DONE, None))
        else:
            completion = min(100, int(round(count * 100 / tiers[-1], 6)))
            seen.append((medals, drawn(completion, tiers, medals)))
    return seen


def distance(kills, seen):
    """The points between a replay and the recording, None when a medal differs."""
    total = 0
    for (_, medals, read), (got_medals, got) in zip(kills, seen):
        if medals != got_medals:
            return None
        if read is not None:
            low, high = read if isinstance(read, tuple) else (read, read)
            total += max(low - got, got - high, 0)
    return total


def fit(tiers, kills):
    """(points off, [scales that come nearest])."""
    found = {}
    for step in range(60, 1001):
        scale = step * 5 / 1000
        off = distance(kills, replay(tiers, kills, scale))
        if off is not None:
            found.setdefault(off, []).append(scale)
    best = min(found)
    return best, found[best]


def main():
    rows = {row['id']: row for row in json.load(open(DATA))['challenges']}
    wrong = [f'{i}: no run here' for i, row in rows.items() if i not in RUNS and row.get('like') not in RUNS] + [f'{i}: not in the data file' for i in RUNS if i not in rows]
    for i, (tiers, kills) in RUNS.items():
        if i not in rows:
            continue
        off, scales = fit(tiers, kills)
        kept = rows[i]['weight_per_count']
        if '--check' not in sys.argv:
            shown = ['done' if m == DONE else f'{m}+{p}%' for m, p in replay(tiers, kills, kept)]
            print(f"{i:5} {rows[i]['name']:24} {scales[0]:.3f} to {scales[-1]:.3f} ({off} points off)  kept {kept}: {', '.join(shown)}")
        if not scales[0] <= kept <= scales[-1]:
            wrong.append(f'{i}: {kept} is outside {scales[0]} to {scales[-1]}')
    for line in wrong:
        print(line, file=sys.stderr)
    return 1 if wrong else 0


if __name__ == '__main__':
    sys.exit(main())
