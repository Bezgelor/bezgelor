#!/usr/bin/env python3
"""Ruins of Kel Voreth: places from the retail sightings of the Jabbithole archive.

The research pass (tools/research/kel_voreth.py, docs/dungeons/ruins-of-kel-voreth.md) put the
dungeon's objects on rings around the anchors of their objectives, because no client table holds
their places. The Jabbithole addon (2014 to 2016) logged where its users saw each creature and
object: the archive's `coordinates` table keeps one row per creature and place, x, y and z in whole
metres, the height cut toward zero (so 0.5 m lower here), no rotation. Its creature ids are the
Datacube's (https://datacube.nexus/#/creatures/<id>).

This tool patches apps/bezgelor_data/priv/data/instances/ruins-of-kel-voreth.json in place (the
file has hand edits since the research pass, so kel_voreth.py is not rerun):

  * the objects of the optional objectives (forges 461, war supplies 451, data storage 456, phase
    monitors 459, monitoring stations 869) and the Eldan Phase Blasters stand on every place retail
    players saw one (sightings within 3 m are one place);
  * the journals and datacubes, the Blood Pit Announcer and the exit portal stand on their one
    sighting;
  * Grond's Bone Cages (encounter `grond`, `bone_cages`) are every place a Bone Cage was seen;
  * the trash packs stand where retail players met them (PACKS): each pack's site is a dense spot of
    its creatures' sightings; the leader stands on the most-seen place of its kind within SITE_RADIUS,
    the members on the next most-seen places of theirs (a ring of 3 m around the leader where the
    archive has too few). Sightings are where units were first seen, so pulled and patrolling units
    smear them: the site is reference, the number of members per pack follows the guides.

Input: an extract of the archive for world 1336 (made on a machine with the archive; not part of
this repository), a JSON with `creatures` (the archive's creatures rows by id, `worldid` 1336) and
`sightings` (its coordinates rows of those creatures).

    python3 -I tools/research/kel_voreth_jabbithole.py EXTRACT.json

The places settled on the client's own floors (`settled_places`) need no extract:

    python3 -I tools/research/kel_voreth_jabbithole.py --settle

Python 3.8+ standard library only.
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..', '..')
DOC_PATH = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data', 'instances', 'ruins-of-kel-voreth.json')
sys.path.insert(0, os.path.join(HERE, '..', 'provenance'))
from canon import canonicalise  # noqa: E402

ARCHIVE = ('the retail sightings of the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole '
           'metres, the height cut toward zero, so 0.5 m lower here; no rotation)')
SAME_PLACE = 3.0
# A monitor seen more than this above its monitoring station stood on the jump puzzle's platforms, which the
# server does not build: it is set on the station's floor so that it can be used.
PLATFORM_RISE = 8.0

N = 'normal'
V = 'veteran'

# (id prefix, archive name, Creature2 normal/veteran, objective, what)
OBJECTS = [
    ('forge', 'Kel Voreth Forge', {N: 33302}, 461, 'e461 "Destroy Kel Voreth forges" (TG3903)'),
    ('supplies', 'Kel Voreth War Supplies', {N: 33334}, 451, 'e451 "Burn War Supplies" (TG3916)'),
    ('data', 'Eldan Schematic Data Storage', {N: 33155}, 456, 'e456 "Access hidden Eldan Data Storage" (TG4422)'),
    ('monitor', 'Eldan Phase Monitor', {N: 33768}, 459, 'e459 "Disable the Exo-Lab defenses" (TG4022)'),
    ('station', 'Kel Voreth Monitoring Station', {N: 33764}, 869, 'hidden e869 monitoring stations (TG4028)'),
]
BLASTER = ('blaster', 'Eldan Phase Blaster', {N: 33090, V: 33091})

# (spawn id, archive name, Creature2, what)
SINGLES = [
    ('kv-journal-sharna', "Sharna's Diary", 41248, 'JRNL - Kel Voreth - 1 - Sharna\'s Diary'),
    ('kv-journal-subjects', 'Preferred Subjects', 41249, 'JRNL - Kel Voreth - 1 - Preferred Subjects'),
    ('kv-journal-explorer', "Explorer's Log", 41250, 'JRNL - Kel Voreth - 1 - Explorer\'s Log'),
    ('kv-journal-slavemaster', 'Forging the Slavemaster', 41251, 'JRNL - Kel Voreth - 1 - Forging the Slavemaster'),
    ('kv-journal-exanite', 'The Power of Exanite', 41252, 'JRNL - Kel Voreth - 1 - Power of Exanite'),
    ('kv-datacube-games', 'DATACUBE: Ruthless Games', 58270, 'DCUBE - Kel Voreth - 1 - DATACUBE: Ruthless Games'),
    ('kv-datacube-knowledge', 'DATACUBE: Concealed Knowledge', 58271, 'DCUBE - Kel Voreth - 2 - DATACUBE: Concealed Knowledge'),
    ('kv-datacube-advancement', 'DATACUBE: Dangerous Advancement', 58272, 'DCUBE - Kel Voreth - 3 - DATACUBE: Dangerous Advancement'),
]
# Trash Creature2 (normal, veteran); slaves come in several looks, used in turn.
KV_SLAVES = [(32621, 32622), (32623, 32624), (32626, 32627), (32628, 32629), (32714, 32715)]
PIT_SLAVES = [(37119, 37120), (37121, 37122), (37123, 37124), (37125, 37126), (37127, 37128)]
TRASH = {
    'Blood Pit Gladiator': [(51068, 51069)], 'Blood Pit Slave': PIT_SLAVES,
    'Blood Pit Necromancer': [(50991, 50992)],
    'Voreth Gladiator': [(51453, 51454)], 'Kel Voreth Slave': KV_SLAVES,
    'Voreth Blinded Slaver': [(32614, 32613)],
    'Voreth Mechano Slaver': [(32547, 32549)], 'Enslaved Augmentor': [(37113, 37114)],
    'Enslaved Protector': [(37110, 37111)], 'Enslaved Probe': [(37791, 37792)],
    'Voreth Necromancer': [(51432, 51433)],
    'Voreth Darkwitch': [(32618, 32619)], 'Voreth Battlesworn': [(32555, 32556)],
    'Voreth Beastmaster': [(32606, 32607)], 'Voreth Warhound': [(32727, 32726)],
}
GUIDE = 'https://wildstaronline-archive.fandom.com/wiki/Ruins_of_Kel_Voreth'
SITE_RADIUS = 15.0
# (pack id, site x, z, leader, [(member, count)]): sites from the archive (reference), members per the guide.
PACKS = [
    # (the Blood Pit is not from the sightings: `pit_ring_spawns`)
    # Digsite: Scar (the Eldan ruins, Drokk).
    ('kv-ruins-1', 520, 506, 'Voreth Gladiator', [('Kel Voreth Slave', 4)]),
    ('kv-ruins-2', 460, 825, 'Voreth Gladiator', [('Kel Voreth Slave', 4)]),
    ('kv-ruins-3', 615, 609, 'Voreth Mechano Slaver', [('Enslaved Augmentor', 1)]),
    ('kv-ruins-4', 666, 771, 'Voreth Mechano Slaver', [('Enslaved Augmentor', 1)]),
    ('kv-ruins-5', 628, 799, 'Voreth Mechano Slaver', [('Enslaved Augmentor', 1)]),
    ('kv-ruins-6', 629, 834, 'Voreth Mechano Slaver', [('Enslaved Augmentor', 1)]),
    ('kv-ruins-7', 498, 435, 'Enslaved Protector', [('Enslaved Probe', 2)]),
    ('kv-ruins-8', 526, 434, 'Enslaved Protector', [('Enslaved Probe', 2)]),
    ('kv-ruins-9', 574, 925, 'Enslaved Protector', [('Enslaved Probe', 2)]),
    ('kv-ruins-10', 621, 927, 'Enslaved Protector', [('Enslaved Probe', 2)]),
    ('kv-ruins-11', 665, 585, 'Voreth Necromancer', []),
    ('kv-ruins-12', 597, 696, 'Voreth Necromancer', []),
    # The Exanite Forges (Trogun).
    ('kv-forge-1', 298, 660, 'Voreth Necromancer', []),
    ('kv-forge-2', 187, 661, 'Voreth Blinded Slaver', [('Kel Voreth Slave', 4)]),
    ('kv-forge-3', 130, 772, 'Voreth Blinded Slaver', [('Kel Voreth Slave', 4)]),
    ('kv-forge-4', 146, 930, 'Voreth Gladiator', [('Kel Voreth Slave', 4)]),
    ('kv-forge-5', 221, 747, 'Voreth Darkwitch', []),
    ('kv-forge-6', 42, 813, 'Voreth Darkwitch', []),
    ('kv-forge-7', 143, 828, 'Voreth Battlesworn', []),
    ('kv-forge-8', 67, 885, 'Voreth Battlesworn', [('Voreth Darkwitch', 1)]),
    ('kv-forge-9', 91, 908, 'Voreth Battlesworn', [('Voreth Darkwitch', 1)]),
    # (kv-forge-10 at 435/754, a Beastmaster and two Warhounds: not there, a community tester in game)
    ('kv-forge-11', 413, 676, 'Voreth Beastmaster', [('Voreth Warhound', 2)]),
    ('kv-forge-12', 272, 733, 'Voreth Beastmaster', [('Voreth Warhound', 2)]),
    ('kv-forge-13', 227, 850, 'Voreth Beastmaster', [('Voreth Warhound', 2)]),
]

# The Blood Pit before Grond (objective 445): a community tester's in-game places (/loc: x, y, z, yaw in degrees) of
# retail's ring: 6 gladiators, each fighting 3 slaves, and 4 necromancers.
PIT_GLADIATORS = [
    (195.91, -898.33, 154.59, -155.24), (252.70, -898.61, 204.60, -157.25), (263.90, -897.61, 253.72, -148.75),
    (224.51, -898.15, 290.08, 171.41), (189.33, -898.56, 284.31, 40.48), (148.81, -898.59, 240.92, -28.90),
]
PIT_NECROMANCERS = [
    (170.21, -898.05, 290.39, -33.82), (256.51, -891.90, 289.23, 44.73), (280.69, -898.58, 206.66, 105.61),
    (207.66, -899.54, 236.63, 50.10),
]
PIT_SLAVES_EACH = 3  # the tester's count
PIT_SLAVE_GAP = 3.0  # guess: metres from the gladiator
PIT_SLAVE_SIDES = (0, 90, -90)  # the tester (retail): one in front of the gladiator, one at each side


def _yaw_deg(fx, fz):
    # a unit's forward is (-sin yaw, -cos yaw) (BezgelorWorld.Spell.Summons)
    return round(math.degrees(math.atan2(-fx, -fz)), 2)


def pit_ring_spawns():
    basis = ('Blood Pit ring before Grond: the in-game place of retail (/loc of a community tester): 6 gladiators '
             'each fighting 3 slaves, 4 necromancers. The gladiators and slaves fight a show fight: blows, but '
             'no damage, all at full health (the tester, retail).')
    out, slave, n = [], 0, 0
    for name, places in (('Blood Pit Gladiator', PIT_GLADIATORS), ('Blood Pit Necromancer', PIT_NECROMANCERS)):
        for (x, y, z, yaw) in places:
            n += 1
            pack = 'kv-pit-%d' % n
            base = {'faction1': 691, 'faction2': 691, 'provenance': 'reference', 'pack': pack, 'basis': basis}
            cn, cv = TRASH[name][0]
            glad = name == 'Blood Pit Gladiator'
            # (the gladiators and their slaves fight a show fight: blows, no damage; Zone.Sparring's "spar")
            spar = {'spar': True} if glad else {}
            out.append(dict(base, id='%s-1' % pack, creature_id={N: cn, V: cv}, name=name,
                            position=[x, y, z], yaw=yaw, **spar))
            if not glad:
                continue
            a = math.radians(yaw)
            for k in range(PIT_SLAVES_EACH):
                t = a + math.radians(PIT_SLAVE_SIDES[k % len(PIT_SLAVE_SIDES)])
                sx, sz = x - math.sin(t) * PIT_SLAVE_GAP, z - math.cos(t) * PIT_SLAVE_GAP
                sn, sv = PIT_SLAVES[slave % len(PIT_SLAVES)]
                slave += 1
                out.append(dict(base, id='%s-%d' % (pack, k + 2), creature_id={N: sn, V: sv}, name='Blood Pit Slave',
                                position=[round(sx, 2), y, round(sz, 2)], yaw=_yaw_deg(x - sx, z - sz), spar=True,
                                provenance='guess', basis=basis + ' The slaves\' places round it: guess.'))
    return out


# Spawns already in the file that move to their sighting.
# Grond waits behind his gate from the start; when objective 445 is done the gate opens and he walks into the arena.
# A community tester's /loc at the gate, facing the middle of the arena (251.34, -899.14, 166.52, yaw 137.59), and
# their word that he stands about 30 m further north-east, behind it: the point 30 m back along that facing.
GROND_START = ([271.56, -899.14, 144.38], 137.59)
# Grond's Gate (Creature2 32778, a door with no model) on the south-east PRP_Door_Osun_A_000 of the Blood Pit
# (map prop 1376282, osundungeon.4040.area), the door next to the tester's point.
GROND_GATE = {
    'creature_id': 32778,
    'name': "e444 - Grond's Gate - Door - Kel Voreth",
    'opens_on_objective': 445,
    'position': [255.63, -925.33, 164.52],
    'yaw': 0,
    'active_prop_id': 1376282,
    'provenance': 'reference',
    'basis': 'Creature2 32778 "e444 - Grond\'s Gate - Door" (a Door with no model, display group 24113: derived) on the '
             'map prop 1376282, PRP_Door_Osun_A_000 of osundungeon.4040.area (position and id, derived), as its '
             'ActivePropId. A community tester\'s report of retail: Grond waits behind it and comes through it into '
             'the arena when the three groups of the Blood Pit are down; the prop is the door 4 m from their /loc at '
             'the gate. The yaw is not drawn (no model).',
}


def grond_gate(doc):
    """Grond behind his gate from the start (still a phase 1 spawn: the map script spawns him at load) and the gate."""
    pos, yaw = GROND_START
    for s in doc['spawns']:
        if s['id'] == 'kv-grond':
            s['position'] = pos
            s['yaw'] = yaw
            s['provenance'] = 'guess'
            s['basis'] = ('Grond the Corpsemaker (boss 1). A community tester\'s report of retail: he waits behind '
                          'Grond\'s Gate (32778) from the start, about 30 m north-east of their /loc at the gate (the place is '
                          'that estimate, so the spawn is a guess; the facing is the /loc\'s), '
                          'facing the middle of the arena; when objective 445 is done '
                          '(three of the Blood Pit\'s gladiators and necromancers down) the gate opens and he walks '
                          'to the middle of the arena, Objective 444 anchor WorldLocation2 25145 (derived). The map '
                          'script spawns this phase 1 spawn at load, passive and invulnerable until he is there.')
    doc['doors'] = [d for d in doc['doors'] if d['creature_id'] != 32778] + [dict(GROND_GATE)]


# (the exit portal is no spawn any more: the map script puts it up when Trogun is down, at the tester's /loc)
MOVES = {'kv-blood-pit-announcer': 'Blood Pit Announcer'}


def sightings(extract):
    by_name = {}
    for s in extract['sightings']:
        c = extract['creatures'][s['location_id']]
        x, y, z = int(s['x']), int(s['y']), int(s['z'])
        if (x, y, z) == (0, 0, 0):  # a sighting with no place
            continue
        by_name.setdefault(c['name'], []).append(((x, y - 0.5, z), int(c['id'])))
    return by_name


def flat(a, b):
    return math.hypot(a[0] - b[0], a[2] - b[2])


def places(points):
    """One place per group of sightings within SAME_PLACE, the most-seen point of the group."""
    left = list(points)
    out = []
    while left:
        counts = [sum(1 for q in left if flat(p[0], q[0]) <= SAME_PLACE) for p in left]
        i = max(range(len(left)), key=lambda k: (counts[k], -left[k][0][0], -left[k][0][2]))
        p = left[i]
        out.append((p[0], counts[i], p[1]))
        left = [q for q in left if flat(p[0], q[0]) > SAME_PLACE]
    return sorted(out, key=lambda t: (t[0][2], t[0][0]))


def where(pos, seen, jh_id):
    return ('%s: %d sighting(s) at this place, Datacube https://datacube.nexus/#/creatures/%d'
            % (ARCHIVE, seen, jh_id))


def object_spawns(by_name, factions):
    out = []
    stations = [p for p, _, _ in places(by_name['Kel Voreth Monitoring Station'])]
    for kind, name, creature, objective, what in OBJECTS:
        for i, (pos, seen, jh) in enumerate(places(by_name[name])):
            pos = [float(pos[0]), pos[1], float(pos[2])]
            basis = 'Creature2 %d, objective %d %s (derived); the place is one of %s' % (
                creature[N], objective, what, where(pos, seen, jh))
            if kind == 'monitor':
                below = [s for s in stations if flat(s, pos) <= 15.0 and pos[1] - s[1] > PLATFORM_RISE]
                if below:
                    basis += ('. Retail had it %.1f m above the monitoring station beside it, on top of the jump puzzle '
                              'the station turns on (objective 869); the server builds no platforms, so it stands on the '
                              "station's floor (y %.1f, guess)" % (pos[1] - below[0][1], below[0][1]))
                    pos[1] = below[0][1]
            out.append({'id': 'kv-obj-%s-%d' % (kind, i + 1), 'creature_id': creature, 'name': name, 'position': pos,
                        'yaw': 0.0, 'role': 'object', 'objective': objective, 'provenance': 'reference', 'basis': basis,
                        'faction1': factions.get(creature[N], 219), 'faction2': factions.get(creature[N], 219)})
    kind, name, creature = BLASTER
    for i, (pos, seen, jh) in enumerate(places(by_name[name])):
        out.append({'id': 'kv-blaster-%d' % (i + 1), 'creature_id': creature, 'name': name,
                    'position': [float(pos[0]), pos[1], float(pos[2])], 'yaw': 0.0, 'role': 'hazard', 'keep_height': True,
                    'provenance': 'reference',
                    'basis': ('Creature2 33090 (normal) / 33091 (veteran) "Eldan Phase Blaster - Hazard - Act 2": the exo-lab '
                              'defense over each phase monitor; Phase Blast 36864 (derived). The place is one of %s; it hangs '
                              'about 10 m above its monitor, so it is sent at its own height' % where(pos, seen, jh)),
                    'faction1': 219, 'faction2': 219})
    for sid, name, creature, what in SINGLES:
        [(pos, seen, jh)] = places(by_name[name])
        out.append({'id': sid, 'creature_id': creature, 'name': name, 'position': [float(pos[0]), pos[1], float(pos[2])],
                    'yaw': 0.0, 'role': 'object', 'provenance': 'reference',
                    'basis': 'Creature2 %d "%s" (derived); the place is %s' % (creature, what, where(pos, seen, jh)),
                    'faction1': 219, 'faction2': 219})
    return out


def trash_spawns(by_name):
    out = []
    turn = {}
    for pack, sx, sz, leader, members in PACKS:
        site = (sx, 0, sz)
        used = []

        def take(name):
            near = [t for t in places(by_name[name]) if flat(t[0], site) <= SITE_RADIUS
                    and all(flat(t[0], u) > 2.0 for u in used)]
            near.sort(key=lambda t: -t[1])
            return near[0] if near else None

        def spawn(name, sid, found, fallback):
            ids = TRASH[name][turn.get(name, 0) % len(TRASH[name])]
            turn[name] = turn.get(name, 0) + 1
            if found:
                pos, seen, jh = found
                pos = [float(pos[0]), pos[1], float(pos[2])]
                place = 'the place is the most-seen free one of its kind at the site, %s' % where(pos, seen, jh)
            else:
                pos = fallback
                place = 'too few sightings of its kind at the site: a ring point of 3 m around the leader (guess)'
            used.append(pos)
            return {'id': sid, 'creature_id': {N: ids[0], V: ids[1]}, 'name': name, 'position': pos, 'yaw': 0.0,
                    'pack': pack, 'faction1': 691, 'faction2': 691, 'provenance': 'reference' if found else 'guess',
                    'basis': ('%s pack at (%d, %d): a dense spot of its creatures in %s; %s. Members per pack from %s'
                              % (leader, sx, sz, ARCHIVE, place, GUIDE))}

        first = take(leader)
        if not first:
            sys.exit('no sighting of %s near %s' % (leader, pack))
        lead = spawn(leader, pack + '-1', first, None)
        out.append(lead)
        n = 1
        wanted = sum(c for _, c in members)
        for name, count in members:
            for _ in range(count):
                k = n - 1
                angle = 2 * math.pi * k / max(wanted, 1)
                ring = [round(lead['position'][0] + 3 * math.cos(angle), 2), lead['position'][1],
                        round(lead['position'][2] + 3 * math.sin(angle), 2)]
                n += 1
                out.append(spawn(name, '%s-%d' % (pack, n), take(name), ring))
    return out


def bone_cages(by_name):
    cages = places(by_name['Bone Cage'])
    return {
        'positions': [[float(p[0]), p[1], float(p[2])] for p, _, _ in cages],
        'provenance': 'reference',
        'basis': ('Every place a Bone Cage (Creature2 54294 "[KV] e444 - Grond - Bone Cage", derived) was seen around the '
                  'Blood Pit in %s, Datacube https://datacube.nexus/#/creatures/1042: %d places from %d sightings. The '
                  'arena is ringed by them (reference, https://wildstaronline-archive.fandom.com/wiki/Ruins_of_Kel_Voreth)'
                  % (ARCHIVE, len(cages), len(by_name['Bone Cage']))),
    }


def write(doc):
    with open(DOC_PATH, 'w') as f:
        json.dump(canonicalise(doc), f, indent=1, ensure_ascii=False)
        f.write('\n')


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    if sys.argv[1] == '--settle':
        write(settled_places(json.load(open(DOC_PATH))))
        return
    extract = json.load(open(sys.argv[1]))
    by_name = sightings(extract)
    doc = json.load(open(DOC_PATH))
    factions = {}
    for s in doc['spawns']:
        ids = s['creature_id']
        if isinstance(ids, dict) and ids.get(N) and s.get('faction1'):
            factions[ids[N]] = s['faction1']

    spawns = [s for s in doc['spawns']
              if not s['id'].startswith(('kv-obj-', 'kv-blaster-', 'kv-journal-', 'kv-datacube-',
                                         'kv-pit-', 'kv-ruins-', 'kv-forge-', 'kv-extra-'))]
    for s in spawns:
        if s['id'] in MOVES:
            [(pos, seen, jh)] = places(by_name[MOVES[s['id']]])
            old = s['position']
            s['position'] = [float(pos[0]), pos[1], float(pos[2])]
            s['provenance'] = 'reference'
            s['basis'] = s['basis'].split(' Place: ')[0] + ' Place: %s (was %s).' % (where(pos, seen, jh), old)
    doc['spawns'] = spawns + object_spawns(by_name, factions) + pit_ring_spawns() + trash_spawns(by_name)

    grond_gate(doc)
    for e in doc['encounters']:
        if e['id'] == 'grond':
            e['bone_cages'] = bone_cages(by_name)
    write(settled_places(doc))
    print('patched ruins-of-kel-voreth.json: %d spawns, %d bone cages'
          % (len(doc['spawns']), len(doc['encounters'][0].get('bone_cages', {}).get('positions', []))))



# -- Act 2 after a community tester's retail runs (2026-12-18): in-game /loc (x, y, z, yaw in degrees) ------------------
TESTER = ('a community tester\'s in-game /loc in retail after free-to-play (x, y, z, yaw)')
# Only on veteran (the tester, retail): the Mechano Slavers and the Eldan constructs they control (objective 448),
# the Battlesworn and the Darkwitches (447). Their spawns have no normal Creature2.
# (the tester: only the objectives of these, 447 and 448, are veteran's; the creatures stand on both difficulties)
VETERAN_ONLY = set()
SIDE = 2.0  # guess: metres to each side of a leader for its drones, hounds or partner


def _side(pos, yaw_deg, metres):
    """A point `metres` to the left (positive) of a unit at `pos` facing `yaw_deg` (forward = -sin, -cos)."""
    a = math.radians(yaw_deg)
    return [round(pos[0] - metres * math.cos(a), 2), pos[1], round(pos[2] + metres * math.sin(a), 2)]


def _trio(leader, member, x, y, z, yaw):
    pos = [x, y, z]
    return [(leader, pos, yaw), (member, _side(pos, yaw, SIDE), yaw), (member, _side(pos, yaw, -SIDE), yaw)]


# Packs the tester placed (pack id -> [(name, position, yaw)]): an existing pack id takes these places (its slaves
# keep their Creature2 ids), a new id is a new pack. Packs the archive placed that the tester did not name stay.
TESTER_PACKS = {
    # The Eldan ruins before Drokk. The first group (a Protector and its drones) walks from the first point to the
    # second and back (TESTER_PATROLS); the second Protector pack beside it is gone (the tester).
    'kv-ruins-7': _trio('Enslaved Protector', 'Enslaved Probe', 465.62, -844.59, 423.31, 77.39),
    'kv-drokk-1': [('Enslaved Augmentor', [575.70, -875.63, 528.74], -167.94),
                   ('Voreth Mechano Slaver', _side([575.70, -875.63, 528.74], -167.94, SIDE), -167.94)],
    'kv-ruins-3': [('Enslaved Augmentor', [647.55, -863.08, 612.79], -26.65),
                   ('Voreth Mechano Slaver', [609.72, -863.09, 611.53], 36.02)],
    'kv-ruins-4': [('Enslaved Augmentor', [658.32, -873.59, 761.10], 138.92),
                   ('Voreth Mechano Slaver', [679.38, -873.50, 784.87], 140.71)],
    'kv-ruins-5': [('Enslaved Augmentor', [621.48, -872.84, 746.91], 2.25),
                   ('Voreth Mechano Slaver', [631.98, -873.45, 742.76], 3.18)],
    # The two Protector packs that stand on the way to Drokk (the tester's /loc; the second one's drones to its
    # right and left). Two more come out of his room when the group draws near (the map script).
    'kv-drokk-p1': [('Enslaved Protector', [588.80, -873.58, 756.43], -143.64),
                    ('Enslaved Probe', [592.91, -873.59, 753.27], -142.53),
                    ('Enslaved Probe', [584.08, -873.59, 761.34], -138.27)],
    'kv-drokk-p2': _trio('Enslaved Protector', 'Enslaved Probe', 546.93, -873.46, 793.15, -142.78),
    # The Exanite Forges.
    'kv-ruins-2': [('Voreth Gladiator', [457.15, -858.95, 815.21], -141.10),
                   ('Kel Voreth Slave', [454.06, -858.96, 830.65], -130.80),
                   ('Kel Voreth Slave', [439.24, -857.91, 812.45], -135.73),
                   ('Kel Voreth Slave', [465.38, -857.48, 796.31], -166.39),
                   ('Kel Voreth Slave', [472.18, -858.96, 816.78], -159.31)],
    'kv-forge-11': _trio('Voreth Beastmaster', 'Voreth Warhound', 320.30, -814.95, 606.43, -65.83),
    'kv-forge-12': _trio('Voreth Beastmaster', 'Voreth Warhound', 280.69, -814.96, 729.08, 32.51),
    'kv-forge-1': [('Voreth Necromancer', [309.74, -813.84, 666.18], -16.56)],
    'kv-forge-5': [('Voreth Darkwitch', [223.70, -799.23, 747.69], -48.23)],
    'kv-forge-14': [('Voreth Darkwitch', [116.31, -785.54, 706.82], 174.45)],
    'kv-forge-3': [('Voreth Blinded Slaver', [128.65, -787.21, 770.69], 112.03),
                   ('Kel Voreth Slave', [119.43, -787.21, 789.60], 113.82),
                   ('Kel Voreth Slave', [115.74, -787.20, 782.18], 100.61),
                   ('Kel Voreth Slave', [112.97, -787.20, 773.75], 108.67),
                   ('Kel Voreth Slave', [109.78, -787.21, 766.84], 116.50)],
    'kv-forge-7': [('Voreth Battlesworn', [137.59, -787.21, 834.63], -45.20)],
    'kv-forge-13': _trio('Voreth Beastmaster', 'Voreth Warhound', 180.83, -787.20, 830.72, 45.11),
    'kv-forge-6': [('Voreth Darkwitch', [38.48, -772.20, 812.51], -51.74)],
    'kv-forge-15': [('Voreth Battlesworn', [259.24, -785.54, 858.38], 89.06)],
    'kv-forge-8': [('Voreth Battlesworn', [75.24, -757.33, 888.64], -17.11)],
    'kv-forge-9': [('Voreth Battlesworn', [93.21, -757.33, 904.12], -85.06)],
    'kv-forge-16': [('Voreth Blinded Slaver', [309.20, -811.98, 795.90], -88.49),
                    ('Kel Voreth Slave', [319.38, -810.90, 788.97], -43.05),
                    ('Kel Voreth Slave', [327.18, -810.86, 795.52], -51.11),
                    ('Kel Voreth Slave', [333.80, -810.71, 799.48], -46.19),
                    ('Kel Voreth Slave', [340.17, -809.75, 804.29], -63.87)],
}
# Gone (the tester): the second Protector pack of the first group, the second Mechano Slaver pair of the joint
# patrol, and the two Protector packs by Drokk, which come out of his room when the group draws near and walk to
# these packs' places (the map script).
TESTER_REMOVED = ['kv-ruins-8', 'kv-ruins-6', 'kv-ruins-9', 'kv-ruins-10']


def tester_packs(doc):
    """Put the tester's packs into the document, and mark the veteran-only creatures."""
    spawns = doc['spawns']
    by_pack = {}
    for s in spawns:
        if s.get('pack'):
            by_pack.setdefault(s['pack'], []).append(s)
    out = []
    done = set()
    for s in spawns:
        pack = s.get('pack')
        if pack in TESTER_REMOVED:
            continue
        if pack in TESTER_PACKS:
            if pack not in done:
                out.extend(_tester_pack(pack, by_pack.get(pack, [])))
                done.add(pack)
            continue
        out.append(s)
    for pack in TESTER_PACKS:
        if pack not in done:
            out.extend(_tester_pack(pack, []))
    for s in out:
        if s.get('name') in VETERAN_ONLY and isinstance(s['creature_id'], dict) and s['creature_id'].get(N):
            s['creature_id'] = {N: None, V: s['creature_id'][V]}
            s['basis'] += ' Veteran only (a community tester, retail after free-to-play).'
    doc['spawns'] = out
    return doc


def _tester_pack(pack, old):
    olds = {}
    for s in old:
        olds.setdefault(s['name'], []).append(s['creature_id'])
    out = []
    for i, (name, pos, yaw) in enumerate(TESTER_PACKS[pack], 1):
        ids = olds.get(name, [])
        cid = ids.pop(0) if ids else {N: TRASH[name][0][0], V: TRASH[name][0][1]}
        out.append({'id': '%s-%d' % (pack, i), 'creature_id': cid, 'name': name,
                    'position': [float(pos[0]), float(pos[1]), float(pos[2])], 'yaw': yaw, 'pack': pack,
                    'faction1': 691, 'faction2': 691, 'provenance': 'reference',
                    'basis': '%s of pack %s at %s; the members to its sides are %.0f m off (guess) where the tester '
                             'gave no /loc of their own' % (name, pack, TESTER, SIDE)})
    return out


# The exo-lab objects the tester placed (/loc, retail): the Eldan Phase Monitors ("Tafel") stand up on their
# platforms, the Monitoring Stations ("Satellit") beside them. Each takes the nearest spawn of its kind (within 20 m).
TESTER_OBJECTS = [
    ('Eldan Phase Monitor', [657.48, -845.83, 719.41], -107.91),
    ('Eldan Phase Monitor', [634.20, -855.02, 593.26], -108.62),
    ('Eldan Phase Monitor', [520.04, -859.45, 541.40], 70.76),
    ('Eldan Phase Monitor', [559.47, -856.21, 406.20], -179.57),
    ('Eldan Phase Monitor', [567.51, -858.36, 781.56], -94.55),
    ('Kel Voreth Monitoring Station', [664.21, -859.39, 723.27], -99.41),
    ('Kel Voreth Monitoring Station', [620.76, -863.07, 606.18], -169.01),
    # the tester turned these data storages in game until they faced the right way (/loc, retail)
    ('Eldan Schematic Data Storage', [462.15, -871.52, 860.99], -116.10),
    ('Eldan Schematic Data Storage', [541.09, -873.52, 792.02], -96.60),
    ('Eldan Schematic Data Storage', [541.32, -872.75, 774.88], -144.83),
    ('Eldan Schematic Data Storage', [571.84, -860.66, 705.64], -71.09),
    ('Eldan Schematic Data Storage', [686.33, -872.35, 589.94], 79.09),
    ('Eldan Schematic Data Storage', [531.79, -873.31, 560.12], -79.30),
]


# The tester checked the monitors in game: each stands 2 m higher and 0.8 m further back than its /loc (the /loc was
# taken in front of it, on the platform's floor; first 0.3 m, then another 0.5 m).
MONITOR_UP = 2.0
MONITOR_BACK = 0.8


def _monitor_place(pos, yaw):
    a = math.radians(yaw)
    # forward is (-sin, -cos) in x/z (the map script's beside_forward); back is the opposite
    return [round(pos[0] + MONITOR_BACK * math.sin(a), 2), round(pos[1] + MONITOR_UP, 2),
            round(pos[2] + MONITOR_BACK * math.cos(a), 2)]


def tester_objects(doc):
    for name, pos, yaw in TESTER_OBJECTS:
        near = [s for s in doc['spawns'] if s.get('name') == name and flat(s['position'], pos) <= 20.0]
        near.sort(key=lambda s: flat(s['position'], pos))
        if not near:
            sys.exit('no %s near %s' % (name, pos))
        s = near[0]
        monitor = name == 'Eldan Phase Monitor'
        # a data storage keeps what it is (its objective) in front of the tester's place
        what = s['basis'].split('; the place is')[0] + '; ' if name == 'Eldan Schematic Data Storage' else ''
        s['position'] = _monitor_place(pos, yaw) if monitor else [float(v) for v in pos]
        s['yaw'] = yaw
        s['keep_height'] = True
        s['provenance'] = 'reference'
        s['basis'] = what + '%s at %s (kept at that height%s)%s' % (
            name, TESTER, ': the monitors stand up on their platforms' if monitor else '',
            '; the tester saw it 2 m higher and 0.8 m further back than the /loc, so it stands there' if monitor else '')
    return doc

# The archive cuts x and z toward zero as well (the six forges show it: each stands on its frame, a map prop whose exact
# place is known, and each sighting is that place cut), so a sighting means a cell of one metre. These units stood on the
# cell's corner, and there inside a prop, under the ground (tools/placement_check, the client's own collision meshes) or
# on a prop without being sent at their own height.
# They stand at the middle of their cell, on the floor there:
# id -> (the sighting's x and z, the place, sent at its own height, why there).
# A unit on a prop is sent at its own height: the client lowers any other by up to 2 m toward the terrain, which lies
# under the prop, and so into it (docs/research/2026-10-09-client-error-logs.md).
SETTLED = {
    'kv-journal-exanite': ((-21, 1029), [-21.5, -737.02, 1029.5], True,
                           'on top of the walkway; the terrain lies 9.1 m under it'),
    'kv-blood-pit-announcer': ((298, 225), [298.5, -881.12, 225.5], True,
                               'on top of the wall round the Blood Pit; the terrain lies 0.5 m under it'),
    'kv-journal-explorer': ((508, 829), [508.5, -871.14, 829.5], True,
                            'on top of the crate; the terrain lies 1.4 m under it'),
    'kv-obj-data-4': ((721, 667), [721.5, -859.58, 667.0], True,
                      'on top of the Eldan tower; the terrain lies 2.9 m under it, and the middle of the cell lies in the '
                      "tower's upper part, so it stands on the cell's edge, half a metre off"),
    'kv-obj-supplies-18': ((112, 868), [112.5, -757.38, 868.5], False,
                           'on the terrain, 2.1 m over the sighting, which lies under the ground with no floor near it'),
    'kv-obj-supplies-23': ((140, 968), [140.5, -772.12, 968.5], False,
                           'on the terrain, 2.4 m over the sighting, which lies under the ground with no floor near it'),
    'kv-obj-supplies-19': ((-35, 910), [-35.5, -738.5, 910.5], True,
                           'on top of the prop there; the terrain lies 3.0 m under it'),
    'kv-obj-data-7': ((713, 777), [713.5, -859.58, 777.5], True,
                      'on top of the Eldan tower; the terrain lies 6.8 m under it'),
    'kv-obj-data-8': ((713, 782), [713.5, -859.58, 782.5], True,
                      'on top of the Eldan tower; the terrain lies 19.1 m under it'),
    'kv-datacube-games': ((128, 152), [128.5, -880.95, 152.5], True,
                          'on top of the prop there; the terrain lies 17.2 m under it'),
    'kv-datacube-knowledge': ((615, 976), [615.5, -881.03, 976.5], True,
                              'on top of the prop there; the terrain lies 1.8 m under it'),
    'kv-datacube-advancement': ((-33, 1009), [-33.5, -732.91, 1009.5], True,
                                'on top of the prop there; the terrain lies 4.2 m under it'),
}

# The map prop a unit is set into (its frame or its mount), for tools/placement_check; the server does not read it.
# The forges stand at the origin of theirs, PRP_Vent_Osun_HeatVent_000; the monitor's is prp_eldan_transistor_001.
IN_PROP = {
    'kv-obj-forge-1': 1629502, 'kv-obj-forge-2': 1628669, 'kv-obj-forge-3': 1632362, 'kv-obj-forge-4': 1632481,
    'kv-obj-forge-5': 1632364, 'kv-obj-forge-6': 1632482, 'kv-obj-monitor-2': 1338598,
}


def settled_places(doc):
    by_id = {s['id']: s for s in doc['spawns']}
    for sid, ((x, z), place, own_height, why) in SETTLED.items():
        s = by_id[sid]
        if (int(s['position'][0]), int(s['position'][2])) != (x, z):
            sys.exit('%s is not at its sighting %s, %s any more: %s' % (sid, x, z, s['position']))
        was = s['height']['was'] if 'height' in s else s['position'][1]
        s['position'] = list(place)
        if own_height:
            s['keep_height'] = True
        s['height'] = {'was': was, 'provenance': 'derived',
                       'basis': 'The sighting is a cell of one metre (x, z cut toward zero); this is the floor of the '
                                "client's collision meshes in it: %s." % why}
    for sid, prop in IN_PROP.items():
        by_id[sid]['in_prop'] = prop
    for s in doc['spawns']:
        if s.get('name') == 'Eldan Phase Monitor':
            s['height'] = {'was': round(s['position'][1] - MONITOR_UP, 2), 'provenance': 'derived',
                           'basis': "The height of the tester's /loc, taken on the platform's floor, and %.0f m more, as "
                                    'the tester saw in game how much higher the monitor stands.' % MONITOR_UP}
    return doc


if __name__ == '__main__':
    main()
