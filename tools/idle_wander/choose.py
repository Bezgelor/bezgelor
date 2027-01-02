"""Which captured units wander while idle, and how far (issue 1291): by kind, from kinds.json.

A unit wanders when its kind moved about on retail (home share under MOVED) and nothing gives it a place to keep. Of a
kind part of which stood (MOVED to STOOD) the part that moved wanders, spread over each camp (`picked`). Ordinary animals on the ANIMALS list walk by our choice when no page shows their kind. Of the rest, whose kind stood or that
no page shows, about half of each camp walks by our choice too (`Rules.may`, `ours`): guards and soldiers pace at their post.
Small animals that players click, catch or kill move by our choice as well (CRITTERS, `critters`), and those that fly do so in the air.
The reasons to stand are in `Rules.stands`; `python3 -I tools/idle_wander/choose.py` prints how many units each holds back.
"""

import collections
import glob
import json
import math
import os
import re
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import around  # noqa: E402
import captured  # noqa: E402

KINDS = os.path.join(captured.HERE, 'kinds.json')
STANDS = os.path.join(captured.HERE, 'stands.json')     # who was picked and has no way to go (generate.py)
WALKS = os.path.join(captured.DATA, 'idle_wander.json')
NO_WAY, NOWHERE = 'no way to go', 'no way to go, close by neither'      # the reasons there: in the circle of its kind, and in a small one too
PROPS = os.path.join(captured.ROOT, 'apps', 'bezgelor_world', 'lib', 'bezgelor_world', 'zone', 'scene_props.ex')
SCRIPTS = os.path.join(captured.ROOT, 'apps', 'bezgelor_world', 'lib', 'bezgelor_world', 'scripts')
OPEN_WORLDS = (22, 51, 426, 870, 990, 1061, 1387)     # World.tbl type 0, flags 0, with captured units
# Places that came later, each asked by itself after all others (`elsewhere`), so that nobody else's walk changes.
FARSIDE = 1421
SIGHTED_WORLDS = (FARSIDE, 1658, 2979, 2997)       # open worlds without a capture (captured.SIGHTED): with the Northern Wastes,
                                                   # the Star-Comm Basin and the Crimson Badlands
STATION = 3460      # the station a new character may start at: an instance, whose few creatures were captured
SHUT = frozenset({FARSIDE})       # where a door leads out into a place without air, no walk goes through one (generate.py)

MOVED = 0.35        # a kind of which less than this share was seen at home moved
STOOD = 0.80        # one of which so much was seen at home stood; between the two the share that moved walks
CAMP = 40.0         # units of a name nearer to each other than this are one camp
# How far a walk goes from home. Over all the kinds that moved half of the places lie within 8 m of the captured spot; a
# circle of 10 m fits that. A kind's own circle is as much wider or narrower as its places are, within these bounds.
RADIUS, SPREAD = 10.0, 8.0
RADII = (5.0, 12.0)
ANIMALS = {
    # Ordinary animals no page shows, by Creature2 race: they walk by our choice. Left out: bosses, one of a kind,
    # perched ones, a quest's or a mission's own, creatures that are not plain animals (mutated, warped, augmented,
    # cloned), and the races whose few recorded units all stood (vulcarrions, gribbons, kurgs).
    108: ('Bloodmaul Ravager', 'Bloodsnout Bellower', 'Bloodsnout Charger', 'Bloodsnout Stalker', 'Sandstorm Heynar',
          'Voreth Fiend'),
    142: ('Razorback Cuboar',),
    155: ('Darkcavern Slank', 'Darkspire Slank', 'Darkwood Fester', 'Exocave Slank', 'Ferocious Darkspire Slank',
          'Hearty Slank', 'Larallen Slank', 'Mole Slank', 'Pesky Vermin', 'Watersniffer Slank'),
    220: ('Bloodfire Warpig', 'Corpsetusk Bull', 'Corpsetusk Squealer', 'Corpsetusk Trampler', 'Crimson Gorger'),
    278: ('Ulgar Mauler', 'Vishal-Dagh Bloodhound', 'Vishal-Dagh Howler', 'Vishal-Dagh Pup'),
}
OURS = 'our choice: animal'
OURS_HOME = 0.12      # the median home share of the 132 names that moved, kinds.json
# Our choice, not retail's: the archive shows guards, soldiers and miners at their posts 90 to 100 % of the time. Half of each
# camp walks. Who guards or fights for a side paces: a short circle, every other stop at the post.
OTHERS, POST = 'our choice: part', 'our choice: post'
HALF = 0.5
FEW = 5       # so many recorded units are a few sightings (kinds.json's `few`): no figure for a name, nor for a race
# Of the plain monsters and animals nobody recorded (no guard, no people) half of those that are left walk too: three quarters.
NO_EVIDENCE = 'no evidence of its kind'
# Creatures for a group that walk although they are stronger than SOLO: read by hand. Not on the list: bosses ([BAM] in their row), the
# war machines that guard a capital, and what works or lies at its spot.
GROUPS = frozenset({
    'Corrupted Keeper', 'Corrupted Thought-Blaster', 'Dreadsiege Keeper', 'Dreadsiege Tormentor', 'Fetid Glider', 'Gusthollow Butcher',
    'Gusthollow Rustler', 'Mawborn Crawler', 'Plushpeak Blademaster', 'Plushpeak Sentinel', 'Plushpeak Skymaiden', 'Plushpeak Striker',
    'Plushpeak Windwarden'})
# Small animals that would stand by the rules only because players click, catch or kill them, or because a row or a number in a
# script reads as if they were a thing: picked by hand, each looked at. A click stops one (not a RESTLESS one) for 10 s, so it can be caught. Not on the
# list, for they wait for help or are part of a scene: the frozen ones of Whitevale (19950, 22764), the singed ones of Emberwood (30654,
# 30664, 30666), the Darkwhisper and the hypnotized Jabbits (33885, 31562), a jabbit to sedate as bait (50529, 51151), splorgs to tie dynamite
# to (49558) or that a pack is fed with (29766, 45344, 48027), and the Lost Rowsdowers (45892), which a scan does not stop.
CRITTER, FLYER = 'our choice: critter', 'our choice: flyer'
# Hardly ever at rest, in a short circle: read off the frames of a retail recording (docs/design/designed-values.md).
RESTLESS = 'our choice: restless'
CRITTERS = {
    28977: FLYER,       # Everstar Flitterfly: caught by running through it (Flitterfly Chaser)
    43264: CRITTER, 49282: CRITTER, 39998: CRITTER,     # Celestial Vind, Sylvan Glade Vind
    31054: RESTLESS,    # Suspicious Bush (Wandering): somebody walks about in it (quest 6625)
    65448: CRITTER,     # Lively Jabbit
    46459: CRITTER,     # Jacked Jabbit (the number in a script is a place)
    61758: CRITTER,     # Harmonious Jabbit: to kill (quest 9526)
    9614: OURS,         # Swifthart Calf (the number in a script is a quest)
    24066: CRITTER,     # Outbreak Squirg: to capture (quests 5706, 5726)
    32882: OURS,        # Rowsdower of the Tanglewood Grove: to round up (quest 7000)
}
# Creatures without a model row take their speed from their look (`lookers`). These would walk by it and stand: read by hand, in doubt
# they stand.
LOOK_STANDS = frozenset({
    30057, 52367, 46394, 65326,             # an antenna, the Elderoot's tentacles (no walk in either model), a hazard, a prop
    31561, 31562, 30808, 59261,             # hypnotized, a test subject, miners caught in a cyclone
    27490, 27491, 46983, 46984, 36847, 36848,       # the famished, the lost and the survivors
    29766, 45344, 48027, 48029,             # splorgs that a pack is fed with
    31431, 62672, 36031,                    # players ring a bell at them, throw eggs at them or scan them
    34563, 45435, 47561, 60078, 74814, 75925, 75992,        # one of a kind by name, two of them vendors
    47705, 47709, 48015, 48016, 48018, 46592, 59218, 59220, 67981, 67983,   # vagrants, petitioners, onlookers and hecklers
    27386, 34540, 45246, 47564, 47565, 32008, 51154,        # a courier, a scene's guard, hounds at a side, tenders at their plants, a film's own
    31033, 51570,                           # a mechanic, a technician
    # What the client plays for them while they rest (Creature2.creature2ActionSetId), or we send with them (creature_visual_effects.json):
    62722, 40629, 59190,                    # kneel at their work, or cast without end
    62379, 62724, 34541, 51567, 54325, 54332,       # talk
    40618, 47183,                           # carry a tank, a crate
    47976, 47979, 47980, 40630, 50875,      # onlookers in a court, a barfly, a soldier at an officer's speech
    40621, 59263})                          # drills recruits; stood stunned whenever it was seen
# Our choice again, after all others (`people`): the people who still stand, for a place reads as alive by its people. Of a camp whose people
# may walk three quarters do, of a kind that was seen under its own name, or that starts no fights, as many as were seen moving, half at the
# least. One with a name of their own, whom nobody comes to, takes a few steps round the place.
NAMED = 'our choice: named'
CLOSE_BY = 4.0              # people who find no way in their circle are tried in one of so many metres (generate.py)
THREE_QUARTERS = 0.75
PEOPLE_CROWD = 40           # so many people may walk in sight of one place, however many animals do
# Last of all (`fuller`): the limits above are this project's caution, not the client's. With everybody counted once so many may walk in sight of one
# place, of which animals and monsters leave room for PEOPLE_CROWD people.
FULL = 150
CLOSE = 'our choice: close'     # who has no way to go in the circle of its kind gets one of CLOSE_BY metres
# People for whom the client plays something while they rest (Creature2.creature2ActionSetId), or to whom we give it
# (creature_visual_effects.json): read by hand, they stand.
AT_REST = frozenset({
    10765, 10768, 18708, 48642, 20074,      # sit, sleep, float in a stasis
    12658, 47697, 54050,                    # dance, point and beckon
    47652, 47599, 40619, 47181,             # carry something
    17623, 27457, 51111, 22015, 20694,      # shoot, take aim or hold a guard up
    41287, 20005, 40651, 40539,             # talk without end
    34557, 17057, 17058, 17060, 29922})     # kneel, wounded or in tears
# Read by hand after all passes, and asked after them (`Rules.by_hand`): they stand, whichever pass chose them, and nobody else walks for them.
STILL = frozenset({
    28023, 45002, 29448,                    # quest givers by their row, though it names no quest; a guard of a sickbay
    23307, 10845, 10846, 12658, 38606,      # crouch, dance, or strike a pose at rest
    22076, 49586, 30482, 46284,             # sit; perched birds
    26326, 26630, 27311, 32901, 30055, 26549, 32858, 33821,  # lie on the ground until somebody comes near
    17055,                                  # lies wounded
    38973, 38974, 38976, 38978, 38981, 40102, 40104, 40110,      # wear the sign of the injured; the others of their field lie wounded
    24168, 37858,                           # wait below the ground
    27465, 30374, 31931, 38609, 29540,      # hold a spell or hover at it
    40161, 51153, 52228,                    # at work on their knees, stunned or caught
    47936, 47850, 59435,                    # carries a crate, digs in the trash, points at something
    18710, 20075, 47167,                    # an effect of their own (creature_visual_effects.json) holds them at a desk, on a chair, at aim
    41288, 40546, 40547, 40617, 54326,      # listens to one who talks without end; before a receptionist, servants, a sales desk
    58947, 58949, 58955, 58958, 58960,      # two talks of three
    22511, 15589,                           # a rifleman of a line, a weapons trainer
    27679,                                  # sits, eats and drinks nearly all the time it was seen
    45584, 45585, 47999, 48000, 29947, 29949, 37359, 37360, 69376, 69377, 30701, 30699, 51129,       # in a talk of two
    *range(54824, 54830), *range(54834, 54846), *range(54850, 54856)})     # the squirg's soldiers in The Defile (squirg_attack.ex names the ranges)
# The same for one of a kind at its place (world, x, z).
STAYS = frozenset({
    (51, 4617.5, -2539.0), (51, 4648.3, -2522.4), (51, 3800.5, -3919.2), (51, 4725.4, -2217.2), (51, 4726.5, -2216.8),
    (51, 4258.1, -2384.0),                                                  # sits on a chair
    (51, 4210.2, -1678.6), (51, 4308.9, -1555.6),                           # listens to one who talks without end; in a talk of three
    (22, -3469.3, -3746.1), (22, -3348.5, -3719.7), (22, -3493.1, -3226.1),      # in a talk of two
    (51, 2520.0, -1352.6), (51, 2530.4, -1340.5), (51, 2571.3, -1373.9),    # in a cage
    (51, 3211.7, -4211.1), (51, 1158.7, 179.1),                             # over a captive, in a brawl
    (51, 4379.7, -4291.1), (51, 4503.3, -3593.5), (51, 4772.2, -3759.2),    # perched
    (990, -69.5, -3515.6), (990, -41.9, -3511.9), (990, -49.1, -3516.4),    # a stampede that harms who is in its way
    (22, 2432.7, -2866.1), (22, 2393.2, -2636.4),                           # at terminals
    (22, 1219.4, -3130.8), (22, 1277.0, -3128.5), (22, 1241.7, -3126.9), (22, 1245.0, -3129.2),      # in a talk of two
    (22, 1218.7, -3189.3), (22, 1238.8, -3186.5), (22, 1242.7, -3189.1),
    (426, 4191.7, -5681.2),                                                 # at work by an effect of its own
    (1061, 2494.6, -197.4), (1061, 2342.5, -332.7), (1061, 2467.7, -198.8), (1061, 2343.0, -319.5),      # in a staged fight
    (990, 95.4, -3414.8), (990, 270.6, -3501.6),
    (51, 2149.5, 868.2), (51, 4072.1, -3339.1), (51, 4104.6, -3398.0),      # over a captive
    (51, 5134.1, -1985.8), (51, 5135.7, -1984.2),                           # round a foreman
    (22, 1222.1, -3128.2), (22, 1273.4, -3126.1), (990, -557.5, -3270.0),   # in a talk of two
    (51, 5986.2, -2676.5), (426, 4449.6, -5270.1),                          # before a hurt animal, a database
    (22, 1005.4, -4010.2),                                                  # its only ways lead more than 4 m down from its rock
    (22, -5949.3, -1486.7), (22, -5922.3, -1499.4), (22, -5918.8, -1629.0), (22, -5925.5, -1520.8), (22, -5799.9, -1636.1),
    (22, -5331.8, -1127.0),                                                 # stir a pot
    (51, 2336.4, -2836.2), (51, 2607.1, -2787.8), (51, 2343.1, -3111.6), (51, 2372.2, -3279.6), (51, 2551.3, -3016.1),     # at a forge, a blade
    (1421, 3075.0, -6248.0), (2997, -22401.0, -28429.0),                    # their walk comes near where the dead wake at a Holo-Crypt
    # The Kinetic Enhancement Lab's middle room: a recording of the live game (https://www.youtube.com/watch?v=ZkX6_zUPNNc&t=538, 8:58 to
    # 13:26) shows on its minimap who keeps the place. The Augmented of the four corners do:
    (1658, -28745.0, -29640.0), (1658, -28734.0, -29602.0), (1658, -28691.0, -29650.0), (1658, -28692.0, -29601.0),
    # and so do the robot beside each of them, the Watchers and the Enhancer in the south, and six of the eight Guardians, by the walls.
    # (The other two walk: (-28747, -29576) in the south-west, (-28675, -29590) in the east.)
    (1658, -28742.0, -29646.0), (1658, -28736.0, -29600.0), (1658, -28695.0, -29653.0), (1658, -28696.0, -29602.0),
    (1658, -28775.0, -29568.0), (1658, -28773.0, -29571.0), (1658, -28772.0, -29569.0), (1658, -28719.0, -29570.0), (1658, -28714.0, -29565.0),
    (1658, -28714.0, -29559.0), (1658, -28674.0, -29558.0), (1658, -28672.0, -29564.0), (1658, -28671.0, -29555.0),
    (1658, -28786.0, -29596.0), (1658, -28786.0, -29631.0), (1658, -28774.0, -29676.0), (1658, -28667.0, -29668.0), (1658, -28653.0, -29630.0),
    (1658, -28650.0, -29591.0)})
# The capital cities, Illium and Thayd: world, the middle (x, z) and how far they reach. All of the plain people in them who may walk do (`citizens`).
CITIES = ((22, -3185.0, -948.0, 640.0), (51, 4080.0, -2010.0, 560.0))
# A number of four to six digits in a script (4000 or 40_000), but no part of a decimal, as in a coordinate; or a range of two such numbers.
NUMBER = re.compile(r'(?<!\w)(?<!\d\.)(\d{1,3}(?:_\d{3})+|\d{4,6})(?:\.\.(\d{1,3}(?:_\d{3})+|\d{4,6}))?(?!\w|\.\d)')
LONGEST = 100               # a range of more numbers is no list of creatures but a span of time: its two ends count
# What stands before a number that is not a creature's; the second only in code, for in a comment `quest:` may end a sentence.
OTHER_THAN = re.compile(r'\b(?:Spell4s?|WorldLocation2|Quest2|Spline2|[Pp]rerequisite|[Aa]chievement|LocalizedText|\w+_ms:?)\s+$')
KEYED = re.compile(r'\b(?:spell|quest):\s+$')
ANY_NUMBER = re.compile(r'(?<!\d\.)\b(?:\d{1,3}(?:_\d{3})+|\d{4,6})\b')        # not the digits behind a decimal point
PROSE = re.compile(r'""".*?(?:"""|\Z)|@\w*doc\s+"(?!"")(?:[^"\\]|\\.)*"|#(?!\{)[^\n]*', re.S)       # the docs and the comments of a script
# The numbers of which that can't be told, each read by hand in the scripts named: not a creature there. In any other script they count.
MISREAD = {
    46286: ('a spell', 'when_cubigs_fly'), 46279: ('a spell', 'explorer_trailblazing'), 31098: ('a spell', 'citizen_concerns'),
    44518: ('a spell', 'bot_workshop'), 46356: ('a spell', 'limbo_infomatrix'), 39857: ('a spell', 'walatiki_temple'),
    26778: ('a spell', 'crowd'), 35914: ('a spell', 'rage_logic_vents'), 38231: ('a spell', 'anti_air_support'),
    34578: ('a spell', 'outpost_m13_asteroids'), 40797: ('a spell', 'metal_maw'), 45104: ('a spell', 'maelstrom_authority'),
    52014: ('a spell', 'ruins_of_kel_voreth'), 52413: ('a spell', 'controls'), 50298: ('a spell', 'everstar_radioactive_pools'),
    35409: ('a spell', 'firefighting'), 47275: ('a spell', 'the_strain'),
    43610: ('a spell', 'sanctuary_of_the_swordmaiden'), 44851: ('a spell', 'plug_bars', 'tiki_lounge'), 41503: ('a spell', 'octog'),
    9596: ('a quest', 'squirg_attack'), 9597: ('a quest', 'squirg_attack'), 9615: ('a quest', 'rose_forgotten'),
    26000: ('a time', 'calmwater_ritual', 'evasive_maneuvers', 'exo_lab_14_purifiers'),
    34000: ('a time', 'avras_lair_rooms', 'evasive_maneuvers'), 35000: ('a time', 'hut_hut'),
    24136: ('a place', 'gloomclaw'), 24138: ('a place', 'gloomclaw'), 24139: ('a place', 'gloomclaw'), 24140: ('a place', 'gloomclaw'),
    24141: ('a place', 'gloomclaw'), 26043: ('a place', 'caretaker_showdown'), 44680: ('a place', 'phagetech_prototypes'),
    44681: ('a place', 'phagetech_prototypes'), 10529: ('a path', 'leave_no_man_behind'), 13734: ('a path', 'dawngrazer_stampede'),
    12842: ('a quest step', 'caretaker_showdown'), 30327: ('a look', 'protogames_academy'), 9170: ('an outfit', 'leave_no_man_behind'),
    9603: ('the shape of a telegraph', 'dreamspore'), 34215: ('a visual effect', 'side_effects')}
# Healthy people a quest or a path uses, read by hand: a click, a talk and a use stop them for 10 s (`Zone.Creatures.hold_wander/3`), as the
# small animals. Who is wounded, sick, held or enslaved, who tends or digs, whom a script names, and whom only some players see
# (Clearfield's farmers) stand.
USABLE = frozenset({
    53063, 20453, 35621, 31973,             # guards of Bloodfire, Tremor Ridge and Woodhaven: they give directions
    20186, 32932, 32933,                    # Snowfade Wood Watcher (reports), Sylvan Explorer (to recruit)
    37713, 37727, 39026})                   # Greenfield Estate Farmer (taxes)
# Who keeps the place by the row's description though the name does not say so; and of those with a name of their own, who has a part in a
# quest, a mission, an achievement or an event, is there to fight, or serves, speaks or judges at a place.
HOLDS = re.compile(r'\b(drinker|barfly|drunk|shooting range|trainer|judgement|stationary|hotf|se14)\b', re.I)
ALONE = re.compile(r'\b(quest\w*|[qma]\d{3,4}|t7428|pe\d+|\w+ cbc|target|giver|\w*missions?|taxi|vendor|manager|bartender|curator|speech|'
                   r'rep conversion|gatekeeper|leader|cannoneer|gravestone|smithy|handler|cluster|shiphand|port authority|talking|'
                   r'explorer relic hunt.*|peddler|custodian|airman|paramour|training hut|soldier npc|explorer npc|spaceport|satcom|'
                   r'artifact weapons|adventure hub|trial of devotion|maggs s maimers|stub|instructor|d\d m?f?\w*|meleedps|rangeddps)\b', re.I)
# Birds over Greenfield Estate that the animals on the ground there leave no room for: they fly all the same, by our choice.
BIRDS = frozenset({24108, 24109})           # Ripbeak Slayer, Ripbeak Skyhunter
# Those of the places that came later who stand: read by hand, in doubt they stand.
LATE_STANDS = frozenset({
    75049,                      # at the starting station: a soldier everybody meets
    # Placed by hand:
    30600, 20996,               # who lies in ambush, a robot that is gone when its fight is over
    17638, 17640, 17642, 17643, 17644, 17659, 17720, 17729, 17747, 17760, 17779, 17780, 17781,      # the bullies who stand about in a town
    *range(23522, 23527),       # the cowards (they cower)
    53464, 22128,               # two whom the client has do something
    # On Farside. Where nobody was captured there are no emotes to tell who is busy, and a sighting may be of something that only came for a
    # moment:
    32538, 28423,               # an asteroid, an invisible unit that announces a battle suit
    50149, 50803,               # a hologram of Commander Durek, an officer of a dungeon's scene
    52234, 52554, 63262, 46321,     # what a spell or a creature calls (Fusing Fraz, Flamekin, Picket Automaton, Eldan Probe Construct)
    32100, 40001, 38713, 14515,     # a quest's follower, two that charge in a holdout, a robot of a holdout's room
    54730, 54649, 44518,        # one who drills, those who cut up scrap, those who work a flame thrower
    54639, 54657, 54654,        # a drill sergeant, two in a talk
    43657, 43631, 43630, 43656, 45222,      # what settlers build brings them, a beach bum
    44467, 44167, 38250,        # the damaged constructs that play one loop, the sunbathing longtooths, a boulderback (they lie dug in)
    # In the Northern Wastes, the Star-Comm Basin and the Crimson Badlands:
    61479, 34133, 57224,        # an eyestalk a boss calls, a freed prisoner, a hologram of a parrot
    33978, 56123,               # ghosts and a trainee whom the client has do something
    59718, 68376, 59461, 59112,     # a driver, a herald, and who works at a machine
    34265,                      # bows for as long as it stands (its action set, 1229)
    # On Farside:
    11704, 39455,               # an effect of their own (creature_visual_effects.json) keeps them at work, or casting
    19995})                     # the Exile Explorers of Tanglevine Village: very likely the captives of quest 7732
FIGURES = {CLOSE: {'home': OURS_HOME, 'units': 0, 'radius': CLOSE_BY}, NAMED: {'home': 0.5, 'units': 0, 'radius': 5.0}, OURS: {'home': OURS_HOME, 'units': 0}, OTHERS: {'home': OURS_HOME, 'units': 0},
           POST: {'home': 0.5, 'units': 0, 'radius': 5.5}, CRITTER: {'home': OURS_HOME, 'units': 0},
           FLYER: {'home': OURS_HOME, 'units': 0, 'radius': 6.0}, RESTLESS: {'home': OURS_HOME, 'units': 0, 'radius': 5.0}}
# Our choice: the critters and flyers among the CRITTERS (not the two of the kind OURS) and all jabbits scurry: short rests, and faster than their model's walk (creature_wander.ex).
QUICK = re.compile(r'^(%s|%s|race 259|(.* )?jabbit)$' % (CRITTER, FLYER))
PAIR = 14.0           # the two sides of a gate: of two posts nearer to each other than this one stays
SIGHT, CROWD = 200.0, 80    # our choice adds no walker where so many are within sight of one place
ROW, ALIKE = 8.0, 0.175     # a parade: evenly spaced, no wider than this, facing alike (radians)
SOLO = 5              # Creature2Difficulty ids over this are bosses and groups' creatures

GIVEN = ['questId%s%02d' % (k, i) for k in ('Given', 'Receive') for i in range(25)]
PRESSED = ['spell4IdActivate%02d' % i for i in range(4)] + ['localizedTextIdActivateSpellText', 'gossipSetId']
POSES = ['modelSequenceIdAnimationPriority%02d' % i for i in range(5)]     # an animation of its own in place of plain standing
USED = PRESSED + ['taxiNodeId', 'bindPointId', 'instancePortalId', 'datacubeId', 'datacubeVolumeId', 'tradeSkillIdStation',
                  'tradeSkillIdTrainer', 'trainerClassIdMask', 'unitVehicleId', 'tradeskillHarvestingInfoId',
                  'genericStringGroupsIdInteractContext']
# A gossip set is no use: a line or two, said when a player comes near or clicks. By our choice such a unit walks (a click stops
# it), unless the lines are a quest's: at least half of them wait for one (Prerequisite types: a quest's state, a step active, a step done).
LINES, QUEST_LINES = 'gossipSetId', {6, 43, 68}
# Two crawlers in the staged battle of Grimvault's Tract 1.2: a soldier 2.6 m from each looks straight at it (world, x, z).
FOUGHT = frozenset({(1061, 2438.8, -122.6), (1061, 2497.2, -196.9)})
PLACES = {38976, 44886}     # numbers in scripts that are places (WorldLocation2), not the guards with the same ids
ASKED_THE_WAY = 0x800000    # Creature2.activationFlags of the city guards alone; any other of these flags is a use (a bank, an auction)
DEAD, THING = 0x100, 0xaf   # Creature2.uiFlags: the client draws it dead, or as an object
ASLEEP = 6523       # VisualEffect: the green Zs over a sleeper
COLUMNS = ['localizedTextIdName', 'unitRaceId', 'description', 'creature2ModelInfoId', 'creature2DisplayGroupId', 'creature2ArcheTypeId', 'modelScale',
           'prerequisiteIdVisibility', 'prerequisiteIdAnimState', 'aimYawConstraint', 'flags', 'CreationTypeEnum',
           'factionId', 'creature2DifficultyId', 'uiFlags', 'activationFlags', 'questAnimStateId'] + GIVEN + USED + POSES
# Emotes that hold a creature where it is: it kneels at work or at someone's side, lies hurt, stunned or lifeless,
# cowers, weeps, dances, channels a cast, or strikes at something.
BOUND = {42, 79, 51, 84, 102, 98, 99, 100, 246, 59, 217, 46, 259, 261, 40, 92, 52, 198, 91, 166, 420, 422, 423,
         47, 48, 68, 149, 224, 236, 249, 287, 41, 44, 197, 206, 222, 355}
# For our choice alone: asleep, or drinking; and the people who work at something in front of them.
RESTING, WORKING = {36, 82, 242, 254, 114, 381}, {35, 66, 104, 210, 235, 248}
# Races besides PEOPLE that work with their hands or tools: murgh, moodies, pell, skeech, falkrin, raiders and robots.
HANDS = {5, 34, 62, 84, 85, 87, 95, 111, 119, 148, 178, 184, 188, 189, 198, 299, *range(204, 213), 275, 276, 277}
ROOTED = {61}       # stemdragons: plants
OBJECT = 29         # Creature2ArcheType of objects
SWIMMER, HOVERS = 0x200, 0x1000     # Creature2.flags
# Swimmers whose models have no walk, only a swim, and that were captured in the sea, which the map files don't hold (README.md): Longsnouts, Hookjaws,
# Coastal Hunters, Shellarks, Chaars, Medusas and Piranhas. (More models have no walk; those of them that walk were captured in water the map knows.)
FISH = frozenset({9608, 9609, 19249, 19879, 19885, 22610, 22611, 26045, 34811, 34964, 50812})
# Units that stand whatever their race did: the archive has people of these trades at their posts (90 to 100 %).
POSTED = re.compile(r'\b(guards?|guardsman|soldiers?|troopers?|sentry|sentries|sentinel|miners?|lookout|watchman|gunner|'
                    r'marine|officer|captain|commander|sergeant|merchant|vendor|trader|citizen|patron|turret|security\w*)\b', re.I)
# Units that are held, kept or hurt, or that another one leads, by their name or their row's description.
HELD = re.compile(r'\b(corpse|dead|deceased|slain|dying|captives?|captured|prisoners?|imprisoned|kidnapped|hostage|caged|'
                  r'chained|shackled|tied|leashed|tethered|trapped|tamed?|companion|pets?|mounts?|broken|disabled|'
                  r'deactivated|inactive|dormant|offline|frozen|petrified|sleeping|asleep|unconscious|stunned|resting|wounded|'
                  r'injured|hurt|crippled|kneeling|praying|worshipping|sitting|seated|cower(?:ing)?|crying|begging|dancing|statue|'
                  r'corralled|stolen|trained|vignettes?|combat flavor|invisible|trigger|dummy)\b', re.I)
# Units that stand although part of their kind moved. Those who fight for one of the two sides (the Creature2 faction of its
# people) keep their posts like the guards; CIVIL names the other people of the sides.
PEOPLE = {*range(69, 82), 272, 273}
EFFECTS = {37, 270}     # the races of invisible units and of effects: weather, puddles, traps, crystals
SIDES = {170, 171}
CIVIL = re.compile(r'\b(deadrock|sunderstone|poxbrew|darkpool|hivestrike|alchemists?|black hoods|explorer|researcher|scientist|'
                   r'assistant|justice|ranch hand|mechanic|acolyte|surveyor)\b', re.I)
RANKS = re.compile(r'\b(recruit|legionnaire|rifleman|sniper|sharpshot|sharpshooter|deadeye|pistolier|militia|infantry|cadet|'
                   r'commando|general|centurion|vanguard|dragoon|trabant|legion|battalion|squad|patrol|defender|protector|'
                   r'warden|overseer|supervisor|enforcer|throneguard|medic|pilot|digger|settler|traveler|refugee|porter|'
                   r'gossiper|mercenary arkos)\b', re.I)
PLACED = re.compile(r'\b(birther|hatcher|queen|empress|energy field|memory core|torrent|projection|sacrifice|employee|salesman|'
                    r'machinist|coordinator|caravan rider|scorchwing \w+|compliant deadrock inmate)$|'
                    r'\b(burrow\w*|hoverboard|stranded|distressed|gossip)\b', re.I)
# For our choice. TRADES stay at their stand whatever else walks; GUARDS and RANKS pace.
TRADES = re.compile(r'\b(merchant|vendor|trader|patron|turret|employee|salesman|machinist|coordinator|dispenser|gambler|drunk|'
                    r'drunkard|valet|loader|dockhand|laborer|farmhand|pilot|forger|chainforger|bladesmith|sniper|gossip\w*|quiggles|consort|'
                    r'supervisor|administrator|specialist|supply handler|mechanic|technician|inmate|spectator|convert)\b', re.I)
GUARDS = re.compile(r'\b(guards?|guardsman|soldiers?|troopers?|sentry|sentries|sentinel|lookout|watchman|gunner|marine|officer|'
                    r'captain|commander|sergeant|security\w*|watcher|keeper)\b', re.I)
# The Guardsmen of Thayd and Illium (there Radiant's too) stand close to curbs and walls. Their models' hit radius (1.2 m, an
# Aurin's as a Granok's) is no measure of a body: their own walks take this half width instead (`Rules.width`).
CITY, SLIM = re.compile(r'(thayd|illium|radiant) guardsman\b', re.I), 0.4
# Of the group ranks only these walk; and those of a town or a camp who are no fighters stroll, they don't pace.
WATCH = re.compile(r'\b(guards?|guardsman|soldiers?|troopers?|security\w*)\b', re.I)
FOLK = re.compile(r'\b(citizen|villager|settler|refugee|travell?er|porter|researcher|scientist|analyst|engineer|technician|'
                  r'biotech|microchemist|chemist|medic|digger|miner|farmer|rancher|constructor|off-duty .*|'
                  r'visitor|dweller|worker|servant|personnel|physician|physicist|excavator|cryptographer|archaeologist)\b', re.I)
# Things and effects by the body the client draws (Creature2DisplayInfo.assetPath: the invisible man, props, dust devils,
# vegetables; the extracted tables leave the path out), and creatures that are held, fed on or at rest by their name.
THINGS = re.compile(r'\b(invis|invisible)\b|\b(ice blizzard|lightning strike|strain spike|strain mine|strain heart|fungal spore|'
                    r'musty spore|snap trap|falling rock|rolling earth|crystallized water|small dust storm twister|galeras sprout|'
                    r'eldan security beam( projector)?|corruption puddle|(primal|aberrant) (blaze|torrent|geode|vortex)|aberrant byte|'
                    r'cartel slaver shack|exile mortar|wheel barrow|protostar coring drill|external memory core|bound life|'
                    r'primal sacrifice|sacrificial warpig|earthbound life-essence|hibernating \w+|decommissioned .*|wiped .*|'
                    r'cartel slave|distressed .*|stranded .*|firing squad member|\w*slaves?(?! master)|unacclimated .*|warm-weather .*|clone of stormtalon|grancor\'s cage|daggerbeak\'s phalanx|doomtide converts|.* projection|.* hologram)\b', re.I)
# Of a staged fight, a rare's or a boss's company, and a boss of a group, by the row's description.
STAGED = re.compile(r'\b(attacking|fighting|endless combat|battlefield|flavor combat|facade|bam|boss|rare)\b', re.I)
TALK, TALK_GROUP, INTERACT = 3, 18, {12, 28}     # QuestObjective types: talk to it; free it, hold it, tame it


def ints(o, key, out):
    """Every integer under a key named `key` anywhere in `o`."""
    if isinstance(o, dict):
        for k, v in o.items():
            if k == key:
                out.update(x for x in (v if isinstance(v, list) else [v]) if isinstance(x, int))
            ints(v, key, out)
    elif isinstance(o, list):
        for v in o:
            ints(v, key, out)
    return out


def numbers_in(text):
    """Every number in a script that may be an id, whatever it names."""
    return {int(n.replace('_', '')) for n in ANY_NUMBER.findall(text)}


def creatures_in(text, script):
    """The numbers in the text of a script that may be creatures: all but those said to be something else, there or in MISREAD."""
    found, prose = set(), [m.span() for m in PROSE.finditer(text)]
    for m in NUMBER.finditer(text):
        before = text[max(0, m.start() - 40):m.start()]
        if OTHER_THAN.search(before) or KEYED.search(before) and not any(a <= m.start() < b for a, b in prose):
            continue
        ends = [int(n.replace('_', '')) for n in m.groups() if n]
        found.update(range(ends[0], ends[-1] + 1) if 0 <= ends[-1] - ends[0] < LONGEST else ends)
    return {n for n in found if script not in MISREAD.get(n, ())[1:]}


class Rules:
    camps = ()          # (camp, those of it that were picked and seated, its kind of our choice or None)
    meant = frozenset()         # the numbers in scripts that may be creatures, those within a range too (`creatures_in`)
    chose = {}          # id of a unit that walks by our choice besides the animals: its kind (`ours`)
    parades = None
    joined, single = (), frozenset()
    plays = {}
    lifeless = asleep = talking = audience = told = slim = watching = frozenset()
    looks, by_look = {}, False      # what the looks say of those whose row names no model (captured.looks), and whether it counts yet (`lookers`)

    def __init__(self, table, units, objects=()):
        """`units`: the captured creatures everywhere; `objects`: every captured unit of the open worlds, the objects too."""
        self.table, self.units = table, units
        self.named = collections.Counter(u['name'] for u in units)
        self.squaring = {id(units[i]) for i in around.staged(units)}
        self.ringed = {id(units[i]) for i in around.ringed(units)}
        self.company = {id(units[i]) for i in around.beside(units, self.gives)}
        self.factions, self.races = around.Factions(), None
        with open(KINDS) as f:
            self.kinds = json.load(f)
        self.walk = {m['ID']: m for m in captured.rows(
            'Creature2ModelInfo.json', ('ID', 'walkLand', 'walkAir', 'walkHover', 'hitRadius', 'scale'))}
        self.looks = captured.looks(table)
        self.scripted, self.meant = set(), set()
        for path in glob.glob(os.path.join(SCRIPTS, '**', '*.ex'), recursive=True):
            with open(path) as f:
                text = f.read()
            self.scripted |= numbers_in(text)
            self.meant |= creatures_in(text, os.path.splitext(os.path.basename(path))[0])
        self.staged = {int(i) for i in captured.load('creature_rest_cycles.json')['creature_rest_cycles']}
        self.staged |= ints(captured.load('escort_routes.json'), 'creature_id', set())
        self.vendors = ints(captured.load('npc_vendors.json'), 'creature_id', set())
        self.sold_at = {(v['world_id'], *(round(p, 1) for p in v['position']))
                        for v in captured.load('entity_vendors.json')['entity_vendors']}
        # Who was put where a player can use it stands, with all of its creature; who only hung in the air stays what it was (`captured.lowered`).
        self.moved = ints([m for m in captured.load('designed_spawn_moves.json')['moves'] if not m.get('one_unit')], 'creature_id', set())
        self.plays = {int(i): e['emotes'] for i, e in
                      captured.load('creature_ambient_emotes.json')['creature_ambient_emotes'].items()}
        self.lifeless = self._lifeless()
        self.asleep = {int(i) for i, effects in
                       captured.load('creature_visual_effects.json')['creature_visual_effects'].items() if ASLEEP in effects}
        self.talking = {id(units[i]) for i in around.talking(units, PEOPLE)}
        self.audience = around.audience(units, objects)
        self.told = self._told()
        self.slim = {u['creature'] for u in units if u['race'] in PEOPLE and CITY.match(u['name'])}
        self.asked = self._asked()
        self.attending = around.attending(units, [u for u in objects if self.scene(u)])
        self.watching = around.attending(units, [u for u in objects if self.scene(u, lines=False)])

    def join(self, units, objects):
        """More units to ask about; `objects`: everything there, those units and the objects too. What the kinds did (`mixed`) still comes
        from the captured ones alone."""
        there = [u for u in objects if not u['type']]
        self.single = {(u['world_id'], u['creature_id']) for u in captured.load('single_units.json')['units']}
        self.named += collections.Counter(u['name'] for u in units if not u.get('counted'))
        self.squaring |= {id(there[i]) for i in around.staged(there)}
        self.ringed |= {id(there[i]) for i in around.ringed(there)}
        self.company |= {id(there[i]) for i in around.beside(there, self.gives)}
        self.talking |= {id(there[i]) for i in around.talking(there, PEOPLE)}
        self.audience |= around.audience(units, objects)
        self.attending |= around.attending(units, [u for u in objects if self.scene(u)])
        self.watching |= around.attending(units, [u for u in objects if self.scene(u, lines=False)])
        self.parades = (parades(self.units) if self.parades is None else self.parades) | parades(there)
        self.joined = [*self.joined, there]         # (the sets above hold their ids)

    @staticmethod
    def _lifeless():
        """The creatures the server knows as drawn dead or as things: the designed passive list (`Zone.SceneProps`)."""
        with open(PROPS) as f:
            text = f.read()
        text = text[text.index('@passive MapSet.new('):]
        text = re.sub(r'#.*', '', text[:text.index('\n           )')])
        return {int(n.replace('_', '')) for n in re.findall(r'\d[\d_]*', text)}

    @staticmethod
    def _told():
        """The gossip sets at least half of whose lines wait for a quest."""
        rows = {p['ID']: p for p in captured.rows('prerequisites.json')}

        def types(i, seen=()):
            row = rows.get(i)
            if not row or i in seen:
                return set()
            parts = [(row['prerequisiteTypeId%d' % k], row['objectId%d' % k]) for k in range(3)]
            return {t for t, _ in parts if t} | {t for kind, o in parts if kind == 11 for t in types(o, (*seen, i))}
        lines, of = collections.Counter(), collections.Counter()
        for entry in captured.rows('gossip_entries.json'):
            lines[entry['gossipSetId']] += 1
            of[entry['gossipSetId']] += bool(types(entry['prerequisiteId']) & QUEST_LINES)
        return {i for i, n in lines.items() if 2 * of[i] >= n}

    def _asked(self):
        """The creatures a quest step has the player talk to or interact with. Those to press have an activate spell or
        text of their own (USED); those of a kill, a drop or an item used on them may walk."""
        groups = {g['ID']: g for g in captured.rows('TargetGroup.json')}

        def members(i, seen=()):
            g = groups.get(i)
            if not g or i in seen:
                return set()
            data = [g['data%d' % k] for k in range(7) if g.get('data%d' % k)]
            if g['type'] in (10, 11):
                return set().union(*(members(d, (*seen, i)) for d in data)) if data else set()
            return set(data) if g['type'] in (1, 9) else set()
        out = set()
        for o in captured.rows('quest_objectives.json'):
            if o['type'] == TALK:
                out |= {o['data']}
            if o['type'] == TALK_GROUP:
                out |= members(o['data'])
            if o['type'] in INTERACT or o['type'] in (TALK, TALK_GROUP) and not o['data']:
                out |= members(o['targetGroupIdRewardPane'])
        return out

    def kind(self, unit):
        """(what it is called in kinds.json, its figures) or None: the name when it was seen often enough, else the race;
        a name on the ANIMALS list without figures walks by our choice, else None. One of `ours` has the kind of our choice."""
        if id(unit) in self.chose:
            return self.chose[id(unit)], FIGURES[self.chose[id(unit)]]
        k = self.kinds['names'].get(unit['name'].lower())
        if k:
            return unit['name'].lower(), k
        k = self.kinds['races'].get(str(unit['race']))
        if k:
            return 'race %d' % unit['race'], k
        if unit['name'] in ANIMALS.get(unit['race'], ()):
            return OURS, FIGURES[OURS]
        return None

    def home(self, unit):
        """The share of its kind that was seen at home: when only its race has a figure, that of its name's few sightings if
        that is higher."""
        what, k = self.kind(unit)
        few = self.kinds['few'].get(unit['name'].lower()) if what.startswith('race ') else None
        return max(k['home'], few['home'] if few else 0.0)

    def share(self, unit):
        """The share of units like this one that walk: all of a kind that moved, none of one that stood, else the part of it
        that was not seen at home. A race of which as many units stood as moved is such a kind too."""
        home = self.home(unit)
        if home >= STOOD:
            return 0.0
        by_race = self.kind(unit)[0].startswith('race ')
        return 1.0 if home < MOVED and not (by_race and self.mixed(unit['race'])) else 1 - max(home, 0.0)

    def mixed(self, race):
        """Did at least as many units of the race stand as moved, each by the figures of its own name?"""
        if self.races is None:
            self.races = collections.defaultdict(lambda: [0, 0])
            for name, race_of in sorted({(u['name'].lower(), u['race']) for u in self.units}):
                k = self.kinds['names'].get(name) or self.kinds['few'].get(name)
                if k:
                    self.races[race_of][k['home'] < MOVED] += k['units']
        stood, moved = self.races[race]
        return stood >= moved

    def gives(self, unit):
        """Does it give or take a quest?"""
        row = self.table.get(unit['creature']) or {}
        return any(row.get(c) for c in GIVEN)

    def scene(self, unit, lines=True):
        """Is it held, kept, hurt or dead, or something players use, talk to or need for a quest step? `lines`: does it count when it
        only has a line to say?"""
        row = self.table.get(unit['creature']) or {}
        return self.held(unit) or unit['creature'] in self.asked or any(
            row.get(c) for c in GIVEN + PRESSED if lines or c != LINES or row[c] in self.told)

    def held(self, unit):
        row = self.table.get(unit['creature']) or {}
        return bool(HELD.search(re.sub(r'[_\W]+', ' ', unit['name'] + ' ' + (row.get('description') or ''))))

    def keeps(self, unit):
        """Of a kind part of which moved, is it an effect, dug in, in the ranks, a town's, busy at its spot, asleep, in a talk or
        in a staged battle?"""
        row, name = self.table.get(unit['creature']) or {}, unit['name']
        if unit['race'] in EFFECTS or PLACED.search(name) or re.search(r'\bburrow', row.get('description') or '', re.I) or \
                THINGS.search(name) or id(unit) in self.talking or \
                re.search(r'(\b|_)battlefield(\b|_)', row.get('description') or '', re.I) or self.still(unit):
            return True
        side = row.get('factionId') in SIDES and not CIVIL.search(name)
        return unit['race'] in PEOPLE and bool(side or RANKS.search(name))

    def occupied(self, unit, bound=BOUND):
        """Does it stand with an animation of its own, or is more than half of what it was seen to do bound to its spot?"""
        row, plays = self.table.get(unit['creature']) or {}, self.plays.get(unit['creature'], ())
        return any(row.get(c) for c in POSES) or 2 * sum(n for e, n in plays if e in bound) > sum(n for _, n in plays)

    def still(self, unit):
        """Is it busy at its spot, asleep, drinking, or, with hands or tools, at work?"""
        return self.occupied(unit, BOUND | RESTING | (WORKING if unit['race'] in PEOPLE | HANDS else set()))

    def evidence(self, unit):
        """'name' when the figures are of its own kind, 'race' when only of its race, 'ours' when we chose it."""
        what = self.kind(unit)[0]
        if what in FIGURES:
            return 'ours'
        return 'race' if what.startswith('race ') else 'name'

    def stood(self, unit):
        """Has its name too few units for a figure that counts, but was seen at home?"""
        few = self.kinds['few'].get(unit['name'].lower())
        return few is not None and few['home'] >= MOVED

    def serves(self, unit):
        """Is it someone players come to: a quest, wares, a service?"""
        row = self.table.get(unit['creature']) or {}
        return any(row.get(c) for c in GIVEN + around.SERVICES) or self.sells(unit)

    def sells(self, unit):
        return unit['creature'] in self.vendors or (
            unit['world'], *(round(p, 1) for p in unit['position'])) in self.sold_at

    def hostile(self, unit):
        """Does it start fights with players?"""
        return self.factions.hostile(unit['faction'] or self.table[unit['creature']]['factionId'])

    def radius(self, unit):
        name, k = self.kind(unit)
        if 'radius' in k:
            return k['radius']
        spread = k.get('spread') or self.kinds['races'].get(str(unit['race']), {}).get('spread') or SPREAD
        return round(min(max(RADIUS * spread / SPREAD, RADII[0]), RADII[1]), 1)

    def speed(self, unit):
        m = self.walk.get(self.table.get(unit['creature'], {}).get('creature2ModelInfoId'))
        return (m or {}).get('walkLand') or (self.looks.get(unit['creature'], (0, 0))[0] if self.by_look else 0)

    def hovers(self, unit):
        """Does the server make it in hover mode (`ServerEntityCreate.creature_mode/2`)?"""
        row = self.table.get(unit['creature']) or {'flags': 0}
        return bool(row['flags'] & HOVERS) and not row['flags'] & SWIMMER and row['creature2ArcheTypeId'] != OBJECT

    def swims(self, unit):
        return bool((self.table.get(unit['creature']) or {'flags': 0})['flags'] & SWIMMER)

    def body(self, unit):
        """The radius a walk keeps clear of walls: the model's hit radius at the creature's scale, 0.4 to 1.5 m."""
        row = self.table.get(unit['creature']) or {'creature2ModelInfoId': 0, 'modelScale': 1}
        m = self.walk.get(row['creature2ModelInfoId']) or {}
        return min(max((m.get('hitRadius') or 0.5) * (row['modelScale'] or 1), 0.4), 1.5)

    def width(self, unit):
        """The radius of its own walk: its body's, or SLIM for a guard of a city. What walks past it keeps clear of its body. One that
        walks by its look is as wide as that is; as a thing in the way of others it stays what it was."""
        if unit['creature'] in self.slim:
            return SLIM
        if not self.looked(unit['creature']):
            return self.body(unit)
        row = self.table.get(unit['creature']) or {'modelScale': 1}
        return min(max((self.looks[unit['creature']][1] or 0.5) * (row['modelScale'] or 1), 0.4), 1.5)

    def looked(self, creature):
        """Does it walk, if it does, at the speed of its look?"""
        return creature in self.looks and creature not in LOOK_STANDS and creature not in CRITTERS

    def stands(self, unit):
        """Why this unit stands, or None when it wanders."""
        row, i = self.table.get(unit['creature']), unit['creature']
        k = self.kind(unit)
        if row is None or k is None:
            return NO_EVIDENCE
        if not self.share(unit):
            return 'its kind stood'
        if k[0] == OURS and self.mixed(unit['race']) and any(self.races[unit['race']]):
            return 'as many of its race stood as moved'
        if k[0] == OURS and self.stood(unit):
            return 'its name stood, whatever its race did'
        if (k[0].startswith('race ') or k[0] == OURS) and self.named.get(unit['name']) == 1:
            return 'one of a kind (no figures of its own)'
        busy = self.busy(unit)
        if busy:
            return busy
        if POSTED.search(unit['name']):
            return 'a guard, soldier, miner or the like'
        if self.share(unit) < 1 and self.keeps(unit):
            return 'keeps its place although part of its kind moved'
        return None

    def busy(self, unit, ours=False, person=False):
        """Why a unit stands whatever its kind did: people come to it, it is part of a scene, or it can't walk. `ours`: for our
        choice, where lines said to who comes by are no reason. `person`: for `people`, where the use of the USABLE is none either, nor is
        it to face somebody who only has a line to say."""
        row, i = self.table[unit['creature']], unit['creature']
        use = not person or i not in USABLE
        if self.aside(unit) or self.late(unit) and (unit['world'], i) in self.single:
            return 'read by hand, or one of a kind that was seen in several places'
        if id(unit) in self.squaring:
            return 'a staged fight'
        if id(unit) in self.ringed:
            return 'one of a ring round an enemy'
        if id(unit) in self.company:
            return 'beside someone who gives or takes a quest'
        if around.key(unit) in (self.watching if person else self.attending):
            return 'at a corpse, a captive or something players use'
        if unit['route']:
            return 'a captured route'
        if self.gives(unit):
            return 'gives or takes a quest'
        if self.sells(unit):
            return 'a vendor'
        if (row['uiFlags'] or 0) & DEAD or (row['uiFlags'] or 0) & THING == THING or i in self.lifeless:
            return 'drawn dead or as a thing'
        if i in self.asleep:
            return 'asleep'
        if use and (any(row[c] for c in USED if not (ours and c == LINES)) or row['CreationTypeEnum'] or
                    (row['activationFlags'] or 0) & ~ASKED_THE_WAY):
            return 'used or talked to'
        if use and row[LINES] in self.told:
            return 'its lines are a quest\'s'
        if use and i in self.asked:
            return 'a quest step talks to it or interacts with it'
        if use and (row['prerequisiteIdVisibility'] or row['prerequisiteIdAnimState'] or row['questAnimStateId']):
            return 'a quest scene'
        if unit['race'] in PEOPLE and id(unit) in self.talking:
            return 'one of two people in a talk'
        if i in self.scripted and not (ours and i in PLACES):
            return 'named by a script'
        if i in self.staged or i in self.moved:
            return 'a rest cycle, an escort or a moved unit'
        if row['creature2ArcheTypeId'] == OBJECT or row['aimYawConstraint']:
            return 'an object or a turret'
        if self.held(unit):
            return 'held, kept or hurt'
        if not self.speed(unit):
            return 'no walking speed'
        return None

    @staticmethod
    def by_hand(unit):
        """Whether a unit stands whatever the passes say: it rests in a pose, or was read by hand to have a part in a scene."""
        x, _, z = unit['position']
        return unit['creature'] in AT_REST or unit['creature'] in STILL or (unit['world'], round(x, 1), round(z, 1)) in STAYS

    @staticmethod
    def aside(unit):
        """The same for those of the places that came later."""
        return Rules.late(unit) and unit['creature'] in LATE_STANDS

    @staticmethod
    def late(unit):
        """Is it of a place that came later: seen by players only, placed by hand, or at the starting station?"""
        return bool(unit.get('blind') or unit.get('for') or unit.get('counted'))

    def may(self, unit, person=False):
        """The kind of our choice a unit that stands may walk as, or None: the evidence and the posts set aside, every other
        reason to stand holds. `person`: also one with a name of its own, and one of the USABLE (`people`)."""
        row, name = self.table.get(unit['creature']), unit['name']
        if row is None or not name or self.stands(unit) is None or self.named[name] == 1 and not person:
            return None
        words = re.sub(r'[_\W]+', ' ', row.get('description') or '')
        if STAGED.search(words) or id(unit) in self.talking or around.key(unit) in self.audience or unit['race'] in ROOTED or \
                (unit['world'], round(unit['position'][0], 1), round(unit['position'][2], 1)) in FOUGHT:
            return None
        if self.strong(unit):
            return None
        if unit['race'] in EFFECTS or THINGS.search(name) or TRADES.search(name) or PLACED.search(name) or \
                re.search(r'\bburrow', words, re.I):
            return None
        if person and (HOLDS.search(words) or self.named[name] == 1 and ALONE.search(name + ' ' + words)):
            return None
        if self.still(unit) and not (person and unit['creature'] in USABLE) or self.busy(unit, ours=True, person=person) or \
                self.parade(unit):
            return None
        if self.named[name] == 1 and not GUARDS.search(name):
            return NAMED
        side = unit['race'] in PEOPLE and row.get('factionId') in SIDES and not CIVIL.search(name) and self.hostile(unit)
        if FOLK.search(name) or name in GROUPS:
            return OTHERS
        return POST if side or GUARDS.search(name) or RANKS.search(name) else OTHERS

    def strong(self, unit):
        """Is it for a group (a boss is marked [BAM]), and neither a guard nor one of GROUPS? It walks where its kind was seen walking, never
        by our choice."""
        row, name = self.table[unit['creature']], unit['name']
        return '[BAM]' in (row.get('description') or '') or \
            (row['creature2DifficultyId'] or 0) > SOLO and not WATCH.search(name) and name not in GROUPS

    def wild(self, unit):
        """Is it a plain monster or animal of which three quarters walk: no people, no guard by its name or its row, and neither its
        kind was seen standing nor its race, by more than a few units and with none that moved?"""
        if self.may(unit) != OTHERS or self.stands(unit) != NO_EVIDENCE or unit['race'] in PEOPLE or FOLK.search(unit['name']):
            return False
        words = re.sub(r'[_\W]+', ' ', self.table[unit['creature']].get('description') or '')
        self.mixed(unit['race'])
        stood, moved = self.races[unit['race']]
        return (unit['name'] in GROUPS or not GUARDS.search(words)) and not self.stood(unit) and (moved > 0 or stood <= FEW)

    def person(self, unit):
        """(the kind of our choice one of the people may walk as, the share of its camp that does), or None."""
        if unit['race'] not in PEOPLE or not unit['name'] or unit['creature'] in AT_REST:
            return None
        moved = self.stands(unit) is None
        kind = OTHERS if moved else self.may(unit, person=True)
        row, own = self.table[unit['creature']], unit['name'].lower() in self.kinds['names']
        words = re.sub(r'[_\W]+', ' ', row.get('description') or '')
        if kind is None or moved and (STAGED.search(words) or HOLDS.search(words) or (row['creature2DifficultyId'] or 0) > SOLO):
            return None
        wild = kind == OTHERS and self.hostile(unit) and row.get('factionId') not in SIDES
        if own and (moved or wild) or moved and not wild:
            return kind, max(self.share(unit), HALF)
        return kind, 1.0 if kind == NAMED else THREE_QUARTERS

    def beast(self, unit):
        """(the kind of our choice, or None for the figures of its own, and the share of its camp that walks) of an animal or a monster that
        may walk by the rules of the first passes, or None."""
        if unit['race'] in PEOPLE:
            return None
        if self.stands(unit) is None:
            share = self.share(unit)
            if share < 1 and self.strong(unit):
                return None
            return OTHERS if share < 1 else None, share
        small = self.critter(unit)
        if small:
            return small, 1
        kind = self.may(unit)
        return kind and (kind, THREE_QUARTERS if self.wild(unit) else HALF)

    def most(self, unit):
        """The kind an animal, a monster or a person may walk as in the last passes, and the share of its camp that does, or None."""
        kind = self.person(unit) or self.beast(unit)
        # Three quarters of every camp, also of the kinds of which the archive saw a smaller part moving: our choice, a line of its own.
        return kind and (kind[0], max(kind[1], THREE_QUARTERS))

    def citizen(self, unit):
        """The kind one of the plain people of a city may walk as, and the share of them that does: all; or None, for a guard or
        an enemy of the city too."""
        x, _, z = unit['position']
        if not any(unit['world'] == w and math.hypot(x - a, z - b) <= reach for w, a, b, reach in CITIES):
            return None
        kind, side = self.person(unit), self.table[unit['creature']].get('factionId')
        return kind and kind[0] != POST and side in SIDES and not WATCH.search(unit['name']) and (kind[0], 1.0) or None

    def critter(self, unit):
        """The kind of a small animal of the CRITTERS that stands and may move by our choice, or None: neither what its kind did, nor
        that players use it, holds it; being part of a scene, a route, a quest giver at its side and the like do."""
        kind = CRITTERS.get(unit['creature'])
        if kind is None or self.stands(unit) is None or self.held(unit) or unit['route'] or self.gives(unit) or self.sells(unit):
            return None
        if id(unit) in self.squaring or id(unit) in self.ringed or id(unit) in self.company or \
                around.key(unit) in self.attending or unit['creature'] in self.staged | self.moved:
            return None
        return kind if kind in (FLYER, RESTLESS) or self.speed(unit) else None      # (the bush's row names no model)

    def parade(self, unit):
        """Does it stand in a row or an even grid: three or more of a name, evenly spaced and facing alike?"""
        if self.parades is None:
            self.parades = parades(self.units)
        return id(unit) in self.parades


def camps(units, reach=CAMP):
    """The units of one name and world in camps, each in the order of a walk from one to the nearest next."""
    left, out = sorted(units, key=lambda u: (u['position'], u['creature'])), []
    while left:
        camp = [left.pop(0)]
        while left:
            near = min(left, key=lambda u: math.dist(u['position'], camp[-1]['position']))
            if min(math.dist(near['position'], u['position']) for u in camp) > reach:
                near = next((u for u in left if any(math.dist(u['position'], c['position']) <= reach for c in camp)), None)
            if near is None:
                break
            left.remove(near)
            camp.append(near)
        out.append(camp)
    return out


def picked(units, share, *turn):
    """The units of a camp that walk: every 1/share-th in its order, from a start that its world, creature and place give (and the
    `turn`, when those that are left are asked again)."""
    u = units[0]
    start = zlib.crc32(json.dumps([u['world'], u['creature'], *(round(p, 1) for p in u['position']), *turn]).encode()) / 2 ** 32
    return [u for i, u in enumerate(units) if math.floor(start + (i + 1) * share) > math.floor(start + i * share)]


def alike(a, b):
    return abs((a['yaw'] - b['yaw'] + math.pi) % (2 * math.pi) - math.pi) <= ALIKE


def parades(units):
    """The ids of the units that stand in rows: one between two others of its name, at even distances and facing alike, those
    two, and who stands beside one of a row in the same way."""
    names, out = collections.defaultdict(list), set()
    for u in units:
        names[(u['world'], u['name'])].append(u)
    for some in names.values():
        near = {id(u): [v for v in some if v is not u and alike(u, v) and math.dist(u['position'], v['position']) <= ROW]
                for u in some} if len(some) > 2 else {}
        row = set()
        for u in some if near else ():
            for i, a in enumerate(near[id(u)]):
                for b in near[id(u)][i + 1:]:
                    middle = [(p + q) / 2 for p, q in zip(a['position'], b['position'])]
                    wide = math.dist(a['position'], b['position'])
                    if wide > 1 and math.dist(middle, u['position']) <= 0.1 * wide:
                        row |= {id(a), id(u), id(b)}
        for u in some if row else ():
            if any(id(v) in row for v in near[id(u)]):
                out.add(id(u))
        out |= row
    return out


def seats(camp, more):
    """The units of a camp that walk by our choice: half of it, and with `more` half of the rest too; of two or more one stands."""
    walk = picked(camp, HALF)
    rest = [u for u in camp if not any(u is w for w in walk)]
    more = picked(rest, HALF, 'more') if more and rest else []
    return walk, more[:-1] if len(more) == len(rest) and len(camp) > 1 else more


def ours(rules, units, walkers):
    """The units that walk by our choice besides `walkers`: half of each camp, three quarters of the plain monsters nobody recorded, one
    of a pair at a post, and none where CROWD walkers are in sight of one place already. The kind of each is in `rules.chose` from then on."""
    kinds = {id(u): rules.may(u) for u in units}
    groups = collections.defaultdict(list)
    for u in units:
        if kinds[id(u)]:
            groups[(u['world'], u['name'])].append(u)
    seated = [(camp, *seats(camp, rules.wild(camp[0]))) for _, g in sorted(groups.items()) for camp in camps(g)]
    half = [(camp, walk + more) for camp, walk, more in seated]
    some, late = [u for _, walk in half for u in walk], {id(u) for _, _, more in seated for u in more}
    order = sorted(some, key=lambda u: (id(u) in late, zlib.crc32(json.dumps([u['world'], u['creature'], *u['position']]).encode())))
    seen, posts, out = Crowd(walkers + some, walkers), collections.defaultdict(list), []
    for u in walkers:
        if rules.chose.get(id(u)) == POST:
            posts[(u['world'], *(int(u['position'][i] // PAIR) for i in (0, 2)))].append(u)
    for u in order:
        x, z = (int(u['position'][i] // PAIR) for i in (0, 2))
        post = kinds[id(u)] == POST
        if post and any(math.dist(u['position'], v['position']) < PAIR for i in (-1, 0, 1) for j in (-1, 0, 1)
                        for v in posts[(u['world'], x + i, z + j)]):
            continue
        if not seen.room(u):
            continue
        seen.add(u)
        out.append(u)
        if post:
            posts[(u['world'], x, z)].append(u)
    rules.chose = {**rules.chose, **{id(u): kinds[id(u)] for u in out}}
    rules.camps = [*rules.camps, *((camp, walk, kinds) for camp, walk in half)]
    return out


def neighbors(rules, walkers, stuck):
    """The units asked in place of those that were picked and don't walk: for each one the nearest of its camp that nobody
    asked yet, until one has a way to go or nobody is left. `stuck`: the keys of those that are known to have none. A pair of
    posts and a place with CROWD walkers in sight are kept as in `ours`; here also by the kinds part of which moved."""
    seated = {id(u) for u in walkers if around.key(u) not in stuck}
    asked, out, posts = {id(u) for u in walkers}, [], collections.defaultdict(list)
    seen = Crowd(walkers + [u for camp, _, _ in rules.camps for u in camp], [u for u in walkers if id(u) in seated])
    cell = lambda u: tuple(int(u['position'][i] // PAIR) for i in (0, 2))      # noqa: E731
    for u in walkers:
        if id(u) in seated and rules.chose.get(id(u)) == POST:
            posts[(u['world'], *cell(u))].append(u)

    def free(u, post):
        x, z = cell(u)
        return seen.room(u) and not (post and any(
            math.dist(u['position'], v['position']) < PAIR
            for i in (-1, 0, 1) for j in (-1, 0, 1) for v in posts[(u['world'], x + i, z + j)]))

    for camp, walk, kinds in rules.camps:
        for one in walk:
            if id(one) in seated:
                continue
            for u in sorted(camp, key=lambda u: math.dist(u['position'], one['position'])):
                post = kinds and kinds[id(u)] == POST
                if id(u) in asked or not free(u, post):
                    continue
                asked.add(id(u))
                out.append(u)
                if kinds:
                    rules.chose[id(u)] = kinds[id(u)]
                if around.key(u) in stuck:
                    continue
                seen.add(u)
                if post:
                    posts[(u['world'], *cell(u))].append(u)
                break
    return out


def critters(rules, units, walkers, stuck):
    """The CRITTERS that move besides `walkers`: all of them, the flyers first, except where CROWD walkers are in sight of one place.
    One of `stuck`, which has no way to go, takes no room. The kind of each is in `rules.chose` from then on."""
    kinds = {id(u): rules.critter(u) for u in units}
    some = [u for u in units if kinds[id(u)]]
    order = sorted(some, key=lambda u: (kinds[id(u)] != FLYER, zlib.crc32(
        json.dumps([u['world'], u['creature'], *u['position']]).encode())))
    there = [u for u in walkers if around.key(u) not in stuck]
    seen, out = Crowd(there + some, there), []
    for u in order:
        if around.key(u) not in stuck:
            if not seen.room(u):
                continue
            seen.add(u)
        out.append(u)
    rules.chose = {**rules.chose, **{id(u): kinds[id(u)] for u in out}}
    return out


def lookers(rules, units, walkers, stuck):
    """The units that walk besides `walkers` at the speed of their look, for their model row has none (it is 0): by the same rules as the
    others, chosen after them, so that nobody else's walk changes, and none, by evidence or by choice, where CROWD walkers are in
    sight of one place."""
    there = [u for u in walkers if around.key(u) not in stuck]
    taken = {id(u) for u in walkers}
    left = [u for u in units if id(u) not in taken and not rules.speed(u) and rules.looked(u['creature'])]
    before, rules.camps, rules.by_look = rules.camps, (), True
    out = added(rules, left, there, stuck)
    rules.camps, rules.by_look = [*before, *rules.camps], False
    return out


def added(rules, left, there, stuck):
    """The units of `left` that walk besides those who walk `there`, by the evidence and by our choice, none where CROWD walkers are in
    sight of one place. (`rules.camps` must be empty.)"""
    parts, some = collections.defaultdict(list), []
    for u in left:
        if rules.stands(u) is None:
            parts[(u['world'], u['name'], rules.share(u))].append(u)
    for (_world, _name, share), those in sorted(parts.items()):
        for camp in camps(those):
            walk = picked(camp, share)
            rules.camps = [*rules.camps, (camp, walk, None)]
            some += walk
    seen, out = Crowd(there + some, there), []
    for u in sorted(some, key=lambda u: zlib.crc32(json.dumps([u['world'], u['creature'], *u['position']]).encode())):
        if seen.room(u):
            seen.add(u)
            out.append(u)
    out += ours(rules, left, there + out)
    return out + neighbors(rules, there + out, stuck)


def elsewhere(rules, units, objects, walkers, stuck):
    """The units of a place that came later that walk besides `walkers`: by the same rules, limits and shares as all others, `fuller` the last
    of them, and nowhere more than a CROWD in sight before that, whatever the evidence says. `objects`: everything there."""
    rules.join(units, objects)
    before, rules.camps = rules.camps, ()
    none, there, worlds = stuck | close_by()[1], {id(u) for u in walkers}, {u['world'] for u in units}
    out = added(rules, [u for u in units if rules.speed(u)], [u for u in walkers if around.key(u) not in none], none)
    out += critters(rules, units, walkers + out, none)
    rules.camps = [*before, *rules.camps]
    out += lookers(rules, units, walkers + out, none)
    out += people(rules, units, walkers + out, none)
    out = [u for u in out if not rules.by_hand(u)]
    still = [u for u in objects if not u['type'] and (rules.by_hand(u) or rules.aside(u))]
    held = {id(u) for u in still}
    near = [u for u in units if id(u) not in held] + [u for u in walkers if u['world'] in worlds]
    nearer(rules, out, walkers + out, stuck)
    more = asked(rules, near, walkers + out, stuck, rules.most, Full, still)
    nearer(rules, more, walkers + out + more, stuck)
    return out + more


def people(rules, units, walkers, stuck):
    """The people who walk besides `walkers`, by our choice (`Rules.person`), and the BIRDS, who fly although it is crowded below them."""
    folk, there = ([u for u in us if u['race'] in PEOPLE] for us in (units, walkers))
    out = asked(rules, folk, there, stuck, rules.person, lambda spots, walk: Crowd(spots, walk, PEOPLE_CROWD))
    birds = [u for u in units if u['creature'] in BIRDS and all(u is not w for w in walkers) and rules.may(u)]
    rules.chose = {**rules.chose, **{id(u): OTHERS for u in birds}}
    return out + birds


def fuller(rules, units, walkers, stuck, still=()):
    """Who walks besides `walkers` when FULL may walk in sight of one place, everybody counted once; nobody else's walk changes. First the
    animals and monsters that have no way to go in the circle of their kind and may have one close by (people had their try): their kind is
    CLOSE from then on, and they are among `walkers` already.
    Then the animals, monsters and people whom the lower limits of the passes before kept standing, or the small share of their camp. All
    other rules stay as they were."""
    nearer(rules, walkers, walkers, stuck)
    return asked(rules, units, walkers, stuck, rules.most, Full, still)


def shoals(rules, units, walkers, stuck, still=()):
    """Who swims besides `walkers` of the sea creatures (FISH): they live alone or far from each other, and three quarters of a camp of one are
    nobody, so here all of a name in a world are one camp. By the rules of `fuller`, after everybody else, so that nobody else's walk changes."""
    out = asked(rules, [u for u in units if u['creature'] in FISH], walkers, stuck, rules.most, Full, [u for u in still if u['creature'] in FISH], math.inf)
    nearer(rules, out, walkers + out, stuck)
    return out


def nearer(rules, some, walkers, stuck):
    """Those of `some` that have no way to go in the circle of their kind and may have one close by are CLOSE from then on, where they have
    room besides `walkers`."""
    none, close = close_by()
    there = [u for u in walkers if around.key(u) not in stuck and around.key(u) not in close]
    those = [u for u in some if around.key(u) in none | close and u['race'] not in PEOPLE
             and rules.kind(u)[0] not in (POST, NAMED) and not QUICK.match(rules.kind(u)[0]) and not rules.strong(u)]
    seen = Full(there + those, there)
    for u in sorted(those, key=lambda u: zlib.crc32(json.dumps([u['world'], u['creature'], *u['position']]).encode())):
        if seen.room(u):
            rules.chose[id(u)] = CLOSE
            if around.key(u) not in stuck:
                seen.add(u)


def misread(rules, units, walkers, stuck, still=()):
    """Who walks besides `walkers` of the creatures a script names only by a coincidence of numbers (not in `Rules.meant`): by the rules, the
    limits and the shares of `fuller`, and after everybody else, so that nobody else's walk changes. From then on the scripts name whom they mean."""
    by_chance, rules.scripted = rules.scripted - rules.meant, rules.meant
    there = {id(u) for u in walkers}
    out = asked(rules, [u for u in units if u['creature'] in by_chance or id(u) in there], walkers, stuck, rules.most, Full, still)
    nearer(rules, out, walkers + out, stuck)
    return out


def citizens(rules, units, walkers, stuck, still=()):
    """Who walks besides `walkers` of the plain people of the CITIES: all who may, not three quarters of a camp. By the
    limits of `fuller` and after everybody else, so that nobody else's walk changes."""
    return asked(rules, units, walkers, stuck, rules.citizen, Full, still)


def strollers(rules, table):
    """The citizens of our own design who stroll (`CITIZENS` of tools/designed_spawns/generate.py): they were made for it, so all of them do."""
    out = [u for u in captured.placed(table) if u['for'] == 'citizen']
    rules.chose = {**rules.chose, **{id(u): OTHERS for u in out}}
    return out


def asked(rules, units, walkers, stuck, who, crowd, still=(), reach=CAMP):
    """Who walks besides `walkers`: `who` gives the kind each one may walk as and the share of its camp that does. After all others, so that nobody
    else's walk changes: of each
    camp as many as its share wants, those counted who walk already. One always stands: of two or more of a camp, and of the posts nearer to
    each other than PAIR; and of two posts within half of that only one walks. None where it is a
    `crowd`. Where one has no way to go (`stuck`) the next of its camp is asked. The kind of each is in `rules.chose` from then on.
    Who is `still` (read by hand) stands, and counts in its camp as one that walks: nobody walks in its place."""
    rules.by_look = True
    taken = {id(u): around.key(u) not in stuck for u in walkers}
    those = {id(u): who(u) for u in units if id(u) not in taken and (rules.speed(u) and rules.table[u['creature']][
        'creature2ModelInfoId'] or rules.looked(u['creature']))}
    those = {i: p for i, p in those.items() if p}
    groups, turns = collections.defaultdict(list), []
    rests = {id(u) for u in still}
    for u in [*units, *still]:
        if id(u) in those or id(u) in taken or id(u) in rests:
            groups[(u['world'], u['name'])].append(u)
    for _, group in sorted(groups.items()):
        for camp in camps(group, reach):
            left = [u for u in camp if id(u) in those]
            if not left:
                continue
            share = max(those[id(u)][1] for u in left)
            most = len(camp) if share == 1 else max(len(camp) - 1, 1)
            # (rounded down for all but the people: a camp whose share walks already gets nobody more)
            some = len(picked(camp, share, 'people')) if camp[0]['race'] in PEOPLE else math.floor(len(camp) * share + 1e-9)
            want = min(some, most) - sum(taken.get(id(u), False) or id(u) in rests for u in camp)
            first = {id(u) for u in picked(left, want / len(left), 'people')} if want > 0 else set()
            turns.append([want, sorted(left, key=lambda u: id(u) not in first)])
    walk = [u for u in walkers if taken[id(u)]]
    seen, posts = crowd(walk + [u for _, left in turns for u in left], walk), collections.defaultdict(list)
    kind_of = lambda u: those[id(u)][0] if id(u) in those else rules.chose.get(id(u))      # noqa: E731
    cell = lambda u: tuple(int(u['position'][i] // PAIR) for i in (0, 2))      # noqa: E731
    for u in units:
        if (id(u) in those or id(u) in taken) and kind_of(u) == POST:
            posts[(u['world'], *cell(u))].append(u)
    paces = {id(u) for u in walk if kind_of(u) == POST}

    def free(u):
        """Has it room, and does one of the posts round it stand?"""
        if kind_of(u) == POST:
            x, z = cell(u)
            near = [v for i in (-1, 0, 1) for j in (-1, 0, 1) for v in posts[(u['world'], x + i, z + j)]
                    if v is not u and math.dist(u['position'], v['position']) < PAIR]
            if near and all(id(v) in paces for v in near) or any(
                    id(v) in paces and math.dist(u['position'], v['position']) < PAIR / 2 for v in near):
                return False
        return seen.room(u)

    out = []
    while turns:        # one of each camp after the other, so that a big camp does not take the room of the others
        for turn in turns:
            while turn[0] > 0 and turn[1]:
                u = turn[1].pop(0)
                if not free(u):
                    continue
                out.append(u)
                if around.key(u) in stuck:
                    continue
                turn[0] -= 1
                seen.add(u)
                if kind_of(u) == POST:
                    paces.add(id(u))
                break
        turns = [t for t in turns if t[0] > 0 and t[1]]
    rules.chose = {**rules.chose, **{id(u): those[id(u)][0] for u in out if those[id(u)][0]}}
    rules.by_look = False
    return out


class Crowd:
    """How many walkers are in sight of each of the places in `spots`; `most`: so many are a crowd."""

    def __init__(self, spots, walkers, most=None):
        self.cells, self.count, self.most = collections.defaultdict(list), collections.Counter(), most or CROWD
        for u in spots:
            self.cells[self._cell(u)].append(u)
        for u in walkers:
            self.add(u)

    def _cell(self, u):
        return u['world'], int(u['position'][0] // SIGHT), int(u['position'][2] // SIGHT)

    def _near(self, u):
        w, x, z = self._cell(u)
        a, _, b = u['position']
        return [v for i in (-1, 0, 1) for j in (-1, 0, 1) for v in self.cells.get((w, x + i, z + j), ())
                if math.hypot(v['position'][0] - a, v['position'][2] - b) <= SIGHT]

    def room(self, u):
        return all(self.count[id(v)] < self.most for v in self._near(u))

    def add(self, u):
        for v in self._near(u):
            self.count[id(v)] += 1


class Full(Crowd):
    """Everybody who walks in sight of each place, once; an animal finds room while PEOPLE_CROWD of the FULL places are kept for people."""

    def __init__(self, spots, walkers):
        self.people = collections.Counter()
        super().__init__(spots, walkers, FULL)

    def room(self, u):
        kept = 0 if u['race'] in PEOPLE else PEOPLE_CROWD
        return all(self.count[id(v)] + max(kept - self.people[id(v)], 0) < self.most for v in self._near(u))

    def add(self, u):
        super().add(u)
        if u['race'] in PEOPLE:
            for v in self._near(u):
                self.people[id(v)] += 1


def close_by():
    """The keys of the units that found no way to go in the circle of their kind: (who stands, who walks CLOSE by its spot)."""
    with open(STANDS) as f:
        none = {(int(w), *row[:4]) for w, rows in json.load(f)['worlds'].items() for row in rows if row[4] in (NO_WAY, NOWHERE)}
    with open(WALKS) as f:
        return none, {(int(w), *row[:4]) for w, rows in json.load(f)['worlds'].items() for row in rows if row[4] == CLOSE}


def stuck():
    """The keys of the units that were picked before and have no way to go."""
    if not os.path.exists(STANDS):
        return set()
    with open(STANDS) as f:
        return {(int(w), *row[:4]) for w, rows in json.load(f)['worlds'].items() for row in rows}


def later(table):
    """(what they are, the units to ask about, everything there) of the places that came later, in their order."""
    there, placed = collections.defaultdict(list), collections.defaultdict(list)
    for u in captured.units(table, {*OPEN_WORLDS, *SIGHTED_WORLDS, STATION}):
        there[u['world']].append(u)
    for u in captured.placed(table):
        placed[u['world']].append(u)
    station = [{**u, 'counted': True} for u in there[STATION]]      # (their names are among the captured ones already)
    yield 'of the starting station', [u for u in station if not u['type']], station
    for world in OPEN_WORLDS:
        ours = [u for u in placed[world] if not u['type'] and u['for'] == 'kill']
        if ours:
            yield 'of world %d, placed by hand' % world, ours, there[world] + placed[world]
    for world in SIGHTED_WORLDS:
        yield 'of world %d, which players\' sightings placed' % world, [u for u in there[world] if not u['type']], there[world]


def chosen():
    """(rules, [unit that wanders], Counter of the reasons to stand)."""
    table = captured.creatures(COLUMNS)
    units = list(captured.units(table))
    rules, out, why = Rules(table, units, captured.units(table, set(OPEN_WORLDS))), [], collections.Counter()
    parts = collections.defaultdict(list)
    for unit in units:
        if unit['world'] not in OPEN_WORLDS:
            why['an instance'] += 1
            continue
        reason = rules.stands(unit)
        if reason:
            why[reason] += 1
        elif rules.share(unit) == 1:
            out.append(unit)
        else:
            parts[(unit['world'], unit['name'], rules.share(unit))].append(unit)
    for (_world, _name, share), some in sorted(parts.items()):
        half = [(camp, picked(camp, share)) for camp in camps(some)]
        walk = [u for _, few in half for u in few]
        rules.camps = [*rules.camps, *((camp, few, None) for camp, few in half)]
        why['of the part of its kind that stood'] += len(some) - len(walk)
        out += walk
    none = stuck() | close_by()[1]        # to all but the last pass who walks close by has no way to go
    more = ours(rules, [u for u in units if u['world'] in OPEN_WORLDS], out)
    why['stands by its kind or at a post, and walks by our choice'] = len(more)
    out += more
    asked = neighbors(rules, out, none)
    why['asked in place of one without a way to go'] = len(asked)
    out += asked
    small = critters(rules, [u for u in units if u['world'] in OPEN_WORLDS], out, none)
    why['small animals players catch, by our choice'] = len(small)
    out += small
    late = lookers(rules, [u for u in units if u['world'] in OPEN_WORLDS], out, none)
    why['at the speed of their look'] = len(late)
    out += late
    folk = people(rules, [u for u in units if u['world'] in OPEN_WORLDS], out, none)
    why['people who stood, by our choice'] = len(folk)
    out += folk
    walk = [u for u in out if not rules.by_hand(u)]
    why['who stands by the lists read by hand'] = len(out) - len(walk)
    wide = [u for u in units if u['world'] in OPEN_WORLDS]
    full = fuller(rules, [u for u in wide if not rules.by_hand(u)], walk, stuck(), [u for u in wide if rules.by_hand(u)])
    why['whom the lower limits kept standing'] = len(full)
    walk += full
    more = misread(rules, [u for u in wide if not rules.by_hand(u)], walk, stuck(), [u for u in wide if rules.by_hand(u)])
    why['whom a script seemed to name'] = len(more)
    walk += more
    for what, there, everything in later(table):
        more = elsewhere(rules, there, everything, walk, stuck())
        why[what] = len(more)
        walk += more
    more = citizens(rules, [u for u in wide if not rules.by_hand(u)], walk, stuck(), [u for u in wide if rules.by_hand(u)])
    why['plain people of the cities'] = len(more)
    walk += more
    more = strollers(rules, table)
    why['citizens of our own design'] = len(more)
    walk += more
    more = shoals(rules, [u for u in wide if not rules.by_hand(u)], walk, stuck(), [u for u in wide if rules.by_hand(u)])
    why['sea creatures that live alone'] = len(more)
    walk += more
    why['wanders'] = len(walk)
    return rules, walk, why


if __name__ == '__main__':
    r, units, reasons = chosen()
    for reason, n in reasons.most_common():
        print('%6d  %s' % (n, reason))
    print(sorted(collections.Counter(u['world'] for u in units).items()))
    print(collections.Counter(r.kind(u)[0] for u in units).most_common(60))
    print(collections.Counter(r.radius(u) for u in units).most_common(20))
