#!/usr/bin/env python3
"""Sanctuary of the Swordmaiden, Level 1 and Level 2 (docs/research/2026-10-12-sanctuary.md).

Patches apps/bezgelor_data/priv/data/instances/sanctuary-of-the-swordmaiden.json (the
research pass that produced the file is docs/dungeons/sanctuary-of-the-swordmaiden.md) and
writes the dungeon's public events (166 and 202) into public_event_dungeons.json.
Every record carries `provenance` (derived / reference / guess) and a `basis`:

  derived    from the client tables (the table and row are in the basis)
  reference  from a public guide or footage (the URL is in the basis)
  guess      our extrapolation (the reasoning is in the basis)

Like the Ruins of Kel Voreth (tools/research/kel_voreth.py), whose shape this follows:
Creature2 links to no spell, so an ability belongs to a boss when a Spell4 row's developer
text names the encounter ("e479 - Shallaos - ...", "Miniboss - e493 - ...", "Trash - ...");
casts, telegraphs, cooldowns, coefficients and interrupt-armor spells are the spells' own
(derived). The order, first casts, health thresholds, health pools, positions of everything
but the objective anchors, and the cadence are not in any table (reference or guess).

    python3 tools/research/sanctuary.py

Needs nothing but the instance file; the Creature2 factions of the new spawns are in FACTION
below (read from Creature2.tbl when the research cache exists: tools/research/q.py).
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
DOC_PATH = os.path.join(DATA, 'instances', 'sanctuary-of-the-swordmaiden.json')

sys.path.insert(0, os.path.join(HERE, '..', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)

W = 'https://wildstaronline-archive.fandom.com/wiki/Sanctuary_of_the_Swordmaiden'
RL = 'https://wildstar.fandom.com/wiki/Patch_09/29/2015'
JH = 'https://web.archive.org/web/20140619170338/http://www.jabbithole.com:80/npcs/deadringer-shallaos-85-veteran'
ACH = 'https://wildstar.fandom.com/wiki/List_of_Sanctuary_of_the_Swordmaiden_achievements'

N = 'normal'
V = 'veteran'


def nv(normal, veteran):
    """A value that differs by difficulty (BezgelorWorld.Script.EncounterSpec resolves it)."""
    return {N: normal, V: veteran}


LEVEL = nv(40, 50)
HOSTILE = 978          # Creature2 faction of the Moldwood and Lifeweaver creatures
ZEALOT = 1306          # the zealous Torine, Shallaos, Rayna, the effigies
DAMAGE_SCALE_NORMAL = 1.0   # the retail formula unscaled (the former 0.08 was a bot-simulator stopgap, GitHub #169)
HAZARD = 56572         # Creature2 "Suppression Field" (an invisible unit: the hazard creature of the Ruins of Kel Voreth)


def ring(center, radius, count, start_deg=0.0):
    out = []
    for i in range(count):
        a = math.radians(start_deg + 360.0 * i / count)
        out.append([round(center[0] + radius * math.cos(a), 2), center[1], round(center[2] + radius * math.sin(a), 2)])
    return out


# --------------------------------------------------------------------------------------
# Anchors (WorldLocation2 rows of world 1271, derived: docs/dungeons/sanctuary-of-the-swordmaiden.md)
# --------------------------------------------------------------------------------------

START = [4294.5, -794.32, -4000.11]
APPROACH = [4294.5, -794.3, -3940.1]       # WL22131 r160: objective 495 (the zealots)
SHALLAOS = [4259.54, -799.45, -3886.19]    # WL22123
ONDU = [4033.02, -773.21, -2560.41]        # WL22124
SKASH = [3607.26, -728.58, -3484.01]       # WL22125
RAYNA = [5040.48, -758.07, -3319.17]       # WL22126
SELENE = [4241.08, -793.92, -3316.56]      # WL22128
HOLDER = [4164.19, -786.95, -3433.33]      # WL22066: the relic holder
ECHO = [4165.49, -786.62, -3427.74]        # WL22127: Selene's Echo and the ritual
HUB = [4165.2, -787.3, -3441.2]            # WL32019 r16: the platform in front of the holder
TERRACE = [4278.8, -794.3, -2668.5]        # WL22136 r160: Lifeweaver Terrace (objectives 496/501/629/630)
MOLDWOOD = [3578.0, -786.4, -3269.5]       # WL22137 r160 (502/641)
GORGERS = [3591.7, -806.2, -3248.0]        # WL22133 r160 (497)
TEMPLE = [4863.7, -798.0, -3319.8]         # WL22138 r160 (499/503)
HUB_FIELD = [4247.6, -772.8, -3302.3]      # WL23186 r240 (627/628)
PRISON = [3584.0, -728.6, -3458.7]         # WL32477: Skash's prisoner (objective 1504)

# Unassigned anchors (derived positions; their use is a guess), picked for spread.
SHALLAOS_SHRINES = [[4276.6, -800.0, -3820.2], [4285.6, -800.0, -3833.3], [4299.3, -800.1, -3844.3],
                    [4235.3, -800.6, -3825.8], [4229.5, -800.8, -3836.2], [4215.7, -800.4, -3843.0]]  # WL32398..32410
ONDU_PEDESTALS = [[4016.8, -773.2, -2557.3], [4017.9, -773.2, -2564.6], [4011.9, -773.2, -2575.1]]    # WL35397/35399/35401
ONDU_ENTRANCE = [4070.7, -772.5, -2608.8]  # WL34247: where the Blight Bombs come in (guess)
SELENE_LIGHTS = [[4237.9, -784.2, -3367.1], [4227.8, -784.1, -3378.8], [4252.8, -784.2, -3367.6], [4267.3, -784.2, -3370.5],
                 [4273.6, -784.1, -3359.2], [4266.7, -784.1, -3348.8], [4255.4, -784.2, -3351.6], [4243.9, -784.2, -3336.8],
                 [4258.0, -784.2, -3337.0], [4231.2, -784.2, -3343.6], [4217.7, -784.2, -3337.8], [4234.6, -783.7, -3326.7]]  # WL32959..32986
SELENE_EFFIGIES = [[4259.8, -784.1, -3313.4], [4245.5, -784.2, -3311.1], [4230.9, -783.5, -3308.7], [4218.5, -783.9, -3312.1],
                   [4222.4, -782.2, -3324.8]]                                                                                    # WL32969/32970/32984/32985/32943
REVIVAL_POINTS = [[4252.5, -784.5, -3453.0], [4253.4, -784.8, -3461.7], [4252.8, -786.0, -3470.0], [4250.9, -789.0, -3479.5]]  # WL22786..22789
SELENE_MELD = [4242.9, -783.8, -3351.2]    # WL33454: where Shadow Meld teleports her (derived, Spell4 42791)


# --------------------------------------------------------------------------------------
# Building blocks
# --------------------------------------------------------------------------------------

def basis_of(spell, name, ref, extra=''):
    parts = ['Spell4 %s "%s": cast, telegraph and effects are the spell\'s own (derived)' % (spell, name) if spell is not None
             else 'No spell of its own: "%s" is made of actions only (spawns, a signal)' % name]
    if ref:
        parts.append('that the creature uses it, and the order: ' + ref + ' (reference)')
    else:
        parts.append('that the creature uses it is a guess')
    parts.append('first cast, repeat and target are guesses')
    return '; '.join(parts) + ('. ' + extra if extra else '.')


def ab(name, spell, first, every, target, ref=W, phases=None, jitter=0, hazard=None, burst=None, actions=None,
       difficulty=None, extra='', provenance='guess', basis=None):
    a = {'name': name, 'spell4_id': spell, 'first_ms': first, 'every_ms': every, 'jitter_ms': jitter, 'target': target}
    if phases:
        a['phases'] = phases
    if hazard:
        a['hazard'] = hazard
    if burst:
        a['burst'] = burst
    if actions:
        a['actions'] = actions
    if difficulty:
        a['difficulty'] = difficulty
    a['provenance'] = provenance
    a['basis'] = basis or basis_of(spell if not isinstance(spell, dict) else '/'.join(str(x) for x in spell.values()), name, ref, extra)
    return a


def ph(pid, below, basis, provenance='guess', on_enter=None, difficulty=None):
    p = {'id': pid, 'health_below': below, 'provenance': provenance, 'basis': basis}
    if on_enter:
        p['on_enter'] = on_enter
    if difficulty:
        p['difficulty'] = difficulty
    return p


def sig_map(name, boss):
    return {'signal': 'map', 'name': name, 'data': {'boss': boss}}


def sig_self(name, **data):
    return {'signal': 'self', 'name': name, 'data': data}


def spawn(creature, count=1, radius=5.0, tag=None, attack=False, faction=HOSTILE, at=None, cast=None, experience=None):
    a = {'spawn': creature, 'count': count, 'radius': radius, 'faction': faction, 'level': LEVEL}
    if tag:
        a['tag'] = tag
    if attack:
        a['attack'] = True
    if at:
        a['at'] = at
    if cast:
        a['cast'] = cast
    if experience:
        a['experience'] = experience
    return a


INVULNERABLE = {'flags': {'invulnerable': True, 'stationary': True}}
OPEN = {'flags': {'invulnerable': False, 'stationary': False}}


def script(label_basis, encounter, module=None, provenance='guess'):
    s = {'provenance': provenance, 'basis': label_basis, 'encounter': encounter}
    if module:
        s['module'] = module
    return s


# Health: no tuning, so the server's creature formula applies (BezgelorWorld.CreatureProperties: BaseHealth' +
# 14 x Stamina', the final build's tables; docs/design/semantic-registry.md). The figures used before were
# guesses (veteran 0.6-1.6 M, normal 15 % of it); Jabbithole's veteran pages (Drop 5) are an older era.
# Rayna's two Molten Waves at "about 900k and 520k" [W] fit her final-build veteran health (1,516,409).
def tuning(vet_health=None):
    return {'normal': {'damage_scale': DAMAGE_SCALE_NORMAL}}


ENRAGE = nv(900000, 600000)   # a soft enrage: 15 minutes on normal, 10 on veteran (guess: no guide names one)


def enrage(yell=None):
    actions = [{'damage_scale': 1.5}]
    if yell:
        actions.insert(0, {'yell': yell})
    return {'after_ms': ENRAGE, 'actions': actions}


ENRAGE_BASIS = ('No guide names a hard enrage in this dungeon; a soft one is designed so that no fight lasts forever: after 15 minutes on normal '
                '/ 10 on veteran the boss deals 50% more than its tuned damage (guess; designed-values.md)')


# --------------------------------------------------------------------------------------
# Deadringer Shallaos (objective 479)
# --------------------------------------------------------------------------------------

def shallaos():
    chimes = spawn(nv(40382, 71125), 5, 14.0, tag='chimes', faction=ZEALOT)
    reverb = lambda tag: {  # noqa: E731
        'spawn': 40434, 'at': SHALLAOS_SHRINES[:3], 'tag': tag, 'faction': ZEALOT, 'level': LEVEL}
    interlude = lambda pid, nxt: ph(  # noqa: E731
        pid, nxt[0], 'Retreat to the shrine (Retreat 42116) and immune (Sonic Barrier 42343): ' + W + ' (reference); 31 s is a guess',
        'reference', [INVULNERABLE, {'cast': 42116, 'target': 'self'}, {'set_phase_after': 31000, 'phase': nxt[1]}])
    after = lambda pid: ph(  # noqa: E731
        pid, 0.0, 'The fight resumes after the shrine phase, chimes back; its Echo is the reference rotation (' + W + ')', 'reference',
        [OPEN, {'despawn': 'chimes'}, chimes])
    fight = ['1', 'p2', 'p3', 'p4']
    rest = ['r1', 'r2', 'r3']
    return script(
        'Spell4 "Shallaos - ..." rows (derived); the phases (75/50/25 retreats, a final phase of everything) and Echo, chimes and Resonance are ' + W
        + ' and ' + RL + ' (reference); cadence and the enrage are guesses; health comes from the creature formula (final build)',
        {
            'tuning': tuning(1400000),
            'leash_range': 110.0,
            'auto_attack': [42008],
            'interrupt_armor': 3,
            'on_aggro': [chimes, sig_map('boss_engaged', 'shallaos')],
            'on_reset': [sig_map('boss_reset', 'shallaos'), {'despawn': 'chimes'}, {'despawn': 'reverb'}],
            'on_death': [sig_map('boss_down', 'shallaos'), {'despawn': 'chimes'}, {'despawn': 'reverb'}],
            'phases': [
                ph('1', 100, 'Phase 1: cleave and Echo with roaming Torine Chimes (' + W + ')', 'reference'),
                interlude('r1', (75, 'p2')), after('p2'),
                interlude('r2', (50, 'p3')), after('p3'),
                interlude('r3', (25, 'p4')), after('p4'),
            ],
            'abilities': [
                ab('Echo', 42027, 12000, nv(32000, 28000), nv('target', 'random_player'), phases=['1', 'p2', 'p3'], jitter=2000,
                   extra='three 20 m cones moving outward, Disorient 6 s; she targets the player with the most Resonance at launch (' + RL + ' removed the Acoustic Beacon: threat on normal)'),
                ab('Echo', 42027, 12000, 18000, 'random_player', phases=['p4'], jitter=2000,
                   extra='the final phase combines everything, so Echo comes faster (' + W + ')'),
                ab('Sonic Barrier', 42343, 2000, None, 'self', phases=rest, extra='circle of 18 m, 3 s cast, knockback; she is immune at the shrine'),
                ab('Reverberation', None, 7000, 7000, 'self', phases=rest, burst={'count': 3, 'every_ms': 7000},
                   actions=[reverb('reverb')],
                   extra='the shrines send cone waves (Spell4 42042, 28 m x 60 degrees, 15 s) cast by the Reverberation units (40434, script ReverberationUnit); the positions are unassigned anchors WL32398..32410 (guess)'),
                ab('Reverberation', None, 20000, 24000, 'self', phases=['p4'], actions=[reverb('reverb')],
                   extra='in the final phase the shrines keep sending waves'),
                ab('Echo', 42027, 25000, None, 'random_player', phases=rest, actions=[sig_self('finale')],
                   extra='every retreat ends with an Echo that, if not interrupted, stuns the group and detonates every chime with Dissonant Chord 42095 (script Shallaos: finale)'),
            ],
            'enrage': enrage(),
            'enrage_basis': ENRAGE_BASIS,
        }, module='SanctuaryOfTheSwordmaiden.Shallaos')


# --------------------------------------------------------------------------------------
# Ondu Lifeweaver (objective 480)
# --------------------------------------------------------------------------------------

def ondu():
    totems = [nv(None, {'spawn': tid, 'at': [ONDU_PEDESTALS[i]], 'tag': 'totems', 'faction': HOSTILE, 'level': LEVEL})
              for i, tid in enumerate((56813, 56814, 56815))]
    root = lambda pid, below, nxt: ph(  # noqa: E731
        pid, below, 'Blight Totem: he retreats and channels Creeping Blight (43371, 25 s), the group is rooted but one player (' + W + ', reference); the 28 s is the cast plus a little (derived)',
        'reference', [INVULNERABLE, {'cast': 43371, 'target': 'self'}, sig_self('root'), {'set_phase_after': 28000, 'phase': nxt}])
    after = lambda pid: ph(  # noqa: E731
        pid, 0.0, 'The fight resumes; the roots are lifted', 'reference', [OPEN, {'signal': 'self', 'name': 'unroot', 'data': {}}])
    fight = ['1', 'p2', 'p3']
    return script(
        'Spell4 "e480 - Ondu - ..." rows (derived); the Blight Totem phase, the Radiating player, Plague Smash/Splatter and the veteran totems are ' + W
        + ' and ' + RL + ' (reference); cadence and bomb behaviour are guesses; health comes from the creature formula (final build)',
        {
            'tuning': tuning(1400000),
            'leash_range': 90.0,
            'auto_attack': [34235, 34236],
            'interrupt_armor': 2,
            'on_aggro': [sig_map('boss_engaged', 'ondu')] + totems,
            'on_reset': [sig_map('boss_reset', 'ondu'), {'despawn': 'totems'}, {'despawn': 'bombs'}, {'despawn': 'adds'}],
            'on_death': [sig_map('boss_down', 'ondu'), {'despawn': 'totems'}, {'despawn': 'bombs'}],
            'phases': [
                ph('1', 100, 'Phase 1: Plague Smash and Plague Splatter (' + W + ')', 'reference'),
                root('r1', 66, 'p2'), after('p2'),
                root('r2', 33, 'p3'), after('p3'),
            ],
            'abilities': [
                ab('Plague Smash', nv(42420, 63384), 9000, 24000, 'target', phases=fight, jitter=2000,
                   extra='a line 6 m x 60 m ("3 lines in front" on veteran: 63384), knockdown'),
                ab('Plague Splatter', nv(42424, 63324), 15000, 30000, 'random_player', phases=fight, jitter=3000,
                   hazard={'creature': HAZARD, 'linger_ms': 3300, 'level': LEVEL, 'faction': HOSTILE},
                   extra='a clover of five 5 m circles (Blighted Ground) placed by a hazard creature on a player, because the telegraph is placed where the caster stands; leaves the 10 s field 43316. Challenge 2385 is lost when the first pulse hits'),
                ab('Life Weave', 42828, 20000, 40000, 'self', phases=fight, difficulty=V, jitter=3000,
                   extra='the heal totem (56813): a 5 s cast heal that the group interrupts (script OnduTotem cancels it when the totem dies)'),
                ab('Blight Fury', 42827, 32000, 48000, 'self', phases=fight, difficulty=V, jitter=3000,
                   extra='the enrage totem (56815): +damage and -30% speed for 10 s, so the tank kites'),
                ab("Vitara's Resilience", 42829, 26000, 44000, 'self', phases=fight, difficulty=V, jitter=3000,
                   extra='the shield totem (56814): infinite interrupt armor for 10 s while he spams Blighted Ground'),
            ],
            'enrage': enrage(),
            'enrage_basis': ENRAGE_BASIS,
        }, module='SanctuaryOfTheSwordmaiden.Ondu')


# --------------------------------------------------------------------------------------
# Moldwood Overlord Skash (objective 483)
# --------------------------------------------------------------------------------------

def skash():
    swarm = [spawn(nv(40393, 40396), 4, 9.0, tag='swarm', attack=True)]
    eggs = [spawn(nv(40436, 70950), 3, 12.0, tag='eggs')]
    return script(
        'Spell4 "e483 - Skash - ..." rows (derived); the rotation Wrath, Heartseeker, Swarm, Siphon is ' + W + ' (reference); the veteran Revolver is a guess; cadence is a guess; health comes from the creature formula (final build)',
        {
            'tuning': tuning(1400000),
            'leash_range': 110.0,
            'auto_attack': [42063, 42064],
            'interrupt_armor': 2,
            'on_aggro': [sig_map('boss_engaged', 'skash')],
            'on_reset': [sig_map('boss_reset', 'skash'), {'despawn': 'swarm'}, {'despawn': 'eggs'}, {'despawn': 'gazes'}],
            'on_death': [sig_map('boss_down', 'skash'), {'despawn': 'swarm'}, {'despawn': 'eggs'}, {'despawn': 'gazes'}],
            'phases': [
                ph(1, 100, 'One phase: the rotation repeats (' + W + ')', 'reference'),
                ph(2, 30, 'Veteran: the Corrupting Revolver joins the rotation below 30% (Spell4 63472 is veteran only, "likely the inward spiral": guess)', 'guess', difficulty=V),
            ],
            'abilities': [
                ab('Tentacle Wrath', 42070, 8000, 80000, 'self', jitter=1500,
                   extra='33 squares of 15 m with gaps, forced move; infinite interrupt armor after ' + RL + ' (not modelled: the generic runner has one armor value)'),
                ab('Corruption Heartseeker', 45010, 22000, 80000, 'self', jitter=1500,
                   extra='a 16 s cast: rings (42149, 5 m) on every player and circles (42151) travelling from him. Challenge 2386 is lost when one hits'),
                ab('Summon the Swarm', 42060, 42000, 80000, 'self', jitter=1500, actions=swarm,
                   extra='a 4.5 s cast and 18 s channel; four Moldwood Swarmlings (40393/40396) come (the count is a guess)'),
                ab('Corruption Siphon', 42068, 62000, 80000, 'self', jitter=1500, actions=eggs,
                   extra='eggs (Moldwood Growth 40436/70950) drain players; an egg not killed or interrupted in 12 s hatches into a Gaze of the Moldwood that casts Death Gaze (scripts MoldwoodGrowth and Gaze)'),
                ab('Corrupting Revolver', 63472, 14000, 40000, 'self', phases=[2], difficulty=V, jitter=2000,
                   extra='two 150 m, 180 degree cones on a 5 s channel (veteran only)'),
            ],
            'enrage': enrage(),
            'enrage_basis': ENRAGE_BASIS,
        })


# --------------------------------------------------------------------------------------
# Rayna Darkspeaker (objective 486)
# --------------------------------------------------------------------------------------

def rayna():
    def wave(pid, below, big, walls, nxt, vet=False):
        """A Molten Wave: she is gone (immune), casts the wave (geysers knock everyone to about 10% health), then the fire walls sweep."""
        return ph(pid, below,
                  'Molten Wave (Spell4 %d, 32 s cast): geysers take everyone to about 10%% health, unavoidable; at about 900k and 520k health (%s); the thresholds are our percentages of a guessed health pool' % (big, W),
                  'reference', [INVULNERABLE, {'cast': big, 'target': 'self'}, {'set_phase_after': 33000, 'phase': nxt}],
                  difficulty=V if vet else None)

    def walls(pid, spells, nxt, vet=False):
        casts = []
        for i, s in enumerate(spells):
            casts.append(ab('Molten Wave', s, 3000 + i * 22000, None, 'self', phases=[pid], difficulty=V if vet else None,
                            extra='fire walls sweep from the back wall to the entrance with one safe gap each (variant %d of the Molten Wave channels, 20 s); Rayna is immune' % (i + 1)))
        return casts

    def wall_phase(pid, n, nxt, vet=False):
        return ph(pid, 0.0, 'The fire walls (' + W + '): the mover creature 40769 is modelled by the boss channeling the wall variants one after the other; the geysers of the wave land as it starts',
                  'reference', [sig_self('geysers'), {'set_phase_after': 22000 * n + 3000, 'phase': nxt}], difficulty=V if vet else None)

    lava_pool = lambda: {'creature': 40943, 'linger_ms': 20000, 'level': LEVEL, 'faction': ZEALOT}  # noqa: E731
    fight = ['1', 'p2', 'p3', 'p4']
    abilities = [
        ab('Flame Leash', 42087, 8000, 40000, 'random_player', phases=fight, jitter=3000,
           extra='a breakable tether for 10 s (42091: 5 m circle damage)'),
        ab('Raging Lava', 42059, 12000, 26000, 'random_other', phases=fight, jitter=2000,
           extra='a 2.5 m x 30 m line and a 35 m cone at the leashed player'),
        ab('Smoldering', 42323, 16000, 30000, 'random_player', phases=fight, jitter=3000,
           hazard=lava_pool(), difficulty=N,
           extra='lava pools under one player on normal (Lava Pool Invis Unit 40943, circle 5 m, 20 s)'),
        ab('Smoldering', 42323, 16000, 30000, 'random_player', phases=fight, jitter=3000,
           hazard=lava_pool(), burst={'count': 3, 'every_ms': 900}, difficulty=V,
           extra='lava pools under three players on veteran'),
    ]
    abilities += walls('w1', [54407, 54401, 54402], 'p2')
    abilities += walls('w2', [54403, 54404, 54401], 'p3')
    abilities += walls('w3', [54402, 54403, 54404, 54401], 'p4', vet=True)
    return script(
        'Spell4 "e486 - Rayna - ..." rows (derived); P1 pools/leash/lava, the two Molten Waves, the immune wall phases and the veteran four-sided finale are ' + W
        + ' (reference); cadence and the safe-spot markers (80442..80446, not modelled) are guesses; health comes from the creature formula (final build)',
        {
            'tuning': tuning(1400000),
            'leash_range': 100.0,
            'auto_attack': [42051],
            'interrupt_armor': 2,
            'on_aggro': [sig_map('boss_engaged', 'rayna')],
            'on_reset': [sig_map('boss_reset', 'rayna')],
            'on_death': [sig_map('boss_down', 'rayna')],
            'phases': [
                ph('1', 100, 'Phase 1: lava pools, Flame Leash and Raging Lava (' + W + ')', 'reference'),
                wave('m1', 64, 42184, None, 'w1'),
                wall_phase('w1', 3, 'p2'),
                ph('p2', 0.0, 'The fight resumes after the first wave', 'reference', [OPEN]),
                wave('m2', 37, 42236, None, 'w2'),
                wall_phase('w2', 3, 'p3'),
                ph('p3', 0.0, 'The fight resumes after the second wave', 'reference', [OPEN]),
                wave('m3', 30, 42236, None, 'w3', vet=True),
                wall_phase('w3', 4, 'p4', vet=True),
                ph('p4', 0.0, 'Veteran: the last stretch after the four-sided walls', 'reference', [OPEN], difficulty=V),
            ],
            'abilities': abilities,
            'enrage': enrage(),
            'enrage_basis': ENRAGE_BASIS,
        }, module='SanctuaryOfTheSwordmaiden.Rayna')


# --------------------------------------------------------------------------------------
# Spiritmother Selene the Corrupted (objective 492)
# --------------------------------------------------------------------------------------

def selene():
    effigy_points = {'spawn': nv(41238, 56936), 'at': nv(SELENE_EFFIGIES[:2], SELENE_EFFIGIES[:3]), 'tag': 'effigies', 'attack': True,
                     'faction': ZEALOT, 'level': LEVEL, 'experience': nv(4, 6)}
    meld = lambda pid, below, nxt: ph(  # noqa: E731
        pid, below, 'Shadow Meld (42791): she is immune and the room goes dark, the light zones (Luminous Sanctuary 56010, 6 m) fade and move, Shadow Whip grips (' + W + ')',
        'reference', [INVULNERABLE, {'cast': 42791, 'target': 'self'}, sig_self('dark', on=True), {'set_phase_after': 30000, 'phase': nxt}])
    adds = lambda pid, nxt: ph(  # noqa: E731
        pid, 0.0, 'Darkness Effigies spawn, cast "Lights Out!" and teleport: interrupt and kill them; the Ripple cannot be interrupted (' + W + ')',
        'reference', [OPEN, {'interrupt_armor': -1}, effigy_points, sig_map('lights_out', 'selene'), sig_self('dark', on=True),
                      {'set_phase_after': 28000, 'phase': nxt}])
    return script(
        'Spell4 "e492 - Selene - ..." rows (derived); the five phases (Ripple; Shadow Meld with light zones; Effigies; Shade Prison; Blackout) are ' + W
        + ' and ' + RL + ' (reference); thresholds, cadence and interrupt armor are guesses; health comes from the creature formula (final build)',
        {
            'tuning': tuning(1600000),
            'leash_range': 100.0,
            'auto_attack': [42378, 42379],
            'interrupt_armor': nv(2, 3),
            'moo_spell': 42494,
            'on_aggro': [sig_map('boss_engaged', 'selene')],
            'on_reset': [sig_map('boss_reset', 'selene'), {'despawn': 'effigies'}, {'despawn': 'lights'}, {'despawn': 'shades'}, sig_self('dark', on=False)],
            'on_death': [sig_map('boss_down', 'selene'), {'despawn': 'effigies'}, {'despawn': 'lights'}, {'despawn': 'shades'}, sig_self('dark', on=False)],
            'phases': [
                ph('1', 100, 'Phase 1: Nightmare Ripple and her blades (' + W + ')', 'reference'),
                meld('m1', 80, 'e1'), adds('e1', 'f4'),
                ph('f4', 55, 'Phase 4: phase 1 plus Shade Prison (the tether and five area attacks); the 55% is a guess (' + W + ')', 'reference',
                   [OPEN, {'interrupt_armor': nv(2, 3)}, sig_map('lights_out_end', 'selene'), sig_self('dark', on=False)]),
                meld('m2', 40, 'e2'), adds('e2', 'b5'),
                ph('b5', 20, 'Phase 5: Blackout darkens the whole room but one light zone; Ripple and Shade Prison go on (' + W + ')', 'reference',
                   [OPEN, {'interrupt_armor': nv(2, 3)}, sig_map('lights_out_end', 'selene'), sig_self('dark', on=True)]),
            ],
            'abilities': [
                ab('Nightmare Ripple', 42534, 8000, nv(26000, 20000), 'target', phases=['1', 'f4', 'b5'], jitter=2000,
                   extra='a 22 m cone and a 45 m strip, 2 s cast, interruptible; ' + RL + ' made the normal Ripple 25% slower (cadence 26 s vs 20 s)'),
                ab('Hack and Slash', 42472, 14000, 28000, 'target', phases=['1', 'f4', 'b5'], jitter=2000, provenance='guess',
                   extra='her blade kit (the guides name only the Ripple): cone 8 m and a strip, 2.5 s cast and 3.3 s channel'),
                ab('Whirlwind', 42478, 30000, 60000, 'self', phases=['1', 'f4'], jitter=3000, provenance='guess',
                   extra='four rectangles of 8 m x 5 m and one of 8 m x 20 m, 5 s cast, heavy damage; Moment of Opportunity 42494 follows an interrupt'),
                ab('Shadow Whip', 63614, 8000, 14000, 'random_player', phases=['m1', 'm2'], jitter=2000,
                   extra='a 3 m x 50 m line that pulls the player (2 s cast)'),
                ab('Nightmare Ripple', 42786, 6000, 16000, 'target', phases=['e1', 'e2'], jitter=1500,
                   extra='the adds-phase Ripple: 3.5 s cast, uninterruptible here (infinite armor in this phase)'),
                ab('Shade Prison', 42290, 10000, 24000, 'random_player', phases=['f4', 'b5'], jitter=3000,
                   extra='a tether for 8.5 s with damage (2 s cast)'),
                ab('Engulfing Shadows', 42530, 18000, 34000, 'random_player', phases=['f4'],
                   hazard={'creature': HAZARD, 'linger_ms': 3200, 'level': LEVEL, 'faction': ZEALOT}, jitter=3000, provenance='guess',
                   extra='circle 7.5 m, 2.7 s cast, knockdown: our use of an unassigned Selene spell'),
                ab('Blackout', 42540, 4000, 36000, 'self', phases=['b5'], jitter=2000,
                   extra='a ring from 8 m to 160 m around her, 9 s cast: the whole room is hit except next to her (stands in for the one safe light zone)'),
            ],
            'enrage': enrage(),
            'enrage_basis': ENRAGE_BASIS,
        }, module='SanctuaryOfTheSwordmaiden.Selene')


# --------------------------------------------------------------------------------------
# Minibosses (optional objectives)
# --------------------------------------------------------------------------------------

def mini(mid, name, ids, vet_health, abilities, armor, note, phases=None, auto=True, extra=None, oid=None):
    enc = {
        'tuning': tuning(vet_health),
        'leash_range': 60.0,
        'auto_attack': auto,
        'interrupt_armor': armor,
        'on_aggro': [sig_map('boss_engaged', mid)],
        'on_reset': [sig_map('boss_reset', mid)],
        'on_death': [sig_map('boss_down', mid)],
        'phases': phases or [ph(1, 100, 'one phase', 'derived')],
        'abilities': abilities,
    }
    if extra:
        enc.update(extra)
    return {'id': mid, 'name': name, 'role': 'miniboss', 'creature_id': ids, 'objective_id': oid, 'provenance': 'derived',
            'basis': 'Creature2 %s (derived); kit from the Spell4 rows named for it; ' % json.dumps(ids) + note,
            'script': script('Spell4 "Miniboss - ..." rows (derived); the kit is ' + W + ' (reference); cadence is a guess; health comes from the creature formula (final build)', enc)}


def minibosses():
    out = []
    out.append(mini('torian', 'Corrupted Edgesmith Torian', nv(28985, 28986), 700000, [
        ab('Laceration', 55054, 6000, 16000, 'target', extra='a frontal bleed, cone 10 m x 225 degrees (Bleeding 63761)'),
        ab('Sundering Surge', nv(42986, 63680), 11000, 24000, 'random_player', extra='a line 3 m x 15 m, knockdown, sunders armor'),
        ab('Crippling Slash', nv(43085, 63679), 17000, 32000, 'random_player', extra='five dashes that snare and subdue'),
        ab('Blade Dance', 63649, 24000, 40000, 'self', extra='blades fly outward from the centre (Edgesmith Blades: 25 s channel); the individual blade auras are not modelled'),
    ], 4, 'Torian: objective 493 (' + W + ')', oid=493))
    out.append(mini('khalee', 'Corrupted Lifecaller Khalee', nv(28992, 28993), 600000, [
        ab('Tainted Radiance', 63588, 6000, 20000, 'self', extra='a 30 m blind (the "asterisk"); uninterruptible on normal after ' + RL + ' (not modelled)'),
        ab('Well of Life', 63585, 12000, 30000, 'random_player', extra='a 10 m circle that drains life and heals her, 2.5 s cast: interrupt'),
        ab('Deathbinding Bolt', 53527, 3000, 7000, 'target', extra='her filler bolt'),
    ], 2, 'Khalee: objective 494 (' + W + ')', oid=494, phases=[
        ph(1, 100, 'Phase 1', 'reference'),
        ph(2, 66, 'At 66% and 33% she summons a Void Elemental (Immoral Collusion 43251: ' + W + ')', 'reference',
           [{'cast': 43251, 'target': 'self'}, spawn(nv(43372, 57067), 1, 6.0, tag='elementals', attack=True, experience=2)]),
        ph(3, 33, 'At 33% a second Void Elemental', 'reference',
           [{'cast': 43251, 'target': 'self'}, spawn(nv(43372, 57067), 1, 6.0, tag='elementals', attack=True, experience=2)]),
    ], extra={'on_reset': [sig_map('boss_reset', 'khalee'), {'despawn': 'elementals'}], 'on_death': [sig_map('boss_down', 'khalee'), {'despawn': 'elementals'}]}))
    out.append(mini('dareia', 'Corrupted Deathbringer Dareia', nv(28995, 28996), 600000, [
        ab('Wicked Slash', 43226, 6000, 14000, 'target', extra='her Encore: a 120 degree cone and a 45 degree cone, 8 m'),
        ab('Whirlwind', 43341, 12000, 26000, 'self', extra='circles of 7 m, a 5.9 s channel; MoO 54210'),
        ab("Warrior's Charge", 43365, 18000, 32000, 'random_player', extra='a leap with a 3 m telegraph and a 7 m landing; leaves a Corruption Pool'),
    ], 2, 'Dareia: objective 500; her client text calls the normal creature "Koroll" (' + W + ')', oid=500, auto=[80195, 80196]))
    out.append(mini('moldjaw', 'Hammerfist Moldjaw', nv(41219, 41220), 650000, [
        ab('Mighty Leap', 43423, 6000, 30000, 'random_player', burst={'count': 3, 'every_ms': 5500}, extra='three leaps (4.5 s cast each, 8 m landing, knockdown)'),
        ab('Mesmerize', 43430, 20000, 36000, 'self', extra='a 30 m circle, 3 s cast, stun 5 s: interrupt'),
        ab('Foul Scourge', 43440, 12000, 22000, 'target', extra='five 3 m circles in a row (1 s casts)'),
    ], 2, 'Moldjaw: objective 1366 (' + W + '); his Moment of Opportunity is Splorged! (54408: Vulnerability 10 s, "Strain Mauler MoO - 8s", derived)', oid=1366, extra={'moo_spell': 54408}))
    out.append(mini('guardian', 'Lifeweaver Guardian', nv(28774, 28775), 650000, [
        ab('Taste of Death', 43488, 8000, 18000, 'self', extra='a drain circle (r 35 m telegraph), 8 s channel; "every 15-20 s" (' + W + ')'),
        ab("Nature's Fury", 43489, 14000, 26000, 'random_player', extra='a 10 m circle that leaves a Bramble Trap (43822: Encage 7 s)'),
        ab('Withering Shout', 43484, 22000, 34000, 'self', extra='a 35 m shout: snare 20 s, -50% speed'),
    ], 2, 'Lifeweaver Guardian: objective 629 (' + W + ')', oid=629, auto=[43486, 43487]))
    out.append(mini('demon', 'Flame-Crazed Demon', nv(29254, 29255), 650000, [
        ab('Burning Rage', 43490, 6000, 18000, 'random_player', extra='a 5.5 s channel of 3 m circles; each hit exposes flesh (63483)'),
        ab('Eruption', 43493, 13000, 30000, 'self', extra='a 25 m burst (veteran: a donut 63492 from 25 m to 60 m)'),
        ab('Consuming Flames', 63486, 20000, 28000, 'target', extra='the tank damage over time'),
        ab('Conjure Flames', 43494, 26000, 50000, 'self', extra='summons fire; the summoned unit (c32199) is not spawned: unknown role'),
    ], -1, 'Flame-Crazed Demon: objective 504, infinite interrupt armor (' + W + ')', oid=504, auto=[70253, 70254]))
    out.append(mini('ravager', 'Elder Moldwood Ravager', nv(29198, 29199), 916000, [
        ab('Strain Overgrowth', nv(43088, 63426), 7000, 20000, 'random_player', extra='a 2-4 m circle on a player: stun 4 s, a 30 s field on veteran'),
        ab('Ravage', nv(43087, 63421), 13000, 26000, 'self', extra='six 5 m circles in a chain, 3 s channel, knockdown'),
        ab('Call of Darkness', 43310, 24000, 50000, 'self', actions=[spawn(nv(43493, 57007), 3, 7.0, tag='peeps', attack=True)],
           extra='a 7 s cast that calls Blighted Moldwood Peeps'),
    ], 2, 'Elder Moldwood Ravager: objective 639; 916k health on veteran in Drop 5 (' + JH + '), 1,043,204 in the final build', oid=639, auto=[43327, 43328]))
    for m in out:
        m['script']['encounter']['tuning'] = tuning({'torian': 700000, 'khalee': 600000, 'dareia': 600000, 'moldjaw': 650000,
                                                      'guardian': 650000, 'demon': 650000, 'ravager': 916000}[m['id']])
    return out


# --------------------------------------------------------------------------------------
# Trash
# --------------------------------------------------------------------------------------

HOLDOUT = {  # base (normal, veteran) -> the Spiritual Revival copy (normal, veteran): "Holdout - ... - No XP"
    'deathbringer': (72983, 72995), 'priestess': (72984, 72997), 'swordmaiden': (72985, 72998), 'crawler': (72986, 72996),
    'tactician': (72987, 72993), 'mauler': (72988, 72999), 'defender': (72989, 73000), 'slasher': (72990, 72994),
    'corruptor': (72992, 73001),
}


def trash(tid, name, ids, spells, armor=None, note=None, auto=True, stationary=False, module=None, role='trash'):
    abilities = []
    for s in spells:
        nm, spell, first, every, target = s[:5]
        extra = s[5] if len(s) > 5 else {}
        abilities.append(ab(nm, spell, first, every, target, jitter=1500,
                            basis='Spell4 %s "%s": cast, telegraph and effects are the spell\'s own (derived); that this creature uses it is %s; first cast, repeat and target are guesses.'
                                  % (spell if not isinstance(spell, dict) else '/'.join(str(x) for x in spell.values()), nm,
                                     'from the guides (' + W + ', ' + RL + ', reference)'), **extra))
    enc = {'leash_range': 45.0, 'auto_attack': auto, 'events': False, 'abilities': abilities,
           'tuning': {'normal': {'damage_scale': DAMAGE_SCALE_NORMAL}},
           'phases': [ph(1, 100, 'one phase: trash has no thresholds', 'derived')]}
    if stationary:
        enc['stationary'] = True
    if armor is not None:
        enc['interrupt_armor'] = armor
    return {'id': tid, 'name': name, 'role': role, 'creature_id': ids, 'provenance': 'derived',
            'basis': note or ('Creature2 %s (derived); kit from the Spell4 "Trash - ..." rows named for it, assigned by %s and %s (reference)' % (json.dumps(ids), W, RL)),
            'script': script('Spell4 "Trash - ..." rows (derived); which mob uses which is ' + W + ' (reference); the cadence is a guess', enc, module)}


def trash_kits():
    t = []
    add = t.append
    add(trash('zealous-battlemaiden', 'Zealous Battlemaiden', nv(28580, 28585), [('Sonic Slash', nv(42929, 42944), 6000, 16000, 'target')], armor=2,
              note='Creature2 28580/28585; Sonic Slash (veteran: the tier 2 Supersonic Slash 42944, a guess) (' + W + ')'))
    add(trash('zealous-clawsister', 'Zealous Clawsister', nv(28612, 28613), [('Sundering Surge', nv(42986, 63680), 7000, 18000, 'random_player')], armor=nv(1, 2)))
    add(trash('silent-predator', 'Silent Predator', nv(28660, 28661), [('Pounce', 42999, 4000, 12000, 'random_player')]))
    add(trash('zealous-lifesinger', 'Zealous Lifesinger', nv(28646, 28647), [("Vitara's Will", 42950, 6000, 22000, 'self')], armor=2))
    swordmaiden = trash('swordmaiden', 'Corrupted Veteran Swordmaiden', nv(29266, 29267),
                        [('Wicked Slash', 43200, 5000, 14000, 'target'), ('Whirlwind', 43341, 11000, 26000, 'self')], armor=2)
    add(swordmaiden)
    add(trash('deathbringer', 'Corrupted Deathbringer', nv(29303, 29304),
              [('Wicked Slash', 43200, 6000, 16000, 'target'), ("Warrior's Charge", 43365, 12000, 24000, 'random_player')],
              note='Creature2 29303/29304; no guide names its kit: the Torine sister two-handed sword spells (guess)'))
    add(trash('elder-priestess', 'Corrupted Elder Priestess', nv(29222, 29223),
              [('Well of Life', 43244, 8000, 26000, 'self'), ('Tainted Radiance', 43236, 5000, 16000, 'self')], armor=2))
    add(trash('mauler', 'Moldwood Mauler', nv(29310, 29311), [('Mighty Leap', 43423, 6000, 20000, 'random_player')], armor=2))
    add(trash('hive-defender', 'Corrupted Deathsting Hive Defender', nv(29251, 29252), [('Honey Snare', 43672, 6000, 20000, 'self')], armor=2))
    add(trash('swarmer', 'Corrupted Deathsting Swarmer', nv(29248, 29249), [('Death Sting', 43675, 5000, 16000, 'target')]))
    add(trash('soulbinder', 'Lifeweaver Soulbinder', nv(28795, 28796), [('Invocation', 43456, 8000, 30000, 'self')], armor=2))
    add(trash('initiate', 'Lifeweaver Initiate', nv(28665, 28666), [("Titan's Fist", 43467, 5000, 14000, 'target')]))
    add(trash('warcaller', 'Lifeweaver Warcaller', nv(28780, 28781),
              [('Hack and Slash', 43482, 6000, 18000, 'target'), ('Debilitating Blast', 43480, 12000, 24000, 'random_player')],
              note='Creature2 28780/28781; the Pell one-handed sword kit (guess that the Warcaller carries it)'))
    add(trash('terrorantula', 'Corrupted Terrorantula', nv(28801, 28829),
              [('Toxic Web', 43845, 5000, 14000, 'random_player'),
               ('Burst', 43618, 10000, 26000, 'self', {'actions': [spawn(nv(43946, 43946), 3, 4.0, tag='spiderlings', attack=True)]})], armor=2))
    add(trash('spiderling', 'Corrupted Spiderling', {'normal': 43946}, [], note='Creature2 43946 "Corrupted Spiderling - Summoned"; autos only'))
    add(trash('corruptor', 'Moldwood Corruptor', nv(30208, 30209),
              [('Vile Spew', 43040, 6000, 16000, 'self'), ('Vile Tongue Lashing', 43042, 12000, 28000, 'random_player')], armor=1))
    add(trash('crawler', 'Blighted Moldwood Crawler', nv(41203, 41204),
              [('Caustic Barrage', 43067, 5000, 18000, 'random_player'), ('Deranged Paroxysm', 43066, 11000, 22000, 'target')]))
    add(trash('tactician', 'Moldwood Skurge Tactician', nv(28878, 28892), [('Reinforce', 43078, 8000, 26000, 'self')], armor=2))
    add(trash('slasher', 'Moldwood Skurge Slasher', nv(28929, 28930),
              [('Sundering Surge', nv(42986, 63680), 6000, 16000, 'random_player'), ('Crippling Slash', nv(43085, 63679), 12000, 26000, 'random_player')], armor=2))
    add(trash('corrupted-predator', 'Corrupted Predator', nv(41214, 41215), [('Pounce', 42999, 4000, 12000, 'random_player')]))
    add(trash('gorger', 'Moldwood Gorger', nv(43138, 43139), [], note='Creature2 43138/43139; the Gorgers have no kit: they are destroyed with Soul Spores (objective 497)'))
    add(trash('peep', 'Moldwood Peep', nv(29804, 29805), [], note='Creature2 29804/29805; autos only'))
    add(trash('blighted-peep', 'Blighted Moldwood Peep', nv(43493, 57007), [], note='Creature2 43493/57007, summoned by the Ravager; autos only'))
    add(trash('swarmling', 'Moldwood Swarmling', nv(40393, 40396), [], note='Creature2 40393/40396, Skash\'s Summon the Swarm; autos only'))
    add(trash('void-elemental', 'Void Elemental', nv(43372, 57067),
              [('Desecrating Eruptions', nv(81652, 43255), 5000, 12000, 'random_player'), ('Void Blast', 63569, 2000, 5000, 'target')],
              note='Creature2 43372/57067, summoned by Khalee (Immoral Collusion)'))
    add(trash('gaze', 'Gaze of the Moldwood', nv(40402, 40404), [('Death Gaze', nv(42056, 63466), 3000, 9000, 'random_player')], stationary=True,
              note='Creature2 40402/40404, hatched from Skash\'s eggs: Death Gaze, a 20 m cone with a 2 s (veteran 5 s) cast'))
    add(trash('effigy', 'Darkness Effigy', nv(41238, 56936), [('Lights Out!', 42675, 3000, 8000, 'self')], armor=1, module='SanctuaryOfTheSwordmaiden.Effigy',
              note='Creature2 41238/56936 "Lightswitch Effigy": casts Lights Out! fast and teleports (' + W + '); killing or interrupting one answers challenge 2387'))
    add(trash('chime', 'Chime', nv(40382, 71125), [], auto=False, module='SanctuaryOfTheSwordmaiden.Chime', note='Creature2 40382/71125 Shallaos\' chimes (script Chime)'))
    # the Spiritual Revival copies (No XP): same kits
    by_id = {x['id']: x for x in t}
    for base, (hn, hv) in HOLDOUT.items():
        src = {'deathbringer': 'deathbringer', 'priestess': 'elder-priestess', 'swordmaiden': 'swordmaiden', 'crawler': 'crawler',
               'tactician': 'tactician', 'mauler': 'mauler', 'defender': 'hive-defender', 'slasher': 'slasher', 'corruptor': 'corruptor'}[base]
        c = json.loads(json.dumps(by_id[src]))
        c['id'] = 'holdout-' + base
        c['name'] = by_id[src]['name'] + ' (Spiritual Revival)'
        c['creature_id'] = nv(hn, hv)
        c['basis'] = 'Creature2 %d/%d "Holdout - ... - No XP" (derived): the Spiritual Revival wave copy of %s; same kit (guess: the table has no kit of its own)' % (hn, hv, by_id[src]['name'])
        t.append(c)
    return t


# --------------------------------------------------------------------------------------
# Spawns
# --------------------------------------------------------------------------------------

FACTION = {}


def faction_of(creature_id):
    if creature_id in FACTION:
        return FACTION[creature_id]
    return None


for _id in (28580, 28585, 28612, 28613, 28646, 28647, 28660, 28661, 28599, 28600, 28733, 28732, 28735, 28736, 40382, 71125, 41238, 56936, 40434, 40943):
    FACTION[_id] = ZEALOT
for _id in (28459, 28638, 28643, 28644, 28652, 43171, 43173, 70947, 29562, 41148, 52411, 52412, 52539, 42801, 42803, 42804, 71112, 71113, 71114, 52341):
    FACTION[_id] = 219
FACTION[29562] = 963


def sp(sid, creature, name, pos, yaw, basis, provenance='guess', **extra):
    s = {'id': sid, 'creature_id': creature, 'name': name, 'position': pos, 'yaw': yaw, 'provenance': provenance, 'basis': basis}
    s.update(extra)
    return s


# (kind, creature, name, centre, radius, start angle, count, objective note)
PACKS = [
    # Lifeweaver Terrace (496 tech clusters, 501 Pell, 630 terrorantulas)
    ('pell-bind', nv(28795, 28796), 'Lifeweaver Soulbinder', TERRACE, 60.0, 0.0, 1, 501),
    ('pell-init', nv(28665, 28666), 'Lifeweaver Initiate', TERRACE, 66.0, 40.0, 2, 501),
    ('pell-war', nv(28780, 28781), 'Lifeweaver Warcaller', TERRACE, 90.0, 120.0, 2, 501),
    ('spider', nv(28801, 28829), 'Corrupted Terrorantula', TERRACE, 110.0, 200.0, 6, 630),
    # Moldwood Corruption (502 Skurge and Crawlers, 641 Corruptors, 497 Gorgers)
    ('skurge-tac', nv(28878, 28892), 'Moldwood Skurge Tactician', MOLDWOOD, 50.0, 0.0, 2, 502),
    ('skurge-sla', nv(28929, 28930), 'Moldwood Skurge Slasher', MOLDWOOD, 62.0, 90.0, 2, 502),
    ('crawler', nv(41203, 41204), 'Blighted Moldwood Crawler', MOLDWOOD, 75.0, 180.0, 4, 502),
    ('corruptor', nv(30208, 30209), 'Moldwood Corruptor', MOLDWOOD, 100.0, 30.0, 2, 641),
    ('gorger', nv(43138, 43139), 'Moldwood Gorger', GORGERS, 40.0, 0.0, 4, 497),
    ('peep', nv(29804, 29805), 'Moldwood Peep', MOLDWOOD, 120.0, 60.0, 4, None),
    # Temple of the Life-Speaker (503 swarms)
    ('defender', nv(29251, 29252), 'Corrupted Deathsting Hive Defender', TEMPLE, 70.0, 0.0, 2, 503),
    ('swarmer', nv(29248, 29249), 'Corrupted Deathsting Swarmer', TEMPLE, 82.0, 45.0, 5, 503),
    ('cpred', nv(41214, 41215), 'Corrupted Predator', TEMPLE, 100.0, 200.0, 3, None),
    # The hub around the Inner Sanctum (505 free the spirits; 627 maulers)
    ('swordmaiden', nv(29266, 29267), 'Corrupted Veteran Swordmaiden', HUB_FIELD, 55.0, 0.0, 8, 505),
    ('deathbringer', nv(29303, 29304), 'Corrupted Deathbringer', HUB_FIELD, 80.0, 20.0, 3, 505),
    ('priestess', nv(29222, 29223), 'Corrupted Elder Priestess', HUB_FIELD, 95.0, 60.0, 2, 505),
    ('mauler-hub', nv(29310, 29311), 'Moldwood Mauler', HUB_FIELD, 40.0, 150.0, 3, 627),
]

# (kind, creature, name, centre, radius, start, count, objective, what)
OBJECTS = [
    ('tech', 43171, 'Lifeweaver Tech Cluster', TERRACE, 85.0, 20.0, 3, 496, 'e496 "Sabotage Lifeweaver Tech Clusters" (TG5755)'),
    ('totem', 43173, 'Torine Totem of Flame', TEMPLE, 56.0, 10.0, 8, 499, 'e499 "Destroy Torine Totems of Flame" (TG5756)'),
    ('spore', 70947, 'Soul Spore', GORGERS, 70.0, 45.0, 4, 497, 'e497 "Use the Soul Spore on Moldwood Gorgers" (activatable unit)'),
]


# Sanctuary's Approach: objective 495 counts 8 zealous Torine (Battlemaidens, Clawsisters, Lifesingers); three
# clusters on the way from the start to Shallaos (the line between the two anchors; the places are a guess)
APPROACH_CLUSTERS = [0.30, 0.55, 0.78]
APPROACH_KINDS = [('zbm', nv(28580, 28585), 'Zealous Battlemaiden'), ('zcs', nv(28612, 28613), 'Zealous Clawsister'),
                  ('zls', nv(28646, 28647), 'Zealous Lifesinger'), ('zsp', nv(28660, 28661), 'Silent Predator')]


def approach_spawns():
    out = []
    for c, t in enumerate(APPROACH_CLUSTERS):
        cx = START[0] + (SHALLAOS[0] - START[0]) * t
        cz = START[2] + (SHALLAOS[2] - START[2]) * t
        for i, (kind, ids, name) in enumerate(APPROACH_KINDS):
            a = math.radians(90 * i + 45)
            pos = [round(cx + 5.0 * math.cos(a), 2), APPROACH[1], round(cz + 5.0 * math.sin(a), 2)]
            out.append(sp('ssm2-%s-%d' % (kind, c + 1), ids, name, pos, round(180 - 90 * i, 1),
                          'Creature2 %s (derived); counts for objective 495 "Eliminate the Zealous Torine", 8 kills (derived, PublicEventObjective); '
                          'cluster %d on the line from the start to Shallaos (guess: the walkthrough says only that the Approach is full of zealots, %s)' % (json.dumps(ids), c + 1, W),
                          faction1=faction_of(ids['normal']) or ZEALOT, faction2=faction_of(ids['normal']) or ZEALOT, pack='ssm2-approach-%d' % (c + 1)))
    return out


MINI_OF = {'ssm-torian': 'torian', 'ssm-khalee': 'khalee', 'ssm-dareia': 'dareia', 'ssm-moldjaw': 'moldjaw', 'ssm-ravager': 'ravager',
           'ssm-demon': 'demon', 'ssm-guardian': 'guardian'}


def spawns_new():
    out = approach_spawns()
    for kind, creature, name, center, radius, start, n, objective in PACKS:
        for i, p in enumerate(ring(center, radius, n, start)):
            ids = creature
            basis = ('Creature2 %s (derived). %s. Ring point in the area (guess); the area is derived (WorldLocation2 %s)'
                     % (json.dumps(ids), ('Counts for objective %d, whose count the first research pass could not reach (derived, PublicEventObjective)' % objective) if objective else 'Flavour trash of the area (' + W + ')',
                        {'zbm': 22131, 'zcs': 22131, 'zls': 22131, 'zsp': 22131}.get(kind, 'of the objective')))
            f = faction_of(ids['normal'])
            extra = {'faction1': f or HOSTILE, 'faction2': f or HOSTILE, 'pack': 'ssm2-%s-%d' % (kind, i + 1)}
            out.append(sp('ssm2-%s-%d' % (kind, i + 1), ids, name, p, round((i * 47) % 360 - 180, 1), basis, **extra))
    for kind, creature, name, center, radius, start, n, objective, what in OBJECTS:
        for i, p in enumerate(ring(center, radius, n, start)):
            out.append(sp('ssm2-%s-%d' % (kind, i + 1), {N: creature}, name, p, 0,
                          'Creature2 %d, objective %d %s: the area of the objective is derived (WorldLocation2 r160); the place in it is a ring point (guess)' % (creature, objective, what),
                          role='object', objective=objective, faction1=219, faction2=219))
    return out


ENTRANCES = [
    {'kind': 'open_world_portal', 'label': 'Enter the Sanctuary of the Swordmaiden (Wilderrun)', 'world_id': 22, 'creature_id': 52411,
     'instance_portal_id': 52, 'position': [549.62, -520.93, -3800.95], 'yaw': -99.8, 'provenance': 'derived',
     'basis': 'creature_spawns.json world 22: creature 52411 (InstancePortal 52 "Enter the Sanctuary of the Swordmaiden", levels 37-40), rotation -1.7424 rad; NF world DB capture Olyssia/Wilderrun.sql line 30814',
     'triggers': [
         {'position': [544.59, -539.5, -3792.64], 'radius': 5.5, 'provenance': 'derived',
          'basis': 'The floor under the portal the client draws, as at the Ruins of Kel Voreth (33528: the same model at the same size). Map/Olyssia prop 2479831 (Instance_Vortex_BLU.m3, scale 1.98) stands at (550.84, -519.47, -3802.72), 2.6 m from the unit; its floor lies 19 m below the unit, and the model\'s own collision box stands 11 m behind the disc. One of four circles in a row that cover the strip of floor between the two (7 m apart, centres 5.5 m behind the disc).'},
         {'position': [545.1, -539.78, -3799.62], 'radius': 5.5, 'provenance': 'derived',
          'basis': 'As the first trigger: the next circle of the row.'},
         {'position': [545.6, -539.46, -3806.6], 'radius': 5.5, 'provenance': 'derived',
          'basis': 'As the first trigger: the next circle of the row.'},
         {'position': [546.11, -538.45, -3813.58], 'radius': 5.5, 'provenance': 'derived',
          'basis': 'As the first trigger: the next circle of the row.'},
     ]},
    {'kind': 'exit_portal', 'label': 'Leave the Sanctuary of the Swordmaiden', 'world_id': 1271, 'creature_id': 41148,
     'instance_portal_id': 53, 'position': [4241.08, -793.92, -3296.56], 'yaw': 0.0, 'provenance': 'guess',
     'basis': 'Creature2 41148 "e166 - Leave the Sanctuary of the Swordmaiden - Portal" (InstancePortal 53, portal type 3 = exit); placed next to Selene\'s spot WL22128 (guess)'},
]


# --------------------------------------------------------------------------------------
# The public events (166 "The Sanctuary Defiled", 202 "Spiritual Revival")
# --------------------------------------------------------------------------------------

BOSSES = [479, 480, 483, 486, 492]
OPTIONAL = [493, 494, 495, 496, 497, 499, 500, 501, 502, 503, 504, 505, 627, 629, 630, 639, 641, 1366]
CHALLENGES = [1504, 1506, 2211, 2212, 2383, 2384, 2385, 2386, 2387]
HOLD = [1506, 2211, 2212, 2383, 2384, 2385, 2386, 2387]
BRONZE = 400 * 5 + 300 * len(OPTIONAL)
SILVER = BRONZE + 2200
GOLD = SILVER + 300 * len([c for c in CHALLENGES if c != 1506])  # (1506 Deathless has no points in the table)

SISTERS = [29266, 29267, 29303, 29304, 29222, 29223, 72983, 72995, 72984, 72997, 72985, 72998,
           28985, 28986, 28992, 28993, 28995, 28996, 28733, 28732, 28735, 28736]
EVENT_166 = {
    'id': 166,
    'name': 'The Sanctuary Defiled (Sanctuary of the Swordmaiden, world 1271)',
    'provenance': 'guess',
    'basis': ('designed. Objectives, their texts, categories, counts, medal points and target groups are the client tables (derived). The flow: the Approach and Shallaos, then the three wings '
              'in any order (Ondu, Skash, Rayna: objectives 480, 483, 486; the three relics 481 are collected from their bosses, a fourth is spare), the relics are placed (482), the '
              'Spiritual Revival ritual (event 202, hidden objective 655) and Selene (492) follow the wings (' + W + ', reference; ' + RL + ' left one wing out: not built, GitHub issue). '
              'Medals by points like the other dungeons (medal "points"): the bosses are 5 x 400 = 2000, the 18 optional objectives we build 18 x 300 = 5400, the timer bonus 2200, '
              'the nine challenges we build, eight of which carry 300 points (1506 Deathless in the Dungeon has none in the table): 8 x 300 = 2400 (1503 and 5346 are not built; 628 and 5180 have no points). Thresholds (guess, from the launch rule of ' + W + ': '
              'bronze = optionals, silver = in time, gold = challenges): bronze %d = every boss and every optional; silver %d = bronze + the timer bonus (60 min); gold %d = silver + the eight challenges with points (and no deaths). '
              'Challenges hold unless a script fails them; 1504 is started by Skash\'s engagement (its 1200 s limit is the objective\'s own). Kill credit of the cluster objectives names '
              'its creatures (the cluster target groups, types 9 and 11, have no creature list we can read).' % (BRONZE, SILVER, GOLD)),
    'start': {'kind': 'script'},
    'scope': 'instance',
    'medal': 'points',
    'thresholds': [BRONZE, SILVER, GOLD],
    'sequence': [[479], [480, 483, 486, 481], [482], [655], [492]],
    'bonus': [3204, 613, 614, 615] + OPTIONAL + HOLD,
    'hold_unless_failed': HOLD,
    'enter': [613, 614, 615],
    'counts': {'3204': 1, '655': 1, '481': 3, '482': 3},
    'credit': {
        '493': {'kill': [28985, 28986]},
        '494': {'kill': [28992, 28993]},
        '495': {'kill': [28647]},
        '500': {'kill': [28995, 28996]},
        '501': {'kill': [28665, 28666, 28780, 28781, 28795, 28796]},
        '502': {'kill': [28878, 28892, 28929, 28930, 41203, 41204]},
        '503': {'kill': [29248, 29249, 29251, 29252]},
        '504': {'kill': [29254, 29255]},
        '505': {'kill': SISTERS},
        '629': {'kill': [28774, 28775]},
        '630': {'kill': [28801, 28829]},
        '639': {'kill': [29198, 29199]},
        '641': {'kill': [30208, 30209, 72992, 73001]},
        '1366': {'kill': [41219, 41220]},
    },
    # the tracker shows objectives as the group reaches them (docs/design/designed-values.md, "Revealing per instance")
    'reveal': 'area',
    'at_start': [505],
    'alongside': {'479': [2383], '481': [613, 614, 615], '480': [2385], '483': [2386], '486': [2384], '482': [2211], '655': [2212], '492': [2387]},
}
EVENT_202 = {
    'id': 202,
    'name': 'Spiritual Revival (Sanctuary of the Swordmaiden)',
    'provenance': 'guess',
    'basis': ('designed. Speak to Selene\'s Echo (678), then defend her while she charges four totems (677: one every 50 s, designed), a wave of the Revival (holdout creatures) with each: '
              'a wave not cleared when its totem finishes hurts the Echo. Each cleared wave gives a buff (Blademother\'s Prowess, Blademother\'s Luck, Vitara\'s Benevolence, Selene\'s Tenacity: '
              'Spell4 54578..54583 / 81636..81639, derived). The waves are ' + W + ' (reference); the timers and the Echo\'s damage are guesses. The map script drives it (Scripts.SanctuaryOfTheSwordmaiden).'),
    'start': {'kind': 'script'},
    'scope': 'instance',
    'sequence': [[678], [677]],
    'bonus': [489],
    'counts': {'489': 1},
    'no_reward': True,
}


def write_definitions():
    path = os.path.join(DATA, 'public_event_dungeons.json')
    doc = json.load(open(path))
    doc['events'] = [e for e in doc['events'] if e['id'] not in (166, 202)] + [EVENT_166, EVENT_202]
    json.dump(canonicalise(doc), open(path, 'w'), indent=2)


# --------------------------------------------------------------------------------------
# Main
# --------------------------------------------------------------------------------------

def main():
    doc = json.load(open(DOC_PATH))
    scripts = {'shallaos': shallaos(), 'ondu': ondu(), 'skash': skash(), 'rayna': rayna(), 'selene': selene()}
    keep = []
    for e in doc['encounters']:
        if e['id'] in scripts:
            e['script'] = scripts[e['id']]
            e['role'] = 'boss'
            keep.append(e)
    minis = minibosses()
    doc['encounters'] = keep + minis
    doc['trash'] = trash_kits()

    # spawns: drop the first pass's packs (replaced), add the new ones, factions, Selene arrives after the ritual
    old = [s for s in doc['spawns'] if not s['id'].startswith('ssm2-')]
    spawns = [s for s in old if not (s.get('pack') or '').startswith(('ssm-approach', 'ssm-moldwood'))]
    kept_packs = [s for s in old if (s.get('pack') or '').startswith(('ssm-approach', 'ssm-moldwood'))]
    # the first pass's 8 trash spawns are kept (they are valid); ours add to them
    spawns += kept_packs
    spawns += spawns_new()
    for s in spawns:
        ids = s['creature_id']
        first = (ids.get(N) or ids.get(V)) if isinstance(ids, dict) else ids
        f = faction_of(first)
        if 'faction1' not in s:
            s['faction1'] = f or HOSTILE
            s['faction2'] = f or HOSTILE
        if s['id'] == 'ssm-selene' and 'phase' not in s:
            s['phase'] = 1
            s['basis'] += ' Selene arrives when the Spiritual Revival ritual is done (the map script starts the event\'s phase 1).'
        if s['id'] == 'ssm-exit' and 'entity_type' not in s:
            s['entity_type'] = 14
            s['display_info'] = 22237
            s['basis'] += ' Entity type 14 (portal) with the display of the entrance portal (guess).'
        if s['id'] in MINI_OF:
            s['encounter'] = MINI_OF[s['id']]
        if s['id'] == 'ssm-demon':
            ids['veteran'] = 29255
        if s['id'] in ('ssm-guardian',):
            ids['veteran'] = 28775
    doc['spawns'] = spawns

    # the Torine Route Door's place is unknown: not spawned (a door in the wrong place is a wall)
    for d in doc['doors']:
        if d['creature_id'] == 39856:
            d['basis'] = 'Creature2 39856 "e166 - Torine Route Door"; placement unknown, so it is not spawned (a door in the wrong place is a wall)'
    doc['entrances'] = [e for e in doc['entrances'] if e.get('kind') == 'start'] + ENTRANCES
    doc['lockout'] = {
        'period': 'none', 'provenance': 'reference',
        'basis': 'Dungeons had no lockout: they could be run repeatedly (rewards were gated by medals and the daily queue bonus, not saves). An instance is bound to the group while it runs and closes empty after 10 minutes (Instances.Rules).',
    }
    doc['medals'] = {
        'event_id': 166, 'provenance': 'reference', 'timer_minutes': 60,
        'basis': 'Launch medals (' + W + '): bronze = clear plus all optional objectives; silver = the same within 75 minutes at launch, the 60 minute timer bonus objective 3204 in the points era (derived); gold = silver plus all challenges and no deaths. Implemented as medal "points" in public_event_dungeons.json.',
    }
    notes = [n for n in doc.get('notes', []) if not n.startswith('Level 2')]
    notes.append('Level 2 (docs/research/2026-10-12-sanctuary.md): encounter scripts, trash kits, objects, events 166 and 202: tools/research/sanctuary.py')
    doc['notes'] = notes
    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    write_definitions()
    print('patched sanctuary-of-the-swordmaiden.json: %d spawns, %d trash kits, %d encounters; wrote public_event_dungeons.json (thresholds %d/%d/%d)'
          % (len(doc['spawns']), len(doc['trash']), len(doc['encounters']), BRONZE, SILVER, GOLD))


if __name__ == '__main__':
    main()
