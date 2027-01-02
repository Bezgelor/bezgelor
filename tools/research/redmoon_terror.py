#!/usr/bin/env python3
"""Redmoon Terror, Levels 1-2 (docs/research/2026-10-13-redmoon-terror.md).

Patches apps/bezgelor_data/priv/data/instances/redmoon-terror.json (the research pass that produced
the file is docs/raids/redmoon-terror.md) and writes the raid's public event definition (event 705 in
public_event_dungeons.json). Every value carries a label:

  derived    from the client tables (the table and row are in the basis)
  reference  from a public guide, addon, wiki or patch note (the URL is in the basis)
  guess      our extrapolation (the reasoning is in the basis)
  designed   a value chosen here (docs/design/designed-values.md "Redmoon Terror")

The client tables give the spells (casts, telegraphs, effects), the creatures, the public event's
objectives and the WorldLocation2 anchors. Creature2 links to no spell, so a kit is the Spell4 rows
whose developer text names the encounter ("[RMT] Robomination - ...", "[RMT] Trash - Grund ...").
Timers, phases and positions come from RaidCore (Encounters/RMT, commit 48173d4, read for this build)
and the patch notes; the rest (cadences, the places of trash packs) is labelled guess.

    RESEARCH_CACHE=<path of tools/research/.cache> python3 tools/research/redmoon_terror.py

Idempotent: it rewrites the blocks it owns from the research blocks already in the file
(`est_max_health` of the creatures, which the corrected creature formula and
tools/ground_truth/apply_facts.py set, is read, never written; creatures the scripts spawn that the
research blocks do not list are added with `gen_common.creature_obj`, which needs the table cache).
"""
import copy
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
DOC_PATH = os.path.join(DATA, 'instances', 'redmoon-terror.json')
EVENTS_PATH = os.path.join(DATA, 'public_event_dungeons.json')

sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, 'tools', 'provenance'))
from canon import canonicalise  # noqa: E402
from datascape import ab, ph, engaged, tuning, DAMAGE_SCALE, SPELL, CADENCE  # noqa: E402

WIKI = 'https://wildstar.fandom.com/wiki/'
RAIDCORE = 'https://github.com/Immemor/RaidCore/blob/48173d4/Encounters/RMT'
LUI = 'https://github.com/laserloui/LUI-BossMods/tree/master/Encounters/RMT'
DOC = 'docs/raids/redmoon-terror.md'
MODULE_ROOT = 'RedmoonTerror.'
FACTS = 'fact store (tools/ground_truth/query.py guide Redmoon: the wiki article and the 2016-17 patch notes)'


def rc(name):
    return 'reference (RaidCore ' + RAIDCORE + '/' + name + ')'


def script(label, basis, module, enc):
    s = {'label': label, 'basis': basis, 'encounter': enc}
    if module:
        s['module'] = MODULE_ROOT + module
    return s


# ---------------------------------------------------------------------------------------------
# positions (derived: WorldLocation2 rows of world 3032, see the basis of each use)

START = (51.9, 732.1, -298.8)  # 52907, the deck: "Back to the Deck" (Spell4 87008) lands here
HUB = (-35.6, 626.3, -268.8)  # 53208, the progression teleporter hub (Spell4 87896)
SHREDDER_START = (-20.05, 597.66, -809.43)  # RaidCore Shredder.lua
SHREDDER_END = (-20.5, 597.89, -973.21)
ROBO_AT = (-4.0, -203.0, -1334.88)  # 47627
ENGINEERS_AT = (374.94, -211.74, -893.5)  # 48983
MORDECHAI_AT = (108.85, 354.42, 194.71)  # 48987
STAR_EATER_AT = (-4.3, 351.2, 493.3)  # 53159 (guess: 100 m past the PTR landing 51547 on the same floor)
STARMAP_AT = (-76.78, -95.0, 356.81)  # 51708
LAVEKA_AT = (-723.72, 186.84, -265.19)  # 51601

# progression teleporters: Spell4 87891-87896 (Teleport effect -> WorldLocation2), and the PTR teleports 84240-84289
# (the same table: destinations of the developers' test console) for the places the progression ones do not name
TELEPORTS = [
    ('hub', 87896, 53208, 'the Teleportation Hub', (-35.6, 626.3, -268.8), 'progression'),
    ('shredder', 84240, 51540, 'the Shredder', (88.6, 619.0, -681.6), 'ptr'),
    ('robomination', 87891, 53209, 'the Bowels of the Ship', (90.4, -151.9, -1407.7), 'progression'),
    ('engineers', 87892, 53210, 'the Main Engineering Core', (311.8, -200.6, -748.6), 'progression'),
    ('crew', 84251, 51543, 'the Crew Quarters', (195.8, -193.2, -685.9), 'ptr'),
    ('mordechai', 87893, 53211, "Mordechai's Airlock", (108.9, 354.0, 224.9), 'progression'),
    ('star_eater', 87894, 53212, 'the Bridge', (-4.8, 203.3, 1001.5), 'progression'),
    ('starmap', 87895, 53213, 'the Navigation Core', (-257.4, -107.0, 317.7), 'progression'),
    ('medbay', 84288, 53165, 'the Medbay', (-297.1, 226.9, 262.1), 'ptr'),
    ('laveka', 84289, 51550, "Laveka's Lair", (-671.6, 198.7, -95.2), 'ptr'),
]


def tp_label(kind):
    return ('derived (progression teleporter, Spell4 %s)' if kind == 'progression' else 'derived (the developers\' test teleport, "PTR ONLY", Spell4 %s)')


# ---------------------------------------------------------------------------------------------
# Health: the original game's, the client-table formula of the research blocks (`est_max_health`; no archived page has this raid,
# the one of "Mordechai Redmoon" is another creature's). Until 1.2.13 0.45 of it for the minibosses and the trash, and for each
# boss, the Robomination's arms and its Scanning Eye what the encounter simulator had set (0.04 to 0.34). place_health.json has
# the one value that lowers the place again (docs/design/designed-values.md "Redmoon Terror").
HEALTH_NOTE = "health: the original game's (the client formula)"


def sp(n, s, f, e, t, note, b, stand_ms=None, **kw):
    a = ab(n, s, f, e, t, SPELL + ' / ' + note, b, **kw)
    if stand_ms:  # (before the label and the basis)
        a = {k: v for k, v in [*list(a.items())[:-2], ('stand_ms', stand_ms), *list(a.items())[-2:]]}
    return a


# ---------------------------------------------------------------------------------------------
# 1. Swabbie Ski'Li (the Shredder), e4558

SWABBIE_ADDS = {  # wave -> [(creature id, count)]
    1: [(69110, 4), (69111, 3), (69113, 3)],
    2: [(69110, 3), (69111, 2), (69112, 2), (68614, 1), (68633, 1)],
    3: [(69110, 3), (69113, 3), (69112, 2), (68632, 1), (68634, 2)],
}


def swabbie_script(health):
    enc = {
        'tuning': tuning(health),
        'leash_range': 140.0,
        'auto_attack': True,
        'stationary': True,
        'interrupt_armor': -1,
        **engaged('swabbie_skili'),
        'phases': [ph(1, 100, 'reference', 'One phase; the boss walks the bridge (the walking legs, the add waves and the saws are the module): ' + rc('Shredder.lua'))],
        'abilities': [
            sp('Scrubber Bubbles', 83944, 12000, 24000, 'random_player', 'guess (cadence; "Poke 3 - GTAE": launches the Risen it hits, Spell4 83944 is the retail challenge 5348\'s spell) / ' + CADENCE,
               'Spell4 83944 (cast 2 s, circle r5)'),
            sp('Junk Trap', 85738, 16000, 28000, 'random_player', 'guess (cadence) / ' + CADENCE, 'Spell4 85738 (cast 3 s, line 3 x 40) cast by a Junk Trap unit 73740 on the player',
               hazard={'creature': 73740, 'linger_ms': 3600, 'level': 50, 'faction': 1209}),
            sp('Risen Repellent', 85649, 22000, 36000, 'self', 'guess (cadence) / ' + CADENCE, 'Spell4 85649 (cast 1 s, circle r50): knocks back what has come near the boss'),
        ],
    }
    return script('derived (spells, telegraphs, creatures, bridge anchors 51683-51732) / reference (the walk START/END, the add waves at 11/45/66 % of the walk, the saw lanes: RaidCore) / guess (walking speed, wave compositions, cadences)',
                  DOC + ' "1. Swabbie Ski\'Li"; the walk, the waves and the saws are RedmoonTerror.Swabbie; ' + HEALTH_NOTE,
                  'Swabbie', enc)


# ---------------------------------------------------------------------------------------------
# 2. Robomination

def robomination_script(health):
    p = [1, 2, 3]
    enc = {
        'tuning': tuning(health),
        'leash_range': 90.0,
        'auto_attack': True,
        'stationary': True,
        'interrupt_armor': -1,
        **engaged('robomination'),
        'phases': [
            ph(1, 100, 'reference', 'The fight above the compactors: ' + rc('Robomination.lua')),
            ph('maze1', 75, 'reference', '75 %: "Robomination sinks down into the trash" (the maze, the Scanning Eye)', on_enter=[{'signal': 'self', 'name': 'maze'}]),
            ph(2, 0, 'reference', 'After the first maze (entered by the module)'),
            ph('maze2', 50, 'reference', '50 %: the second maze', on_enter=[{'signal': 'self', 'name': 'maze'}]),
            ph(3, 0, 'reference', 'After the second maze (entered by the module)'),
        ],
        'abilities': [
            sp('Crush', 75120, 7500, 17500, 'random_player', 'reference (the "snake": first 7.5 s, then 17.5 s: ' + rc('Robomination.lua') + ')',
               'Spell4 75120 (cast 2 s, square 8.1) from a Trash Compactor unit 73310 on the player; the 10 s Slow Crush 75108 is not used',
               hazard={'creature': 73310, 'linger_ms': 2600, 'level': 50, 'faction': 1209}, phases=p),
            sp('Incineration Laser', 75618, 18500, 42500, 'random_player', 'reference (first 18.5 s, then 42.5 s) / derived (Spell4 75618 cast 2 s -> 75496 channel 10 s rect 6 x 200)',
               'Spell4 75618 then the 10 s channel 75496; Melted Armor 83814 on those it burns', phases=p),
            sp('Noxious Belch', 83824, 15600, 31750, 'self', 'reference (first 15.6 s, then 31.75 s; 10 s after a maze) / derived (Spell4 83824 channel 4 s)',
               'Spell4 83824: raid-wide damage', phases=p),
            sp('Vile Revulsion', 83941, 25000, 36000, 'random_player', CADENCE, 'Spell4 83941 (cast 3 s, line 2 x 50)', phases=p),
            dict(ab('Summon Arms', 85486, 45000, 45000, 'self', SPELL + ' / reference (every 45 s: ' + rc('Robomination.lua') + ')',
               'Spell4 85486 / 85485: a Cannon Arm 66084 and a Flailing Arm 66083 beside the boss',
               phases=p, actions=[{'spawn': 66084, 'count': 1, 'radius': 14.0, 'tag': 'cannon_arms', 'attack': True, 'faction': 1209},
                                  {'spawn': 66083, 'count': 1, 'radius': 14.0, 'tag': 'flail_arms', 'attack': True, 'faction': 1209}]), at_most=1),
        ],
    }
    return script('derived (spells, creatures, the compactor grid anchors 51435-51442) / reference (timers, maze at 75 and 50 %: RaidCore, patch 09/14/2016) / guess (the maze itself, cadence of Vile Revulsion)',
                  DOC + ' "2. Robomination"; the maze is RedmoonTerror.Robomination; ' + HEALTH_NOTE,
                  'Robomination', enc)


# ---------------------------------------------------------------------------------------------
# 3. The Redmoon Engineers (Wilbargh with the hammer and Orvulgh with the gun) and the engine

def engineers_script(role, health, primary):
    hammer = role == 'hammer'
    enc = {
        'tuning': tuning(health),
        'leash_range': 150.0,
        'auto_attack': True,
        'stationary': False,
        'interrupt_armor': -1,
        'events': primary,
        **(engaged('engineers') if primary else {}),
        'phases': [ph(1, 100, 'reference', 'One phase; the platforms and the Engine Heat are the module: ' + rc('Engineers.lua'))],
        'abilities': (
            [sp('Liquidate', 83812, 12000, 22000, 'target', 'reference (first 12 s, then 22 s: ' + rc('Engineers.lua') + ')', 'Spell4 83812 (cast 3.5 s, share circle r10): the group stacks on the Warrior'),
             sp('Fire Vent', 75227, 30000, 36000, 'random_player', CADENCE, 'Spell4 75227 (cast 4.5 s, circle r9)'),
             sp('Carve', 75313, 6000, 9000, 'target', 'derived (the hammer\'s cleave) / ' + CADENCE, 'Spell4 75313 (cast 0.6 s, cone r16 90 deg)')]
            if hammer else
            [sp('Electroshock', 84127, 11000, 18000, 'random_player', 'reference (first 11 s, then 18 s: ' + rc('Engineers.lua') + ')', 'Spell4 84127 -> 83796 (cast 1.5 s, line 6 x 70); the one hit swaps platform'),
             sp('Blast', 75240, 20000, 30000, 'random_player', CADENCE, 'Spell4 75240 (cast 3 s, line 6.6 x 260) -> Plasma Ball 65762'),
             sp('Quick Shot', 75315, 5000, 8000, 'target', 'derived (the gun\'s auto attack) / ' + CADENCE, 'Spell4 75315 (cast 0.5 s, line 7 x 40)')]),
    }
    return script('derived (spells, creatures 65758/65759, platform anchors 51418-51420) / reference (platforms, cores and heat: RaidCore, patch 08/31/2016) / guess (the fourth platform, heat rate, cadence)',
                  DOC + ' "3. Redmoon Engineers" (' + ('Wilbargh' if hammer else 'Orvulgh') + '); the platforms, the cores and Engine Heat are RedmoonTerror.Engineers; ' + HEALTH_NOTE,
                  'Engineers', enc)


# ---------------------------------------------------------------------------------------------
# 4. Mordechai Redmoon

def mordechai_script(health):
    allp = [1, 2, 3, 4, 5]
    enc = {
        'tuning': tuning(health),
        'leash_range': 120.0,
        'auto_attack': True,
        'stationary': False,
        'interrupt_armor': -1,
        **engaged('mordechai_redmoon'),
        'phases': [
            ph(1, 100, 'reference', 'Cleaving on the airlock deck: ' + rc('Mordechai.lua')),
            ph('airlock1', 85, 'reference', '85 %: the first airlock (anchors, Decompression)', on_enter=[{'signal': 'self', 'name': 'airlock'}]),
            ph(2, 0, 'reference', 'After the first airlock (entered by the module)'),
            ph('airlock2', 60, 'reference', '60 %: the second airlock', on_enter=[{'signal': 'self', 'name': 'airlock'}]),
            ph(3, 0, 'reference', 'After the second airlock'),
            ph('airlock3', 35, 'reference', '35 %: the third airlock', on_enter=[{'signal': 'self', 'name': 'airlock'}]),
            ph(4, 0, 'reference', 'After the third airlock'),
            ph('airlock4', 10, 'reference', '10 %: the last airlock', on_enter=[{'signal': 'self', 'name': 'airlock'}]),
            ph(5, 0, 'reference', 'After the last airlock'),
        ],
        'abilities': [
            sp('Shatter Shock', 86762, 11000, 22000, 'random_player', 'reference (first 11 s, then 22 s: ' + rc('Mordechai.lua') + ')', 'Spell4 86762 (6.5 s channel) -> 86749 cone, stun 86755, Shocking Attraction 86861', phases=allp),
            sp('Vicious Barrage', 85622, 19000, 44000, 'target', 'reference (first 19 s, then 44 s) / derived (Spell4 85622 cast 10.5 s, cone r60 40 deg)', 'Spell4 85622 -> 85623', phases=allp),
            sp('Cross Shot', 75463, 8000, 30000, 'target', 'derived (Spell4 75463 triple shot, final shot 78026 cone) / ' + CADENCE, 'Spell4 75463 (cast 3 s)', phases=allp),
            sp('Kinetic Discharge', 85645, 22000, 27000, 'random_player', 'reference (first 22 s, then 27 s; 15 s after an airlock) / derived (Spell4 85645 cast 2 s, circle r5, snare 85646)',
               'Spell4 85645 from a Kinetic Orb unit 66090 on the player (the turret 66077\'s discharge)', hazard={'creature': 66090, 'linger_ms': 2600, 'level': 50, 'faction': 1209}, phases=allp),
        ],
    }
    return script('derived (spells, creatures, anchors) / reference (airlocks at 85/60/35/10 %, timers, anchor positions, the say lines: RaidCore, LUI) / guess (airlock length, junk cadence)',
                  DOC + ' "4. Mordechai Redmoon"; the airlocks are RedmoonTerror.Mordechai; ' + HEALTH_NOTE,
                  'Mordechai', enc)


# ---------------------------------------------------------------------------------------------
# 5. Star-Eater the Voracious ("Octog")

def star_eater_script(health):
    allp = [1, 2, 3, 4, 5]
    enc = {
        'tuning': tuning(health),
        'leash_range': 130.0,
        'auto_attack': True,
        'stationary': True,
        'interrupt_armor': 2,
        **engaged('star_eater'),
        'phases': [
            ph(1, 100, 'reference', 'Hookshots and flamethrowers: ' + rc('Octog.lua')),
            ph('orbs', 85, 'reference', '85 %: the first Chaos Orbs', on_enter=[{'signal': 'self', 'name': 'orbs'}]),
            ph(2, 0, 'reference', 'After the orbs (entered by the module)'),
            ph('nova1', 65, 'reference', '65 %: Supernova (the Astral Shield)', on_enter=[{'signal': 'self', 'name': 'supernova'}]),
            ph(3, 0, 'reference', 'After the first Supernova (entered by the module)'),
            ph('nova2', 35, 'reference', '35 %: Supernova', on_enter=[{'signal': 'self', 'name': 'supernova'}]),
            ph(4, 0, 'reference', 'After the second Supernova'),
            ph('nova3', 5, 'reference', '5 %: the last Supernova', on_enter=[{'signal': 'self', 'name': 'supernova'}]),
            ph(5, 0, 'reference', 'After the last Supernova'),
        ],
        'abilities': [
            sp('Hookshot', 85447, 10000, 30000, 'random_player', 'reference (first 10 s, then 30 s: ' + rc('Octog.lua') + ')', 'Spell4 85447 (cast 1.5 s) -> pull 85448', phases=allp),
            sp('Flamethrower', 85544, 40000, 40000, 'target', 'reference (every 40 s; interrupt) / derived (Spell4 85544 cast 2 s, cone r75 30 deg; Space Fire 87159 DoT)',
               'Spell4 85544 (interrupt armor 2 on the boss: designed)', phases=allp, stand_ms=5250),
            sp('Shred', 85445, 14000, 16000, 'target', 'reference (a tank stack: Rend) / ' + CADENCE, 'Spell4 85445 (share circle r9)', phases=allp),
            ab('Summon Squirglings', 85597, 20000, 32000, 'self', SPELL + ' / reference (Squirgling Smasher stacks) / ' + CADENCE, 'Spell4 85597 (cast 2.5 s): Squirglings 73569',
               phases=allp, actions=[{'spawn': 73569, 'count': 3, 'radius': 10.0, 'tag': 'squirglings', 'attack': True, 'faction': 1209}]),
            sp('Noxious Ink', 86791, 12000, 22000, 'random_player', 'reference (pools grow 5.5 to 17.5 m every 7.5 s: ' + rc('Octog.lua') + ') / ' + CADENCE,
               'Spell4 86791 (cast 2 s, circle r4) from a Noxious Ink Pool 73575; the growth is not built',
               hazard={'creature': 73575, 'linger_ms': 2600, 'level': 50, 'faction': 1209}, phases=allp),
        ],
    }
    return script('derived (spells, creatures, turret objective 4555) / reference (midphases 85/65/35/5 %, timers, the Supernova wipe 25 s: RaidCore) / guess (arena position, the Astral Shield and shards)',
                  DOC + ' "5. Star-Eater the Voracious"; the orbs and the Supernova are RedmoonTerror.StarEater; ' + HEALTH_NOTE,
                  'StarEater', enc)


# ---------------------------------------------------------------------------------------------
# 6. The Starmap (Alpha Cassus, the sun)

def starmap_script(health):
    allp = [1, 2, 3, 4]
    enc = {
        'tuning': tuning(health),
        'leash_range': 150.0,
        'auto_attack': False,
        'stationary': True,
        'aggro_range': 200.0,
        'interrupt_armor': -1,
        **engaged('starmap'),
        'phases': [
            ph(1, 100, 'reference', 'The sun and its planets: ' + rc('Starmap.lua')),
            ph('sun1', 75, 'reference', '75 %: Catastrophic Solar Event', on_enter=[{'signal': 'self', 'name': 'solar_event'}]),
            ph(2, 0, 'reference', 'After the first event (entered by the module)'),
            ph('sun2', 45, 'reference', '45 %: Catastrophic Solar Event', on_enter=[{'signal': 'self', 'name': 'solar_event'}]),
            ph(3, 0, 'reference', 'After the second event'),
            ph('sun3', 12, 'reference', '12 %: the last event', on_enter=[{'signal': 'self', 'name': 'solar_event'}]),
            ph(4, 0, 'reference', 'After the last event'),
        ],
        'abilities': [
            sp('Solar Flare', 84300, 10000, 20000, 'random_player', 'reference (alternates between the tanks and the collectors: ' + rc('Starmap.lua') + ') / ' + CADENCE,
               'Spell4 84300 (cast 3 s, line 8 x 110)', phases=allp),
            sp('Solar Winds', 84298, 20000, 36000, 'self', 'reference (ticks every 4 s, stacks reset at about 7) / derived (Spell4 84298 cast 6 s, circle r95, channel 84299 4 s)',
               'Spell4 84298 then 84299; Solar Winds 87536 debuff', phases=allp),
            sp('Pulsar', 87542, 14000, 30000, 'random_player', 'derived (Spell4 87541-87543, circle r3.3) / ' + CADENCE, 'Spell4 87542', phases=allp),
            sp('Debris Cluster', 87136, 18000, 26000, 'random_player', 'derived (Spell4 87136-87139 cone r20 55 deg) / ' + CADENCE, 'Spell4 87136 (cast 1 s)', phases=allp),
        ],
    }
    return script('derived (spells, creatures, the sun\'s anchor 51708) / reference (midphases 75/45/12 %, asteroid 26 s, World Ender 52 s then 78 s, ring radii: RaidCore, LUI) / guess (flight speeds, cadences)',
                  DOC + ' "6. Navigation Core"; the asteroids and the planets are RedmoonTerror.Starmap; ' + HEALTH_NOTE,
                  'Starmap', enc)


# ---------------------------------------------------------------------------------------------
# 7. Laveka the Dark-Hearted

def laveka_script(health):
    allp = [1, 2, 3, 4]
    enc = {
        'tuning': tuning(health),
        'leash_range': 110.0,
        'auto_attack': True,
        'stationary': False,
        'interrupt_armor': 1,
        **engaged('laveka'),
        'phases': [
            ph(1, 100, 'reference', 'The first realm phase: ' + rc('Laveka.lua')),
            ph('barrier1', 75, 'reference', '75 %: Barrier of Souls, Cacophony of Souls', on_enter=[{'signal': 'self', 'name': 'barrier'}]),
            ph(2, 0, 'reference', 'After the first barrier (entered by the module)'),
            ph('barrier2', 50, 'reference', '50 %: Barrier of Souls, Rend the Spirit Veil', on_enter=[{'signal': 'self', 'name': 'barrier'}]),
            ph(3, 0, 'reference', 'After the second barrier'),
            ph('barrier3', 25, 'reference', '25 %: the last barrier', on_enter=[{'signal': 'self', 'name': 'barrier'}]),
            ph(4, 0, 'reference', 'After the last barrier'),
        ],
        'abilities': [
            sp('Soulfire', 75574, 12000, 24000, 'random_player', 'reference (a DoT to cleanse, no faster than every 5 s) / ' + CADENCE, 'Spell4 75574 (spreading 87795)', phases=allp),
            sp('Expulsion of Souls', 75550, 20000, 36000, 'target', 'reference (a stack) / derived (Spell4 75550 cast 6 s, share circle r12) / ' + CADENCE, 'Spell4 75550', phases=allp),
            sp('Essence Void', 75524, 28000, 44000, 'random_player', 'reference (interrupt armor 1: Essence Surge 75651) / derived (Spell4 75524 cast 6 s)', 'Spell4 75524', phases=allp),
            sp('Devour Souls', 75652, 50000, 70000, 'self', 'derived (Spell4 75652 cast 14 s) / ' + CADENCE, 'Spell4 75652', phases=allp),
            ab('Animate Bones', 75584, 35000, 90000, 'self', SPELL + ' / reference (adds: first 35 s, 75 s in a midphase, then 90 s: ' + rc('Laveka.lua') + ')',
               'Spell4 75584 (cast 5 s): Risen Boneclaws 66041 and the Risen Titan 72773', phases=allp,
               actions=[{'spawn': 66041, 'count': 2, 'radius': 12.0, 'tag': 'boneclaws', 'attack': True, 'faction': 1209},
                        {'spawn': 72773, 'count': 1, 'radius': 12.0, 'tag': 'titans', 'attack': True, 'faction': 1209}]),
            sp('Soul Eater', 86819, 76000, 61000, 'self', 'reference (first 76 s, then 61 s; six orbs at 6-36 m) / derived (Spell4 86819-86828 cast 2 s, circle r1.5)', 'Spell4 86819', phases=allp),
        ],
    }
    return script('derived (spells, creatures 65997/65998, the room anchors 51601 and 51676-51707) / reference (barriers at 75/50/25 %, timers, bait points: RaidCore) / guess (the realms are not built; cadences)',
                  DOC + ' "7. Laveka the Dark-Hearted"; the barriers and the apparitions are RedmoonTerror.Laveka; ' + HEALTH_NOTE,
                  'Laveka', enc)


# ---------------------------------------------------------------------------------------------
# scripted units of an encounter (adds with kits, the arms)

def unit_script(name, health, abilities, module=None, interrupt_armor=None, aggro_range=None, label=None):
    enc = {
        'tuning': tuning(health),
        'leash_range': 120.0,
        'auto_attack': True,
        'events': False,
        'phases': [ph(1, 100, 'derived', 'One phase')],
        'abilities': abilities,
    }
    if interrupt_armor is not None:
        enc['interrupt_armor'] = interrupt_armor
    if aggro_range:
        enc['aggro_range'] = aggro_range
    return script(label or 'derived (spells) / guess (cadence)', 'Kit: the Spell4 rows whose developer text names ' + name + ' (derived); cadences are guesses; ' + HEALTH_NOTE, module, enc)


def units(h):
    sw = lambda n, s, f, e, t, b: sp(n, s, f, e, t, CADENCE, b)
    return [
        ('orvulgh', 'Head Engineer Orvulgh', 65759, 'engineers', engineers_script('gun', h(65759), False)),
        ('cannon_arm', 'Cannon Arm', 66084, 'robomination', unit_script('the Cannon Arm', h(66084), [
            sp('Cannon Fire', 83825, 6000, 12000, 'target', 'reference (interrupt it: ' + rc('Robomination.lua') + ') / ' + CADENCE, 'Spell4 83825 (cast 1.85 s, cross)'),
            sp('Decomposition', 84118, 10000, 22000, 'random_player', CADENCE, 'Spell4 84118 (cast 3 s, circle r3, DoT)')], interrupt_armor=1)),
        ('flailing_arm', 'Flailing Arm', 66083, 'robomination', unit_script('the Flailing Arm', h(66083), [
            sw('Seismic Smash', 75666, 5000, 10000, 'target', 'Spell4 75666 (cast 2 s)')])),
        ('risen_cadet', 'Risen Redmoon Cadet', 69110, 'swabbie_skili', unit_script('the Risen Redmoon Cadet', h(69110), [])),
        ('risen_grunt', 'Risen Redmoon Grunt', 69111, 'swabbie_skili', unit_script('the Risen Redmoon Grunt', h(69111), [])),
        ('infected_zombiething', 'Infected Redmoon Zombiething', 69112, 'swabbie_skili', unit_script('the Infected Redmoon Zombiething', h(69112), [])),
        ('risen_plunderer', 'Risen Redmoon Plunderer', 69113, 'swabbie_skili', unit_script('the Risen Redmoon Plunderer', h(69113), [])),
        ('noxious_nabber', 'Noxious Nabber', 68614, 'swabbie_skili', unit_script('the Noxious Nabber', h(68614), [
            sp('Necrotic Lash', 84320, 6000, 14000, 'random_player', 'reference (interrupt) / ' + CADENCE, 'Spell4 84320 (cast 2 s, cone r50 20 deg)')], interrupt_armor=0)),
        ('bilious_brute', 'Bilious Brute', 68632, 'swabbie_skili', unit_script('the Bilious Brute', h(68632), [
            sw('Bilerush', 84382, 6000, 16000, 'random_player', 'Spell4 84382 (cast 2 s, circle r5)'),
            sw('Bile Blight', 84326, 10000, 20000, 'random_player', 'Spell4 84326 (cast 1 s, circle r2)')])),
        ('putrid_pouncer', 'Putrid Pouncer', 68634, 'swabbie_skili', unit_script('the Putrid Pouncer', h(68634), [
            sw('Frenzied Pounce', 85462, 5000, 14000, 'random_player', 'Spell4 85462 (cast 2 s, square 4)')])),
        ('regor_the_rancid', 'Regor the Rancid', 68633, 'swabbie_skili', unit_script('Regor the Rancid', h(68633), [
            sp('Deathwail', 86782, 8000, 24000, 'self', 'reference (miniboss interrupt) / ' + CADENCE, 'Spell4 86782 (cast 3.5 s, stun)'),
            sp('Gravedigger', 86783, 16000, 24000, 'self', 'reference (miniboss interrupt) / ' + CADENCE, 'Spell4 86783 (cast 3.5 s, knockdown)')], interrupt_armor=1)),
        ('tortured_apparition', 'Tortured Apparition', 65998, 'laveka', unit_script('the Tortured Apparition', h(65998), [
            sw('Fury of the Restless Dead', 75577, 4000, 9000, 'self', 'Spell4 75577 (cast 0.6 s, circle r10)')])),
        ('risen_boneclaw', 'Risen Boneclaw', 66041, 'laveka', unit_script('the Risen Boneclaw', h(66041), [
            sp('Boneclaw Gaze', 85609, 8000, 30000, 'random_player', 'derived (Spell4 85609 cast 1 s, cooldown 30 s) / ' + CADENCE, 'Spell4 85609')])),
        ('risen_titan', 'Risen Titan', 72773, 'laveka', unit_script('the Risen Titan', h(72773), [
            sp('Necrotic Breath', 75600, 6000, 14000, 'target', 'reference (a healing debuff) / derived (Spell4 75600 cast 1.8 s, cone r120 40 deg)', 'Spell4 75600'),
            sw('Necrotic Bulwark', 75611, 14000, 30000, 'self', 'Spell4 75611 (cast 2.5 s, circle r14)')])),
        ('squirgling', 'Squirgling', 73569, 'star_eater', unit_script('the Squirgling', h(73569), [])),
        ('chaos_orb', 'Chaos Orb', 73611, 'star_eater', unit_script('the Chaos Orb', h(73611), [])),
        ('astral_shard', 'Astral Shard', 73661, 'star_eater', unit_script('the Astral Shard', h(73661), [])),
        ('scanning_eye', 'Scanning Eye', 66021, 'robomination', unit_script('the Scanning Eye', h(66021), [])),
        ('rogue_asteroid', 'Rogue Asteroid', 66233, 'starmap', unit_script('the Rogue Asteroid', h(66233), [])),
        ('world_ender', 'World Ender', 66234, 'starmap', unit_script('the World Ender', h(66234), [])),
        ('cassus', 'Cassus', 66165, 'starmap', unit_script('the planet Cassus', h(66165), [])),
        ('aldinari', 'Aldinari', 66155, 'starmap', unit_script('the planet Aldinari', h(66155), [])),
        ('vulpes_nix', 'Vulpes Nix', 66166, 'starmap', unit_script('the planet Vulpes Nix', h(66166), [])),
        ('spark_plug', 'Spark Plug', 66050, 'engineers', unit_script('the Spark Plug', h(66050), [])),
        ('fusion_core', 'Fusion Core', 73111, 'engineers', unit_script('the Fusion Core', h(73111), [])),
        ('cooling_turbine', 'Cooling Turbine', 73112, 'engineers', unit_script('the Cooling Turbine', h(73112), [])),
        ('lubricant_nozzle', 'Lubricant Nozzle', 73113, 'engineers', unit_script('the Lubricant Nozzle', h(73113), [])),
    ]


# every creature the scripts spawn that the research blocks may not list (added with gen_common.creature_obj when missing)
EXTRA_ADDS = {
    'swabbie_skili': [],
    'robomination': [66021, 73310],
    'engineers': [],
    'mordechai_redmoon': [66090, 66056],
    'star_eater': [73569, 73611, 73661, 73575],
    'starmap': [66155, 66166, 66172, 73622],
    'laveka': [66041, 72773, 74830, 73691],
}


# the event's objectives each boss's script keeps in the data (#242: no objective id in the scripts' code); the
# challenges' ids are PublicEventObjective rows 5280-5286 (Immortal) and 5348-5354 (derived, texts in the basis)
BOSS_OBJECTIVES = {
    'swabbie_skili': dict(kill=4558, immortal=5280, challenges={'launch': (5348, 'earned')}),
    'robomination': dict(kill=4549, immortal=5281, challenges={'arms': (5349, 'held')}),
    'engineers': dict(kill=4550, immortal=5282, challenges={'heat': (5350, 'held')}, meters={'engine_heat': 5269}),
    'mordechai_redmoon': dict(kill=4554, immortal=5283, challenges={'time': (5351, 'held')}),
    'star_eater': dict(kill=4556, immortal=5284, challenges={'supernova': (5352, 'held')}, before=[(4555, 7)]),
    'starmap': dict(kill=4620, immortal=5285, challenges={'impact': (5353, 'held')}),
    'laveka': dict(kill=4621, immortal=5286, challenges={'apparitions': (5354, 'earned')}),
}


def objectives_block(boss):
    o = BOSS_OBJECTIVES[boss]
    out = {'kill': o['kill'], 'immortal': o['immortal'],
           'challenges': {k: {'id': i, 'mode': m} for k, (i, m) in o['challenges'].items()},
           'provenance': 'derived',
           'basis': 'PublicEventObjective %d (the kill), %d (Immortal) and the challenges %s of event 705 (derived); a held challenge succeeds when the boss dies unless a script failed it, an earned one when a script earned it' % (
               o['kill'], o['immortal'], ', '.join(str(i) for i, _ in o['challenges'].values()))}
    if o.get('meters'):
        out['meters'] = o['meters']
    if o.get('before'):
        out['before'] = [{'id': i, 'amount': n} for i, n in o['before']]
    return out


# ---------------------------------------------------------------------------------------------
# minibosses (the generic runner)

MB = 'derived (spells) / reference (mechanics: RaidCore Encounters/RMT/miniboss) / guess (cadence)'


def mini(key, health, abilities, interrupt_armor=None, phases=None, leash=90.0):
    enc = {
        'tuning': tuning(health),
        'leash_range': leash,
        'auto_attack': True,
        **engaged(key),
        'phases': phases or [ph(1, 100, 'reference', 'One phase')],
        'abilities': abilities,
    }
    if interrupt_armor is not None:
        enc['interrupt_armor'] = interrupt_armor
    return {'label': MB, 'basis': DOC + ' "Minibosses" (' + key + '); ' + HEALTH_NOTE, 'encounter': enc}


def minibosses(h):
    m = lambda n, s, f, e, t, note, b, **kw: sp(n, s, f, e, t, note, b, **kw)
    return {
        'chief_warden_lockjaw': mini('chief_warden_lockjaw', h['chief_warden_lockjaw'], [
            m('Blaze Shackles', 87617, 10000, 22000, 'random_player', 'reference (interrupt)  / ' + CADENCE, 'Spell4 87617 (cast 1 s)'),
            m('Earthshaker', 87260, 18000, 30000, 'self', CADENCE, 'Spell4 87260 (range 100, knock)')], interrupt_armor=1),
        'skooty': mini('skooty', h['skooty'], [
            m('Pulse Cannon', 87507, 8000, 20000, 'target', 'reference / ' + CADENCE, 'Spell4 87507 (4.5 s channel, cone r10 30 deg)'),
            m('Batten Down the Hatches', 86957, 16000, 34000, 'random_player', 'reference (Jumpstart bombs) / ' + CADENCE, 'Spell4 86957 (cast 5 s)')]),
        'thrag': mini('thrag', h['thrag'], [
            m('Gigavolt', 87272, 8000, 18000, 'random_player', 'reference / ' + CADENCE, 'Spell4 87272 (cast 3 s) -> 87273 circle r6'),
            m('Ratchet Bomb', 87270, 16000, 34000, 'random_player', CADENCE, 'Spell4 87270 -> 87271 share circle r18')]),
        'fry_cook_yagar': mini('fry_cook_yagar', h['fry_cook_yagar'], [
            m('Greasy Belch', 87723, 6000, 16000, 'target', 'reference / ' + CADENCE, 'Spell4 87723 (cast 2.6 s, cone r20 55 deg)'),
            m('Turn Up the Heat', 87724, 14000, 32000, 'self', 'reference (Grease Fire) / ' + CADENCE, 'Spell4 87724 (10 s channel, circle r3.5)'),
            m('Saucesplosion', 86814, 24000, 44000, 'self', 'reference (Garbage Disposal) / ' + CADENCE, 'Spell4 86814 (cast 3 s)')]),
        'mixmaster_kino': mini('mixmaster_kino', h['mixmaster_kino'], [
            m('Sick Beats', 85497, 8000, 40000, 'self', 'reference (jump to avoid; speeds up) / derived (Spell4 85497 cast 21 s, room square)', 'Spell4 85497 -> 85528'),
            m('Drop the Bass', 85500, 30000, 40000, 'self', 'reference (every 40 s: the raid wipe unless interrupted) / derived (Spell4 85500 cast 20 s)', 'Spell4 85500'),
            m('Record Spin', 85663, 18000, 30000, 'random_player', CADENCE, 'Spell4 85663 (cast 5 s)')], interrupt_armor=2),
        'cropper_ghodeke': mini('cropper_ghodeke', h['cropper_ghodeke'], [
            m('Smoldering Seed', 86836, 8000, 20000, 'random_player', 'reference (Scorching Stumpkin) / ' + CADENCE, 'Spell4 86836 (cast 1 s) -> 86837'),
            m('Rotten Seed', 86902, 16000, 30000, 'random_player', 'reference (Rotten Rootbrute) / ' + CADENCE, 'Spell4 86902 (cast 3 s)'),
            m('Clinging Seed', 86896, 24000, 40000, 'random_player', CADENCE, 'Spell4 86896 (cast 1 s)')]),
        'rackmaster_antru': mini('rackmaster_antru', h['rackmaster_antru'], [
            m('Coercive Punishment', 86747, 10000, 26000, 'random_player', CADENCE, 'Spell4 86747 (cast 7.5 s)'),
            m('Interro Spin', 87755, 6000, 16000, 'self', CADENCE, 'Spell4 87755 (cast 1 s, circle r8)'),
            m('Aqua Blast', 87777, 18000, 30000, 'random_player', CADENCE, 'Spell4 87777 (cast 3 s, circle r5)')]),
        'lootwatcher_korgh': mini('lootwatcher_korgh', h['lootwatcher_korgh'], [
            m('Marauder Cleave', 85695, 6000, 14000, 'target', CADENCE, 'Spell4 85695 (cast 2 s, circle r8)'),
            m('Security Sweep', 85730, 14000, 34000, 'self', 'reference (whirlwind) / ' + CADENCE, 'Spell4 85730 (cast 9 s, circle r10-15)'),
            m('Overcharge Coil', 87744, 24000, 44000, 'self', CADENCE, 'Spell4 87744 (cast 3 s)')]),
        'bilgebreath': mini('bilgebreath', h['bilgebreath'], [
            m('Slime Spew', 87710, 6000, 14000, 'target', CADENCE, 'Spell4 87710 (cast 3.5 s, cone r20 20 deg)'),
            m('Foul Aura', 87712, 16000, 34000, 'self', CADENCE, 'Spell4 87712 (cast 9 s, circle r15)'),
            m('Filth Fling', 87646, 10000, 20000, 'random_player', CADENCE, 'Spell4 87646 (cast 1.6 s, circle r4)')]),
        'torpedo_bay': mini('torpedo_bay', h['torpedo_bay'], [
            m('Caustic Warhead', 87690, 21000, 42000, 'random_player', 'reference (21 s first, then 42 s) / derived (Spell4 87690 healing nerf)', 'Spell4 87690'),
            m('Incendiary Warhead', 87693, 31500, 42000, 'random_player', 'reference (alternates with the other) / derived (Spell4 87693 root)', 'Spell4 87693'),
            m('Missile Barrage', 87698, 12000, 24000, 'random_player', CADENCE, 'Spell4 87698 (circle r3.5)')]),
        'luki_dudli_2': mini('luki_dudli_2', h['torpedo_bay'], [
            m('Flashbang Warhead', 87692, 21000, 42000, 'random_player', 'reference (21 s first, then 42 s) / derived (Spell4 87692 disorient)', 'Spell4 87692'),
            m('Radioactive Warhead', 87691, 31500, 42000, 'random_player', 'reference / derived (Spell4 87691 damage nerf)', 'Spell4 87691')]),
        'bridge_officers': mini('bridge_officers', h['bridge_officers'], []),
        'bonedoctor_muburu': mini('bonedoctor_muburu', h['bonedoctor_muburu'], [
            m('Whirling Cleaver', 87673, 8000, 18000, 'random_player', CADENCE, 'Spell4 87673 (cast 1 s, circle r3)'),
            m('Cleaver Toss', 87672, 14000, 26000, 'random_player', CADENCE, 'Spell4 87672 (cast 2 s)'),
            m('Bonespew', 87687, 20000, 30000, 'target', CADENCE, 'Spell4 87687 (cast 2.75 s, cone r70 40 deg)')]),
        'headshrinker_wgasa': mini('headshrinker_wgasa', h['headshrinker_wgasa'], [
            m('Spirit Barrage', 87716, 8000, 20000, 'random_player', CADENCE, 'Spell4 87716 (circle r4)'),
            m('Moodie Flame', 87750, 14000, 24000, 'target', CADENCE, 'Spell4 87750 (cone r16 40 deg)'),
            m('Soulshatter', 87709, 22000, 40000, 'self', CADENCE, 'Spell4 87709 (cast 2 s)')]),
        'untombed_horror': mini('untombed_horror', h['untombed_horror'], [
            m('Sheer Terror', 86974, 8000, 20000, 'random_player', CADENCE, 'Spell4 86974 (cast 1.5 s, cone r40 30 deg)'),
            m('Bone Cage', 86975, 16000, 30000, 'random_player', CADENCE, 'Spell4 86975 (cast 2 s, square 6)')]),
        'tiny': mini('tiny', h['tiny'], [
            m('Infectious Pustule', 86950, 8000, 18000, 'random_player', CADENCE, 'Spell4 86950 (circle r12)'),
            m('Putrid Pummeling', 86953, 14000, 26000, 'target', CADENCE, 'Spell4 86953 (healing absorb)'),
            m('Festering Stench', 86954, 20000, 40000, 'self', CADENCE, 'Spell4 86954')]),
    }


# ---------------------------------------------------------------------------------------------
# trash kits: the Spell4 rows whose developer text names the role ("[RMT] Trash - Grund Brawler - ...");
# which creature has which role is read from its name (guess)

TRASH_KITS = {
    72756: [('Aggravated Assault', 87309)],
    72757: [('Foul Toss', 87310)],
    72759: [('Six Shot Sniper', 87313)],
    72760: [('Curse of Shared Fate', 87311)],
    72892: [('Fisticuffs', 87254)],
    72893: [('Charged Shot', 87257)],
    72894: [('Overhand Smash', 87243)],
    72895: [('Blaze Shackles', 87251)],
    75210: [('Regenerative Volley', 87240)],
    75219: [('Bilge Rush', 87283)],
    75240: [('Slime Sac', 87315), ('Sticky Slime', 87316)],
    75556: [('Pound the Deck', 87642)],
    75557: [('AntiGrav Grenade', 87640)],
    75561: [('Rivet Thrower', 87870)],
    75630: [('Syringe Storm', 87820)],
    75631: [('Syringe Storm', 87820), ('Medical Emergency', 87822)],
    75632: [('Deadeye', 87923)],
    75645: [('Rocket Salvo', 87871)],
}


def trash_script(cid, name):
    abilities = []
    for i, (an, spell) in enumerate(TRASH_KITS.get(cid, [])):
        abilities.append(ab(an, spell, 4000 + 3000 * i, 12000 + 5000 * i, 'target' if i == 0 else 'random_player',
                            'derived (spell, cast) / guess (which creature casts it, from the role in the spell\'s developer text; cadence)',
                            'Spell4 %d, "[RMT] Trash - ..." (derived); %s is given it by its name (guess)' % (spell, name), jitter=1500))
    return {'label': 'derived (spells) / guess (assignment, cadence)',
            'basis': 'Kit: the Spell4 rows whose developer text names the role (derived); the assignment to the creature and the cadences are guesses',
            'encounter': {'tuning': tuning(None), 'leash_range': 50.0, 'auto_attack': True, 'events': False,
                          'phases': [ph(1, 100, 'derived', 'Trash: one phase')], 'abilities': abilities}}


# Trash packs: (id, centre, [creature ids], basis). Positions are guesses along the route the objectives give.
PACKS = [
    ('rmt-brig-1', (17.0, 640.0, -390.0), [72895, 72892, 72892, 75210], 'the Brig after the hub: Wardens, Brawlers and a Resuscitator ("Fight your way through the Brig", 10 kills)'),
    ('rmt-brig-2', (-10.0, 632.0, -460.0), [72892, 72892, 72894, 72894], 'the Brig, mid way: Brawlers and Booty Pillagers'),
    ('rmt-brig-3', (-36.0, 624.0, -525.0), [72895, 72895, 75210], 'the Brig before Chief Warden Lockjaw'),
    ('rmt-shredder-1', (60.0, 619.0, -690.0), [72756, 72757, 72759, 72760], 'the way to the Shredder (the test teleport lands near here)'),
    ('rmt-tunnel-1', (-20.5, 600.3, -1040.0), [75240, 75240, 75219, 75219, 75219], 'the Waste Relocation Tunnels'),
    ('rmt-bowels-1', (24.0, -203.0, -1262.0), [75240, 75240, 75219, 75219], 'the Bowels of the Ship before the Robomination'),
    ('rmt-eng-1', (300.0, -196.0, -1030.0), [72752, 72752, 72753, 72754, 72755], 'Engineering, the bots before Skooty'),
    ('rmt-eng-2', (390.0, -196.0, -1060.0), [72752, 72753, 72753, 72755], 'Engineering, the bots before Thrag'),
    ('rmt-crew-1', (58.8, -165.0, -470.0), [72893, 72893, 72892, 72894, 72895], 'the Crew Quarters hall'),
    ('rmt-torpedo-1', (60.0, 4.0, 20.0), [75556, 75556, 75557, 75561], 'the Torpedo Bay'),
    ('rmt-deck-1', (-82.2, 350.8, 430.0), [75557, 75557, 75556, 75561], 'the Marauder\'s Flight Deck, before Star-Eater'),
    ('rmt-bridge-1', (-4.9, 203.3, 960.0), [75561, 75561, 75557], 'the Bridge'),
    ('rmt-medbay-1', (-345.0, 226.9, 267.0), [75630, 75631, 75632, 75632], 'the Medbay'),
    ('rmt-medbay-2', (-300.0, 230.0, 215.0), [75631, 75631, 75630], 'the Medbay, the side ward'),
    ('rmt-morgue-1', (-562.0, 229.4, 146.6), [72760, 72759, 72759, 72756], 'the Morgue'),
]


def ring(centre, n, radius):
    x, y, z = centre
    if n == 1 or radius == 0:
        return [(x, y, z)] * n
    return [(round(x + radius * math.cos(2 * math.pi * k / n), 2), y, round(z + radius * math.sin(2 * math.pi * k / n), 2)) for k in range(n)]


TURRETS_AT = STAR_EATER_AT
BRIDGE_AT = (-4.9, 203.3, 1001.8)  # 50039

# the Brig's kills for "Fight your way through the Redmoon Terror Brig" (objective 4591, 10 kills)
BRIG_KILLS = [72895, 72892, 72894, 75210]
CREW_MINIS = [72876, 72875, 72874, 72879, 72878, 72877]


def main():
    doc = json.load(open(DOC_PATH))
    doc['generated_by'] = 'tools/research/gen_raid.py (research), tools/research/redmoon_terror.py (Levels 1-2)'
    wired = ' Wired into code: tools/research/redmoon_terror.py, BezgelorWorld.Scripts.RedmoonTerror.'
    doc['meta']['description'] = doc['meta']['description'].replace(' Not wired into code.', '').replace(wired, '') + wired

    bosses_old = [e for e in doc['encounters'] if e.get('role') != 'miniboss']
    by_key = {e['id']: e for e in bosses_old}

    # creatures the scripts spawn, missing from the research blocks
    need = {k: [c for c in ids if not any(x['creature_id'] == c for x in by_key[k]['creatures'] + by_key[k]['adds'])] for k, ids in EXTRA_ADDS.items()}
    if any(need.values()):
        sys.path.insert(0, HERE)
        from gen_common import creature_obj  # noqa: E402  (needs RESEARCH_CACHE)
        for k, ids in need.items():
            for c in ids:
                by_key[k]['adds'].append(creature_obj(c))

    est = {}
    for e in bosses_old:
        for c in e['creatures'] + e['adds']:
            est[c['creature_id']] = c.get('est_max_health')
    for m in doc['minibosses']:
        for c in m['creatures']:
            est[c['creature_id']] = c.get('est_max_health')

    def h(cid):
        v = est.get(cid)
        return v if v and v > 1000 else None

    hm = {m['key']: h(m['creatures'][0]['creature_id']) for m in doc['minibosses']}

    doc['level'] = {'normal_creature_level': 50, 'veteran_creature_level': 50, 'queue_min': 50, 'provenance': 'derived',
                    'basis': 'Creature2 levels of every [RMT] unit are 50 (redmoon-terror.json creatures); the wiki gives level 50 (' + FACTS + ')'}
    doc['difficulties'] = {
        'normal': {'note': 'the raid has one difficulty (Raid Prime 20 Man rows)'},
        'veteran': {'note': 'the game mode dialog offers raids as veteran only (Instances.Rules.game_mode_dialog); the same creatures and tuning'},
    }
    doc['expected_completion_minutes'] = 150
    doc['expected_completion_basis'] = 'guess: seven bosses and the minibosses; no retail clear time is recorded in the sources we can read'
    doc['coordinate_note'] = 'position = [x, y, z] with y up (WorldLocation2 position0..2)'

    portal = next(e for e in doc['entrances'] if e['kind'] == 'open_world_portal')
    doc['entrances'] = [
        {'kind': 'start', 'position': list(START), 'yaw': 0.0, 'world_location_id': 52907, 'world_id': 3032, 'provenance': 'guess',
         'basis': 'WorldLocation2 52907 on the deck of the Redmoon Terror (derived: the destination of Spell4 87008 "Back to the Deck", which says "Returns you to the deck of the Redmoon Terror", '
                  'and the place of the test objective 5221); that the raid starts on the deck, above the Brig, is a guess'},
        portal,
        {'kind': 'exit_portal', 'creature_id': 75507, 'world_id': 3032, 'position': [START[0] + 8.0, START[1], START[2] + 8.0], 'provenance': 'guess',
         'basis': 'Creature2 75507 "Redmoon Getaway Ship" (internal "[RMT] Entrance - Zone Out", InstancePortal 268 "Disembark from the Redmoon Terror", derived); beside the start, 8 m off (guess: '
                  'the internal name says it is at the entrance); a second one stands by Laveka\'s room after the kill (designed)'},
    ]
    doc['lockout'] = {'period': 'weekly', 'provenance': 'reference',
                      'basis': 'weekly, Wednesday 2am PST; any boss or miniboss kill saves (' + WIKI + 'Raid); every encounter of this file saves on its kill'}
    doc['teleports'] = [{'key': k, 'spell4_id': sp_, 'world_location_id': wl, 'name': name, 'position': list(pos), 'provenance': 'derived',
                         'basis': ('Spell4 %d (%s), its Teleport effect -> WorldLocation2 %d' % (sp_, 'the client\'s progression teleporter' if kind == 'progression' else 'the "PTR ONLY" teleport of the developers\' test console', wl))}
                        for k, sp_, wl, name, pos, kind in TELEPORTS]

    # -- spawns ----------------------------------------------------------------------------
    spawns = []
    old_spawns = {s['id']: s for s in doc['spawns'] if s.get('role') in ('boss', 'miniboss')}

    def add(sid, cid, pos, role, encounter, basis, provenance='guess', yaw=0.0, **kw):
        s = {'id': sid, 'creature_id': {'normal': cid}, 'position': [round(c, 2) for c in pos], 'yaw': yaw, 'role': role, 'encounter': encounter,
             'faction1': 1209, 'faction2': 1209, 'provenance': provenance, 'basis': basis}
        s.update(kw)
        spawns.append(s)

    add('swabbie_skili', 68655, SHREDDER_START, 'boss', 'swabbie_skili', 'the start of the walk: RaidCore Shredder.lua START_POSITION (reference); the objective anchor 48981 (-21, 597.9, -895.6) is mid bridge')
    add('robomination', 66085, ROBO_AT, 'boss', 'robomination', 'objective 4549 anchor WorldLocation2 47627 (derived), the middle of the compactor grid anchors 51435-51442')
    add('wilbargh', 65758, (267.3, -212.7, -830.8), 'boss', 'engineers', 'the Warrior (hammer) starts on the Spark Plug platform: RaidCore Engineers.lua (reference); WorldLocation2 51418 (derived) is a platform; which of the three anchors is which is a guess')
    add('orvulgh', 65759, (311.9, -212.7, -1000.8), 'boss', 'engineers', 'the Engineer (gun) starts on the Cooling Turbine platform (reference); WorldLocation2 51420 (derived); which anchor is which is a guess')
    add('mordechai_redmoon', 65800, MORDECHAI_AT, 'boss', 'mordechai_redmoon', 'objective 4554 anchor WorldLocation2 48987 (derived)')
    add('star_eater', 72758, STAR_EATER_AT, 'boss', 'star_eater',
        'no objective anchor: WorldLocation2 53159 (-4.3, 351.2, 493.3, zone 6004/5990, derived) is 100 m past the test teleport\'s landing 51547 on the same floor (guess)')
    add('navigation_core', 73622, STARMAP_AT, 'boss', 'starmap', 'objective 4619/4620 anchor WorldLocation2 51708 (derived), RaidCore Alpha Cassus position; the holo panel that starts the simulation (Spell4 85595 Engage Simulation)')
    add('laveka', 65997, LAVEKA_AT, 'boss', 'laveka', 'objective 4621 anchor WorldLocation2 51601 (derived) = the room centre in RaidCore Laveka.lua (reference)')

    for m in doc['minibosses']:
        key = m['key']
        if key == 'anti_boarding_turrets':
            continue
        sp0 = m['spawn']
        pos = sp0['position'] if sp0 else None
        if key == 'bridge_officers':
            for i, (c, p) in enumerate(zip(m['creatures'], ring(BRIDGE_AT, 4, 8.0))):
                add('bridge_officer-%d' % (i + 1), c['creature_id'], p, 'miniboss', key, 'objective 4557 anchor WorldLocation2 50039 (derived); the four officers stand on a 8 m ring around it (guess)')
            continue
        if key == 'torpedo_bay':
            c1, c2 = m['creatures'][0], m['creatures'][1]
            add('torpedo_bay', c1['creature_id'], pos, 'miniboss', key, 'objective 4598 anchor WorldLocation2 49183 (derived)')
            add('torpedo_bay-2', c2['creature_id'], (pos[0] + 8.0, pos[1], pos[2]), 'miniboss', 'torpedo_bay', 'objective 4599 anchor WorldLocation2 49183 (derived), 8 m beside Luk\'ki (guess)')
            continue
        o = old_spawns.get(key)
        add(key, m['creatures'][0]['creature_id'], pos, 'miniboss', key, ('objective %d anchor WorldLocation2 %d (derived)' % (m['objective_id'], sp0['world_location2_id'])) if sp0 else 'no anchor (guess)')

    # the seven turrets of "Destroy the Anti-Boarding Turrets on the deck" (4555)
    for i, p in enumerate(ring(TURRETS_AT, 7, 38.0)):
        add('anti_boarding_turret-%d' % (i + 1), 75645, p, 'trash', 'anti_boarding_turrets', 'seven on a ring of 38 m around Star-Eater\'s arena (guess); objective 4555 asks for seven (derived)')

    for pid, centre, ids, basis in PACKS:
        for i, (cid, pos) in enumerate(zip(ids, ring(centre, len(ids), 4.0))):
            add('%s-%d' % (pid, i + 1), cid, pos, 'trash', None, basis + '; places on a 4 m ring around a point near the anchors (guess)', pack=pid)
            spawns[-1].pop('encounter')
    doc['spawns'] = spawns

    # -- encounters --------------------------------------------------------------------------
    scripts = {
        'swabbie_skili': swabbie_script(h(68655)),
        'robomination': robomination_script(h(66085)),
        'engineers': engineers_script('hammer', h(65758), True),
        'mordechai_redmoon': mordechai_script(h(65800)),
        'star_eater': star_eater_script(h(72758)),
        'starmap': starmap_script(h(66154)),
        'laveka': laveka_script(h(65997)),
    }
    bosses = []
    for e in bosses_old:
        e['role'] = 'boss'
        e['script'] = scripts[e['id']]
        if e['id'] == 'engineers':
            e['defeated_by'] = [65758, 65759]
        if e['id'] == 'starmap':
            e['creature_id'] = {'normal': 66154}
            e['objective_id'] = 4620
        e['objectives'] = objectives_block(e['id'])
        bosses.append(e)

    mk = minibosses(hm)
    minis = []
    for m in doc['minibosses']:
        if m['key'] == 'anti_boarding_turrets':
            continue
        c0 = m['creatures'][0]
        entry = {'id': m['key'], 'name': c0['name'].split('{')[0], 'role': 'miniboss', 'objective_id': m['objective_id'],
                 'creature_id': {'normal': c0['creature_id']}, 'location': m['spawn'], 'script': mk[m['key']],
                 'provenance': 'derived', 'basis': 'minibosses[] research block (' + (m['objective_text'] or '') + ')'}
        if m['key'] == 'torpedo_bay':
            entry['defeated_by'] = [72880, 72881]
            entry['name'] = "Munitions Specialist Luk'ki and Torpedo Technician Dud'li"
            entry['extra_objectives'] = [4599]
        if m['key'] == 'bridge_officers':
            entry['name'] = 'Marauder Officers'
            entry['progress'] = 4
            entry['defeated_by'] = [72884, 72885, 72886, 72887]
        minis.append(entry)
    doc['encounters'] = bosses + minis

    # -- units (scripted parts of an encounter) -----------------------------------------------
    us = []
    for uid, name, cid, enc, sc in units(h):
        us.append({'id': uid, 'name': name, 'creature_id': {'normal': cid}, 'encounter': enc, 'script': sc})
    us.append({'id': 'dudli_luki_partner', 'name': "Torpedo Technician Dud'li", 'creature_id': {'normal': 72881}, 'encounter': 'torpedo_bay', 'script': mk['luki_dudli_2']})
    doc['units'] = us

    # -- trash --------------------------------------------------------------------------------
    for t in doc['trash']:
        cid = t['creature_id'] if isinstance(t['creature_id'], int) else t['creature_id']['normal']
        t['id'] = 'trash_%d' % cid
        t['creature_id'] = {'normal': cid}
        t['role'] = 'trash'
        t['script'] = trash_script(cid, t['name'].split('{')[0])
    known = {t['creature_id']['normal'] for t in doc['trash']}
    missing = {cid for _, _, ids, _ in PACKS for cid in ids} - known
    assert not missing, missing

    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    open(DOC_PATH, 'a').write('\n')

    write_event(doc)
    print('redmoon-terror.json: %d spawns, %d encounters, %d units, %d trash; event 705 written' % (len(spawns), len(doc['encounters']), len(us), len(doc['trash'])))


# ---------------------------------------------------------------------------------------------
# public event 705

IMMORTAL = [5280, 5281, 5282, 5283, 5284, 5285, 5286]
CHALLENGES = [5348, 5349, 5350, 5351, 5352, 5353, 5354]
MINI_OBJECTIVES = {4552: 72872, 4553: 72873, 4592: 72876, 4593: 72875, 4594: 72874, 4595: 72879, 4596: 72878, 4597: 72877,
                   4598: 72880, 4599: 72881, 4613: 72888, 4623: 72889, 4625: 72890, 5141: 72891}


def write_event(doc):
    ev = json.load(open(EVENTS_PATH))
    ev['events'] = [e for e in ev['events'] if e.get('id') != 705]
    credit = {'4590': {'kill': [75214]}, '4558': {'kill': [68655]}, '4549': {'kill': [66085]}, '4550': {'kill': [65758, 65759]}, '4554': {'kill': [65800]},
              '4556': {'kill': [72758]}, '4620': {'kill': [66154]}, '4621': {'kill': [65997]}, '4555': {'kill': [75645]},
              '4591': {'kill': BRIG_KILLS}, '4551': {'kill': CREW_MINIS}, '4617': {'kill': [72884, 72885, 72886, 72887]}}
    for o, c in MINI_OBJECTIVES.items():
        credit[str(o)] = {'kill': [c]}
    # the progress objectives (find a way in, investigate, break back in) are done by being there
    enter = [4605, 4547, 4611, 4612, 4557, 4619]
    counts = {'4591': 10, '4551': 4, '4555': 7, '4617': 4}
    counts.update({str(o): 1 for o in IMMORTAL + CHALLENGES})
    sequence = [[4590], [4558], [4549], [4550], [4554], [4555], [4556], [4620], [4621]]
    in_seq = {o for step in sequence for o in step}
    bonus = [4605, 4547, 4604, 4611, 4612, 4557, 4619, 4591, 4551, 4600, 4617] + sorted(MINI_OBJECTIVES) + IMMORTAL + CHALLENGES
    bonus = [o for o in bonus if o not in in_seq]
    ev['events'].append({
        'id': 705,
        'name': 'Redmoon Terror (world 3032)',
        'label': 'designed. Objectives, texts, counts and anchors are the client tables (derived, PublicEvent 705 / PublicEventObjective 4547-5354). '
                 'The order follows the public record (reference, ' + WIKI + 'Redmoon_Terror and Redmoon_Rising, RaidCore): Lockjaw opens the way out of the Brig (4590), then Swabbie Ski\'Li (4558), the Robomination (4549), '
                 'the Engineers (4550), Mordechai (4554), the seven turrets (4555) and Star-Eater (4556), the Starmap (4620) and Laveka (4621); the minibosses, the progress steps and the '
                 'challenges are bonus objectives (any order). Challenges are held by the map script (RedmoonTerror) and advanced when their boss dies unless failed. The meters (Oxygen 4653, Engine Heat 5269) '
                 'are set by the bosses\' scripts. No medal: raids had none.',
        'start': {'kind': 'script'},
        'scope': 'instance',
        'sequence': sequence,
        'bonus': bonus,
        'enter': enter,
        # Star-Eater stands among the seven turrets of the step before him (4555): killed while one of them still stands, he
        # counts when his step opens, else his and every later step of the tracker stay open. His death opens the way to the
        # Starmap, so Alpha Cassus (4620) can fall early the same way.
        'early_kills': [4556, 4620],
        # Laveka's objective carries the completes-the-event flag; the map script ends the event itself, after the challenges
        'no_complete': [4621],
        'counts': counts,
        'credit': credit,
    })
    json.dump(canonicalise(ev), open(EVENTS_PATH, 'w'), indent=2, ensure_ascii=False)
    open(EVENTS_PATH, 'a').write('\n')


if __name__ == '__main__':
    main()
