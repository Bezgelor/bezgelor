#!/usr/bin/env python3
"""The ground of the warplot plugs: `apps/bezgelor_data/priv/data/warplot_battle_ground.json`.

A warplot plug brings its own props and, on some of its cells, its own ground, so the floor of a plot depends on the plug
that is on it, and the server does not know it. For every plug this tool lays its plug world (HousingPlugItem.worldIdPlug00
to 03, the one of the side's facing, HousingPropertyInfo.housingFacingEnum) on each plot of the battle map (World 1610)
that takes it, with the geometry reader of tools/placement_check, and measures

  * `floor`: the height of the ground in the middle of the plot, where the plug's building stands;
  * `posts`: 14 places around the building where a guard can stand, evenly spread: on a floor, with headroom, outside every
    prop, and as near to 11 m from the middle as there is a free place. Only for a plug with guards around it.

A row is one plug world on one plot (`socket`, its WorldSocket) and the plugs that have it. `floor` is a height of the map;
a post is metres from the middle of the plot and a height of the map. The ring, its radius and the number of posts are ours: no source says where
the guards stood. It needs NumPy and your own client:

    export WILDSTAR_CLIENT_INDEX=<install>/Patch/ClientData.index
    python3 -I tools/warplots/plug_ground.py [--check]

`--check` exits 1 when the committed file would change.
"""
import argparse
import json
import math
import multiprocessing
import os
import sys

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / 'tools' / 'placement_check'))
from geometry import GROUND, HEAD, PROPS, Geometry, Patch, R  # noqa: E402

DATA = ROOT / 'apps' / 'bezgelor_data' / 'priv' / 'data'
OUT = DATA / 'warplot_battle_ground.json'
WORLD = 1610
POSTS = 14                                          # the most guards a plug has around it
RADII = [11, 10, 12, 9, 13, 14, 15, 8, 16, 17, 18, 19, 20]
TURNS = [0, 4, -4, 8, -8, 12, -12]                  # degrees, short of halfway to the next post
BESIDE = 0.5                                        # metres a guard is wide, to each side
APART = 2.5                                         # metres between two of them, at least
LEVELS = [1.2, 4.0]                                 # a post's floor is this near the building's: at best, at most


def patch(scene, names, x, z):
    near = ((scene.low[:, 0] <= x + R) & (scene.high[:, 0] >= x - R)
            & (scene.low[:, 2] <= z + R) & (scene.high[:, 2] >= z - R))
    return Patch(scene.faces[near], scene.ids[near], names) if near.any() else None


def ground(scene, names, x, z):
    """The height of the ground, props left out."""
    p = patch(scene, names, x, z)
    k, y = p.column(x, z)
    heights = y[p.up[k] & (p.ids[k] == 0)]
    return float(heights.max())


def stands(scene, names, x, z, level, within):
    """The height of the floor at (x, z) where a unit can stand, the nearest to `level` and `within` it; None without one."""
    p = patch(scene, names, x, z)
    if p is None:
        return None
    k, y = p.column(x, z)
    free = [float(h) for h, up, tread in zip(y, p.up[k], p.tread[k])
            if up and tread and abs(h - level) <= within and not p.inside(k, y, h + 0.05) and p.headroom(y, h) >= HEAD]
    return min(free, key=lambda h: abs(h - level)) if free else None


def place(scene, names, x, z, floor, radius, angle, within):
    """[dx, y, dz] on the ring of `radius` at `angle`, when a guard can stand there; else None."""
    dx, dz = round(radius * math.cos(angle), 1), round(radius * math.sin(angle), 1)
    here = []
    for bx, bz in ((0, 0), (BESIDE, 0), (-BESIDE, 0), (0, BESIDE), (0, -BESIDE)):
        here.append(stands(scene, names, x + dx + bx, z + dz + bz, floor, within))
        if here[-1] is None or abs(here[-1] - here[0]) > 0.4:
            return None
    return [dx, round(here[0], 2), dz]


def apart(at, others):
    return all(math.hypot(at[0] - o[0], at[2] - o[2]) >= APART for o in others if o)


def posts(scene, names, x, z, floor):
    """The 14 posts, by their angle. Where a building of the plug takes the whole of one's share of the ring, that post
    goes to a free place elsewhere. All of them keep APART from each other."""
    found = []
    for n in range(POSTS):
        angle = 2 * math.pi * n / POSTS
        tries = (place(scene, names, x, z, floor, radius, angle + math.radians(turn), within)
                 for within in LEVELS for radius in RADII for turn in TURNS)
        found.append(next((at for at in tries if at and apart(at, found)), None))
    for n in [n for n, at in enumerate(found) if at is None]:
        for radius, degrees in ((radius, degrees) for radius in (11, 13, 15, 18, 21) for degrees in range(0, 360, 15)):
            at = place(scene, names, x, z, floor, radius, math.radians(degrees), LEVELS[-1])
            if at and apart(at, found):
                found[n] = at
                break
        else:
            return None
    return sorted(found, key=lambda at: math.atan2(at[2], at[0]) % (2 * math.pi))


def opened(index):
    """(Each process reads the archive for itself.)"""
    global geo
    geo = Geometry(index).__enter__()


def measure(job):
    """The rows of one plug world on each of its plots."""
    world, plots, stationed, plugs = job
    rows = []
    for socket, (x, y, z) in plots:
        laid = [{'plug_id': world, 'flags': GROUND | PROPS, 'socket_id': socket}]
        scene, names, bad = geo.scene(WORLD, [x - 28, y - 40, z - 28], [x + 28, y + 60, z + 28], laid)
        if bad:
            print('world %d: not read: %s' % (world, bad[0].name), file=sys.stderr)
        floor = ground(scene, names, x, z)
        row = {'plugs': plugs, 'socket': socket, 'floor': round(floor, 2)}
        if stationed:
            row['posts'] = posts(scene, names, x, z, floor)
            if not row['posts']:
                print('world %d, socket %d: no free place for a post' % (world, socket), file=sys.stderr)
        rows.append(row)
    return rows


def build(index, jobs):
    battle = json.load(open(DATA / 'instances' / 'warplot-battle.json'))
    plugs = json.load(open(DATA / 'warplot_battle_plugs.json'))
    with Geometry(index) as client:
        item, properties = client.rows('housingplugitem'), client.rows('housingpropertyinfo')
    todo = {}                                       # (plug world, kind of plot, side): (guards, plugs)
    for side, base in battle['pvp']['sides'].items():
        column = 'worldIdPlug0%d' % properties[base['property']]['housingFacingEnum']
        for family in plugs['families']:
            for plug in family['plugs']:
                key = (item[plug['plug']][column], family['kind'], side)
                stationed, same = todo.get(key, (0, []))
                todo[key] = (max(stationed, plug['stationed']), same + [plug['plug']])
    todo = [(world, [(p['socket_id'], p['position']) for p in battle['pvp']['sides'][side]['plots'] if p['kind'] == kind], *of)
            for (world, kind, side), of in sorted(todo.items())]
    with multiprocessing.Pool(jobs, opened, (index,)) as pool:
        grounds = [row for rows in pool.map(measure, todo, chunksize=1) for row in rows]
    if any(row.get('posts', True) is None for row in grounds):
        sys.exit(1)
    return {
        '_comment': 'The ground of each warplot plug (BezgelorData.Warplots). Generated: change tools/warplots/plug_ground.py, '
                    'not this file.',
        'generated_by': 'tools/warplots/plug_ground.py',
        'provenance': 'derived',
        'basis': "Measured on the client's own map with the plug on its WorldSocket: the ground in the middle of the plot, and free "
                 'places to stand on a ring around it. That the building stands in the middle and the guards on a ring of 11 m is a '
                 'guess: no source gives their places.',
        'grounds': grounds,
    }


def text(doc):
    head = {k: v for k, v in doc.items() if k != 'grounds'}
    rows = ',\n'.join('  ' + json.dumps(row) for row in doc['grounds'])
    return json.dumps(head, indent=1)[:-2] + ',\n "grounds": [\n' + rows + '\n ]\n}\n'


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--index', default=os.environ.get('WILDSTAR_CLIENT_INDEX'), help="your client's ClientData.index")
    ap.add_argument('--jobs', type=int, default=4, help='plug worlds measured at once, about 300 MB each')
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    if not args.index or not os.path.exists(args.index):
        ap.error("name your client's ClientData.index (--index or WILDSTAR_CLIENT_INDEX)")
    body = text(build(args.index, args.jobs))
    if args.check:
        same = OUT.exists() and OUT.read_text() == body
        print('up to date' if same else 'stale: run tools/warplots/plug_ground.py')
        sys.exit(0 if same else 1)
    OUT.write_text(body)
    print('%d rows -> %s' % (body.count('"socket":'), OUT))


if __name__ == '__main__':
    main()
