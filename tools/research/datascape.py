#!/usr/bin/env python3
"""Datascape, Levels 1-2 (docs/research/2026-10-13-datascape.md).

Patches apps/bezgelor_data/priv/data/instances/datascape.json (the research pass that
produced the file is docs/raids/datascape.md) and writes the raid's public event
definition (event 157 in public_event_dungeons.json). Every value carries a label:

  derived    from the client tables (the table and row are in the basis)
  reference  from a public guide, addon or wiki (the URL is in the basis)
  guess      our extrapolation (the reasoning is in the basis)
  designed   a value chosen here (docs/design/designed-values.md "Datascape")

The client tables give the spells (casts, telegraphs, effects), the creatures, the
public event's objectives and the WorldLocation2 anchors. Creature2 links to no spell,
so a kit is the Spell4 rows whose developer text names the encounter ("[DS] e385 -
Eldan Sentinels - Purge", "[DS] Trash - Water Room - Yeti - Breath"). Phases, timers
and the order come from the guides and RaidCore; the rest (cadences, places of trash
and props) is labelled guess.

    python3 tools/research/datascape.py

Idempotent: it rewrites the blocks it owns from the research blocks already in the file
(`est_max_health` of the creatures, which tools/ground_truth/apply_facts.py set from
archived Jabbithole, is read, never written).
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
DOC_PATH = os.path.join(DATA, 'instances', 'datascape.json')
EVENTS_PATH = os.path.join(DATA, 'public_event_dungeons.json')

WIKI = 'https://wildstar.fandom.com/wiki/'
RAIDCORE = 'https://github.com/Immemor/RaidCore/blob/master/Encounters/DS'
LUI = 'https://github.com/laserloui/LUI-BossMods/tree/master/Encounters/DS'
OJ = 'https://web.archive.org/web/20171128/https://www.origination-jabbit.com/index.php/Guides/--ds/'
DOC = 'docs/raids/datascape.md'

sys.path.insert(0, os.path.join(ROOT, 'tools', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)

# Health: the original game's. A creature has the health of its archived page (applied to `est_max_health` by
# tools/ground_truth/apply_facts.py), else the client-table formula. The page of an Elemental Guardian gives one for each
# pairing, which Datascape.ElementalGuardian sets (@pair_health); the data has the formula's for one alone. Until 1.2.13 it was
# 0.45 of that, Gloomclaw 7,000,000 and the Maelstrom Authority 4,500,000 (set with the encounter simulator).
# place_health.json has the one value that lowers the place again (docs/design/designed-values.md "Datascape").
HEALTH_NOTE = "health: the original game's (the archived page, else the client formula)"
# 1.0, the retail formula unscaled (the former 0.1 was a bot-simulator stopgap, GitHub #169)
DAMAGE_SCALE = 1.0

MODULE_ROOT = 'Datascape.'


def tuning(health=None, scale=DAMAGE_SCALE):
    t = {}
    if health:
        t['health'] = health
    if scale is not None:
        t['damage_scale'] = scale
    return {'normal': dict(t), 'veteran': dict(t)}


def ab(name, spell, first, every, target, label, basis, phases=None, jitter=0, hazard=None, burst=None, actions=None, while_casting=False, anchor=False):
    a = {'name': name, 'spell4_id': spell, 'first_ms': first, 'every_ms': every, 'jitter_ms': jitter, 'target': target}
    if phases:
        a['phases'] = phases
    if hazard:
        a['hazard'] = hazard
    if burst:
        a['burst'] = burst
    if actions:
        a['actions'] = actions
    if while_casting:
        a['while_casting'] = True
    if anchor:
        a['anchor'] = True
    a['label'] = label
    a['basis'] = basis
    return a


def ph(pid, below, label, basis, on_enter=None):
    p = {'id': pid, 'health_below': below, 'label': label, 'basis': basis}
    if on_enter:
        p['on_enter'] = on_enter
    return p


def engaged(boss):
    return {
        'on_aggro': [{'signal': 'map', 'name': 'boss_engaged', 'data': {'boss': boss}}],
        'on_reset': [{'signal': 'map', 'name': 'boss_reset', 'data': {'boss': boss}}],
    }


SPELL = 'derived (spell, cast, telegraph: Spell4 / Spell4Telegraph)'
CADENCE = 'guess (cadence: no published timer)'


def rc(name):
    return 'reference (RaidCore ' + RAIDCORE + '/' + name + ')'


def script(label, basis, module, enc):
    s = {'label': label, 'basis': basis, 'encounter': enc}
    if module:
        s['module'] = MODULE_ROOT + module
    return s


# ---------------------------------------------------------------------------------------------
# 1. System Daemons (e385)

PURGE = 44006
POWER_SURGE = 43011


def daemon_script(role, health, primary):
    enc = {
        'tuning': tuning(health),
        'leash_range': 150.0,
        'auto_attack': True,
        'interrupt_armor': -1,
        'events': primary,
        **(engaged('system_daemons') if primary else {}),
        'phases': [
            ph(1, 100, 'reference', 'Tank and spank with Purge, Power Surge and Disconnect (' + WIKI + 'System_Daemons)'),
            ph('pillars1', 70 if primary else 0, 'reference', 'COMMENCING ENHANCEMENT SEQUENCE at 70 %: the pillar wall (N1-N3, S1-S3); ' + rc('SystemDaemons.lua'),
               on_enter=[{'signal': 'self', 'name': 'pillars'}] if primary else None),
            ph(2, 0, 'reference', 'Between the sequences (entered by the module)'),
            ph('pillars2', 30 if primary else 0, 'reference', 'The second sequence at 30 %: N1-N4, S1-S4',
               on_enter=[{'signal': 'self', 'name': 'pillars'}] if primary else None),
            ph(3, 0, 'reference', 'After the second sequence (entered by the module)'),
        ],
        'abilities': [
            ab('Purge', PURGE, 14000, 27000, 'random_player', SPELL + ' / ' + rc('SystemDaemons.lua') + ' (27 s per Daemon, first guess)',
               'Spell4 44006 -> 44013/44015 circle r5 spreading AoE (debuff 79399); stand still, double-jump to shrink it', phases=[1, 2, 3]),
        ],
    }
    return script('derived (spells, telegraphs) / reference (phases at 70 and 30 %, Disconnect, Purge, Power Surge, Firewall: RaidCore, Origination Jabbit) / guess (pillar positions, add waves, cadence)',
                  DOC + ' "1. System Daemons" (' + role + '); ' + HEALTH_NOTE,
                  'SystemDaemons', enc)


# ---------------------------------------------------------------------------------------------
# 2. Maelstrom Authority (e390)


def maelstrom_script(health):
    weather = ['air', 'ice', 'lightning']
    enc = {
        'tuning': tuning(health),
        'leash_range': 900.0,
        'auto_attack': True,
        'interrupt_armor': -1,
        **engaged('maelstrom_authority'),
        'phases': [
            ph(1, 100, 'reference', 'Opening: Shatter, then the first weather station at 25 s (' + rc('Maelstrom.lua') + ')'),
            ph('air', 0, 'reference', 'Weather cycle: Air (Wind Wall, Typhoon, Galeforce); entered by the module'),
            ph('ice', 0, 'reference', 'Weather cycle: Ice (Ice Breath, Crystallize, Freeze); entered by the module'),
            ph('lightning', 0, 'reference', 'Weather cycle: Lightning (Static Bombshell, Lightning Rod, Lightning Strike); entered by the module'),
        ],
        'abilities': [
            ab('Wind Wall', 44416, 6000, 18000, 'random_player', SPELL + ' / reference (Air) / ' + CADENCE, 'Spell4 44416 square 5 x 40, cast 3 s: wind columns under players', phases=['air']),
            ab('Galeforce', 44414, 9000, 22000, 'random_player', SPELL + ' / ' + CADENCE, 'Spell4 44414 square 8 x 120, cast 1.75 s', phases=['air']),
            ab('Ice Breath', 44510, 8000, 38000, 'self', SPELL + ' / reference (Ice: a 360 degree rotating breath) / ' + CADENCE, 'Spell4 44510 (cast 20 s) -> 44496 rect 12 x 70, 15 s channel', phases=['ice']),
            ab('Crystallize', 44501, 14000, 28000, 'random_player', SPELL + ' / reference (Ice: pulls five players together) / ' + CADENCE, 'Spell4 44501 (cast 2 s, circle r40) -> 44504 circle r7', phases=['ice']),
            ab('Freeze', 45326, 7000, 11000, 'random_player', SPELL + ' / reference (Ice: sliding puddles) / ' + CADENCE, 'Spell4 45326 (cast 3 s, circle r4)', phases=['ice']),
            ab('Static Bombshell', 44392, 10000, 36000, 'self', SPELL + ' / reference (Lightning: shareable shock) / ' + CADENCE, 'Spell4 44392 (cast 2 s, circle r80) -> 44394 Static Fallout ring 10-45', phases=['lightning']),
            ab('Lightning Rod', 44323, 6000, 30000, 'random_player', SPELL + ' / reference (Lightning, 20 s) / ' + CADENCE, 'Spell4 44323 (cast 20 s) -> 44325 ring 15-50', phases=['lightning']),
            ab('Lightning Strike', 44362, 5000, 8000, 'random_player', SPELL + ' / reference / ' + CADENCE, 'Spell4 44362 circle r3.5, cast 1.5 s', phases=['lightning']),
            ab('Shifting Currents', 44923, 20000, 45000, 'self', SPELL + ' / ' + CADENCE, 'Spell4 44923 square 120 x 120, cast 2.75 s', phases=weather),
        ],
    }
    return script('derived (spells, telegraphs, stations 45451-45453) / reference (weather order, station timers 25 s and 13 s: RaidCore, Origination Jabbit) / guess (cadence, platform ring)',
                  DOC + ' "2. Maelstrom Authority"; the platforms, Shatter, the weather cycle and the stations are Datascape.MaelstromAuthority',
                  'MaelstromAuthority', enc)


# ---------------------------------------------------------------------------------------------
# 3. Limbo Infomatrix (e392): three Keepers of Sands


def keeper_script(health, primary):
    enc = {
        'tuning': tuning(health),
        'leash_range': 200.0,
        'auto_attack': True,
        'interrupt_armor': -1,
        'events': primary,
        **engaged('limbo_infomatrix'),
        'phases': [ph(1, 100, 'reference', 'One phase; the Dehydration meter is the clock (objective 2609, 640 points)')],
        'abilities': [
            ab('Sand Trap', 66419, 9000, 15000, 'random_player', SPELL + ' / reference (Keeper) / ' + CADENCE, 'Spell4 66419 circle r5'),
            ab('Awaken Matrix', 66431, 14000, 28000, 'random_player', SPELL + ' / reference (Keeper) / ' + CADENCE, 'Spell4 66431 rect 3 x 18'),
            # No Desert Swarm: the area of 74376 belongs to a unit of its own (67771), which marks it for 2 s (74379). Cast by a
            # Keeper alone it has no warning, and stays on whom it touches for 180 s wherever they go. Not built yet.
        ],
    }
    return script('derived (spells, creatures 48041/48058/48096) / reference (Exhaust and Desiccate, antlion waves, worms: RaidCore, Origination Jabbit) / guess (cadence, positions)',
                  DOC + ' "3. Limbo Infomatrix"; the room (Exhaust, Desiccate, antlions, worms, the Dehydration meter) is Datascape.LimboInfomatrix',
                  'LimboInfomatrix', enc)


# ---------------------------------------------------------------------------------------------
# 4. Gloomclaw (e393)


def gloomclaw_script(health):
    p = ['p1', 'p2', 'p3', 'p4', 'p5']
    enc = {
        'tuning': tuning(health),
        'leash_range': 200.0,
        'auto_attack': True,
        'interrupt_armor': 8,
        **engaged('gloomclaw'),
        'phases': [
            ph('p1', 100, 'reference', 'Corruption Shield 100 % (objective 1557) ' + rc('Gloomclaw.lua')),
            ph('p2', 85, 'reference', 'Shield 85 %: Burrow to the next essence', on_enter=[{'signal': 'self', 'name': 'shield'}]),
            ph('p3', 65, 'reference', 'Shield 65 %', on_enter=[{'signal': 'self', 'name': 'shield'}]),
            ph('p4', 45, 'reference', 'Shield 45 %', on_enter=[{'signal': 'self', 'name': 'shield'}]),
            ph('p5', 25, 'reference', 'Shield 25 %', on_enter=[{'signal': 'self', 'name': 'shield'}]),
            ph('p6', 16, 'reference', 'Shield 16 %: the final phase (Manifest Corruption)', on_enter=[{'signal': 'self', 'name': 'shield'}]),
            ph('burrow', 0, 'guess', 'Burrowed between shield phases while the wave lives (entered by the module; no abilities)'),
        ],
        'abilities': [
            ab('Rupture', 44171, 35000, 41000, 'self', SPELL + ' / ' + rc('Gloomclaw.lua') + ' (first ~35 s, then 39-43 s)', 'Spell4 44171 (cast 4 s, circle r400): raid-wide, sets the fight back; interrupt armor 8 (patch 03/17/2015)',
               phases=p + ['p6']),
            ab('Plague Smash', 44043, 12000, 20000, 'random_player', SPELL + ' / reference (knockdown columns) / ' + CADENCE, 'Spell4 44043 square 10 x 100, cast 1.5 s', phases=p + ['p6']),
            ab('Corrupting Rays', 44042, 22000, 46000, 'self', SPELL + ' / ' + CADENCE, 'Spell4 44042 (cast 11.5 s)', phases=p),
            ab('Corruption Pool', 44322, 8000, 24000, 'target', SPELL + ' / reference (pools on the tank) / ' + CADENCE, 'Spell4 44322 -> 44326/44368 circle r5', phases=p + ['p6']),
            ab('Blinding Fear', 44375, 16000, 30000, 'self', SPELL + ' / reference / ' + CADENCE, 'Spell4 44375 circle r5, 31 m ahead of whom it is cast at; its other sizes lie 5, 18 and 44 m ahead (44608, 44607, 45041): a line before Gloomclaw, so it is cast from where he stands (designed; cast at a player the circle went with them). The spell names no end and its circle goes with its caster: an unseen unit casts it, so it lies still when he turns, and goes 5 s after it lands, the time its fear (44376) lasts (designed)', phases=p + ['p6'],
               hazard={'creature': 56572, 'linger_ms': 6500, 'level': 50, 'faction': 691, 'at': 'self'}),
            ab('Manifest Corruption', 44440, 8000, 40000, 'self', SPELL + ' / reference (final phase: tethers players to eggs) / ' + CADENCE, 'Spell4 44440 square 100 x 200', phases=['p6']),
        ],
    }
    return script('derived (spells, add and essence creatures, meters 1557/1570/1571/1572/1582/1583) / reference (shield thresholds, Rupture timer and armor: RaidCore, patch notes) / guess (add waves, corridor sections)',
                  DOC + ' "4. Gloomclaw"; the shield, Rupture, the essences and the corruption timer are Datascape.Gloomclaw',
                  'Gloomclaw', enc)


# ---------------------------------------------------------------------------------------------
# 5. Volatility Lattice (e394): Avatus (WDB)


def lattice_script(health):
    enc = {
        'tuning': tuning(health, None),
        'leash_range': 300.0,
        'auto_attack': False,
        'stationary': True,
        'aggro_range': 80.0,
        'interrupt_armor': -1,
        **engaged('volatility_lattice'),
        'phases': [ph(1, 100, 'reference', 'The room: Exit Power climbs to 100 (objective 1817); ' + rc('VolatilyLattice.lua'))],
        'abilities': [
            ab('Disintegration Sequence', 46725, 20000, 44000, 'random_player', SPELL + ' / ' + rc('VolatilyLattice.lua') + ' (beam 44 s / 58 s, first guess)',
               'Spell4 46725 (cast 3 s, circle r5) -> Mark of Enmity 47160: "Avatus sets his focus on X!", a moving circle'),
        ],
        'enrage': {'after_ms': 576000, 'actions': [{'yell': 'Avatus: data deleted.'}, {'hurt': 'players', 'amount': 100000000}],
                   'label': 'reference', 'basis': 'Enrage 576 s (' + rc('VolatilyLattice.lua') + ')'},
    }
    return script('derived (spells, creatures 48213/48783/48984/48771/48439) / reference (Null and Void, Data Devour, Format C:\\, Omega Laser, Obliterate, the 576 s enrage) / guess (cadence, cube geometry)',
                  DOC + ' "5. Volatility Lattice"; Exit Power, Null and Void, the devourers and the intermissions are Datascape.VolatilityLattice',
                  'VolatilityLattice', enc)


# ---------------------------------------------------------------------------------------------
# 6. Elemental Pairs (e395): six guardians, nine pairings, three vortices

GUARDIANS = {  # key -> (creature id, element name)
    'earth': (30499, 'Megalith'), 'water': (30500, 'Hydroflux'), 'life': (30501, 'Visceralus'),
    'air': (30502, 'Aileron'), 'fire': (30503, 'Pyrobane'), 'logic': (30504, 'Mnemesis'),
}
FIXED = ['earth', 'water', 'life']
FLOATING = ['air', 'fire', 'logic']

# Avatus-incoming enrage per pair (seconds; reference, RaidCore/LUI Ep*.lua via docs/raids/datascape.md); the
# rest are not given (designed 480).
AVATUS_INCOMING = {('earth', 'air'): 280, ('earth', 'logic'): 310, ('water', 'fire'): 380, ('water', 'logic'): 421,
                   ('earth', 'fire'): 425, ('life', 'logic'): 480, ('life', 'air'): 500}

# (element, partner) -> [(name, spell, first_s, every_s, target, note)]; timers from the doc's pair table
# (reference, OJ pairs guide and RaidCore Ep*.lua) where it gives one, else the guess cadence (marked G).
KITS = {
    ('earth', 'air'): [('Fierce Swipe', 49884, 16, 16, 'target', 'cone 10-26, 80 deg; ~16 s'), ('Superquake', 53076, 22, 30, 'self', 'G'), ('Rockfall', 49916, 12, 25, 'random_player', 'G')],
    ('air', 'earth'): [('Supercell', 73285, 65, 80, 'self', 'Supercell 65 s, then 80 s'), ('Surging Wind', 46800, 16, 17, 'random_player', 'tornado 16-17 s'), ('Twirl', 46774, 30, 40, 'random_player', 'G')],
    ('earth', 'fire'): [('Rock Smash', 50078, 14, 22, 'target', 'G'), ('Superquake', 53076, 24, 32, 'self', 'G'), ('Momentum', 51350, 18, 30, 'random_player', 'G')],
    ('fire', 'earth'): [('Ragnarok', 49890, 94, 89, 'self', 'lava floor at ~94 s, then 89 s (lasts 28 s); cast 30 s'), ('Flame Wave', 49869, 12, 25, 'self', 'G'), ('Blaze', 49886, 20, 30, 'random_player', 'G')],
    ('earth', 'logic'): [('Fierce Swipe', 49884, 16, 16, 'target', 'G'), ('Superquake', 53076, 24, 32, 'self', 'G'), ('Momentum', 51350, 18, 30, 'random_player', 'G')],
    ('logic', 'earth'): [('Defragment', 52006, 10, 40, 'random_player', 'Defrag 10 s, then 40 s'), ('Alphanumeric Hash', 47587, 20, 40, 'random_player', 'data caches every 60 s (G)'),
                         ('Crystalline Matrix', 52292, 30, 60, 'self', 'G'), ('Cloud Computing', 52571, 40, 60, 'self', 'G')],
    ('water', 'fire'): [('Geyser', 47067, 14, 24, 'random_player', 'G'), ('Raging Rapid', 47326, 22, 36, 'self', 'G'), ('Watery Grave', 53192, 26, 15, 'random_player', 'Ice Tomb 26 s, then 15 s')],
    ('fire', 'water'): [('Flame Wave', 49869, 12, 25, 'self', 'G'), ('Funeral Pyre', 53196, 30, 30, 'random_player', 'bombs every 30 s (explode after 10 s)'), ('Blaze', 49886, 20, 30, 'random_player', 'G')],
    ('water', 'air'): [('Geyser', 47067, 14, 24, 'random_player', 'G'), ('Raging Rapid', 47326, 22, 36, 'self', 'G'), ('Tsunami', 53243, 60, 88, 'self', 'midphase 60 s, then 88 s; cast 30 s')],
    ('air', 'water'): [('Glacial Icestorm', 46307, 15, 15, 'self', 'icestorm 15 s'), ('Frozen Shard', 47104, 18, 30, 'random_player', 'tombs every 30 s'), ('Twirl', 46774, 30, 40, 'random_player', 'G'),
                       ('Surging Wind', 46800, 16, 17, 'random_player', 'G')],
    ('water', 'logic'): [('Geyser', 47067, 14, 24, 'random_player', 'G'), ('Raging Rapid', 47326, 22, 36, 'self', 'G'), ('Imprison', 51744, 33, 25, 'random_player', 'Imprison 33 s, then 25 s')],
    ('logic', 'water'): [('Defragment', 52006, 12, 40, 'random_player', 'G'), ('Derez', 47741, 30, 40, 'random_player', 'G'), ('Electrolyzed Defragmentation', 47757, 75, 85, 'self', 'midphase 75 s, then 85 s'),
                         ('Alphanumeric Hash', 47587, 22, 40, 'random_player', 'G')],
    ('life', 'fire'): [('Blinding Light', 47593, 20, 40, 'self', 'cast 8.5 s, five cones; G'), ('Life Orbs', 48518, 30, 45, 'self', 'G'), ('Thorns', 70455, 25, 30, 'random_player', 'G')],
    ('fire', 'life'): [('Inferno Wave', 73185, 90, 90, 'self', 'midphase every 90 s'), ('Meteor', 70702, 30, 45, 'random_player', 'G'), ('Wildfire', 53029, 40, 50, 'self', 'G')],
    ('life', 'air'): [('Blinding Light', 47593, 20, 40, 'self', 'cast 8.5 s; G'), ('Life Orbs', 48518, 30, 45, 'self', 'G'), ('Thorns', 70455, 25, 25, 'random_player', 'thorns 15-35 s'),
                      ('Healing Presence', 74619, 32, 33, 'self', 'healing tree 30-35 s')],
    ('air', 'life'): [('Annihilation Orb', 53769, 90, 90, 'self', 'midphase 90 s (lasts 35 s)'), ('Twirl', 46774, 30, 40, 'random_player', 'G'), ('Surging Wind', 46800, 16, 17, 'random_player', 'G')],
    ('life', 'logic'): [('Blinding Light', 47593, 20, 40, 'self', 'cast 8.5 s; G'), ('Thorns', 70455, 30, 30, 'random_player', 'thorns 30 s'), ('Vibromatic Synthesis', 47543, 40, 60, 'self', 'G')],
    ('logic', 'life'): [('Defragment', 52006, 21, 50, 'random_player', 'Defrag 21 s, then 50 s'), ('Combinatorial Genomics', 47900, 60, 60, 'self', 'G'), ('Alphanumeric Hash', 47587, 25, 40, 'random_player', 'G'),
                        ('Derezzify', 47739, 45, 60, 'random_player', 'G')],
}
# What a guardian throws from a unit of its own: the wave's spell moves its caster 250 m and takes it away (73191).
THROWN = {73185: {'creature': 63632, 'linger_ms': 27000, 'level': 50, 'faction': 691, 'at': 'self',
                  'moves': {'spell4_id': 73191, 'metres': 250, 'ms': 30000, 'behind_m': 40}}}
THROWN_BASIS = {73185: '. The client\'s own unit "Flame Wave" (Creature2 63632) casts it and goes 250 m ahead in 30 s, leaves after 27 s (73191: ForcedMove and DespawnUnit on its caster), a gap of 10 m in the middle (derived); it begins 40 m behind him and goes the way he faces (designed)'}
PAIR_SOURCE = OJ + 'Elemental-pairs/ ; ' + RAIDCORE + '/Ep*.lua ; ' + LUI


# Spells whose row turns the guardian while they strike. The server's strikes don't turn, so the row goes to no client and
# the red stands still with them (`scripted_moves`, Spell.SupportEffects): Blinding Light.
STANDS_STILL = {'life': [47593]}


def guardian_script(key, health):
    cid, name = GUARDIANS[key]
    partners = [p for (e, p) in KITS if e == key]
    phases = [ph('start', 100, 'reference', 'Pulled; its kit is picked by its partner (entered "with_<partner>" by the module)')]
    for p in partners:
        phases.append(ph('with_' + p, 0, 'reference', name + ' with ' + GUARDIANS[p][1] + ' (' + PAIR_SOURCE + ')'))
    abilities = []
    for p in partners:
        for (an, sp, first, every, tgt, note) in KITS[(key, p)]:
            g = note.endswith('G') or note == 'G'
            label = SPELL + (' / guess (cadence)' if g else ' / reference (' + note + ': ' + PAIR_SOURCE + ')')
            abilities.append(ab(an, sp, int(first * 1000), int(every * 1000), tgt, label, 'Spell4 %d, ' % sp + name + ' with ' + GUARDIANS[p][1] + THROWN_BASIS.get(sp, ''),
                                phases=['with_' + p], hazard=THROWN.get(sp)))
    enc = {
        'tuning': tuning(health, DAMAGE_SCALE),
        'leash_range': 200.0,
        'auto_attack': True,
        'interrupt_armor': -1,
        'events': False,
        **engaged('guardian_' + key),
        **({'on_spawn': [{'flags': {'scripted_moves': STANDS_STILL[key]}}]} if key in STANDS_STILL else {}),
        'phases': phases,
        'abilities': abilities,
    }
    return script('derived (spells, creature) / reference (kits and timers per pairing: Origination Jabbit pairs guide, RaidCore Ep*.lua, LUI) / guess (cadence where marked)',
                  DOC + ' "6. Elemental Pairs" (' + name + '); the pairing, proximity and the Avatus-incoming enrage are Datascape.ElementalGuardian and the map script',
                  'ElementalGuardian', enc)


# ---------------------------------------------------------------------------------------------
# 7. Avatus (e399)


def avatus_script(health):
    p = [1, 2, 3, 'showdown']
    enc = {
        'tuning': tuning(health),
        'leash_range': 250.0,
        'auto_attack': True,
        'interrupt_armor': -1,
        **engaged('avatus'),
        'phases': [
            ph(1, 100, 'reference', 'Phase 1: Gun Grid, Hands or Cannons (' + rc('Avatus.lua') + ')'),
            ph('portals1', 75, 'reference', '75 %: "Avatus\' power begins to surge! Portals have opened!"', on_enter=[{'signal': 'self', 'name': 'portals'}]),
            ph(2, 0, 'reference', 'Phase 2: Laser Grid (entered by the module after the portals)'),
            ph('portals2', 50, 'reference', '50 %: the portals again', on_enter=[{'signal': 'self', 'name': 'portals'}]),
            ph(3, 0, 'reference', 'Phase 3: Threat Deterrent Grid (entered by the module)'),
            ph('showdown', 25, 'reference', '25 %: Final Showdown, Avatus against the Caretaker', on_enter=[{'signal': 'self', 'name': 'showdown'}]),
        ],
        'abilities': [
            # No Obliteration Beam: 45892 is only its fire. The client casts 45897 (4 s, two strips drawn), then burns them for 12 s
            # (45892) while he turns a third of a circle one way or the other (46172, 46173). The turning is not built.
            ab('Annihilation', 44785, 14000, 30000, 'target', SPELL + ' / reference (huge hit on top threat) / ' + CADENCE, 'Spell4 44785 (cast 2.8 s, circle r12)', phases=p),
            ab('Binding Strike', 45051, 18000, 34000, 'random_player', SPELL + ' / reference (big stun; one CC-break frees all) / ' + CADENCE, 'Spell4 45051 cone 13-55, 100 deg', phases=p),
            ab('Disruption Beam', 44545, 10000, 22000, 'random_player', SPELL + ' / reference (narrow targeted beams) / ' + CADENCE, 'Spell4 44545 square 6', phases=p),
            ab('Burning Exhaust', 44726, 24000, 40000, 'self', SPELL + ' / reference (lasers behind him) / ' + CADENCE, 'Spell4 44726 rear circle', phases=p),
            ab('Phase Punch', 45371, 30000, 60000, 'random_other', SPELL + ' / reference (sends a player to the maze, never the tank) / ' + CADENCE, 'Spell4 45371 (cast 1.8 s; 3.3 s after 01/20/2015)', phases=p),
        ],
    }
    return script('derived (spells, creatures, color-room bosses) / reference (portals at 75 and 50 %, Final Showdown at 25 %, grids, hands, cannons, beam timers: RaidCore, Origination Jabbit, wiki) / guess (cadence, color-room arenas, maze)',
                  DOC + ' "7. Avatus"; grids, hands and cannons, portals and the showdown are Datascape.Avatus',
                  'Avatus', enc)


def room_unit(name, module, abilities, interrupt_armor=None):
    """A unit of a room (adds with a kit): the generic runner or a small module."""
    enc = {'tuning': tuning(None), 'leash_range': 120.0, 'auto_attack': True, 'events': False,
           'phases': [ph(1, 100, 'derived', 'One phase')], 'abilities': abilities}
    if interrupt_armor is not None:
        enc['interrupt_armor'] = interrupt_armor
    return script('derived (spells) / reference (kit) / guess (cadence)', DOC + ' (' + name + ')', module, enc)


# ---------------------------------------------------------------------------------------------
# Minibosses (the generic runner)

MB = 'derived (spells) / reference (mechanics: ' + OJ + 'Ds-minibosses/) / guess (cadence)'


def mini(key, health, abilities, interrupt_armor=None, phases=None, leash=90.0, module=None):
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
    script = {'label': MB, 'basis': DOC + ' "Minibosses and wings" (' + key + '); ' + HEALTH_NOTE, 'encounter': enc}
    if module:
        script['module'] = MODULE_ROOT + module
    return script


def minibosses(h):
    probe_ph = [ph(1, 100, 'reference', 'Induced Latency, Fragmented Memory Purge'),
                ph(2, 75, 'reference', 'Obliteration Beam at 75 %', on_enter=[{'cast': 47024, 'target': 'self'}]),
                ph(3, 50, 'reference', 'Obliteration Beam at 50 %', on_enter=[{'cast': 47024, 'target': 'self'}]),
                ph(4, 25, 'reference', 'Obliteration Beam at 25 %', on_enter=[{'cast': 47024, 'target': 'self'}])]
    sp = lambda n, s, f, e, t, note, b: ab(n, s, f, e, t, SPELL + ' / ' + note, b)
    return {
        'optimized_memory_probes': mini('optimized_memory_probes', h['optimized_memory_probes'], [
            sp('Induced Latency', 71846, 6000, 16000, 'random_player', 'reference (snare cones) / ' + CADENCE, 'Spell4 71846 cones 20 m'),
            sp('Fragmented Memory Purge', 47028, 14000, 30000, 'self', 'reference (adds, Fragmented Memory 48826) / ' + CADENCE, 'Spell4 47028 (cast 3 s) -> 47030 summons 48826',
               ),
            sp('Demagnetize', 71550, 20000, 32000, 'random_player', CADENCE, 'Spell4 71550 (cast 6 s, circle r13.5)'),
        ], phases=probe_ph),
        'bio_enhanced_broodmother': mini('bio_enhanced_broodmother', h['bio_enhanced_broodmother'], [
            sp('Toxic Spew', 46696, 6000, 14000, 'random_player', 'reference (Toxic Web) / ' + CADENCE, 'Spell4 46696 (cast 2 s, circle r3)'),
            sp('Spider Pounce', 48425, 10000, 20000, 'random_player', CADENCE, 'Spell4 48425 (cast 1 s, circle r3)'),
            ab('Summon Swarm', 46650, 16000, 35000, 'self', SPELL + ' / ' + CADENCE, 'Spell4 46650 summons three Bio-Enhanced Broodlings 48250',
               actions=[{'spawn': 48250, 'count': 3, 'radius': 6.0, 'tag': 'broodlings', 'attack': True, 'faction': 1209}]),
            sp('Augmented Bio-Web', 77556, 22000, 40000, 'random_player', 'reference (Toxic Web) / ' + CADENCE, 'Spell4 77556 (cast 3 s)'),
        ]),
        'fully_optimized_canimid': mini('fully_optimized_canimid', h['fully_optimized_canimid'], [
            sp('Terra Spike', 71867, 6000, 14000, 'random_player', 'reference / ' + CADENCE, 'Spell4 71867 (cast 1.25 s)'),
            sp('Crush', 71872, 9000, 16000, 'target', CADENCE, 'Spell4 71872 (cast 1 s)'),
            sp('Fissure', 71871, 14000, 26000, 'random_player', CADENCE, 'Spell4 71871 (cast 1.5 s)'),
            sp('Stone Shrapnel', 71866, 20000, 36000, 'self', CADENCE, 'Spell4 71866 (15 s channel)'),
        ]),
        'logic_guided_rockslide': mini('logic_guided_rockslide', h['logic_guided_rockslide'], [
            sp('Heavy Rain', 47916, 8000, 20000, 'random_player', 'reference (Fissure) / ' + CADENCE, 'Spell4 47916 (cast 3.5 s)'),
            sp('Rock Swipe', 47929, 6000, 14000, 'target', CADENCE, 'Spell4 47929 (cast 2.5 s)'),
            ab('Manifest Rock Entities', 48002, 18000, 40000, 'self', SPELL + ' / ' + CADENCE, 'Spell4 48002 (cast 1.2 s) summons Augmented Rock Entities 50011',
               actions=[{'spawn': 50011, 'count': 2, 'radius': 6.0, 'tag': 'rocks', 'attack': True, 'faction': 1209}]),
        ]),
        'frost_boulder_avalanche': mini('frost_boulder_avalanche', h['frost_boulder_avalanche'], [
            sp('Clobber', 60971, 6000, 14000, 'target', 'reference / ' + CADENCE, 'Spell4 60971 (cast 2.45 s)'),
            sp('Frost Bite', 71576, 10000, 20000, 'target', 'reference / ' + CADENCE, 'Spell4 71576'),
            sp('Icicle Storm', 71664, 16000, 30000, 'self', 'reference / ' + CADENCE, 'Spell4 71664 knockback'),
            sp('Shatter', 71537, 24000, 40000, 'random_player', CADENCE, 'Spell4 71537 (cast 3.5 s)'),
        ], phases=[ph(1, 100, 'reference', 'One phase'),
                   ph(2, 80, 'reference (Cyclone at about 80 and 50 %)', 'Cyclone', on_enter=[{'cast': 71765, 'target': 'self'}]),
                   ph(3, 50, 'reference (Cyclone at about 80 and 50 %)', 'Cyclone', on_enter=[{'cast': 71765, 'target': 'self'}])]),
        'frostbringer_warlock': mini('frostbringer_warlock', h['frostbringer_warlock'], [
            sp('Piercing Ice', 62522, 6000, 14000, 'random_player', 'reference / ' + CADENCE, 'Spell4 62522 (cast 1.5 s)'),
            sp('Exploding Ice', 62555, 12000, 22000, 'random_player', 'reference / ' + CADENCE, 'Spell4 62555 (cast 5 s) -> 62557 donut'),
            sp('Frost Waves', 62567, 20000, 36000, 'self', 'reference / ' + CADENCE, 'Spell4 62567 (10 s channel)'),
        ], interrupt_armor=2),
        'warmonger_agratha': mini('warmonger_agratha', h['warmonger_agratha'], _warmonger(sp), module='Warmonger'),
        'warmonger_chuna': mini('warmonger_chuna', h['warmonger_chuna'], _warmonger(sp), module='Warmonger'),
        'warmonger_talarii': mini('warmonger_talarii', h['warmonger_talarii'], _warmonger(sp), module='Warmonger'),
        'grand_warmonger_targresh': mini('grand_warmonger_targresh', h['grand_warmonger_targresh'], [
            sp('Pulverize', 47691, 8000, 18000, 'self', 'reference / ' + CADENCE, 'Spell4 47691 (cast 2 s) -> 47693 donut'),
            sp('Meteor Storm', 47708, 14000, 30000, 'random_player', 'reference ("Firewalker": avoid 47921) / ' + CADENCE, 'Spell4 47708 meteors'),
            sp('Landslide', 47709, 20000, 28000, 'random_player', CADENCE, 'Spell4 47709 (cast 2 s)'),
            sp('Smash', 47687, 5000, 11000, 'target', CADENCE, 'Spell4 47687 (cast 0.9 s)'),
        ]),
        'abstract_augmentation_algorithm': mini('abstract_augmentation_algorithm', h['abstract_augmentation_algorithm'], [
            sp('Data Deconstruction', 72559, 8000, 20000, 'random_player', 'reference / ' + CADENCE, 'Spell4 72559 (7.8 s beam)'),
            sp('Quantum Scramble', 61215, 16000, 30000, 'self', 'reference (threat wipe) / ' + CADENCE, 'Spell4 61215 (cast 2.5 s)'),
            # No Amplification (61203): retail's boss casts it on a Quantum Processing Unit (54748), which is not in our room yet.
            # On itself it would be a full heal (docs/raids/datascape.md, "Minibosses and wings").
        ]),
        'hyper_accelerated_skeledroid': mini('hyper_accelerated_skeledroid', h['hyper_accelerated_skeledroid'], [
            sp('Devastating Smash', 46366, 6000, 14000, 'target', 'reference / ' + CADENCE, 'Spell4 46366 (cast 1 s)'),
            sp('Blinding Cuts', 47827, 14000, 26000, 'random_player', CADENCE, 'Spell4 47827 blind and threat wipe (Furious Skeledroid, the kit shared by the room)'),
        ]),
        'augmented_herald_of_avatus': mini('augmented_herald_of_avatus', h['augmented_herald_of_avatus'], [
            sp('Cube Smash', 48234, 8000, 18000, 'random_player', 'reference / ' + CADENCE, 'Spell4 48234 (cast 1.5 s)'),
        ]),
    }


def _warmonger(sp):
    return [
        # 47663 draws circles on five random players (72275) and lights them 2 s later (47664): Datascape.Warmonger does both.
        sp('Conflagration', 47663, 8000, 24000, 'self', 'reference (Conflagration) / ' + CADENCE, 'Spell4 47663 (cast 2.9 s) -> 72275 circles r5 for 2 s, then 47664 fire for 5 s'),
        sp('Fire Burst', 71369, 14000, 30000, 'random_player', 'reference (bombs) / ' + CADENCE, 'Spell4 71369 (cast 6 s)'),
        # No Incineration Beam: 71467 is only its hit. The client begins with 71436 (6.5 s), which roots up to six targets
        # (71464) and draws the beams on them (71438); cast alone the hit has no warning. Not built yet.
        ab('Conjure Fire Elementals', 47667, 26000, 50000, 'self', SPELL + ' / reference (fire elementals) / ' + CADENCE, 'Spell4 47667 (11 s channel)'),
    ]


# ---------------------------------------------------------------------------------------------
# Trash kits (spells whose developer text names the creature; Spell4, derived)

TRASH_KITS = {
    31665: [('Firewall Defense Beam', 46855)],
    31669: [('Anti-Virus Protocol', 46951)],
    31670: [('Purge', 46810)],
    31673: [('Energized Bombardment', 46952), ('Memory Allocation', 46953)],
    48167: [('Intrusion Deterrent', 46900), ('Electric Field', 46881)],
    31676: [('Penetrating Tusks', 48794), ('Blinding Breath', 48798)],
    31678: [('Ice Spike', 61275)],
    31679: [('Gouge', 72575)],
    48363: [('Pounce', 48891), ('Delirious Assault', 49140)],
    48364: [('Slippery Slap', 48590), ('Ice Blast', 72534)],
    48365: [('Frigid Breath', 48536), ('Ice', 48539)],
    48366: [('Toss', 48565), ('Snowball', 48572)],
    48172: [('Lavalanche', 47633), ('Fire Pool', 47627)],
    48173: [('Smolder', 47513), ('Inferno', 47528)],
    48174: [('Rumble', 47489), ('Gore', 47504)],
    48179: [('Delirious Assault', 47174), ('Fire Trail', 47220)],
    48180: [('Delirious Assault', 47174), ('Sword Blast', 47385)],
    31886: [('Rock Swipe', 47929)],
    48169: [('Crush', 71872)],
    48170: [('Stemdragon Lash', 47477)],
    48175: [('Spider Pounce', 48425)],
    48250: [('Spider Pounce', 48425)],
    48176: [('Malverine Strike', 47724)],
    48193: [('Ground Slam', 72562)],
    50011: [('Rock Swipe', 47929)],
    48367: [('Overhand Slash', 47846)],
    48368: [('Cleaving Claw', 48639), ('Plasma Charge', 48569)],
    49810: [('Blinding Cuts', 47827)],
    49977: [('Inferno', 48759)],
}


# Spells whose Tether holds the player to a unit of its own, which the group breaks (`"anchor"`, encounter_spec.ex).
ANCHORED = {48539}


def trash_script(cid, name):
    abilities = []
    for i, (an, spell) in enumerate(TRASH_KITS.get(cid, [])):
        abilities.append(ab(an, spell, 4000 + 3000 * i, 12000 + 5000 * i, 'target' if i == 0 else 'random_player',
                            'derived (spell, cast, telegraph) / guess (cadence)',
                            'Spell4 %d, its developer text names %s ("[DS] Trash - ...")' % (spell, name), jitter=1500,
                            anchor=spell in ANCHORED))
    return {'label': 'derived (spells) / guess (cadence)',
            'basis': 'Kit: the Spell4 rows whose developer text names the creature (derived); cadences are guesses',
            'encounter': {'tuning': tuning(None), 'leash_range': 50.0, 'auto_attack': True, 'events': False,
                          'phases': [ph(1, 100, 'derived', 'Trash: one phase')], 'abilities': abilities}}


# Trash packs: (id, centre, [creature ids], basis). Positions are guesses: around the anchors of the
# rooms they belong to, along the route the guides describe (no capture of the raid exists).
PACKS = [
    ('ds-halls-1', (60.0, -227.0, -100.0), [31669, 31669, 31665, 31665], 'Anti-Viral Core Protectors and Fragmented Memory Probes between the start and the System Daemons'),
    ('ds-oculus-1', (619.0, -205.0, -380.0), [31670, 48167, 48167], 'Firewall Core Protector and Intrusion Detection Handlers south of the Optimized Memory Probe P2-Z'),
    ('ds-oculus-2', (850.0, -205.0, -170.0), [31673, 31665, 31665], 'Scape Augmentor Psychopath with Fragmented Memory Probes before TX-67'),
    ('ds-oculus-3', (619.0, -205.0, 60.0), [31669, 31670, 48167], 'a mixed Oculus pack before ED-1'),
    ('ds-earth-1', (2960.0, -794.0, 3350.0), [31886, 31886, 48175, 48175], 'Bonechewer Rockhorde and Bio-Enhanced Arachnids at the Earthen Biomes entrance'),
    ('ds-earth-2', (3250.0, -800.0, 3300.0), [48176, 48176, 48193], 'Malverines and a Seismic Test Protocol before the Canimid'),
    ('ds-earth-3', (3520.0, -795.0, 3480.0), [48169, 48169, 48170, 50011], 'Canimids, a Stemdragon and a Rock Entity before the Rockslide'),
    ('ds-water-1', (3400.0, -723.0, -3480.0), [31676, 31678, 31679], 'Walatusk, Icespike Hordling and Packmember at the Glacial Fortress entrance'),
    ('ds-water-2', (3440.0, -723.0, -3560.0), [48363, 48365, 48366], 'Absolute Zero Manifestation, Deep Freeze Survival Process and Rime-Covered Behemoth'),
    ('ds-water-3', (3500.0, -723.0, -3600.0), [48364, 31678, 31678], 'Semi-Colloidal Consumption Entity with Hordlings'),
    ('ds-fire-1', (-3950.0, -905.0, 2560.0), [48172, 48173, 48174], 'Flammable Dracus, Smoldering Stumpkin and Obsidian Spikehorde at the Obsidian Wastes entrance'),
    ('ds-fire-2', (-4200.0, -905.0, 2500.0), [48179, 48180, 48174], 'Blazing Firesouls before the Warmongers'),
    ('ds-escher-1', (-22271.0, 877.8, -16321.0), [48367, 48368, 49810, 49977], 'Skeledroids of the Escher room (Contemplations on Perspective)'),
]

# The three Oculus probes are three Creature2 rows (the same tier, difficulty, model and scale; "[DS] Miniboss - Optimized Memory Probe -
# Oculus A/B/C"), and objectives 648-650 name them in turn: "Defeat Optimized Memory Probe P2-Z / TX-67 / ED-1" (PublicEventObjective
# 648-650, Creature2 31667 / 61818 / 61819 names, LocalizedText 280058 / 581396 / 581398: derived). Lead from michaeln23's contributed scripts.
PROBE_NAMES = {31667: ('Optimized Memory Probe P2-Z', 648), 61818: ('Optimized Memory Probe TX-67', 649), 61819: ('Optimized Memory Probe ED-1', 650)}

# The Escher room's three minibosses have no objective anchor: the room's WorldLocation2 19752 (guess).
ESCHER = (-22271.9, 877.8, -16321.7)


def ring(centre, n, radius):
    x, y, z = centre
    if n == 1 or radius == 0:
        return [(x, y, z)] * n
    return [(round(x + radius * math.cos(2 * math.pi * k / n), 2), y, round(z + radius * math.sin(2 * math.pi * k / n), 2)) for k in range(n)]


# Progression teleporters (derived: Spell4 75061-75090 "Teleport to X - Progression Teleporters", Teleport effect
# -> WorldLocation2). The in-game menu is an action bar (ActionBarSet, not built): the console cycles instead.
TELEPORTS = [
    ('halls', 75090, 47472, 'Halls of the Infinite Mind', (-44.1, -227.2, -54.2)),
    ('earth', 75061, 47449, 'Earthen Biomes', (3299.0, -793.7, 3490.7)),
    ('water', 75067, 47450, 'Glacial Fortress', (3212.8, -694.9, -3599.5)),
    ('fire', 75068, 47451, 'Obsidian Wastes', (-4388.9, -824.0, 2629.7)),
    ('maelstrom', 75072, 47452, 'Quantum Maelstrom', (7323.3, -252.8, -12035.7)),
    ('gloomclaw', 75076, 47453, 'Corrupted Assembly Corridor', (4296.1, -565.6, -17093.2)),
    ('escher', 75082, 47454, 'Contemplations on Perspective', (-21900.6, 816.3, -14383.5)),
    ('limbo', 75071, 47455, 'Limbo Infomatrix', (-9816.6, -722.8, -16404.2)),
    ('lattice', 75069, 47456, 'Volatility Lattice', (16822.6, -358.7, -17820.4)),
]
VORTICES = {'alpha': (-14307.55, -551.83, 17876.13), 'beta': (-4052.0, -578.0, 17879.0), 'delta': (9742.0, -526.0, 17874.0)}
OCULUS = (618.0, -196.0, -174.0)


def main():
    doc = json.load(open(DOC_PATH))
    doc['generated_by'] = 'tools/research/gen_raid.py (research), tools/research/datascape.py (Levels 1-2)'
    wired = ' Wired into code: tools/research/datascape.py, BezgelorWorld.Scripts.Datascape.'
    doc['meta']['description'] = doc['meta']['description'].replace(' Not wired into code.', '').replace(wired, '') + wired

    # health of the creatures as the file has them (retail where the ground-truth harvester set it)
    # the research record of the six guardians (the encounter `elemental_pairs` of the first run, kept for the next ones)
    if 'pair_research' not in doc:
        doc['pair_research'] = next(e for e in doc['encounters'] if e['id'] == 'elemental_pairs')
    est = {}
    for e in [e for e in doc['encounters'] if 'creatures' in e] + [doc['pair_research']]:
        for c in e['creatures'] + e['adds']:
            est[c['creature_id']] = c.get('est_max_health')
    for m in doc['minibosses']:
        for c in m['creatures']:
            est[c['creature_id']] = c.get('est_max_health')

    def h(cid):
        return est.get(cid)

    hm = {m['key']: h(m['creatures'][0]['creature_id']) for m in doc['minibosses']}

    doc['level'] = {'normal_creature_level': 50, 'veteran_creature_level': 50, 'queue_min': 50,
                    'source': 'derived', 'basis': 'Creature2 levels of every [DS] unit are 50 (datascape.json creatures)'}
    doc['difficulties'] = {
        'normal': {'note': 'the raid has one difficulty (Raid Prime 20 Man rows)'},
        'veteran': {'note': 'the game mode dialog offers raids as veteran only (Instances.Rules.game_mode_dialog); the same creatures and tuning'},
    }
    doc['expected_completion_minutes'] = 180
    doc['coordinate_note'] = 'position = [x, y, z] with y up (WorldLocation2 position0..2)'

    exit_old = next((e for e in doc['entrances'] if e['kind'] == 'exit_portal'), {})
    portal = next(e for e in doc['entrances'] if e['kind'] == 'open_world_portal')
    # (The housing plug's, which has no position: BezgelorWorld.Housing.Plugs places it.)
    housing = [e for e in doc['entrances'] if e['kind'] == 'housing_portal']
    doc['entrances'] = [
        {'kind': 'start', 'position': [-44.1, -227.2, -54.2], 'yaw': 0.0, 'world_location_id': 47472, 'world_id': 1333, 'source': 'derived',
         'basis': 'WorldLocation2 47472 in the Halls of the Infinite Mind, the destination of the client\'s own "Teleport to Halls of the Infinite Mind - Progression Teleporters" '
                  '(Spell4 75090, Teleport effect); the same floor (y -227) as the System Daemons anchor 23393 (derived). That the raid starts here and not at WorldLocation2 19279 (the zone origin) is a guess.'},
        portal,
        *housing,
        {'kind': 'exit_portal', 'creature_id': 65316, 'world_id': 1333, 'position': list(OCULUS[:1]) + [OCULUS[1], OCULUS[2] + 18.0], 'source': 'guess',
         'basis': 'Creature2 65316 "Leave the Datascape" (internal "PE157 - w1333 - Leave the Datascape - Portal", derived); spawned by the map script when Avatus dies, beside the Oculus memory core 24071 (guess: no spawn exists)'},
    ]
    doc['lockout'] = {'period': 'weekly', 'source': 'reference',
                      'basis': 'weekly, Wednesday 2am PST; any boss or miniboss kill saves (' + WIKI + 'Raid); every encounter of this file saves on its kill'}
    doc['teleports'] = [{'key': k, 'spell4_id': sp, 'world_location_id': wl, 'name': name, 'position': list(pos), 'source': 'derived',
                         'basis': 'Spell4 %d "[DS] Teleport to %s - Progression Teleporters", its Teleport effect -> WorldLocation2 %d' % (sp, name, wl)}
                        for k, sp, wl, name, pos in TELEPORTS]
    doc['vortices'] = {k: {'position': list(p), 'source': 'derived', 'basis': 'WorldLocation2 of the zone Elemental Vortex ' + k.title() + ' (objectives 395/396/397 anchors 23398-23400)'} for k, p in VORTICES.items()}

    # -- spawns ------------------------------------------------------------------------------
    spawns = []
    by_id = {s['id']: s for s in doc['spawns']}
    daemons_basis = ('the pillar line N1 (133.2, -225.9, -207.7) to S1 (133.2, -225.9, -141.0) of RaidCore SystemDaemons.lua (reference): the Daemons stand 66.7 m apart, '
                     'just beyond the 62-67 m at which they Synchronize')
    spawns.append({'id': 'binary_system_daemon', 'creature_id': {'normal': 30496}, 'position': [133.2, -225.9, -209.0], 'yaw': 0.0, 'role': 'boss', 'encounter': 'system_daemons',
                   'faction1': 1209, 'faction2': 1209, 'source': 'guess', 'basis': 'Binary System Daemon, "North": ' + daemons_basis})
    spawns.append({'id': 'null_system_daemon', 'creature_id': {'normal': 30495}, 'position': [133.2, -225.9, -140.0], 'yaw': 180.0, 'role': 'boss', 'encounter': 'system_daemons',
                   'faction1': 1209, 'faction2': 1209, 'source': 'guess', 'basis': 'Null System Daemon, "South": ' + daemons_basis})
    for sid in ('maelstrom_authority', 'gloomclaw'):
        s = dict(by_id[sid])
        spawns.append(s)
    # limbo: three keepers on a ring around the room anchor 19784; lattice: Avatus (WDB) at 22042; Avatus at the memory core
    enc = {e['id']: e for e in doc['encounters']}
    limbo = (-9805.4, -462.0, -16409.1)
    for k, pos in enumerate(ring(limbo, 3, 25.0)):
        spawns.append({'id': 'keeper_of_sands-%d' % (k + 1), 'creature_id': {'normal': 48041}, 'position': list(pos), 'yaw': 0, 'role': 'boss', 'encounter': 'limbo_infomatrix',
                       'faction1': 1209, 'faction2': 1209, 'source': 'guess',
                       'basis': 'Keepers of Sands (mirages, ' + OJ + 'Limbo-infomatrix/) on a 25 m ring around the room anchor WorldLocation2 19784 (derived); the ring is a guess'})
    lat = (16801.0, -357.0, -17825.0)
    spawns.append({'id': 'avatus_wdb', 'creature_id': {'normal': 48213}, 'position': list(lat), 'yaw': 0, 'role': 'boss', 'encounter': 'volatility_lattice', 'faction1': 1209, 'faction2': 1209,
                   'source': 'guess', 'basis': 'Avatus (WDB), untargetable; objective 394 anchor 22042 (derived)'})
    spawns.append({'id': 'avatus', 'creature_id': {'normal': 30505}, 'position': list(OCULUS), 'yaw': 0, 'role': 'boss', 'encounter': 'avatus', 'faction1': 1209, 'faction2': 1209,
                   'source': 'guess', 'basis': 'the Oculus memory core 24071 (derived) = the RaidCore room centre (618.21, -174.2); y from the anchor'})
    for s in spawns:
        s.setdefault('faction1', 1209)
        s.setdefault('faction2', 1209)
    # minibosses keep their anchors (the research blocks); the Oculus probes stand at three (objectives 648-650), each its own Creature2
    probe_anchors = [(22028, (618.86, -204.5, -508.14), 648, 31667), (22029, (952.0, -205.0, -174.0), 649, 61818), (22030, (619.0, -205.0, 159.0), 650, 61819)]
    for m in doc['minibosses']:
        sp = m['spawn']
        pos = sp['position'] if sp else list(ESCHER)
        if m['key'] == 'optimized_memory_probes':
            for wl, p3, obj, cid in probe_anchors:
                spawns.append({'id': 'optimized_memory_probe-%d' % obj, 'creature_id': {'normal': cid}, 'position': list(p3), 'yaw': 0.0, 'role': 'miniboss', 'encounter': m['key'],
                               'faction1': 1209, 'faction2': 1209, 'source': 'guess',
                               'basis': ('objective %d anchor WorldLocation2 %d (derived, docs/raids/datascape.md "Minibosses and wings"); Creature2 %d is the probe the objective names '
                                         '(derived: PROBE_NAMES)' % (obj, wl, cid))})
            continue
        for i, c in enumerate(m['creatures']):
            if c['creature_id'] in (48826, 49665, 48375):
                continue  # adds / a second row of the same encounter
            off = 8.0 if c['creature_id'] == 56200 else 0.0
            spawns.append({'id': m['key'] + ('-2' if off else ''), 'creature_id': {'normal': c['creature_id']}, 'position': [pos[0] + off, pos[1], pos[2]], 'yaw': 0.0, 'role': 'miniboss', 'encounter': m['key'],
                           'faction1': 1209, 'faction2': 1209, 'source': 'guess',
                           'basis': ('objective %d anchor WorldLocation2 %d (derived)' % (m['objective_id'], sp['world_location2_id']) if sp else
                                     'the Escher room has no objective anchor; WorldLocation2 19752 of Contemplations on Perspective (guess)')})
    for pid, centre, ids, basis in PACKS:
        for i, (cid, pos) in enumerate(zip(ids, ring(centre, len(ids), 4.0))):
            spawns.append({'id': '%s-%d' % (pid, i + 1), 'creature_id': {'normal': cid}, 'position': list(pos), 'yaw': 0, 'pack': pid, 'role': 'trash',
                           'faction1': 1209, 'faction2': 1209, 'source': 'guess', 'basis': basis + '; places on a 4 m ring around a point near the anchors (guess)'})
    doc['spawns'] = spawns

    # -- encounters ---------------------------------------------------------------------------
    hd = h(30495)
    scripts = {
        'system_daemons': daemon_script('Null (South)', hd, True),
        'maelstrom_authority': maelstrom_script(h(30497)),
        'gloomclaw': gloomclaw_script(h(30498)),
        'volatility_lattice': lattice_script(h(48213)),
        'avatus': avatus_script(h(30505)),
    }
    bosses = []
    for e in doc['encounters']:
        if e['id'] in scripts:
            e['role'] = 'boss'
            e['script'] = scripts[e['id']]
            if e['id'] == 'system_daemons':
                e['defeated_by'] = [30495, 30496]
            bosses.append(e)
    # Limbo and the pairs are saved by the map script when the room is cleared / both guardians of a vortex are dead
    # (BezgelorWorld.Instances.Manager {:encounter_defeated, ...}): no creature of theirs saves the lockout alone.
    limbo = next(e for e in doc['encounters'] if e['id'] == 'limbo_infomatrix')
    limbo['role'] = 'boss'
    limbo.pop('creature_id', None)
    limbo['saved_by'] = 'the map script, when the last Keeper of Sands is dead (designed)'
    bosses.append(limbo)
    pairs = doc['pair_research']
    for vortex, fixed in (('alpha', 'earth'), ('beta', 'water'), ('delta', 'life')):
        cid, name = GUARDIANS[fixed]
        ids = (cid,) + tuple(GUARDIANS[k][0] for k in FLOATING)
        creatures = [c for c in pairs['creatures'] if c['creature_id'] in ids]
        bosses.append({'id': 'pair_' + vortex, 'name': 'Elemental Pair, Vortex ' + vortex.title() + ' (' + name + ' and its weekly partner)', 'role': 'boss',
                       'order': 6, 'objective_id': {'alpha': 395, 'beta': 396, 'delta': 397}[vortex], 'creatures': creatures, 'adds': [],
                       'saved_by': 'the map script, when both guardians of the vortex are dead (designed)',
                       'location': {'position': list(VORTICES[vortex]), 'provenance': 'derived'}})
    mk = minibosses(hm)
    minis = []
    for m in doc['minibosses']:
        c0 = m['creatures'][0]
        minis.append({'id': m['key'], 'name': c0['name'].split('{')[0], 'role': 'miniboss', 'objective_id': m['objective_id'],
                      'creature_id': {'normal': c0['creature_id']}, 'location': m['spawn'], 'script': mk[m['key']],
                      'source': 'derived', 'basis': 'minibosses[] research block (' + m['objective_text'] + ')'})
    doc['encounters'] = bosses + minis

    # -- units (scripted parts of an encounter) ------------------------------------------------
    units = [
        {'id': 'binary_system_daemon', 'name': 'Binary System Daemon', 'creature_id': {'normal': 30496}, 'encounter': 'system_daemons',
         'script': daemon_script('Binary (North)', h(30496), False)},
        {'id': 'keeper_of_sands', 'name': 'Keeper of Sands', 'creature_id': {'normal': 48041}, 'encounter': 'limbo_infomatrix', 'script': keeper_script(h(48041), True)},
    ]
    units += [
        {'id': 'infomatrix_antlion', 'name': 'Infomatrix Antlion', 'creature_id': {'normal': 48058}, 'encounter': 'limbo_infomatrix',
         'script': room_unit('Infomatrix Antlion', 'InfomatrixAntlion', [
             ab('Thrash', 46561, 8000, 20000, 'self', SPELL + ' / reference (interrupt for a Moment of Opportunity) / ' + CADENCE, 'Spell4 46561 (cast 6 s, circle r50)'),
             ab('Sand Shatter', 74340, 5000, 15000, 'random_player', SPELL + ' / reference (antlion wave) / ' + CADENCE, 'Spell4 74340 square 6 x 6')], interrupt_armor=0)},
        {'id': 'holo_hand', 'name': 'Holo Hand', 'creature_id': {'normal': 48977}, 'encounter': 'avatus',
         'script': room_unit('Holo Hand', None, [
             ab('Crushing Blow', 44537, 6000, 14000, 'random_player', SPELL + ' / reference (interrupt) / ' + CADENCE, 'Spell4 44537 circle r5'),
             ab('Holo-Crush', 44452, 10000, 22000, 'target', SPELL + ' / reference / ' + CADENCE, 'Spell4 44452 cone 10 x 30'),
             ab('Strikethrough', 44519, 14000, 26000, 'random_player', SPELL + ' / reference / ' + CADENCE, 'Spell4 44519 rect 6 x 32'),
             ab('Electric Field', 44473, 18000, 30000, 'self', SPELL + ' / reference / ' + CADENCE, 'Spell4 44473')])},
        {'id': 'lateral_shot_cannon', 'name': 'Lateral Shot Cannon', 'creature_id': {'normal': 47771}, 'encounter': 'avatus',
         'script': room_unit('Lateral Shot Cannon', None, [
             ab('Energized Bombardment', 45113, 6000, 16000, 'random_player', SPELL + ' / reference / ' + CADENCE, 'Spell4 45113 circles'),
             # No Shock Bola (45222) and no Energized Shrapnel (45119) by themselves: both are only the hit, without a warning. In
             # the client they come from casts: 45236 (9 s) with five of the bola's fields, and the Bombardment's grenades.
             ab('Cannon Blast', 45265, 9000, 20000, 'random_player', SPELL + ' / reference / ' + CADENCE, 'Spell4 45265')])},
    ]
    units.append({'id': 'frost_boulder_avalanche_2', 'name': 'Frost-Boulder Avalanche', 'creature_id': {'normal': 56200}, 'encounter': 'frost_boulder_avalanche',
                  'script': mk['frost_boulder_avalanche']})
    for key in ('earth', 'water', 'life', 'air', 'fire', 'logic'):
        cid, name = GUARDIANS[key]
        units.append({'id': 'guardian_' + key, 'name': name, 'creature_id': {'normal': cid}, 'encounter': None, 'script': guardian_script(key, h(cid))})
    # the second and third Oculus probes fight as the first (the miniboss encounter's script; the three rows share tier, difficulty and model)
    for cid, (name, obj) in sorted(PROBE_NAMES.items()):
        if cid != 31667:
            units.append({'id': 'optimized_memory_probe_%d' % obj, 'name': name, 'creature_id': {'normal': cid}, 'encounter': 'optimized_memory_probes',
                          'script': mk['optimized_memory_probes']})
    doc['units'] = units
    # (their script puts these: the Warmongers' Conjured Fire Elementals)
    doc['skip_summons'] = {d: [49622] for d in ('normal', 'veteran')}

    # -- trash ----------------------------------------------------------------------------------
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

    # -- public event 157 -------------------------------------------------------------------------
    write_event(doc)
    print('datascape.json: %d spawns, %d encounters, %d units, %d trash; event 157 written' % (len(spawns), len(doc['encounters']), len(units), len(doc['trash'])))


def write_event(doc):
    ev = json.load(open(EVENTS_PATH))
    ev['events'] = [e for e in ev['events'] if e.get('id') != 157]
    # credit by the unit that dies (the event counts a kill of one of the ids). The pairs (395-397), Limbo (392), the Lattice (394) and the
    # three Oculus probes (648-650: Creature2 31667, 61818, 61819, PROBE_NAMES) are advanced by the map script.
    skip = {648, 649, 650}
    minis_kill = {str(m['objective_id']): {'kill': [m['creatures'][0]['creature_id']]} for m in doc['minibosses'] if m['objective_id'] not in skip}
    minis_kill['1881'] = {'kill': [56200]}
    credit = {'385': {'kill': [30495]}, '390': {'kill': [30497]}, '393': {'kill': [30498]}, '399': {'kill': [30505]}, **minis_kill}
    immortal = [2579, 2580, 2581, 2583, 2584, 2585, 2586, 2587, 2588, 2589, 2651, 2652]
    challenges = [2503, 2504, 2505, 2506, 2507, 2508, 2509, 2510, 2511, 2512, 2513, 2514, 2515, 2516, 2517, 2518, 2519, 2520, 2521, 2522, 2523, 2524, 2525, 2526]
    branch = [386, 2048, 2049, 387, 388, 389, 390, 392, 393, 394, 648, 649, 650, 1876, 1877, 1878, 1879, 1880, 1881, 1882, 1888, 1889, 1890]
    # counts of count-less objectives: one (the objective table gives 0 for kill and room objectives)
    zero = {o['objective_id'] for o in doc['objectives'] if o['count'] == 0}
    counts = {str(o): 1 for o in [385, 399, 395, 396, 397] + branch + challenges + immortal if o in zero}
    counts.update({'2521': 9, '2517': 3, '2516': 18, '2526': 3})
    ev['events'].append({
        'id': 157,
        'name': 'Reconstructive Memory Dive (Datascape, world 1333)',
        'label': 'designed. Objectives, texts, counts and anchors are the client tables (derived, PublicEvent 157 / PublicEventObjective 377-4663). '
                 'The order follows the guides (reference, ' + WIKI + 'Datascape): the System Daemons guard the way into the Oculus (385), then the three '
                 'elemental pairs (395-397: Megalith, Hydroflux and Visceralus with their weekly partners), then Avatus (399); the three branch bosses, the '
                 'wings\' minibosses, the Oculus probes and the challenges are bonus objectives (any order). Challenges are held by the map script '
                 '(Datascape) and advanced when their boss dies unless failed. The meters (Firewall Power 1465, Weather Cycle 1619, Corruption Shield 1557, '
                 'Exit Power 1817, Dehydration 2609 and the essences) are set by the bosses\' scripts. No medal: raids had none.',
        'start': {'kind': 'script'},
        'scope': 'instance',
        'sequence': [[385], [395, 396, 397], [398], [399]],
        'bonus': branch + challenges + immortal,
        'counts': counts,
        'credit': credit,
    })
    json.dump(canonicalise(ev), open(EVENTS_PATH, 'w'), indent=2, ensure_ascii=False)
    open(EVENTS_PATH, 'a').write('\n')


if __name__ == '__main__':
    main()
