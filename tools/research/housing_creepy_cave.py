#!/usr/bin/env python3
"""Creepy Cave (housing expedition, plug 503, world 1895, public event 333).

    python3 -I tools/research/housing_creepy_cave.py

Writes apps/bezgelor_data/priv/data/instances/housing-creepy-cave.json and the event's entry in public_event_expeditions.json. What the run is
comes from the event's objectives and the communicator lines of Researcher Davon (client), from the spells the client describes as this
expedition's, and from a walkthrough of 2014 with commentary (https://www.youtube.com/watch?v=13IIwJwVFJE).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from housing_expedition_common import Expedition, ab, encounter, event_definition, facing, ph, seen, unit, wl  # noqa: E402

EV = 333
ZONE = 'Housing Expedition: Creepy Cave'
VIDEO = 'the walkthrough of 2014-08-10 (https://www.youtube.com/watch?v=13IIwJwVFJE)'
e = Expedition(
    'creepy-cave', 'Creepy Cave', 1895, EV, zones=[2817, 2097], zone_name=ZONE, plug=503, start_wl=30807, party=(14, 50),
    entrance=(50161, 72), trigger_radius=2.5,
    exits=[{'creature': 50162, 'portal': 73, 'at': [0.0, 9.5, -1.0], 'yaw': 0.0, 'trigger_radius': 4.0,
            'triggers': [{'position': [x, 0.2, -3.0], 'radius': 3.5} for x in (-7.0, 0.0, 7.0)],
            'basis': 'Creature2 50162, InstancePortal 73 (type 2: a way out that is walked into) (derived); at the one sighting of "Instance Portal" in the zone (Datacube, '
                     'https://datacube.nexus) (reference). The mouth of the cave is 24 m wide and 22 m high there and the vortex, drawn round its middle, 33 m: it hangs at the '
                     'middle of the opening, and it is walked into along the floor below (designed)'}],
    sources=['https://www.youtube.com/watch?v=13IIwJwVFJE (a walkthrough with commentary, 2014-08-10: the order of the run, the three kinds of totem, the hidden packs, '
             'the boss, his darkness, the walking healing circle and the four Corruption Totems, the tether)',
             'https://datacube.nexus (the sightings of the units and the contents of the Sinister Reward Bag)',
             'http://www.jabbithole.com/public-events/creepy-cave-expedition-333 (the event page), archived by the Internet Archive'])

START = wl(30807)
DAVON = wl(40414)
BOSS = [19.5, 4.64, 86.5]
e.add(39215, DAVON, facing(DAVON, START), 'Objective 1330, a talk with Davon (TargetGroup 4958) at WorldLocation2 40414, where his one sighting is; he looks at the way in (designed)')
e.add(38732, wl(40415), 0.0, 'Objective 1258, to take the flashlight (TargetGroup 4854) at WorldLocation2 40415, 1.3 m above the floor on the crates of the map', entity_type=10,
      keep_height=True)

# The places of the fissures: the 50 sightings of "Mysterious Fissure" (x and z), each on the floor one can walk to from the way in.
FISSURES = [[-51.0, 17.93, 105.0], [-42.0, 18.3, 109.0], [-31.0, 18.07, 101.0], [-28.0, 17.06, 118.0], [-26.0, 15.68, 74.0], [-23.0, 16.65, 89.5], [-20.0, 4.54, 44.0], [-19.0, 7.2, 56.0],
            [-15.0, 14.69, 113.0], [-15.0, 15.15, 127.0], [-12.0, 4.44, 52.0], [-10.0, 13.38, 102.0], [-9.0, 9.55, 75.0], [-4.0, 6.3, 64.0], [-4.0, 8.7, 84.0], [-4.0, 11.74, 118.0],
            [1.0, 9.58, 100.0], [6.0, 1.36, 38.0], [9.0, 4.97, 69.0], [10.0, 7.02, 110.0], [19.0, 4.27, 69.0], [27.0, 1.66, 47.0], [29.0, 3.42, 68.0], [34.0, 0.87, 33.0],
            [34.0, 2.05, 59.0], [38.0, 1.82, 93.0], [40.0, 1.86, 81.0], [44.0, 0.97, 103.0], [45.0, 1.62, 64.0], [49.0, 11.31, 39.0], [53.0, 10.74, 31.0], [57.0, 0.53, 77.0],
            [58.0, 10.97, 39.0], [60.0, 0.37, 107.0], [63.0, 10.95, 16.0], [64.0, 10.66, 29.0], [69.0, 8.69, 49.0], [69.0, 5.56, 62.0], [69.0, -0.08, 92.0], [70.0, 0.58, 121.0],
            [72.0, 10.22, 39.0], [75.0, 11.01, 16.0], [78.0, 0.16, 108.0], [79.0, 11.04, 28.0], [83.0, 0.91, 128.0], [85.0, 8.7, 41.0], [85.0, 3.97, 64.0], [85.0, 0.27, 118.0],
            [98.0, 0.15, 127.0], [107.5, 0.01, 122.5]]
# The places of the packs that lie hidden: sightings of "Shadowling" away from the boss, whose summons they also are.
PACKS = [[-19.0, 12.46, 73.0], [-18.0, 7.84, 59.0], [-14.0, 14.43, 120.0], [-12.0, 14.12, 97.0], [-6.0, 12.13, 110.0], [22.0, 0.79, 23.0], [28.0, 1.27, 38.0], [28.0, 2.36, 60.0],
         [33.0, 1.44, 49.0], [48.0, 1.51, 84.0], [52.0, 0.39, 109.0], [64.0, 0.26, 105.0], [80.0, 0.17, 107.0], [73.0, 10.98, 17.0], [73.0, 9.98, 40.0], [84.0, 0.98, 129.0]]
# The four parts of the cave the Corruption Totems were seen in, in the order of the shortest round from Davon: the sightings of each, and the
# way there on the map's floor (the bot's path; its first point is where the way before it ends).
ROUND = [
    {'region': 'west', 'way': [[-7.0, 0.43, 15.0], [-9.5, 1.79, 37.5], [-11.5, 3.58, 50.0], [-14.0, 7.67, 61.5]],
     'spots': [{'at': [-3.0, 5.18, 60.0]}, {'at': [-16.0, 5.79, 54.0]},
               {'at': [-23.0, 13.28, 71.0], 'by': [[-15.0, 7.65, 61.0], [-18.5, 8.9, 62.0], [-21.5, 10.44, 64.0], [-22.5, 11.08, 65.0], [-22.5, 11.93, 67.5], [-21.5, 12.5, 68.5]]}]},
    {'region': 'south west', 'way': [[-12.0, 7.85, 63.0], [-10.5, 7.86, 64.5], [-9.0, 8.19, 67.5], [-11.5, 11.21, 78.5], [-10.5, 12.36, 86.5], [-10.5, 13.11, 89.5], [-11.0, 13.68, 90.0],
                                     [-11.5, 14.34, 90.5], [-11.0, 14.87, 93.5], [-14.5, 15.26, 98.0], [-18.0, 15.5, 112.0]],
     'spots': [{'at': [-23.0, 16.47, 120.0]}, {'at': [-10.0, 13.31, 123.0]}, {'at': [-39.0, 18.2, 108.0], 'by': [[-25.0, 16.91, 112.5]]}, {'at': [-17.0, 15.66, 101.0]},
               {'at': [0.0, 9.92, 107.0]}]},
    {'region': 'south east', 'way': [[-8.5, 12.56, 103.5], [-8.0, 11.93, 103.0], [-3.5, 10.47, 99.0], [-2.0, 10.15, 98.0], [-0.5, 9.86, 95.5], [1.5, 8.57, 93.5], [3.0, 8.35, 92.0],
                                     [3.0, 7.58, 91.5], [6.5, 6.79, 89.0], [43.5, 1.33, 96.0], [60.0, 0.29, 102.5], [68.5, 0.17, 102.5], [72.5, 0.15, 104.0], [92.0, 0.37, 123.5]],
     'spots': [{'at': [84.0, 0.77, 127.0]}, {'at': [82.0, 0.19, 112.0]}, {'at': [99.0, 0.07, 130.0]}, {'at': [104.0, 0.05, 126.0]}]},
    {'region': 'north east', 'way': [[82.5, 0.25, 105.5], [75.5, 4.88, 61.5], [75.5, 6.53, 54.0], [75.0, 8.03, 48.5], [74.5, 8.56, 47.0], [67.5, 10.54, 38.5], [62.0, 10.85, 33.0]],
     'spots': [{'at': [78.0, 9.79, 37.0]}, {'at': [47.0, 11.22, 40.0]}, {'at': [61.0, 10.43, 22.0]}]},
]
FLOOR = 'each on the map\'s own floor that can be walked to from the way in (derived)'
e.block = {
    'fissures': {'creature': 48252, 'draw': 8, 'apart': 18.0, 'at': FISSURES, 'provenance': 'reference',
                 'basis': 'the 50 sightings of "Mysterious Fissure" in the zone on Datacube (https://datacube.nexus), ' + FLOOR + '. The totems, nests and traps (Dark Totem, Shadow Peep Nest, Devourer Trap) were '
                          'seen on the same spots, so a fissure becomes one of them; "positioned pretty much randomly throughout the cave from one time to the next" (' + VIDEO + ') (reference). '
                          'Eight are drawn, at least 18 m apart, of which five are asked for (designed)'},
    'packs': {'draw': 6, 'apart': 20.0, 'reach': 5.0, 'at': PACKS, 'provenance': 'reference',
              'basis': 'sightings of "Shadowling" away from the boss, ' + FLOOR + '; "one of the invisible packs that I just ran over" (' + VIDEO + ') (reference). Six are drawn, each comes '
                       'out when a player is within 5 m (designed)'},
    'round': {'legs': ROUND, 'speed': 6.0, 'provenance': 'reference',
              'basis': 'the sightings of "Corruption Totem" (22, in four parts of the cave) and of "Davon\'s Sciencebot" (beside Davon, beside two of them and on the way to a third) in the '
                       'zone on Datacube (https://datacube.nexus): one totem stands in each part, and the bot goes from one to the next; "you\'re going to want to follow this thing around", four '
                       'totems (' + VIDEO + ') (reference). The way is walked on the map\'s floor; the order of the parts and the speed are ours (designed)'},
}

# -- the creatures ---------------------------------------------------------------------------------------------------------------------------
OURS = 'the order and the timing are ours (guess)'
JH = 'listed on its Jabbithole page in the zone (reference)'
e.encounters.append(encounter(
    'shadow_dweller', 'The Shadow Dweller', 1259, 38798,
    [
        ab('Void Strike', 60892, 6000, 17000, 'target', 'guess', 'Spell4 60892: 2 s, 7 m round him, then he steps to his target and four circles open round it (derived); ' + JH + '; ' + OURS, phases=[1, 3],
           jitter=1500),
        ab('Void Slash', 60893, 12000, 21000, 'target', 'guess', 'Spell4 60893: Shadow Vortex pulls the target and tethers it, he steps to it and strikes a cone (derived); "he does a tether and then he will '
           'teleport almost directly on top of you, and he does it pretty frequently" (' + VIDEO + ') (reference); ' + OURS, phases=[1, 3], jitter=1500),
        ab('Shadow Vise', 60839, 19000, 32000, 'target', 'guess', 'Spell4 60839: holds its target for 4 s with Reaper under it (derived); Reaper is ' + JH + '; ' + OURS, phases=[1, 3], jitter=2000),
        ab('Nether Bolt Barrage', 61159, 25000, 34000, 'random_player', 'guess', 'Spell4 61159: ten bolts at players within 45 m (derived); Nether Bolt Damage is ' + JH + '; ' + OURS, phases=[1, 3],
           jitter=2000),
        ab('Summon Shadowlings', 46778, 9000, 45000, 'self', 'guess', 'Spell4 46778: two Shadowlings for 60 s (derived), with his line "Come my brethren!" (LocalizedText 544406); "in the first phase no '
           'ads" (' + VIDEO + ') (reference): after the darkness; ' + OURS, phases=[3], actions=[{'yell': [544406]}]),
    ],
    [
        ph(1, 100, 'reference', VIDEO + ': "in the first phase he just does lots of damage to you, no ads"', on_enter=[{'yell': [544418, 544422]}]),
        ph(2, 50, 'guess', 'the darkness: Cast Consuming Shadows (Spell4 60964, 10 s) and he cannot be hurt until the four Corruption Totems are destroyed (' + VIDEO + ') (reference); at half his health is ours, and so is that he keeps the group however far the round takes it (cast_range 0: a unit that stands gives up who is out of its reach)',
           on_enter=[{'flags': {'invulnerable': True, 'passive': True, 'stationary': True, 'cast_range': 0}}, {'cast': 60964, 'target': 'self'}, {'signal': 'map', 'name': 'darkness'}]),
        ph(3, 0, 'reference', 'after the totems: LocalizedText 521405 "Killing the corruption totems weakened the Shadow Dweller"; the cave\'s script begins it',
           on_enter=[{'flags': {'invulnerable': False, 'passive': False, 'stationary': False, 'cast_range': 50}}]),
    ],
    'guess', 'The spells are the client\'s "Housing - w1895 Creeper Cave" rows (derived), five of them on his Jabbithole page (reference); the walkthrough gives the course of the fight (reference); '
             'the timings are ours (guess). His health and damage are those of his Creature2 row at the level of the run', leash=120.0,
    enc_extra={'interrupt_armor': 1}))
e.units += [
    unit('shadowling', 38848, {'auto_attack': [41054], 'abilities': [
        ab('Soul Drain', 41055, 4000, 18000, 'target', 'guess', 'Spell4 41055: a channel of 6 s that hurts its target and heals it (derived); ' + JH + '; ' + OURS)]},
        'guess', 'Shadow Bolt (41054) and Soul Drain (41055) are the two abilities of its Jabbithole page (reference); ' + OURS),
    unit('devourer', 48125, {'auto_attack': True, 'abilities': [
        ab('Muck Rake', 57744, 4000, 15000, 'target', 'guess', 'Spell4 57744: a wide cone, then a bite ahead (derived); ' + JH + '; ' + OURS)]},
        'guess', '"just spawns a big ad that does an AoE you\'re going to want to get out of" (' + VIDEO + '); Muck Rake is one of the eight abilities of its Jabbithole page (reference); ' + OURS),
    unit('shadow_krawl', 38783, {'auto_attack': True, 'abilities': [
        ab('Slashing Frenzy', 39866, 6000, 20000, 'target', 'guess', 'Spell4 39866: a cone in front (derived); ' + JH + '; ' + OURS)]},
        'guess', 'Slashing Frenzy is on its Jabbithole page (reference); ' + OURS),
]

# -- the event ------------------------------------------------------------------------------------------------------------------------------
e.definition = event_definition(
    EV, 'Creepy Cave (housing expedition, world 1895)',
    'reference. The seven objectives with their texts, counts and target groups are the client tables (derived). The order is that of Davon\'s communicator lines and of ' + VIDEO + ': Davon, the flashlight, '
    'five fissures and what comes out of them, the Shadow Dweller; at half his health he fills the cave with darkness, the group runs to Davon (2355) and destroys the four Corruption Totems (2356), which the '
    'cave\'s script opens and closes; his death (1259) ends the run. The place of 2355 is where Davon\'s Sciencebot was seen beside him (reference), its radius that of the bot\'s Radiant Sanctum (TelegraphDamage 9018: 7 m)',
    [[1330], [1258], [1326, 1760], [1259]], credit={'1259': {'kill': [38798]}}, centers={'2355': [-7.0, 0.43, 15.0]}, radii={'2355': 7.0})
e.notes.append('Davon\'s lines are CommunicatorMessages 4748, 4750, 4751, 4753, 4804, 4806, 5407, 5408 and 5409 (derived); when each is said follows from its text.')

if __name__ == '__main__':
    e.write()
