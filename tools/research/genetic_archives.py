#!/usr/bin/env python3
"""Genetic Archives, Levels 1-3 (docs/research/2026-10-12-genetic-archives.md).

Patches apps/bezgelor_data/priv/data/instances/genetic-archives.json (the research
pass that produced the file is docs/raids/genetic-archives.md) and writes the raid's
public event definition (event 159 in public_event_dungeons.json). Every value
carries a label:

  derived    from the client tables (the table and row are in the basis)
  reference  from a public guide, addon or wiki (the URL is in the basis)
  guess      our extrapolation (the reasoning is in the basis)
  designed   a value chosen here (docs/design/designed-values.md "Genetic Archives")

The client tables give the spells (casts, telegraphs, effects), the creatures, the
public event's objectives and the WorldLocation2 anchors; Creature2 links to no spell,
so a kit is the Spell4 rows whose developer text names the encounter ("[GA] e410 -
Strain Mauler - ...", "[GA] Trash - Plague Breeder - ..."). Phases, timers and the
order come from the guides and RaidCore; the rest (cadences, places of trash and
props) is labelled guess.

    python3 tools/research/genetic_archives.py

Idempotent: it rewrites the blocks it owns from the research blocks already in the
file.
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
DOC_PATH = os.path.join(DATA, 'instances', 'genetic-archives.json')
EVENTS_PATH = os.path.join(DATA, 'public_event_dungeons.json')

WIKI = 'https://wildstar.fandom.com/wiki/'
RAIDCORE = 'https://github.com/Immemor/RaidCore/tree/master/Encounters/GA'
WSS = 'https://github.com/olbat/ws-strategies/tree/master/ga'
ORIG = 'https://web.archive.org/web/2017/https://www.origination-jabbit.com/index.php/Guides/--ga/'
DOC = 'docs/raids/genetic-archives.md'

sys.path.insert(0, os.path.join(ROOT, 'tools', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)

# Simulator tuning (docs/community/test-reports/genetic-archives-sim-2026-10-12.md): health
# and damage scale per encounter on normal (the raid has one difficulty: the portal's game
# mode dialog offers veteran only, so both keys carry the same values).
#
# Health: the wiki's (reference) times RAID_HEALTH_FACTOR (designed): the simulated raid,
# level-50 bots in quest greens, deals about 0.4 of a launch raid's damage, while the
# raid's timers (X-89's floor, Kuralak's eggs, the Prototypes' berserk) are retail ones.
# Damage scale (designed, #169): 0.08 left the bosses harmless at level 50, 0.15 killed
# most of the raid in two minutes.
RAID_HEALTH_FACTOR = 0.45
WIKI_HEALTH = {
    'experiment_x89': 23170014,
    'kuralak': 29001722,
    'phagetech_prototypes': 8501722,
    'phage_maw': 18351722,
    'phageborn_convergence': 10000000,
    'dreadphage_ohmna': 24500000,
}
# X-89 lower still (designed): his floor is the soft enrage, and the simulated raid,
# which loses more platforms and players to falls than a practised one, ran out of
# floor at about 300 s with 12 % of 7,000,000 left.
HEALTH_FACTOR = {'experiment_x89': 0.25, 'kuralak': 0.35}
TUNING = {k: {'health': int(round(v * HEALTH_FACTOR.get(k, RAID_HEALTH_FACTOR)))} for k, v in WIKI_HEALTH.items()}
# The Phageborn Convergence (#331): the four bosses of the week at 4,500,000 each (the wiki's x 0.45) were more than the
# 20-bot raid could burn down before Equalize and the midphases undid it; at 2,500,000 each (0.556 of that) the raid
# kills the council in 5:35 with two deaths (docs/community/test-reports/genetic-archives-sim-2026-10-14.md).
SIM_TUNED = {'phageborn_convergence': 2_500_000}
DAMAGE_SCALE = 0.1
# X-89 (designed): his frontal casts follow whoever he last cast at, so they hit the
# simulated raid often; 0.06 keeps his damage near Kuralak's.
DAMAGE_FACTOR = {'experiment_x89': 0.06, 'phageborn_convergence': 0.05}


def tuning(health=None, scale=DAMAGE_SCALE):
    t = {}
    if health:
        t['health'] = health
    if scale is not None:
        t['damage_scale'] = scale
    return {'normal': dict(t), 'veteran': dict(t)}


def ab(name, spell, first, every, target, label, basis, phases=None, jitter=0, hazard=None, burst=None, actions=None):
    a = {'name': name, 'spell4_id': spell, 'first_ms': first, 'every_ms': every, 'jitter_ms': jitter, 'target': target}
    if phases:
        a['phases'] = phases
    if hazard:
        a['hazard'] = hazard
    if burst:
        a['burst'] = burst
    if actions:
        a['actions'] = actions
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

# ---------------------------------------------------------------------------------------------
# The six bosses


def x89():
    enc = {
        'tuning': tuning(TUNING['experiment_x89'].get('health'), DAMAGE_FACTOR['experiment_x89']),
        'leash_range': 120.0,
        'auto_attack': True,
        **engaged('experiment_x89'),
        'phases': [ph(1, 100, 'reference', 'One phase; running out of floor is the soft enrage (' + WIKI + 'Experiment_X-89)')],
        'abilities': [
            ab('Resounding Shout', 47279, 4000, 30000, 'self', SPELL + ' / reference (opener) / ' + CADENCE,
               'Spell4 47279 PBAE knockback, cast 2.75 s; the opener ("the bridge collapses right after the first Resounding Shout", ' + WIKI + 'Experiment_X-89)'),
            ab('Shattering Shockwave (bridge)', 58855, 7500, None, 'self', SPELL + ' / reference',
               'Spell4 58855 "Bridge Destruction": six 45 x 10 squares 85-165 m ahead; once, after the first Shout'),
            ab('Shattering Shockwave', 47271, 10000, 12000, 'target', SPELL + ' / reference (at the tank) / ' + CADENCE,
               'Spell4 47271 line (half-width 12, 85 m) + circle r8; destroys the last platform it touches (module)'),
            ab('Repugnant Spew', 47351, 18000, 25000, 'self', SPELL + ' / reference / ' + CADENCE,
               'Spell4 47351 -> 47350 (6 s channel, cone 15-100 30 deg) -> 47332 DoT; the spin (47726/47727) is a ForcedMove of the caster, not modelled'),
            ab('Superheated Vapor Dispersion', 47469, 20000, 20000, 'random_player', SPELL + ' / reference (platform AE) / ' + CADENCE,
               'Spell4 47469: one platform footprint around its caster, so it is placed by a hazard (the X-89 Platform Test unit 53579, derived) on a player',
               hazard={'creature': 53579, 'linger_ms': 1500, 'faction': 1209}),
        ],
    }
    return {'label': 'derived (spells, telegraphs, platform footprint) / reference (mechanics) / guess (cadence, floor layout)',
            'basis': DOC + ' "1. Experiment X-89"; the floor, Corruption Globule, Strain Bomb and Mighty Leap are GeneticArchives.ExperimentX89',
            'module': 'GeneticArchives.ExperimentX89', 'encounter': enc}


def kuralak():
    enc = {
        'tuning': tuning(TUNING['kuralak'].get('health')),
        'leash_range': 120.0,
        'auto_attack': True,
        **engaged('kuralak'),
        'phases': [
            ph(1, 100, 'reference', 'Phase 1: lasers and two Vanishes (' + WIKI + 'Kuralak_the_Defiler; ' + RAIDCORE + '/Kuralak.lua)'),
            ph(2, 70, 'reference (the phase) / guess (70 %: RaidCore warns "P2 SOON" at 74 %)', 'Phase 2: pillars explode, Outbreak, eggs, DNA Siphon',
               on_enter=[{'signal': 'self', 'name': 'phase_two'}]),
        ],
        'abilities': [
            ab('Vileness', 57729, 9000, 15000, 'random_player', SPELL + ' / reference ("small circles under 3 random players") / ' + CADENCE,
               'Spell4 57729 circle r3, snare; three at a time', burst={'count': 3, 'every_ms': 400}),
            ab('Chromosome Corruption', 56649, 10000, 30000, 'random_other', SPELL + ' / reference (marks phase 2) / ' + CADENCE,
               'Spell4 56649 (cast 5 s) -> 56650 -> 56652 (+100 % damage and healing since 12/16/2014)', phases=[2]),
            ab('Outbreak', 60623, 15000, 45000, 'self', SPELL + ' / reference (RaidCore: first 15 s into phase 2, then 45 s)',
               'Spell4 60623 (8 s): circle r36.6 + four cones; the gaps are the pillar shadows', phases=[2]),
        ],
    }
    return {'label': 'derived (spells, telegraphs) / reference (phases, RaidCore timers, pillar coordinates) / guess (threshold, outer pillars, laser cadence)',
            'basis': DOC + ' "2. Kuralak the Defiler"; pillars, Vanish, DNA Siphon and the eggs are GeneticArchives.Kuralak',
            'module': 'GeneticArchives.Kuralak', 'encounter': enc}


def prototypes_commander():
    enc = {
        'tuning': tuning(TUNING['phagetech_prototypes'].get('health')),
        'leash_range': 120.0,
        'auto_attack': True,
        'interrupt_armor': 1,
        **engaged('phagetech_prototypes'),
        'phases': [
            ph('active', 100, 'reference', 'Two bots active at a time; the Commander at the pull (' + RAIDCORE + '/Prototypes.lua)'),
            ph('idle', 0, 'reference', 'Powered down: entered by the rotation (GeneticArchives.PhagetechPrototypes)'),
        ],
        'abilities': [
            ab('Destruction Protocol', 59662, 12000, 20000, 'target', SPELL + ' / reference (tank root and heavy damage) / ' + CADENCE,
               'Spell4 59662 "Command Bot - Pound Tank", cast 4.5 s', phases=['active']),
            ab('Forced Production', 60810, 15000, 30000, 'self', SPELL + ' / reference (interrupt it; "Production Halted") / ' + CADENCE,
               'Spell4 60810 (cast 6 s, summons Maintenance Construct C-5 54055)', phases=['active'],
               actions=[{'spawn': 54055, 'count': 1, 'radius': 6.0, 'tag': 'adds', 'attack': True, 'faction': 1209}]),
        ],
        'enrage': {'after_ms': 585000, 'actions': [{'yell': 'Phagetech Prototypes: berserk!'}, {'hurt': 'players', 'amount': 100000000}],
                   'label': 'reference', 'basis': 'Berserk 585 s (' + RAIDCORE + '/Prototypes.lua)'},
    }
    return {'label': 'derived (spells) / reference (rotation, openers, berserk) / guess (cadence, pedestals)',
            'basis': DOC + ' "3. Phagetech Prototypes"; the rotation and openers are GeneticArchives.PhagetechPrototypes',
            'module': 'GeneticArchives.PhagetechPrototypes', 'encounter': enc}


def prototype_bot(role, health, abilities):
    enc = {
        'tuning': tuning(health),
        'leash_range': 120.0,
        'auto_attack': True,
        'interrupt_armor': 1,
        'events': False,
        'phases': [ph('active', 100, 'reference', 'Active while the Commander has it powered up'),
                   ph('idle', 0, 'reference', 'Powered down')],
        'abilities': abilities,
    }
    return {'label': 'derived (spells) / reference (kit) / guess (cadence)', 'basis': DOC + ' "3. Phagetech Prototypes" (' + role + ')',
            'module': 'GeneticArchives.PhagetechPrototypes.Bot', 'encounter': enc}


def phage_maw():
    enc = {
        'tuning': tuning(TUNING['phage_maw'].get('health')),
        'leash_range': 150.0,
        'auto_attack': True,
        **engaged('phage_maw'),
        'phases': [
            ph('ground', 100, 'reference', 'Ground phase: Laser Blast, Plasma Flower, Detonation Bombs (' + WIKI + 'Phage_Maw)'),
            ph('air', 0, 'reference', 'Air phase: entered by GeneticArchives.PhageMaw (Aerial Bombardment, Crater)'),
        ],
        'abilities': [
            ab('Laser Blast', 60437, 8000, 15000, 'target', SPELL + ' / reference (frontal beam at the tank) / ' + CADENCE,
               'Spell4 60437: three 2 x 130 beams and a 12 x 130 field (60835, 10 s)', phases=['ground']),
            ab('Plasma Flower', 56531, 12000, 20000, 'random_other', SPELL + ' / reference (on non-tanks) / ' + CADENCE,
               'Spell4 56531 -> 56532: seven r5 circles staggered 0-3.5 s', phases=['ground']),
            ab('Obliterate', 58702, 20000, 25000, 'target', SPELL + ' / ' + CADENCE, 'Spell4 58702: tank hit and threat modification', phases=['ground']),
        ],
    }
    return {'label': 'derived (spells, telegraphs) / reference (batteries, RaidCore bomb timers, air phase, Crater) / guess (cadence, prop positions)',
            'basis': DOC + ' "4. Phage Maw"; the batteries, bombs and air phase are GeneticArchives.PhageMaw',
            'module': 'GeneticArchives.PhageMaw', 'encounter': enc}


def convergence_controller():
    enc = {
        'leash_range': 200.0,
        'auto_attack': False,
        'stationary': True,
        **engaged('phageborn_convergence'),
        'phases': [ph(1, 100, 'reference', 'Normal phase and midphases (' + RAIDCORE + '/PhageCouncil.lua)')],
        'abilities': [],
    }
    return {'label': 'derived (god unit 53608, spells) / reference (roster, RaidCore timers, midphases, end phase) / guess (ring cadence, positions)',
            'basis': DOC + ' "5. Phageborn Convergence"; GeneticArchives.PhagebornConvergence runs the council',
            'module': 'GeneticArchives.PhagebornConvergence', 'encounter': enc}


def member(role, interrupt_armor, abilities, on_aggro=None):
    enc = {
        'tuning': tuning(SIM_TUNED['phageborn_convergence'], DAMAGE_FACTOR['phageborn_convergence']),
        'leash_range': 150.0,
        'auto_attack': True,
        'events': False,
        'phases': [ph(1, 100, 'reference', 'One phase; the midphases come from the god unit')],
        'abilities': abilities,
    }
    if interrupt_armor is not None:
        enc['interrupt_armor'] = interrupt_armor
    if on_aggro:
        enc['on_aggro'] = on_aggro
    return {'label': 'derived (spells, role tags) / reference (kit) / guess (cadence)',
            'basis': DOC + ' "5. Phageborn Convergence" (' + role + '); health: 2,500,000 each, set by the encounter simulator (the wiki gives 10,000,000 each: reference; x 0.45 was 4,500,000, designed; Level 3, #331)',
            'module': 'GeneticArchives.ConvergenceMember', 'encounter': enc}


def ohmna():
    p1 = [1, 'sub1', 'sub2', 2, 3]
    enc = {
        'tuning': tuning(TUNING['dreadphage_ohmna'].get('health')),
        'leash_range': 150.0,
        'auto_attack': True,
        'interrupt_armor': 4,
        **engaged('dreadphage_ohmna'),
        'phases': [
            ph(1, 100, 'reference', 'Body Slam x3, Torrent, tank swap, Devour or Erupt (' + WIKI + 'Dreadphage_Ohmna)'),
            ph('sub1', 85, 'reference (submerges) / guess (85 %)', 'Dreadphage Ohmna submerges: Genetic Mutations walk in',
               on_enter=[{'signal': 'self', 'name': 'submerge'}]),
            ph('sub2', 65, 'reference (submerges) / guess (65 %)', 'The second submerge', on_enter=[{'signal': 'self', 'name': 'submerge'}]),
            ph(2, 50, 'reference', '"The Archives tremble": tentacles from 50 %', on_enter=[{'signal': 'self', 'name': 'tentacles'}]),
            ph(3, 17, 'reference (RaidCore warns at 20/17 %)', 'Three Ravenous Maws', on_enter=[{'signal': 'self', 'name': 'maws'}]),
            ph('final', 8, 'guess (when the final phase starts)', 'Might of the Dreadphage', on_enter=[{'signal': 'self', 'name': 'final'}]),
        ],
        'abilities': [
            ab('Body Slam', 47359, 10000, 45000, 'target', SPELL + ' / reference (x3 in sequence) / ' + CADENCE,
               'Spell4 47359 (cast 3 s; two cones 5-40 30 deg)', phases=p1, burst={'count': 3, 'every_ms': 4000}),
            ab('Genetic Torrent', 47364, 30000, 60000, 'self', SPELL + ' / reference (RaidCore: every 60 s)',
               'Spell4 47364 -> 47441 (12 s rotating beam)', phases=[1, 2]),
            ab('Genetic Torrent (maws)', 47364, 10000, 40000, 'self', SPELL + ' / reference (RaidCore: every 40 s with the Maws)',
               'Spell4 47364', phases=[3]),
            ab('Erupt', 47361, 20000, 32000, 'self', SPELL + ' / reference (RaidCore: the next "pillar" 32 s after a cast)',
               'Spell4 47361: circle r12 and three r33 cones; the safe lanes are the gaps', phases=p1),
            ab('Devour', 60925, 25000, 40000, 'target', SPELL + ' / reference (eats the tank; 4 interrupt armor) / ' + CADENCE,
               'Spell4 60925 (cast 5 s, Ability Restriction)', phases=p1),
            ab('Bored (threat reset)', None, 42000, 43000, 'target', 'reference (RaidCore: "Dreadphage Ohmna is bored with <player>!" every ~42-45 s)',
               'A tank swap: her threat is reset', phases=p1, actions=[{'threat_reset': True}]),
            ab('Genetic Torrent (giant)', 72663, 5000, 40000, 'self', SPELL + ' / reference (final phase)', 'Spell4 72663 -> 72709', phases=['final']),
            ab('Body Slam (giant)', 75717, 10000, 15000, 'target', SPELL + ' / reference (final phase) / ' + CADENCE, 'Spell4 75717', phases=['final']),
        ],
    }
    return {'label': 'derived (spells, telegraphs, core meters) / reference (phases, RaidCore timers) / guess (thresholds of the submerges and the final phase, cadence)',
            'basis': DOC + ' "6. Dreadphage Ohmna"; cores, leeches, submerges, tentacles and Maws are GeneticArchives.DreadphageOhmna',
            'module': 'GeneticArchives.DreadphageOhmna', 'encounter': enc}


# ---------------------------------------------------------------------------------------------
# Minibosses (the generic runner)

MINI_HEALTH = 3000000
MB = 'derived (spells) / reference (mechanics: ' + ORIG + ', ' + WSS + '/mini_bosses_1.md) / guess (cadence)'


def mini(key, abilities, interrupt_armor=None, phases=None):
    enc = {
        'tuning': tuning(MINI_HEALTH),
        'leash_range': 90.0,
        'auto_attack': True,
        'phases': phases or [ph(1, 100, 'reference', 'One phase')],
        'abilities': abilities,
    }
    if interrupt_armor is not None:
        enc['interrupt_armor'] = interrupt_armor
    return {'label': MB, 'basis': DOC + ' "Minibosses and event rooms" (' + key + '); health 3,000,000 designed (no reference value)', 'encounter': enc}


MINIBOSSES = {
    'hideously_malformed_mutant': mini('hideously_malformed_mutant', [
        ab('Mitosis', 62732, 8000, 20000, 'self', SPELL + ' / ' + CADENCE, 'Spell4 62732 (summons Uncontrolled Cellular Growth 56183)',
           actions=[{'spawn': 56183, 'count': 2, 'radius': 8.0, 'tag': 'squirgs', 'attack': True, 'faction': 1209}]),
        ab('Genetic Consumption', 62733, 15000, 25000, 'self', SPELL + ' / reference (interrupt it) / ' + CADENCE, 'Spell4 62733 (cast 3 s)'),
        ab('Cancerous Breeding', 62657, 20000, 30000, 'self', SPELL + ' / ' + CADENCE, 'Spell4 62657 knockdown'),
    ], interrupt_armor=1),
    'gravitron_operator': mini('gravitron_operator', [
        ab('Gravity Spike', 62709, 6000, 14000, 'random_player', SPELL + ' / reference ("stand still") / ' + CADENCE, 'Spell4 62709 circle r5'),
        ab('Gravity Swell', 62736, 12000, 25000, 'self', SPELL + ' / ' + CADENCE, 'Spell4 62736 circle r35, pull, snare'),
        ab('Gravity Crush', 62652, 20000, 30000, 'self', SPELL + ' / ' + CADENCE, 'Spell4 62652 ring 10-150 (cast 6 s)'),
    ], phases=[
        ph(1, 100, 'reference', 'Every 25 %: Gravity Flux'),
        ph(2, 75, 'reference', 'Gravity Flux (70448: the raid launched)', on_enter=[{'cast': 70448, 'target': 'self'}]),
        ph(3, 50, 'reference', 'Gravity Flux', on_enter=[{'cast': 70448, 'target': 'self'}]),
        ph(4, 25, 'reference', 'Gravity Flux', on_enter=[{'cast': 70448, 'target': 'self'}]),
    ]),
    'fetid_miscreation': mini('fetid_miscreation', [
        ab('Ravage', 62946, 7000, 15000, 'random_player', SPELL + ' / ' + CADENCE, 'Spell4 62946 (DistributedDamage circle r7)'),
        ab('Genetic Decomposition', 62947, 20000, 45000, 'self', SPELL + ' / reference (interrupt it: interrupt armor 63086) / ' + CADENCE,
           'Spell4 62947 (cast 20 s)'),
    ], interrupt_armor=2),
    'genetic_monstrosity': mini('genetic_monstrosity', [
        ab('Foul Rupture', 61341, 6000, 15000, 'random_player', SPELL + ' / ' + CADENCE, 'Spell4 61341 circle r7'),
        ab('Repulsive Cultivation', 61357, 12000, 25000, 'self', SPELL + ' / ' + CADENCE, 'Spell4 61357 (cast 4 s)'),
        ab('Radiation Bath', 61378, 18000, 30000, 'random_player', SPELL + ' / reference ("kite under the shower") / ' + CADENCE, 'Spell4 61378 circle r12'),
    ]),
    'phagetech_guardian_c148': mini('phagetech_guardian_c148', [
        ab('Hookshot', 61418, 8000, 20000, 'random_player', SPELL + ' / ' + CADENCE, 'Spell4 61418'),
        ab('Eradicate', 61419, 10000, 15000, 'target', SPELL + ' / ' + CADENCE, 'Spell4 61419 cone and circle'),
        ab('Genetic Overload', 61409, 15000, 30000, 'self', SPELL + ' / reference (pillars blow; interrupt the double) / ' + CADENCE, 'Spell4 61409 / 61321'),
    ], interrupt_armor=2),
    'phagetech_guardian_c432': mini('phagetech_guardian_c432', [
        ab('Hookshot', 61418, 8000, 20000, 'random_player', SPELL + ' / ' + CADENCE, 'Spell4 61418'),
        ab('Eradicate', 61419, 10000, 15000, 'target', SPELL + ' / ' + CADENCE, 'Spell4 61419 cone and circle'),
        ab('Genetic Overload', 61321, 15000, 30000, 'self', SPELL + ' / reference / ' + CADENCE, 'Spell4 61321 (both pillars)'),
    ], interrupt_armor=2),
    'malfunctioning_battery': mini('malfunctioning_battery', [
        ab('Alter Polarity', 62641, 15000, 40000, 'self', SPELL + ' / reference (interrupt each Alter Polarity) / ' + CADENCE, 'Spell4 62641 (cast 16 s)'),
        ab('Voltage Storm', 62683, 10000, 18000, 'random_player', SPELL + ' / ' + CADENCE, 'Spell4 62683 -> 70256 circle r5'),
        ab('Power Siphon', 70241, 20000, 30000, 'self', SPELL + ' / ' + CADENCE, 'Spell4 70241'),
    ], interrupt_armor=2),
    'malfunctioning_piston': mini('malfunctioning_piston', [
        ab('Lockdown', 62552, 8000, 20000, 'random_player', SPELL + ' / reference (CC-break) / ' + CADENCE, 'Spell4 62552 circle r15, tether'),
        ab('Dash', 62556, 12000, 22000, 'random_player', SPELL + ' / ' + CADENCE, 'Spell4 62556 rect'),
        ab('Shear Casing', 62568, 20000, 35000, 'self', SPELL + ' / reference (interrupt) / ' + CADENCE, 'Spell4 62568 (cast 10.25 s)'),
    ], interrupt_armor=2),
    'malfunctioning_dynamo': mini('malfunctioning_dynamo', [
        ab('Static Shock', 61330, 6000, 12000, 'target', SPELL + ' / reference (tanks collect it) / ' + CADENCE, 'Spell4 61330'),
        ab('Static Discharge', 61340, 15000, 25000, 'self', SPELL + ' / reference (interrupt before the 4th circle) / ' + CADENCE, 'Spell4 61340 (cast 6 s)'),
    ], interrupt_armor=2),
    'malfunctioning_gear': mini('malfunctioning_gear', [
        ab('Repeat', 61496, 15000, 30000, 'self', SPELL + ' / reference (interrupt Repeat, 4 interrupt armor) / ' + CADENCE, 'Spell4 61496 (cast 10 s)'),
        ab('Corrosive Fluid', 70948, 8000, 16000, 'target', SPELL + ' / reference (tanks soak) / ' + CADENCE, 'Spell4 70948 circle r5.5'),
    ], interrupt_armor=4),
}

# ---------------------------------------------------------------------------------------------
# Trash kits (spells whose developer text names the creature; Spell4, derived)

TRASH_KITS = {
    52986: [('Mitosis', 56543), ('Burrow', 56579)],
    52987: [('Empowering Corruption', 56544), ('Vile Reproduction', 61201)],
    53010: [('Mitosis', 56543), ('Burrow', 56579)],
    53017: [('Mitosis', 56543), ('Burrow', 56579)],
    53020: [('Symbiotic Shockwave', 56926)],  # 56619 Symbiotic Reconstruction revives a dead one: not modelled
    54766: [('Spastic Sinew', 61207), ('Expel', 62929)],
    54771: [('Bile Expulsion', 61210), ('Putrefy', 61226)],
    54792: [('Stomp', 61255), ('Demolish', 61403)],
    54881: [('Maim', 61283), ('Infect Essence', 70342)],
    54957: [('Genetic Enhancement', 61327), ('Abominable Crash', 61381)],
    55022: [('Castigate', 61404)],
    55036: [('Death Spike', 61415), ('Strain Synergy', 61417)],
    55040: [('Raging Rush', 61467)],
    55041: [('Raging Rush', 61467), ('Repulsive Recharge', 61471)],
    55042: [('Raging Rush', 61467), ('Repulsive Recharge', 61471)],
    55043: [('Raging Rush', 61467)],
    55050: [('Stomp', 61255), ('Demolish', 61403)],
    55052: [('Entangle', 61474), ('Ambush', 61477)],
    55053: [('Corruption Globule', 61458)],
    55065: [('Colossal Crush', 62561), ('Discharge', 62520)],
    56169: [('Nanite Empowerment', 70288)],
    56170: [('Nanite Infection', 62654)],
    56125: [('Bestial Scourge', 62627), ('Aberrant Bite', 62635)],
    56185: [('Reverberating Shockwave', 62682), ('Symbiotic Shockwave', 62706)],
    56225: [('Nanite Expulsion', 62719)],
}

# Event-room units given scripts here (they are not in `trash`).
ROOM_UNITS = {56125: 'Corrupted Beast', 56185: 'Ultimate Symbiote', 56169: 'Nanite Infused Defender',
              56170: 'Nanite Distribution Construct', 56225: 'Techno-Phage Nanite Cloud', 56095: 'Archive Defense System'}


PASTEBIN = 'https://pastebin.com/PAJ1h2sZ'  # the archived trash guide with a list of abilities per creature


def trash_script(cid, name):
    abilities = []
    for i, (an, spell) in enumerate(TRASH_KITS.get(cid, [])):
        if spell == 61471:  # the client names it for the whole pack; the guide says which creatures cast it
            abilities.append(ab(an, spell, 4000 + 3000 * i, 12000 + 5000 * i, 'random_player',
                                'derived (spell, cast, telegraph) / reference (the guide lists it for this creature: ' + PASTEBIN + '; interrupt it: '
                                + WSS + '/trashs_1.md) / ' + CADENCE,
                                'Spell4 61471, its description names the pack (#6), not the creature', jitter=1500))
            continue
        abilities.append(ab(an, spell, 4000 + 3000 * i, 12000 + 5000 * i, 'target' if i == 0 else 'random_player',
                            'derived (spell, cast, telegraph) / reference (the pack\'s kit: ' + WSS + '/trashs_1.md) / ' + CADENCE,
                            'Spell4 %d, its description names %s ("[GA] Trash - ...")' % (spell, name), jitter=1500))
    return {'label': 'derived (spells) / reference (kit) / guess (cadence)',
            'basis': 'Kit: the Spell4 rows whose developer text names the creature (derived); cadences are guesses',
            'encounter': {'tuning': tuning(None), 'leash_range': 50.0, 'auto_attack': True, 'events': False,
                          'phases': [ph(1, 100, 'derived', 'Trash: one phase')], 'abilities': abilities}}


# Trash packs: (id, centre, [creature ids], basis). Positions guess: between the encounter
# anchors along the route the guides describe (no capture of the raid exists).
PACKS = [
    ('ga-a1-entry', (-463.6, -88.0, 60.0), [53010, 52985, 52985], 'Genetic Abomination with Rejects, on the way north from the start'),
    ('ga-a1-west', (-780.0, -86.0, -125.0), [52987, 52985, 52985], 'Plague Breeder, between the Genetic Monstrosity and the Malformed Mutant'),
    ('ga-a1-x89', (-1120.0, -103.0, -320.0), [54957, 54957], 'Pack #5: two Corrupted Experimental Abominations before X-89 (ws-strategies)'),
    ('ga-a1-south', (-805.0, -100.0, -505.0), [52986, 53017], 'Bloated and Deficient Genetic Abominations between X-89 and the Fetid Miscreation'),
    ('ga-a1-east', (-147.0, -88.0, -124.0), [53020, 53020], 'Two Genetic Symbiotes between the Monstrosity and the Gravitron Operator'),
    ('ga-a1-horsemen', (170.0, -96.0, -306.0), [55040, 55041, 55042, 55043], 'Pack #6, the "Four Horsemen", before Kuralak (ws-strategies)'),
    ('ga-a1-stalkers', (-150.0, -100.0, -490.0), [55052, 55053], 'Abhorrent Stalker and a Pulsing Plague Dripper between the Fetid Miscreation and Kuralak'),
    ('ga-a2-entry', (2793.0, -338.0, 0.0), [54766, 54771], 'Volatile Mauler and Elder Vilecaster, from the Act 2 arrival to the hub'),
    ('ga-a2-west', (2200.0, -320.0, -122.0), [54792, 55022, 54881], 'Brute, Darkblade and Crawler on the way to the Prototypes'),
    ('ga-a2-east', (3400.0, -320.0, -124.0), [55036, 55050], 'Deathspeaker and Darksoul on the way to Phage Maw'),
    ('ga-a2-south', (2793.0, -340.0, -420.0), [55065], 'Pack #7: the Phageborn Colossus south of the hub (ws-strategies)'),
    ('ga-a2-defense', (2793.0, -340.0, -900.0), [56473, 54881], 'Techno-Phage Pylon and a Crawler before the Convergence'),
]

# Event rooms: (key, objective, [(creature id, count)], radius)
ROOMS = [
    ('corrupted_beasts', 2450, [(56125, 7)], 10.0),
    ('archive_defense_systems', 2452, [(56095, 6)], 18.0),
    ('paragons_of_symbiosis', 2453, [(56185, 1)], 0.0),
    ('eldan_centrifuge', 2454, [(56169, 2), (56170, 2)], 10.0),
    ('nanite_filled_room', 2455, [(56225, 6)], 12.0),
]


def ring(centre, n, radius):
    x, y, z = centre
    if n == 1 or radius == 0:
        return [(x, y, z)] * n
    return [(round(x + radius * math.cos(2 * math.pi * k / n), 2), y, round(z + radius * math.sin(2 * math.pi * k / n), 2)) for k in range(n)]


# The client's own exit beside the start.
EXIT_START = (-463.5, -95.54, 246.2)
EXIT_START_BASIS = ('Creature2 59200 "Genetic Archives Access Panel - Zone Out (From Entrance)" '
                    '(InstancePortal 132, type 3: an exit; derived), the twin of the entrance 59199 in Western Grimvault; that it is at the entrance is its own description, 6 m behind the start is a guess (no spawn exists)')


def main():
    doc = json.load(open(DOC_PATH))
    doc['generated_by'] = 'tools/research/gen_raid.py + overlay.py (research), tools/research/genetic_archives.py (Levels 1-3)'
    doc['meta']['description'] = doc['meta']['description'].replace(' Not wired into code.', '') + \
        ' Wired into code: tools/research/genetic_archives.py, BezgelorWorld.Scripts.GeneticArchives.'

    doc['level'] = {'normal_creature_level': 50, 'veteran_creature_level': 50, 'queue_min': 50,
                    'source': 'derived', 'basis': 'Creature2 levels of every [GA] unit are 50 (genetic-archives.json creatures)'}
    doc['difficulties'] = {
        'normal': {'note': 'the raid has one difficulty (Raid Prime 20 Man rows)'},
        'veteran': {'note': 'the game mode dialog offers raids as veteran only (Instances.Rules.game_mode_dialog); the same creatures and tuning'},
    }
    doc['expected_completion_minutes'] = 150
    doc['coordinate_note'] = 'position = [x, y, z] with y up (WorldLocation2 position0..2)'

    doc['entrances'] = [
        {'kind': 'start', 'position': [-463.5, -93.4, 240.2], 'yaw': 180.0, 'world_location_id': 24083, 'world_id': 1462, 'source': 'guess',
         'basis': 'WorldLocation2 24083: the lowest id of world 1462 (NexusForever map_entrance rows point at one of the lowest ids of their world in 6 of 7 cases), '
                  'unreferenced, in the Act 1 parent zone 2770, on the Act 1 spine x = -463.5 south of every boss room'},
        {'kind': 'open_world_portal', 'creature_id': 59199, 'instance_portal_id': 102, 'world_id': 1061, 'position': [-322.73, -1040.8, -4097.79],
         'source': 'derived', 'basis': 'nf-worlddb Isigrol/WesternGrimvault.sql spawns the access panel 59199 (InstancePortal 102) here, Bio-Mech Facility Alpha, world 1061'},
        {'kind': 'exit_portal', 'creature_id': 59200, 'instance_portal_id': 132, 'world_id': 1462, 'position': list(EXIT_START), 'source': 'guess', 'basis': EXIT_START_BASIS},
        {'kind': 'exit_portal', 'creature_id': 54969, 'instance_portal_id': 106, 'world_id': 1462, 'position': [2793.2, -450.0, -159.6], 'source': 'guess',
         'basis': 'Creature2 54969 "Genetic Archives Zone Out - End Portal" (InstancePortal 106, derived); spawned by the map script when Ohmna dies, at WorldLocation2 46459 in the pit (guess: no spawn exists)'},
    ]
    doc['lockout'] = {'period': 'weekly', 'source': 'reference',
                      'basis': 'weekly, Wednesday 2am PST; any boss or miniboss kill saves (' + WIKI + 'Raid); every encounter of this file saves on its kill'}

    # -- spawns ------------------------------------------------------------------------------
    keep = [s for s in doc['spawns'] if s.get('role') in ('boss', 'miniboss')]
    for s in keep:
        if s['id'] == 'phagetech_prototypes':
            s['creature_id'] = {'normal': 54032}
            s['basis'] = 'objective location WorldLocation2 40467 (derived); the Phagetech Commander, the encounter\'s unit (the other bots are spawned by its script on the hub\'s other anchors, guess)'
        if s['id'] == 'phageborn_convergence':
            s['basis'] = 'objective location WorldLocation2 41638 (derived); the god unit 53608 (invisible) that spawns the roster'
    spawns = keep
    for pid, centre, ids, basis in PACKS:
        for i, (cid, pos) in enumerate(zip(ids, ring(centre, len(ids), 4.0))):
            spawns.append({'id': '%s-%d' % (pid, i + 1), 'creature_id': {'normal': cid}, 'position': list(pos), 'yaw': 0, 'pack': pid, 'role': 'trash',
                           'faction1': 1209, 'faction2': 1209, 'source': 'guess', 'basis': basis + '; places on a 4 m ring around a point between the anchors (guess)'})
    events = {e['key']: e for e in doc['events']}
    for key, objective, units, radius in ROOMS:
        centre = tuple(events[key]['spawn']['position'])
        n = sum(c for _, c in units)
        positions = ring(centre, n, radius)
        k = 0
        for cid, count in units:
            for _ in range(count):
                spawns.append({'id': '%s-%d' % (key, k + 1), 'creature_id': {'normal': cid}, 'position': list(positions[k]), 'yaw': 0, 'role': 'event',
                               'event_room': key, 'faction1': 1209, 'faction2': 1209, 'source': 'guess',
                               'basis': 'Event room objective %d anchor (derived); units on a ring around it (guess)' % objective})
                k += 1
    doc['spawns'] = spawns + [{'id': 'ga-exit-start', 'creature_id': {'normal': 59200}, 'name': 'Genetic Archives Access Panel', 'position': list(EXIT_START), 'yaw': 0.0, 'role': 'portal',
                               'entity_type': 14, 'faction1': 219, 'faction2': 219, 'source': 'guess', 'basis': EXIT_START_BASIS + '. So that a group can leave before the first pull'}]

    # -- encounters --------------------------------------------------------------------------
    scripts = {'experiment_x89': x89(), 'kuralak': kuralak(), 'phagetech_prototypes': prototypes_commander(), 'phage_maw': phage_maw(),
               'phageborn_convergence': convergence_controller(), 'dreadphage_ohmna': ohmna()}
    bosses = [e for e in doc['encounters'] if e['id'] in scripts]
    for e in bosses:
        e['role'] = 'boss'
        e['script'] = scripts[e['id']]
        if e['id'] == 'phagetech_prototypes':
            e['creature_id'] = {'normal': 54032}
            e['defeated_by'] = [54029, 54030, 54031, 54032]
    minis = []
    for m in doc['minibosses']:
        minis.append({'id': m['key'], 'name': m['creatures'][0]['name'], 'role': 'miniboss', 'objective_id': m['objective_id'],
                      'creature_id': {'normal': m['creatures'][0]['creature_id']}, 'location': m['spawn'], 'script': MINIBOSSES[m['key']],
                      'source': 'derived', 'basis': 'minibosses[] research block (' + m['objective_text'] + ')'})
    doc['encounters'] = bosses + minis

    # -- units (scripted parts of an encounter) ----------------------------------------------
    units = [
        {'id': 'phagetech_augmentor', 'name': 'Phagetech Augmentor', 'creature_id': {'normal': 54029}, 'encounter': 'phagetech_prototypes',
         'script': prototype_bot('augmentor', TUNING['phagetech_prototypes']['health'], [
             ab('Phagetech Borer', 64839, 8000, 18000, 'random_player', SPELL + ' / reference / ' + CADENCE, 'Spell4 64839 -> 64847 -> 64840: two 3 x 12 squares crossed', phases=['active']),
             ab('Summon Repairbot', 59758, 14000, 30000, 'self', SPELL + ' / reference ("burst the bot") / ' + CADENCE, 'Spell4 59758 (summons 54055)', phases=['active'],
                actions=[{'spawn': 54055, 'count': 1, 'radius': 6.0, 'tag': 'adds', 'attack': True, 'faction': 1209}])])},
        {'id': 'phagetech_protector', 'name': 'Phagetech Protector', 'creature_id': {'normal': 54031}, 'encounter': 'phagetech_prototypes',
         'script': prototype_bot('protector', TUNING['phagetech_prototypes']['health'], [
             ab('Pulse-A-Tron', 59719, 10000, 25000, 'self', SPELL + ' / reference ("stack at his feet") / ' + CADENCE, 'Spell4 59719 -> 59723 knockback -> 59706 waves', phases=['active']),
             ab('Defensive Translocation', 64842, 30000, 40000, 'self', SPELL + ' / reference / ' + CADENCE, 'Spell4 64842 (swap with the Augmentor; the swap itself is not modelled)', phases=['active'])])},
        {'id': 'phagetech_fabricator', 'name': 'Phagetech Fabricator', 'creature_id': {'normal': 54030}, 'encounter': 'phagetech_prototypes',
         'script': prototype_bot('fabricator', TUNING['phagetech_prototypes']['health'], [
             ab('Summon Destructobot', 59757, 8000, 30000, 'self', SPELL + ' / reference ("Cut the Red Wire") / ' + CADENCE, 'Spell4 59757; the Destructo Construct X (54056) casts Self-Destruct 59709 (12 s, r25)', phases=['active'],
                actions=[{'spawn': 54056, 'count': 1, 'radius': 10.0, 'tag': 'adds', 'faction': 1209}])])},
        {'id': 'golgox', 'name': 'Golgox the Lifecrusher', 'creature_id': {'normal': 52970}, 'encounter': 'phageborn_convergence',
         'script': member('Tank', None, [
             ab('Scatter', 56634, 9000, 20000, 'self', SPELL + ' / reference / ' + CADENCE, 'Spell4 56634 cone 2.5-25 180 deg, knockback'),
             ab('Demolish', 56877, 14000, 22000, 'random_other', SPELL + ' / reference ("5+ inside makes it safe") / ' + CADENCE, 'Spell4 56877 -> 76817 DistributedDamage r7.5')],
             on_aggro=[{'cast': 56602, 'target': 'self'}])},
        {'id': 'vratorg', 'name': 'Fleshmonger Vratorg', 'creature_id': {'normal': 52964}, 'encounter': 'phageborn_convergence',
         'script': member('DPS', None, [
             ab('Strain Rage', 57743, 8000, 18000, 'self', SPELL + ' / reference / ' + CADENCE, 'Spell4 57743 five 7 x 70 rects'),
             ab('Mighty Leap', 57862, 15000, 25000, 'random_player', SPELL + ' / reference / ' + CADENCE, 'Spell4 57862 circle r12, knockdown')])},
        {'id': 'terax', 'name': 'Terax Blightweaver', 'creature_id': {'normal': 52968}, 'encounter': 'phageborn_convergence',
         'script': member('Healer', 4, [
             ab('Strain Infection', 57623, 6000, 20000, 'random_player', SPELL + ' / reference / ' + CADENCE, 'Spell4 57623 -> 57630 circle r5, 30 s'),
             ab('Stitching Strain', 57410, 12000, 30000, 'self', SPELL + ' / reference (4 interrupt armor; heals every boss) / ' + CADENCE, 'Spell4 57410 (cast 4 s)')],
             on_aggro=[{'cast': 57210, 'target': 'self'}])},
        {'id': 'noxmind', 'name': 'Noxmind the Insidious', 'creature_id': {'normal': 52971}, 'encounter': 'phageborn_convergence',
         'script': member('Leader', None, [
             ab('Essence Rot', 58423, 10000, 24000, 'random_player', SPELL + ' / reference / ' + CADENCE, 'Spell4 58423 -> three cones 15-20 55 deg'),
             ab('Piercing Vision', 60399, 20000, 35000, 'random_player', SPELL + ' / reference / ' + CADENCE, 'Spell4 60399 cone r30 30 deg')])},
        {'id': 'ersoth', 'name': 'Ersoth Curseform', 'creature_id': {'normal': 52963}, 'encounter': 'phageborn_convergence',
         'script': member('Controller', None, [
             ab('Foul Scourge', 56983, 6000, 16000, 'self', SPELL + ' / reference / ' + CADENCE, 'Spell4 56983 -> 57000-57004 circles r5, Blind'),
             ab('Fester Bomb', 56962, 10000, 25000, 'random_player', SPELL + ' / reference / ' + CADENCE, 'Spell4 56962 tether, then 56963 Burst r10'),
             ab('Defilement', 57152, 14000, 20000, 'random_player', SPELL + ' / reference / ' + CADENCE, 'Spell4 57152 circle r3, 15 s')],
             on_aggro=[{'cast': 56893, 'target': 'self'}])},
    ]
    trash_ids = {t['creature_id'] if isinstance(t['creature_id'], int) else t['creature_id']['normal'] for t in doc['trash']}
    for cid, name in ROOM_UNITS.items():
        if cid in TRASH_KITS and cid not in trash_ids:
            units.append({'id': 'room_%d' % cid, 'name': name, 'creature_id': {'normal': cid}, 'encounter': None, 'script': trash_script(cid, name)})
    doc['units'] = units

    # -- trash ----------------------------------------------------------------------------------
    for t in doc['trash']:
        t['id'] = 'trash_%d' % t['creature_id'] if isinstance(t['creature_id'], int) else t.get('id')
        cid = t['creature_id'] if isinstance(t['creature_id'], int) else t['creature_id']['normal']
        t['creature_id'] = {'normal': cid}
        t['role'] = 'trash'
        t['script'] = trash_script(cid, t['name'])

    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    open(DOC_PATH, 'a').write('\n')

    # -- public event 159 ------------------------------------------------------------------------
    ev = json.load(open(EVENTS_PATH))
    ev['events'] = [e for e in ev['events'] if e.get('id') != 159]
    minis_kill = {str(m['objective_id']): {'kill': [m['creatures'][0]['creature_id']]} for m in doc['minibosses']}
    credit = {'410': {'kill': [49198]}, '412': {'kill': [52969]}, '411': {'kill': [52974]}, '413': {'kill': [54032]},
              '416': {'kill': [53608]}, '415': {'kill': [49395]}, '2450': {'kill': [56125]}, '2452': {'kill': [56095]},
              '2453': {'kill': [56185]}, '2454': {'kill': [56169, 56170]}, '2455': {'kill': [56225]}, **minis_kill}
    challenges = [2498, 2499, 2500, 2501, 2502, 2572, 2573, 2574, 2575, 2576, 2577, 2602, 2603, 2604, 2605, 2615, 2702]
    bonus = [410, 412, 411, 413, 416, 2393, 2394, 2395, 2396, 2397, 2450, 2452, 2453, 2454, 2455] + challenges
    counts = {str(o): 1 for o in challenges + [415, 416, 2393, 2394, 2452, 2453]}
    counts.update({'2450': 7, '2454': 4, '2455': 6, '2452': 6})
    ev['events'].append({
        'id': 159,
        'name': 'From Archives into Armies (Genetic Archives, world 1462)',
        'label': 'designed. Objectives, texts, counts and anchors are the client tables (derived, PublicEvent 159 / PublicEventObjective 410-4651). '
                 'The order follows the guides (reference, ' + WIKI + 'Genetic_Archives): Act 1 ends with the Fetid Miscreation (2433), the four Malfunctioning '
                 'minibosses (2388-2391) are the Ohmna seal, then Dreadphage Ohmna (415); the other bosses, minibosses, event rooms and challenges are bonus '
                 'objectives (any order). Challenges are held by the map script (GeneticArchives) and advanced when their boss dies unless failed. '
                 'Counts of count-less objectives: one kill, or the units the room spawns (designed). The four power-core meters (2157-2160) are set by '
                 'Ohmna\'s script. No medal: raids had none.',
        'start': {'kind': 'script'},
        'scope': 'instance',
        'sequence': [[2433], [2388, 2389, 2390, 2391], [415]],
        'bonus': bonus,
        'counts': counts,
        'credit': credit,
    })
    json.dump(canonicalise(ev), open(EVENTS_PATH, 'w'), indent=2, ensure_ascii=False)
    open(EVENTS_PATH, 'a').write('\n')
    print('genetic-archives.json: %d spawns, %d encounters, %d units, %d trash; event 159 written' % (len(doc['spawns']), len(doc['encounters']), len(units), len(doc['trash'])))


if __name__ == '__main__':
    main()
