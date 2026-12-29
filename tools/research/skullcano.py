#!/usr/bin/env python3
"""Skullcano, Level 1 and Level 2 (docs/research/2026-10-12-skullcano.md).

Patches apps/bezgelor_data/priv/data/instances/skullcano.json (the research pass that
produced the file is docs/dungeons/skullcano.md) and writes the dungeon's public event
definition (public_event_dungeons.json, event 148). Every value carries a label:

  derived    from the client tables (the table and row are in the basis)
  reference  from a public guide or footage (the URL is in the basis)
  guess      our extrapolation (the reasoning is in the basis)

What the client tables hold and do not hold: Creature2 has no link to its spells, so an
ability belongs to a boss when a Spell4 row's developer text names the encounter ("e321 -
Tugga - ...", "e322 - Thunderfoot - ...", "e323 - Bosun Octog - ...", "e324 - Mordechai -
...", "Miniboss - Quartermaster Gruh - ...", "Trash - ..."); the casts, cooldowns,
telegraphs, damage multipliers, interrupt armor spells and Moments of Opportunity are the
spells' own (derived). The order, first casts, health thresholds and the positions of
everything but the anchors are not in any table (guess or reference: [SCW] below).

    python3 tools/research/skullcano.py

Needs the research cache (tools/research/q.py; RESEARCH_CACHE=...) only for the Creature2
factions of new spawns; without it the factions already in the file stay.
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)
import math  # noqa: E402

ROOT = os.path.join(HERE, '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
DOC_PATH = os.path.join(DATA, 'instances', 'skullcano.json')

_main_cache = os.environ.get('RESEARCH_CACHE_FALLBACK', '')  # e.g. the main checkout's cache, from a worktree
if 'RESEARCH_CACHE' not in os.environ and not os.path.isdir(os.path.join(HERE, '.cache')) and os.path.isdir(_main_cache):
    os.environ['RESEARCH_CACHE'] = _main_cache
sys.path.insert(0, HERE)
try:
    from q import row as _row  # noqa: E402
except Exception:  # no research cache: keep the factions already in the file
    _row = None

SCW = 'https://wildstaronline-archive.fandom.com/wiki/Skullcano'
WF = 'https://wildstar.fandom.com/wiki/'
BTB = 'https://wildstar.fandom.com/wiki/Bury_the_Bosun'
# Why Bosun Octog throws Monkey Mines on veteran only.
MINES_VETERAN = ('veteran only: docs/dungeons/skullcano.md, written from the same wiki in October, lists the first phase\'s mines as veteran; '
                 'the client has the mine once, Creature2 33556 at level 50, and Octog as a level 35 normal and a level 50 veteran creature; '
                 'achievement 2235 is a veteran one; a 2015 normal run read frame by frame shows no mine, #3201')

N = 'normal'
V = 'veteran'


def nv(normal, veteran):
    """A value that differs by difficulty (BezgelorWorld.Script.EncounterSpec resolves it)."""
    return {N: normal, V: veteran}


def ab(name, spell, first, every, target, label, basis, phases=None, jitter=0, hazard=None, burst=None,
       actions=None, difficulty=None):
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


def lerp(a, b, t):
    return [round(a[i] + (b[i] - a[i]) * t, 2) for i in range(3)]


def ring(center, radius, count, start_deg=0.0):
    out = []
    for i in range(count):
        a = math.radians(start_deg + 360.0 * i / count)
        out.append([round(center[0] + radius * math.cos(a), 2), center[1], round(center[2] + radius * math.sin(a), 2)])
    return out


SIGNAL_MAP = lambda name, boss: {'signal': 'map', 'name': name, 'data': {'boss': boss}}  # noqa: E731
LEVEL = nv(35, 50)
HOSTILE = 691          # Creature2 faction of the invisible hazard casters of Kel Voreth (hostile to players)
HAZARD = 56572         # "Suppression Field" invisible unit: a caster that stands where a telegraph must be

# Damage scale on normal 0.08: the same finding as Stormtalon's Lair and Kel Voreth (GitHub #169: the
# client's CreatureLevel x Group Prime damage kills a level-appropriate group within seconds), veteran untuned.
DAMAGE_SCALE_NORMAL = 0.08
# Health: no tuning, so the server's creature formula applies (BezgelorWorld.CreatureProperties: BaseHealth' +
# 14 x Stamina', the final build's tables; docs/design/semantic-registry.md). At level 35 it gives the wiki's
# launch numbers ([WF] boss pages) for Thunderfoot (355,709 / 355,700), Octog (327,049 / 327,000) and Mordechai
# (354,679 / 354,700); Tugga 376,569 (wiki 349,600, an older row).


def tuning(key=None, health=None):
    return {'normal': {'damage_scale': DAMAGE_SCALE_NORMAL}}


TUNING_BASIS = ('health: the server\'s creature formula on both difficulties (the final build\'s tables, BaseHealth\' + 14 x Stamina\'; '
                'it gives the ' + WF + ' boss pages\' launch numbers for Thunderfoot, Octog and Mordechai; Jabbithole\'s veteran pages (Drop 5) '
                'are an older era); damage scale 0.08 on normal (GitHub #169), veteran untuned')


# --------------------------------------------------------------------------------------
# Anchors (WorldLocation2 rows of world 1263, derived: docs/dungeons/skullcano.md)
# --------------------------------------------------------------------------------------

_doc0 = json.load(open(DOC_PATH))
ANCH = {a['world_location_id']: a['position'] for a in _doc0['anchors']}


def A(wl):
    return list(ANCH[wl])


START = A(17870)
TUGGA = A(18090)
THUNDERFOOT = A(18091)
OCTOG = A(18092)
MORDECHAI = A(18093)
CAVERN = A(18110)
CHASM = A(18109)
KASKALAK = A(18273)
GRUHAR = A(19718)
ARENA = A(26951)                  # the unassigned anchor of 128 m radius around the Terraformer's floor (guess: its centre)
TERRAFORMER = ARENA
FOE_CAMP = A(18124)               # unassigned, 160 m radius between Tugga and Thunderfoot (guess: the Foe Sack camp)
ENTRENCH = A(18120)
SHIPPING = A(18127)

# Thunderfoot's floor: the 36 unassigned anchors around him (derived positions; their use is a guess)
MUSHROOM_POINTS = [A(30202), A(30203), A(30227), A(30228), A(30231), A(30232)]
MOODIE_POINTS = [A(30190), A(30191), A(30192)]
DOOMCALLER_POINTS = [A(30210), A(30212)]

# The Molten Cavern route: the unassigned anchors of the lava tube, in the order that leads from Kaskalak
# down to the Redmoon shipping (the order is a guess, the positions are derived)
CAVERN_ROUTE = [KASKALAK, A(19563), A(19566), A(19562), A(19572), A(19574), A(19581), A(19582)]
VENT_POINTS = [A(19567), A(19569), A(19571), A(19576)]
CAVE_IN_POINTS = [A(19564), A(19573), A(19578), A(19580)]
FLAME_CRAZED_POINTS = [A(19565), A(19570), A(19575), A(19577), A(19579), A(19583)]
LAVA_NODE_POINTS = [A(19562), A(19564), A(19568), A(19572), A(19573), A(19574), A(19576), A(19578), A(19581), A(19584)]
# The Molten Chasm: the seven anchors in a cluster south of the branch are the Primal Fire Essences (7, objective 337)
ESSENCE_POINTS = [A(w) for w in (40815, 40816, 40817, 40818, 40819, 40820, 40821)]
CHASM_END = A(40969)              # where the lava field ends and the way to the shipping begins (guess)
LAVEKA_POINT = A(41179)           # Laveka's platform (guess: a derived anchor above the field's far side)
FLAME_WALL_POINTS = [A(40873), A(41181)]
FISSURE_POINTS = [A(40822), A(40875), A(41183)]
CHASM_TOTEM_POINTS = [A(40876), A(40878), A(41182), A(41184)]
WAVE_POINTS = [A(40874), A(41180)]


# --------------------------------------------------------------------------------------
# The bosses
# --------------------------------------------------------------------------------------

def tugga_script():
    pair = lambda n: [{'spawn': nv(32664, 38592), 'count': n, 'radius': 13.0, 'tag': 'totems', 'faction': 868, 'level': LEVEL}]  # noqa: E731
    meat = [{'spawn': 32616, 'count': 4, 'radius': 12.0, 'tag': 'meat', 'faction': 219, 'level': LEVEL}]
    despawn = [{'despawn': t} for t in ('totems', 'meat')]
    return {
        'module': 'Skullcano.Tugga',
        'label': 'derived (spells, telegraphs, interrupt armor spells, texts) / reference (phases, Into the Stew, meat) / guess (cadence, health, how the quick-time break ends)',
        'basis': ('Optional boss, always spawns. Spell4 "e321 - Tugga - ..." rows are his kit (derived); how they combine is ' + SCW + ' and ' + WF
                  + 'Stew-Shaman_Tugga. Feeding Frenzy at 75% ("Stew-Shaman Tugga enters a feeding frenzy!", client text 291636). ' + TUNING_BASIS),
        'encounter': {
            'tuning': tuning('tugga'),
            'leash_range': 90.0,
            'auto_attack': True,
            'interrupt_armor': 1,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'tugga')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'tugga')] + despawn,
            'on_death': [SIGNAL_MAP('boss_down', 'tugga')] + despawn,
            'phases': [
                ph(1, 100, 'reference', 'Caster phase: Fiery Bolt, Molten Rain, Magma Totems and Into the Stew (' + SCW + ')'),
                ph(2, 75, 'derived (client text 291636, Remove IA 43556 = 0) / reference (the 75%)',
                   '"Stew-Shaman Tugga enters a feeding frenzy!": his interrupt armor goes to 0 and gains 1 per interrupt (Spell4 43556, 74841), knockdown and meat appear (' + SCW + ')',
                   on_enter=[{'yell': 291636}, {'interrupt_armor': 0}, {'cast': 41531, 'target': 'self'}]),
            ],
            'abilities': [
                ab('Fiery Bolt', 36097, 3000, 4500, 'target', 'derived (spell: 0.333 s cast) / guess (cadence)',
                   'Spell4 36097 "e321 - Tugga - Fire Bolt - Skullcano": his ranged filler in the caster phase', phases=[1], jitter=500),
                ab('Molten Rain', nv(41016, 63344), 9000, 26000, 'self',
                   'derived (spell: thirteen 3 m circles around him, 2 s cast + 2.5 s channel; veteran 63344: 4.5 m) / guess (cadence)',
                   'Spell4 41016 and 63344 "e321 - Tugga - Molten Rain - Base"; ' + SCW, phases=[1, 2], jitter=2000),
                ab('Magma Totem Pair', nv(40988, 63294), 15000, 42000, 'self',
                   'derived (spell: summon c32664) / reference (totems cast X-shaped Magma Plumes) / guess (two totems, cadence)',
                   'Spell4 40988 and 63294; the totems are spawned by the script (a summon effect of a creature cast does not spawn): Creature2 32664 / 38592',
                   phases=[1], jitter=2000, actions=pair(2)),
                ab('Magma Totem Trio', nv(40989, 63295), 14000, 38000, 'self',
                   'derived (spell: summon c32664) / guess (three totems in the frenzy, cadence)',
                   'Spell4 40989 and 63295', phases=[2], jitter=2000, actions=pair(3)),
                ab('Into the Stew', 63303, 24000, 48000, 'random_player',
                   'derived (spell: 1.5 s cast; 63304 roots and restricts abilities 20 s) / reference (interrupt it or be rooted in the pot) / guess (cadence; the quick-time break is not built: the root runs its 20 s)',
                   'Spell4 63303 / 63304 "e321 - Tugga - Into the Stew"; ' + SCW + '. The module applies 63304 when the cast completes and not when it is interrupted',
                   phases=[1, 2], jitter=3000),
                ab('Blast Force', 36172, 7000, 24000, 'self',
                   'derived (spell: 2 s cast + 2.5 s channel, knockdown, subdue 7.5 s on veteran) / reference (frenzy) / guess (cadence)',
                   'Spell4 36172 "e321 - Tugga - Blast Force - Base"; ' + SCW, phases=[2], jitter=2000),
                ab('Meat Wave', 40981, 5000, 32000, 'self',
                   'derived (spell: summon c32616) / reference (meat spills in the frenzy) / guess (four pieces, cadence)',
                   'Spell4 40981 "e321 - Tugga - Meat Wave - Base"; the pieces are spawned by the script (Creature2 32616 "Flesh of the Fallen"); a player who uses one eats it (80371)',
                   phases=[2], jitter=2000, actions=meat),
                ab('Devour Flesh', 41010, 13000, 18000, 'self',
                   'derived (spell: heals, +10% damage dealt per piece) / reference (he eats meat unless the players do) / guess (cadence)',
                   'Spell4 41010 "e321 - Tugga - Devour Flesh - Base"; the module casts it only when a piece of meat is on the floor, removes the piece and tells the map script (challenge 941)',
                   phases=[2], jitter=1500),
            ],
        },
    }


def tugga_totem_kit():
    return kit('tugga-totem', 'Magma Totem (Tugga)', nv(32664, 38592),
               [('Magma Plume', nv(36005, 63345), 3000, 7000, 'self',
                 'derived (spell: an X-shaped cross, 2.3 s cast, knockdown) / guess (cadence)')],
               tuning={'normal': {'damage_scale': DAMAGE_SCALE_NORMAL}},
               stationary=True, auto=False, note='Creature2 32664 / 38592 "e321 - Tugga - Magma Totem"; health from the creature formula: '
               '31,000 on normal and 48,900 on veteran (the final build\'s BaseHealth overrides; ' + SCW + ' gives 25,000, an older era)')


def thunderfoot_script():
    mushrooms_first = [{'spawn': 33071, 'at': MUSHROOM_POINTS[:2], 'tag': 'mushrooms', 'faction': 856, 'level': LEVEL}]
    mushroom_more = [{'spawn': 33071, 'count': 1, 'radius': 18.0, 'tag': 'mushrooms', 'faction': 856, 'level': LEVEL}]
    spores = [{'spawn': nv(33079, 59974), 'count': 2, 'radius': 14.0, 'tag': 'spores', 'faction': 242, 'level': LEVEL}]
    moodies = [{'spawn': 33172, 'at': MOODIE_POINTS, 'tag': 'moodies', 'faction': 868, 'level': LEVEL}]
    doomcallers = [{'spawn': nv(33084, 33140), 'at': DOOMCALLER_POINTS, 'tag': 'doomcallers', 'faction': 868, 'level': LEVEL, 'experience': 2}]
    despawn = [{'despawn': t} for t in ('mushrooms', 'spores', 'moodies', 'doomcallers')]
    return {
        'module': 'Skullcano.Thunderfoot',
        'label': 'derived (spells, telegraphs, Moment of Opportunity) / reference (mushrooms, tremors, Enraging Fury) / guess (cadence, health, how a jump is read)',
        'basis': ('Spell4 "e322 - Thunderfoot - ..." rows. ' + SCW + ': he cannot be interrupted; a Thunder Pound or Pulverize that destroys a Colossal '
                  'Mushroom stuns him into a Moment of Opportunity (31147, 5 s); both are followed by Seismic Tremor (a 100 m circle) that is dodged by jumping; '
                  'Enraging Fury stacks. Veteran: no new mushrooms after the first, Moodies join. ' + TUNING_BASIS),
        'encounter': {
            'tuning': tuning('thunderfoot'),
            'leash_range': 110.0,
            'auto_attack': [36309, 36310],
            'interrupt_armor': -1,
            'moo_spell': 31147,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'thunderfoot')] + doomcallers + mushrooms_first,
            'on_reset': [SIGNAL_MAP('boss_reset', 'thunderfoot')] + despawn,
            'on_death': [SIGNAL_MAP('boss_down', 'thunderfoot')] + despawn,
            'phases': [
                ph(1, 100, 'reference', 'Swipes, Thunder Pound, Pulverize and the mushrooms (' + SCW + ')'),
                ph(2, 50, 'guess', 'Below half he enrages faster: a shorter Enraging Fury cadence and the spores (the guides give no health thresholds for him)',
                   on_enter=[{'yell': 363719}]),
            ],
            'abilities': [
                ab('Thunder Pound', 36341, 8000, 17000, 'target',
                   'derived (spell: two 8 m circles in front, 1.5 s cast, phys 3 / 4, then Seismic Tremor 36437) / reference (dodge it, then jump) / guess (cadence)',
                   'Spell4 36341 "Primary Grow Shroom"; the module reads a destroyed mushroom when it lands', phases=[1, 2], jitter=1500),
                ab('Pulverize', 36283, 17000, 30000, 'random_player',
                   'derived (spell: 15 m circle he leaps into, 1.5 s cast, then Seismic Tremor 36437) / reference (get out and jump) / guess (cadence)',
                   'Spell4 36283 "e322 - Thunderfoot - Pulverize - Base N"; ' + SCW, phases=[1, 2], jitter=2000),
                ab('Enraging Fury', nv(36324, 70631), 30000, 44000, 'self',
                   'derived (spell: +20% damage dealt per cast, veteran 70631: +35%) / reference (stacking soft enrage) / guess (cadence)',
                   'Spell4 36324 and 70631 "e322 - Thunderfoot - Enraging Fury (N/V)"; ' + SCW, phases=[1], jitter=2000,
                   actions=[{'yell': 363719}]),
                ab('Enraging Fury', nv(36324, 70631), 18000, 28000, 'self',
                   'derived (spell) / guess (the second half is twice as fast)', 'as above', phases=[2], jitter=1500),
                ab('Summon Mushroom', 36380, 30000, 40000, 'self',
                   'derived (spell: summon c33071, 1 s cast) / reference (two stand in the arena at the pull; a new one keeps coming on normal, none on veteran) / guess (cadence)',
                   'Spell4 36380 "e322 - Thunderfoot - Summon Mushroom"; ' + SCW, phases=[1, 2], jitter=1500,
                   actions=mushroom_more, difficulty=N),
                ab('Summon Spore', 36332, 12000, 36000, 'self',
                   'derived (spell: summon c33079 / c59974 spore clouds, 1 s cast) / reference (Spore Clouds) / guess (second phase, cadence)',
                   'Spell4 36332 "e322 - Thunderfoot - Summon Spore Cloud"', phases=[2], jitter=2000, actions=spores),
                ab('Summon Moodie', 36387, 25000, 55000, 'self',
                   'derived (spell: summon c33172, veteran) / reference (Grim-Grim Sacrificers on veteran) / guess (three, cadence)',
                   'Spell4 36387 "e322 - Thunderfoot - Summons Moodies (Veteran)"', phases=[1, 2], jitter=2000, actions=moodies, difficulty=V),
            ],
        },
    }


def mushroom_kit():
    return kit('thunderfoot-mushroom', 'Colossal Mushroom', {N: 33071},
               [('Antigen Rupture', 36386, 32000, None, 'self',
                 'derived (spell: a 20 m circle, 1.35 / 4.25) / guess (it bursts 32 s after it appears when nobody used it)')],
               stationary=True, auto=False, invulnerable=True,
               note='Creature2 33071 "e322 - Thunderfoot - Mushroom Unit": invulnerable (his attacks destroy it, the module); left alone it ruptures')


def spore_kit():
    return kit('thunderfoot-spore', 'Spore Cloud', nv(33079, 59974),
               [('Spore Cloud', 36320, 1500, 9000, 'self', 'derived (spell: two 4 m circles, 3 s cast + 5 s channel, damage over time) / reference (Spore Clouds) / guess (cadence)')],
               stationary=True, auto=False, invulnerable=True, note='Creature2 33079 / 59974 "Thunderfoot - Invisible Unit": the cloud itself')


def moodie_kit():
    return kit('thunderfoot-sacrificer', 'Grim-Grim Sacrificer', nv(33164, 33172),
               [('Fire Storm', 36339, 5000, 9000, 'random_player', 'derived (spell: two 4 m circles, 1.5 s cast + 2.5 s channel) / guess (cadence)'),
                ('Mystical Bolt', 52852, 2000, 3500, 'target', 'derived (spell: 0.333 s cast) / guess (cadence)')],
               note='Creature2 33164 / 33172 "e322 - Grim-Grim Sacrificer - Summoned Unit for Thunderfoot"')


def doomcaller_hazard_kit():
    return kit('thunderfoot-doomcaller', 'Grim-Grim Doomcaller (arena)', nv(33084, 33140),
               [('Condemnation', 41657, 6000, 17000, 'random_player', 'derived (spell: a cross 2.5 m x 18 m, 2 s cast, knockdown) / reference (Doomcaller hazard) / guess (cadence)'),
                ('Mystical Bolt', 52852, 2000, 3500, 'target', 'derived (spell) / guess (cadence)')],
               armor=2, note='Creature2 33084 / 33140 "e322 - Grim-Grim Doomcaller - Environmental Hazard - Thunderfoot"')


def octog_script():
    mines = [{'spawn': 33556, 'count': 3, 'radius': 16.0, 'tag': 'mines', 'faction': 856, 'level': LEVEL}]
    squirgs = [{'spawn': nv(38426, 56952), 'count': nv(3, 4), 'radius': 14.0, 'tag': 'squirgs', 'faction': 390, 'level': LEVEL}]
    despawn = [{'despawn': t} for t in ('mines', 'squirgs', 'razooki')]
    return {
        'module': 'Skullcano.Octog',
        'label': 'derived (spells, telegraphs, Moment of Opportunity, Broken Armor) / reference (phases, Hookshot then Shred, mines, challenge) / guess (cadence, health, ink shield timing)',
        'basis': ('Spell4 "e323 - Bosun Octog - ..." rows. ' + SCW + ': phase 1 Hookshot (always followed by an interruptible Shred), Scab Stab lines, Razooki '
                  'dropping in a pod; below 70% the Ink Shield with Squirgs and ink trails; Monkey Mines give Octog Broken Armor, and ' + BTB
                  + ' (challenge 943) wants ten stacks at his death. ' + TUNING_BASIS),
        'encounter': {
            'tuning': tuning('octog'),
            'leash_range': 100.0,
            'auto_attack': [36628, 36650],
            'interrupt_armor': -1,
            'moo_spell': 83306,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'octog')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'octog')] + despawn,
            'on_death': [SIGNAL_MAP('boss_down', 'octog')] + despawn,
            'phases': [
                ph(1, 100, 'reference', 'Hookshot and Shred, Scab Stab, Razooki\'s pod, veteran Monkey Mines (' + SCW + ')'),
                ph(2, 70, 'reference (' + WF + 'Bosun_Octog: Ink Shield below 70%)',
                   'Ink Shield with Squirgs and ink trails; veteran Monkey Mines (the ability says why); the first Ink Shield is the ability\'s, 3 s into the phase'),
            ],
            'abilities': [
                ab('Hookshot', 31283, 12000, 32000, 'random_player',
                   'derived (spell: a 60 m line, pulls the target, stun 2 s via 63298) / reference (always followed by Shred) / guess (cadence)',
                   'Spell4 31283 "e323 - Bosun Octog - Harpoon - Skullcano - Base"; the module casts Shred 41850 at the player it pulled', phases=[1, 2], jitter=2000),
                ab('Scab Stab', 41443, 20000, 26000, 'random_player',
                   'derived (spell: a 10 m x 100 m line, knockdown) / reference (Scab the parrot\'s swoop) / guess (cadence)',
                   'Spell4 41443 "e323 - Bosun Octog - Scab Stab - Base"; ' + SCW, phases=[1, 2], jitter=2000),
                ab('Chain Scab Stabs', 44425, 40000, 52000, 'random_player',
                   'derived (spell: "Chain Scab Stabs") / reference (veteran) / guess (cadence)',
                   'Spell4 44425 "e323 - Bosun Octog - Chain Scab Stabs - Boss - Skullcano"', phases=[1, 2], jitter=2000, difficulty=V),
                ab('Radio Dispatch', 41455, 26000, 44000, 'random_player',
                   'derived (spell 41455: a 12.5 m circle, chan 11.2 s, knockdown) / reference (Razooki drops in a pod) / guess (cadence; the pod is a hazard unit on the player)',
                   'Spell4 41454 / 41455 "e323 - Bosun Octog - Radio Dispatch / Drop Pod Proxy - Monkey"; the module sends Razooki (39419 / 56779) to land there',
                   phases=[1, 2], jitter=2000, hazard={'creature': HAZARD, 'linger_ms': 11500, 'level': LEVEL, 'faction': HOSTILE, 'damage_scale': DAMAGE_SCALE_NORMAL}),
                ab('Monkey Mines', None, 18000, 30000, 'self',
                   'derived (Spell4 63339 / 74586 "Razooki Throw Mine": summon c33556) / reference (veteran phase 1) / guess (three, cadence)',
                   'The mines are spawned by the script', phases=[1], jitter=2000, actions=mines, difficulty=V),
                ab('Monkey Mines', None, 10000, 22000, 'self',
                   'derived (Spell4 63339 / 74586: summon c33556) / reference (' + MINES_VETERAN + ') / guess (three, cadence)',
                   'The mines are spawned by the script', phases=[2], jitter=2000, actions=mines, difficulty=V),
                ab('Ink Shield', 41872, 3000, 95000, 'self',
                   'derived (spell: "Ink Shield - Dance 2", chan 45 s) / reference (below 70%; the Squirgs grow and explode) / guess (that he is untouchable until the Squirgs are dead, 45 s at most; 95 s apart)',
                   'Spell4 41872, 41503 "e323 - Bosun Octog - Ink Shield - Damage Reduction Proxy" (an aura a script cannot take off a creature, so the module makes him invulnerable instead), 83307 "Ink Shield End"; '
                   'the Squirgs (Creature2 38426 / 56952, three, four on veteran) come with the cast and the shield breaks when the last is dead (Scripts.Skullcano.Octog)',
                   phases=[2], jitter=0, actions=squirgs),
                ab('Ink Bomb', 36613, 14000, 16000, 'random_player',
                   'derived (spell: a 2.5 m circle that leaves Noxious Ink 36614, 10 s; Blind 10 s on veteran) / reference (ink trails) / guess (cadence)',
                   'Spell4 36613 / 36614 "e323 - Bosun Octog - Ink Bomb"', phases=[2], jitter=1500,
                   hazard={'creature': HAZARD, 'linger_ms': 10500, 'level': LEVEL, 'faction': HOSTILE, 'damage_scale': DAMAGE_SCALE_NORMAL}, burst={'count': nv(1, 2), 'every_ms': 1500}),
            ],
        },
    }


def razooki_kit():
    return kit('octog-razooki', 'Razooki', nv(39419, 56779),
               [('Razooki Slash', 41851, 3000, 9000, 'target', 'derived (spell: a 10 m 90 degree cone, 2.3 s cast + 3.2 s channel, knockdown) / reference (cleaves) / guess (cadence)'),
                ('Aerial Bombardment', 52949, 11000, 16000, 'random_player', 'derived (spell: 4 s cast, circles of 3 m) / reference (flings excrement unless killed) / guess (cadence)')],
               note='Creature2 39419 / 56779 "e323 - Razooki - Bosun Octog": dropped by Radio Dispatch')


def squirg_kit():
    return kit('octog-squirg', 'Squirgling Offspring', nv(38426, 56952),
               [('Growing Squirgsplosion', 44387, 300, None, 'self',
                 'derived (spell 44387 casts Squirgsplosion 44380: a 10 m circle, 10 s cast, tech 10 + magic 22.5, and Slow Grow 44403 together) / reference (grow and explode) / guess (that it begins at once)')],
               auto=False, stationary=True, note='Creature2 38426 / 56952 "e323 - Bosun Octog - Squirgling": killed before its Squirgsplosion lands it never goes off')


def gruhar_script():
    return {
        'module': 'Skullcano.Gruhar',
        'label': 'derived (spells, telegraphs) / reference (Kneecap then Dead Eye, Fatal Shot on veteran, 3 interrupt armor) / guess (cadence, health)',
        'basis': ('Optional miniboss, objective 440. Spell4 "Miniboss - Quartermaster Gruh - ..." rows (derived); ' + SCW
                  + ': Kneecap (7 s snare) then Dead Eye; veteran Fatal Shot disarms everyone and kills its target unless interrupted. ' + TUNING_BASIS),
        'encounter': {
            'tuning': tuning('gruhar'),
            'leash_range': 70.0,
            'auto_attack': [70210, 70211],
            'interrupt_armor': 3,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'gruhar')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'gruhar')],
            'on_death': [SIGNAL_MAP('boss_down', 'gruhar')],
            'phases': [ph(1, 100, 'reference', 'one phase (' + SCW + ')')],
            'abilities': [
                ab('Kneecap', 80251, 6000, 22000, 'target', 'derived (spell: 1 s cast, 7 s snare) / reference / guess (cadence)', 'Spell4 80251 "Miniboss - Gruh - Kneecap"', jitter=1500),
                ab('Dead Eye', 41899, 9000, 22000, 'random_player', 'derived (spell: a 0.5 m x 40 m line, 2 s cast, tech 4) / reference (follows Kneecap) / guess (cadence)',
                   'Spell4 41899 "Trash - Dead Eye (Pistols)"; the miniboss row for it is not named, the trash pistols spell is the line the guide describes', jitter=1500),
                ab('Debilitating Barrage', 70217, 14000, 26000, 'target', 'derived (spell: a 14 m 60 degree cone, 4.1 s cast, snare) / guess (cadence)',
                   'Spell4 70217 "Miniboss - Quartermaster Gruh - Debilitating Barrage - Base"', jitter=2000),
                ab('Roundhouse', 63673, 20000, 32000, 'self', 'derived (spell: a 10 m circle, 0.4 s cast, knockback, subdue 5 s) / guess (cadence)',
                   'Spell4 63673 "Miniboss - Quartermaster Gruh - Roundhouse"', jitter=2000),
                ab('Fatal Shot', 63677, 16000, 40000, 'random_player', 'derived (spell: 3 s cast + 6 s channel, tech 1.2) / reference (veteran: disarms the group and kills its target unless interrupted) / guess (cadence)',
                   'Spell4 63677 / 63682 "Miniboss - Quartermaster Gruh - Fatal Shot"; the module kills the target when the channel ends uninterrupted', jitter=2000, difficulty=V),
            ],
        },
    }


# Mordechai's phases (laser, then boss, three times; guess: "about 3 times, faster each time")
LASERS = [('L1', 100, 30000, 2000, 'B1'), ('L2', 75, 24000, 1600, 'B2'), ('L3', 45, 20000, 1200, 'B3')]


def mordechai_script():
    mordechai = nv(24489, 24895)
    phases = []
    for i, (lid, below, ms, step, nxt) in enumerate(LASERS):
        phases.append(ph(lid, below, 'reference' if i == 0 else 'reference (about 3 laser phases) / guess (75% and 45%)',
                         'Laser phase ' + str(i + 1) + ': he leaves, the Terraformer fires Molten Torrent crosses ' + str(ms // 1000) + ' s, one every ' + str(step / 1000) + ' s; Molten Gold swells; the centre kills (' + SCW + ')',
                         on_enter=[{'flags': {'invulnerable': True, 'stationary': True}}, {'yell': 322512},
                                   {'signal': mordechai, 'name': 'laser_start', 'data': {'ms': ms, 'step': step}},
                                   {'set_phase_after': ms, 'phase': nxt}]))
    for nxt in ('B1', 'B2', 'B3'):
        phases.append(ph(nxt, 0.0, 'reference', 'Boss phase (entered when the lasers end): Cross Shot, Turret Grenade, Big Bang, the Terraformer overcharge, Vicious Barrage after the second laser phase',
                         on_enter=[{'flags': {'invulnerable': False, 'stationary': False}}, {'signal': mordechai, 'name': 'laser_stop', 'data': {}}, {'threat_reset': True}]))
    boss = ['B1', 'B2', 'B3']
    gold = {'creature': nv(34670, 56758), 'linger_ms': 20500, 'level': LEVEL, 'faction': HOSTILE, 'damage_scale': DAMAGE_SCALE_NORMAL}
    return {
        'module': 'Skullcano.Mordechai',
        'label': 'derived (spells, telegraphs, Moment of Opportunity, texts) / reference (phases, lasers, overcharge, Big Bang, Vicious Barrage) / guess (cadence, laser geometry as crosses in turn, health, phase thresholds)',
        'basis': ('Spell4 "e324 - Mordechai - ..." rows. ' + SCW + ': a laser phase (the X of four beams rotating from the central Terraformer, a lava pit in the middle that kills, '
                  'Gold Swells), then the boss phase; the Terraformer overcharges and blinds whoever faces it, and Mordechai too if he faces it (a Moment of Opportunity); '
                  'after the second laser phase Vicious Barrage. The client has no rotating telegraph, so each beam is a Molten Torrent cross cast in turn by an invisible unit at the Terraformer. ' + TUNING_BASIS),
        'encounter': {
            'tuning': tuning('mordechai'),
            'leash_range': 150.0,
            'auto_attack': [38532, 38536],
            'interrupt_armor': 2,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'mordechai')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'mordechai'), {'despawn': 'turrets'}],
            'on_death': [SIGNAL_MAP('boss_down', 'mordechai'), {'despawn': 'turrets'}],
            'phases': phases,
            'abilities': [
                ab('Molten Gold', 38567, 3000, 9000, 'random_player',
                   'derived (spell 38567: a 3.8 m field, 20 s, damage over time; 42228 snares 3 s on normal and stuns 4 s on veteran) / reference (Gold Swells throughout the laser phases) / guess (cadence)',
                   'Spell4 38725 / 38560 / 38567 "e324 - Mordechai - Molten Gold"; a unit on the player casts the field (the telegraph is at the caster)',
                   phases=['L1', 'L2', 'L3'], jitter=1500, hazard=gold, burst={'count': 2, 'every_ms': 1500}),
                ab('Turret Grenade', 39492, 6000, 11000, 'random_player',
                   'derived (spell: a 3 m circle, 1 s cast + 1.5 s channel) / reference (Turret Grenade) / guess (cadence)',
                   'Spell4 39492 "e324 - Mordechai - Turret Grenade - Auto Attack - Base"; hazard units on players',
                   phases=boss, jitter=1500, hazard={'creature': HAZARD, 'linger_ms': 3200, 'level': LEVEL, 'faction': HOSTILE, 'damage_scale': DAMAGE_SCALE_NORMAL}),
                ab('Big Bang', 39481, 16000, 30000, 'random_player',
                   'derived (spell: Pin, he jumps on the player and stuns 4 s (6 s on veteran); Big Bang 39491 is a 6 m x 65 m line, 3 s cast) / reference (interrupt) / guess (cadence)',
                   'Spell4 39481 / 39491 "e324 - Mordechai - Pin / Big Bang"; ' + SCW, phases=boss, jitter=2000),
                ab('Vicious Barrage', 38465, 22000, 38000, 'self',
                   'derived (spell: a rotating X of 40 m cones, 7 s channel) / reference (after the second laser phase; interrupt) / guess (cadence)',
                   'Spell4 38465 / 38461 "e324 - Mordechai - Vicious Barrage"', phases=['B2', 'B3'], jitter=2000),
                ab('Overcharge', None, 20000, 42000, 'self',
                   'derived (Spell4 39501 Combustion, 63397 Seared Eyes; texts 323047 and 323151) / reference (look away; he is stunned into a Moment of Opportunity if he faces it) / guess (6 s warning, facing within 80 degrees, cadence)',
                   'The module reads who faces the Terraformer when it goes off (Scripts.Skullcano.Mordechai)', phases=boss, jitter=0),
            ],
        },
    }


# --------------------------------------------------------------------------------------
# Kits for adds, hazards and trash (encounters-as-data for the packs)
# --------------------------------------------------------------------------------------

def kit(tid, name, ids, spells, armor=None, note=None, tuning=None, stationary=False, auto=True, invulnerable=False, leash=45.0, events=False):
    """spells: [(name, spell, first, every, target, label)] -> one phase, abilities with guessed cadence."""
    abilities = []
    for s in spells:
        nm, spell, first, every, target, label = s[:6]
        vspell = None
        if isinstance(spell, tuple):  # a creature with one Creature2 row for both difficulties: the veteran spell is looked up when it casts
            spell, vspell = spell
        a = ab(nm, spell, first, every, target, label,
               'Spell4 %s%s; the kit is the guides\' (%s), the cadence is ours' % (json.dumps(spell, separators=(',', ':')), ' (veteran %s)' % vspell if vspell else '', SCW), jitter=1500)
        if vspell:
            a['veteran_spell4_id'] = vspell
        abilities.append(a)
    enc = {'leash_range': leash, 'auto_attack': auto, 'events': events, 'abilities': abilities,
           'phases': [ph(1, 100, 'derived', 'one phase: adds and trash have no thresholds')]}
    if armor is not None:
        enc['interrupt_armor'] = armor
    if stationary:
        enc['stationary'] = True
    if invulnerable:
        enc['on_spawn'] = [{'flags': {'invulnerable': True, 'passive': True}}]
    if tuning:
        enc['tuning'] = tuning
    return {
        'id': tid, 'name': name, 'role': 'trash', 'creature_id': ids, 'source': 'derived',
        'basis': note or ('Creature2 %s; kit from the Spell4 "Trash - ..." rows named for it (derived), assigned by %s' % (json.dumps(ids), SCW)),
        'script': {'label': 'derived (spells) / reference (kit, interrupt armor) / guess (cadence)',
                   'basis': 'Cadences are guesses; casts, telegraphs and cooldowns are the spells\' own', 'encounter': enc},
    }


def trash(tid, name, ids, spells, armor=None, note=None, auto=True):
    spells = [(nm, sp, f, e, t, 'derived (spell, cast, telegraph) / reference (that this mob uses it) / guess (first cast, repeat)') for nm, sp, f, e, t in spells]
    return kit(tid, name, ids, spells, armor=armor, note=note, auto=auto)


JAILOR_ACTIONS = []

TRASH = [
    tugga_totem_kit(), mushroom_kit(), spore_kit(), moodie_kit(), doomcaller_hazard_kit(), razooki_kit(), squirg_kit(),
    trash('grim-blightmask', 'Grim-Grim Blightmask', nv(24499, 24902), [('Blightbrush', 41617, 5000, 15000, 'random_player')], armor=1),
    trash('grim-curseblade', 'Grim-Grim Curseblade', nv(24498, 24901), [('Umbra Slash', 41605, 6000, 14000, 'random_player')], armor=1),
    trash('razorbeak', 'Ravenous Razorbeak', nv(25564, 25565),
          [('Ravenous Rush', 41378, 6000, 16000, 'random_player'), ('Booming Screech', 53188, 12000, 22000, 'self'), ('Ravenous Frenzy', 41390, 20000, 40000, 'self')]),
    trash('grim-hexweaver', 'Grim-Grim Hexweaver', nv(24495, 24900),
          [('Essence Drain', 41394, 5000, 18000, 'target'), ('Necrotic Bolt', 52572, 1500, 3500, 'target')], armor=1),
    trash('grim-doomcaller', 'Grim-Grim Doomcaller', nv(24494, 24899),
          [('Condemnation', 41657, 6000, 16000, 'random_player'), ('Mystical Bolt', 52852, 1500, 3500, 'target')], armor=2),
    trash('chasm-wave', 'Magma Wave', nv(51470, 57188), [('Molten Wave', 52347, 3000, 56000, 'self')], auto=False,
          note='Creature2 51470 / 57188 "e329 - Molten Chasm - Magma Wave": Molten Wave 52347 (six 5 m x 4 m squares, a 60 s channel)'),
    trash('redmoon-jailor', 'Redmoon Jailor', nv(24510, 24908), [('Arcane Bolt', 70196, 2000, 3000, 'target')], armor=2,
          note='Creature2 24510 / 24908; the guide\'s Enslave tether is a script: its prisoners turn on the group when it is pulled and are freed when it dies (Skullcano.Jailor)'),
    trash('redmoon-guardian', 'Redmoon Gold Guardian', nv(24512, 24910), [('Marauder Cleave', 41874, 5000, 13000, 'target')], armor=1),
    trash('redmoon-hoarder', 'Redmoon Gold Hoarder', nv(24514, 24911),
          [('Debilitating Barrage', nv(41847, 63589), 6000, 18000, 'target'), ('Molten Whip', 41885, 12000, 22000, 'random_player')], armor=1),
    trash('redmoon-cannoneer', 'Redmoon Cannoneer', nv(24578, 24913), [('Marauder Mortar', 46782, 5000, 14000, 'random_player')], armor=1),
    trash('redmoon-razortail', 'Redmoon Razortail', nv(25561, 25562), [('Clawing Frenzy', 41717, 4000, 11000, 'target'), ('Pounce', 41720, 8000, 18000, 'random_player')]),
    trash('redmoon-wrestler', 'Redmoon Wrestler', nv(37751, 37752),
          [('Trample', 41770, 8000, 28000, 'target'), ('Pile Driver', 41767, 14000, 20000, 'target')],
          note='Creature2 37751 / 37752; no interrupt armor (the guide says to stun it): Fixation 41769 leads into Trample 41770, here cast at its target'),
    trash('redmoon-crusher', 'Redmoon Crusher', nv(24618, 24920), [('Concussion Blitz', 41753, 5000, 16000, 'random_player'), ('Twinkle Toes', 52661, 10000, 18000, 'target')], armor=1),
    trash('redmoon-furyspitter', 'Redmoon Furyspitter', nv(24580, 24916),
          [('Gold Swell', 41738, 5000, 20000, 'self'), ('Meteor', 52705, 9000, 16000, 'random_player'), ('Firebolt', 52704, 1500, 3500, 'target')], armor=1),
    trash('redmoon-necromancer', 'Redmoon Necromancer', nv(24581, 24919),
          [('Vitae Siphon', 41715, 6000, 20000, 'random_player'), ('Necrotic Bolt', 52572, 1500, 3500, 'target')], armor=2),
    trash('redmoon-sniper', 'Redmoon Sniper', nv(24579, 24914), [('Deadeye', nv(80250, 41752), 6000, 14000, 'random_player'), ('Plasma Shot', 70207, 1500, 3500, 'target')], armor=1),
    trash('flame-crazed-grim', 'Flame-Crazed Grim-Grim', nv(39336, 57126), [('Flame Trail', 41315, 3000, 9000, 'self')],
          note='Creature2 39336 / 57126 "e328 - Lava Tube - Flame-Crazed Grim-Grim": runs at the group and leaves Flame Trail (41316, a circle on the floor, 30 s)'),
    trash('lava-tube-vent', 'Heat Vent', {N: 39161}, [('Heat Vent', (41293, 63697), 4000, 12000, 'self')], auto=False,
          note='Creature2 39161 "e328 - Heat Vent - Lava Tube": a rect 5 m x 15 m, 5.5 s channel; the dodge lesson of the Molten Cavern'),
    trash('lava-tube-cave-in', 'Cave In', {N: 39211}, [('Collapse', (41339, 63698), 3000, 10000, 'random_player')], auto=False,
          note='Creature2 39211 "e328 - Cave In - Lava Tube": a 3.2 m circle on a player, 3 s cast, knockdown'),
    trash('chasm-fissure', 'Volcanic Fissure', nv(51943, 57189), [('Lava Spike', 41332, 3000, 6000, 'random_player')], auto=False,
          note='Creature2 51943 / 57189 "e329 - Molten Chasm - Fissure": Lava Spike (a 2.5 m circle under a player, knockback)'),
    trash('chasm-totem', 'Magma Totem (Molten Chasm)', nv(51380, 51382), [('Magma Plume', 51946, 4000, 9000, 'self')], auto=False,
          note='Creature2 51380 / 51382 "e329 - Magma Totem - Chasm": a Magma Plume cross (10 / 30 coefficient, the heaviest hit of the gauntlet)'),
    trash('chasm-laveka', 'Laveka the Dark-Hearted (Molten Chasm)', nv(24488, 34551), [('Dark Fireball', 31067, 4000, 7000, 'random_player')], auto=False,
          note='Creature2 24488 / 34551 "e329 - Laveka the Dark-Hearted - Flavor": she throws Dark Fireballs at players\' feet from her platform (challenge 839); the fireball is cast from the player\'s position by a unit, see the hazard abilities'),
]
for t in TRASH:
    if t['id'] == 'grim-doomcaller':
        # Conjure Spirits (the walkthrough): two Grim-Grim Spirits (Creature2 39833) from the corpse of the pack's past
        t['script']['encounter']['abilities'].append(
            ab('Conjure Spirits', None, 9000, 34000, 'self',
               'reference (Conjure Spirits, [SCW]; no Spell4 row of that name) / derived (Creature2 39833 "Trash - Grim-Grim Spirit") / guess (two spirits, cadence)',
               'The spirits are spawned by the script', jitter=2000,
               actions=[{'spawn': 39833, 'count': 2, 'radius': 5.0, 'tag': 'spirits', 'attack': True, 'faction': 868, 'level': LEVEL}]))
        t['script']['encounter']['on_death'] = [{'despawn': 'spirits'}]
        t['script']['encounter']['on_reset'] = [{'despawn': 'spirits'}]
    if t['id'] == 'chasm-laveka':
        # Dark Fireball's telegraph is placed at its caster: a unit on the player casts it
        a = t['script']['encounter']['abilities'][0]
        a['hazard'] = {'creature': HAZARD, 'linger_ms': 800, 'level': LEVEL, 'faction': HOSTILE, 'damage_scale': 1.0}
        a['burst'] = {'count': 2, 'every_ms': 1200}
        t['script']['encounter']['stationary'] = True
        t['script']['encounter']['on_spawn'] = [{'flags': {'invulnerable': True}}]


# --------------------------------------------------------------------------------------
# Spawns, doors, entrances
# --------------------------------------------------------------------------------------

def faction_of(creature_id):
    if _row is None:
        return None
    r = _row('Creature2', creature_id)
    f = r and r.get('factionId')
    return f or None


def spawn_entry(sid, creature, name, pos, yaw, basis, source='guess', **extra):
    s = {'id': sid, 'creature_id': creature, 'name': name, 'position': pos, 'yaw': yaw, 'source': source, 'basis': basis}
    s.update(extra)
    return s


PACK_BASIS = ('Composition: ' + SCW + ' (the trash table of docs/dungeons/skullcano.md); the place is a point on the route between the derived anchors named, '
              'members spread on a circle around it (layout guess)')

# (id, centre, members [(creature normal, creature veteran, name, count)], note)
G = {
    'blight': ((24499, 24902, 'Grim-Grim Blightmask'), (24498, 24901, 'Grim-Grim Curseblade')),
    'hex': ((25564, 25565, 'Ravenous Razorbeak'), (24495, 24900, 'Grim-Grim Hexweaver')),
    'doom': ((24494, 24899, 'Grim-Grim Doomcaller'),),
    'jailor': ((24510, 24908, 'Redmoon Jailor'), (24507, 24905, 'Redmoon Prisoner'), (24508, 24906, 'Redmoon Prisoner'), (24509, 24907, 'Redmoon Prisoner')),
    'gold': ((24512, 24910, 'Redmoon Gold Guardian'), (24514, 24911, 'Redmoon Gold Hoarder')),
    'cannon': ((24578, 24913, 'Redmoon Cannoneer'), (25561, 25562, 'Redmoon Razortail'), (25561, 25562, 'Redmoon Razortail')),
    'brawl': ((37751, 37752, 'Redmoon Wrestler'), (24618, 24920, 'Redmoon Crusher'), (24580, 24916, 'Redmoon Furyspitter')),
    'necro': ((24581, 24919, 'Redmoon Necromancer'), (24579, 24914, 'Redmoon Sniper')),
}


def pack_spawns(pid, kind, centre, where, angle=0.0, radius=3.0):
    members = G[kind]
    pts = ring(centre, radius if len(members) > 1 else 0.0, len(members), angle)
    out = []
    for i, (n, v, name) in enumerate(members):
        out.append(spawn_entry('%s-%d' % (pid, i + 1), nv(n, v), name, pts[i], 0,
                               PACK_BASIS + '. ' + where, pack=pid))
    return out


def route(a, b, ts):
    return [lerp(a, b, t) for t in ts]


def trash_spawns():
    s = []
    # Lopp village to Tugga (start 17870 -> Tugga 18090): Grim-Grim territory before the first boss (guess: [SCW])
    for i, (kind, t) in enumerate([('blight', 0.35), ('hex', 0.65)]):
        s += pack_spawns('sk-a%d' % (i + 1), kind, lerp(START, TUGGA, t), 'between the landing (WL17870) and Tugga (WL18090)', 40 * i)
    # Tugga to the Foe Sack camp (18124) to Thunderfoot (18091)
    for i, (kind, t) in enumerate([('doom', 0.3), ('blight', 0.55), ('hex', 0.8)]):
        s += pack_spawns('sk-b%d' % (i + 1), kind, lerp(TUGGA, FOE_CAMP, t), 'between Tugga (WL18090) and the Foe Sack camp (WL18124)', 30 * i)
    for i, (kind, t) in enumerate([('doom', 0.35), ('blight', 0.65), ('hex', 0.9)]):
        s += pack_spawns('sk-c%d' % (i + 1), kind, lerp(FOE_CAMP, THUNDERFOOT, t), 'between the camp (WL18124) and Thunderfoot (WL18091)', 30 * i)
    # Redmoon Central Shipping: five Jailor packs around WL18127 (objective 336 wants 13 prisoners freed)
    for i, p in enumerate(ring(SHIPPING, 95.0, 5, 15)):
        s += pack_spawns('sk-j%d' % (i + 1), 'jailor', p, 'in the Redmoon Central Shipping area (WL18127 r160, objective 336)', 72 * i, 4.0)
    for i, (kind, t) in enumerate([('cannon', 0.3), ('brawl', 0.5)]):
        s += pack_spawns('sk-s%d' % (i + 1), kind, lerp(SHIPPING, OCTOG, t), 'between the shipping area (WL18127) and Octog (WL18092)', 20 * i, 4.0)
    # Redmoon Entrenchment (WL18120 r160): 35 Redmoon kills (objective 334)
    for i, p in enumerate(ring(ENTRENCH, 70.0, 6, 5)):
        s += pack_spawns('sk-e%d' % (i + 1), 'cannon', p, 'in the Redmoon Entrenchment (WL18120 r160, objective 334 counts 35 Redmoon)', 60 * i, 4.0)
    for i, p in enumerate(ring(ENTRENCH, 120.0, 4, 40)):
        s += pack_spawns('sk-f%d' % (i + 1), 'brawl', p, 'in the Redmoon Entrenchment (WL18120 r160)', 90 * i, 4.0)
    for i, p in enumerate(ring(ENTRENCH, 45.0, 3, 20)):
        s += pack_spawns('sk-g%d' % (i + 1), 'necro', p, 'in the Redmoon Entrenchment (WL18120 r160)', 120 * i, 4.0)
    for i, p in enumerate(ring(A(50961), 28.0, 2, 0)):
        s += pack_spawns('sk-h%d' % (i + 1), 'gold', p, 'in the golden cavern (WL50961, objective 333)', 180 * i, 3.0)
    # Between the Entrenchment and the Terraformer cave (anchors 50956-50960 mark the path, QuestDirectionEntry 3958-3965)
    for i, (kind, wl) in enumerate([('necro', 50957), ('brawl', 50959), ('cannon', 50960)]):
        s += pack_spawns('sk-t%d' % (i + 1), kind, A(wl), 'on the path to the Terraformer (WL%d, QuestDirectionEntry 3958-3965)' % wl, 40 * i, 4.0)
    return s


def object_spawns():
    out = []
    objs = [
        # (kind, creature, points, objective, name, what)
        ('sack', 24679, ring(FOE_CAMP, 75.0, 8, 10), 335, 'Grim-Grim Foe Sack', 'e335 "Free captured Lopp" (TG2627)'),
        ('treasure', 24675, [A(50953), A(50954), A(50955), A(50956), A(50957)], 333, 'Gold-Covered Treasure', 'e333 "Gather Shiny Objects of pure gold" (TG2610)'),
        ('console', 25230, [lerp(A(18728), A(25273), 0.0), ring(A(18728), 60.0, 3, 0)[1], ring(A(18728), 60.0, 3, 0)[2]], 365, 'Redmoon Cluster Missile Launch Panel', 'e365 "Hack the Cluster Missile Consoles" (TG2674)'),
    ]
    for kind, creature, points, objective, name, what in objs:
        for i, p in enumerate(points):
            out.append(spawn_entry('sk-obj-%s-%d' % (kind, i + 1), nv(creature, creature), name, p, 0,
                                   'Creature2 %d, objective %d %s: the area is derived (WorldLocation2), the place in it is a derived anchor or a ring point (guess)' % (creature, objective, what),
                                   role='object', objective=objective))
    return out


def path_spawns():
    """Phase 1 (the Molten Chasm, event phase_on succeeded:339) and phase 2 (the Molten Cavern, succeeded:340)."""
    out = []
    # Chasm
    out.append(spawn_entry('sk-chasm-laveka', nv(24488, 34551), 'Laveka the Dark-Hearted', LAVEKA_POINT, 0,
                           'Creature2 24488 / 34551 "e329 - Laveka the Dark-Hearted - Flavor"; she stands on the platform above the field (Creature2 37525 "Laveka Platform"): the place is a derived anchor (WL41179, guess)',
                           role='hazard', phase=1))
    for i, p in enumerate(FLAME_WALL_POINTS):
        out.append(spawn_entry('sk-chasm-wall-%d' % (i + 1), nv(39137, 39191), 'Flame Wall', p, 0,
                               'Creature2 39137 / 39191 "e329 - Flame Wall - Hazard"; Flame Wall 41285 (30 m x 6 m, channel 60 s); it sweeps along the field (script)', role='hazard', phase=1))
    for i, p in enumerate(FISSURE_POINTS):
        out.append(spawn_entry('sk-chasm-fissure-%d' % (i + 1), nv(51943, 57189), 'Volcanic Fissure', p, 0,
                               'Creature2 51943 / 57189 "e329 - Molten Chasm - Fissure"; Lava Spike 41332', role='hazard', phase=1))
    for i, p in enumerate(WAVE_POINTS):
        out.append(spawn_entry('sk-chasm-wave-%d' % (i + 1), nv(51470, 57188), 'Magma Wave', p, 0,
                               'Creature2 51470 / 57188 "e329 - Molten Chasm - Magma Wave"; Molten Wave 52347', role='hazard', phase=1))
    for i, p in enumerate(CHASM_TOTEM_POINTS):
        out.append(spawn_entry('sk-chasm-totem-%d' % (i + 1), nv(51380, 51382), 'Magma Totem', p, 0,
                               'Creature2 51380 / 51382 "e329 - Magma Totem - Chasm"; Magma Plume 51946', role='hazard', phase=1))
    for i, p in enumerate(ESSENCE_POINTS):
        out.append(spawn_entry('sk-chasm-essence-%d' % (i + 1), nv(51861, 51861), 'Primal Fire Essence', p, 0,
                               'Creature2 51861 "e337 - Hearts of Fire": objective 337 counts 7; the seven unassigned anchors WL40815-40821 stand together south of the branch (derived positions, use a guess); a player jumps through one to gather it (a player within 4 m counts: the jump itself is not read)',
                               role='object', objective=337, phase=1))
    # Cavern
    out.append(spawn_entry('sk-cavern-kaskalak', nv(33452, 24788), 'Chief Kaskalak', KASKALAK, 0,
                           'Creature2 33452 / 24788 "e328 - Lava Tube - Chief Kaskalak"; objectives 362 / 820 are anchored at WL18273', role='npc', phase=2))
    for i, p in enumerate(VENT_POINTS):
        out.append(spawn_entry('sk-cavern-vent-%d' % (i + 1), nv(39161, 39161), 'Heat Vent', p, 0,
                               'Creature2 39161 "e328 - Heat Vent - Lava Tube"; Heat Vent 41293', role='hazard', phase=2))
    for i, p in enumerate(CAVE_IN_POINTS):
        out.append(spawn_entry('sk-cavern-cavein-%d' % (i + 1), nv(39211, 39211), 'Cave In', p, 0,
                               'Creature2 39211 "e328 - Cave In - Lava Tube"; Collapse 41339', role='hazard', phase=2))
    for i, p in enumerate(FLAME_CRAZED_POINTS):
        out.append(spawn_entry('sk-cavern-crazed-%d' % (i + 1), nv(39336, 57126), 'Flame-Crazed Grim-Grim', p, 0,
                               'Creature2 39336 / 57126 "e328 - Lava Tube - Flame-Crazed Grim-Grim"', pack='sk-cavern-crazed-%d' % (i + 1), phase=2))
    for i, p in enumerate(LAVA_NODE_POINTS):
        out.append(spawn_entry('sk-cavern-node-%d' % (i + 1), nv(24680, 24921), 'Gold-Infused Lava Node', p, 0,
                               'Creature2 24680 / 24921 "e338 - Gold-infused Lava Node"; objective 338 counts 10; ten of the lava tube\'s unassigned anchors (derived positions, use a guess)',
                               role='object', objective=338, phase=2))
    return out


ROUTES = {
    'cavern': {
        'points': CAVERN_ROUTE, 'provenance': 'guess',
        'basis': 'Chief Kaskalak\'s walk through the Molten Cavern: the unassigned anchors of the lava tube (WL18273 his post, 19563, 19566, 19562, 19572, 19574, 19581, 19582; positions derived, WorldLocation2) in the order that leads from his post to the Redmoon shipping (guess)',
    },
    'chasm_end': {
        'position': CHASM_END, 'provenance': 'guess',
        'basis': 'Where the Molten Chasm ends and the way to the Redmoon Central Shipping begins: the unassigned anchor WL40969 on the line to the Jailors\' area (position derived, use a guess); reaching it finishes objective 329',
    },
}

ENTRANCES = [
    {'kind': 'open_world_portal', 'label': 'Travel to Skullcano (Whitevale)', 'world_id': 51, 'creature_id': 32444,
     'instance_portal_id': 28, 'position': [3383.78, -949.58, -390.75], 'yaw': -62.0, 'source': 'derived',
     'basis': 'NF world DB capture Whitevale.sql line 42258: creature 32444 "Travel to Skullcano - Entrance Unit Boat" (InstancePortal 28, levels 32-35, 45 minutes), area 227, rotation -1.0823 rad'},
    {'kind': 'exit_portal', 'label': 'Leave Skullcano (portal)', 'world_id': 1263, 'creature_id': 40772,
     'instance_portal_id': 43, 'position': [-807.34, -692.7, -457.93], 'yaw': 0.0, 'source': 'guess',
     'basis': 'Creature2 40772 "e148 - Leave Skullcano - Portal" (InstancePortal 43, portal type 3 = exit); behind Mordechai, 20 m west of his anchor WL18093 (guess)'},
    {'kind': 'exit_portal', 'label': 'Leave Skullcano (boat)', 'world_id': 1263, 'creature_id': 32419,
     'instance_portal_id': 27, 'position': [637.22, -997.55, -219.49], 'yaw': 167.7, 'source': 'guess',
     'basis': 'Creature2 32419 "Leave Skullcano - Exit Unit Boat" (InstancePortal 27): the boat at the landing, 5 m from the start WL17870 (guess)'},
]


# --------------------------------------------------------------------------------------
# The public event (148 "No Merrier Place Than Hell")
# --------------------------------------------------------------------------------------

REDMOON = [37751, 24578, 24579, 24580, 24581, 24618, 37752, 24913, 24914, 24916, 24919, 24920, 24512, 24510, 24514, 25561, 24910, 24908, 24911, 25562, 24486, 24894, 24490, 24896]
# Kills that count towards "Kill Enemies" 5345 (designed: the 2017 base-population objective's target group is a
# Soulfrost Canister; every trash kill of the dungeon counts, like Stormtalon's Lair 5343)
EVENT_148 = {
    'id': 148,
    'name': 'No Merrier Place Than Hell (Skullcano, world 1263)',
    'label': ('designed. Objectives, their texts, categories, counts, medal points and target groups are the client tables (derived); the order '
              '(Thunderfoot, a branch, Octog, Mordechai) follows ' + SCW + ' and the anchors. Medals by points like the other dungeons: bosses 3 x 500 = 1500; '
              'optionals 321 Tugga 500, 440 Gruh\'ar 500, six of 300 (333, 334, 335, 336, 365 and the path\'s own 337 or 338) and Kill Enemies 5345 2000 = 4800; '
              'the timer bonus 3203 2500; challenges 300 each: 841, 941-944 and the path\'s 838 or 839 = 1800 (840 has no points in the table). The two paths are worth '
              'the same, so the thresholds do not depend on the branch (guess: bronze = every boss and optional, the launch rule of ' + SCW + '): bronze 6300; '
              'silver 8800 = bronze + the 45-minute bonus; gold 10600 = silver + the challenges. On normal 943 does not open, because only the veteran fight has the Monkey Mines it '
              'wants, and gold is its 300 points less: 10300 (designed; Scripts.Skullcano). The branch (339 Chasm / 340 Cavern) is chosen at random when Thunderfoot dies (the '
              'research does not know how retail chose; guess) and its objectives, the other path\'s challenge failing, follow.'),
    'start': {'kind': 'script'},
    'scope': 'instance',
    'medal': 'points',
    'thresholds': [6300, 8800, 10600],
    'sequence': [[322], [323], [324]],
    'bonus': [321, 333, 334, 335, 336, 365, 440, 3203, 5345, 840, 941, 942, 943, 944],
    'hold_unless_failed': [838, 839, 840, 941, 942, 943, 944],
    'counts': {'3203': 1, '339': 1, '340': 1, '5345': 19},
    'credit': {
        '334': {'kill': REDMOON},
        '335': {'activate': [24679]},
        '333': {'activate': [24675]},
        '365': {'activate': [25230]},
        '338': {'kill': [24680, 24921]},
    },
    'phase_on': [{'phase': 1, 'on': 'succeeded:339'}, {'phase': 2, 'on': 'succeeded:340'}],
    # the tracker shows objectives as the group reaches them (docs/design/designed-values.md, "Revealing per instance")
    'reveal': 'area',
    'at_start': [335],
    'alongside': {'321': [941], '322': [942], '323': [943], '324': [944]},
}


def write_definitions():
    """Event 148 into the dungeons' definitions (other dungeons' entries stay)."""
    path = os.path.join(DATA, 'public_event_dungeons.json')
    doc = json.load(open(path))
    doc['events'] = [e for e in doc['events'] if e['id'] != 148] + [EVENT_148]
    json.dump(canonicalise(doc), open(path, 'w'), indent=2)


def main():
    doc = json.load(open(DOC_PATH))
    scripts = {'tugga': tugga_script(), 'thunderfoot': thunderfoot_script(), 'octog': octog_script(),
               'gruhar': gruhar_script(), 'mordechai': mordechai_script()}
    roles = {'tugga': 'miniboss', 'thunderfoot': 'boss', 'octog': 'boss', 'gruhar': 'miniboss', 'mordechai': 'boss'}
    for e in doc['encounters']:
        e['script'] = scripts[e['id']]
        e['role'] = roles[e['id']]
    doc['trash'] = TRASH

    # Spawns: the bosses and helpers of the research stay (the Kaskalak and Laveka entries move to the paths' phases);
    # the packs, objects and path creatures are written here.
    keep_ids = {'sk-tugga', 'sk-tugga-pot', 'sk-thunderfoot', 'sk-octog', 'sk-hauling-platform', 'sk-gruhar', 'sk-stash',
                'sk-mordechai', 'sk-terraformer', 'sk-exit'}
    keep = [s for s in doc['spawns'] if s['id'] in keep_ids]
    boat = spawn_entry('sk-exit-boat', {N: 32419}, 'Leave Skullcano', [637.22, -997.55, -219.49], 167.7,
                       'Creature2 32419 "Leave Skullcano - Exit Unit Boat" (InstancePortal 27): the boat at the landing, 5 m from the start WL17870, so that a group can leave before the first pull (guess). '
                       'Entity type 14 (portal) with the display of the entrance portal of the Ruins of Kel Voreth (guess).',
                       role='portal', entity_type=14, display_info=22237)
    board = spawn_entry('sk-bounty-board', {N: 24285, V: 24285}, 'Bounty Board', list(START), 167.7,
                        'Creature2 24285 "[SK] Hazardous Jobs Terminal", the only receiver of Inspecting Skullcano Island (Quest2 7598: "Check the Bounty Board on Skullcano Island"), at the quest\'s receiver location WorldLocation2 17870 (derived)',
                        source='derived', role='object')
    spawns = keep + [boat, board] + trash_spawns() + object_spawns() + path_spawns()
    for s in spawns:
        ids = s['creature_id']
        first = (ids.get(N) or ids.get(V)) if isinstance(ids, dict) else ids
        f = faction_of(first)
        if f and 'faction1' not in s:
            s['faction1'] = f
            s['faction2'] = f
        if s['id'] == 'sk-terraformer':
            s['position'] = list(TERRAFORMER)
            s['basis'] = ('Creature2 34647 "e324 - Skullcano Terraformer": the centre of the arena, the unassigned anchor WL26951 of 128 m radius (derived position; that it is the Terraformer\'s is a guess). '
                          + 'The lasers fire from here (Scripts.Skullcano.Mordechai)')
        if s['id'] == 'sk-exit' and 'entity_type' not in s:
            s['entity_type'] = 14
            s['display_info'] = 22237
            s['position'] = [-807.34, -692.7, -457.93]
            s['basis'] += ' Entity type 14 (portal) with the display of the entrance portal of the Ruins of Kel Voreth (guess).'
        if s['id'] == 'sk-tugga':
            s['basis'] += ' Tugga always spawns (reference ' + SCW + ').'
    doc['spawns'] = spawns

    for d in doc['doors']:
        if d['creature_id'] == 32943:
            d['opens_on_objective'] = 323
            d['basis'] = 'Creature2 32943 "e324 - Mordechai Redmoon - Door": closed until Bosun Octog is down (guess: the door stands at the arena entrance, 20 m east of WL18093)'
        if d['creature_id'] in (24695, 24694):
            d['basis'] += ' Closed until Thunderfoot is down; the script opens the door of the chosen path.'
    doc['routes'] = ROUTES
    doc['entrances'] = [e for e in doc['entrances'] if e.get('kind') == 'start'] + ENTRANCES
    doc['lockout'] = {
        'period': 'none', 'source': 'reference',
        'basis': 'Dungeons had no lockout: they could be run repeatedly (rewards were gated by medals and the daily queue bonus, not saves). Killing a boss saves nothing; an instance is bound to the group while it runs and closes empty after 10 minutes (Instances.Rules).',
    }
    doc['medals'] = {
        'event_id': 148, 'source': 'reference', 'timer_minutes': 45,
        'basis': 'Launch medals (' + SCW + '): bronze = all optional objectives; silver = within 45 minutes; gold = silver plus all challenges and no deaths. Implemented as medal "points" in public_event_dungeons.json.',
    }
    notes = [n for n in doc.get('notes', []) if not n.startswith('Level 2')]
    notes.append('Level 2 (docs/research/2026-10-12-skullcano.md): encounter scripts, trash kits, objects, event 148 definition: tools/research/skullcano.py')
    doc['notes'] = notes
    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    write_definitions()
    print('patched skullcano.json: %d spawns, %d kits, %d bosses; wrote public_event_dungeons.json'
          % (len(doc['spawns']), len(doc['trash']), len(doc['encounters'])))


if __name__ == '__main__':
    main()
