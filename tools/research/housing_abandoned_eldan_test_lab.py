#!/usr/bin/env python3
"""Abandoned Eldan Test Lab (housing expedition, plug 310, world 1894, public event 330 "A Test of Worth").

    python3 -I tools/research/housing_abandoned_eldan_test_lab.py

Writes apps/bezgelor_data/priv/data/instances/housing-abandoned-eldan-test-lab.json and the event's entry in public_event_expeditions.json. The
order of the tests is that of the Caretaker's communicator lines; the places are players' sightings and the client's WorldLocation2 rows. The
platforms of the jumping room are units nobody recorded: where they hang is ours.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from housing_expedition_common import DATACUBE, Expedition, ab, encounter, event_definition, facing, ph, seen, unit, wl  # noqa: E402

EV = 330
ZONE = 'Abandoned Eldan Test Lab'
VIDEO = 'the narrated run (https://www.youtube.com/watch?v=w_vjEtsagkU, 2014-07-24)'
TRIALS = 'a player of 2014-06-21 ("do 4 trials for the Caretaker. The last trial pitted you against a large rock creature")'
START, CARETAKER, STAGE, GRONYX = wl(30806), wl(40395), wl(40396), wl(30852)
EXIT = [-139.0, -1.77, 93.0]

e = Expedition(
    'abandoned-eldan-test-lab', 'Abandoned Eldan Test Lab', 1894, EV, zones=[2814, 2815, 2816, 2096], zone_name=ZONE, plug=310, start_wl=30806, party=(14, 50),
    entrance=(40887, 46), trigger_radius=2.0,
    exits=[{'creature': 40888, 'portal': 47, 'at': EXIT, 'yaw': facing(EXIT, START),
            'basis': 'Creature2 40888, InstancePortal 47 (type 3: a panel that is used) (derived); at the one sighting of "Eldan Test Lab Exit" in the zone (Datacube, %s), on the map\'s own floor; one '
                     'leaves by "the Eldan screen device" (%s) (reference)' % (DATACUBE, VIDEO)}],
    sources=['https://www.youtube.com/watch?v=w_vjEtsagkU (2014-07-24: three rooms; three new abilities on the bar, and no way to fail with them; a jumping puzzle of three levels, where a fall costs time; packs and '
             'a large boss)',
             'https://datacube.nexus (the sightings of the units, the abilities of its creatures and the contents of the Mossy Reward Bag)',
             'https://www.reddit.com/r/WildStar/comments/28pekm (2014-06-21: four trials, the last against a large rock creature)',
             'http://www.jabbithole.com/public-events/a-test-of-worth-330 (the event page), archived by the Internet Archive'])

# -- what stands from the start ----------------------------------------------------------------------------------------------------------------
e.add(38864, CARETAKER, facing(CARETAKER, START), 'Objective 1707, a talk with the Caretaker (TargetGroup 6616) at WorldLocation2 40395, where his one sighting is; he looks at the way in (designed)')
e.add(54291, STAGE, 0.0, 'Objective 2299, to step on the platform: WorldLocation2 40396 (radius 3.6 m) is the only place of the room the client names besides the Caretaker\'s and the way in (derived)',
      entity_type=20, keep_height=True)

MINI, GONE, REST, GOAL, TERMINAL = 38768, 40716, 38734, 38736, 38855
# [creature, x, y, z]: y is the unit's, whose top is 0.3 to 0.4 m higher.
LEVELS = [
    [[MINI, -80.6, 2.23, 178.2], [MINI, -74.6, 3.58, 184.9], [MINI, -74.6, 4.88, 193.7], [MINI, -80.4, 6.18, 200.3], [REST, -89.3, 7.45, 203.6]],
    [[GONE, -98.6, 8.83, 207.0], [GONE, -106.8, 10.13, 204.2], [GONE, -114.0, 11.43, 199.2], [GONE, -117.8, 12.73, 191.2], [REST, -117.6, 13.95, 181.6]],
    [[MINI, -109.2, 15.63, 177.0], [MINI, -101.0, 17.23, 174.6], [MINI, -94.2, 18.83, 179.6], [MINI, -94.0, 20.43, 188.2], [MINI, -99.0, 21.93, 195.4], [MINI, -105.2, 23.43, 201.8], [GOAL, -109.6, 24.61, 213.0]],
]
PLATFORM = ('the client\'s "%s - Housing Dungeon%s - Abandoned Test Lab" (derived). Where the platforms hung is not recorded: the room is a pit 37 m deep, and Objective 1234\'s terminal (WorldLocation2 30851) is in '
            'mid-air 25 m up at its far side. This one is of level %d of a way of three levels round the pit ("three levels", ' + VIDEO + '): from one to the next the gap is 2.2 to 2.9 m and the rise 1.3 to 1.6 m, against '
            'a jump of 2.5 m (UnitProperty2 129) and a second one in the air; each is clear of the room\'s walls and props (guess)')
WHAT = {MINI: ('Mini Platform', ''), REST: ('Test Chamber Platform', ''), GOAL: ('Goal Platform', ''), GONE: ('Mini Platform', ' Disappearing')}
for n, level in enumerate(LEVELS, 1):
    for c, *at in level:
        if c != GONE:
            e.add(c, at, 0.0, PLATFORM % (WHAT[c] + (n,)), prov='guess', entity_type=11, platform={'parked': True})
e.add(TERMINAL, wl(30851), facing(wl(30851), [-105.2, 0, 201.8]), 'Objective 1234 "Reach the Control Terminal" (TargetGroup 4848) at WorldLocation2 30851, where its one sighting is; it looks at the last platform (designed)',
      entity_type=10, keep_height=True)

# -- what the script brings in -----------------------------------------------------------------------------------------------------------------
INTRO = [-98.0, -1.77, 104.0]
FIELD = [[-135.0, 83.0], [-134.0, 103.0], [-128.0, 120.0], [-127.0, 110.0], [-125.0, 76.0], [-121.0, 93.0], [-119.0, 104.0], [-118.0, 115.0], [-117.0, 68.0], [-117.0, 132.0], [-113.0, 123.0],
         [-112.0, 84.0], [-111.0, 98.0], [-108.0, 75.0], [-105.0, 105.0], [-103.0, 62.0], [-102.0, 84.0], [-101.0, 96.0], [-98.0, 75.0], [-96.0, 109.0], [-95.0, 125.0], [-93.0, 83.0], [-92.0, 67.0],
         [-91.0, 94.0], [-75.0, 86.0]]
PREDECESSORS = [[54316, -93.0, -1.77, 86.0], [54320, -89.0, -1.77, 84.0], [54318, -30.0, -1.91, 78.0], [54321, -22.0, -1.91, 84.0], [54317, -21.0, -1.91, 50.0], [54319, -17.0, -1.91, 47.0]]
FROM = {54316: wl(40394), 54320: wl(40394), 54318: wl(40393), 54321: wl(40393), 54317: [-28.0, 0, 75.0], 54319: [-28.0, 0, 75.0]}
e.block = {
    'doors': {'creature': 38752, 'jumping_room': {'at': [-96.05, -1.87, 139.69], 'yaw': 0.0, 'prop': 2333424}, 'third_room': {'at': [-64.37, -1.88, 75.77], 'yaw': 90.0, 'prop': 2333433},
              'provenance': 'derived', 'basis': 'Creature2 38752 "Eldan Door - Housing Dungeon - Abandoned Test Lab" for the two PRP_Door_IrisEldanMicro_000 of the map\'s area files, which close the two other rooms. '
              'When each opens is ours: with the test behind it (designed)'},
    'turrets': {
        'intro': INTRO, 'large': 54258, 'standard': 54259, 'micro': 54260,
        'provenance': 'derived', 'basis': 'Objectives 2296, 2297 and 2298 ask for 1 large, 3 standard and 9 micro Holoturrets of the "Intro" kind (derived); beside the Augmentation Platform (designed)'},
    'field': {
        'at': [[x, -1.77, z] for x, z in FIELD], 'apart': 9.0, 'regrow_ms': 6000,
        'groups': [{'creature': 47156, 'groups': 4, 'each': 1, 'ring': 0.0}, {'creature': 47278, 'groups': 5, 'each': 3, 'ring': 2.2}, {'creature': 47279, 'groups': 6, 'each': 5, 'ring': 3.0}],
        'provenance': 'reference',
        'basis': 'Objective 1696 asks for 50 of the three kinds within 90 s (derived). Places of the 417 sightings of "Large", "Standard" and "Micro Eldan Holoturret" (%s), all over the room, each on open floor and 9 m from the '
                 'next (reference). They grow again (CommunicatorMessages 4698): one is there again 6 s after it is destroyed (guess). How many of a kind stand in a group is '
                 'ours: the client says which of the three powers each kind is for (one strike, several targets, all about one) (designed)' % DATACUBE},
    'platforms': {
        'creature': GONE, 'at': [p[1:] for p in LEVELS[1] if p[0] == GONE], 'up_ms': 6000, 'away_ms': 2000,
        'provenance': 'guess', 'basis': PLATFORM % (WHAT[GONE] + (2,)) + '. Its action set turns it red and makes it blink 3 s after it appears (Creature2ActionSet 1688) (derived); that it is there for 6 s and away for 2 s, every other '
        'one half a turn later, is ours, so that two neighbours are always there together for 2 s'},
    'fall': {'below': -8.0, 'beyond': 138.0, 'back': [-88.0, 1.35, 168.0], 'done': wl(40394), 'provenance': 'reference',
             'basis': 'a fall "costs time only" (' + VIDEO + ') (reference): who is 8 m down the pit stands before the first platform again (designed). Once the terminal is hacked everybody in the room comes to WorldLocation2 '
                      '40394, the exit of WorldZone 2815 (derived)'},
    'predecessors': {'at': [[c, [x, y, z], facing([x, y, z], FROM[c])] for c, x, y, z in PREDECESSORS], 'provenance': 'reference',
                     'basis': 'Objective 2303 (TargetGroup 8334: six creatures, one of each) (derived). The sightings lie in three clouds of two kinds each, the "few packs" of ' + VIDEO + ': Assassin and Pistolier in the first room before '
                              'the way to the third, Bladesman and Rifleman in the middle of the third, Brawler and Storm Mage before the boss (Datacube, %s); each stands in the middle of its cloud (reference)' % DATACUBE},
    'gronyx': {'at': GRONYX, 'yaw': facing(GRONYX, [-10.0, 0, 45.0]), 'provenance': 'derived', 'basis': 'Objective 1235 at WorldLocation2 30852, the round floor at the end of the third room'},
}

# -- the creatures ---------------------------------------------------------------------------------------------------------------------------
OURS = 'the order and the timing are ours (guess)'
DC = 'recorded for it in the zone (Datacube) (reference)'


def kit(uid, creature, abilities):
    e.units.append(unit(uid, creature, {'auto_attack': True, 'abilities': [
        ab(name, spell, first, every, target, 'guess', 'Spell4 %d: %s (derived); %s; %s' % (spell, what, DC, OURS), jitter=2000) for name, spell, first, every, target, what in abilities]}, 'guess',
        'the abilities are among those recorded for it in the zone (Datacube, %s) (reference); %s' % (DATACUBE, OURS)))


kit('assassin', 54316, [('Hamstring', 55073, 4000, 15000, 'target', '2.2 s, two crossing lines of 6 m'), ('Overcharged Strike', 55213, 9000, 17000, 'target', '1.8 s, it leaps on a circle of 3 to 5.5 m within 20 m')])
kit('pistolier', 54320, [('Wild Barrage', 54827, 5000, 16000, 'target', '4.1 s of shots into a circle of 3 m')])
kit('bladesman', 54318, [('Onslaught', 35727, 4000, 15000, 'target', '2.4 s, half a circle of 6 m'), ('Overpower', 49410, 10000, 22000, 'target', '1.1 s, it leaps on its target within 15 m and knocks it down')])
kit('rifleman', 54321, [('Shell Storm', 51828, 5000, 15000, 'target', '2.5 s, a cone of 17 m')])
kit('brawler', 54317, [('Double Punch', 52658, 4000, 14000, 'target', '2.1 s, a cone of 6 m'), ('Empowered Haymaker', 52789, 10000, 20000, 'target', '3 s, a circle of 2 m, then a wall ahead of it to 14 m')])
kit('storm_mage', 54319, [('Lightning Zap', 55401, 4000, 14000, 'target', '3 s, five lines of 22 m'), ('Gust', 55421, 10000, 21000, 'target', '1.5 s, throws its target back within 15 m')])

e.encounters.append(encounter(
    'gronyx', 'Augmented Gronyx', 1235, 38851,
    [
        ab('Granite Club', 51325, 6000, 21000, 'target', 'guess', 'Spell4 51325: 2.5 s, a cone of 13 m and 105 degrees, knocks down (derived); ' + DC + '; ' + OURS, jitter=1500),
        ab('Rock Dash', 50313, 13000, 26000, 'random_player', 'guess', 'Spell4 50313: it dashes 35 m, over whoever stands in a lane 16 m wide, and throws them aside (derived); ' + DC + '; ' + OURS, jitter=1500),
        ab('Earthen Jaws', 51323, 20000, 34000, 'random_player', 'guess', 'Spell4 51323 (the client\'s "Rock Blast x3"): 5.5 s, a cone of 12 m three times, each at its target (derived); Rock Blast is ' + DC + '; ' + OURS, jitter=1500),
    ] + [
        dict(ab('Stone Eruption', 50310, 28000, 40000, 'self', 'guess', 'Spell4 50310: a cast of 6 s (derived); ' + DC + '. It cannot be interrupted: "Stone Eruption is no longer interruptible." (patch notes, 2014-07-31) (reference); ' + OURS,
                actions=[{'interrupt_armor': -1}]), after_cast={'after_ms': 6000, 'actions': [{'interrupt_armor': 2}]}),
        dict(ab('Stone Eruption (the ground)', 50251, 29500, 40000, 'all_players', 'guess', 'Spell4 50251 "Proxy Stone Eruption": five circles of 2.5 m about its caster, in 2.3 s (derived). The cast\'s own row signals a unit under each '
                'of its targets 1.5 s in, and the client has an invisible "Stone Eruption Target" (Creature2 51032) for it (derived): one stands under each player, three times in the cast (guess)',
                hazard={'creature': 51032, 'linger_ms': 2600, 'faction': 'owner'}, burst={'count': 3, 'every_ms': 1500}, while_casting=True)),
    ],
    [ph(1, 100, 'derived', 'one phase: the client has no spell of its for another')],
    'guess', 'The spells are the client\'s "Housing - Eldan Test Lab" rows (derived), all recorded for it in the zone (Datacube, %s) (reference); the timings are ours (guess). Its health and damage are those of its Creature2 row at the '
             'level of the run' % DATACUBE, leash=80.0, enc_extra={'interrupt_armor': 2, 'auto_attack': [60636, 60637]}))

# -- the event ------------------------------------------------------------------------------------------------------------------------------
e.definition = event_definition(
    EV, 'Abandoned Eldan Test Lab (housing expedition, world 1894)',
    'derived. The objectives with their texts, counts, target groups and times are the client tables. The order is that of the Caretaker\'s communicator lines: the Augmentation Platform (4697), the powers one after '
    'the other (5336 to 5339), the Holoturrets against the clock (4698), the test of agility (3851: the terminal), the one in combat (3852: the Augmented '
    'Predecessors), the last, of strength (5350: the Augmented Gronyx), the praise at the end (3853). The 90 s begin again when they run out (line 5044 allows another try and leads '
    'to 4698): retry. It fits ' + TRIALS + ' (reference). The place of 2299 is WorldLocation2 40396',
    [[1707], [2299], [2296], [2297], [2298], [1696], [1234], [2303], [1235]], retry=[1696], centers={'2299': STAGE}, radii={'2299': 3.6})
e.notes.append('Left out: the terminals to be used in an order (objectives 1233 and 1271 and Creature2 38748). None of the Caretaker\'s lines names a test of wits, nobody recorded such a terminal in the first room, and neither account of a run has '
               'it (derived, reference): it seems to be of an earlier form of the event.')
e.notes.append('Left out: the Vertical Mover (Creature2 38733), whose path nobody recorded, and the Rock Whirlwind (50976) and Rock Wall (50952) of the boss, which are not on the list of what he was seen to do (Datacube).')
e.notes.append('The three powers have a damage row for the Gronyx too (Spell4Effects 183032, 183035 and 183036; Prerequisite 30332) (derived). The bar takes the place of the player\'s own abilities, so it ends with the turrets (designed).')

if __name__ == '__main__':
    e.write()
