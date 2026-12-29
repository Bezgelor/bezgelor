#!/usr/bin/env python3
"""Where the citizens of our own design stand in Thayd (`CITIZENS` of generate.py): a few who stroll, and pairs and threes in a talk, at
Fortune's Ground and round the Transmat, where the people of Shade's Eve stand during that event.

    python -I tools/designed_spawns/citizens.py --index ClientData.index

prints the rows. Needs the client's map (tools/placement_check). A place is on the terrain, within NEAR m of a captured spot of the
event's people and on a clear way from it, GAP m or more from every unit, LANE m from the ways of who patrols, and WIDE m from whom players
come to and from every object; a stroller has ways to go (tools/idle_wander) that keep off them too. All of it holds with the decoration of
the events (designed_live_event_plugs.json) and without. Places near the people whom the captures have there come first. Nowhere do more
than MOST walk within SIGHT m."""
import argparse
import collections
import json
import math
import os
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), 'idle_wander'))
import around  # noqa: E402
import captured  # noqa: E402
import choose  # noqa: E402
import generate as idle  # noqa: E402

WORLD = 51
EVENT = {62672, 65078, 63388, 63389, 63390, 63391}      # Horrible Hooligans, Shakedown Victims, Shade's Eve Revelers
# What it is called: a box (x, z), how many stroll, the sizes of the groups that talk.
SITES = [("Fortune's Ground", (3780, 4030, -1940, -1650), 6, (3, 2)),
         ('the Transmat square and the east auction', (4165, 4385, -2465, -2260), 5, (2, 2))]
NEAR, GAP, WIDE, APART, BETWEEN, SIGHT, MOST, LANE = 12.0, 2.5, 5.0, 22.0, 20.0, 100.0, 23, 4.0
# Creatures that stand in Thayd already, none with a quest, a ware, a spell, an effect or a condition: men and women of four races.
WHO = [19770, 47976, 47977, 48013, 47979, 47978, 19772, 47980, 47981, 47982, 47983]
TALKERS = [*WHO, 47975]     # (a Granok man: the number is also a spell's in a script, so none of them strolls)
# These two make no gesture (creature_ambient_emotes.json), so where one would stand in a talk, SPEAKER does, its looks from the last to the first.
QUIET, SPEAKER = {47976, 47979}, 47978


def looks():
    """{creature: [(display, outfit, level)]} as captured in Thayd."""
    out = collections.defaultdict(list)
    for z in captured.load('creature_spawns.json')['zone_spawns']:
        for s in z['creature_spawns'] if z['world_id'] == WORLD else ():
            if s['creature_id'] in TALKERS:
                level = next((int(v['value']) for v in s['stat_overrides'] if v['stat_id'] == 10), 0)
                look = (s['display_info'], s['outfit_info'], level)
                if look not in out[s['creature_id']]:
                    out[s['creature_id']].append(look)
    return out


def lanes():
    """A point a metre of the ways that captured units go in Thayd (their patrols and splines)."""
    ids = {s['patrol_path_id'] for z in captured.load('creature_spawns.json')['zone_spawns'] if z['world_id'] == WORLD
           for s in z['creature_spawns'] + z['object_spawns'] if s.get('patrol_path_id')}
    ids |= {e['spline']['spline_id'] for e in captured.load('entity_splines.json')['by_world'][str(WORLD)]}
    nodes, out = collections.defaultdict(list), []
    for part in range(1, 5):
        for n in captured.rows('Spline2Node_part%d.json' % part, ('splineId', 'ordinal', 'position0', 'position1', 'position2')):
            if n['splineId'] in ids:
                nodes[n['splineId']].append((n['ordinal'], (n['position0'], n['position1'], n['position2'])))
    for some in nodes.values():
        way = [p for _, p in sorted(some)]
        for a, b in zip(way, way[1:]):
            n = max(math.ceil(math.dist(a, b)), 1)
            out += [tuple(a[k] + (b[k] - a[k]) * t / n for k in range(3)) for t in range(n + 1)]
    return out


def turn(*key):
    return zlib.crc32(json.dumps(key).encode())


def yaw(a, b):
    """The yaw of a unit at a that looks at b."""
    t = math.atan2(b[0] - a[0], b[2] - a[2]) + math.pi
    return round(math.atan2(math.sin(t), math.cos(t)), 4)


def free(scene, body, a, b):
    """Is the straight way from a to b clear and as high as it was, in this scene?"""
    if math.dist(a, b) < 0.05:
        return True
    result, path = scene.project([(a[0], a[2]), (b[0], b[2])], start_y=a[1], body=body)
    return result.status == 'clear' and abs(path[-1][1] - b[1]) < 0.3


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--index', required=True)
    args = ap.parse_args()
    rules, walkers, _ = choose.chosen()
    with open(idle.OUT) as f:
        rows = json.load(f)['worlds'][str(WORLD)]
    units = [u for u in captured.units(rules.table, {WORLD}) if u['display'] != around.INVISIBLE]
    placed = [u for u in captured.placed(rules.table) if u['world'] == WORLD and u['for'] not in ('citizen', 'talker')]
    spots = [u for u in units if u['creature'] in EVENT]
    folk = [u['position'] for u in units if u['race'] in choose.PEOPLE and not u['type'] and u['creature'] not in EVENT]
    routes = collections.defaultdict(list)
    for p in lanes():
        routes[around.cell(p)].append(p)
    guests = [s for e in captured.load('designed_live_event_spawns.json')['events'].values() for s in e['spawns'] if s['world_id'] == WORLD]
    plugs = [p for e in captured.load('designed_live_event_plugs.json')['events'].values() for p in e['plugs'] if p['world_id'] == WORLD]
    others = around.Around(WORLD, units, {(WORLD, *r[:4]) for r in rows}, rules.body, rules.serves)
    idle.claim({WORLD: rows}, {WORLD: others}, lambda r: rules.width({'creature': r[0]}))
    grid, keep = collections.defaultdict(list), collections.defaultdict(list)
    for u in units + placed:
        grid[around.cell(u['position'])].append(u['position'])
        if u['type'] or rules.serves(u):
            keep[around.cell(u['position'])].append(u['position'])
    for s in guests:
        for where in (grid, keep):
            where[around.cell(s['position'])].append(s['position'])
    ways = collections.defaultdict(list)        # the places of who walks already, and of ours
    for r in rows:
        ps = [(r[1], r[2], r[3])] + [tuple(r[1 + k] + r[7][i + k] / 100 for k in range(3)) for i in range(0, len(r[7]), 3)]
        for p in ps:
            ways[around.cell(p)].append(p)
    walk = [r[1:4] for r in rows]
    seen, who, out, why, quiet = looks(), collections.Counter(), [], collections.Counter(), 0
    far = lambda where, p, d: all(math.dist(p, q) >= d for q in around.near(where, p, d))     # noqa: E731

    def in_turn(ids):
        """The creatures, those first that were taken least."""
        return sorted(ids, key=lambda i: (who[i], ids.index(i)))

    def person(i):
        """The creature, and its looks in turn."""
        who[i] += 1
        return i, seen[i][(who[i] - 1) % len(seen[i])]

    def ways_of(scene, dressed, names, water, u, width):
        """Has this one ways to go, as tools/idle_wander will look for them, that keep off all services and objects and are clear with the
        decoration too?"""
        p, tall = u['position'], idle.headroom(max(rules.body(u), width))
        rules.chose[id(u)] = choose.OTHERS
        body = idle.Walks(scene, water, p, choose.CLOSE_BY, width, tall, 0.0, u, others, False).body
        for circle in idle.circles(rules, u):
            before = {c: list(v) for c, v in others.places.items()}
            got, _ = idle.unit_walks(scene, names, water, u, circle, width, tall, others, rules.hostile(u))
            ps = got and [tuple(p[k] + got[0][i + k] / 100 for k in range(3)) for i in range(0, len(got[0]), 3)]
            line = got and [tuple(a[k] + (b[k] - a[k]) * t / 8 for k in range(3)) for i, j, _ in got[1]
                            for a, b in [((p, *ps)[i], (p, *ps)[j])] for t in range(9)]
            if got and len(got) == 2 and len(ps) >= 4 and all(far(keep, q, WIDE - 1.5) for q in line) and all(
                    free(dressed, body, a, b) for a, b in zip(line, line[1:]) if math.dist(a, b) < circle):
                return True
            others.places = collections.defaultdict(list, before)
        return False

    with idle.geometry(args.index) as geo:
        from geometry import Patch
        water = idle.Water(geo, WORLD)
        for site, (x0, x1, z0, z1), strollers, groups in SITES:
            here = [u['position'] for u in spots if x0 <= u['position'][0] <= x1 and z0 <= u['position'][2] <= z1]
            ys = [p[1] for p in here]
            tiles = collections.defaultdict(list)
            for i in range(int(x1 - x0) // 2):
                for j in range(int(z1 - z0) // 2):
                    x, z = x0 + 2 * i + turn(i, j, 'x') % 100 / 50, z0 + 2 * j + turn(i, j, 'z') % 100 / 50
                    old = min(here, key=lambda p: math.hypot(p[0] - x, p[2] - z))
                    if math.hypot(old[0] - x, old[2] - z) <= NEAR:
                        tiles[(int(x // 64), int(z // 64))].append((x, old, z))
            good = []
            for (bx, bz), some in sorted(tiles.items()):
                scene, names, unread = geo.scene(WORLD, [bx * 64 - 16, min(ys) - 25, bz * 64 - 16], [bx * 64 + 80, max(ys) + 25, bz * 64 + 80])
                dressed, _, more = geo.scene(WORLD, [bx * 64 - 16, min(ys) - 25, bz * 64 - 16], [bx * 64 + 80, max(ys) + 25, bz * 64 + 80], plugs)
                if scene is None or dressed is None or unread or more:
                    why['the map could not be read'] += len(some)
                    continue
                for x, old, z in some:
                    near = ((scene.low[:, 0] <= x + 4) & (scene.high[:, 0] >= x - 4) & (scene.low[:, 2] <= z + 4) & (scene.high[:, 2] >= z - 4))
                    if not near.any():
                        continue
                    floor, source, inside = idle.floor_at(Patch(scene.faces[near], scene.ids[near], names), (x, old[1] + 0.5, z))
                    if floor is None or source != 0 or inside or abs(floor - old[1]) > 2 or water.depth(x, floor, z) > 0:
                        why['no terrain to stand on'] += 1
                        continue
                    p = (round(x, 2), round(floor, 3), round(z, 2))
                    if not far(grid, p, GAP) or not far(keep, p, WIDE) or not far(ways, p, 1.5) or not far(routes, p, LANE):
                        why['somebody or something is there'] += 1
                        continue
                    u = {'world': WORLD, 'creature': WHO[0], 'position': p, 'name': 'Thayd Citizen', 'race': 69, 'type': 0, 'yaw': 0.0,
                         'faction': 171, 'display': 1, 'route': False}
                    rules.chose[id(u)] = choose.OTHERS
                    w = idle.Walks(scene, water, p, choose.CLOSE_BY, 0.5, idle.HEIGHT, 0.0, u, others, False)
                    if w.apart is not None or not free(dressed, w.body, p, (p[0] + 0.3, p[1], p[2])):
                        why['touches a wall or a decoration'] += 1
                        continue
                    d = math.hypot(old[0] - x, old[2] - z)
                    q = (old[0] + (x - old[0]) * 1.2 / d, old[2] + (z - old[2]) * 1.2 / d)
                    if d > 1.5 and scene.project([(x, z), q], start_y=floor, body=w.body)[0].status != 'clear':
                        why['no clear way from the old spot'] += 1
                        continue
                    company = min(math.dist(p, q) for q in folk)
                    good.append(((company // 15, turn(p, 'order')), p, scene, names, u, dressed))
            good.sort(key=lambda g: g[0])
            why['places at ' + site] = len(good)
            homes, middles = [], []
            for size in groups:     # first those who talk: they need the room
                for _, p, scene, names, u, dressed in good:
                    if any(math.dist(p, m) < 2 * BETWEEN for m in middles):
                        continue
                    r, t = 0.85 if size == 2 else 1.05, turn(p, 'turn') % 628 / 100
                    ps = [(round(p[0] + r * math.sin(t + 2 * math.pi * k / size), 2), p[1], round(p[2] + r * math.cos(t + 2 * math.pi * k / size), 2))
                          for k in range(size)]
                    w = idle.Walks(scene, water, p, choose.CLOSE_BY, 0.5, idle.HEIGHT, 0.0, u, others, False)
                    legs = [scene.project([(p[0], p[2]), (q[0], q[2])], start_y=p[1], body=w.body) for q in ps]
                    if any(a.status != 'clear' or abs(b[-1][1] - p[1]) > 0.25 for a, b in legs) or not all(
                            far(grid, q, GAP) and free(dressed, w.body, p, q) for q in ps):
                        continue
                    middles.append(p)
                    for q, (_, path) in zip(ps, legs):
                        i, look = person(in_turn(TALKERS)[0])
                        if i in QUIET:
                            i, look = SPEAKER, seen[SPEAKER][-1 - quiet % len(seen[SPEAKER])]
                            quiet += 1
                        q = (q[0], round(float(path[-1][1]), 3), q[2])
                        out.append(['talker', site, i, *q, yaw(q, p), *look])
                        others.stands({'position': q}, 0.5)
                        grid[around.cell(q)].append(q)
                    break
                else:
                    why['no room for a group of %d' % size] += 1
            for _, p, scene, names, u, dressed in good:
                if len(homes) == strollers:
                    break
                if any(math.dist(p, h) < APART for h in homes) or any(math.dist(p, m) < 6 for m in middles) or not far(grid, p, GAP):
                    continue
                there = [q for q in walk if math.dist(p, q) <= SIGHT]
                if len(there) >= MOST or any(sum(math.dist(q, v) <= SIGHT for v in walk) >= MOST for q in there):
                    why['as many walk there as may'] += 1
                    continue
                got, tried = None, set()
                for i in in_turn(WHO):      # the first whose size has ways here
                    width = rules.width({'creature': i})
                    if width in tried:
                        continue
                    tried.add(width)
                    got = ways_of(scene, dressed, names, water, {**u, 'creature': i}, width)
                    if got:
                        break
                if not got:
                    why['no ways to go'] += 1
                    continue
                homes.append(p)
                walk.append(p)
                i, look = person(i)
                out.append(['citizen', site, i, *p, round(turn(p, 'yaw') % 6283 / 1000 - math.pi, 4), *look])
                others.homes[around.cell(p)].append((p, width, (WORLD, i, *p)))
                grid[around.cell(p)].append(p)
            why['stroll at ' + site] = len(homes)
    print(dict(why), file=sys.stderr)
    print('most within %d m: %d' % (SIGHT, max(sum(math.dist(a, b) <= SIGHT for b in walk) for a in walk
                                               if 3700 < a[0] < 4500 and -2600 < a[2] < -1550)), file=sys.stderr)
    for r in out:
        print('    %r,' % (tuple(r),))


if __name__ == '__main__':
    main()
