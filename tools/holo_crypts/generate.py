#!/usr/bin/env python3
"""The Holo-Crypts of the open world, from the client's own maps: where the dead wake.

    WILDSTAR_CLIENT_INDEX=<Patch/ClientData.index> python3 -I tools/holo_crypts/generate.py [--check] [--world N ...] [--jobs N]

Writes apps/bezgelor_data/priv/data/holo_crypts.json (`--check`: exit 1 when it differs). Needs NumPy, the client's
archive and the tables extracted from it (`BEZGELOR_DATA_DIR`). `BezgelorWorld.HoloCrypt` reads the file.

The client has no table of them, but its maps place the structure itself, one model everywhere
(PRP_Holocrypt_000.m3). Recordings of the live game show players waking beside it, two to three meters from its middle,
looking away from it (docs/design/designed-values.md, "Death").

  * **Which ones.** Those with a spawn of their world within `NEAR` meters. The rest stand where the server has nothing.
    Several worlds share a map (51, 426 and 990): each takes those among its own spawns.
  * **Whose.** `side` is `dominion`, `exile` or null: anyone may wake there. The first that says so:
      1. a Transmat Terminal within `CAMP_TERMINAL` meters: the side it binds (BindPoint.bindPointFactionEnum), or anyone;
      2. Settler Depots, whose Creature2 rows name their side: anyone where both sides have one within `CAMP_DEPOTS`
         meters, the side whose depot alone stands within `IN_CAMP`;
      3. that side's units (Creature2.factionId) within `CAMP` meters where they outnumber the other's `CLEAR` to 1.
         The units are the captured, the sighted and the designed ones. `derived`, or `guess` where units of both stand.
    `OPEN` corrects what these miss. Where nothing decides, anyone may wake there, but in a region (the top zone over
    the place) of one side it is that side's: so an enemy wakes in no capital. A region is a side's where every
    terminal of it binds that side alone (Illium, Deradune, Ellevar, Auroria; Thayd, Algoroc, Celestion, Galeras), or,
    without a terminal, where all its clear camps are (the starting zones).
  * **Where the player stands.** On the client's own floor, `RING` meters from the middle, the free spot nearest to
    the structure's front, from which a player can walk away (the walk's word, or the client's: `WALKED`); facing away from it.
    Where a hostile creature stands close (`AWAY`), the spot farthest from it.
  * **Left out** (`left_out`, with the reason): one with no such spot, or none out of a hostile creature's sight
    (`WATCHED`). `test/death/map_holo_crypts_test.exs` asks every creature near every spot.
"""
import argparse
import collections
import json
import math
import multiprocessing
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path[:0] = [os.path.join(ROOT, 'tools', *p) for p in
                (('archive',), ('tbl_extractor',), ('research', 'npe'), ('placement_check',), ('traversal',))]
import unpack  # noqa: E402
from prop_bindings import area_records, map_of_world  # noqa: E402

DATA = os.path.join(ROOT, 'apps/bezgelor_data/priv/data')
OUT = os.path.join(DATA, 'holo_crypts.json')
SPAWNS = ('creature_spawns.json', 'creature_spawns_jabbithole.json')
DESIGNED = ('designed_spawns.json', 'designed_scenery.json')
MODEL = 'prp_holocrypt_000.m3'
NEAR, CAMP, CLEAR = 150.0, 60.0, 2
CAMP_TERMINAL, CAMP_DEPOTS, IN_CAMP = 110.0, 110.0, 30.0
LEVEL = 40.0                      # and this near in height: a map has a spare one 437 m over the Alpha Complex
BATCH = 6
TRIES = 12     # free spots with no way out before a structure is given up: they lie on one floor
# (world, prop): the hostile creature (Creature2) in the camp that would notice who wakes in front.
AWAY = {(22, 2261060): 30266, (1421, 4691446): 44029, (1421, 4691448): 27376, (1658, 6039518): 33985}
# The walk finds no way out of these; in the client one walks away. Three stand at an edge one drops from (Thermock Hold's
# platform 19 m, the other two 9 and 17 m), Farside's two on round platforms a step above the ground.
WALKED = {(51, 2795408), (51, 2168430), (51, 1391219), (1421, 6044675), (1421, 6044741)}
# Camps both sides use, which their units do not show.
OPEN = {(1061, 1753730): "Joresh's Hunting Camp: Builder Salvitza (42179) of the Dominion and Builder Spinglir of the Exiles"}
WATCHED = {(1658, 6039517): 'an Icy Guardian (34171) stands 5.9 m from it and notices a player on every side'}
RING = (2.5, 3.0, 2.0, 3.5)       # meters from the middle, the best first
LIFT = 0.1                        # over the floor: the client does not lift a body out of the ground
SIDES = {166: 'dominion', 170: 'dominion', 167: 'exile', 171: 'exile'}
COMMENT = ("The Holo-Crypts of the client's maps, where the dead of the open world wake (tools/holo_crypts/generate.py). "
           "`position`: the structure (prop `prop`); `wake`: where the player stands and looks (yaw); `side`: whose, null for anyone's; "
           "`units`: the Dominion's and the Exiles' units round it; `open`: its camp's terminal or depots, or `OPEN` in the "
           "generator, say that both sides use it; `region`: the side is that of its region.")
BASIS = ("The structure and its place are the client's map's (prop `prop`, PRP_Holocrypt_000.m3), the waking spot is computed on "
         "the client's floor. The side is that of the camp's Transmat Terminal (BindPoint), else of its Settler Depots, else of "
         "the units that outnumber the other side's 2 to 1, else of its region. One is open by hand (`OPEN`): at Joresh's "
         "Hunting Camp (1753730) the Exiles' builder stands 36 m from it, the Dominion's 83 m, outside the 60 m. A guess would "
         "be settled by a recording of a player of one side who wakes there or passes it by.")


def load(name):
    for base in (os.environ.get('BEZGELOR_DATA_DIR'), DATA):
        path = base and os.path.join(base, name)
        if path and os.path.exists(path):
            with open(path) as f:
                data = json.load(f)
            return data if isinstance(data, list) else next(v for v in data.values() if isinstance(v, list))
    sys.exit(f'{name}: not in BEZGELOR_DATA_DIR ({os.environ.get("BEZGELOR_DATA_DIR")}) nor in {DATA}')


def flat(a, b):
    return math.hypot(a[0] - b[0], a[2] - b[2])


def side_of(dominion, exile, terminal=None, depots=()):
    """(side or None, provenance) of a crypt: `terminal` the side the camp's terminal binds (0 anyone, 1 the Exiles,
    2 the Dominion), `depots` the (distance, side) of the Settler Depots near, then that many units of each side."""
    if terminal is not None:
        return {1: 'exile', 2: 'dominion'}.get(terminal), 'derived'
    if len({side for _, side in depots}) == 2:
        return None, 'derived'
    inside = {side for far, side in depots if far <= IN_CAMP}
    if inside:
        return inside.pop(), 'derived'
    big, small = max(dominion, exile), min(dominion, exile)
    side = None if big == 0 or big < CLEAR * small else ('dominion' if dominion > exile else 'exile')
    return side, 'guess' if small else 'derived'


def spawns():
    """{world: [(position, faction, creature, zone, whether it is a depot)]} of the captured, the sighted and the
    designed creatures (these without their zone), and
    {world: [(position, side a terminal binds: 0 anyone, 1 the Exiles, 2 the Dominion)]}."""
    factions, binds, terminals, depots = {}, {}, collections.defaultdict(list), set()
    sides = {b['ID']: b['bindPointFactionEnum'] for b in load('bind_points.json')}
    for part in range(1, 100):
        name = f'creatures_part{part}.json'
        if not any(b and os.path.exists(os.path.join(b, name)) for b in (os.environ.get('BEZGELOR_DATA_DIR'), DATA)):
            break
        for c in load(name):
            factions[c['ID']] = c.get('factionId')
            if 'Settler Depot' in (c.get('description') or ''):
                depots.add(c['ID'])
            if c.get('bindPointId') in sides:
                binds[c['ID']] = sides[c['bindPointId']]
    out = collections.defaultdict(list)
    for name in SPAWNS:
        with open(os.path.join(DATA, name)) as f:
            for zone in json.load(f)['zone_spawns']:
                for s in zone['creature_spawns']:
                    out[zone['world_id']].append((s['position'], factions.get(s['creature_id']), s['creature_id'], s.get('area_id')))
                for s in zone['creature_spawns'] + (zone.get('object_spawns') or []):
                    if s['creature_id'] in binds:
                        terminals[zone['world_id']].append((s['position'], binds[s['creature_id']]))
    for name in DESIGNED:
        with open(os.path.join(DATA, name)) as f:
            for s in json.load(f)['spawns']:
                out[s['world_id']].append((s['position'], factions.get(s['creature_id']), s['creature_id'], None))
    return {w: [(*u, u[2] in depots) for u in units] for w, units in out.items()}, terminals


def camp_of(world, uid, position, close, terminals):
    """(side, provenance, [the Dominion's units, the Exiles'], whether something says that anyone may use it)."""
    units = collections.Counter(SIDES.get(u[1]) for u in close if flat(u[0], position) < CAMP)
    count = [units['dominion'], units['exile']]
    if (world, uid) in OPEN:
        return None, 'guess', count, True
    far, terminal = min(((flat(p, position), side) for p, side in terminals), default=(math.inf, None))
    depots = [(flat(u[0], position), SIDES[u[1]]) for u in close
              if u[4] and u[1] in SIDES and flat(u[0], position) < CAMP_DEPOTS]
    side, provenance = side_of(*count, terminal if far < CAMP_TERMINAL else None, depots)
    said = far < CAMP_TERMINAL or len({s for _, s in depots}) == 2
    return side, provenance, count, side is None and said


def region_of(position, near, parents):
    """The top zone over a place, by the nearest creature whose zone is known; None where no zone is."""
    zoned = [u for u in near if u[3] in parents]
    if not zoned:
        return None
    zone = min(zoned, key=lambda u: math.dist(u[0], position))[3]
    while parents.get(zone) in parents:
        zone = parents[zone]
    return zone


def settle(rows, near, terminals):
    """Gives nobody's structures in a region of one side to that side (changes `rows`)."""
    parents = {z['id']: z.get('parent_zone_id') for z in load('zones.json')}
    at = [(r['world_id'], region_of(r['position'], near[r['world_id']], parents)) for r in rows]
    binding = collections.defaultdict(set)
    for world in {w for w, _ in at}:
        for position, side in terminals[world]:
            binding[world, region_of(position, near[world], parents)].add({1: 'exile', 2: 'dominion'}.get(side))
    for place, row in zip(at, rows):
        # (`open`: its terminal, its depots or `OPEN` say so)
        if row['side'] or row.get('open') or place[1] is None:
            continue
        clear = {r['side'] for p, r in zip(at, rows) if p == place and r['side'] and r['provenance'] == 'derived'}
        owner = binding.get(place) or clear
        if len(owner) == 1 and None not in owner:
            row.update(side=next(iter(owner)), region=True)


def structures(index_path, worlds):
    """{world: [(prop, position, yaw)]} of the model in each world's map."""
    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    maps = {w: p for w, p in map_of_world(index, archive).items() if w in worlds}
    found = {}
    for prefix in sorted(set(maps.values())):
        tile = re.compile(re.escape(prefix) + r'[0-9a-f]{4}\.area$')
        names = {e.path.lower() for e in index.entries if tile.match(e.path.lower())}
        found[prefix] = sorted((uid, r[0], r[3]) for uid, r in area_records(index, archive, names).items()
                               if r[1].lower() == MODEL)
    return {w: found[p] for w, p in maps.items()}


def stand(geometry, world, position, yaw, hostile=None, walked=False):
    """(spot, None) where a player wakes beside the structure, or (None, why not)."""
    import numpy as np
    from geometry import look
    from room_walk import leaves, scene, standable
    x, y, z = position
    box = np.array([40.0, 14.0, 40.0])
    s, patch, _doors, _bad = scene(geometry, world, np.array(position) - box, np.array(position) + box, set())
    tried = 0
    # from the front (a model looks along -Z) outward to both sides
    around = [(-math.sin(yaw + math.radians(t)) * ring, -math.cos(yaw + math.radians(t)) * ring)
              for ring in RING for t in (0, 30, -30, 60, -60, 90, -90, 120, -120, 150, -150, 180)]
    if hostile:
        around.sort(key=lambda d: -math.hypot(x + d[0] - hostile[0], z + d[1] - hostile[2]))
    for dx, dz in around:
        floor = look(patch, (x + dx, y + 0.8, z + dz))['floor']
        if floor is None or abs(floor - y) > 1.5 or not standable(patch, (x + dx, floor + 0.1, z + dz)):
            continue
        tried += 1
        spot = (x + dx, floor, z + dz)
        if walked or leaves(s, patch, spot):
            return {'position': [round(spot[0], 2), round(spot[1] + LIFT, 2), round(spot[2], 2)], 'yaw': round(math.atan2(-dx, -dz), 4)}, None
        if tried == TRIES:
            break
    return None, 'no way out of the spots beside it' if tried else 'no free floor beside it'


def rows_of(job):
    index_path, world, found, terminals = job
    from geometry import Geometry
    rows, out = [], []
    with Geometry(index_path) as geometry:
        for uid, position, yaw, close in found:
            side, provenance, units, said_open = camp_of(world, uid, position, close, terminals)
            row = {'prop': uid, 'world_id': world, 'position': [round(v, 2) for v in position]}
            hostile = min((u[0] for u in close if u[2] == AWAY.get((world, uid))), key=lambda p: flat(p, position), default=None)
            if (world, uid) in AWAY and hostile is None:
                sys.exit(f'{AWAY[world, uid]} no longer stands near {uid} in world {world}: AWAY is out of date')
            wake, why = (None, WATCHED[world, uid]) if (world, uid) in WATCHED else stand(
                geometry, world, position, yaw, hostile, (world, uid) in WALKED)
            if wake is None:
                out.append({**row, 'reason': why})
            else:
                rows.append({**row, 'wake': wake, 'side': side, 'units': units, 'provenance': provenance,
                             **({'open': True} if said_open else {})})
    return rows, out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--index', default=os.environ.get('WILDSTAR_CLIENT_INDEX'))
    ap.add_argument('--world', type=int, action='append', help='print the rows of this world only, write nothing')
    ap.add_argument('--jobs', type=int, default=1)
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    if not args.index:
        ap.error('--index or WILDSTAR_CLIENT_INDEX: the ClientData.index of your client')
    near, terminals = spawns()
    worlds = set(args.world or near)
    # an instanced world has its own waking places (its instance document)
    instanced = {w['ID'] for w in load('World.json') if w.get('type')}
    props = structures(args.index, worlds - instanced)
    for world, uid in {*AWAY, *WALKED, *OPEN, *WATCHED}:
        if world in props and uid not in {s[0] for s in props[world]}:
            sys.exit(f'no structure {uid} in world {world}: AWAY, WALKED, OPEN or WATCHED is out of date')
    # (a few structures a job: each takes seconds, and one map has eighty)
    jobs = []
    for world, structure in sorted((w, s) for w, found in props.items() for s in found):
        close = [u for u in near[world] if flat(u[0], structure[1]) < NEAR and abs(u[0][1] - structure[1][1]) < LEVEL]
        if not close:
            continue
        if not jobs or jobs[-1][1] != world or len(jobs[-1][2]) == BATCH:
            jobs.append((args.index, world, [], terminals[world]))
        jobs[-1][2].append((*structure, close))
    with multiprocessing.Pool(args.jobs) as pool:
        done = pool.map(rows_of, jobs, chunksize=1)
    rows = [r for got, _ in done for r in got]
    out = [r for _, got in done for r in got]
    settle(rows, near, terminals)
    if args.world:
        print(json.dumps({'crypts': rows, 'left_out': out}, indent=1))
        return
    text = json.dumps({'_comment': COMMENT, 'basis': BASIS, 'crypts': rows, 'left_out': out}, indent=1) + '\n'
    if args.check:
        with open(OUT) as f:
            same = f.read() == text
        print('up to date' if same else f'{OUT} differs: run without --check')
        sys.exit(0 if same else 1)
    with open(OUT, 'w') as f:
        f.write(text)
    print(f'wrote {len(rows)} crypts in {len({r["world_id"] for r in rows})} worlds, {len(out)} left out')


if __name__ == '__main__':
    main()
