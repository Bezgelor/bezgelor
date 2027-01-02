"""Check the units the project places against the client's own floors, walls and props.

usage: python -I tools/placement_check/placement_check.py --index ClientData.index
           (--world N ... | --all | --changed-since REF) [--no-scripts] [--out DIR]

For every unit of ours in the chosen worlds, those of the data files (tools/placement_check/units.py) and those that
Elixir code places (script_units.py): the floor under it, whether it
floats over it, is sunk or stands inside a prop, and the nearest free standing spot. The control points of
controls.json run first, in every world checked that has some; a world whose control points do not all come out
as listed is reported as not trusted, and its units are not judged. Writes report.md and report.json in --out.

A finding counts only when it is not in baseline.json (the findings already known, by unit and verdict);
--write-baseline records the findings of the worlds checked there. It says where a player can stand, not
whether a player can walk there. Exit 0: no new finding; 1: a new finding; 2: a control point failed.
"""

import argparse
import collections
import glob
import json
import math
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import script_units  # noqa: E402
import units as placed  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
TILE = 128.0
MARGIN = 14.0
# Heights over the floor that count: floating above FLOAT, sunk below -SUNK; the client lowers a unit onto the
# terrain under it unless the server sends it at its own height, which counts up to SETTLE; a prop thinner than SLAB is a floor
# piece (a rug, a path), not a solid; a unit within NEAR_SPOT of a free spot is not inside anything.
FLOAT = 1.0
SETTLE = 2.0  # the client's own limit (docs/research/2026-10-09-client-error-logs.md, "Floating")
# Terrain further than this over a unit says nothing: halls and caves lie under it (the SuperMall, by 37 m).
UNDERGROUND = 10.0
SUNK = 0.4
SLAB = 0.6
NEAR_SPOT = 0.35
# A unit bound to a map prop and this close to the prop's own origin stands where the client itself puts the model.
ON_PROP = 0.1
# A unit at a height seen in retail may hang this far over the floor (the highest rightful one hangs 3.19 m up, in Outpost
# M-13). Anything higher is more likely a slip of the pen.
RETAIL_UP = 3.5
# Units that are not meant to stand on anything, by the words of their Creature2 description.
# "Failed Delivery" of quests 10418 (Illium) and 10432 (Thayd): "The returns heading to the SuperMall-in-the-Sky are
# floating listlessly around Fate's Landing."
# "Batteries Not Included" (9585): the names of the four crystals round Tech-Cache Omega, which hang 10 m up (63663 to
# 63665, 63736), and the screen of the Teleport Console over its pad (63668).
# "Snow Bow" of quest 5539: tied to the ears of the snow lopp 30786, 1.45 m up.
# 52686 is the ring a drone's pilot aims at, laid on the globs of Cankertube Swamp from above ("Rocket Surgery", #1256): the
# client's own places (QuestDirection 905), as a recording shows them.
# 31370 is the Rusty Valve on the side of a pipe in Lake Larallen, 0.15 m out of it, as a recording shows it (#3400).
# 48568 are the Burgaska Eggs heaped on a Cargo Lifter, a unit the check does not see ("Swapping Troubles", #1438).
# 20368 is the panel of a door, on the wall of the back room of the ICI's bunker, as two recordings show it (#3835).
# 58900 is the Eldan Energy Shard, which hangs over the pond of the Strange Glade as a recording shows it, up to 2.7 m
# over the bed (#2483).
# 70441 is a containment field of 99 m about its middle, which is its marker ("Anti-Primal Antics", #3872).
IN_THE_AIR = {72269, 72283, 63663, 63664, 63665, 63736, 63668, 30785, 52686, 31370, 20368, 58900, 48568, 70441}
NOT_JUDGED = re.compile(r'invisible|trigger|\blight\b|arrow|\bsign\b|hologram projector|barrier|'
                        r'\bmarker\b|flying|hover', re.I)
VERDICTS = ('fine', 'floating', 'sunk', 'inside a prop', 'inside a collision volume', 'no surface')
# The client's invisible blocking volumes (collision_cube_*, collision_sphere_*): no model a player sees.
COLLISION_VOLUME = re.compile(r'^collision_', re.I)


LOWERED = '%.2f m above the terrain, onto which the client lowers it'


def walks(unit):
    """Whether the client lowers the unit onto the terrain: only in its Walk mode (ServerEntityCreate), so not one
    sent at its own height, tipped over, hovering or swimming."""
    return not (unit.get('keep_height') or unit.get('tipped') or unit.get('off_ground'))


def suspect(unit, seen):
    """Whether a unit needs its nearest free spot: one inside a solid, with no floor, or off its floor."""
    floor = seen['floor']
    return (any(h >= SLAB for _, h in seen['inside']) or floor is None
            or not -SUNK <= unit['pos'][1] - floor <= FLOAT)


def verdict(unit, seen, spot):
    """('fine' | a fault, why): one unit's verdict from what is under it (geometry.look) and its nearest spot."""
    solid = [(n, h) for n, h in seen['inside'] if h >= SLAB]
    if solid and (spot is None or spot[0] > NEAR_SPOT):
        names = sorted({n for n, _ in solid})
        if all(COLLISION_VOLUME.search(n) for n in names):
            return 'inside a collision volume', 'inside the invisible %s' % ', '.join(names)
        return 'inside a prop', 'inside %s' % ', '.join(names)
    floor = seen['floor']
    buried = seen.get('terrain_above')
    buried = None if buried is None else buried - unit['pos'][1]
    if buried is not None and buried <= UNDERGROUND:
        # Under the ground, with nothing under it or only a floor further away than the ground: not a unit in a cave.
        if floor is None or unit['pos'][1] - floor > max(FLOAT, buried):
            return 'sunk', '%.2f m below the terrain over it' % buried
    if floor is None and seen.get('above') is not None:
        return 'sunk', '%.2f m below the surface over it' % (seen['above'] - unit['pos'][1])
    if floor is None:
        # A heightmap vertex the client flags as empty leaves no triangle; ground lies within reach.
        if spot and spot[0] <= 1.7 and abs(spot[2] - unit['pos'][1]) <= 1.2:
            return 'fine', 'the ground under it is not readable; a standing spot lies %.1f m away' % spot[0]
        return 'no surface', 'no surface under it within %.1f m above its feet or anywhere below' % 0.6
    diff = unit['pos'][1] - floor
    under = 'a prop top' if (seen['floor_source'] or 0) > 0 else 'the floor'
    if FLOAT < diff <= SETTLE and seen['floor_source'] == 0 and walks(unit):
        return 'fine', LOWERED % diff
    if diff > FLOAT:
        return 'floating', '%.2f m above %s' % (diff, under)
    if diff < -SUNK:
        return 'sunk', '%.2f m below %s' % (-diff, under)
    return 'fine', ''


def in_the_air(r):
    """A creature that floats on purpose, found floating or over nothing (inside a prop it is still a finding)."""
    return r['creature'] in IN_THE_AIR and r['verdict'] in ('floating', 'no surface')


def not_judged(r):
    """A unit not meant to stand on anything, drawn in place of a prop of the client's own map, or not drawn at all."""
    return bool(r.get('on_prop') or r.get('unseen') or NOT_JUDGED.search(r.get('name') or ''))


def check_world(geo, world, todo, names):
    """[result] for the units (or control points) of one world: each with its verdict."""
    from geometry import Patch, R, Unread, look, spots
    out = []
    buckets = collections.defaultdict(list)
    for u in todo:
        laid = tuple((p['socket_id'], p['plug_id'], p['flags']) for p in u.get('plugs') or [])
        buckets[(math.floor(u['pos'][0] / TILE), math.floor(u['pos'][2] / TILE), laid)].append(u)
    for (bx, bz, _), us in sorted(buckets.items()):
        ys = [u['pos'][1] for u in us]
        lower = [bx * TILE - MARGIN, min(ys) - 40, bz * TILE - MARGIN]
        upper = [(bx + 1) * TILE + MARGIN, max(ys) + 40, (bz + 1) * TILE + MARGIN]
        try:
            scene, sources, bad = geo.scene(world, lower, upper, us[0].get('plugs') or [])
        except Exception as e:  # the archive could not be read here: every unit of the box is unknown
            scene, sources, bad = None, {}, [Unread('scene', repr(e))]
        for u in us:
            r = {k: v for k, v in u.items() if k != 'plugs'}
            r['name'] = names.get(u['creature'], '')
            if scene is None:
                why = '%s: %s' % (bad[0].name, bad[0].why) if bad else 'empty'
                out.append(dict(r, verdict='unknown', why='no geometry read: %s' % why))
                continue
            origin = geo.origins.get(u['prop']) if u.get('prop') else None
            if origin and math.dist(origin, u['pos']) <= ON_PROP:
                out.append(dict(r, verdict='fine', why="in the place of the map's own %s"
                                                       % sources[u['prop']].split('/')[-1]))
                continue
            x, _, z = u['pos']
            near = ((scene.low[:, 0] <= x + R) & (scene.high[:, 0] >= x - R)
                    & (scene.low[:, 2] <= z + R) & (scene.high[:, 2] >= z - R))
            if u.get('prop'):  # the unit is drawn in place of this prop or set into it, so it is not inside it
                near &= scene.ids != u['prop']
            if not near.any():
                out.append(dict(r, verdict='unknown', why='no geometry within %.0f m' % R))
                continue
            patch = Patch(scene.faces[near], scene.ids[near], sources)
            seen = look(patch, u['pos'])
            spot = None
            if suspect(u, seen):
                found = spots(patch, u['pos'])
                spot = found[0] if found else None
            v, why = verdict(u, seen, spot)
            if v == 'floating' and u.get('retail') and u['pos'][1] - seen['floor'] <= RETAIL_UP:
                v, why = 'fine', '%s, at the height it had in retail' % why
            missing = [b for b in bad if b.near(x, z)]
            if missing and (v in ('floating', 'sunk', 'no surface') or 'the client lowers it' in why):
                # a piece near the unit could not be read: the floor under it may be the missing one
                why = 'would be %s (%s), but part of the scene could not be read: %s' % (v, why, missing[0].name.split('/')[-1])
                v = 'unknown'
            out.append(dict(r, verdict=v, why=why, floor=seen['floor'], inside=seen['inside'],
                            spot=[round(c, 2) for c in spot[1:]] if spot else None,
                            spot_distance=round(spot[0], 2) if spot else None))
    for r in out:
        if in_the_air(r):
            r.update(verdict='fine', why=r['why'] + ', on purpose')
        if not_judged(r) and r['verdict'] != 'unknown':
            r['judged'] = False
        else:
            r['judged'] = r['verdict'] != 'unknown'
    return out


def data_dir():
    """Where the tables extracted from the client are."""
    return os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(
        os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor', 'data')


def creatures():
    """({creature: its Creature2 description}, {the creatures not on the ground}) from the extracted tables. Off the
    ground: Creature2 flag 0x1000 (hover) except for objects (archetype 29), as ServerEntityCreate.creature_mode/2 has
    it, and 0x200 (swimmer). None without the tables."""
    names, off_ground = {}, set()
    for path in glob.glob(os.path.join(data_dir(), 'creatures_part*.json')):
        for r in json.load(open(path))['creature2']:
            flags = r.get('flags') or 0
            names[r['ID']] = r.get('description') or ''
            if flags & 0x200 or (flags & 0x1000 and r.get('creature2ArcheTypeId') != 29):
                off_ground.add(r['ID'])
    return (names, off_ground) if names else None


def with_scripts(reader, doc):
    """(the units of the data files and of the code, the lines of code whose units are not known), from a reader of the
    data files and the document of script_units.read (None: without the code's)."""
    units = placed.collect(reader)
    if doc is None:
        return units, []
    more, unseen = script_units.collect(doc, script_units.homes(reader, units),
                                        script_units.public_event_worlds(data_dir()))
    return units + more, unseen


def with_plugs(controls, reader):
    """The control points, each with the decoration of its `event` (if it names one)."""
    return [dict(c, plugs=[p for p in placed.plug_rows(reader, c['event']) if p['world_id'] == c['world']])
            if c.get('event') else c for c in controls]


def run_controls(geo, controls, worlds, names):
    """{world: (passed, [result])} for the worlds checked that have control points."""
    out = {}
    for world in sorted(worlds):
        mine = [dict(c, id='control:%s' % c['label'], world=world, creature=c.get('creature'), pos=c['position'])
                for c in controls if c['world'] == world]
        if not mine:
            continue
        results = check_world(geo, world, mine, names)
        for r in results:
            r['passed'] = r['verdict'] == r['expect']
        out[world] = (all(r['passed'] for r in results), results)
    return out


def _one_world(job):
    """(world, control run or None, results) of one world, in its own reader (a worker process)."""
    from geometry import Geometry
    index, world, mine, controls, names = job
    with Geometry(index) as geo:
        run = run_controls(geo, controls, {world}, names).get(world)
        got = check_world(geo, world, mine, names)
    if run is not None and not run[0]:
        for r in got:
            r['judged'] = False
    return world, run, got


def is_finding(r):
    """A unit that is wrong, or that nobody could judge (unreadable scene, a world without a map): both are
    listed in the baseline, so a new one of either fails the check."""
    return bool(r['judged'] and r['verdict'] != 'fine') or r['verdict'] == 'unknown'


def baseline_key(r):
    """What a known finding is known by: the unit's source file, world, creature, position and verdict (all our
    own data; nothing read from the client's map files)."""
    return (r['source'], r['world'], r['creature'], tuple(round(v, 2) for v in r['pos']), r['verdict'])


def load_baseline(path):
    if not os.path.exists(path):
        return set()
    return {(f['source'], f['world'], f['creature'], tuple(f['position']), f['verdict'])
            for f in json.load(open(path))['findings']}


def write_baseline(path, results, worlds):
    """The findings of `results` in `worlds`, replacing the baseline's entries of those worlds."""
    keep = [k for k in load_baseline(path) if k[1] not in worlds]
    found = [baseline_key(r) for r in results if is_finding(r)]
    rows = [{'source': s, 'world': w, 'creature': c, 'position': list(p), 'verdict': v}
            for s, w, c, p, v in sorted(set(keep) | set(found), key=lambda k: (k[1], k[0], k[2] or 0, k[3], k[4]))]
    comment = ('Known findings of tools/placement_check, by unit (our own source file, world, creature and position) '
               'and verdict: a finding listed here does not fail the check. Written by --write-baseline; an entry '
               'whose unit is fixed is dropped at the next write.')
    with open(path, 'w') as f:
        f.write('{"_comment": %s,\n "findings": [\n' % json.dumps(comment))
        f.write(',\n'.join('  ' + json.dumps(r, sort_keys=True) for r in rows))
        f.write('\n]}\n')


def render(results, control_runs, worlds, mapped, seconds, scope, unseen=()):
    """The Markdown report. `unseen`: the places in the code whose units the check cannot know."""
    lines = ['# Placement check', '',
             'Scope: %s. %d units in %d worlds, %.0f s.' % (scope, len(results), len(worlds), seconds), '',
             'It shows where a player can stand, not whether a player can walk there. Doors are left out. '
             'A unit whose description says it is invisible, a light, a sign, an arrow, a marker or a flyer is '
             'counted but not judged.', '', '## Worlds', '',
             '| world | units | judged | wrong | of them new | unknown | control points |', '|---|---|---|---|---|---|---|']
    by = collections.defaultdict(list)
    for r in results:
        by[r['world']].append(r)
    for w in sorted(worlds):
        rs = by[w]
        if w not in mapped:
            ctl = 'no map in the client'
        elif w in control_runs:
            ok, cs = control_runs[w]
            ctl = '%d of %d as expected%s' % (sum(c['passed'] for c in cs), len(cs), '' if ok else ': NOT TRUSTED')
        else:
            ctl = 'none: not checked against control points'
        lines.append('| %d | %d | %d | %d | %d | %d | %s |' % (
            w, len(rs), sum(r['judged'] for r in rs), sum(r['judged'] and r['verdict'] != 'fine' for r in rs),
            sum(bool(r.get('new')) for r in rs), sum(r['verdict'] == 'unknown' for r in rs), ctl))
    failed = [c for _, cs in control_runs.values() for c in cs if not c['passed']]
    if failed:
        lines += ['', '## Control points that failed', '', '| world | control | expected | got | why |',
                  '|---|---|---|---|---|']
        lines += ['| %d | %s | %s | %s | %s |' % (c['world'], c['label'], c['expect'], c['verdict'], c.get('why', ''))
                  for c in failed]
    wrong = [r for r in results if r['judged'] and r['verdict'] != 'fine']
    new = [r for r in results if r.get('new')]
    lines += ['', '## New findings (%d, not in baseline.json; units nobody could read are included)' % len(new), '']
    lines += ['- world %d, %s, %s %s at %.2f, %.2f, %.2f: %s: %s' % (r['world'], r['id'], r['creature'], r['name'][:50],
                                                                *r['pos'], r['verdict'], r['why']) for r in new] or ['None.']
    lines += ['', '## Units that are wrong (%d, known ones included)' % len(wrong), '']
    if wrong:
        lines += ['| world | unit | creature | position (x, y, z) | what is wrong | nearest free spot (x, y, z), distance |',
                  '|---|---|---|---|---|---|']
        for r in sorted(wrong, key=lambda r: (r['world'], r['id'])):
            spot = r.get('spot')
            lines.append('| %d | %s | %s %s | %.2f, %.2f, %.2f | %s: %s | %s |' % (
                r['world'], r['id'], r['creature'], r['name'][:50], *r['pos'], r['verdict'], r['why'],
                '%.2f, %.2f, %.2f (%.1f m)' % (*spot, r['spot_distance']) if spot else 'none within 6 m'))
    else:
        lines.append('None.')
    unknown = [r for r in results if r['verdict'] == 'unknown']
    if unknown:
        lines += ['', '## Units the check could not read (%d)' % len(unknown), '']
        lines += ['- world %d, %s (%s): %s' % (r['world'], r['id'], r['creature'], r['why']) for r in unknown[:50]]
        if len(unknown) > 50:
            lines.append('- and %d more (report.json)' % (len(unknown) - 50))
    if unseen:
        lines += ['', '## Places in the code that the check does not see (%d)' % len(unseen), '',
                  'These lines place a unit at a position that is only known while the server runs, such as beside a '
                  'player (`not_seen` in report.json lists them).']
    return '\n'.join(lines) + '\n'


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--index', default=os.environ.get('WILDSTAR_CLIENT_INDEX'),
                    help='ClientData.index of build 16042 (default: WILDSTAR_CLIENT_INDEX)')
    scope = ap.add_mutually_exclusive_group(required=True)
    scope.add_argument('--world', type=int, nargs='+', help='the worlds to check')
    scope.add_argument('--all', action='store_true', help='every world we place units in')
    scope.add_argument('--changed-since', metavar='REF',
                       help='only the units added, moved or bound to another prop since git commit REF (a batch: the main it started from)')
    ap.add_argument('--controls', default=os.path.join(HERE, 'controls.json'))
    ap.add_argument('--no-scripts', action='store_true',
                    help='only the units of the data files, not those that Elixir code places (they need `elixir`)')
    ap.add_argument('--out', default='.', help='directory for report.md and report.json')
    ap.add_argument('--jobs', type=int, default=1, help='worlds checked at once, one process each (default 1)')
    ap.add_argument('--baseline', default=os.path.join(HERE, 'baseline.json'))
    ap.add_argument('--write-baseline', action='store_true',
                    help="record this run's findings as known (replaces the baseline's entries of the worlds checked)")
    args = ap.parse_args(argv)
    if args.write_baseline and args.changed_since:
        ap.error('--write-baseline needs whole worlds (--world or --all), not --changed-since')
    if args.write_baseline and args.no_scripts:
        ap.error("--write-baseline needs every unit of a world: --no-scripts would drop the known findings of the scripts")
    if not args.index or not os.path.exists(args.index):
        ap.error('--index (or WILDSTAR_CLIENT_INDEX): the client ClientData.index of build 16042 is needed')

    tables = creatures()
    if not tables:
        ap.error('the creature tables extracted from the client are needed (tools/extract, BEZGELOR_DATA_DIR)')

    from geometry import Geometry
    started = time.monotonic()
    try:
        every, unseen = with_scripts(placed.working_tree(), None if args.no_scripts else script_units.read(placed.ROOT))
        before = with_scripts(placed.at_commit(args.changed_since), None if args.no_scripts
                              else script_units.read_commit(args.changed_since))[0] if args.changed_since else []
    except script_units.NoElixir as e:
        ap.error('elixir is needed to read the units that scripts place (ELIXIR names another command; '
                 '--no-scripts leaves them out): %s' % e)
    if args.changed_since:
        todo = placed.changed(every, before)
        scope_text = 'units added, moved or bound to another prop since %s' % args.changed_since
    elif args.all:
        todo, scope_text = every, 'every unit we place'
    else:
        todo = [u for u in every if u['world'] in args.world]
        scope_text = 'worlds %s' % ', '.join(map(str, args.world))
    worlds = set(args.world or []) | {u['world'] for u in todo}
    controls = with_plugs(json.load(open(args.controls))['controls'], placed.working_tree())
    names, off_ground = tables
    for u in todo + controls:
        u['off_ground'] = u.get('creature') in off_ground

    with Geometry(args.index) as geo:
        mapped = {w for w in worlds if geo.mapped(w)}
        todo = script_units.lay_out(todo, geo.rows('world')) if any(u.get('plot') for u in todo) else todo
    jobs = [(args.index, w, [u for u in todo if u['world'] == w], [c for c in controls if c['world'] == w], names)
            for w in sorted(mapped, key=lambda w: -sum(u['world'] == w for u in todo))]
    if args.jobs > 1 and len(jobs) > 1:
        import multiprocessing
        with multiprocessing.get_context('spawn').Pool(min(args.jobs, len(jobs))) as pool:
            done = pool.map(_one_world, jobs, chunksize=1)
    else:
        done = [_one_world(job) for job in jobs]
    control_runs = {w: run for w, run, _ in done if run is not None}
    results = [r for _, _, got in done for r in got]
    for w in sorted(worlds - mapped):
        results += [dict(u, name=names.get(u['creature'], ''), verdict='unknown', judged=False,
                         why='the client has no map of world %d' % w) for u in todo if u['world'] == w]
    seconds = time.monotonic() - started
    known = load_baseline(args.baseline)
    for r in results:
        r['new'] = is_finding(r) and baseline_key(r) not in known

    os.makedirs(args.out, exist_ok=True)
    report = render(results, control_runs, worlds, mapped, seconds, scope_text, unseen)
    open(os.path.join(args.out, 'report.md'), 'w').write(report)
    json.dump({'scope': scope_text, 'seconds': round(seconds, 1), 'results': results, 'not_seen': unseen,
               'controls': {str(w): cs for w, (_, cs) in control_runs.items()}},
              open(os.path.join(args.out, 'report.json'), 'w'), indent=1, default=float)
    wrong = sum(r['judged'] and r['verdict'] != 'fine' for r in results)
    new = sum(r['new'] for r in results)
    failed = any(not ok for ok, _ in control_runs.values())
    if args.write_baseline:
        # a world whose control points failed is not trusted: it has no judged units, and keeps its entries
        write_baseline(args.baseline, results, mapped - {w for w, (ok, _) in control_runs.items() if not ok})
    print('%d units in %d worlds, %d wrong, %d unknown, %d new findings; control points %s; %.0f s; %s' % (
        len(results), len(worlds), wrong, sum(r['verdict'] == 'unknown' for r in results), new,
        'failed' if failed else 'passed' if control_runs else 'none', seconds, os.path.join(args.out, 'report.md')))
    return 2 if failed else 1 if new and not args.write_baseline else 0


if __name__ == '__main__':
    sys.exit(main())
