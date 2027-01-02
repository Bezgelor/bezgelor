#!/usr/bin/env python3
"""Step 9 of the sighted spawns (jabbithole_spawns.py): the heights of the creatures that stand on a floor.

usage: python -I tools/spawn_importer/floor_heights.py --index ClientData.index [--world N ...] [--out FILE] [--list FILE] [--check]

The archive has places in whole metres, so a height of creature_spawns_jabbithole.json is off by up to half a metre: the unit is
sunk into its floor or hangs over it. Outdoors the client lowers one that hangs up to 2 m towards the terrain, but does not raise one
that is sunk. (On a deck over the terrain it lowers it too, as before this step.) This tool puts a creature (entity type 0) on the
floor that the client's own collision geometry has at its x and z, when that is within NEAR of its height, or within NEAR_PROP
on a building or a prop. A thing (entity type 10) gets its floor's height only when at least half of its model would be in
the floor: a page, a datapad or a severed arm was covered whole, and could be used but not seen (#4484). Nothing else changes.

As they are stay:
  * heights that are no longer the archive's (those end in .5: whole metres, half a metre lower). So a second run changes nothing;
  * the creatures that hover or swim by their Creature2 row: their height is their own;
  * who has no floor that near, who would be in a prop there, or where the map can't be read;
  * every unit of a kind of which more than half has no floor that near: it floats or flies, and a few were seen low (not WALKERS);
  * the units that another file names by their exact place (`named`), and those of KEPT.

The walks of tools/idle_wander are found by the exact place: make those of a world again after this (generate.py --prune, --add).
"""

import argparse
import collections
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
FILE = os.path.join(DATA, 'creature_spawns_jabbithole.json')
NEAR, NEAR_PROP = 0.6, 0.5     # more than half a metre for the slope, which only the terrain has
TILE, MARGIN = 128.0, 8.0
THING, BURIED = 10, 0.5        # the entity type of a thing, and the share of its model that may not be in the floor
DEEP = 30.0         # the slab of a floor is up to 20 m thick; one whose underside is cut off holds nobody inside
SWIMMER, HOVERS = 0x200, 0x1000     # Creature2.flags
NAMING = ('prop_bindings.json', 'designed_spawn_moves.json', 'single_units.json', 'designed_spawns.json', 'designed_scenery.json',
          'settler_resource_places.json')
# Units that tests name by their exact place, (world, creature): a quest's droppers and receivers, a taxi captain, targets.
KEPT = frozenset({
    (1421, 38170), (1421, 37912), (1421, 43564), (1421, 37910),     # emergency_jetpacks_test.exs
    (1421, 38850),                                                  # cast_only_units_test.exs
    (1421, 28738),                                                  # farside_bounty_boards_test.exs
    (1421, 46001),                                                  # starchaser_transport_session_test.exs
    (1421, 46023),                                                  # (no test: a terminal over the cap of a railing)
    (1658, 34020), (1658, 34021), (1658, 34022), (1658, 34023),     # frozen_assets_test.exs
    (2997, 36498), (2997, 36022), (2997, 36023),                    # level_50_quest_units_test.exs
    (2997, 36138)})                                                 # test_jabbithole_spawns.py

WALKERS = frozenset({25403, 43403})     # a Lopp and a hag: they don't float, though more than half of their kind have no floor near


def triples(value):
    """Every place [x, y, z] anywhere in a parsed file, as whole decimetres of x and z."""
    if isinstance(value, dict):
        for v in value.values():
            yield from triples(v)
    elif isinstance(value, list):
        if len(value) == 3 and all(isinstance(v, (int, float)) for v in value):
            yield round(value[0], 1), round(value[2], 1)
        else:
            for v in value:
                yield from triples(v)


def named(data=DATA):
    """The places (x, z) that the files of NAMING hold."""
    out = set()
    for name in NAMING:
        with open(os.path.join(data, name)) as f:
            out.update(triples(json.load(f)))
    return out


def wanted(world, spawn, flags, places):
    """May this spawn's height be put on a floor? `flags`: {Creature2 id: its flags}; `places`: `named`."""
    x, y, z = spawn['position']
    return (not spawn['entity_type'] and abs(y) % 1 == 0.5 and (world, spawn['creature_id']) not in KEPT
            and not flags.get(spawn['creature_id'], 0) & (SWIMMER | HOVERS) and (round(x, 1), round(z, 1)) not in places)


def thing(world, spawn, places):
    """May this spawn be a thing that lies in its floor?"""
    x, y, z = spawn['position']
    return (spawn['entity_type'] == THING and abs(y) % 1 == 0.5 and (world, spawn['creature_id']) not in KEPT
            and (round(x, 1), round(z, 1)) not in places)


def buried(y, floor, top):
    """Would at least half of a model that reaches `top` over its place (None: not known) be in this floor?"""
    return top is not None and floor - y >= BURIED * top


def top(geo, spawn, scale):
    """How high the model of a thing reaches over its place, or None: no look, or a model without a shape."""
    from geometry import _BAD_DATA
    shown = geo.rows('creature2displayinfo').get(spawn['display_info'])
    if not shown or not shown['assetPath']:
        return None
    try:
        shape = geo._asset(shown['assetPath'].lower().replace('\\', '/'))[0]
    except _BAD_DATA:
        return None
    return float(shape[:, :, 1].max()) * shown['scale'] * (scale or 1.0) if len(shape) else None


def height(y, floor, terrain=True):
    """The height for a unit at `y` over or in this floor (geometry.look), or None: it stays."""
    return None if floor is None or abs(round(floor, 2) - y) > (NEAR if terrain else NEAR_PROP) + 1e-9 else round(floor, 2)


def floating(kinds, found):
    """The kinds of which more than half has no floor: `kinds` has the kind of every unit asked, `found` that of each with a floor."""
    every, some = collections.Counter(kinds), collections.Counter(found)
    return {k for k, n in every.items() if some[k] * 2 < n and k not in WALKERS}


def tile(position):
    return math.floor(position[0] / TILE), math.floor(position[2] / TILE)


def heights(geo, world, spawns, everybody, say=print):
    """{index in `spawns`: (new height, whose floor it is)} and a Counter of what became of them.
    `everybody`: the places of all units there, by which the piece of the map is cut out, so that it is the same in every run."""
    import numpy as np
    from geometry import Patch, look
    boxes, tall, out, why = collections.defaultdict(list), collections.defaultdict(list), {}, collections.Counter()
    for p in everybody:
        tall[tile(p)].append(p[1])
    for i, s in spawns:
        boxes[tile(s['position'])].append((i, s['position']))
    for n, ((bx, bz), group) in enumerate(sorted(boxes.items())):
        ys = tall[(bx, bz)]
        scene, names, unread = geo.scene(world, [bx * TILE - MARGIN, min(ys) - DEEP, bz * TILE - MARGIN],
                                         [(bx + 1) * TILE + MARGIN, max(ys) + 25, (bz + 1) * TILE + MARGIN])
        for i, (x, y, z) in group:
            if scene is None or any(u.near(x, z) for u in unread):
                why['the map could not be read'] += 1
                continue
            near = ((scene.low[:, 0] <= x + 4) & (scene.high[:, 0] >= x - 4) & (scene.low[:, 2] <= z + 4) & (scene.high[:, 2] >= z - 4))
            if not np.any(near):
                why['no floor'] += 1
                continue
            patch = Patch(scene.faces[near], scene.ids[near], names)
            seen = look(patch, (x, y, z))
            new = height(y, seen['floor'], seen['floor_source'] == 0)
            if new is None:
                why['no floor near'] += 1
                continue
            if look(patch, (x, new, z))['inside']:      # at the new height: who is sunk into a floor's slab is out of it there
                why['in a prop'] += 1
                continue
            why['on the terrain' if seen['floor_source'] == 0 else 'on a building or a prop'] += 1
            out[i] = new, 'terrain' if seen['floor_source'] == 0 else patch.name(seen['floor_source'])
        if n % 50 == 0:
            say('world %d: %d of %d areas, %s' % (world, n + 1, len(boxes), dict(why)))
    kind = {i: s['creature_id'] for i, s in spawns}
    aloft = floating(kind.values(), (kind[i] for i in out))
    why['with a floor, of a kind that floats'] = sum(kind[i] in aloft for i in out)
    return {i: new for i, new in out.items() if kind[i] not in aloft}, why


def lift(text, changes):
    """The file's text with new heights: `changes` is {(world, index in its creature_spawns): height}. Only those numbers change."""
    doc, at = json.loads(text), 0
    lines = text.split('\n')
    for zone in doc['zone_spawns']:
        at = lines.index('   "world_id": %d,' % zone['world_id'], at)
        at = next(i for i in range(at, len(lines)) if lines[i].startswith('   "creature_spawns": ['))
        for i, spawn in enumerate(zone['creature_spawns']):
            at = lines.index('     "position": [', at) + 2
            new = changes.get((zone['world_id'], i))
            if new is None:
                continue
            if lines[at] != '      %s,' % json.dumps(spawn['position'][1]):
                raise SystemExit('line %d is not the height of spawn %s' % (at + 1, spawn['id']))
            lines[at] = '      %s,' % json.dumps(new)
    return '\n'.join(lines)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--index', default=os.environ.get('WILDSTAR_CLIENT_INDEX'))
    ap.add_argument('--world', type=int, action='append')
    ap.add_argument('--out', default=FILE)
    ap.add_argument('--list', help='also write a table: world, creature, x, old height, new height, z, whose floor')
    ap.add_argument('--check', action='store_true', help='write nothing; exit 1 when a height would change')
    args = ap.parse_args()
    if not args.index:
        ap.error('--index or WILDSTAR_CLIENT_INDEX')
    sys.path[:0] = [os.path.join(ROOT, 'tools', d) for d in ('idle_wander', 'placement_check', 'terrain')]
    import captured
    import generate
    table, rows = captured.creatures(('flags', 'modelScale')), []
    flags = {i: r['flags'] or 0 for i, r in table.items()}
    with open(FILE) as f:
        text = f.read()
    places, changes = named(), {}
    with generate.geometry(args.index) as geo:
        for zone in json.loads(text)['zone_spawns']:
            world = zone['world_id']
            if args.world and world not in args.world:
                continue
            spawns = [(i, s) for i, s in enumerate(zone['creature_spawns']) if wanted(world, s, flags, places) or thing(world, s, places)]
            new, why = heights(geo, world, spawns, [s['position'] for s in zone['creature_spawns']],
                                lambda line: print(line, file=sys.stderr, flush=True))
            for i, s in spawns:
                if i in new and s['entity_type'] == THING:
                    scale = table.get(s['creature_id'], {}).get('modelScale')
                    if not buried(s['position'][1], new[i][0], top(geo, s, scale)):
                        del new[i]
            print('world %d: %d looked at, %d with a floor: %s' % (world, len(spawns), len(new), dict(why)))
            changes.update({(world, i): y for i, (y, _) in new.items() if y != zone['creature_spawns'][i]['position'][1]})
            for i, (y, floor) in sorted(new.items()):
                s = zone['creature_spawns'][i]
                x, old, z = s['position']
                rows.append((world, s['creature_id'], x, old, y, z, floor))
    if args.list:
        with open(args.list, 'w') as f:
            f.writelines('\t'.join(map(str, row)) + '\n' for row in rows)
    if args.check:
        return 1 if changes else 0
    with open(args.out, 'w') as f:
        f.write(lift(text, changes))
    return 0


if __name__ == '__main__':
    sys.exit(main())
