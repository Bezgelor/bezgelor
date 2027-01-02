#!/usr/bin/env python3
"""The Bay of Betrayal: places from retail sightings and the client's map, and where a player wakes.

The research pass put the packs of the second and third hallway on a straight line between two of the
client's markers, at a height between theirs. The road goes round the hills, so most of them stood under
the ground, in a rock or up to 41 m in the air. Datacube (https://datacube.nexus, open for non-commercial
use with a link) keeps where players of retail saw each creature: x and z in whole metres, cut toward
zero, without a height or a direction.

That its places are right shows in the client's own markers: the Grand Evocator, the four Malfunctioning
Thumpers, the Tunnel to Sublevel Theta and the Teleporter Control Panel were all seen on one (WorldLocation2
49583, 49151 to 49154, 48411, 49580), seven of seven, cut to whole metres. The road the packs were seen on
is also the only one there is: a walk over the client's surfaces from the den to the walkway above the hall
follows it for 492 m.

This tool patches instances/bay-of-betrayal.json; bay.py calls it last, and it runs alone too:

  * SEEN: a unit stands in the middle of a metre where its creature was seen, on the floor there in the
    client's meshes;
  * LENT: a unit whose creature nobody recorded stands where another of the same road was seen;
  * OURS: units on the nearest free floor to where they were;
  * the security room's red floors and pillars, the arrival in the vault, Team Alpha's place;
  * `routes.holocrypts`: where a player who dies wakes.

    python3 -I tools/research/bay_places.py [--check]

Python 3.8+ standard library only.
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DOC_PATH = os.path.join(HERE, '..', '..', 'apps', 'bezgelor_data', 'priv', 'data', 'instances', 'bay-of-betrayal.json')
sys.path.insert(0, os.path.join(HERE, '..', 'provenance'))
from canon import canonicalise  # noqa: E402

PAGE = 'https://datacube.nexus/#/creatures/%d'

# unit, the metre, sightings within 5 m of it, the place, the Datacube's records seen there
SEEN = [
    ('bay-674-0-0', (-3283, -5944), 12, [-3283.5, -968.25, -5944.5], [31322]),
    ('bay-674-1-0', (-3295, -5944), 1, [-3295.5, -968.32, -5944.5], [31443]),
    ('bay-674-2-0', (-3291, -5941), 1, [-3291.5, -968.62, -5941.5], [31438]),
    ('bay-674-5-0', (-3293, -5945), 1, [-3293.5, -967.76, -5945.5], [31341]),
    ('bay-675-0-0', (-3303, -6070), 5, [-3303.5, -957.06, -6070.5], [31355]),
    ('bay-675-1-0', (-3305, -6069), 4, [-3305.5, -957.72, -6069.5], [31355]),
    ('bay-675-10-0', (-3135, -6092), 4, [-3135.5, -956.25, -6092.5], [31390]),
    ('bay-675-11-0', (-3136, -6094), 4, [-3136.5, -956.12, -6094.5], [31390]),
    ('bay-675-12-0', (-3137, -6091), 5, [-3137.5, -956.59, -6091.5], [31353]),
    ('bay-675-14-0', (-3041, -6085), 5, [-3041.5, -956.62, -6085.5], [31382]),
    ('bay-675-15-0', (-3047, -6087), 3, [-3047.5, -956.44, -6087.5], [31382]),
    ('bay-675-17-0', (-3236, -6104), 1, [-3236.5, -956.62, -6104.5], [31446]),
    ('bay-675-18-0', (-3044, -6085), 1, [-3044.5, -956.41, -6085.5], [31446]),
    ('bay-675-2-0', (-3303, -6066), 4, [-3303.5, -957.69, -6066.5], [31390]),
    ('bay-675-3-0', (-3239, -6097), 5, [-3239.5, -956.62, -6097.5], [31382]),
    ('bay-675-4-0', (-3239, -6095), 4, [-3239.5, -956.5, -6095.5], [31382]),
    ('bay-675-5-0', (-3247, -6091), 5, [-3247.5, -956.25, -6091.5], [31353]),
    ('bay-675-8-0', (-3185, -6101), 5, [-3185.5, -956.91, -6101.5], [31355]),
    ('bay-675-9-0', (-3134, -6088), 4, [-3134.5, -956.53, -6088.5], [31382]),
    ('bay-676-0-0', (-1859, -6193), 4, [-1859.5, -993.45, -6193.5], [31345]),
    ('bay-676-1-0', (-1864, -6185), 2, [-1864.5, -993.64, -6185.5], [31345]),
    ('bay-676-10-0', (-1833, -6223), 8, [-1833.5, -955.56, -6223.5], [31345]),
    ('bay-676-2-0', (-1854, -6187), 3, [-1854.5, -994.35, -6187.5], [31369]),
    ('bay-676-23-0', (-2711, -6061), 1, [-2711.5, -1330.77, -6061.5], [31465]),
    ('bay-676-24-0', (-2686, -6031), 1, [-2686.5, -1330.38, -6031.5], [31562]),
    ('bay-676-25-0', (-2737, -6032), 1, [-2737.5, -1330.38, -6032.5], [31505]),
    ('bay-676-26-0', (-2711, -6126), 1, [-2711.5, -1329.09, -6126.5], [31317]),
    ('bay-676-27-0', (-2684, -6117), 1, [-2684.5, -1330.53, -6117.5], [31332]),
    ('bay-676-28-0', (-2684, -6091), 1, [-2684.5, -1330.77, -6091.5], [31332]),
    ('bay-676-29-0', (-2684, -6061), 1, [-2684.5, -1330.56, -6061.5], [31332]),
    ('bay-676-6-0', (-1910, -6265), 5, [-1910.5, -972.01, -6265.5], [31375]),
    ('bay-676-7-0', (-1905, -6260), 6, [-1905.5, -972.18, -6260.5], [31369]),
    ('bay-676-8-0', (-1907, -6268), 6, [-1907.5, -971.7, -6268.5], [31345]),
    ('bay-676-9-0', (-1830, -6225), 9, [-1830.5, -955.82, -6225.5], [31345]),
]

# The same, of units whose own creature is in no record: the other creature (or creatures) it stands in for
LENT = [
    ('bay-675-13-0', (-3040, -6087), 5, [-3040.5, -956.81, -6087.5], [31353], 'an Augmented Rootflayer'),
    ('bay-675-19-0', (-3216, -6096), 1, [-3216.5, -955.5, -6096.5], [31433], 'an Eldan Battery'),
    ('bay-675-6-0', (-3187, -6103), 21, [-3187.5, -957.0, -6103.5], [31355, 31382, 31390], 'another beast of that road'),
    ('bay-675-7-0', (-3184, -6104), 20, [-3184.5, -957.0, -6104.5], [31355, 31390], 'another beast of that road'),
    ('bay-676-11-0', (-1829, -6232), 6, [-1829.5, -956.83, -6232.5], [31375], 'an Elder Sentinel'),
    ('bay-676-12-0', (-1832, -6230), 5, [-1832.5, -956.41, -6230.5], [31375], 'an Elder Sentinel'),
    ('bay-676-3-0', (-1866, -6209), 6, [-1866.5, -991.82, -6209.5], [31375], 'an Elder Sentinel'),
    ('bay-676-4-0', (-1863, -6207), 6, [-1863.5, -992.48, -6207.5], [31375], 'an Elder Sentinel'),
    ('bay-676-5-0', (-1868, -6209), 5, [-1868.5, -992.48, -6209.5], [31375], 'an Elder Sentinel'),
]

OURS = {
    'bay-672-0-0': [-3266.17, -967.63, -5949.38], 'bay-674-1-1': [-3296.33, -967.78, -5953.17], 'bay-674-12-0': [-3257.53, -967.29, -5936.72],
    'bay-674-9-0': [-3303.5, -966.78, -5951.5], 'bay-674-10-0': [-3286.5, -968.32, -5944.5], 'bay-674-11-0': [-3303.5, -967.33, -5940.5],
    'bay-675-16-0': [-2685.98, -1066.97, -6015.27], 'bay-675-16-1': [-2692.5, -1066.47, -6016.5], 'bay-675-20-0': [-2678.95, -1066.44, -6027.69],
    'bay-676-20-0': [-1907.33, -1006.49, -6184.65], 'bay-676-21-0': [-1900.5, -1000.41, -6188.5], 'bay-676-30-0': [-2681.9, -1328.09, -6019.29],
    'bay-exit-start': [-3300.5, -967.83, -5938.5],
}

# The red floors: the places of the unit "Security Grid" (Datacube 31372) between the two rows of pillars, from the entrance on, and the pillar of each
GRID = {
    'r1': ([[-2702.5, -1330.77, -6115.5], [-2722.5, -1330.77, -6105.5]], 'bay-676-27-0'),
    'r2': ([[-2702.5, -1330.77, -6095.5], [-2722.5, -1330.77, -6085.5]], 'bay-676-28-0'),
    'r3': ([[-2702.5, -1330.77, -6075.5]], 'bay-676-29-0'),
}
PANELS = {'A': 'bay-676-23-0', 'B': 'bay-676-24-0', 'C': 'bay-676-25-0'}

VAULT_WL = 48419
ALPHA_WLS = [48602, 48603, 48604, 48605, 48606, 48607]

START_WL, THETA_WL, SIGMA_WL = 49003, 48412, 48408


def creature(s):
    ids = s['creature_id']
    where = '; event %d' % s['event'] if s.get('event') else ''
    return '%s (Creature2 %s, derived)%s. ' % (s['name'].split('{')[0], ids.get('normal') or ids.get('veteran'), where)


def seen_basis(metre, count, records):
    times = 'once' if count == 1 else '%d times' % count
    return 'seen in retail %s within 5 m of (%d, %d) (reference: %s; whole metres, no height)' % (times, *metre, ', '.join(PAGE % r for r in records))


def stations(anchors, objectives, watch):
    """Where a player who dies wakes: the start of the part of the run the group is in."""
    def at(name, wl, **when):
        x, y, z, yaw = anchors[wl]
        return {'name': name, 'position': [x, y, z], 'yaw': round(yaw * 3.14159265 / 180, 4), **when}

    breach, teleporter = watch['breach']['objective'], watch['teleporter']['objective']
    theta, sigma = objectives['cunning'], objectives['endurance']
    return {
        'stations': [
            at('Levian Bay', START_WL, until=theta),
            # (4435 goes with its event as well, and Calidor's end of the hub is nearer to Theta's start than to the hub's)
            at('Sublevel Theta', THETA_WL, after=theta, until=[breach, sigma]),
            at('the Elder Vault', VAULT_WL, after=breach, until=teleporter),
            # (4369 goes with its event when Security Hub Sigma opens, and 4715 is there from then on)
            at('Security Hub Sigma', SIGMA_WL, after=teleporter, until=sigma),
            at('Security Hub Sigma', SIGMA_WL, after=sigma),
        ],
        'provenance': 'guess',
        'basis': ('Where a player who dies wakes: where the part of the run the group is in begins (`after`: the objective that opens the part, `until`: the one that opens the next, or the first of several). '
                  'The places are the client\'s arrival markers of the parts (WorldLocation2 %d, %d, %d, %d with their directions; derived), the ones the group is teleported to. '
                  'That a player wakes there is our choice: no source shows a death in this adventure. No walk leads from the start to Sublevel Theta, the Elder Vault or Security Hub Sigma, '
                  'so a player who woke at the start was out of the run. No Holo-Crypt unit stands there.') % (START_WL, THETA_WL, VAULT_WL, SIGMA_WL),
    }


def patch(doc):
    spawns = {s['id']: s for s in doc['spawns']}
    anchors = {a['world_location_id']: (*a['position'], a.get('yaw') or 0.0) for a in doc['anchors']}
    adv = doc['adventure']

    for sid, metre, count, position, records in SEEN:
        s = spawns[sid]
        s.update(position=position, provenance='reference',
                 basis=creature(s) + 'Place: ' + seen_basis(metre, count, records) + ', the middle of the metre, on the floor of the client\'s map (derived). '
                 'Our choice: which of its places, and its direction.')
    for sid, metre, count, position, records, name in LENT:
        s = spawns[sid]
        s.update(position=position, provenance='guess',
                 basis=creature(s) + 'Nobody recorded it. It stands where %s was %s, on the floor of the client\'s map (derived); that it does is our choice.' % (name, seen_basis(metre, count, records)))
    for sid, position in OURS.items():
        s = spawns[sid]
        s.update(position=position, provenance='guess', basis=creature(s) + 'Nobody recorded it here. A free floor of the client\'s map (derived) near the marker it belongs to; the place is our choice.')
        if s['role'] == 'portal':
            s['basis'] = 'Creature2 36869 "Exit Simulation - Adventure - Exits Instance" (derived: the exit every adventure shares), behind the arrival, on the floor of the client\'s map (the place is a guess).'
            for e in doc['entrances']:
                if e['kind'] == 'exit_portal':
                    e.update(position=position, basis=s['basis'])

    for c in adv['corridors']:
        if c['id'] in GRID:
            points, pillar = GRID[c['id']]
            c['points'] = points
            c['control']['at'] = [spawns[pillar]['position']]
            c['basis'] = ('A red floor of the security room: the Defense Plate squares (Spell4 77809 / 77820 / 77839) burn until its pillar is controlled. Places: where players saw the unit "Security Grid" '
                          '(reference: ' + PAGE % 31372 + ', five of them between the two rows of pillars), on the floor of the client\'s map (derived). Ours: which pillar holds which floor, and that it is '
                          'drawn as the Defense Grid strip (77722) every 3.2 s (guess)')
    adv['places']['panels'] = {k: spawns[sid]['position'] for k, sid in PANELS.items()}

    adv['teleports'].update(
        breach=list(anchors[VAULT_WL][:3]),
        basis=('The tunnel\'s activation is Spell4 76680 (Teleport to WorldLocation2 48412, derived). For the pads of Theta and the Elder Vault (Creature2 67904-67906) and the Teleporter Control Panel (77386) '
               'the target is in no table: the vault\'s is WorldLocation2 %d, which lies on a teleport pad of the client\'s map (prp_floor_pod_teleport_002) at the far end of the vault and looks into it, and '
               'the hub\'s is WorldLocation2 48408, its first marker (both a guess)') % VAULT_WL)

    six = [anchors[w] for w in ALPHA_WLS]
    adv['rivals']['posts']['alpha'] = {
        'at': [round(sum(p[i] for p in six) / 6, 2) for i in range(3)],
        'basis': ('The centre of the six markers WorldLocation2 48602-48607 (derived), as Team Beta\'s is of 48608-48613. Of the 263 sightings of the twenty acolytes 126 lie around the first six and 93 around the second, the others in the vault and '
                  'at the far beginning of the valley (reference: https://datacube.nexus, such as ' + ', '.join(PAGE % r for r in (31301, 31328, 31381)) + '). It is a walk of 256 m from the den; the walkway they stood on before is '
                  '492 m away, too far for the 45 s of "Quickly Engage Your Competition" (4629); '
                  'that Team Alpha is the one that waits there is ours (guess)')}

    doc.setdefault('routes', {})['holocrypts'] = stations(anchors, adv['objectives'], adv['watch'])
    return canonicalise(doc)


def main():
    old = open(DOC_PATH, encoding='utf-8').read()
    new = json.dumps(patch(json.loads(old)), indent=1, ensure_ascii=False)
    if old.endswith('\n'):
        new += '\n'
    if '--check' in sys.argv[1:]:
        if new != old:
            sys.exit('bay-of-betrayal.json is not what tools/research/bay_places.py writes')
        print('ok: %d places seen in retail, %d lent, %d of ours' % (len(SEEN), len(LENT), len(OURS)))
        return
    with open(DOC_PATH, 'w', encoding='utf-8') as f:
        f.write(new)
    print('patched: %d places seen in retail, %d lent, %d of ours' % (len(SEEN), len(LENT), len(OURS)))


if __name__ == '__main__':
    main()
