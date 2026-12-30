#!/usr/bin/env python3
"""Mayday (housing expedition, plug 504, world 1901, public event 337 "Mayday!").

    python3 -I tools/research/housing_mayday.py

Writes apps/bezgelor_data/priv/data/instances/housing-mayday.json and the event's entry in public_event_expeditions.json. The run is that of the
event's objectives and of Vyntus Veros's communicator lines, in the order a player's narrated run shows.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from housing_expedition_common import DATACUBE, Expedition, event_definition, facing, seen, wl, wl_yaw  # noqa: E402

EV = 337
ZONE = 'Housing Expedition: Mayday'
VIDEO = 'a player\'s narrated run (https://www.youtube.com/watch?v=fb5R_NkOjFc, 2014-08-06)'
PACKS_OF_3 = 'a player of 2014-06-30 (https://www.reddit.com/r/WildStar/comments/29fkzt: groups of three, and each splits into three)'
START, AIRLOCK, HALL_CUT, WAITS, WORKS = wl(30815), [54.5, 6.0, 320.0], wl(39364), wl(39365), wl(39158)
EXIT = [-90.3, 6.0, 321.0]

e = Expedition(
    'mayday', 'Mayday', 1901, EV, zones=list(range(2792, 2805)), zone_name=ZONE, plug=504, start_wl=30815, party=(14, 50),
    entrance=(50164, 74), trigger_radius=None,
    exits=[{'creature': 50165, 'portal': 75, 'at': EXIT, 'yaw': facing(EXIT, START),
            'basis': 'Creature2 50165 "Docking Bay", InstancePortal 75 (type 3: a panel that is used, Spell4 48314) (derived); at its one sighting (Datacube, %s), the outer door of the western airlock (reference)' % DATACUBE}],
    sources=['https://www.youtube.com/watch?v=fb5R_NkOjFc (2014-08-06: the console, the hydras that split, the freeze ray, the one that kills in one hit, the defence, the end)',
             'https://datacube.nexus (the sightings of the units and the contents of the reward bag)',
             'https://www.reddit.com/r/WildStar/comments/29fkzt (2014-06-30: packs of three that split into three; a lost run stays lost)',
             'https://web.archive.org/web/20150921214909/https://forums.wildstar-online.com/forums/index.php?/topic/76272-bausatz-mayday/ (2014-06-15, German: 20 to 30 hydras at the end; avoid them)'])

# -- the hydras that roam the ship ---------------------------------------------------------------------------------------------------------------
HYDRA = 38815
# Each pack's way, back and forth: points of its sightings, joined over the floor that can be walked.
PACKS = [
    ('the South Bay', [[0.0, 2.62, 330.0], [0.0, 2.62, 350.0], [0.0, 2.62, 370.0]]),
    ('the gallery in the west of the South Bay', [[-23.0, 5.99, 315.0], [-26.0, 5.84, 332.0]]),
    ('the south of the Central Bay', [[0.0, 0.08, 164.0], [12.0, -0.01, 171.0], [1.0, 0.08, 173.0], [-15.0, -0.01, 173.5]]),
    ('the north of the Central Bay', [[-18.5, 0.02, 121.5], [3.0, -0.01, 112.0], [-9.0, 0.02, 111.5]]),
    ('the middle of the Central Bay', [[13.0, -0.01, 133.0], [2.0, 0.15, 146.0]]),
    ('the way into the North Bay', [[2.0, 0.23, 95.0], [9.0, 0.06, 85.0], [7.0, -0.52, 76.0], [5.0, -1.56, 70.0], [1.0, -1.56, 61.0]]),
    ('the west of the North Bay', [[-41.5, 0.06, 71.0], [-44.0, 0.09, 76.0], [-42.5, 0.14, 78.0], [-36.0, 0.06, 78.5], [-34.5, 0.06, 76.5], [-32.0, 0.16, 47.0]]),
    ('the east of the North Bay', [[27.0, 0.07, 75.0], [23.0, 0.07, 56.0], [30.5, 0.16, 43.0]]),
    ('the foot of the East Wing', [[42.0, -0.13, 126.0], [43.0, -0.13, 142.0], [45.0, 0.02, 151.0]]),
    ('the ramp of the East Wing', [[36.0, -0.13, 163.0], [31.0, 4.39, 181.0], [40.0, 4.39, 181.0], [45.0, 4.9, 187.0], [49.0, 4.9, 192.0]]),
    ('the Power Control Station', [[65.0, -2.68, 150.0], [62.0, -2.68, 148.5], [57.0, -0.76, 148.0]]),
    ('the upper floor of the East Wing', [[70.0, 4.9, 198.0], [88.0, 5.04, 197.0], [94.0, 4.92, 193.0]]),
]
APART = [(0.0, 0.0), (0.9, 0.7), (-0.9, 0.7)]
for room, way in PACKS:
    for dx, dz in APART:
        own = [[round(x + dx, 2), y, round(z + dz, 2)] for x, y, z in way]
        e.add(HYDRA, own[0], facing(own[0], own[1]), '%s: %s. A pack of three: %s (reference). The sightings of a room lie along lines: that one pack walks each is ours (designed)' % (room, seen('Hydra', ZONE), PACKS_OF_3),
              prov='reference', patrol=own, patrol_mode='back_and_forth')

e.add(48782, wl(40356), facing(wl(40356), START), 'Objective 1283, the console (TargetGroup 6843) at WorldLocation2 40356, where its one sighting is; it looks at the way in (designed)', entity_type=20, keep_height=True)

# -- what the script brings in -----------------------------------------------------------------------------------------------------------------
PARTS = [[-39.5, 1.24, 34.0], [-40.5, 0.06, 77.5], [-37.0, 0.06, 53.0], [-29.0, 0.31, 26.5], [-24.5, 0.07, 78.0], [-19.0, 0.07, 50.0], [-5.0, 0.0, -9.0], [4.0, 0.0, -7.5], [7.5, 0.06, 27.0], [8.0, 0.63, 46.0],
         [10.0, 0.79, 35.0], [28.0, 0.06, 31.0], [30.0, 0.16, 81.0], [30.0, 0.76, 91.0], [34.0, 0.07, 55.5], [36.0, 0.06, 70.0], [39.0, 0.06, 43.0]]
# The big one's round through the middle, the north and the east of the ship, from where the client has it break in (WorldLocation2 39363).
ROUND = [[-59.0, 2.84, 148.5], [-51.0, -0.07, 148.5], [-38.0, -0.16, 148.0], [-21.5, -0.01, 152.5], [-16.0, -0.01, 159.5], [1.0, 0.08, 159.0], [4.0, -0.01, 138.0], [0.0, 0.08, 113.0], [0.0, 0.16, 101.0],
         [-3.5, -0.07, 78.0], [-7.5, -1.56, 72.0], [-10.0, -1.56, 67.0], [-18.0, -1.4, 59.0], [-24.0, 0.07, 54.5], [-35.0, 0.06, 45.5], [-38.0, 0.06, 40.0], [-1.5, 0.23, 33.0], [3.0, -0.4, 47.5], [10.0, -1.56, 54.5],
         [18.0, -1.43, 64.5], [22.0, 0.1, 69.5], [23.0, 0.17, 76.0], [1.5, 0.16, 97.5], [0.0, 0.08, 113.0], [11.0, 0.09, 146.0], [31.0, 0.03, 148.0], [38.0, 0.03, 158.0], [38.0, 0.52, 166.0], [38.0, 4.95, 183.0],
         [47.0, 4.9, 202.0], [72.0, 4.9, 199.0], [84.0, 4.9, 208.0], [71.5, 4.9, 199.0], [47.0, 4.95, 202.0], [38.0, 4.91, 183.0], [38.0, 0.03, 164.0], [40.0, -0.13, 130.0], [31.0, 0.03, 148.0], [11.0, 0.09, 146.0],
         [-16.0, -0.01, 159.5], [-22.5, -0.02, 151.5], [-38.0, -0.16, 148.0], [-53.5, 0.51, 148.0], [-59.0, 2.84, 148.5], [-79.0, 2.63, 148.5]]
MOUTH = [[10.0, 2.7, 308.0], [3.0, 2.7, 311.0]]
OURS = 'is ours (designed)'


def door(at, yaw, prop):
    return {'at': at, 'yaw': yaw, 'prop': prop}


e.block = {
    'doors': {
        'creature': 48571, 'reach': 4.5,
        'west': door([-50.5, 6.2, 320.6], 90.0, 2500889), 'east': door([51.8, 6.2, 320.6], 90.0, 2450896), 'bay': door([0.0, 3.0, 299.6], 0.0, 2500891), 'central': door([0.0, 0.3, 190.9], 0.0, 3547101),
        'west_wing': door([-24.0, 0.3, 148.6], 90.0, 3547114), 'east_wing': door([24.0, 0.3, 148.6], 90.0, 3547111), 'north': door([0.0, 0.3, 106.3], 0.0, 3547105),
        'power_control': door([53.5, 0.3, 148.6], 90.0, 3547116),
        'provenance': 'derived',
        'basis': 'Creature2 48571 "Airlock Door - Housing Mayday" in place of eight doors of the map\'s area files, at each of its eight sightings (Datacube, %s) (reference). "I\'ll open the door" (Vyntus Veros, '
                 'CommunicatorMessages 3841 and 3842): each is locked until the run comes to it, and then opens for who comes near or uses it: which door opens when %s' % (DATACUBE, OURS)},
    'places': {
        'tools': [21.05, 8.98, 383.16], 'tank': [-16.0, 0.19, 168.5], 'filling_station': [-86.06, 2.41, 143.03], 'power_core': wl(40369), 'power_station': [70.57, -2.68, 148.83],
        'provenance': 'derived',
        'basis': 'the WorldLocation2 rows of objectives 1284 (40367), 1286 (40359), 1287 (40366), 1289 (40369) and 1290 (40371), each within 2 m of the unit\'s one sighting (Datacube) (reference); the tools, the filling '
                 'station and the power station stand on the map\'s own props there, the tank on the floor below its location'},
    'parts': {'creature': 48789, 'at': PARTS, 'count': 8, 'apart': 8.0, 'provenance': 'reference',
              'basis': 'Objective 1288 asks for six (TargetGroup 6850) (derived). The 17 places are its sightings: %s. Eight lie there in a run, drawn anew each time: how many %s' % (seen('Weapon Parts', ZONE), OURS)},
    'vyntus': {
        'creature': 38821, 'waits': AIRLOCK, 'speed': 4.5, 'run': 6.5,
        'hall': [[48.0, 5.99, 320.0], [26.0, 5.92, 311.5], [18.0, 5.02, 311.5], [13.5, 3.62, 311.0]] + [[10.0, 2.7, 308.0], [0.0, 2.7, 306.0], [0.0, 2.7, 296.0], HALL_CUT],
        'station': [[1.0, 2.42, 260.5], [1.0, 0.0, 255.0], [0.0, 0.0, 245.0], WAITS],
        'back': [[0.0, 0.0, 245.0], [0.0, 0.28, 256.5], [0.0, 2.91, 262.5], [0.0, 2.7, 269.0], [0.0, 2.7, 296.0], [0.0, 2.75, 310.0], WORKS],
        'waits_yaw': 90.0, 'works_yaw': wl_yaw(39158), 'provenance': 'reference',
        'basis': '%s: the eastern airlock, its stairs, the hall, the first coolant station and the South Bay; where he stops are WorldLocation2 39364, 39365 and 39158 (derived). His pace %s' % (seen('Vyntus Veros', ZONE), OURS)},
    'hall': {'creature': HYDRA, 'from': [[2.0, 0.09, 204.0], [-1.0, 0.09, 206.0], [4.0, 0.09, 207.0]], 'to': [0.0, 0.0, 243.0], 'provenance': 'reference',
             'basis': 'Vyntus Veros says that the way is cut off (CommunicatorMessages 4774) as he reaches WorldLocation2 39364 (derived). Three sightings of a hydra lie in the coolant station: a pack comes from there and '
                      'runs into the Freeze Chamber in the middle of it (guess)'},
    'chambers': {'creature': 48934, 'at': [wl(39147), wl(39148)], 'reach': 10.0, 'every_s': 15, 'provenance': 'derived',
                 'basis': 'Creature2 48934 "Freeze Chamber" at WorldLocation2 39147 and 39148, the middle of the two coolant stations; its Spell4 47108 takes a quarter of a hydra\'s health every half second for 7 s, 15 m '
                          'round it, and slows players (derived). That it works by itself when a hydra comes within 10 m, and again after 15 s, %s' % OURS},
    'terror': {'creature': 38810, 'at': wl(39363), 'round': ROUND, 'speed': 5.0, 'run': 7.0, 'notices': 14.0, 'kills': 5.0, 'provenance': 'reference',
               'basis': '%s, joined over the floor that can be walked, from WorldLocation2 39363, "Artaxian Terror escapes" (derived). He walks "a very large and more complex path" than the hydras and kills in one hit '
                        '(%s) (reference). The client draws a circle of 14 m round him (Spell4 48706) (derived): who is in it is hunted; his pace, and that he kills within 5 m, %s' % (seen('Artaxian Terror', ZONE), VIDEO, OURS)},
    'defence': {
        'creature': 48975, 'spawn': 48976, 'speed': 5.0, 'reach': 3.5, 'each': 2, 'further': 1, 'waves_s': [3, 23, 40, 55, 68, 79, 89, 98, 106, 113], 'every_s': 2, 'share': 0.008, 'spawn_share': 0.004,
        'ways': [[wl(39131), WORKS],
                 [wl(39132), [26.0, 5.92, 311.5], [13.5, 3.62, 311.0]] + MOUTH + [WORKS],
                 [wl(39133), [-26.0, 5.9, 311.5], [-13.5, 3.63, 311.0], [-10.0, 2.7, 308.0], [-3.0, 2.7, 311.0], WORKS],
                 [wl(39134), WORKS],
                 [wl(39135), [-0.5, 2.62, 380.0], WORKS]],
        'ray': {'creature': 48987, 'at': wl(39157), 'faction': 1204}, 'terror': {'creature': 50366, 'at': [1.0, 2.62, 332.0]},
        'provenance': 'derived',
        'basis': 'the five places are WorldLocation2 39131 to 39135, "Hydra Spawn Point" (derived); hydras come "faster and faster" (%s), 20 to 30 of them (the German forum) (reference). Two in a wave and one more for each '
                 'further player, ten waves in the 120 s, and what a hydra beside Vyntus takes of his health (0.4 %% a second, its spawn half of that) are ours. The ray has the faction of the Freeze Chambers here, because its own (219) is at peace with the Terror\'s (218) (designed): "the NPC doesn\'t take too much damage" (the same run) (guess)' % VIDEO},
}

# -- the event ------------------------------------------------------------------------------------------------------------------------------
e.definition = event_definition(
    EV, 'Mayday! (housing expedition, world 1901)',
    'derived. The objectives with their texts, counts, target groups and times are the client tables. The order is that of Vyntus Veros\'s communicator lines (3839 the tools, 3841 the eastern airlock, 3842 the hall, 4772 a freeze '
    'ray, 4762 the filling station, 4763 the weapon parts, 3846 the power core, 4761 the power station, 4768 back to the South Bay, 4764 the defence, 3843) and of ' + VIDEO + ' (reference). The tank, then its filling, and '
    'the weapon parts can be had in either order; the filling waits for the tank (the unit\'s own condition, Prerequisite 26644). 1862 is the Freeze Ray (Spell4 46976): it stays on the tracker from the power core to the end. '
    'The defence begins when Vyntus is back at his work (1861), and the last objective (1895) is the shot. The South Bay of 1860 is WorldLocation2 40372 (radius 61.4 m). Left out: 1892, the hidden twin of 1885',
    [[1283], [1284], [1285], [1885], [1286, 1287, 1288], [1289], [1290], [1860], [1861], [1895]],
    script_activates=[1287, 1861, 1895], alongside={'1290': [1862]}, succeed_with={'1895': [1862]}, abilities={'1862': {'spell4_id': 46976}}, enter=[1285], centers={'1285': AIRLOCK, '1860': wl(40372)}, radii={'1285': 6.0, '1860': 61.4}, omit=[1892])
e.notes.append('Sightings of the Artaxian Terror in the hall and the South Bay (six) belong to the end, when he cuts the way off (line 4768). Here he keeps to his round until Vyntus is back at his work, and comes out of the floor '
               'of the South Bay for the shot, as the client\'s own unit for it does (Creature2 50366, "Birth - Burrow up") (designed).')
e.notes.append('Not in it: the Vendbots, campfires, mailboxes and crafting stations seen there, which players bring along.')

if __name__ == '__main__':
    e.write()
