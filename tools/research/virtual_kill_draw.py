#!/usr/bin/env python3
"""The general draw of BezgelorWorld.Quest.KillDrops: what a kill leaves for a collecting quest step (VirtualCollect 32), fitted to retail recordings.

    python3 -I tools/research/virtual_kill_draw.py          fit the rule, and tell its error with one step left out at a time
    python3 -I tools/research/virtual_kill_draw.py --check  fail when the numbers in kill_drops.ex are not the fitted ones

The mean of a kill is max(1, k * count, a * XpMultiplier ^ g). The readings are pieces taken from the quest tracker (percentage times count)
and the creatures that died for them, alone or as a pack. The links are in designed_virtual_kill_drops.json and, for the steps without a row,
in docs/design/designed-values.md ("A kill leaves a collecting step's item as loot"). Pack sizes and some ranks are read from name plates.
Needs no client tables: the weights are XpMultiplier (UnitProperty2 131) by rank.
"""
import math
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SOURCE = os.path.join(ROOT, 'apps', 'bezgelor_world', 'lib', 'bezgelor_world', 'quest', 'kill_drops.ex')

# Fodder, Minion, Grunt, Challenger, Superior, Prime
WEIGHT = {'F': 0.2, 'M': 0.3, 'G': 0.5, 'C': 1.0, 'S': 1.75, 'P': 3.2}

# objective: (quest, the count the recording fits, [(ranks of the creatures that died, pieces they left together)])
READINGS = {
    13245: ('Deep-Fry Everything', 60, [('MMMS', 22), ('P', 7), ('P', 8), ('MM', 11), ('MMMGGC', 44), ('MMCSM', 27), ('MM', 10), ('S', 6), ('P', 8), ('C', 5), ('MM', 10), ('S', 6), ('C', 4)]),
    13246: ('Deep-Fry Everything, mandibles', 5, [('GG', 4)]),
    13704: ('Small Parts Hazard', 54, [('M', 6), ('M', 4)]),
    15225: ('Augmetic Evidence', 45, [('GG', 2), ('C', 2), ('CSC', 12), ('C', 2), ('C', 2)]),
    13173: ('Shaleback Hooves', 40, [('C', 2), ('P', 4), ('S', 4), ('S', 4), ('C', 3)]),
    17750: ('Waste Not, Want Not', 36, [('M', 2), ('G', 2), ('C', 2), ('S', 1), ('S', 1), ('MG', 4), ('C', 2), ('S', 2), ('S', 1), ('S', 2), ('S', 2), ('S', 2), ('S', 1), ('S', 1), ('MCG', 6)]),
    13228: ('Foot for a Foot', 30, [('SS', 4), ('P', 2), ('SSS', 6), ('GM', 2), ('MMM', 5), ('C', 1), ('C', 2), ('GM', 3)]),
    12585: ('Kill Them All... for Science', 25, [('FMG', 3), ('MMMFG', 6), ('MG', 3), ('FMG', 3), ('FFMG', 6), ('M', 1), ('G', 1), ('MMF', 3), ('MMG', 3), ('MMF', 3), ('MMF', 3), ('MF', 3), ('MMF', 3), ('MMF', 3)]),
    12932: ('A Bad Snog', 12, [('C', 3), ('C', 2), ('C', 2), ('S', 3), ('MMM', 1)]),
    13181: ("Can't Make an Omelet Without Eggs", 12, [('P', 3), ('C', 1), ('C', 2), ('P', 3)]),
    13725: ('Seismic Disruption', 12, [('MM', 2)]),
    12739: ('Security Protocol', 7, [('S', 2), ('GMMMM', 2), ('S', 2), ('GMM', 3), ('MGM', 1)]),
    10386: ('Fragments are Better than Nothing', 5, [('M', 1), ('M', 1), ('M', 1), ('M', 1), ('M', 1), ('M', 1), ('M', 1)]),
    9764: ('Grizzled Giants', 8, [('C', 1), ('C', 1), ('S', 2), ('S', 2)]),
    9763: ('Prowler Pelts', 8, [('MMM', 3), ('MMM', 3)]),
    9766: ('Raucous Razortail', 8, [('MM', 2), ('MMM', 3)]),
    9765: ('Feathers of Fury', 10, [('S', 2), ('S', 2), ('C', 1)]),
    7911: ('Neurotoxin Samples', 10, [('MM', 2), ('C', 2), ('MMC', 4), ('MM', 2)]),
    9826: ('Artifacts of the Sisterhood', 14, [('GG', 2), ('C', 2), ('S', 2), ('GG', 2), ('SGM', 3)]),
    14487: ('Gathering the Cores', 16, [('S', 2), ('S', 2), ('FFC', 1), ('S', 2), ('FC', 1), ('FFC', 2), ('C', 1), ('FFC', 1)]),
}

GRID = [(k / 200, a / 10, g / 10) for k in range(6, 32) for a in range(8, 20, 2) for g in range(7)]


def mean(count, rank, rule):
    k, a, g = rule
    return max(1, k * count, a * WEIGHT[rank] ** g)


def error(objective, rule):
    """The logarithm of the kills the step takes by the rule over those it took in the recording."""
    _quest, count, groups = READINGS[objective]
    kills = ''.join(ranks for ranks, _ in groups)
    by_rule = sum(mean(count, rank, rule) for rank in kills) / len(kills)
    return math.log(sum(pieces for _, pieces in groups) / len(kills) / by_rule)


def trust(objective):
    """Few kills read count for less."""
    return min(1, sum(len(ranks) for ranks, _ in READINGS[objective][2]) / 6) ** 0.5


def fit(objectives):
    return min(GRID, key=lambda rule: sum(trust(o) * error(o, rule) ** 2 for o in objectives))


def main():
    rule = fit(READINGS)
    if '--check' in sys.argv:
        with open(SOURCE) as source:
            text = source.read()
        written = tuple(float(re.search(r'@%s ([0-9.]+)' % name, text).group(1)) for name in ('per_count', 'per_rank', 'rank_power'))
        if written != rule:
            sys.exit('kill_drops.ex has %s, the readings give %s' % (written, rule))
        return
    print('mean = max(1, %.3f * count, %.1f * XpMultiplier ^ %.1f)' % rule)
    left_out = {}
    for o, (quest, count, groups) in READINGS.items():
        left_out[o] = error(o, fit([other for other in READINGS if other != o]))
        kills, pieces = sum(len(ranks) for ranks, _ in groups), sum(p for _, p in groups)
        took = count * kills / pieces
        print('%6d %-34s count %2d: %3d pieces from %2d kills, %4.1f for the step, %4.1f by a fit without it' % (o, quest, count, pieces, kills, took, took * math.exp(left_out[o])))
    typical = sum(trust(o) * abs(e) for o, e in left_out.items()) / sum(map(trust, left_out))
    print('off by a factor of %.2f on average, %.2f at worst' % (math.exp(typical), math.exp(max(map(abs, left_out.values())))))


if __name__ == '__main__':
    main()
