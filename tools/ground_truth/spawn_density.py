#!/usr/bin/env python3
"""How many units stand for a quest step, and how close together: the retail captures against the designed spawns (#214).

    python3 -I tools/ground_truth/spawn_density.py            # writes docs/research/2026-12-30-spawn-density.md
    python3 -I tools/ground_truth/spawn_density.py --check    # fails when the page is stale
    python3 -I tools/ground_truth/spawn_density.py --quest 8212   # the steps of one quest

For each quest step that asks for two or more kills or uses of a unit it takes the units the step counts
(Creature2 ids of QuestObjective `data`, or the members of its TargetGroup) and looks where they stand:
`creature_spawns.json`, the retail captures of the NexusForever world database, and `designed_spawns.json`,
the units this project places. It reports

  * supply: the units that stand in the step's world for each one it asks for;
  * spacing: the distance from a unit to the nearest other unit of the step, the median of the step;
  * pack: the units of a step that stand within PACK metres of one another, in a chain: the median size.

A step is `captured`, `designed` or `mixed` by who placed its units. The captured steps give a range (the 5th to
the 95th percentile); each designed or mixed step outside that range is listed. A capture shows one moment: a unit
that was dead at the time is missing from it, so a captured supply is a lower bound. Steps that ask for more than
MAX_COUNT are left out: a whole community fills those.

The quest tables are client tables (tools/extract); without them the tool says so and exits 2.
"""
import argparse
import collections
import math
import os
import statistics
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gt_common as gt  # noqa: E402

PAGE = os.path.join(gt.ROOT, 'docs', 'research', '2026-12-30-spawn-density.md')
PACK = 12.0                                  # metres between two units of one pack (a choice of this report)
KILL, KILL_GROUP = (2, 46), (8, 16)          # quest objective types, as in tools/designed_spawns/generate.py
USE = (5, 9, 12)                             # (the checklist types ask for each unit once, so they say nothing here)
CREATURES, GROUPS = (1, 9), (10, 11)         # TargetGroup types: creature ids, other groups
LOW, HIGH = 0.05, 0.95
MAX_COUNT = 100


def rows_of(table):
    """The rows of an extracted table: {name: [rows]}."""
    return next(v for v in table.values() if isinstance(v, list))


def members(groups, gid, seen=()):
    """The creatures of a TargetGroup, its nested groups read too."""
    g = groups.get(gid)
    if not g or gid in seen:
        return []
    data = [g.get('data%d' % i, 0) for i in range(7)]
    data = [d for d in data if d]
    if g['type'] in CREATURES:
        return data
    if g['type'] in GROUPS:
        return [c for d in data for c in members(groups, d, seen + (gid,))]
    return []


def step_units(objective, groups, creatures):
    """(kind, the creatures the step counts): kind is 'kill', 'use' or None for a step this report does not read."""
    t, data, pane = objective['type'], objective.get('data', 0), objective.get('targetGroupIdRewardPane', 0)
    if not 2 <= objective.get('count', 1) <= MAX_COUNT:
        return None, []
    if t in KILL or t in USE:
        units = [data] if data in creatures and data != pane else members(groups, pane)
        return ('kill' if t in KILL else 'use'), sorted(set(units))
    if t in KILL_GROUP:
        return 'kill', sorted(set(members(groups, data) or members(groups, pane)))
    return None, []


def spacing(points):
    """The median distance from a point to its nearest other one; None for fewer than two."""
    if len(points) < 2:
        return None
    return statistics.median(min(math.dist(p, q) for j, q in enumerate(points) if j != i) for i, p in enumerate(points))


def packs(points, reach=PACK):
    """The sizes of the packs: units within `reach` of another of the pack, in a chain."""
    left, sizes = set(range(len(points))), []
    while left:
        todo, size = [left.pop()], 0
        while todo:
            i = todo.pop()
            size += 1
            near = {j for j in left if math.dist(points[i], points[j]) <= reach}
            left -= near
            todo += near
        sizes.append(size)
    return sorted(sizes, reverse=True)


def measure(units, count, captured, designed):
    """One step's numbers in the world where most of its units stand, or None when none stands anywhere."""
    by_world = collections.defaultdict(lambda: ([], []))
    for c in units:
        for world, p in captured.get(c, ()):
            by_world[world][0].append(p)
        for world, p in designed.get(c, ()):
            by_world[world][1].append(p)
    if not by_world:
        return None
    world = max(sorted(by_world), key=lambda w: sum(map(len, by_world[w])))
    got, put = by_world[world]
    points = got + put
    return dict(world=world, captured=len(got), designed=len(put), supply=len(points) / count, spacing=spacing(points),
                pack=statistics.median_low(packs(points)),
                source='mixed' if got and put else 'captured' if got else 'designed')


def percentile(values, share):
    values = sorted(values)
    return values[min(int(len(values) * share), len(values) - 1)]


def ranges(steps):
    """{(kind, measure): (low, median, high)} of the captured steps."""
    out = {}
    for kind in ('kill', 'use'):
        for key in ('supply', 'spacing', 'pack'):
            values = [s[key] for s in steps if s['source'] == 'captured' and s['kind'] == kind and s[key] is not None]
            if values:
                out[kind, key] = (percentile(values, LOW), statistics.median(values), percentile(values, HIGH))
    return out


def outside(step, limits):
    """What of a step lies outside the captured range: [(measure, 'below' | 'above')]. More units than the captures
    have for a step, or a larger pack, is no fault of a step that needs them; standing closer together is told."""
    found = []
    for key, sides in (('supply', ('below',)), ('spacing', ('below', 'above'))):
        limit, value = limits.get((step['kind'], key)), step[key]
        if limit is None or value is None:
            continue
        if value < limit[0] and 'below' in sides:
            found.append((key, 'below'))
        if value > limit[2] and 'above' in sides:
            found.append((key, 'above'))
    return found


def quest_steps(quests, objectives, groups, creatures, captured, designed):
    """Every step this report reads that has a unit somewhere, in quest order; a step two quests share once."""
    steps, seen = [], set()
    for q in sorted(quests, key=lambda q: q['ID']):
        for i in range(6):
            o = objectives.get(q.get('objective%d' % i) or 0)
            if not o or o['ID'] in seen:
                continue
            kind, units = step_units(o, groups, creatures)
            m = measure(units, o['count'], captured, designed) if units else None
            if m:
                seen.add(o['ID'])
                steps.append(dict(m, quest=q['ID'], objective=o['ID'], kind=kind, count=o['count'], units=units))
    return steps


def captured_places(spawns):
    out = collections.defaultdict(list)
    for zone in spawns['zone_spawns']:
        for key in ('creature_spawns', 'object_spawns'):
            for s in zone[key]:
                out[s['creature_id']].append((zone['world_id'], s['position']))
    return out


def designed_places(spawns):
    out = collections.defaultdict(list)
    for s in spawns['spawns']:
        out[s['creature_id']].append((s['world_id'], s['position']))
    return out


def load():
    quests, objectives = rows_of(gt.jload('quests.json')), rows_of(gt.jload('quest_objectives.json'))
    groups = {g['ID']: g for g in rows_of(gt.jload('TargetGroup.json'))}
    captured = captured_places(gt.jload('creature_spawns.json'))
    designed = designed_places(gt.jload('designed_spawns.json'))
    creatures = {c['ID'] for i in range(1, 5) for c in rows_of(gt.jload('creatures_part%d.json' % i))}
    return quest_steps(quests, {o['ID']: o for o in objectives}, groups, creatures, captured, designed)


def num(value):
    return '-' if value is None else '%.1f' % value


def page(steps):
    limits = ranges(steps)
    by = collections.Counter((s['kind'], s['source']) for s in steps)
    L = ['# How many units stand for a quest step: the captures and the designed spawns (#214)', '',
         'Generated by `tools/ground_truth/spawn_density.py`; do not edit by hand.', '',
         'The NexusForever world database holds where retail\'s units stood. For each quest step that asks for two or more kills',
         'or uses, this page counts the units that stand for it and measures how far apart they are, and then lists the steps',
         'whose designed units stand outside the range of the captured ones. A capture shows one moment: a unit that was dead or',
         'in use at the time is missing, so a captured supply is a lower bound. It says nothing about respawn times. Steps that',
         'ask for more than %d are left out.' % MAX_COUNT, '',
         '* **Supply**: units standing in the step\'s world for each one it asks for.',
         '* **Spacing**: the median distance in metres from a unit to the nearest other unit of the step.',
         '* **Pack**: units within %d m of one another, in a chain; the median size. The %d m are a choice of this report.' % (PACK, PACK), '',
         '## What the captures show', '',
         '| Step | Captured steps | Measure | 5th percentile | Median | 95th percentile |', '|---|---|---|---|---|---|']
    for (kind, key), (low, mid, high) in sorted(limits.items()):
        L.append('| %s | %d | %s | %s | %s | %s |' % (kind, by[kind, 'captured'], key, num(low), num(mid), num(high)))
    designed = [s for s in steps if s['source'] != 'captured']
    L += ['', '## The steps with designed units', '',
          '%d steps have designed units: %s.' % (len(designed), ', '.join(
              '%d %s, %s' % (n, kind, source) for (kind, source), n in sorted(by.items()) if source != 'captured')), '']
    for kind in ('kill', 'use'):
        own = [s['supply'] for s in designed if s['kind'] == kind and s['source'] == 'designed']
        if own:
            L.append('* %s: the median supply where every unit is designed is %s (captured: %s).' % (
                kind.capitalize(), num(statistics.median(own)), num(limits[kind, 'supply'][1]) if (kind, 'supply') in limits else '-'))
    short = [s for s in designed if s['supply'] < 1]
    L += ['* Steps with fewer units than they ask for: %d.' % len(short), '',
          '## Outside the captured range', '',
          '| Quest | Step | Kind | Asks for | Captured | Designed | Supply | Spacing | Outside |', '|---|---|---|---|---|---|---|---|---|']
    for s in sorted(designed, key=lambda s: (s['supply'], s['quest'], s['objective'])):
        out = outside(s, limits)
        if out:
            L.append('| %d | %d | %s | %d | %d | %d | %s | %s | %s |' % (
                s['quest'], s['objective'], s['kind'], s['count'], s['captured'], s['designed'], num(s['supply']), num(s['spacing']),
                ', '.join('%s %s' % o for o in out)))
    L += ['', '## Reading it', '',
          'A supply below the range is a place to look at, not a fault by itself:', '',
          '* **Kill steps.** Killed units are gone for everybody, so players who share the quest share them. The designed kill',
          '  targets come back after 60 seconds, the captured ones after five minutes (both are this server\'s values, not',
          '  retail\'s), which makes up for most of a low supply. What stays is a spot that looks emptier than retail\'s did.',
          '* **Use steps.** Most used units are spent for the player who used them and stay for the others, so one unit for each',
          '  use is enough, however many players come.',
          '* **Units a step calls up** (an ambush, a wave) stand in neither file and are not counted.', '',
          'The captured numbers are evidence for how many units a designed spot should have; they settle no single position.', '']
    return '\n'.join(L)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--check', action='store_true', help='fail when the page is stale')
    ap.add_argument('--quest', type=int, help='print the steps of one quest and write nothing')
    args = ap.parse_args(argv)
    try:
        steps = load()
    except FileNotFoundError as e:
        print('spawn_density: %s is missing; extract the client tables first (tools/extract/README.md)' % e.filename, file=sys.stderr)
        return 2
    if args.quest:
        limits = ranges(steps)
        for s in [s for s in steps if s['quest'] == args.quest]:
            print('step %d (%s %d): %d captured, %d designed in world %d; supply %s, spacing %s m, pack %d%s' % (
                s['objective'], s['kind'], s['count'], s['captured'], s['designed'], s['world'], num(s['supply']), num(s['spacing']),
                s['pack'], ''.join('; %s %s the captured range' % o for o in outside(s, limits))))
        return 0
    text = page(steps)
    if args.check:
        old = open(PAGE, encoding='utf8').read() if os.path.isfile(PAGE) else ''
        if old != text:
            print('spawn_density: %s is stale; run the tool' % os.path.relpath(PAGE, gt.ROOT), file=sys.stderr)
            return 1
        return 0
    with open(PAGE, 'w', encoding='utf8') as f:
        f.write(text)
    print('wrote %s: %d steps' % (os.path.relpath(PAGE, gt.ROOT), len(steps)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
