#!/usr/bin/env python3
"""Which kinds of creature moved about while idle, and how far, from archived Jabbithole pages (issue 1291).

usage: python3 -I tools/idle_wander/kinds.py [--pages DIR] [--check]

No client table says that a creature wanders. The archived NPC pages list where the site's add-on saw each unit, in
world metres (the unit's own place, not the player's). A unit that stands was seen on the spot it was captured on at
least once, however often players pulled it away; a unit that moves was captured somewhere on its walk, and that spot
comes up only by chance. For every captured unit with four sightings or more within NEAR metres:

  * `hit`: a sighting within HOME metres of the captured spot (the pages round to a metre);
  * `chance`: the same for twelve spots 5 m away from it, on average;
  * the share at home of a kind is (hit - chance) / (1 - chance) over its units.

A kind is a name (six units or more), else a race (UnitRace, fifteen units or more). `few` has the figures of the names with
fewer units: too few to say that a name moved, but one that was seen at home stands, whatever its race did. `spread` is the median distance of the
sightings from the captured spot, over the units that have no other of their name near.

Writes tools/idle_wander/kinds.json, which generate.py reads. The pages are a local cache (GT_CACHE) and are not
part of the repository.
"""

import argparse
import collections
import json
import math
import os
import re
import statistics
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import captured  # noqa: E402

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'kinds.json')
HOME, NEAR, SIGHTINGS = 1.35, 25.0, 4
NAME_UNITS, RACE_UNITS = 6, 15
ALONE = 45.0
CELL = 30


def slug(name):
    return re.sub(r'[^a-z0-9]+', '-', name.lower().replace("'", '')).strip('-')


def pages(directory):
    """{slug: {(x, z)}}: every place on every page; the zone number at the slug's end is cut off."""
    out = collections.defaultdict(set)
    for file in sorted(os.listdir(directory)):
        if not file.endswith('.html'):
            continue
        base = re.sub(r'-veteran$', '', file.split('@')[0])
        base = re.sub(r'-\d+$', '', base)
        with open(os.path.join(directory, file), errors='ignore') as f:
            out[base].update((int(x), int(z)) for x, z in re.findall(r'title="(-?\d+),\s*(-?\d+)"', f.read()))
    return out


def share(rows):
    hit = sum(r[0] for r in rows) / len(rows)
    chance = sum(r[1] for r in rows) / len(rows)
    return round((hit - chance) / (1 - chance), 2) if chance < 1 else 0.0


def study(units, seen):
    """({name: [row]}, {race: [row]}, {name: [distance]}); a row is (hit, chance)."""
    by_name, by_race, spread = (collections.defaultdict(list) for _ in range(3))
    named = collections.defaultdict(list)
    for u in units:
        if u['name']:
            named[slug(u['name'])].append(u)
    for key, group in sorted(named.items()):
        places = seen.get(key)
        if not places:
            continue
        cells = collections.defaultdict(list)
        for x, z in places:
            cells[(x // CELL, z // CELL)].append((x, z))

        def near(x, z, r):
            cx, cz = int(x // CELL), int(z // CELL)
            return [d for a in (-1, 0, 1) for b in (-1, 0, 1) for px, pz in cells.get((cx + a, cz + b), ())
                    if (d := math.hypot(px - x, pz - z)) <= r]
        for u in group:
            x, _, z = u['position']
            around = near(x, z, NEAR)
            if u['route'] or len(around) < SIGHTINGS:
                continue
            chance = sum(bool(near(x + 5 * math.cos(a * math.pi / 6), z + 5 * math.sin(a * math.pi / 6), HOME))
                         for a in range(12)) / 12
            row = (min(around) <= HOME, chance)
            by_name[u['name'].lower()].append(row)
            by_race[u['race']].append(row)
            other = min((math.dist((x, z), (o['position'][0], o['position'][2])) for o in group if o is not u),
                        default=999)
            if other >= ALONE:
                spread[u['name'].lower()] += [d for d in around if d <= other / 2]
    return by_name, by_race, spread


def build(units, seen):
    by_name, by_race, spread = study(units, seen)
    names, few, race_of = {}, {}, {u['name'].lower(): u['race'] for u in units if u['name']}
    for name, rows in sorted(by_name.items()):
        if len(rows) >= NAME_UNITS:
            names[name] = {'units': len(rows), 'home': share(rows)}
            if len(spread[name]) >= 10:
                names[name]['spread'] = round(statistics.median(spread[name]), 1)
        else:
            few[name] = {'units': len(rows), 'home': share(rows)}
    races = {}
    for race, rows in sorted(by_race.items()):
        if race and len(rows) >= RACE_UNITS:
            races[str(race)] = {'units': len(rows), 'home': share(rows)}
            d = [x for n, ds in spread.items() if race_of.get(n) == race for x in ds]
            if len(d) >= 10:
                races[str(race)]['spread'] = round(statistics.median(d), 1)
    return {'source': 'Archived Jabbithole NPC pages (web.archive.org, 2014 to 2020): %d places' %
                      sum(len(p) for p in seen.values()),
            'names': names, 'few': few, 'races': races}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    cache = os.environ.get('GT_CACHE') or os.path.join(captured.DATA_HOME, 're', 'ground-truth-cache')
    ap.add_argument('--pages', default=os.path.join(cache, 'jabbithole', 'npcs'))
    ap.add_argument('--check', action='store_true', help='write nothing; exit 1 when kinds.json differs')
    args = ap.parse_args()
    text = json.dumps(build(captured.units(as_captured=True), pages(args.pages)), indent=1, sort_keys=True) + '\n'
    if args.check:
        same = os.path.exists(OUT) and open(OUT).read() == text
        print('kinds.json: ' + ('up to date' if same else 'stale'))
        return 0 if same else 1
    with open(OUT, 'w') as f:
        f.write(text)
    return 0


if __name__ == '__main__':
    sys.exit(main())
