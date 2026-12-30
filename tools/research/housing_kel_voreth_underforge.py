#!/usr/bin/env python3
"""Kel Voreth Underforge (housing expedition, plug 309, world 1892, public event 319).

    python3 -I tools/research/housing_kel_voreth_underforge.py

Writes apps/bezgelor_data/priv/data/instances/housing-kel-voreth-underforge.json and the event's entry in public_event_expeditions.json. What the
run is comes from the event's objectives, the conditions under which the client shows its units, and the spells the client describes as this
expedition's; what a player said of it is quoted where it is used.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from housing_expedition_common import DATACUBE, Expedition, ab, encounter, event_definition, facing, ph, seen, unit, wl  # noqa: E402

EV = 319
ZONE = 'Housing Expedition: Kel Voreth Underforge'
RUN = 'a player\'s description of a run (https://www.youtube.com/watch?v=d9pBpevaa38, 2014-05-04)'
KARG_TIPS = 'a player\'s advice on Karg (the comments of https://www.youtube.com/watch?v=XgtKrADX79E, June 2014)'
FORGE = [-80.0, -17.09, 386.0]
WAY_OUT = [0.0, 0.48, 84.0]

e = Expedition(
    'kel-voreth-underforge', 'Kel Voreth Underforge', 1892, EV, zones=[2811, 2812, 2813], zone_name=ZONE, plug=309, start_wl=30062, party=(14, 50),
    entrance=(39528, 39), trigger_radius=2.6,
    exits=[{'creature': 46546, 'portal': 58, 'at': [0.0, 3.1, 84.0], 'yaw': 0.0, 'trigger_radius': 1.0, 'triggers': [{'position': WAY_OUT, 'radius': 2.6}],
            'basis': 'Creature2 46546, InstancePortal 58 (type 2: a way out that is walked into) (derived); at the one sighting of "Instance Portal" in the zone (Datacube, %s) (reference). The '
                     'vortex is drawn round its middle, so it hangs 2.6 m above the floor. It stands from the start, so that nobody is shut in (designed)' % DATACUBE}],
    sources=['https://datacube.nexus (the sightings of the units, the abilities of its creatures and the contents of the Singed Reward Bag)',
             'https://www.youtube.com/watch?v=d9pBpevaa38 (2014-05-04: the glowing orbs make the boss appear; the escape)',
             'https://www.youtube.com/watch?v=XgtKrADX79E (2014-06-09, with a player\'s advice on Karg in the comments: interrupts, the Warp Hammer, the fire from above, the lava)',
             'https://www.youtube.com/watch?v=_9ci3Z6ajhY (2014-06-30: "The exit at the end is pretty intense.")',
             'http://www.jabbithole.com/public-events/the-kel-voreth-underforge-319 (the event page), archived by the Internet Archive'])

# -- who stands where -----------------------------------------------------------------------------------------------------------------------
# One group after another along the way: [creature, x, y, z]. Each place is a sighting (x, z) on the floor that can be walked to from the way in.
BRAWLER, GUARDIAN, STEELSHAPER, GROWLER, FIRECALLER, KARG = 38239, 38240, 38241, 38242, 38243, 41293
ROOMS = [
    ('the platform at the way in', [[FIRECALLER, 10.0, 2.4, 133.0], [GUARDIAN, 7.0, 2.4, 129.0]]),
    ('the first tunnel', [[GROWLER, -8.0, 0.06, 128.0], [BRAWLER, -14.0, -0.23, 133.0], [GUARDIAN, -23.0, -0.15, 132.0]]),
    ('the bend', [[BRAWLER, -55.0, -0.18, 143.0], [BRAWLER, -64.0, -0.25, 147.0], [GUARDIAN, -57.0, -0.2, 143.0], [GROWLER, -62.0, -0.17, 151.0]]),
    ('the kennel', [[GROWLER, -55.0, -0.3, 195.0], [GROWLER, -53.0, -0.4, 202.0], [GROWLER, -57.0, -0.56, 207.0], [GROWLER, -50.0, -0.81, 213.0]]),
    ('the way into the hall', [[GUARDIAN, -33.0, -0.52, 211.0], [BRAWLER, -37.0, -0.52, 210.0], [GUARDIAN, -20.0, -0.31, 213.0]]),
    ('the middle of the hall', [[GUARDIAN, -28.0, -0.68, 238.0], [BRAWLER, -17.0, -0.48, 235.0], [BRAWLER, -12.0, -0.56, 249.0], [GROWLER, -28.0, -0.87, 250.0], [FIRECALLER, -7.0, -0.86, 263.0]]),
    ('the den in the west of the hall', [[STEELSHAPER, -57.0, -3.13, 259.0]]),
    ('the east of the hall', [[STEELSHAPER, 32.0, -0.03, 229.0], [GROWLER, 24.0, 0.03, 250.0], [BRAWLER, 23.0, 0.06, 250.0], [GUARDIAN, 16.0, 0.09, 255.0]]),
    ('the platform of the hall', [[STEELSHAPER, 15.0, 1.35, 282.0]]),
    ('the south of the hall', [[GROWLER, 35.0, 1.42, 285.0], [GROWLER, 38.0, 1.39, 291.0], [GROWLER, -24.0, 0.03, 291.0], [GROWLER, -31.0, -1.31, 285.0], [FIRECALLER, 2.0, 0.45, 305.0],
                               [FIRECALLER, -4.0, 0.41, 299.0], [FIRECALLER, 23.0, 0.86, 322.0]]),
    ('the way down', [[BRAWLER, 38.0, -3.87, 344.0], [GUARDIAN, 35.0, -5.72, 348.0], [BRAWLER, 37.0, -12.12, 363.0], [GUARDIAN, 34.0, -14.76, 374.0], [GROWLER, 36.0, -14.58, 377.0]]),
    ('the lower tunnel', [[GUARDIAN, 12.0, -16.63, 382.0], [BRAWLER, 5.0, -16.83, 382.0], [FIRECALLER, -8.0, -17.09, 377.0], [FIRECALLER, -13.0, -17.09, 379.0], [FIRECALLER, -19.0, -17.12, 372.0]]),
    ('the lower den', [[STEELSHAPER, -38.0, -13.7, 361.0]]),
    ('before the forge', [[GROWLER, -58.0, -17.06, 377.0], [GROWLER, -67.0, -17.09, 375.0], [GROWLER, -71.0, -17.09, 380.0]]),
]
NAMES = {BRAWLER: 'Underforge Brawler', GUARDIAN: 'Underforge Guardian', STEELSHAPER: 'Underforge Steelshaper', GROWLER: 'Underforge Growler', FIRECALLER: 'Underforge Firecaller'}
# The way through, for the facing: each looks at where the players come from.
WAY = [[4.5, -0.2, 92.2], [0.0, -0.3, 125.0], [-30.0, -0.2, 130.0], [-58.0, -0.1, 150.0], [-58.0, 0.1, 180.0], [-45.0, -0.4, 205.0], [0.0, 0.0, 240.0], [34.0, 1.4, 287.0], [37.0, -0.8, 338.0],
       [25.0, -15.9, 371.0], [0.0, -16.9, 379.0], [-40.0, -17.1, 380.0]]


def comes_from(at):
    """The point of the way that lies before the one nearest to `at`."""
    d = [(p[0] - at[0]) ** 2 + (p[2] - at[2]) ** 2 for p in WAY]
    return WAY[max(d.index(min(d)) - 1, 0)]


for room, units in ROOMS:
    for c, *at in units:
        e.add(c, at, facing(at, comes_from(at)), '%s: %s. Which of the places belong to one group is ours (designed)' % (room, seen(NAMES[c], ZONE)), prov='reference')

AMPLIFIERS = [[-68.0, -3.0, 254.5], [-58.0, -2.86, 241.0], [-56.0, -3.34, 265.5], [-47.0, -17.21, 369.0], [-44.0, -2.57, 268.0], [-33.0, -14.33, 356.0], [2.0, 0.27, 219.0], [10.0, 0.96, 267.0],
              [11.0, 2.4, 138.0], [26.0, 0.96, 284.0], [33.0, -0.11, 219.0], [45.0, 0.08, 218.0]]
for at in AMPLIFIERS:
    e.add(46391, at, 0.0, 'the 12 sightings of "Osun Power Amplifier": %s. The client shows it while objective 1587 is active (Prerequisite 18856) (derived)' % seen('Osun Power Amplifier', ZONE), prov='reference',
          entity_type=10, keep_height=True)
BARRELS = [[-117.5, -8.81, 379.0], [-112.5, -16.82, 405.0], [-112.0, -15.92, 417.0]]

# -- what the script brings in -----------------------------------------------------------------------------------------------------------------
e.block = {
    'essences': {'creature': 45889, 'reach': 3.0,
                 'parts': [[[-70.0, -0.33, 160.0], [18.0, 3.21, 138.0]],
                           [[-62.0, -3.0, 243.0], [-33.0, -0.91, 297.0]],
                           [[42.0, 0.23, 222.0], [43.5, 1.52, 292.0]],
                           [[-51.0, -12.29, 348.0], [-27.0, -11.72, 348.0], [25.5, -16.24, 389.0]]],
                 'provenance': 'guess',
                 'basis': 'Objective 1584 asks for four hidden essences, anywhere in the map (derived); nobody recorded where one was. Corners of the map away from the way through, '
                          'each on the floor that can be walked to: one is drawn in each of four parts. "you have to collect the glowing orb things to make the boss spawn at end" (' + RUN + ') '
                          '(reference). They are taken by walking into them: Creature2 45889 has no spell to use it with (derived)'},
    'barrels': {'at': BARRELS, 'provenance': 'reference',
                'basis': 'Objective 1616 (TargetGroup 6415: Creature2 46240) (derived), %s. The client shows them while objective 1615 or 1616 is active (Prerequisite 18697) (derived)' % seen('Explosive Barrel', ZONE)},
    'karg': {'at': [-94.0, -17.1, 394.0], 'yaw': facing([-94.0, 0, 394.0], FORGE), 'provenance': 'reference', 'basis': 'the middle of the 60 sightings of "Karg the Overseer" in the zone on Datacube (%s)' % DATACUBE},
    'escape': {
        'way_out': WAY_OUT, 'reach': 14.0,
        'meteors': [[-33.0, -0.94, 250.0], [-20.0, -1.09, 263.0], [-7.0, -0.32, 238.0], [-7.0, -1.23, 275.0], [-5.0, -0.52, 253.0], [5.0, -0.06, 233.0], [16.0, -16.62, 379.0], [17.0, 0.19, 249.0],
                    [31.0, 0.91, 266.0], [35.0, -13.58, 366.0], [38.0, 1.12, 279.0], [43.0, 1.82, 270.0], [48.0, -10.63, 365.0]],
        'rains': [[-58.0, -0.09, 186.0], [-39.0, -16.99, 383.0], [-22.0, -0.16, 133.0], [10.0, 0.96, 280.0]],
        'geysers': [[-64.0, 0.25, 165.0], [-48.0, -0.15, 144.0], [-42.0, -0.41, 134.0], [-29.0, 0.03, 127.0], [-14.0, -17.09, 377.0], [-12.0, -17.09, 387.0], [-2.0, -17.09, 387.0]],
        'forge': [-104.0, -17.1, 390.0],
        'provenance': 'reference',
        'basis': 'the sightings of "Fire Meteor Caster" (46118), "Fire Rain Caster" (46117), "Lava Ball Target" (46053) and "Karg\'s Forge Lava Geyser" (46517) in the zone on Datacube (%s) (reference), each on the '
                 'map\'s own floor; three meteor casters and one rain caster of the ledges that cannot be walked to are left out. A geyser of lava (Creature2 45956) stands where a lava ball was aimed: which unit '
                 'threw it is not known (guess). That they work during the escape is ours: "The exit at the end is pretty intense." (https://www.youtube.com/watch?v=_9ci3Z6ajhY) (reference)' % DATACUBE},
}

# -- the creatures ---------------------------------------------------------------------------------------------------------------------------
OURS = 'the order and the timing are ours (guess)'
DC = 'recorded for it in the zone (Datacube) (reference)'


def kit(uid, creature, abilities, basis):
    e.units.append(unit(uid, creature, {'auto_attack': True, 'abilities': abilities}, 'guess', basis + ' (Datacube, ' + DATACUBE + ') (reference); the Spell4 rows are those of its race and weapon with that name (derived); ' + OURS))


kit('brawler', BRAWLER, [
    ab('Seismic Stomp', 28930, 4000, 16000, 'target', 'guess', 'Spell4 28930: 2 s, a line of 16 m ahead, knocks down (derived); ' + DC + '; ' + OURS, jitter=2000),
    ab('Deafening Bellow', 28928, 11000, 21000, 'target', 'guess', 'Spell4 28928: 2 s, a wide cone of 7.5 m, throws back (derived); ' + DC + '; ' + OURS, jitter=2000)],
    'Seismic Stomp, Deafening Bellow, Brutal Beatdown and Fracture Slam are the abilities recorded for it')
kit('guardian', GUARDIAN, [
    ab('Gargantuan Slash', 35382, 5000, 17000, 'target', 'guess', 'Spell4 35382: 2 s, a line of 15 m ahead, knocks down (derived); ' + DC + '; ' + OURS, jitter=2000)],
    'Gargantuan Slash, Spin Cleave and Rapid Slash are the abilities recorded for it')
kit('growler', GROWLER, [
    ab('Savage Maul', 71181, 5000, 18000, 'target', 'guess', 'Spell4 71181: 2.7 s, a cone of 8 m (derived); ' + DC + '; ' + OURS, jitter=3000)],
    'Savage Maul, Sonic Rush and Headbutt are the abilities recorded for it')
kit('firecaller', FIRECALLER, [
    ab('Firestorm', 55848, 4000, 19000, 'target', 'guess', 'Spell4 55848: 3.6 s, a circle of 6 m round it and four of 3 m about it (derived); ' + DC + '; ' + OURS, jitter=2000),
    ab('Overheat', 55851, 10000, 20000, 'target', 'guess', 'Spell4 55851: 2 s, burns its target and knocks it down unless interrupted (derived); ' + DC + '; ' + OURS, jitter=2000)],
    'Firestorm, Overheat, Erupting Fissure and Arcane Bolt are the abilities recorded for it')
kit('steelshaper', STEELSHAPER, [
    ab('Hammer Spin', 42521, 6000, 24000, 'target', 'guess', 'Spell4 42521 "Osun Housing Micro Boss - Hammer Spin": 3 s, then 5.5 s of whirling 6 m round it (derived); ' + DC + '; ' + OURS, jitter=2000),
    ab('Hammer of Wrath', 40692, 15000, 26000, 'target', 'guess', 'Spell4 40692: 3 s (derived); ' + DC + '; ' + OURS, jitter=2000)],
    'Hammer Spin, Hammer of Wrath and Charge! are the abilities recorded for it')

e.encounters.append(encounter(
    'karg', 'Karg the Overseer', 1445, KARG,
    [
        ab('Volcanic Hammer', 49498, 6000, 24000, 'target', 'guess', 'Spell4 49498: 2 s, a circle of 4 m ahead of him that knocks down; a geyser of lava (Creature2 50681) stands there after it (derived); '
           + DC + '; ' + OURS, jitter=1500),
        ab('Flaming Whirlwind', 49451, 13000, 30000, 'target', 'guess', 'Spell4 49451: 2 s, then he whirls for 5.5 s, 10 m round him (derived); ' + DC + '; ' + OURS, jitter=1500),
        ab('Forge Chains', 49813, 22000, 32000, 'random_player', 'guess', 'Spell4 49813: 3.5 s, a line 10 m wide and 40 m long, pulls who is in it to him (derived); ' + DC + '; ' + OURS, jitter=1500),
        ab('Meteor Storm', 49856, 32000, 45000, 'self', 'guess', 'Spell4 49856: a cast of 7 s in which circles open under everybody (derived); "His fire ability which comes from above can also stunlock" ('
           + KARG_TIPS + ') (reference); the Meteor hits are ' + DC + '; ' + OURS, jitter=2000),
    ],
    [ph(1, 100, 'derived', 'one phase: the client has no spell of his for another')],
    'guess', 'The four spells are the client\'s "Housing - Kel Voreth - Karg" rows (derived) and recorded for him in the zone (Datacube) (reference); all four can be interrupted: "without solid interrupts he will '
             'still mop the floor with you" (' + KARG_TIPS + '); the timings are ours (guess). His health and damage are those of his Creature2 row at the level of the run', leash=90.0,
    enc_extra={'interrupt_armor': 1}))

# -- the event ------------------------------------------------------------------------------------------------------------------------------
e.definition = event_definition(
    EV, 'Kel Voreth Underforge (housing expedition, world 1892)',
    'derived. The objectives with their texts, counts, target groups and times are the client tables; the order follows from their texts and from when the client shows their units (the barrels with 1615 and 1616, the '
    'essences with 1584): four Steelshapers and four Living Fire Essences (both open from the start), Karg\'s Forge, Karg, the three barrels within 45 s, the way out within 180 s. "you have to collect the glowing orb '
    'things to make the boss spawn at end" (' + RUN + ') (reference). The Warp Hammer (Spell4 45093 "Housing - Kel Voreth - Warp Hammer", 25 m, every 45 s) is the ability of 1587, which stays on the tracker '
    'for the whole run: the client shows the amplifiers only while it is active. The barrels\' 45 s start again when they run out (designed: retry); a run out of time in the escape is lost. The hidden Artifacts '
    '(1586) stay closed: no unit of the client is one. The place of 1615 is before the forge (designed)',
    [[1171, 1584], [1615], [1445], [1616], [1585]], abilities={'1587': {'spell4_id': 45093}}, retry=[1616], centers={'1615': FORGE}, radii={'1615': 18.0})
e.notes.append('Not in it, because nobody recorded them there: the Frost, Flame and Lightning Towers (Creature2 46712, 46778, 46779) and Give Ice Armor (Spell4 45397), which the fire of the expedition does not '
               'hurt through (Prerequisite 18924) (derived).')
e.notes.append('Eight sightings of Firecallers and three of casters lie on the ledges south of the lower tunnel, 3 to 15 m above its floor: nobody stands there, because a player cannot walk to them (designed).')

if __name__ == '__main__':
    e.write()
