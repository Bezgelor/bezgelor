#!/usr/bin/env python3
"""The Melting Pot (housing expedition, plug 341, world 1896, public event 331 "The Melting Pot").

    python3 -I tools/research/housing_melting_pot.py

Writes apps/bezgelor_data/priv/data/instances/housing-melting-pot.json and the event's entry in public_event_expeditions.json. The run is that
of the event's objectives, of the nine recipes and of what players wrote about it in 2015; no recording of it was found.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from housing_expedition_common import DATACUBE, Expedition, ab, cname, encounter, event_definition, facing, ph, seen, unit, wl  # noqa: E402

EV = 331
ZONE = 'Housing Expedition: The Melting Pot'
RUNS = 'players of 2015-05-21 (https://www.reddit.com/r/WildStar/comments/36qdiq)'
PATCH = 'the patch notes of 2015-06-23 (https://wildstar.fandom.com/wiki/Patch_06/23/2015: "Fixed an issue where the melting pot couldn\'t be cooled down when it was stirred.")'
PAY = 'a comment on the archived page of the event (https://www.jabbithole.com/public-events/the-melting-pot-331)'
OURS = 'is ours (designed)'
START, POT, BRINK = wl(30808), [0.11, -0.08, 61.77], [0.0, -0.04, 58.5]
EXIT = [1.0, 5.9, 29.0]

e = Expedition(
    'melting-pot', 'The Melting Pot', 1896, EV, zones=[2098], zone_name=ZONE, plug=341, start_wl=30808, party=(20, 50),
    entrance=(40917, 49), trigger_radius=2.3,
    exits=[{'creature': 40918, 'portal': 50, 'at': EXIT, 'yaw': 0.0, 'trigger_radius': 1.0,
            'triggers': [{'position': [x, -4.0, 27.0], 'radius': 3.5} for x in (-6.0, 0.5, 7.0)],
            'basis': 'Creature2 40918 "Melting Pot Exit", InstancePortal 50 (type 2: a way out that is walked into) (derived); at its one sighting in the zone (Datacube, %s) (reference). The mouth of the cave is '
                     '22 m wide and 24 m high there and the vortex, drawn round its middle, 20 m: it hangs at the middle of the opening, and it is walked into along the floor below. It stands from the start: '
                     'players left through it before the Skeech had tasted the soup (%s) (reference)' % (DATACUBE, RUNS)}],
    sources=['https://www.reddit.com/r/WildStar/comments/36qdiq (2015-05-21: seven ingredients in the order of a recipe; the heat; what comes out depends on what goes in; the order of the end)',
             'https://www.reddit.com/r/WildStar/comments/3ohuvg (2015-10-13: a few minutes, can be repeated at once, 500 renown)',
             'https://wildstar.fandom.com/wiki/Patch_06/23/2015 (stirring cools the pot)',
             'https://www.jabbithole.com/public-events/the-melting-pot-331 (the rewards of a silver and of a gold medal)',
             'https://datacube.nexus (the sightings of the units, their abilities and the contents of the Happy Skeech Meals)'])

# -- the pot and what lies round it --------------------------------------------------------------------------------------------------------------
e.add(38735, POT, 150.8, 'Creature2 38735 stands over the map\'s own stew pot, whose place and facing it has (derived); at its one sighting (Datacube, %s) (reference)' % DATACUBE, keep_height=True)

# Each ingredient: its Creature2, where it lies, what comes out of the pot for it and how many, and what it tastes of.
INGREDIENTS = [
    (38737, [-22.0, -3.25, 48.0], [(38740, 3)], 'sour'), (38742, [8.0, -3.34, 52.0], [(38741, 3)], 'salty'), (38744, [26.0, -3.15, 56.0], [(66132, 1)], 'crunchy'),
    (38754, [-13.0, -3.51, 49.0], [(38743, 2)], 'mushy'), (38770, [14.0, -3.13, 59.0], [(38745, 2)], 'mushy'), (38771, [-4.0, -4.07, 38.0], [(38749, 1), (38751, 1)], 'savory'),
    (38773, [-6.0, -3.32, 44.0], [(66133, 1)], 'crunchy'), (38791, [11.0, -3.27, 41.0], [(38769, 1), (38772, 1)], 'spicy'), (38793, [-20.0, -3.04, 57.0], [(38774, 2)], 'sweet'),
    (38797, [-14.0, -3.02, 57.0], [(38788, 1), (38789, 1)], 'savory'), (38800, [6.0, -3.65, 43.0], [(38790, 2)], 'basic'), (38803, [20.0, -2.99, 62.0], [(66134, 1)], 'fishy'),
    (38805, [17.0, -3.13, 48.0], [(38811, 1)], 'spicy'), (38806, [0.0, -4.16, 36.0], [(38814, 1)], 'fishy')]
for creature, at, _, _ in INGREDIENTS:
    e.add(creature, at, facing(at, BRINK), 'at its one sighting: %s. It stays when it has been taken: a recipe can want what another player has just thrown in (designed)' % seen(cname(creature), ZONE), prov='reference')

BOOK = 66216
BOOKS = [[-10.5, -2.77, 64.5], [-18.0, -3.19, 43.5], [37.0, -3.33, 46.0], [20.0, -3.47, 37.0], [-12.0, -3.69, 36.5], [-25.0, -3.23, 58.0], [33.0, -3.27, 54.0], [3.0, -2.08, 64.5], [24.0, -2.32, 68.0]]

# -- what the script brings in -----------------------------------------------------------------------------------------------------------------
SLIME, STONE, SHELL, SQUISHY, MUSTY, PORK, HUSK, WIGGLING, HONEY, HUMP, STALK, ROE, PELT, BLUBBER = (i[0] for i in INGREDIENTS)
# In the order of the entries of the achievement "Soup to Nuts" (5616): StoryPanel, the seven, the Happy Skeech Meal, the chef's line.
RECIPES = [
    ('Gooey Egg Skeech Soup', 623710, [SLIME, SQUISHY, MUSTY, WIGGLING, HONEY, STALK, ROE], 49448, 623507),
    ('Meaty Skeech Soup', 623711, [STONE, MUSTY, PORK, HUMP, STALK, PELT, BLUBBER], 49460, 623510),
    ('Tasty Bug Skeech Soup', 623734, [SLIME, STONE, SHELL, SQUISHY, HUSK, WIGGLING, HONEY], 49461, 623511),
    ('Veggie Skeech Soup', 624075, [SLIME, STONE, SHELL, MUSTY, HUSK, HONEY, STALK], 49462, 623512),
    ('Seafood Skeech Soup', 624076, [SLIME, SHELL, SQUISHY, WIGGLING, STALK, ROE, BLUBBER], 49463, 623514),
    ('Skeech Lite', 624077, [STONE, SHELL, MUSTY, HUSK, HONEY, STALK, PELT], 49464, 623516),
    ('Skeech Delight', 624078, [SLIME, SHELL, MUSTY, HONEY, HUMP, ROE, BLUBBER], 49465, 623519),
    ('Skeech Supreme', 624079, [SHELL, MUSTY, PORK, HUSK, HUMP, STALK, PELT], 49466, 623520),
    ('The Skeech', 624080, [SLIME, MUSTY, PORK, HUSK, WIGGLING, ROE, PELT], 49467, 623523),
]
SKEECH_WAYS = [
    [[-19.0, -3.15, 51.0], [-10.0, -2.52, 57.0], [-9.0, -2.33, 57.5], [-8.5, -1.61, 58.0], [-3.0, 0.23, 60.0]],
    [[-9.0, -3.93, 43.0], [-3.5, -2.72, 52.5], [-3.0, -2.01, 53.0], [-1.0, -0.34, 56.0], [0.0, -0.04, 58.5]],
    [[18.0, -3.28, 41.0], [2.5, -3.55, 50.5], [1.5, -2.87, 51.5], [0.0, -0.14, 57.5], [0.0, -0.04, 58.5]],
    [[21.0, -2.96, 63.0], [10.0, -2.75, 58.5], [8.5, -2.69, 59.0], [8.0, -2.07, 59.0], [4.0, -0.66, 59.0]],
    [[30.0, -3.42, 43.0], [9.5, -3.19, 57.0], [8.5, -2.76, 58.0], [8.0, -2.08, 58.5], [4.0, -0.66, 59.0]],
    [[30.0, -3.19, 57.0], [9.5, -3.19, 57.0], [8.5, -2.76, 58.0], [8.0, -2.08, 58.5], [1.5, -0.07, 59.0], [0.0, -0.04, 58.5]],
]
CHEF_WAY = [[10.0, -3.32, 35.0], [8.0, -3.46, 39.0], [8.0, -3.56, 43.0], [10.0, -3.45, 47.0], [12.0, -3.33, 50.0], [14.0, -3.22, 53.0], [15.0, -3.15, 57.0], [13.0, -3.13, 59.0], [10.5, -3.06, 60.0], [3.0, -0.26, 61.0]]
SOUP_AT = [0.0, -3.67, 49.0]

e.block = {
    'ingredients': {
        'fields': 'creature, flavour, [[creature, count], ...]: what comes out of the pot for it',
        'of': [{'creature': c, 'name': cname(c), 'flavour': flavour, 'comes': [list(x) for x in out]} for c, _, out, flavour in INGREDIENTS],
        'at': [wl(i) for i in range(30821, 30829)],
        'provenance': 'derived',
        'basis': 'which creature belongs to which ingredient: their Creature2 descriptions name the same race ("Ingredient - Splorg", "Sour Splorg") (derived); "the mobs for Veggie Skeech seemed way easier than the '
                 'ones for Skeech Supreme" (%s) (reference). They come up at WorldLocation2 30821 to 30828, among their sightings on Datacube (%s) (derived). How many, by their difficulty (three of the weakest, one of the '
                 'strongest), and what an ingredient tastes of, %s' % (RUNS, DATACUBE, OURS)},
    'recipes': {
        'of': [{'name': n, 'text': t, 'ingredients': i, 'meal': m, 'line': line} for n, t, i, m, line in RECIPES],
        'book': {'creature': BOOK, 'at': BOOKS}, 'provenance': 'derived',
        'basis': 'LocalizedText 623710, 623711, 623734 and 624075 to 624080, the texts of StoryPanel 2421 to 2429, name each recipe and its seven ingredients in order; the order of the nine is that of the entries of the '
                 'achievement "Soup to Nuts" (5616), of the Happy Skeech Meals (Item2 49448, 49460 to 49467) and of the chef\'s lines (derived). The books lie at the nine sightings of "Skeech Recipe" (Datacube, %s) '
                 '(reference), two of them moved up to 4 m to the nearest floor a player can stand on; which book holds which recipe %s' % (DATACUBE, OURS)},
    'soup': {'pot': POT, 'full': 1000, 'each': 143, 'provenance': 'derived',
             'basis': 'Objective 1893 counts to 1000 with a progress bar (derived). Seven ingredients make a recipe, and "all the ingredients in" is the end of the gathering (%s) (reference): a seventh each' % RUNS},
    'heat': {'hazard': 242, 'limit': 100, 'each_s': 1, 'stir': 15, 'provenance': 'derived',
             'basis': 'Hazard 242 "Temperature" and objective 3289 (the pot not too hot) both go to 100 (derived). While the pot could not be cooled everything had to be in "before the heat reaches 70" '
                      '(%s): what is left are the 30 s of the simmering, so it rises by one a second (reference). Stirring cools it (%s) (reference); by how much %s' % (RUNS, PATCH, OURS)},
    'skeech': {'creature': 48982, 'faction': 1226, 'ways': SKEECH_WAYS, 'speed': 4.0, 'first_s': 25, 'every_s': 40, 'most': 2, 'reach': 5.0, 'eats': 10, 'panel': 623259, 'provenance': 'reference',
               'basis': '%s, joined over the floor that can be walked: six ways to the brink of the pot, one is drawn for each. Their faction there was 1226, which is neutral to players and friendly to what comes out of the pot (Faction2Relationship 2388 to 2390) (derived): they '
                        'want the soup and fight who fights them. StoryPanel 2420 says so when one eats (derived). When they come, how many, and that each eats 1 %% of the soup a second, %s' % (seen('Hungry Skeech', ZONE), OURS)},
    'soup_monster': {'creature': 38795, 'at': SOUP_AT, 'yaw': facing(SOUP_AT, START), 'provenance': 'reference',
                     'basis': 'the middle of the 55 sightings of "Sentient Soup" (Datacube, %s) (reference), on the map\'s own floor' % DATACUBE},
    'chef': {'creature': 66156, 'way': CHEF_WAY, 'speed': 5.0, 'provenance': 'reference',
             'basis': '%s: they lie along a line from the way in to the pot, which is her walk (reference). Her pace %s' % (seen('Chef Skeech', ZONE), OURS)},
    'verdict': {
        'flavours': {'sweet': 623525, 'salty': 623526, 'spicy': 623527, 'savory': 623528, 'sour': 623529, 'mushy': 623531, 'crunchy': 623533, 'basic': 623534, 'fishy': 623535},
        'burnt': [623548, 623549], 'provenance': 'derived',
        'basis': 'the chef\'s lines (LocalizedText): one for each recipe, nine for a flavour, two for a soup that even she does not eat, as the achievement "Even Gross to a Skeech" (5617) has it (derived). That a soup which '
                 'got too hot is the gross one, and that the flavour is what most of the ingredients taste of, %s' % OURS},
    'rewards': {
        'decor': [[48398, 8], [48403, 1], [49434, 1]], 'dye': 37107, 'provenance': 'reference',
        'basis': '%s: for silver 500 renown, a bag of dye and one decor, the Portable Planter "by far the most common", the Skeech Goodie Bag or the Mossy Hut; for gold the Happy Skeech Meal of the recipe as well '
                 '(reference). The weights, and which of the dye bags (Trunk of Tarnished Tints), %s' % (PAY, OURS)},
}

# -- the creatures ---------------------------------------------------------------------------------------------------------------------------
TIMING = 'the order and the timing are ours (guess)'
DC = 'recorded for it in the zone (Datacube) (reference)'


def kit(uid, creature, abilities):
    e.units.append(unit(uid, creature, {'auto_attack': True, 'abilities': [
        ab(name, spell, first, every, 'target', 'guess', 'Spell4 %d: %s (derived); %s; %s' % (spell, what, DC, TIMING), jitter=2000) for name, spell, first, every, what in abilities]},
        'guess', 'the abilities of its page (Datacube, %s) (reference); the Spell4 rows are those of its race with that name (derived); %s' % (DATACUBE, TIMING)))


MAUL = ('Savage Maul', 71181, 5000, 17000, 'four strikes in a cone of 8 m ahead')
RUSH = ('Sonic Rush', 71187, 11000, 21000, '1.7 s, then it charges 10 m ahead')
kit('choice_humpround', 38788, [MAUL])
kit('tender_humpround', 38789, [MAUL, RUSH])
kit('boiled_scrab', 66133, [('Snip, Snip, Snip, Sting', 55859, 5000, 16000, 'a cone of 8 m ahead'), ('Poisonous Barrage', 55860, 11000, 21000, 'three lines of 18 m that burn on')])
kit('cruel_tentacles', 66134, [('Ectoplasmic Blast', 35041, 4000, 13000, '2 s, a cone of 10 m ahead')])
kit('broiled_shoretusker', 38814, [('Belly Flop', 52474, 5000, 18000, '2.2 s, 8 m round it, then a ring'), ('Barf', 52473, 12000, 22000, '3 s, a cone of 11 m ahead')])

e.encounters.append(encounter(
    'sentient_soup', 'Sentient Soup', 1894, 38795,
    [
        ab('Corrosive Filth', 57878, 5000, 24000, 'target', 'guess', 'Spell4 57878: 0.5 s (derived); ' + DC + '; ' + TIMING, jitter=1500),
        ab('Muck Rake', 57744, 9500, 24000, 'target', 'guess', 'Spell4 57744: a wide cone, then a bite ahead (derived); ' + DC + '; ' + TIMING, jitter=1500),
        ab('Splattering Slime', 57008, 14000, 24000, 'target', 'guess', 'Spell4 57008: 5.2 s (derived); ' + DC + '; ' + TIMING, jitter=1500),
        ab('Burrowing Assault', 38501, 18500, 24000, 'random_player', 'guess', 'Spell4 38501: 3 s, it burrows to the player and comes up there (derived); ' + DC + '; ' + TIMING, jitter=1500),
        dict(ab('Divide and Conquer', 57345, 28000, 48000, 'self', 'guess', 'Spell4 57345: 2 s, then three Spawnlings (Creature2 53325) come out 6 m round it (derived); 38 sightings of "Spawnling" in the zone, of the faction 1225; ' + DC + '; '
                + TIMING + ', and so is that they stay until they are dead or the next ones come', jitter=2000, actions=[{'despawn': 'spawnlings'}]),
             after_cast={'after_ms': 2800, 'actions': [{'spawn': 53325, 'count': 3, 'radius': 6.0, 'tag': 'spawnlings', 'attack': True, 'faction': 1225}]}),
    ],
    [ph(1, 100, 'guess', 'one phase: nobody wrote of a change in the fight')],
    'guess', 'The abilities are those of its page (Datacube, %s) (reference), the numbers those of the spells (derived), the timings those of the other boss of its race (Infestation\'s Cyclopean Parasite) (guess). Creature2 38795 '
             'has four stronger rows (66127 to 66130), which read as those for two to five players (guess): here the one row gets stronger with each further player, as every creature of these expeditions (designed)' % DATACUBE,
    leash=90.0))

# -- the event ------------------------------------------------------------------------------------------------------------------------------
e.definition = event_definition(
    EV, 'The Melting Pot (housing expedition, world 1896)',
    'derived. The objectives with their texts, counts and times are the client tables. The order follows from them and from %s: the ingredients (1893), 30 s of simmering (3288), the Sentient Soup (1894), Chef Skeech\'s '
    'taste test (3284), which ends the run (reference). 1893, 1963 (to hold off what comes out and the Skeech), 3289 (the pot not too hot) and 4390 (a recipe) are open from the '
    'start (derived): 1963 is met when the soup is full, 3289 unless the soup got too hot, 4390 by the seventh ingredient of a recipe. The last two, the event\'s two challenges, make the medal: silver wants any seven '
    'ingredients and a pot kept from overheating, gold all of that and a recipe (%s) (reference), so 3289 is in silver_needs: a soup that got too hot is bronze, whatever its recipe. Left out: 1236 to 1255 and 1267 to 1270, an older form of the event (fourteen rounds of an ingredient placed and creatures killed)' % (RUNS, PAY),
    [[1893], [3288], [1894], [3284]], succeed_with={'1893': [1963]}, counts={'1894': 1}, credit={'1894': {'kill': [38795]}}, medal='bonus', silver_needs=[3289], hold_unless_failed=[3289], omit=list(range(1236, 1256)) + list(range(1267, 1271)))
e.notes.append('Not in it: the Carrot Sproutling pet, a rare drop of 2015 that was no longer there from 2015-09-29 on (https://www.reddit.com/r/WildStar/comments/3tb2yn); the four elementals of the older form (Creature2 38817 to '
               '38820) and its Secret Spices (38807), which nobody saw there; "Dracus Segment", seen 23 times, a part of the boss\'s body that its spells bring (no spawn of its own).')

if __name__ == '__main__':
    e.write()
