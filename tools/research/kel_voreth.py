#!/usr/bin/env python3
"""Ruins of Kel Voreth, Level 1 and Level 2 (docs/research/2026-10-12-kel-voreth.md).

Patches apps/bezgelor_data/priv/data/instances/ruins-of-kel-voreth.json (the research
pass that produced the file is docs/dungeons/ruins-of-kel-voreth.md) and writes the
dungeon's public event definition (public_event_dungeons.json). Every value carries a label:

  derived    from the client tables (the table and row are in the basis)
  reference  from a public guide or footage (the URL is in the basis)
  guess      our extrapolation (the reasoning is in the basis)

What the client tables hold and do not hold (found while writing this): Creature2 has no
link to its spells, so an ability belongs to a boss when a Spell4 row's developer text
names the encounter ("e444 - Grond - ...", "e446 - Drokk - ...", "e449 - Forgemaster
Trogun - ...", "Miniboss - e453 - Darkwitch Gurka - ...", "Trash - ..."); the casts,
cooldowns, telegraphs, damage multipliers and the interrupt armor spells are the
spells' own (derived). The order, first casts, health thresholds, positions of
everything but the bosses' own anchors and the cadence are not in any table (guess or
reference: [DU] and [KVW] below).

    python3 tools/research/kel_voreth.py

Needs the research cache (tools/research/q.py; RESEARCH_CACHE=...) only for the
Creature2 factions of new spawns; without it the factions already in the file stay.
"""
import json
import os as _os
import sys as _sys
_sys.path.insert(0, _os.path.join(_os.path.dirname(_os.path.abspath(__file__)), '..', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
DOC_PATH = os.path.join(DATA, 'instances', 'ruins-of-kel-voreth.json')

sys.path.insert(0, HERE)
try:
    from q import row as _row  # noqa: E402
except Exception:  # no research cache: keep the factions already in the file
    _row = None

DU = 'https://web.archive.org/web/2015/http://dulfy.net/2014/07/13/wildstar-veteran-kel-voreth-dungeon-guide/'
KVW = 'https://wildstaronline-archive.fandom.com/wiki/Ruins_of_Kel_Voreth'
ACH = 'https://wildstar.fandom.com/wiki/List_of_Ruins_of_Kel_Voreth_achievements'

N = 'normal'
V = 'veteran'


def nv(normal, veteran):
    """A value that differs by difficulty (BezgelorWorld.Script.EncounterSpec resolves it)."""
    return {N: normal, V: veteran}


def ab(name, spell, first, every, target, label, basis, phases=None, jitter=0, hazard=None, burst=None,
       actions=None, difficulty=None, hold_facing=False, turn=None, stand_ms=None, field=False, after_cast=None):
    a = {'name': name, 'spell4_id': spell, 'first_ms': first, 'every_ms': every, 'jitter_ms': jitter, 'target': target}
    if hold_facing:
        a['hold_facing'] = True
    if stand_ms:
        a['stand_ms'] = stand_ms
    if field:
        # the spell's circles stay for its 9 s and tick on whoever stands in them (upstream #2456)
        a['field'] = True
    if turn:
        a['turn'] = turn
    if phases:
        a['phases'] = phases
    if hazard:
        a['hazard'] = hazard
    if burst:
        a['burst'] = burst
    if actions:
        a['actions'] = actions
    if after_cast:
        a['after_cast'] = after_cast
    if difficulty:
        a['difficulty'] = difficulty
    a['label'] = label
    a['basis'] = basis
    return a


def ph(pid, below, label, basis, on_enter=None, difficulty=None):
    p = {'id': pid, 'health_below': below, 'label': label, 'basis': basis}
    if on_enter:
        p['on_enter'] = on_enter
    if difficulty:
        p['difficulty'] = difficulty
    return p


def ring(center, radius, count, start_deg=0.0):
    out = []
    for i in range(count):
        a = math.radians(start_deg + 360.0 * i / count)
        out.append([round(center[0] + radius * math.cos(a), 2), center[1], round(center[2] + radius * math.sin(a), 2)])
    return out


# --------------------------------------------------------------------------------------
# Anchors (WorldLocation2 rows of world 1336, derived: docs/dungeons/ruins-of-kel-voreth.md)
# --------------------------------------------------------------------------------------

ARENA = [195.41, -899.36, 225.65]          # WL25145: objective 444/445 (Grond and the Blood Pit)
ELDAN = [612.3, -862.5, 684.5]             # WL25607 r160: objectives 448/450/456/459
FORGES = [192.5, -799.5, 776.2]            # WL25603 r160: objectives 447/451/461
DROKK = [596.36, -882.84, 976.53]          # WL25324
TROGUN = [-24.77, -736.46, 990.32]         # WL25325

# Unassigned anchors of Drokk's room (derived positions; their use is a guess: the "30 unassigned
# anchors cover the floor"), picked for spread.
DROKK_BOMB_POINTS = [[601.6, -882.8, 943.4], [628.8, -882.8, 943.9], [578.4, -882.8, 946.0],
                     [612.2, -882.8, 917.7], [586.3, -882.8, 917.3], [637.0, -882.8, 918.3]]
DROKK_CHASE_POINTS = [[538.4, -882.3, 932.1], [657.4, -882.8, 930.2], [544.3, -876.9, 906.5]]
DROKK_EDGE = [637.0, -882.8, 918.3]        # the east floor inside the walls (guess; WL27958 lay outside them)
DROKK_TETHER_POINTS = [[628.8, -882.8, 943.9], [637.0, -882.8, 918.3], [612.2, -882.8, 917.7]]

# Trogun's floor grid (derived positions): sphere lanes start on six of them (guess).
TROGUN_LANES = [[-1.5, -741.5, 921.5], [49.0, -741.5, 973.6], [33.3, -741.5, 940.2],
                [57.6, -738.8, 1007.8], [-46.7, -740.7, 967.4], [-19.8, -743.8, 892.3]]


# --------------------------------------------------------------------------------------
# The bosses
# --------------------------------------------------------------------------------------

SIGNAL_MAP = lambda name, boss: {'signal': 'map', 'name': name, 'data': {'boss': boss}}  # noqa: E731
LEVEL = nv(25, 50)

GROND_CAGES = ring(ARENA, 38.0, 8, 22.5)
BLOOD_PIT_FLEA = nv(33837, 56485)


# Maximum health: no tuning, so the server's creature formula applies (BezgelorWorld.CreatureProperties:
# BaseHealth' + 14 x Stamina', the final build's tables; docs/design/semantic-registry.md). The guide's
# veteran numbers ([DU], July 2014: Grond 1M, Gurka 626k, Drokk 1.2M, Trogun 1.2M) and Jabbithole's
# (Drop 5) are an older era: the final build's Creature2OverrideProperties rows differ (Drokk's and
# Trogun's level-20 rows are exactly 50,000 higher than the Drop 5 pages).
# Damage: no damage scale, the bosses deal what the client's tables give (retail). The 0.08 on normal
# that Stormtalon's Lair took from the bot simulator (GitHub #169) was not a retail value.


def grond_script():
    fleas = []
    # three fleas on both difficulties (a community tester's report of retail after F2P; the launch guide had four
    # on veteran)
    for i in range(1, 4):
        # (each at its own point of the ring: one-by-one spawns all stood at its first point, one on another)
        # (each with its own threat list, no fixate: a community tester, retail)
        fleas.append({'spawn': BLOOD_PIT_FLEA, 'count': 1, 'radius': 6.0, 'angle': 120 * (i - 1), 'tag': 'flea_%d' % i,
                      'attack': True, 'faction': 691, 'level': LEVEL})
    despawn_fleas = [{'despawn': 'flea_%d' % i} for i in range(1, 5)]
    return {
        'label': 'derived (abilities, spells, telegraphs, texts) / reference (rotation, adds, interrupt armor, enrage) / guess (cadence, thresholds, geometry)',
        'basis': ('Grond is the first boss of the Blood Pit. Spell4 rows "[KV] e444 - Grond - ..." are his kit (derived); how they combine is the guides: '
                  + KVW + ' (normal) and ' + DU + ' (veteran). Bone Cages are placed by the map script (Scripts.RuinsOfKelVoreth), the fleas by his Scratch Itch'),
        'encounter': {
            'leash_range': 90.0,
            'auto_attack': [37281, 37282],
            'interrupt_armor': {V: 4},
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'grond')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'grond')] + despawn_fleas,
            'on_death': [SIGNAL_MAP('boss_down', 'grond')] + despawn_fleas,
            'phases': [
                ph(1, 100, 'reference', 'The arena rotation: Bite/Chomp, Thrash behind Buck, Scratch Itch and its fleas (' + KVW + ', ' + DU + ')'),
                ph(2, 40, 'reference (normal) / guess (the 40%)',
                   '"Grond goes into a murderous frenzy!": Mutilate below about 40% on normal (' + KVW + '). The veteran has no fixed percentage (' + DU + ') so the phase is normal only',
                   on_enter=[{'yell': 344233}], difficulty=N),
            ],
            'abilities': [
                ab('Buck', 40118, 9000, 22000, 'self', 'derived (spell, telegraph: cone 18 m 55 degrees behind him, 0.4 s cast) / guess (first cast, repeat)',
                   'Spell4 40118 "e444 - Grond - Buck - Base", telegraph TD2455; ' + KVW + ' says the Thrash line appears behind him each time he bucks', jitter=1500),
                ab('Thrash', 37315, 12000, 26000, 'target', 'derived (spell, proxies 40109 and Sand Blast 48829: an 8 m x 45 m line) / reference (rotation) / guess (cadence)',
                   'Spell4 37315 cast 2 s then a 3.5 s channel into 40109 (5.5 s cast, 10 m circle); veteran: a 5.5 s channel that needs 5 interrupts (' + DU + ': 4 interrupt armor + 1). '
                   'He stands for the whole Thrash and turns once round anticlockwise, a step per kick (GitHub #2518, a player report of retail; derived: Spell4Effects of 37315 hold a ForcedMove on the caster, 1.0 turn in 5500 ms from phase 1 at 2000 ms, and the kicks are the 11 phases of 500 ms of its proxy 40109, SpellPhase)',
                   phases=[1], jitter=2000, hold_facing=True, stand_ms=8000, turn={'after_ms': 2000, 'turns': 1.0, 'steps': 11, 'every_ms': 500}),
                ab('Headbutt', 40117, 21000, 34000, 'target', 'derived (spell: 0.667 s cast, knockback) / guess (that he uses it in the pit, cadence)',
                   'Spell4 40117 "e444 - Grond - Headbutt - Base"; no guide names it, so it is a rare filler', phases=[1, 2], jitter=3000),
                ab('Bellow', 37585, 17000, 52000, 'self', 'derived (spell: 20 m circle, subdue 8 s and knockback by proxy 50232) / reference (veteran only, before the fleas)',
                   'Spell4 37585; ' + DU + ' has the veteran knockback and disarm before the fleas', phases=[1], jitter=2000, difficulty=V),
                ab('Bellow', 37585, 5000, 20000, 'self', 'derived (spell: 20 m circle, subdue 8 s and knockback by proxy 50232) / reference (a community tester, retail after F2P: he bellows from 40% on, every 20 s) / guess (first cast)',
                   'Spell4 37585', phases=[2], jitter=2000),
                ab('Scratch Itch', 58769, 24000, 56000, 'self', 'derived (spell, summon c33837) / reference (3 fleas on both difficulties: a community tester, retail after F2P; each with its own threat list: no fixate, a community tester (retail); text) / guess (cadence)',
                   'Spell4 58769 "Scratch Itch": 10.1 s cast; ' + KVW + ' and ' + DU + ' for the fleas. A flea that touches a Bone Cage is trapped, one that lives to the end of its 20 s Bloodburst splits (veteran). He keeps his facing through the cast and does not turn to the tank (GitHub #2518, a player report of retail)',
                   phases=[1], jitter=2000, actions=[{'yell': 302425}], hold_facing=True,
                   # the fleas come out when the cast is done (Spell4 castTime 10134; a community tester)
                   after_cast={'after_ms': 10134, 'actions': fleas}),
                ab('Mutilate', 37223, 4000, 14000, 'random_player', 'derived (spell: 10 m circle, then 45 and 90 degree cones, 4.25 s cast, knockdown) / reference (random player, below 40%) / guess (cadence)',
                   'Spell4 37223 via 63209 "Find Random Target"; ' + KVW, phases=[2], jitter=1500, difficulty=N),
                ab('Mutilate', 37223, 38000, 60000, 'random_player', 'derived (spell) / reference (veteran: it replaces Thrash at times) / guess (cadence)',
                   'Spell4 37223; ' + DU + ' has no fixed percentage for it', phases=[1], jitter=3000, difficulty=V),
            ],
            'enrage': nv(None, {
                'after_ms': 420000,
                'actions': [{'cast': 38051, 'target': 'self'}, {'signal': 'map', 'name': 'grond_enrage'}],
            }),
            'enrage_basis': 'Veteran soft enrage: the cages stop respawning (reference, ' + KVW + '); the time (7 minutes) is a guess; Blood Frenzy 38051 (+15% damage) is the derived buff he plausibly gets',
        },
    }


def gurka_script():
    return {
        'label': 'derived (spells, telegraphs, interrupt armor of the guides) / reference (rotation) / guess (cadence, thresholds)',
        'basis': 'Optional miniboss. Spell4 "Miniboss - e453 - Darkwitch Gurka - ..." (normal) and "(V) ..." (veteran) rows; the rotation is ' + KVW + ' and ' + DU,
        'encounter': {
            # the hazard units take her/his difficulty: the hazards' damage rows are gated by prerequisite 143 (difficulty)
            'helpers_inherit': True,
            'leash_range': 60.0,
            'auto_attack': nv(True, [63505]),
            'interrupt_armor': nv(2, 4),
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'gurka')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'gurka')],
            'on_death': [SIGNAL_MAP('boss_down', 'gurka')],
            'phases': [
                ph(1, 100, 'reference', 'Deadly Defilement and Afflicted Soil first (' + KVW + ')'),
                ph(2, 30, 'reference (veteran: Blinding Dark below about 30%) / guess (normal uses it throughout)',
                   KVW + ' and ' + DU + ': Blinding Dark below about 30%'),
            ],
            'abilities': [
                ab('Deadly Defilement', nv(44304, 63510), 7000, 32000, 'all_players',
                   'derived (spells 44305 -> 44304 circle 2.5 m / 63507 -> 63510 circle 4 m, 1.5 s / 1 s cast) / reference (a circle under each player every 2 s, 5 per player) / guess (cadence, the puddle creature)',
                   'The circle of a spell is placed where its caster stands, so each circle is cast by a puddle creature put under each player (Creature2 56572 "Suppression Field Invis Unit", an invisible unit: a guess), every 2 s, five times',
                   hazard={'creature': 56572, 'linger_ms': nv(1700, 1200), 'level': LEVEL, 'faction': 691}, burst={'count': 5, 'every_ms': 2000}, jitter=1000),
                ab('Afflicted Soil', nv(44303, 63506), 18000, 36000, 'self',
                   'derived (spell: 17 circles of 4 m in four lines, 1.5 s cast + 2.5 s channel, snare) / reference (4 lines of pools radiating from her) / guess (that these are the guides\' "Afflicted Ground", cadence)',
                   'Spell4 44303 "Trash - Osun F - Afflicted Soil" and 63506 "(V) Darkwitch Gurka - Afflicted Soil": no spell is named "Afflicted Ground"; the Afflicted Soil telegraph (17 circles) matches the four lines (docs/dungeons: open question 3)',
                   jitter=2000, field=True),
                ab('Blinding Dark', 44315, 15000, 40000, 'self', 'derived (spell: 60 m circle, 4 s cast, Blind 5 s) / reference (interrupt or face away) / guess (cadence)',
                   'Spell4 44315 + proxy 51974; ' + KVW, phases=[1, 2], jitter=3000, difficulty=N),
                ab('Blinding Dark', 63508, 2000, 40000, 'self', 'derived (spell: 60 m circle, 4 s cast, Blind 5 s and Subdue 10 s) / reference (veteran, below about 30%) / guess (cadence)',
                   'Spell4 63508 + proxy 63511; ' + DU, phases=[2], jitter=3000, difficulty=V),
            ],
        },
    }


def drokk_script():
    bombs = lambda tag, points: [{'spawn': nv(35538, 56497), 'at': points, 'tag': tag, 'faction': 691, 'level': LEVEL, 'experience': 6}]  # noqa: E731
    chasers = lambda tag: [{'spawn': nv(35424, 56496), 'at': DROKK_CHASE_POINTS, 'tag': tag, 'faction': 691, 'level': LEVEL, 'experience': 6}]  # noqa: E731
    despawn_all = [{'despawn': t} for t in ('bombs_1', 'bombs_2', 'chasers', 'tethers')]
    interlude_flags = {'flags': {'invulnerable': True, 'stationary': True}}
    open_flags = {'flags': {'invulnerable': False, 'stationary': False}}
    vet = V
    return {
        'label': 'derived (spells, telegraphs, interrupt armor, Moment of Opportunity) / reference (phases) / guess (cadence, interludes, geometry)',
        'basis': ('Spell4 "e446 - Drokk - ..." rows. Phases: ' + KVW + ' (normal: Deplete Silo, Bombshells at 80%, Enslave, a chase at 40%) and ' + DU
                  + ' (veteran: 8 phases). "He vanishes" at the interludes is modelled as invulnerable for a while (guess); the room anchors are the derived positions of the 30 unassigned WorldLocation2 rows'),
        'encounter': {
            # the hazard units take her/his difficulty: the hazards' damage rows are gated by prerequisite 143 (difficulty)
            'helpers_inherit': True,
            'leash_range': 100.0,
            'auto_attack': [39183, 39184],
            'interrupt_armor': 2,
            'moo_spell': 39290,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'drokk')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'drokk')] + despawn_all,
            'on_death': [SIGNAL_MAP('boss_down', 'drokk'), {'yell': [441334, 562505, 562506, 562507]}] + despawn_all,
            'phases': [
                ph('1', 100, 'reference', 'Deplete Silo: small circle on a player, then the missile (' + KVW + ')', difficulty=N),
                # ---- normal: 5 phases
                ph('2', 80, 'reference (80%) / guess (that he is untargetable)',
                   '"He vanishes and Bombshell Constructs pour out of the green portal" (' + KVW + '); modelled as invulnerable for 14 s',
                   on_enter=[interlude_flags] + bombs('bombs_1', DROKK_BOMB_POINTS[:3]) + [{'set_phase_after': 14000, 'phase': '3'}], difficulty=N),
                ph('3', 0.0, 'reference', '80-40%: Enslave about 10 s in, Suppression Wave for the rest (' + KVW + '); entered when the interlude ends',
                   on_enter=[open_flags], difficulty=N),
                ph('4', 40, 'reference (40%) / guess (that he is untargetable, 50 s)',
                   'Destructo Constructs follow the Tracking Beacon holder, Reorient re-targets every ~15 s, 2-3 times (' + KVW + ')',
                   on_enter=[interlude_flags, {'cast': 63237, 'target': 'random_player'}] + chasers('chasers') +
                            [{'fixate': 'chasers', 'target': 'random_player', 'ms': 15000}, {'set_phase_after': 50000, 'phase': '5'}], difficulty=N),
                ph('5', 0.0, 'reference', '40-0%: Deplete Silo, Suppression Wave and 3 Bombshells at intervals (' + KVW + ')', on_enter=[open_flags], difficulty=N),
                # ---- veteran: 8 phases
                ph('v1', 100, 'reference', '100-83%: Deplete Silo (' + DU + ')', difficulty=vet),
                ph('v2', 83, 'reference (83%) / guess (14 s)', 'Bombshells (' + DU + ')',
                   on_enter=[interlude_flags] + bombs('bombs_1', DROKK_BOMB_POINTS[:3]) + [{'set_phase_after': 14000, 'phase': 'v3'}], difficulty=vet),
                ph('v3', 0.0, 'reference', '83-63%: Deplete Silo and Suppression Wave (' + DU + ')', on_enter=[open_flags], difficulty=vet),
                ph('v4', 63, 'reference (63%) / guess (50 s)', 'The chase with the 3-beacon damage over time (' + DU + ')',
                   on_enter=[interlude_flags, {'cast': 63237, 'target': 'random_player'}] + chasers('chasers') +
                            [{'fixate': 'chasers', 'target': 'random_player', 'ms': 15000}, {'set_phase_after': 50000, 'phase': 'v5'}], difficulty=vet),
                ph('v5', 0.0, 'reference', '63-43%: Lockdown tethers (63143) (' + DU + ')', on_enter=[open_flags], difficulty=vet),
                ph('v6', 43, 'reference', '43-25%: tethered, room-wide shockwave (no spell known), then Suppression Wave (' + DU + ')', difficulty=vet),
                ph('v7', 25, 'reference (25%) / guess (50 s)', 'The chase with Bombshells (' + DU + ')',
                   on_enter=[interlude_flags, {'cast': 63237, 'target': 'random_player'}] + chasers('chasers') + bombs('bombs_2', DROKK_BOMB_POINTS[3:]) +
                            [{'fixate': 'chasers', 'target': 'random_player', 'ms': 15000}, {'set_phase_after': 50000, 'phase': 'v8'}], difficulty=vet),
                ph('v8', 0.0, 'reference', 'Below 25%: Suppression Wave spam (' + DU + ')', on_enter=[open_flags], difficulty=vet),
            ],
            'abilities': [
                # Deplete Silo: the missiles are cast by units on the players (a spell's telegraph is placed where its caster stands)
                ab('Homing Barrage', 39342, 8000, 26000, 'random_player', 'derived (Deplete Silo 39156 -> Homing Barrage 39342, 3 m circle) / reference (small circle on a player, then the missile) / guess (cadence, 4 missiles)',
                   'Spell4 39156 "Deplete Silo" channels 6 s into 39342; the missiles are cast by invisible units on random players (56572, guess) because a telegraph is placed at the caster. Challenge 976 is lost when one hits',
                   phases=['1', '3', '5', 'v1', 'v3', 'v5', 'v6', 'v8'], jitter=2000,
                   hazard={'creature': 56572, 'linger_ms': 1500, 'level': LEVEL, 'faction': 691}, burst={'count': 4, 'every_ms': 1500}),
                ab('Enslave', 39201, 10000, 70000, 'self', 'derived (spell: 2 s cast, tether 45 s via 39274) / reference (everyone to the edge and tethered to Enslavement Units about 10 s in) / guess (the edge point, 3 units, cadence)',
                   'Spell4 39201 + proxy 39274; units 35418/35535 (' + KVW + '). The tether (hold at the unit for 45 s) is the spell\'s own aura; killing a unit frees only the players it holds (script; a community tester, retail: you free only yourself)',
                   phases=['3'], jitter=0,
                   actions=[{'push': 'players', 'to': DROKK_EDGE}, {'spawn': nv(35418, 35419), 'at': DROKK_TETHER_POINTS, 'tag': 'tethers', 'faction': 691, 'level': LEVEL}]),
                ab('Suppression Wave', 59041, 22000, 28000, 'self', 'derived (spell 59041 -> 51563: 3 s cast, rings from 10 m to 45 m; interrupt armor 2) / reference (for the rest of the fight) / guess (cadence)',
                   'Spell4 59041; interrupting it (CC through the 2 interrupt armor) gives the Moment of Opportunity 39290 (Vulnerability 7 s)',
                   phases=['3', '5', 'v3', 'v6', 'v8'], jitter=2000),
                ab('Suppression Wave', 59041, 12000, 14000, 'self', 'derived (spell) / reference (spam below 25%) / guess (cadence)',
                   'veteran spam phase (' + DU + ')', phases=['v8'], jitter=1000, difficulty=V),
                ab('Reorient', 74965, 15000, 15000, 'self', 'derived (spell: 3 s cast) / reference (the beacon re-targets about every 15 s) / guess (that Drokk casts it)',
                   'Spell4 74965 "Destructobot - Reorient"; the constructs fixate a new random player each time and the beacon moves with them',
                   phases=['4', 'v4', 'v7'], jitter=0,
                   actions=[{'cast': 63237, 'target': 'random_player'}, {'fixate': 'chasers', 'target': 'random_player', 'ms': 15000}]),
                ab('Bombshells', None, 15000, 42000, 'self', 'reference (3 Bombshells at intervals) / guess (cadence)',
                   KVW + ': "3 Bombshells at intervals"; each Bombshell Construct casts Detonate 39303 (16 m, 6 s) on itself (map script of the add)',
                   phases=['5'], jitter=2000, actions=bombs('bombs_2', DROKK_BOMB_POINTS[3:])),
                ab('Lockdown', 63143, 9000, 22000, 'random_player', 'derived (spell: tether 15 s, damage over time) / reference (veteran Lockdown tethers) / guess (cadence)',
                   'Spell4 63143 via 70858 "Find Random Target"; ' + DU, phases=['v5', 'v6'], jitter=2000, difficulty=V),
            ],
            'text_basis': 'Creature2ActionText 736 (derived): the death lines; the table says 100%',
        },
    }


def trogun_script():
    sphere = nv(53854, 53854)
    spheres = [{'spawn': sphere, 'at': TROGUN_LANES, 'tag': 'spheres', 'faction': 691, 'level': LEVEL}]
    return {
        'label': 'derived (spells, telegraphs, texts, Moment of Opportunity) / reference (phases) / guess (cadence, interrupt armor of the normal, geometry)',
        'basis': ('Spell4 "e449 - Forgemaster Trogun - ..." rows (the "[DEPRECATE]" ones are not used). Phases: ' + KVW + ' (forge phase at 60%) and ' + DU
                  + ' (50%): the veteran has the 50%. The sphere lanes are the derived positions of unassigned anchors of his floor (guess)'),
        'encounter': {
            'leash_range': 100.0,
            'auto_attack': [38793, 38794],
            'interrupt_armor': nv(2, 4),
            'moo_spell': 51596,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'trogun'), {'yell': [441396, 441397, 441398, 441399]}],
            'on_reset': [SIGNAL_MAP('boss_reset', 'trogun'), {'despawn': 'spheres'}],
            'on_death': [SIGNAL_MAP('boss_down', 'trogun'), {'yell': [441340, 441400, 441401, 441402]}, {'despawn': 'spheres'}],
            'phases': [
                ph(1, 100, 'reference', 'The opening: invulnerable at the forge for about 17 s channeling Exanite Weapon (' + KVW + ', ' + DU + ')',
                   on_enter=[{'flags': {'invulnerable': True, 'stationary': True}}, {'yell': 470862}, {'cast': 38802, 'target': 'self'},
                             {'set_phase_after': 17600, 'phase': 2}]),
                ph(2, 99.9, 'reference', 'Phase 1: Volcanic Strike, Forgemaster\'s Call (' + KVW + ')', on_enter=[{'flags': {'invulnerable': False, 'stationary': False}}]),
                ph(3, nv(60, 50), 'reference', 'Phase 2: back at the forge, invulnerable; Exanite Weapon throws blades down the stairs (60% ' + KVW + ', 50% ' + DU + ')',
                   on_enter=[{'flags': {'invulnerable': True, 'stationary': True}}, {'cast': 38802, 'target': 'self'}, {'set_phase_after': 20000, 'phase': 4}]),
                ph(4, 1, 'reference', 'Phase 3: phase 1 plus outward blades on Forgemaster\'s Call (' + KVW + ', ' + DU + ')',
                   on_enter=[{'flags': {'invulnerable': False, 'stationary': False}}]),
            ],
            'abilities': [
                ab('Volcanic Strike', nv(51970, 63106), 8000, nv(16000, 11000), 'target', 'derived (spell: 5 m circle, 2 s cast, knockdown 2 s; veteran 63106) / reference (veteran more often and longer-lasting) / guess (cadence)',
                   'Spell4 51970 and 63106; the lingering fire is Inferno 51991 -> 52014', phases=[2, 4], jitter=2000),
                ab('Inferno', 51991, 14000, 22000, 'random_player', 'derived (spell: 5 m circle, 1.5 s cast, then a damage-over-time channel 52014) / reference (lingering rocks and fire) / guess (cadence, target)',
                   'Spell4 51991; ' + KVW, phases=[2, 4], jitter=2000),
                ab("Forgemaster's Call", 52512, 20000, 46000, 'self', 'derived (spell: 8 m circle, 7 s cast, summons the spheres 58751) / reference (orbs roll in from all sides) / guess (cadence, 6 orbs from six lanes)',
                   'Spell4 52512 -> 58751; the spheres (Creature2 53854) roll to him from the lanes; the script of the sphere gives the catcher Essence of Primal Fire (58770) and puts a stack on Trogun when one reaches him (challenge 977)',
                   phases=[2, 4], jitter=2000, actions=spheres),
                ab('Exanite Shards', 51860, 12000, 24000, 'self', 'derived (spell: four 1 m x 2.5 m squares and a 2 m x 14 m line, damage over time) / reference (outward blades on Forgemaster\'s Call in phase 3) / guess (cadence)',
                   'Spell4 51860 "Exanite Shards - Damage"; ' + KVW, phases=[4], jitter=2000),
                ab('Molten Breath', 53077, 3000, 40000, 'self', 'derived (spell: 24 m cone of 30 degrees, 2 s cast + 17.6 s channel) / reference (blades down the stairs at the forge) / guess (cadence)',
                   'Spell4 53077 "Rock Show - Molten Breath"; ' + KVW, phases=[3], jitter=0),
            ],
            'text_basis': 'Creature2ActionText 737 (derived); the opening line is client text 470862 "The air becomes charged with exanite!" (derived)',
        },
    }


# --------------------------------------------------------------------------------------
# Trash (encounters-as-data for the packs; abilities from the "Trash - ..." Spell4 rows)
# --------------------------------------------------------------------------------------

def trash(tid, name, ids, spells, armor=None, note=None, actions_for=None):
    """spells: [(name, spell, first, every, target, extra)] -> one phase, abilities with guessed cadence."""
    abilities = []
    for s in spells:
        nm, spell, first, every, target = s[:5]
        extra = s[5] if len(s) > 5 else {}
        abilities.append(ab(nm, spell, first, every, target, 'derived (spell, cast, telegraph) / reference (that this mob uses it) / guess (first cast, repeat)',
                            'Spell4 %d; the mob\'s kit is in the guides (' % spell + KVW + ', ' + DU + ')', jitter=1500, **extra))
    enc = {'leash_range': 45.0, 'auto_attack': True, 'events': False, 'abilities': abilities,
           'phases': [ph(1, 100, 'derived', 'one phase: trash has no thresholds')]}
    if armor is not None:
        enc['interrupt_armor'] = armor
    return {
        'id': tid, 'name': name, 'role': 'trash', 'creature_id': ids, 'source': 'derived',
        'basis': note or ('Creature2 %s; kit from the Spell4 "Trash - ..." rows named for it (derived), assigned by ' % json.dumps(ids) + KVW),
        'script': {'label': 'derived (spells) / reference (kit, interrupt armor) / guess (cadence)',
                   'basis': 'Cadences are guesses; casts, telegraphs and cooldowns are the spells\' own', 'encounter': enc},
    }


def skeletons(creature, count=3):
    return [{'spawn': creature, 'count': count, 'radius': 3.0, 'tag': 'skeletons', 'attack': True, 'faction': 691, 'level': LEVEL}]


TRASH = [
    trash('blood-pit-gladiator', 'Blood Pit Gladiator', nv(51068, 51069),
          [('Mighty Swing', 49913, 5000, 14000, 'target'), ('Gladiator Rampage', 50318, 11000, 24000, 'target')], armor=2),
    trash('voreth-gladiator', 'Voreth Gladiator', nv(51453, 51454),
          [('Mighty Swing', 49913, 5000, 14000, 'target'), ('Gladiator Rampage', 50318, 11000, 24000, 'target')], armor=2),
    trash('blood-pit-necromancer', 'Blood Pit Necromancer', nv(50991, 50992),
          [('Raise Dead', 50253, 4000, 15000, 'self', {'actions': skeletons(50998)}),
           ('Wail of the Darkwitch', 50304, 12000, 26000, 'self')], armor=3),
    trash('voreth-necromancer', 'Voreth Necromancer', nv(51432, 51433),
          [('Raise Dead', 51975, 4000, 15000, 'self', {'actions': skeletons(51478)}),
           ('Wail of the Darkwitch', 50304, 12000, 26000, 'self')]),
    trash('mechano-slaver', 'Voreth Mechano Slaver', nv(32547, 32549),
          [('Mighty Swing', 49913, 5000, 14000, 'target'), ('Hammer Down', 49915, 10000, 20000, 'target'),
           ('Stomp', 49943, 14000, 20000, 'target')]),
    trash('enslaved-augmentor', 'Enslaved Augmentor', nv(37113, 37114),
          [('Rejuvenate', 40740, 6000, 22000, 'wounded_ally'), ('Dual Saw', 44468, 9000, 18000, 'target')], armor=2,
          note='Creature2 37113/37114; Rejuvenate heals "the Slaver" in the guides (' + KVW + '); the heal goes to the most wounded of its side within 40 m (the spell\'s range), herself when no one is hurt (a community tester: it healed no one); Dual Saw is the generic Eldan Augmentor row 44468, which the Jabbithole archive saw this Augmentor cast'),
    trash('enslaved-protector', 'Enslaved Protector', nv(37110, 37111),
          [('Exterminate', 40727, 8000, 24000, 'target'), ('Lockdown', 40712, 7000, 24000, 'target'),
           ('Resupply', 40713, 14000, 42000, 'self', {'actions': [{'spawn': nv(37791, 37792), 'count': 2, 'radius': 3.0, 'tag': 'probes', 'attack': True, 'faction': 691, 'level': LEVEL}]})],
          armor=4),
    trash('voreth-beastmaster', 'Voreth Beastmaster', nv(32606, 32607),
          [('Release the Hounds', 40689, 2000, None, 'self'), ('Pulverize', 51338, 7000, 18000, 'self')], armor=2),
    trash('voreth-warhound', 'Voreth Warhound', nv(32727, 32726),
          [('Maul', 40691, 5000, 12000, 'target')]),
    trash('voreth-blinded-slaver', 'Voreth Blinded Slaver', nv(32614, 32613),
          [('Motivation', 40629, 8000, 22000, 'self'), ('Magma Plume', 51968, 5000, 14000, 'target'),
           ('Conflagrate', 45606, 12000, 26000, 'random_player')], armor=2),
    trash('voreth-darkwitch', 'Voreth Darkwitch', nv(32618, 32619),
          [('Impending Doom', 40702, 6000, 24000, 'random_player'), ('Rupture', 50281, 14000, 26000, 'target'),
           ('Dread', 40708, 4000, 15000, 'target')], armor=3),
    trash('voreth-battlesworn', 'Voreth Battlesworn', nv(32555, 32556),
          [('Seismic Trample', 40693, 7000, 20000, 'target'), ('Hammer of Wrath', 40692, 12000, 28000, 'self')],
          note='Creature2 32555/32556; Hammer of Wrath is not interruptible (' + KVW + ')'),
]
for slave_ids, nm in [(nv(32621, 32622), 'Chua'), (nv(32623, 32624), 'Draken (female)'), (nv(32626, 32627), 'Draken (male)'),
                      (nv(32628, 32629), 'Human (male)'), (nv(32714, 32715), 'Human (female)')]:
    TRASH.append(trash('kel-voreth-slave-' + nm.split()[0].lower() + ('-f' if 'female' in nm else '-m' if 'male' in nm else ''),
                       'Kel Voreth Slave (%s)' % nm, slave_ids,
                       [('Break the Chains', 44220, 5000, 16000, 'self')],
                       note='Creature2 %d/%d; Break the Chains (AoE snare) is the slaves\' ability in the guides (%s)' % (slave_ids[N], slave_ids[V], KVW)))


# --------------------------------------------------------------------------------------
# Spawns, doors, entrances
# --------------------------------------------------------------------------------------

def faction_of(creature_id):
    if _row is None:
        return None
    r = _row('Creature2', creature_id)
    f = r and r.get('factionId')
    return f or None


# Objects of the optional objectives (Creature2 ids from the objectives' target groups; derived).
# Their positions inside each objective's area are not in any table: a ring around the area's
# anchor (guess), so that every optional objective can be completed.
OBJECTS = [
    # (kind, creature, count, area anchor, radius, start angle, objective, name, what)
    ('forge', 33302, 6, FORGES, 92.0, 0.0, 461, 'Kel Voreth Forge', 'e461 "Destroy Kel Voreth forges" (TG3903)'),
    ('supplies', 33334, 10, FORGES, 70.0, 18.0, 451, 'Kel Voreth War Supplies', 'e451 "Burn War Supplies" (TG3916)'),
    ('data', 33155, 6, ELDAN, 82.0, 30.0, 456, 'Eldan Schematic Data Storage', 'e456 "Access hidden Eldan Data Storage" (TG4422)'),
    ('monitor', 33768, 5, ELDAN, 96.0, 0.0, 459, 'Eldan Phase Monitor', 'e459 "Disable the Exo-Lab defenses" (TG4022)'),
    ('station', 33764, 4, ELDAN, 106.0, 45.0, 869, 'Kel Voreth Monitoring Station', 'hidden e459 monitoring stations (TG4028)'),
]
# The Eldan Phase Blasters: the hazard that the phase monitors switch off (challenge 847).
BLASTERS = nv(33090, 33091)


# The Act 2 gate (issue 1257): Creature2 32779 has no model (display group 24113 -> Creature2DisplayInfo
# 21526, no model path), so it stands in for a door the client draws itself, as Stormtalon's Lair's Stone
# Walls do. Without an ActivePropId the client keeps that door shut whatever the unit says.
ACT2_GATE = {
    'position': [268.81, -915.3, 296.38],
    'yaw': -133.1,
    'active_prop_id': 1382663,
    'provenance': 'guess',
    'basis': 'Creature2 32779 "e444 - To Act 2 Gate - Door" (CreationType 4, a Door; display group 24113, no model: '
             'derived) opens after Grond. It is created on the map prop 1382663, PRP_Door_Osun_A_000 (a PROp record '
             'of Map/OsunDungeon\'s area file osundungeon.4040.area: position, rotation and id, derived), as its '
             'ActivePropId, so the client plays the prop\'s open and shut states for the unit\'s; unbound, the prop '
             'stayed shut after Grond died (issue 1257). Guess: which of the arena\'s three PRP_Door_Osun_A_000 '
             'props is this gate. The map has exactly three, in the ring of walls around Grond\'s anchor WL25145, '
             'one per Blood Pit door unit (32777, 32778 "Grond\'s Gate", 32779); 1382663 is the north-east one, '
             'where the PRP_Osun_FortKit_Stairs_B flight with its fire pits and lights climbs from the arena floor '
             '(-900) towards the rest of the dungeon (-863 to -831 at 170 m out). Beyond the other two (1376281 '
             'north-west, 1376282 south-east) the map places no stairs or lit path, only a few drums and pipes. '
             'Yaw: the prop\'s, by the layout rule 2 atan2(y, w) + 180 degrees (the unit has no model). Was [121.97, -899.21, 302.89] (WL25150), a door the client never drew.',
}


def spawn_entry(sid, creature, name, pos, yaw, basis, source='guess', **extra):
    s = {'id': sid, 'creature_id': creature, 'name': name, 'position': pos, 'yaw': yaw, 'source': source, 'basis': basis}
    s.update(extra)
    return s


# More packs, so that the optional kill objectives can be completed: the client's counts are
# 447: 5 Battlesworn/Darkwitch, 448: 11 Mechano Slavers and constructs, 450: 18 slaves
# (the first pass of the research spawned 2, 3 and 8). Positions: rings in the objective areas (guess).
EXTRA = [
    # (kind, creature normal/veteran, name, center, radius, start angle, objective, count)
    ('battle', nv(32555, 32556), 'Voreth Battlesworn', FORGES, 60.0, 100.0, 447, 2),
    ('witch', nv(32618, 32619), 'Voreth Darkwitch', FORGES, 75.0, 200.0, 447, 1),
    ('slaver', nv(32547, 32549), 'Voreth Mechano Slaver', ELDAN, 45.0, 10.0, 448, 4),
    ('augment', nv(37113, 37114), 'Enslaved Augmentor', ELDAN, 52.0, 55.0, 448, 4),
    ('protect', nv(37110, 37111), 'Enslaved Protector', ELDAN, 68.0, 80.0, 448, 1),
    ('slave', nv(32621, 32622), 'Kel Voreth Slave', ELDAN, 120.0, 0.0, 450, 10),
]


def extra_spawns():
    out = []
    for kind, creature, name, center, radius, start, objective, n in EXTRA:
        for i, p in enumerate(ring(center, radius, n, start)):
            out.append(spawn_entry('kv-extra-%s-%d' % (kind, i + 1), creature, name, p, 0,
                                   'Added so that objective %d can reach its count (derived, PublicEventObjective): the research placed fewer than the objective counts. Ring point in the objective area (guess)' % objective,
                                   pack='kv-extra-%s-%d' % (kind, i + 1)))
    return out


def new_spawns():
    out = extra_spawns()
    for kind, creature, n, center, radius, start, objective, name, what in OBJECTS:
        for i, p in enumerate(ring(center, radius, n, start)):
            out.append(spawn_entry('kv-obj-%s-%d' % (kind, i + 1), {N: creature}, name, p, 0,
                                   'Creature2 %d, objective %d %s: the area of the objective is derived (WorldLocation2 r160); the place in it is a ring point (guess)' % (creature, objective, what),
                                   role='object', objective=objective))
    for i, p in enumerate(ring(ELDAN, 60.0, 5, 20.0)):
        out.append(spawn_entry('kv-blaster-%d' % (i + 1), BLASTERS, 'Eldan Phase Blaster', p, 0,
                               'Creature2 33090 (normal) / 33091 (veteran) "Eldan Phase Blaster - Hazard - Act 2": the exo-lab defense of the Eldan ruins; Phase Blast 36864 (4 m circle, 20 s cast). Ring in the Eldan area (guess)',
                               role='hazard'))
    return out


ENTRANCES = [
    {'kind': 'open_world_portal', 'label': 'Enter the Ruins of Kel Voreth (Auroria)', 'world_id': 22, 'creature_id': 33528,
     'instance_portal_id': 26, 'position': [-756.65, -794.98, -435.66], 'yaw': 58.5, 'source': 'derived',
     'basis': 'creature_spawns.json world 22: creature 33528 (entity type 14, InstancePortal 26 "Enter the Ruins of Kel Voreth", levels 22-25), rotation 1.021 rad; NF world DB Olyssia/Auroria.sql line 34443',
     'triggers': [
         {'position': [-746.48, -811.74, -441.74], 'radius': 5.5, 'provenance': 'derived',
          'basis': 'The floor under the portal the client draws. Map/Olyssia prop 1053944 (Instance_Vortex_BLU.m3, a standing disc of radius 16.81 at scale 1.98, so 33 m) stands exactly at the unit; its floor, the platform at -811.7, lies 17 m below the unit, and the model\'s own collision box stands 11 m behind the disc, so what a player walks into is the strip of floor between the disc and that wall, 11 m deep and as wide as the platform. Report 3524 stood there, at (-753.1, -811.7, -434.4), 3.7 m behind the disc, and nothing happened. One of four circles in a row that cover the strip (7 m apart, centres 5.5 m behind the disc).'},
         {'position': [-750.13, -811.71, -435.78], 'radius': 5.5, 'provenance': 'derived',
          'basis': 'As the first trigger: the next circle of the row.'},
         {'position': [-753.79, -811.71, -429.81], 'radius': 5.5, 'provenance': 'derived',
          'basis': 'As the first trigger: the next circle of the row.'},
         {'position': [-757.44, -811.74, -423.84], 'radius': 5.5, 'provenance': 'derived',
          'basis': 'As the first trigger: the next circle of the row.'},
     ]},
    {'kind': 'exit_portal', 'label': 'Leave the Ruins of Kel Voreth', 'world_id': 1336, 'creature_id': 40771,
     'instance_portal_id': 42, 'position': [-15.03, -733.58, 1009.12], 'yaw': -44.3, 'spawned_by': 'script', 'source': 'reference',
     'basis': 'Creature2 40771 "e161 - Leave the Ruins of Kel Voreth - Portal" (InstancePortal 42, portal type 3 = exit; derived). Spawned by the map script (Scripts.RuinsOfKelVoreth) when Trogun is down, not before (a community tester, retail), entity type 14 with the display of the entrance portal 33528 (guess); place: the tester\'s in-game /loc in retail after free-to-play (x, y, z, yaw), kept at that height.'},
]


# --------------------------------------------------------------------------------------
# The public event (161 "Forging an Armageddon")
# --------------------------------------------------------------------------------------

SLAVES = [32621, 32622, 32623, 32624, 32626, 32627, 32628, 32629, 32714, 32715]
EVENT_161 = {
    'id': 161,
    'name': 'Forging an Armageddon (Ruins of Kel Voreth, world 1336)',
    'label': ('designed. Objectives, their texts, categories, counts, medal points and target groups are the client tables (derived); the order '
              '(Blood Pit, Grond, Drokk, Trogun) follows ' + KVW + ' and the anchors; which creature credits which objective comes from the '
              'target groups (derived). Medals by points like the other dungeons (medal "points"): the bosses are 3 x 500 = 1500, the optional '
              'objectives 6 x 375 + Gurka 500 = 2750, the timer bonus 2500, the four challenges that can be built 4 x 400 = 1600 (845 has no points '
              'in the table; 846 and 5344, 400 and 2000, are not built). Thresholds (guess, from the launch rule of ' + DU + ': bronze = optionals, '
              'silver = in time, gold = challenges): bronze 4250 = every boss and every optional; silver 6750 = bronze + the timer bonus (40 min); '
              'gold 8350 = silver + the four challenges. The briefing (1695) stays Active: the hologram Toric Antevian can be used only while it is (Prerequisite 19203; '
              'derived), so it has no count here, and the table\'s (4294967295) is never reached.'),
    'start': {'kind': 'script'},
    'scope': 'instance',
    'medal': 'points',
    'thresholds': [4250, 6750, 8350],
    'sequence': [[445], [444], [446], [449]],
    'bonus': [447, 448, 450, 451, 453, 456, 459, 461, 869, 845, 847, 975, 976, 977, 3202, 1695],
    'hold_unless_failed': [845, 847, 975, 976, 977],
    'counts': {'449': 1, '3202': 1},
    'credit': {
        '445': {'kill': [51068, 51069, 50991, 50992]},
        '444': {'kill': [32534, 32535]},
        '446': {'kill': [32536, 32539]},
        '447': {'kill': [32555, 32556, 32618, 32619]},
        '448': {'kill': [32547, 32549, 37110, 37111, 37113, 37114]},
        '450': {'kill': SLAVES},
        '451': {'activate': [33334]},
        '453': {'kill': [33049, 33050]},
        '456': {'activate': [33155]},
        '459': {'activate': [33768]},
        '461': {'activate': [33302]},
        '869': {'activate': [33764]},
    },
    'phase_on': [{'phase': 1, 'on': 'succeeded:445'}],
}


def write_definitions():
    """Event 161 into the dungeons' definitions (other dungeons' entries stay)."""
    path = os.path.join(DATA, 'public_event_dungeons.json')
    doc = json.load(open(path))
    doc['events'] = [e for e in doc['events'] if e['id'] != 161] + [EVENT_161]
    json.dump(canonicalise(doc), open(path, 'w'), indent=2)


def main():
    doc = json.load(open(DOC_PATH))
    scripts = {'grond': grond_script(), 'gurka': gurka_script(), 'drokk': drokk_script(), 'trogun': trogun_script()}
    roles = {'grond': 'boss', 'gurka': 'miniboss', 'drokk': 'boss', 'trogun': 'boss'}
    for e in doc['encounters']:
        e['script'] = scripts[e['id']]
        e['role'] = roles[e['id']]
    doc['trash'] = TRASH

    # spawns: Creature2 factions, Grond arrives after the Blood Pit (phase 1), objects, the exit portal
    spawns = [s for s in doc['spawns'] if not s['id'].startswith(('kv-obj-', 'kv-blaster-', 'kv-extra-'))]
    spawns += new_spawns()
    for s in spawns:
        ids = s['creature_id']
        first = (ids.get(N) or ids.get(V)) if isinstance(ids, dict) else ids
        f = faction_of(first)
        if f and 'faction1' not in s:
            s['faction1'] = f
            s['faction2'] = f
        if s['id'] == 'kv-grond' and 'phase' not in s:
            s['phase'] = 1
            s['basis'] += " Grond enters after the three packs of the Blood Pit are down (objective 445): the event's phase 1 spawns him."
        if s['id'] == 'kv-exit' and 'entity_type' not in s:
            s['entity_type'] = 14
            s['display_info'] = 22237
            s['basis'] += ' Entity type 14 (portal) with the display of the entrance portal 33528 (guess).'
    doc['spawns'] = spawns

    for d in doc['doors']:
        if d['creature_id'] == 34155:
            d['opens_on_objective'] = None
            d['name'] = 'Drokk Door'
            d['basis'] = 'Creature2 34155 "[KV] e446 - Drokk - Door"; open until the fight: it closes behind the group when Drokk is engaged (no retreat) and opens when he is down or the fight resets (guess)'
        if d['creature_id'] == 54221:
            d['position'] = [475.13, -859.40, 836.90]
            d['yaw'] = 43.36
            d['active_prop_id'] = 4709293
            d['provenance'] = 'reference'
            d['basis'] = 'Creature2 54221 "e446 - Drokk - Post Drokk Forcefield": closed until Drokk is down; at a community tester\'s in-game /loc in retail (x, y, z, yaw), the barrier on the way to the Exanite Forge, which opens after Drokk (the tester); it stands between two Eldan antennas (props 3648864 and 3648865 of osundungeon.4140.area, derived)'
            d['basis'] += '; it is drawn through the map prop 4709293, PRP_Door_Generic_Forcefield_001 of osundungeon.4140.area (at 474.48 / 836.79, derived), as its ActivePropId: the blue wall the tester saw shut the way.'
        if d['creature_id'] == 32779:
            d.update(ACT2_GATE)
        if d['creature_id'] == 32777 and 'Not spawned' not in d['basis']:
            d['basis'] += ' Not spawned: the geometry of the entry is unknown, the group drops into the pit (reference) and there is nothing to close.'
    doc['entrances'] = [e for e in doc['entrances'] if e.get('kind') == 'start'] + ENTRANCES
    doc['lockout'] = {
        'period': 'none', 'source': 'reference',
        'basis': 'Dungeons had no lockout: they could be run repeatedly (rewards were gated by medals and the daily queue bonus, not saves). Killing a boss saves nothing; an instance is bound to the group while it runs and closes empty after 10 minutes (Instances.Rules).',
    }
    doc['medals'] = {
        'event_id': 161, 'source': 'reference', 'timer_minutes': 40,
        'basis': 'Launch medals (' + DU + ', ' + KVW + '): bronze = clear plus all optional objectives; silver = the same within 40 minutes; gold = silver plus all challenges and no deaths. Implemented as medal "dungeon" in public_event_dungeons.json.',
    }
    notes = [n for n in doc.get('notes', []) if not n.startswith('Level 2')]
    notes.append('Level 2 (docs/research/2026-10-12-kel-voreth.md): encounter scripts, trash kits, objects, event 161 definition: tools/research/kel_voreth.py')
    doc['notes'] = notes
    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    write_definitions()
    print('patched ruins-of-kel-voreth.json: %d spawns, %d trash kits, %d bosses; wrote public_event_dungeons.json'
          % (len(doc['spawns']), len(doc['trash']), len(doc['encounters'])))


if __name__ == '__main__':
    main()
