#!/usr/bin/env python3
"""Protogames Academy, Level 1 and Level 2 (docs/research/2026-10-12-protogames-academy.md).

Patches apps/bezgelor_data/priv/data/instances/protogames-academy.json (the research pass that
produced the file is docs/dungeons/protogames-academy.md) and writes the dungeon's public event
definition (public_event_dungeons.json, event 667). Every value carries a label:

  derived    from the client tables (the table and row are in the basis)
  reference  from a public guide, an archived database page or a patch note (the URL is in the basis)
  guess      our extrapolation (the reasoning is in the basis)

What the client tables hold and do not hold: Creature2 has no link to its spells, so an ability
belongs to a boss when a Spell4 row's developer text names the encounter ("e4342 - Invulnotron -
...", "e4496 - Gromka - ...", "e4495 - Iruki - ...", "e4497 - Seek-N-Slaughter - ...", "e4498 -
Icebox Mk. 2 - ...", "e4499 - Super-Invulnotron - ...", "e4346 - Room 3 - ..."); casts, telegraphs,
interrupt armor spells and Moments of Opportunity are the spells' own (derived). The order of the
mechanics comes from the wsguides walkthrough (it stops after boss 4) and the patch notes; the
health of every boss comes from archived Jabbithole creature pages (reference); the cadence, first
casts and the geometry of everything but the anchors are not in any table (guess).

    python3 tools/research/protogames_academy.py

Needs the research cache (tools/research/q.py; RESEARCH_CACHE=...) only for the Creature2
factions of new spawns; without it the factions already in the file stay.
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)

ROOT = os.path.join(HERE, '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
DOC_PATH = os.path.join(DATA, 'instances', 'protogames-academy.json')

_main_cache = os.environ.get('RESEARCH_CACHE_FALLBACK', '')  # e.g. the main checkout's cache, from a worktree
if 'RESEARCH_CACHE' not in os.environ and not os.path.isdir(os.path.join(HERE, '.cache')) and os.path.isdir(_main_cache):
    os.environ['RESEARCH_CACHE'] = _main_cache
sys.path.insert(0, HERE)
try:
    from q import row as _row  # noqa: E402
except Exception:  # no research cache: keep the factions already in the file
    _row = None

WF = 'https://wildstar.fandom.com/wiki/'
WG = 'https://wsguides.wordpress.com/eine-seite/dungeon-guides/protogames-academy-level-10/'
JH = 'https://web.archive.org/web/20150417id_/http://www.jabbithole.com/npcs/'  # + slug-472; snapshot 2015-04-17, Drop 4/5
JHE = 'https://web.archive.org/web/20150417173034/http://www.jabbithole.com/public-events/protogames-academy-667'
P0303 = WF + 'Patch_03/03/2015'
P0929 = WF + 'Patch_09/29/2015'
P0330 = WF + 'Patch_03/30/2016'

N = 'normal'
V = 'veteran'


def nv(normal, veteran):
    """A value that differs by difficulty (BezgelorWorld.Script.EncounterSpec resolves it)."""
    return {N: normal, V: veteran}


def ab(name, spell, first, every, target, label, basis, phases=None, jitter=0, hazard=None, burst=None,
       actions=None, difficulty=None, while_casting=False, target_range=None, tracks_target=False, around_m=None):
    a = {'name': name, 'spell4_id': spell, 'first_ms': first, 'every_ms': every, 'jitter_ms': jitter, 'target': target}
    if target_range is not None:
        a['target_range'] = target_range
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
    if while_casting:
        a['while_casting'] = True
    if tracks_target:
        a['tracks_target'] = True
    if around_m is not None:
        a['around_m'] = around_m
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
LEVEL = nv(10, 50)       # scripted adds take their owner's level (the instance is level 10, veteran 50)
HOSTILE = 691            # Creature2 faction of the invisible hazard casters of Kel Voreth (hostile to players)
HAZARD = 56572           # "Suppression Field" invisible unit: a caster that stands where a telegraph must be
# No damage scale on normal: retail footage of the Academy at level 10 matches the client's own damage
# (CreatureLevel, GameFormula 1266) with no scale; the 0.08 of GitHub #169 was tuned for the bot simulator.

# Normal health: archived Jabbithole creature pages (snapshot 2015-04-17, game version Drop 4/5, level 10 Prime Group).
HP = {'invulnotron': 49350, 'gromka': 65690, 'iruki': 65690, 'seek_n_slaughter': 105000, 'icebox': 105000,
      'super_invulnotron': 110000, 'wrathbone': 130690}
HP_PAGE = {'invulnotron': 'invulnotron-471', 'gromka': 'gromka-the-flamewitch-471', 'iruki': 'iruki-boldbeard-471',
           'seek_n_slaughter': 'seek-n-slaughter-472', 'icebox': 'borerbot-472', 'super_invulnotron': 'super-invulnotron-472',
           'wrathbone': 'wrathbone-473'}
# Veteran health: the client's creature formula at level 50 (derived; it gives the normal pages' numbers exactly, and no veteran
# page exists). Until 1.2.13 eight times normal, a guess. place_health.json has the one value that lowers it again.
VET_HP = {'invulnotron': 1200000, 'gromka': 1750000, 'iruki': 1396641, 'seek_n_slaughter': 1396641, 'icebox': 1396641,
          'super_invulnotron': 1620000, 'wrathbone': 2000000}


def tuning(key):
    return {N: {'health': HP[key]}, V: {'health': VET_HP[key]}}


def tuning_basis(key):
    return ('health: normal %s%s (reference, archived Jabbithole creature page, level 10, Group Prime); veteran the client\'s creature formula at level 50 (derived: no veteran page exists); '
            "no damage scale: the client's own damage (reference: retail footage of the Academy at level 10)" % (JH, HP_PAGE[key]))


# --------------------------------------------------------------------------------------
# Anchors (WorldLocation2 rows of world 3173, derived: docs/dungeons/protogames-academy.md)
# --------------------------------------------------------------------------------------

_doc0 = json.load(open(DOC_PATH))
ANCH = {a['world_location_id']: a['position'] for a in _doc0['anchors']}


def A(wl):
    return list(ANCH[wl])


GATHER1 = A(48842)           # Basic Confrontation Zone gather (objective 4490, 4492)
GATHER_GROMKA = A(48843)     # objective 4493: the gather before Gromka's assessment
GATHER2 = A(48846)           # Intermediate Survival Seminar gather (4343, 4491, 4494)
# (a tester on the client: WL48846 hangs 1.4 m above the floor; the ready circle stands from the floor)
SEMINAR_FLOOR = [GATHER2[0], round(GATHER2[1] - 1.4, 2), GATHER2[2]]
GATHER3 = A(48850)           # Mandatory Review Zone: "Meet with Phineas" (4345)
INVULNOTRON = A(50173)
GROMKA = A(48386)            # top end of her room
GROMKA_BOTTOM = A(48385)     # the other end (Teleport 76206 goes here, 76207 to the top)
IRUKI = A(48346)
SEMINAR = A(50174)           # arena of bosses 4-6, radius 49
WRATHBONE = A(50175)         # arena of boss 7, radius 37
EXIT_END = [-15760.69, -904.84, -29638.53]

# --------------------------------------------------------------------------------------
# Hazard helpers
# --------------------------------------------------------------------------------------


def hz(linger, creature=HAZARD):
    # 'owner': the boss's faction, so the hazard spares him (691 is not friendly to the bosses)
    return {'creature': creature, 'linger_ms': linger, 'level': LEVEL, 'faction': 'owner'}


def spawn(creature, count=1, radius=8.0, tag='adds', faction=None, attack=False, at=None, experience=None):
    a = {'spawn': creature, 'tag': tag, 'level': LEVEL}
    if at is not None:
        a['at'] = at
    else:
        a['count'] = count
        a['radius'] = radius
    if faction:
        a['faction'] = faction
    if attack:
        a['attack'] = True
    if experience:
        a['experience'] = experience
    return a


# --------------------------------------------------------------------------------------
# The bosses
# --------------------------------------------------------------------------------------

def invulnotron_script():
    return {
        'module': 'ProtogamesAcademy.Invulnotron',
        'label': 'derived (spells, interrupt armor, Moment of Opportunity) / reference (health, the cycle, 4 interrupts, tether and disarm) / guess (cadence, health thresholds of the cycles, what failing does, veteran)',
        'basis': ('Spell4 "e4342 - Invulnotron - IA Cycle - ..." rows are his kit (derived). ' + WG + ': Shield and Destroy is a 30 s cast that wipes the group unless it is interrupted; '
                  'a successful interrupt gives a 10 s Moment of Opportunity; the second cast pushes back and tethers, the third pushes back and disarms. ' + P0330
                  + ': "requires only 4 interrupts, down from 5" and "will give players more than one chance before eliminating them" (Shielded 76103 gives 3 interrupt armor, so the fourth interrupt gets through). '
                  + tuning_basis('invulnotron')),
        'encounter': {
            'tuning': tuning('invulnotron'),
            'helpers_inherit': True,  # the units it spawns take its difficulty and stats (Zone.ScriptHooks)
            'stationary': True,
            'fixed_facing': True,
            'leash_range': 120.0,
            'auto_attack': nv(True, [80564, 80565]),
            'interrupt_armor': -1,
            'interrupt_armor_recharge': False,
            'moo_spell': 76107,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'invulnotron')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'invulnotron')],
            'on_death': [SIGNAL_MAP('boss_down', 'invulnotron')],
            'phases': [
                ph(1, 100, 'guess', 'One phase: his casts follow each other by time, not by health (a tester\'s review of reference videos, 2026-12-05); which later cast he uses is chosen by his health when it begins (extra.cycle.later)'),
            ],
            'abilities': [
                ab('Disintegrate', 80556, 14000, 18000, 'random_player',
                   'derived (spell: a 80 m x 4 m line, 3 s cast, snare, damage proxy 81711) / guess (cadence) / designed (a unit where the player stood casts it: the warning and the beam lie at the cast\'s target, and nobody could step out of one that goes with them; the beam stays 6 s, the spell names no end)', 'Spell4 80556 "e4342 - Invulnotron - Disintegrate - Base (V)"',
                   jitter=1500, difficulty=V, hazard={**hz(9000), 'own_reach': True}),
                ab('Unstable Energy', 81669, 9000, 15000, 'random_player',
                   'derived (spell: a 2 m circle) / guess (cadence; veteran adds Unstable Energy 71101)', 'Spell4 81669 / 81670 "e4342 - Invulnotron - Unstable Energy (V)"; a unit on the player casts the circle',
                   jitter=1500, difficulty=V, hazard=hz(1500)),
            ],
            'extra': {
                'cycle': {
                    'armor': 3, 'first_ms': 1000, 'repeat_ms': nv(10000, 5000), 'retry_ms': 5000,
                    'fail_share': nv([0.5], [1.0]),
                    'later': {'above_pct': 33, 'above': '2', 'below': '3'},
                    'arena': {'center': [-24360.83, -28943.64], 'toward': [-24400.12, -28977.07], 'along_m': [-50.0, 55.0], 'half_width_m': 20.0},
                    'pushback': {'by_m': 20.0, 'ms': 1400, 'height_m': 10.0},
                    'variants': {
                        '1': {'spell': nv(76101, 81673), 'cast_ms': nv(30000, 25000)},
                        '2': {'spell': nv(76109, 81673), 'cast_ms': nv(30000, 25000), 'pushback': True, 'hold': {'kind': 'anchor', 'aura': 76110, 'creature': 33916}},
                        '3': {'spell': nv(76111, 81673), 'cast_ms': nv(30000, 25000), 'pushback': True, 'hold': {'kind': 'weapon', 'aura': 76112, 'away_m': 16.0}},
                    },
                },
                'basis': ('armor 3: Shielded 76103 (derived). The first cast 1 s after he appears, a plain cast; every later cast begins when the Moment of Opportunity ends '
                          '(10 s, veteran 5 s: Spell4 76107), throws the group back, and tethers above a third of his health (Tether 76110) '
                          'or disarms below it (Subdue 76112); a cast that completes kills everyone; the basic cast 76164 is not used (guess: a tester\'s review of reference videos, '
                          '2026-12-05; the third is that tester\'s estimate). The tether and the Subdue last until removed (derived: Spell4Effects 197107 and 197112, flag 2). '
                          'The tether is measured from a Tether Anchor, Creature2 33916, and the weapon is a Disarmed Weapon, Creature2 60075 (derived: GameFormula 646 and 608 name them); '
                          'destroying the anchor ends the tether and walking to within 2 m of the weapon, which lies 16 m away in any direction, ends the Subdue (guess: ' + WG
                          + ' "destroy your tether", pick the weapon up "by following the white line"). The throw: 20 m further from him over 1.5 s (derived: ForcedMove rows 197103 and 197108, '
                          '20.0 and 1500), 3 m high (guess); always away from him, from where the player stands, and never nearer to him (a tester, 2026-12-06); the players are not knocked down and move again as soon as they land, so the Knockdown 76102 of the encounter\'s spells is not used (a tester\'s review of reference videos, 2026-12-06). Nobody and no weapon lands outside the arena: a rectangle about the Launcher\'s place in the middle of the platform, its long axis towards the ready circle, from 50 m behind the middle to 55 m in front of it and 20 m to either side (guess: where a tester stood on the platform, 2026-12-06, and where the ground rose; the fence itself is not measured). He stands still for the whole fight (a tester, 2026-12-06)'),
            },
        },
    }


_mid = lerp(GROMKA, GROMKA_BOTTOM, 0.5)
_ax = [GROMKA[0] - GROMKA_BOTTOM[0], GROMKA[2] - GROMKA_BOTTOM[2]]
_len = math.hypot(*_ax)
_a = [_ax[0] / _len, _ax[1] / _len]          # along the room, bottom to top
_u = [-_a[1], _a[0]]                         # across it
# The Flame Waves: seven rows across the room, starting on alternate sides (a tester's review of reference videos
# and the row places measured on the client, 2026-12-07: the first row's start and the last's), evenly spaced
# along it, on the floor (between the heights of her two Teleport anchors, which stand on it); each wave walks
# straight across at the speed of Flame Wave (Move) 76222 (100 m in 15 s, derived) for 12.75 s, to the far wall
# (a tester: 12.5 to 13 s), 85 m.
WAVE_FIRST = [-24479.53, -972.9, -28882.72]
WAVE_LAST = [-24411.18, -972.91, -28820.69]
WAVE_ROWS_N = 7
WAVE_RUN = 100 / 15 * 12.75


def _room(p):
    d = [p[0] - GROMKA[0], p[2] - GROMKA[2]]
    return d[0] * _a[0] + d[1] * _a[1], d[0] * _u[0] + d[1] * _u[1]


def wave_rows():
    (a1, l1), (a7, l7) = _room(WAVE_FIRST), _room(WAVE_LAST)
    side, lateral = math.copysign(1, l1), (abs(l1) + abs(l7)) / 2
    rows = []
    for k in range(WAVE_ROWS_N):
        along = a1 + k * (a7 - a1) / (WAVE_ROWS_N - 1)
        across = side * lateral * (1 if k % 2 == 0 else -1)
        floor = round(GROMKA[1] + (GROMKA_BOTTOM[1] - GROMKA[1]) * -along / _len, 2)
        at = [round(GROMKA[0] + along * _a[0] + across * _u[0], 2), floor, round(GROMKA[2] + along * _a[1] + across * _u[1], 2)]
        go = -math.copysign(1, across)
        rows.append({'at': at, 'to': [round(at[0] + go * _u[0] * WAVE_RUN, 2), at[1], round(at[2] + go * _u[1] * WAVE_RUN, 2)]})
    return rows


def wave():
    return {'creature': 67620, 'rows': wave_rows(), 'level': LEVEL, 'faction': 1322}


def gromka_script():
    totems = lambda n: [spawn(nv(67609, 71320), count=n, radius=10.0, tag='totems', faction=1322)]  # noqa: E731
    despawn = [{'despawn': t} for t in ('totems', 'waves')]
    # Gromka's eight Fire Totems, placed on the client by a tester with /c script mark (2026-12-07): where each
    # stands, how it faces at first and which way it turns (left: anticlockwise from above).
    totem_places = [
        {'at': [-24488.69, -974.63, -28873.34], 'yaw': 0.63, 'spin': 'left'},
        {'at': [-24515.18, -974.61, -28841.04], 'yaw': -1.822, 'spin': 'left'},  # (10 degrees clockwise of its stage 3 mark: its flame came too close to the ready circle)
        {'at': [-24485.51, -974.07, -28840.95], 'yaw': -2.961, 'spin': 'left'},
        {'at': [-24450.41, -974.14, -28843.45], 'yaw': -2.593, 'spin': 'left'},
        {'at': [-24481.98, -974.46, -28811.28], 'yaw': -2.654, 'spin': 'right'},
        {'at': [-24446.32, -974.71, -28783.54], 'yaw': 1.005, 'spin': 'right'},
        {'at': [-24448.4, -974.31, -28811.46], 'yaw': -0.282, 'spin': 'left'},
        {'at': [-24418.82, -974.71, -28808.88], 'yaw': -0.731, 'spin': 'left'},
    ]
    # How the six of stage 3 face (they do not turn), by place: marked on the client by a tester with /c script mark
    # (2026-12-07); the top right one (5) faces as in stage 1.
    p3_yaws = {1: -1.647, 2: -3.134, 3: 3.124, 6: -0.628, 7: -1.975}
    return {
        'module': 'ProtogamesAcademy.Gromka',
        'label': 'derived (spells, telegraphs, teleport anchors, interrupt armor) / reference (health, the three stages, totems and waves) / guess (cadence, stage thresholds)',
        'basis': ('Spell4 "e4496 - Gromka - ..." rows (derived). ' + WG + ': Shield and Destroy (35 s, interrupt armor 3, a 5 s Moment of Opportunity); the fight starts with Fire Totems spinning cones, then she teleports to the other '
                  'end with red Flame Waves crossing the room, then both at once. ' + P0303 + ' and ' + P0929 + ': totems no longer rotate in the final phase and Flame Waves come slightly less often. '
                  + tuning_basis('gromka')),
        'encounter': {
            'tuning': tuning('gromka'),
            'helpers_inherit': True,  # the units it spawns take its difficulty and stats (Zone.ScriptHooks)
            'leash_range': 150.0,
            'auto_attack': [76199, 76200],
            'stationary': True,
            'interrupt_armor': -1,
            'interrupt_armor_recharge': False,
            'moo_spell': 76204,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'gromka')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'gromka')] + despawn,
            'on_death': [SIGNAL_MAP('boss_down', 'gromka')] + despawn,
            'phases': [
                ph(1, 100, 'reference', 'Fire Totems with spinning cones; Shield and Destroy from the first second (' + WG + ')'),
                ph(2, 66, 'reference (the stage) / guess (66%)', 'She teleports to the opposite end; Flame Waves from both sides; Shield and Destroy again (' + WG + ')',
                   on_enter=[{'despawn': 'totems'}]),
                ph(3, 33, 'reference (the stage) / guess (33%)', 'She teleports back; six of the totems and the waves together; the totems no longer rotate (' + P0929 + '; six: a tester\'s review of reference videos, 2026-12-07)'),
            ],
            'abilities': [
                # (no Firebolt Volley, 76199 cast as an ability between her casts: it is her swing, and a tester saw her swing
                # only after an interrupt and only beside a player; cast on a timer, it struck players across her room and
                # before her first cast, 2026-12-08)
                ab('Demon\'s Step', 82164, 12000, 30000, 'random_player',
                   'derived (spell: 8 m circle, 3 s cast, dmg magic 2.5, forced move; veteran) / guess (cadence; the Demon\'s Step units 71446 / Inferno 71906 are not built) / designed (the fire it leaves, 82114, 1 s apart, names no end: it lies until the next one is thrown, 30 s)',
                   'Spell4 82164 "e4496 - Gromka - Demon\'s Step - Base"', phases=[2, 3], jitter=2000, difficulty=V,
                   hazard={**hz(30000), 'leaves': {'spell4_id': 82114, 'after_ms': 3000, 'every_ms': 1000}}),
            ],
            'extra': {
                'cycle': {
                    'armor': 3, 'first_ms': 1000, 'gap_ms': 3000, 'retry_ms': 5000, 'fail_share': nv([0.5], [1.0]),
                    'variants': {
                        '1': {'spell': nv(76201, 81963), 'cast_ms': nv(35000, 10000)},
                        '2': {'spell': nv(76201, 81963), 'cast_ms': nv(35000, 10000)},
                        '3': {'spell': nv(76201, 81963), 'cast_ms': nv(35000, 10000)},
                    },
                    'dispel': 76203,
                    'face': [-24462.77, -974.41, -28831.55],
                },
                'stages': {
                    '1': {'totems': totem_places, 'spin': True, 'spot': 'top'},
                    '2': {'totems': 0, 'waves': {'every_ms': 3800}, 'spot': 'bottom'},
                    '3': {'totems': [dict(t, yaw=p3_yaws.get(i, t['yaw'])) for i, t in enumerate(totem_places) if i not in (0, 4)], 'spin': False, 'waves': {'every_ms': 3800}, 'spot': 'top'},
                },
                'teleport': {'top': 76207, 'bottom': 76206},
                'spin': {'turns': nv(0.3202, 1.5), 'ms': nv(29000, 60000)},
                'wave': wave(),
                'teleport_at': {'bottom': [-24513.94, -974.71, -28865.23]},
                'opening_ms': 8000,
                'attack_range': 5.0,
                'basis': "she teleports by casting Teleport (Top) 76207 and (Bottom) 76206, whose WorldLocations 48386 and 48385 are the two ends of her room (derived), and lands at the bottom where a tester saw her stand, 4.5 m from 48385 (teleport_at, a tester 2026-12-07); an interrupt that gets through ends the shield with her Dispel 76203 (derived: SpellForceRemove of Shielded 76202) and takes away that cast's totems and waves (a tester, 2026-12-07); she auto-attacks only after an interrupt, never before her first cast (a tester, 2026-12-07); a Shield and Destroy that completes kills everyone (guess: a tester's review of reference videos); the totems hold their Flamethrower (76209, damage every 0.5 s until removed) on and turn all the time (derived: its proxy Random Spin 76210 picks Spin Left 76211 or Spin Right 76212 at 50 / 50; tester: constantly); on normal they turn 0.3202 of a turn in 29 s (a tester's marking on the client, 2026-12-07: the top left totem, which turns from the pull, at 2.012 rad, 115 degrees, past its first facing 20 s into her first cast bar, 29 s after the totems light as her opening line begins (the line's 8 s, then her cast 1 s after the pull); 34% slower than the 3 turns in 180 s of the ForcedMove rows' dataBits08 and dataBits03 read as turns in ms); on veteran 1.5 turns in 60 s, that reading (derived; the reading of dataBits08 as whole turns is ours: the housing Proto Hazard crosses, a half turn in 6 s, and Gloomclaw's beams, a quarter turn in 2 s, fit it); the script casts the cone again and turns each totem a step every 0.5 s (designed); in the last stage the totems no longer turn (reference: https://wildstar.fandom.com/wiki/Patch_09/29/2015; a tester's review of reference videos, 2026-12-07); eight totems stand in fixed places, two at each side of the room's bottom, middle and top and two on its axis between, each facing as placed and turning anticlockwise from above but the two on the right of the middle and of the top as seen from the bottom end, which turn clockwise (a tester's placing on the client with /c script mark, 2026-12-07); in stage 3 the same but for the bottom left and middle right ones, six (a tester's review of reference videos, 2026-12-07), each facing as a tester marked it on the client but the top right one, which faces as in stage 1 (2026-12-07); the bottom right one faces at the start of stage 1 10 degrees clockwise of its stage 3 mark (a tester, 2026-12-07: it stood too far anticlockwise, and at the mark its flame came a little too close to the ready circle); the Flame Waves come in stages 2 and 3 from the moment she begins her Teleport until the stage's Shield and Destroy ends: seven rows across the room, 15.4 m apart along it and starting on alternate sides 34.6 m from its axis, each send a wave every 3.8 s straight across (20% more often than the 4.75 s first read off the reference videos: a tester on the client, 2026-12-07) (a tester's review of reference videos and the row places measured on the client, 2026-12-07: the first row's start at -24479.53, -972.9, -28882.72, the last's at -24411.18, -972.91, -28820.69; 4.5 to 5 s between the waves of a row, at most three in a row at once, none crossing another; the same in stage 3, though https://wildstar.fandom.com/wiki/Patch_09/29/2015 has them slightly less often, guess); a wave walks at the speed of Flame Wave (Move) 76222, 100 m in 15 s (derived), for 12.75 s, 85 m, to the far wall (a tester: 12.5 to 13 s), and is gone; it stands on the floor, at a height between those of her two Teleport anchors, as the field reaches 0.5 m up and down (TelegraphDamage 14068; derived); health thresholds 66% and 33% (guess); the first time she appears she waits for Phineas's line as her assessment opens to end (CommunicatorMessages 7439, \"... there's a new challenge: Don't stand in the red!\", played as her objective 4496 opens) before she attacks the nearest player, unless someone strikes her or comes within her aggro range first, her totems lit and turning from the line's start (a tester on the client, 2026-12-07; opening_ms, the line's 8 s, is a guess: no table gives a voice-over's length); for each Shield and Destroy she turns to the middle of her room and holds that facing, wherever her Teleport left her (cycle face: the middle wave row's midpoint, on the room's axis, derived from the measured rows; a tester on the client, 2026-12-08); her swings (76199, 76200) reach 5 m, not their Spell4's max range of 200 m, a nominal one: with it she struck players across her room whom she does not chase (a tester on the client, 2026-12-07; the 5 m, the reach of a creature's melee swing, is a guess)",
            },
        },
    }


def totem_kit():
    return kit('fire-totem', 'Fire Totem', nv(67609, 71320), [],
               tuning={N: {'health': 40000}, V: {'health': 320000}},
               stationary=True, auto=False, invulnerable=True, untargetable=True,
               note='Creature2 67609 / 71320 "e4496 - Room 1 - Boss 2 - Fire Totem": invulnerable and untargetable, so a cast at Gromka is not spent on a totem in between (guess: the guide never has the group attack it; a tester, 2026-12-07); it holds Flamethrower 76209 (a 22 m 35 degree cone, derived) '
               'on and Gromka turns it all the time, and holds it still once it no longer rotates (' + P0929 + '); ' + WG + '; veteran 4931 "Demon\'s Stepping Stones" wants Demon\'s Step to hit the totem (not built)')


def iruki_script():
    # One set (Annihilate, then Meteor Fire and Shield and Destroy together) at 66% and at 33%; the script casts all of
    # it (`Scripts.ProtogamesAcademy.Iruki`), so he has no abilities on a timer.
    return {
        'module': 'ProtogamesAcademy.Iruki',
        'label': "derived (spells, telegraphs, interrupt armor, Moment of Opportunity, donut casts, Meteor Fire's chain) / reference (health, Annihilate, Meteor Fire, Shield and Destroy) / guess (the order and thresholds, the safe places, the timings: a tester's review of reference videos, 2026-12-08)",
        'basis': ('Spell4 "e4495 - Iruki -..." rows (derived). https://wsguides.wordpress.com/eine-seite/dungeon-guides/protogames-academy-level-10/: Annihilate shields him and a safe bubble appears while the rest of the room fills red and wipes everyone outside; Meteor Fire follows each player, then stays and lands; Shield and Destroy 15 s, interrupt armor 2. '
                  + tuning_basis('iruki')),
        'encounter': {
            'tuning': tuning('iruki'),
            'helpers_inherit': True,  # the units it spawns take its difficulty and stats (Zone.ScriptHooks)
            'leash_range': 120.0,
            'stationary': True,
            'auto_attack': nv([76263], [82273]),
            'interrupt_armor': -1,
            'interrupt_armor_recharge': False,
            'moo_spell': 76303,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'iruki')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'iruki')],
            'on_death': [SIGNAL_MAP('boss_down', 'iruki')],
            'phases': [
                ph(1, 100, 'guess', "Energy Bolt only, no mechanics, until 66% (guess: a tester's review of reference videos and stopwatch timings, 2026-12-08)"),
                ph(2, 66, 'guess', "Annihilate, then Meteor Fire and Shield and Destroy together (guess: a tester's review of reference videos and stopwatch timings, 2026-12-08; the order agrees with https://wsguides.wordpress.com/eine-seite/dungeon-guides/protogames-academy-level-10/)"),
                ph(3, 33, 'guess', "the same set once more, then Energy Bolt only until he dies (guess: a tester's review of reference videos and stopwatch timings, 2026-12-08)"),
            ],
            'abilities': [],
            'extra': {
                'cycle': {
                    'armor': 2,
                    'first_ms': 3000,
                    'gap_ms': 4000,
                    'retry_ms': 6000,
                    'fail_share': nv([0.5], [1.0]),
                    'dispel': 76302,
                    'variants': {'1': {'spell': nv(76300, 82272), 'cast_ms': nv(15000, 8000)}},
                },
                'annihilate': {
                    'anchor': 67690,
                    'radius': 10.0,
                    'spell': nv(76328, 82235),
                    'cast_ms': nv(10000, 20000),
                    'spots': [[-24400.12, -974.67, -28977.07], [-24323.63, -974.33, -28909.0]],
                },
                'meteor_fire': {
                    'creature': 67838,
                    'spell': 76269,
                    'field_spell': 76271,
                    'damage_spell': 76532,
                    'targets': 5,
                    'range': 200.0,
                    'radius': 6.0,
                    'cast_after_ms': 600,
                    'follow_ms': 5500,
                    'drop_ms': 2750,
                    'field_ms': 20000,
                    'tick_ms': 1000,
                    'level': LEVEL,
                    'faction': HOSTILE,
                },
                'basis': "Annihilate: the ring telegraph (76328: ring 10-135 m, 10 s) around a Donut Anchor (Creature2 67690) at one of two places chosen at random, each about 51 m from him: his ready circle (WL48842, a stand-in until the near place is marked) and the far place a tester marked on the client with /c script mark (2026-12-08); whoever is outside the 10 m hole when the cast ends loses all health (https://wsguides.wordpress.com/eine-seite/dungeon-guides/protogames-academy-level-10/). 10 s both times (guess: tester's stopwatch; derived: 76328 is the 10 s donut row). Meteor Fire: once per Annihilate, as it ends, on up to five players within 200 m (derived: 76268 selects 5 targets, range 200 m); a unit casts the 6 m circle (76269, 5 s) at each player, and it stops 5.5 s after the start (guess: tester's stopwatch; the first 0.6 s stands in for the boss's 0.7 s selection cast 76268, which he cannot cast while he casts Shield and Destroy); the meteor lands 2.75 s later (guess: tester's stopwatch; no client value) and the ground hurts whoever stands in it with 76532 every 1 s for 20 s (derived: 76271 lasts 20 s, 76278 proxies 76532 every 1,000 ms; tester: 20 s). The circle is cast at the player: TelegraphDamage 14078 has no 0x1000 or 0x4000, so the client places it on the cast's primary target and moves it with them (derived: docs/research/2026-10-13-telegraph-rows.md); a unit moved after the player from the server lagged (a tester, 2026-12-08). At 5.5 s its caster goes, 0.1 s before the 5 s cast that began at 0.6 s would complete (designed: its own chain would land on the player and follow them), and a field unit where the player stands casts 76271 on itself. A set begins on his auto-attack's beat: Annihilate takes the place of his next swing (guess: a tester's review of reference videos, 2026-12-08). A completed Shield and Destroy takes half of every player's maximum health on normal, not reduced by armor (reference: a tester's reading of a retail recording, 2026-12-09: a level 10 Warrior lost 2,025, about half his health, to Invulnotron's), and kills on veteran (derived: the veteran casts 81673, 81963 and 82272 deal 500% / 200% / 200% of maximum health). Veteran is not reviewed: it runs the normal Meteor Fire. He does not move for the whole fight (guess: a tester's review of reference videos, 2026-12-08): Energy Bolt, his only attack, reaches 200 m (derived: Spell4 76263). On an interrupt he casts Dispel 76302 on himself, which takes Shielded 76301, the aura 76300 and 82272 proxy (derived: Spell4Effects, the same pair as Gromka's 76202 and 76203).",
            },
        },
    }


def seek_script():
    # (the middle of the room, his spawn point: WorldLocation 50174, the arena anchor of objective 4497)
    bombs = [spawn(nv(67724, 71204), tag='bombs', faction=233, attack=True, experience=3, at=[-19777.14, -946.84, -29457.42]), {'story_panel': 634999}]
    return {
        'module': 'ProtogamesAcademy.SeekNSlaughter',
        'label': 'derived (spells, telegraphs, interrupt armor of Barrage, Bomb-O-Tron) / reference (health, Barrage, the circle, Bomb-O-Tron) / guess (cadence, interrupt armor outside Barrage)',
        'basis': ('Spell4 "e4497 - Seek-N-Slaughter - ..." rows (derived). ' + WG + ': a tank-and-spank with Barrage (8 s, interrupt armor 2, aimed at the tank), a red circle that fills twice on one player, '
                  'and Bomb-O-Tron adds that explode unless they are cleaved down; objective 4497 "Defeat Seek-N-Slaughter and destroy Bomb-O-Tron". ' + tuning_basis('seek_n_slaughter')),
        'encounter': {
            'tuning': tuning('seek_n_slaughter'),
            'helpers_inherit': True,  # the units it spawns take its difficulty and stats (Zone.ScriptHooks)
            'leash_range': 80.0,
            'auto_attack': nv([76176, 76177], [76343, 76344]),
            'interrupt_armor': -1,
            'interrupt_armor_recharge': False,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'seek_n_slaughter')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'seek_n_slaughter'), {'despawn': 'bombs'}],
            'on_death': [SIGNAL_MAP('boss_down', 'seek_n_slaughter'), {'despawn': 'bombs'}],
            'phases': [ph(1, 100, 'reference', 'one phase: tank and spank with Barrage, the circle and the bombs (' + WG + ')')],
            'abilities': [
                ab('Barrage', nv(76262, 81647), 15000, None, 'target',
                   'derived (spell 76262: 8 s cast; veteran 81647 Shredding Barrage: a 4 m x 30 m line, 4.5 s channel) / reference (interrupt armor 2, aimed at the tank; cadence: the tester\'s reference videos, 2026-12-09, the first 15 s into the fight, the next 25 s after the cast finishes or from the moment his Moment of Opportunity starts)',
                   'Spell4 76262 / 81647 "e4497 - Seek-N-Slaughter - Barrage"; the module opens 2 interrupt armor for the cast only and schedules the next one (extra.barrage_every_ms)'),
                ab('Homing Missile', nv(76282, 81702), 10000, 25000, 'random_player',
                   'derived (spell 76282: a 5 m circle, 6 s cast, filled twice; veteran 81702: 12 m, 3.5 s) / reference (one player gets a filling circle, anyone alive in the group within the spell\'s 60 m maxRange (target_range: spell; the tester, 2026-12-09); cadence: the tester\'s reference videos, 2026-12-09, the first 10 s into the fight, then every 25 s)',
                   'Spell4 76282 / 76287 / 76304 "e4497 - Seek-N-Slaughter - Missile"; a unit casts the circle at the player (TelegraphDamage 14093 / 15325 has neither 0x1000 nor 0x4000, so the client places it by its targetTypeFlags 2 on the cast\'s primary target), so it goes where they go and its chain hurts whoever stands within 5 m of them when it fills: the player carries it out of the group (tester\'s checklist, 2026-12-05)',
                   hazard={**hz(nv(6500, 4000)), 'cast_at': 'player'}, target_range='spell'),
                ab('Spawn Battlebot', None, 3600000, None, 'self',
                   'derived (Spell4 76345 "Spawn Battlebot": summon c67724 Bomb-O-Tron, one) / reference (the tester\'s reference videos, 2026-12-09: one bomb in place of a swing at 75%, 50% and 25% of his health, not on a timer; veteran as normal for now) / derived (where it lands: the middle of the room, where he first appears, his spawn point WorldLocation 50174, the arena anchor of objective 4497; the tester, 2026-12-09: "on top of where the boss initially spawns") / reference (the tester, 2026-12-09: each time a bomb appears the warning "Destroy the $(creature=67724) before it detonates!", LocalizedText 634999) / guess (how it shows: an Urgent story panel for 5 s, as a dungeon boss\'s warning in StoryPanel 2073; no StoryPanel row carries this line, so it is sent as a custom panel)',
                   'The bombs are spawned by the script (Creature2 67724 / 71204); its first_ms is an hour: it never starts by itself, the module starts it at each threshold of extra.bomb_at_health; each bomb explodes 20 s later unless killed (the kit below)', actions=bombs),
            ],
            'extra': {
                'barrage_armor': 2, 'barrage_every_ms': 25000, 'barrage_ms': nv(8200, 5400), 'bomb_at_health': [75, 50, 25],
                'basis': 'interrupt armor 2 only while Barrage is cast (reference: "Interrupt Armor: 2", "only interruptable during Barrage"); barrage_every_ms: the next Barrage 25 s after the cast finishes or from the moment his Moment of Opportunity starts (the tester\'s reference videos, 2026-12-09); the rest of the time none can be broken (infinite), like Octog\'s Shred (Skullcano); bomb_at_health: the health percentages at which he puts down a Bomb-O-Tron in place of a swing (the tester\'s reference videos, 2026-12-09); he appears out of combat, every time, and waits for an ordinary pull (the tester\'s reference videos, 2026-12-09)',
            },
        },
    }


def bomb_kit():
    k = bomb_kit_rows()
    # Killed, it fades away at once with no death animation and leaves no body (the tester's reference videos, 2026-12-09).
    enc = k['script']['encounter']
    k['script']['encounter'] = {**{key: v for key, v in enc.items() if key != 'abilities'}, 'on_death': [{'despawn': 'self'}], 'abilities': enc['abilities']}
    # Its circle is not drawn, only the cast bar shows: TelegraphDamage 14112 has telegraphDamageFlags 0x4000, so the
    # client draws it only at a TelegraphPositions entry the server sends (the tester's reference videos, 2026-12-09).
    # On veteran it has a Short Fuse instead of the Explosion's cast (Scripts.ProtogamesAcademy.BombOTron).
    k['script'] = {'module': 'ProtogamesAcademy.BombOTron', **k['script']}
    explosion = k['script']['encounter']['abilities'][0]
    k['script']['encounter']['abilities'][0] = {
        'name': explosion['name'], 'difficulty': 'normal',
        **{key: v for key, v in explosion.items() if key not in ('name', 'label', 'basis')},
        'draw_telegraphs': False,
        'label': explosion['label'] + '; its circle is not drawn, only the cast bar shows (draw_telegraphs: TelegraphDamage 14112 has telegraphDamageFlags 0x4000, so the client draws it only at a TelegraphPositions entry the server sends; the tester\'s reference videos, 2026-12-09: no circle on the ground, players go to the bomb to kill it)',
        'basis': explosion['basis'],
    }
    return k


def bomb_kit_rows():
    return kit('bomb-o-tron', 'Bomb-O-Tron', nv(67724, 71204),
               [('Explosion', 76342, 200, None, 'self',
                 'derived (spell 76342: a 200 m circle, 20 s cast, 0.75 tech, knockdown 2 s, despawns it) / reference (explodes unless killed) / guess (that the fuse starts at once; veteran: Short Fuse instead, by the module)')],
               tuning={N: {'health': 9721}, V: {'health': 160000}},
               stationary=True, auto=False,
               note='Creature2 67724 / 71204 "e4497 - Seek-N-Slaughter - Bomb"; health the client\'s creature formula (derived; the group must kill it inside 20 s); challenge 4517 (normal) fails when one goes off, 4933 (veteran) when one stands for 18 s; veteran: Short Fuse 81663 burns 3.3% of its health a second and it explodes (81665) when destroyed (ProtogamesAcademy.BombOTron); killed, it fades away at once with no death animation and leaves no body (on_death despawn: the tester\'s reference videos, 2026-12-09)')


# Icebox Mk. 2's Frost Machine: why each value of `extra.frost_machine` is what it is.
ICEBOX_EXTRA_BASIS = "one Frost Machine (Creature2 67738 / 71207) stands in the arena from when he appears and casts Frost Blast from 18 s after the pull (first_ms) until he dies; each cast leaves one quadrant safe and hits the other three; the next cast starts as the aura of the last one ends (gap_ms 0: 10 s cast, 10 s aura, a 20 s cycle), toward a quadrant chosen at random but never the last one (a tester's review of reference videos, 2026-12-05, 2026-12-08 and 2026-12-09, of the fight as it was after an update: the older footage had a 10 s pause). mechs: three Melee Mechs (Creature2 68242 / 71208) come out of the machine as each cast begins, from the second cast on (from_cast); a wave is skipped while a mech of an earlier wave lives, and after 3 skipped waves in the fight (chances) every wave comes, alive or not, until a wipe or his death (tester, 2026-12-09). alert_text: \"Beware! The Frost Machine has activated!\" (text 635000, derived: the client's text) as each cast begins, in the client's warning panel, a themed frame with a warning symbol (tester, 2026-12-09; sent as ServerStoryPanelCustomShow of the urgent type, 5 s: designed, no table we have names the panel for this text). lines: Phineas A. Rotostar (Creature2 68342) says 642039 \"The contestants are up against another dangerous area!\" at the first cast, and from the second cast 642041 (\"These new challengers are extra deadly...\") and 642040 (\"Additional enemies can target anyone...\") in turn every 7 casts: casts 2, 9, 16... (tester, 2026-12-09; the texts are the client's, derived). The machine appears with him (the map script's phase 5 spawn) and first casts 18 s after the pull (tester, 2026-12-09; it was at 90% of his health before). Frost Blast is the client's normal row 79253 (derived: \"Frost Blast - Base - Normal\", a 10 s cast; veteran 79254, 5 s) whose telegraph TelegraphDamage 14208 is a Pie (shape 5, 90 m, 90 degrees), which takes everything within 90 m but the 90 degree wedge the caster faces (NexusForever's hit test for the shape, ours too): a 270 degree attack whose safe quadrant is the way the machine faces; as the cast ends it proxies the Frost Blast Aura 76576 (aura_ms: its 10 s duration, with its own cast bar; aura_telegraphs: its Pie 14164 and 8 m circle 14207; tick_ms: its tickTime, 1 s). The frost is a field: every second of the aura, whoever stands in its telegraphs then takes damage_spell, 77408 \"Frost Machine - Damage\" (derived: an instant hit at the primary target, physical 2.0; the aura's own row is magic 2.0), cast by the machine, the first as the cast ends (designed: the script's, because the spell pipeline makes the aura's periodic row a damage over time on whoever stood in it as it began; Scripts.ProtogamesAcademy.Icebox). The Frost Blast cast spares every player and keeps its aura open for its 10 s (keep_aura_open), so the aura shows, telegraphs and all, and hurts nobody. The rows 79255 / 79256 (\"Frost Blast - 180 / 270\", proxies 76593 / 76594, damage 77408) are marked [UNUSED] and their telegraphs are rings (65-90 m, 21.5-35 m, 36.5-50 m), not wedges, so they are not used (derived). at: the middle of the arena, WorldLocation2 50174 (r 48.7) of objective 4498, where he also appears (guess: the tester did not give its place, and found ours right on the client, 2026-12-09; the four quadrants then split the arena; place it with /c script mark). safe_yaw_degrees: the machine faces between the world axes, yaw 45 / 135 / 225 / 315 degrees (yaw 0 faces -Z) (a tester on the client, 2026-12-09: the world's axes were 45 degrees off; nothing in the data orients the room's quadrants). The machine cannot be attacked and attacks nobody (guess: it casts until he dies). The mechs stand 4 m from it (guess)."


def icebox_script():
    return {
        'module': 'ProtogamesAcademy.Icebox',
        'label': 'derived (spells, telegraphs, Frost Machine, Melee Mechs) / reference (health, challenges) / guess (the fight as a tester read it from reference videos, 2026-12-05, 2026-12-08 and 2026-12-09; the Blast cadence, where the machine stands and how its quadrants lie are ours)',
        'basis': ('Spell4 "e4498 - Icebox Mk. 2 - ..." rows (derived). The walkthrough ' + WG + ' stops after Seek-N-Slaughter (its Icebox text is a copy of the Barrage text, interrupt armor 2). Client objective texts: "Defeat the '
                  'Icebox Mk. 2" and the challenge "without anyone being hit by the Frost Machine" (4518), "never more than 6 Melee Mechs" (4934). The archived Jabbithole page calls the boss Borerbot. '
                  + tuning_basis('icebox')),
        'encounter': {
            'tuning': tuning('icebox'),
            'helpers_inherit': True,  # the units it spawns take its difficulty and stats (Zone.ScriptHooks)
            'leash_range': 80.0,
            'auto_attack': [76533, 76534],
            'interrupt_armor': -1,
            'interrupt_armor_recharge': False,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'icebox')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'icebox')] + [{'despawn': 'mechs'}],
            'on_death': [SIGNAL_MAP('boss_down', 'icebox')] + [{'despawn': 'mechs'}],
            'phases': [
                ph(1, 100, 'guess', "the whole fight: melee swings and Blast; the Frost Machine is the script's, from 18 s after the pull (a tester's review of reference videos, 2026-12-05 and 2026-12-09)"),
            ],
            'abilities': [
                ab('Blast', nv(76460, 81788), 5000, 8000, 'target',
                   "derived (spell 76460: a 3 m x 25 m line in front of him, range 3 m, so cast at whom he fights; veteran 81788 Hypercooled Plasma Blast: a 25 m 35 degree cone with forced move) / guess (a line on its own short cooldown: a tester's review of reference videos, 2026-12-05) / designed (the cooldown, 8 s, and the first 5 s after the pull: no source gives one)",
                   'Spell4 76460 / 81788 "e4498 - Icebox Mk. 2 - Blast"', jitter=1000),
                ab('Ice Spikes', 81722, 15000, 36000, 'self',
                   'derived (spell: four rings of 15 m width up to 65 m, 20 s cast, dmg magic 2) / guess (cadence)', 'Spell4 81722 "e4498 - Icebox Mk. 2 - Frost Machine - Ice Spikes"', jitter=2000, difficulty=V),
            ],
            # (Scripts.ProtogamesAcademy.Icebox; the basis in the data says why each value)
            'extra': {
                'frost_machine': {
                    'creature': nv(67738, 71207), 'first_ms': 18000, 'at': [-19777.14, -946.84, -29457.42], 'faction': 233,
                    'spell': nv(79253, 79254), 'cast_ms': nv(10000, 5000), 'aura_ms': 10000, 'tick_ms': 1000,
                    'aura_telegraphs': [14164, 14207], 'damage_spell': 77408, 'gap_ms': 0, 'safe_yaw_degrees': [45, 135, 225, 315],
                    'alert_text': 635000, 'lines': {'speaker': 68342, 'first_cast': 642039, 'mechs': [642041, 642040], 'mechs_every': 7},
                    'mechs': {'creature': nv(68242, 71208), 'count': 3, 'radius': 4.0, 'faction': 233, 'from_cast': 2, 'chances': 3, 'chat': 635004},
                },
                'basis': ICEBOX_EXTRA_BASIS,
            },
        },
    }


def machine_kit():
    return kit('frost-machine', 'Frost Machine', nv(67738, 71207), [],
               tuning={N: {'health': 40000}, V: {'health': 320000}},
               stationary=True, auto=False, invulnerable=True, untargetable=True,
               note="Creature2 67738 / 71207 \"e4498 - Icebox Mk. 2 - Frost Machine\" (Group Superior): stationary, invulnerable, untargetable and passive; it casts Frost Blast when Icebox Mk. 2's script (Scripts.ProtogamesAcademy.Icebox) tells it to, until he dies (guess: a tester's review of reference videos, 2026-12-08); health a guess")


def mech_kit():
    return kit('melee-mech', 'Melee Mech', nv(68242, 71208),
               [('Zap', 77292, 1500, 3000, 'target', 'derived (spell: 4 m range, two hits) / guess (cadence)'),
                ('Detonate', 81891, 25000, None, 'self',
                 'derived (spell: an 18 m circle, 0.6 s cast, phys 3/2) / guess (that it blows up 25 s after it appears: "Self Explosion", no source for the timer)')],
               tuning={N: {'health': 7300}, V: {'health': 65000}},
               auto=False, note='Creature2 68242 / 71208 "e4498 - Icebox Mk. 2 - Probe"; normal health 7,300 (reference: retail footage of a level 10 run, 2026-12-09), veteran the client\'s creature formula (derived)')


def super_script():
    # (the fight from a tester's account of the live fight, 2026-12-10: he waits for a pull; no shield from the pull; at
    # 75%, 50% and 25% the shield and one pillar, in a quadrant of the room for the first two and in its middle for the
    # last; the tank brings him to the pillar; two Botherbots at 90% of his health (veteran: 10 s into the fight) and three
    # more as each Moment of Opportunity ends, at the walls, which stay; a skipped step's pillar comes with the next shield)
    return {
        'module': 'ProtogamesAcademy.SuperInvulnotron',
        'label': 'derived (spells, shield, Moment of Opportunity, Botherbots, generator, Smashy) / reference (health, challenges) / guess (the fight: a tester\'s review of reference videos, 2026-12-08, and account of the live fight, 2026-12-10; the room) / designed (the pillars\' places, the Botherbots\' speed)',
        'basis': ('Spell4 "e4499 - Super-Invulnotron - ..." rows (derived: Super ProtoShield 77001, Moment of Opportunity 77002, Pillar Explosion 76981 / 77139, Tower Signal 78985, Botherbot Smashy 77081 and Force Move 77084). '
                  'No walkthrough covers him (' + WG + ' stops earlier); the objective texts say "Defeat the Super-Invulnotron" and the challenge "without anyone being hit by Botherbots" (4519); veteran 4935 wants five Botherbots destroyed. '
                  'From a tester\'s review of reference videos (2026-12-08) and account of the live fight (2026-12-10): he appears when his ready circle fills and waits for a pull; he attacks only with his frontal cones (Smash 77033, Swipe 77034); no shield from the pull; at 75%, 50% and 25% he takes his Super ProtoShield and one Energized Generator pillar appears, for the first two in one of the room\'s four quadrants, for the last in its middle; '
                  'the tank brings him to the pillar, which explodes on him (Electrical Field 78985\'s proxy Electro Pulse 76981, only on him: target prerequisite 36882, derived), breaks the shield and gives the Moment of Opportunity 77002 (10 s); players do not destroy the pillar; no shield begins during his Moment of Opportunity; '
                  'two Botherbots come as his health reaches 90% on normal (reference: seven retail recordings, 2015-08-31 to 2017-07-14, 2.5 to 23 s after the pull, each time as his health passes 90%) and 10 s into the fight on veteran (guess), and three more as each Moment of Opportunity ends (a tester on retail footage, 2026-12-12), at the walls, which stay; a skipped step\'s pillar comes with the next shield; a line runs from him to each pillar; he runs faster than a player; they attack nobody and run about the room bouncing off its walls with a damaging circle about them. ' + tuning_basis('super_invulnotron')),
        'encounter': {
            'tuning': tuning('super_invulnotron'),
            'helpers_inherit': True,  # the units it spawns take its difficulty and stats (Zone.ScriptHooks)
            'leash_range': 90.0,
            # (10 m/s, most creature models' run: his Creature2 row names none; a tester: faster than a player)
            'run_speed': 10.0,
            'auto_attack': [77033, 77034],
            'interrupt_armor': -1,
            'interrupt_armor_recharge': False,
            'moo_spell': 77002,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'super_invulnotron')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'super_invulnotron')] + [{'despawn': t} for t in ('bots', 'generators')],
            'on_death': [SIGNAL_MAP('boss_down', 'super_invulnotron')] + [{'despawn': t} for t in ('bots', 'generators')],
            'phases': [ph(1, 100, 'guess', "his frontal cones only, no shield, until 75% (guess: a tester's account of the live fight, 2026-12-10)"),
                       ph(2, 75, 'guess', "the first Super ProtoShield and its pillar in one of the four quadrants (guess: a tester's account of the live fight, 2026-12-10)"),
                       ph(3, 50, 'guess', "the second shield and its pillar in another quadrant (guess: a tester's account of the live fight, 2026-12-10)"),
                       ph(4, 25, 'guess', "the third shield, its pillar in the middle of the room (guess: a tester's account of the live fight, 2026-12-10)")],
            'abilities': [
                # (not on normal: a tester's review of reference videos, 2026-12-08; veteran not reviewed)
                ab('Smash and Pound', 77057, 8000, 16000, 'target', 'derived (spell: 3 s cast, tech 1.5) / guess (cadence)', 'Spell4 77057 "e4499 - Super-Invulnotron - Smash and Pound"', jitter=1500, difficulty=V),
                ab('Blast', 77044, 12000, 14000, 'random_player', 'derived (spell: a 4 m x 40 m line) / guess (cadence)', 'Spell4 77044 "e4499 - Super-Invulnotron - Blast"', jitter=1500, difficulty=V),
                ab('Kinetic Lance', 81943, 16000, 22000, 'random_player', 'derived (spell: a 6 m x 80 m line, 4.5 s cast, slow, then 82212 tech 3.5 and forced move) / guess (cadence)',
                   'Spell4 81943 / 82212 "e4499 - Super-Invulnotron - Kinetic Lance"', jitter=2000, difficulty=V),
            ],
            'extra': {
                'shield_spell': 77001, 'generator': 68062, 'generator_faction': 1230,
                # (the line from him to each pillar: the gold shock beam of Spell4 79016, a guess)
                'beam_spell': 79016,
                'moo_ms': 10000,
                # (the quadrant spots a tester marked on the client, 2026-12-10, none at the front, NW; the middle: designed)
                'pillars': {'quadrants': {'NE': [-19729.6, -946.41, -29490.59], 'SE': [-19739.12, -945.85, -29421.34], 'SW': [-19806.95, -946.77, -29416.12]},
                            'middle': [-19777.14, -29457.42]},
                'bots': {'creature': nv(68101, 71213), 'count': 3, 'faction': 1322, 'speed': 10.0, 'edge_m': 2.5,
                         # (normal: his health, seven retail recordings, 2015-08-31 to 2017-07-14; veteran: a clock, a guess)
                         'first_below': nv(90, None), 'first_ms': nv(None, 10000), 'first_count': 2},
                'texts': {'first_bots': 635016, 'more_bots': 635017},
                'lines': {'speaker': 68342, 'first_bots': 642042},
                # (the Seminar as a regular octagon about WL50174, its walls 70 m from it: guess, until a tester marks the walls)
                'room': {'points': [[-19707.14, -29428.43], [-19748.15, -29387.42], [-19806.13, -29387.42], [-19847.14, -29428.43],
                                    [-19847.14, -29486.41], [-19806.13, -29527.42], [-19748.15, -29527.42], [-19707.14, -29486.41]], 'y': -946.84},
                'basis': 'see protogames-academy.json: the pillars\' places (designed), the waves and their texts (a tester, 2026-12-10), Botherbots at 10 m/s (their model\'s run) turning 2.5 m short of a wall (designed); his run speed, the line to the pillars and the room guesses',
            },
        },
    }


def botherbot_kit():
    # (it attacks nobody: Scripts.ProtogamesAcademy.Botherbot holds Smashy on and his script steers it)
    return kit('botherbot', 'Botherbot', nv(68101, 71213), [],
               tuning={N: {'health': 29993}, V: {'health': 625996}},
               auto=False, note='Creature2 68101 / 71213 "e4499 - Super-Invulnotron - Botherbot"; health the client\'s creature formula (derived); veteran challenge 4935 wants five destroyed')


def generator_kit():
    # (it holds Electrical Field 78985 on: Scripts.ProtogamesAcademy.Generator; players do not destroy it)
    return kit('energized-generator', 'Energized Generator', {N: 68062}, [],
               tuning={N: {'health': 12000}, V: {'health': 100000}},
               stationary=True, auto=False,
               note='Creature2 68062 "e4499 - Super-Invulnotron - Generator" (Group Superior): the pillar that breaks the boss\'s shield when he is brought to it; players do not destroy it (a tester\'s review of reference videos, 2026-12-08)')


def wrathbone_script():
    # The transitions, the leap and the enrage are the module's (Scripts.ProtogamesAcademy.Wrathbone): it enters the
    # phases S1, S2 and F at the steps of `extra` (Meteor Storm at 66%, Elemental Swarm at 33%: a tester's review of
    # reference videos, 2026-12-08) and the phases after them when their casts end.
    T = "a tester's review of reference videos, 2026-12-08"
    storm = ph('S1', 0.0, 'reference (Meteor Storm 76975 / 82201: a 30 s cast that shields him and disarms the players) / guess (66%: `extra.transitions.storm`)',
               'Transition: he leaps to his spawn point facing the room\'s middle (' + P0929 + '; ' + T + '), and meteors fall while it lasts. The module enters it')
    swarm = ph('S2', 0.0, 'reference (Elemental Swarm 76982 / 82213: a 33 s cast that shields him and brings Flamelings) / guess (33%: `extra.transitions.swarm`)',
               'Transition: the leap again; the Flamelings must die before it ends or they detonate (Spell4 76781). The module enters it')
    fin = ph('F', 0.0, 'derived (Inevitable Destruction 76991: one 18 s cast) / guess (10%: `extra.destruction`)', 'The hard enrage. The module enters it')
    tags = ('flamelings', 'meteors', 'shards', 'fireballs')
    return {
        'module': 'ProtogamesAcademy.Wrathbone',
        'label': 'derived (spells, telegraphs, Flamelings, Ground and Pound interrupt armor, Inevitable Destruction) / reference (health, phase transitions, Magma Rock, the leap) / guess (the enrage step, cadence, the room\'s edge, the fireball rings)',
        'basis': ('Spell4 "e4346 - Room 3 - ..." rows (derived). ' + P0929 + ': "Wrathbone will now jump to the middle of the combat space before engaging with players after each phase transition". '
                  'Client texts: "Defeat Wrathbone" with the challenges "without anyone being hit by Magma Rock or Magma Shard" (4487) and, on veteran, "after killing 15 Flamelings within 10 seconds" (4936). '
                  + tuning_basis('wrathbone')),
        'encounter': {
            'tuning': tuning('wrathbone'),
            'helpers_inherit': True,  # the units it spawns take its difficulty and stats (Zone.ScriptHooks)
            'leash_range': 100.0,
            'auto_attack': [76740, 76741],
            'interrupt_armor': -1,
            'interrupt_armor_recharge': False,
            'on_aggro': [SIGNAL_MAP('boss_engaged', 'wrathbone')],
            'on_reset': [SIGNAL_MAP('boss_reset', 'wrathbone')] + [{'despawn': t} for t in tags],
            'on_death': [SIGNAL_MAP('boss_down', 'wrathbone')] + [{'despawn': t} for t in tags],
            'phases': [
                ph('P1', 100, 'derived', 'Ground and Pound, Flame Breath and Magma Rock'),
                storm, ph('P2', 0.0, 'reference', 'After the meteors: the same attacks'),
                swarm, ph('P3', 0.0, 'reference', 'After the Flamelings: the same attacks'),
                fin,
            ],
            'abilities': [
                ab('Flame Breath', 76762, 6000, 17000, 'target', 'derived (spell: two 40 m 35 degree cones and two 6 m circles, 3.4 s cast) / reference (it aims at the tank and follows them: a tester) / guess (cadence)',
                   'Spell4 76762 "e4346 - Room 3 - Boss - Breath"; `tracks_target`: he turns with the tank through the cast and the cones are placed where they stand when it goes off',
                   phases=['P1', 'P2', 'P3'], jitter=1500, tracks_target=True),
                ab('Magma Rock', 76999, 10000, 20000, 'random_player',
                   'derived (spell 76999: a 5 m circle on the player, its telegraph 2.5 s; the landing 77000, 77003 0.45 s on, and eight Magma Shards 77006) / reference (challenge 4487: nobody hit by Magma Rock or Magma Shard) / guess (cadence)',
                   'Spell4 76998 / 76999 / 77000 / 77003 "e4346 - Room 3 - Boss - Rock"; the module has a unit on the player cast the circle, the landing where it stops, and eight shards (Creature2 68095, Scripts.ProtogamesAcademy.Shrapnel) fly straight out',
                   phases=['P1', 'P2', 'P3'], jitter=2000),
                ab('Ground and Pound', nv(76742, 82381), 20000, 40000, 'self',
                   'derived (spell 76742: a 30 s channel, phys 0.75; veteran 82381: 15 s, phys 1; interrupt armor 2, veteran 5: Spell4 81837) / reference (Ground and Pound can be interrupted) / guess (cadence)',
                   'Spell4 76742 / 82381 "e4346 - Room 3 - Boss - Channel"; the module opens the interrupt armor for the channel only; `around_m`: each slam hurts every player within 40 m of him (the room; guess: the spell has no telegraph and no AoE constraints, and a tester saw every slam hurt the whole party)',
                   phases=['P1', 'P2', 'P3'], jitter=2000, around_m=40.0),
                ab('Meteor Strike', 76820, 3000, 2200, 'random_player', 'derived (spell: a 5 m circle, 1.5 s cast, phys 0.75; veteran 81726) / reference (Meteor Storm, the 66% transition: ' + T + ') / guess (cadence; on the players)',
                   'Spell4 76820 / 81726 "e4346 - Room 3 - Meteor Add - Meteor"; a unit on the player casts it', phases=['S1'], jitter=300, hazard=hz(1700, creature=68025), while_casting=True),
            ],
            'extra': {
                'ground_and_pound': {'armor': nv(2, 5), 'channel_ms': nv(30000, 15000)},
                'room': {'center': [-15808.7, -900.04, -29596.8], 'radius': 37.2, 'margin_m': 2.0},
                'transitions': {
                    'storm': {'health_below': 66, 'phase': 'S1', 'after': 'P2', 'spell': nv(76975, 82201), 'cast_ms': nv(30000, 33000)},
                    'swarm': {'health_below': 33, 'phase': 'S2', 'after': 'P3', 'spell': nv(76982, 82213), 'cast_ms': 33000},
                    'leap_spell': 76806, 'leap_ms': 1000, 'leap_height': 15.0,
                },
                'disarm': {'aura': 76112, 'away_m': 16.0},
                'swarm': {'creature': nv(67977, 71229), 'count': nv(6, 10), 'radius': 14.0, 'faction': 1322, 'level': nv(10, 50)},
                'magma_rock': {'spell': 76999, 'landing_spell': 77000, 'creature': 68086, 'cast_after_ms': 600, 'follow_ms': 2500, 'land_ms': 450, 'linger_ms': 400,
                               'level': nv(10, 50)},
                'shards': {'count': 8, 'creature': 68095},
                'destruction': {'health_below': 10, 'phase': 'F', 'spell': 76991, 'cast_ms': 18000, 'creature': 68079, 'rings': 12, 'ring_ms': 1500, 'spacing_m': 10.0},
                'basis': ('Ground and Pound\'s interrupt armor is only up during the channel (81837 "IA [DNT]": 2 normal, 5 veteran). '
                          'The room: the volume of objective 4346 (WorldLocation2 50175: its centre and 37.2 m radius, derived); that it is the room\'s middle and its edge is a guess. '
                          'Transitions: Meteor Storm at 66% and Elemental Swarm at 33% (' + T + ': the order; the steps a guess); the leap is Spell4 76806 (1 s cast, derived), its 15 m arc our reading of its ForcedMove (dataBits06 15.0, derived reading); '
                          'the disarm is Subdue 76112, which 76975 proxies (derived), at its start (' + T + '), its weapon 16 m away as Invulnotron\'s (guess). '
                          'Magma Rock: the circle follows for 2.5 s (TelegraphDamage 14202 telegraphTimeEndMs, derived), the landing hurts 0.45 s on (77000 delayTime, derived); the shards fly 30 m in 3 s (77005-77031, derived). '
                          'Inevitable Destruction: one cast at 10% (guess: ours, a tester asks for a health step); twelve rings of Summoned Bombs (68079, 76992 summons it) from the edge inward, one every 1.5 s (76991\'s twelve summon phases 1.5 s apart, derived), a bomb every 10 m of a ring (guess); everyone dies when it completes (76994: 200%, derived; ' + T + ')'),
            },
        },
    }


def flameling_kit():
    # 'loot': 'none': Flamelings dropped nothing on retail (a tester, 2026-12-09); Zone.Loot reads it
    return {**_flameling_kit(), 'loot': 'none'}


def _flameling_kit():
    return kit('flameling', 'Flameling', nv(67977, 71229),
               [('Burn', 76774, 1500, 2500, 'target', 'derived (spell: phys 0.25 / 1.2) / guess (cadence)')],
               tuning={N: {'health': 11300}, V: {'health': 166109}},
               auto=False, note='Creature2 67977 / 71229 "e4346 - Room 3 - Boss - Fire Add"; normal health 11,300 (reference: Jabbithole, level 10, and retail footage: 11.3k), veteran the client\'s creature formula (derived); it detonates (Spell4 76781, "Adds (Detonate)") if it lives when the transition ends (Scripts.ProtogamesAcademy.Flameling); veteran challenge 4936 wants 15 killed within 10 s')


def kit(tid, name, ids, spells, armor=None, note=None, tuning=None, stationary=False, auto=True, invulnerable=False, leash=60.0, events=False, untargetable=False):
    """spells: [(name, spell, first, every, target, label)] -> one phase, abilities with guessed cadence."""
    abilities = []
    for s in spells:
        nm, spell, first, every, target, label = s[:6]
        a = ab(nm, spell, first, every, target, label,
               'Spell4 %s; the kit is the Spell4 rows named for the encounter (derived), the cadence is ours' % json.dumps(spell, separators=(',', ':')), jitter=1000 if every else 0)
        abilities.append(a)
    enc = {'leash_range': leash, 'auto_attack': auto, 'events': events, 'abilities': abilities,
           'phases': [ph(1, 100, 'derived', 'one phase: adds have no thresholds')]}
    if armor is not None:
        enc['interrupt_armor'] = armor
    if stationary:
        enc['stationary'] = True
    if invulnerable:
        enc['on_spawn'] = [{'flags': {'invulnerable': True, 'passive': True, **({'untargetable': True} if untargetable else {})}}]
    if tuning:
        enc['tuning'] = tuning
    enc['helpers_inherit'] = True
    return {
        'id': tid, 'name': name, 'role': 'trash', 'creature_id': ids, 'source': 'derived',
        'basis': note or 'Creature2 %s' % json.dumps(ids),
        'script': {'label': 'derived (spells) / reference (kit) / guess (cadence, health)',
                   'basis': 'Cadences and health are guesses; casts, telegraphs and cooldowns are the spells\' own',
                   'encounter': enc},
    }


SCRIPTS = {
    'invulnotron': invulnotron_script, 'gromka': gromka_script, 'iruki': iruki_script,
    'seek_n_slaughter': seek_script, 'icebox': icebox_script, 'super_invulnotron': super_script, 'wrathbone': wrathbone_script,
}
ROLES = {k: 'boss' for k in SCRIPTS}
KITS = [totem_kit, bomb_kit, machine_kit, mech_kit, botherbot_kit, generator_kit, flameling_kit]

# --------------------------------------------------------------------------------------
# Spawns and entrances
# --------------------------------------------------------------------------------------

# The phase each boss appears in: the map script spawns the first one when the Start Button (phase 0, with the exits) is
# pressed and the next one when the previous one is down (the rooms overlap)
PHASES = {'pa-invulnotron': 1, 'pa-gromka': 2, 'pa-iruki': 3, 'pa-seek-n-slaughter': 4, 'pa-icebox': 5, 'pa-super-invulnotron': 6, 'pa-wrathbone': 7}
BOSS_AT = {
    'pa-invulnotron': (INVULNOTRON, 'Objective 4342 anchor WL50173'),
    'pa-gromka': (GROMKA, 'Objective 4496 anchor WL48386'),
    'pa-iruki': (IRUKI, 'Objective 4495 anchor WL48346'),
    'pa-seek-n-slaughter': (SEMINAR, 'Objective 4497 arena anchor WL50174 r49'),
    'pa-icebox': (SEMINAR, 'Objective 4498, same arena'),
    'pa-super-invulnotron': (SEMINAR, 'Objective 4499, same arena'),
    'pa-wrathbone': (WRATHBONE, 'Objective 4346 anchor WL50175 r37'),
}

# (where Icebox Mk. 2 stands, in front of his Frost Machine, and the machine itself: see each basis)
ICEBOX_SPAWN = {"position": [-19781.44, -946.84, -29461.61], "yaw": 45.7, "basis": "Objective 4498, same arena (derived). Phase 5: the map script spawns it when the boss before it is down (the first one when the Start Button is pressed), because the rooms overlap and the three Seminar bosses share one arena (guess). He appears with his Frost Machine, a little in front of it towards the party: 6 m from the arena's middle (WorldLocation2 50174) towards the Seminar's ready circle, facing it (a tester's review of reference videos, 2026-12-09; the 6 m and the facing are ours)"}
FROST_MACHINE_SPAWN = {"id": "pa-frost-machine", "creature_id": {"normal": 67738, "veteran": 71207}, "name": "Frost Machine", "position": [-19777.14, -946.84, -29457.42], "yaw": 45.7, "role": "hazard", "basis": "Creature2 67738 / 71207 \"e4498 - Icebox Mk. 2 - Frost Machine\" (derived). It appears with Icebox Mk. 2 (phase 5), in the middle of the arena, WorldLocation2 50174 of objective 4498, and stays idle until his script starts it 18 s after the pull (a tester's review of reference videos, 2026-12-09; the place is a guess, which a tester found right on the client, 2026-12-09)", "provenance": "guess", "phase": 5, "faction1": 233, "faction2": 233}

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


# (no exit portal in the last room: a tester on the client, 2026-12-05; the way out is the Exit Panel of the saucer)
ENTRANCES = []
# The gate of Wrathbone's arena: the Door unit 68396 on the map prop it stands for (see the entry's basis).
DOORS = [{'creature_id': 68396, 'position': [-15746.06, -904.84, -29646.59], 'yaw': 1.8783, 'active_prop_id': 6589041, 'provenance': 'guess', 'basis': 'Creature2 68396 "[UPJ] e4346 - Room 3 - Gate [DNT]" (CreationTypeEnum 4, a Door; an invisible display: derived) is created on the map prop 6589041, PRP_Trap_DrakkenPitBone_Brown_Door_001 (the map\'s PROp records: position, rotation and id, derived), as its ActivePropId, so the client plays the prop\'s open and closed states for the door\'s. Guess: that this is the prop the gate unit stands for (of the nine props of this model in the Review Zone it is the one that stands across the way from the arrival anchor WL48294 to the gather volume of objective 4345, 17 m before it and at its height; no capture of this world exists). A tester on the client: the gate stands open when the group arrives. Designed: it shuts when the ready circle is filled and stays shut from then on, for as long as the instance lasts (a tester on the client; the Review Zone\'s Holo-Crypt stands inside it).'}]


# --------------------------------------------------------------------------------------
# The public event (667 "Protogames Academy")
# --------------------------------------------------------------------------------------

EVENT_667 = {
    'id': 667,
    'name': 'Protogames Academy (world 3173)',
    'label': ('designed. Objectives, texts, counts, medal points and target groups are the client tables (derived); the order (Invulnotron, Gromka, Iruki, then Seek-N-Slaughter, Icebox Mk. 2 and '
              'Super-Invulnotron in the Seminar, Wrathbone) is the order of the objectives and anchors (' + WF + 'Protogames_Academy, ' + WG + '). Medal points: bosses 500 + 500 + 750 + 500 + 500 + 750 + 500 = 4000; '
              'Immortal (4436) 3500; the timer bonus 4960 2500 (23 minutes); the seven veteran-only challenges 4930-4936 500 each. Thresholds (guess: no source gives them; the launch rule of Skullcano: bronze = all objectives, '
              'silver = within the time limit, gold = silver plus the challenges): bronze 4000 (every boss), silver 6500 (+ the 23-minute bonus), gold 10000 (+ no deaths). '
              'On normal the veteran-only challenges are failed at the start, and on veteran the ones that need a mechanic we have not built (4930, 4931, 4932, 4933) are, so that no medal points are given for them. A gather objective stands before every boss (every member inside its 15 m volume: 4490 before Invulnotron, 4493 Gromka, 4492 Iruki, 4491, 4494 and 4343 the three bosses of the Seminar, 4345 Wrathbone), and the boss\'s own objective opens when it is done (a player\'s recollection of the live dungeon: the group readies in a blue circle before each fight; guess: which of the Seminar\'s three gather objectives is whose). None of them activates by itself: the map script activates each when the group is where it is (`script_activates`), the first when the group has been carried to the first room. The gather volumes are counted within 8.5 m, not the 15 m of their WorldLocation2 (`radii`): the ring that marks them (Creature2 70003, model scale 0.5) is smaller than 15 m as the client draws it, and a player beside the ring was counted as inside (a tester on the client). 8.5 m is the radius of the location under the same model at the same scale in Evil from the Ether (Creature2 71003 "Gather Ring (.5 scale)" at WL50278, radius 8.557: NexusForever world capture); guess, to check against the ring on the client.'),
    'start': {'kind': 'script'},
    'scope': 'instance',
    'script_activates': [4490, 4493, 4492, 4491, 4494, 4343, 4345],
    'radii': {str(o): 8.5 for o in (4490, 4493, 4492, 4491, 4494, 4343, 4345)},
    'medal': 'points',
    'thresholds': [4000, 6500, 10000],
    'sequence': [[4341], [4490], [4342], [4493], [4496], [4492], [4495], [4491], [4497], [4494], [4498], [4343], [4499], [4345], [4346]],
    'bonus': [4436, 4437, 4438, 4439, 4487, 4517, 4518, 4519, 4930, 4931, 4932, 4933, 4934, 4935, 4936, 4960, 5156],
    'hold_unless_failed': [4436, 4437, 4438, 4439, 4487, 4517, 4518, 4519, 4930, 4931, 4933, 4934, 5156],
    'counts': {'4960': 1, '4341': 1, '4342': 1, '4496': 1, '4495': 1, '4497': 1, '4498': 1, '4499': 1},
}


def write_definitions():
    """Event 667 into the dungeons' definitions (other dungeons' entries stay)."""
    path = os.path.join(DATA, 'public_event_dungeons.json')
    doc = json.load(open(path))
    doc['events'] = [e for e in doc['events'] if e['id'] != 667] + [EVENT_667]
    json.dump(canonicalise(doc), open(path, 'w'), indent=2)


def main():
    doc = json.load(open(DOC_PATH))
    for e in doc['encounters']:
        e['script'] = SCRIPTS[e['id']]()
        e['role'] = ROLES[e['id']]
        e['notes'] = e.get('notes', '')
    doc['trash'] = [k() for k in KITS]

    keep_ids = set()
    spawns = []
    for s in doc['spawns']:
        if s['id'] in BOSS_AT:
            pos, why = BOSS_AT[s['id']]
            s['position'] = pos
            s['phase'] = PHASES[s['id']]
            s['basis'] = ('%s (derived). Phase %d: the map script spawns it when the boss before it is down (the first one when the Start Button is pressed), because the rooms overlap and the three Seminar bosses share one arena (guess)'
                          % (why, PHASES[s['id']]))
            s['provenance'] = 'guess'
            spawns.append(s)
        elif s['id'] == 'pa-exit-start':
            continue  # dropped: the Exit Panel in the saucer and the players' own ways out replace it
        elif s['id'] == 'pa-exit':
            continue  # dropped: no exit portal stands in the last room (a tester on the client, 2026-12-05)
        else:
            spawns.append(s)
    for s in spawns:
        ids = s['creature_id']
        first = (ids.get(N) or ids.get(V)) if isinstance(ids, dict) else ids
        f = faction_of(first)
        if f and 'faction1' not in s:
            s['faction1'] = f
            s['faction2'] = f
    # Icebox Mk. 2 a little in front of his Frost Machine, towards the party, and the machine with him (phase 5)
    for s in spawns:
        if s['id'] == 'pa-icebox':
            s.update(ICEBOX_SPAWN)
    spawns = [s for s in spawns if s['id'] != 'pa-frost-machine']
    spawns.insert(next(i for i, s in enumerate(spawns) if s['id'] == 'pa-icebox') + 1, dict(FROST_MACHINE_SPAWN))
    doc['spawns'] = spawns

    doc['entrances'] = [e for e in doc['entrances'] if e.get('kind') != 'exit_portal'] + ENTRANCES
    doc['doors'] = DOORS
    doc['lockout'] = {
        'period': 'none', 'source': 'reference',
        'basis': 'Dungeons had no lockout: they could be run repeatedly (rewards were gated by medals and the daily queue bonus, not saves). Killing a boss saves nothing; an instance is bound to the group while it runs and closes empty after 10 minutes (Instances).',
    }
    doc['medals'] = {
        'event_id': 667, 'source': 'guess', 'timer_minutes': 23,
        'basis': 'Timer bonus 4960 within 23 minutes (derived, objective 4960, 2500 points). Thresholds are ours: bronze 4000 (every boss), silver 6500 (+ the bonus), gold 10000 (+ no deaths); see public_event_dungeons.json event 667.',
    }
    doc['routes'] = {
        'gromka_room': {
            'center': _mid, 'provenance': 'guess',
            'basis': 'The middle of Gromka\'s room: halfway between the anchors of her two Teleport spells (76207 top WL48386, 76206 bottom WL48385, derived)',
        },
        'tutors': {'holobase': 69845, 'stand_m': 1.8, 'stations': [{'role': 'tank', 'exile': 69840, 'dominion': 69841, 'position': [-19816.07, -944.35, -29506.24], 'yaw': 2.9304, 'text_ids': [654923, 655323]}, {'role': 'healer', 'exile': 69838, 'dominion': 69839, 'position': [-19823.49, -944.85, -29500.94], 'yaw': -2.4958, 'text_ids': [654896, 654902]}, {'role': 'dps', 'exile': 69842, 'dominion': 69844, 'position': [-19811.09, -944.74, -29513.26], 'yaw': 2.7088, 'text_ids': [655333, 655336]}], 'provenance': 'guess', 'basis': 'Creature2 69838 / 69839 (HEALER), 69840 / 69841 (TANK), 69842 / 69844 (DPS): the "Role Holo NPC" of the Exiles and of the Dominion (visibility prerequisites 19 and 18: faction 167 and 166), and 69845 "[UPJ] Holobase - Holo Role NPCs" (CreationTypeEnum 20, created as a SimpleCollidable, model scale 1.2: derived). Their places and facings are a tester\'s, set on the client with the placer (the foot of each Holobase; the hologram stands above it and faces the same way). stand_m: in the captured world data a hologram stands 1.43 to 1.51 m above a Holobase of this model at scale 1 (worlds 22 and 51, creatures 71788, 75267, 51495), times this base\'s 1.2 (derived). text_ids: the two copies of each role\'s text in the client\'s text table ("TANKs use support abilities that generate threat ...", "HEALERs ...", "DPSs ..."); no client table ties a text to a hologram. Guess: that a hologram says its text when a player uses it, and that the group sees the holograms of the first player\'s faction (the server does not apply faction visibility prerequisites).'},
        'scenes': {'phineas1': {'circle': 0, 'hold': False, 'restage': True, 'end_ms': 25590, 'mark_ms': 25590, 'units': [{'creature_id': 68342, 'name': 'Phineas A. Rotostar', 'keys': [{'at_ms': 0, 'position': [-24393.82, -965.56, -28971.7], 'look': [-24411.86, -965.56, -28988.45]}, {'at_ms': 19150, 'position': [-24393.82, -965.56, -28971.7], 'look': [-24411.86, -965.56, -28988.45]}, {'at_ms': 20460, 'position': [-24389.63, -965.56, -28980.54], 'look': [-24389.63, -965.56, -29006.45], 'ahead': True}, {'at_ms': 22400, 'position': [-24358.6, -961.56, -28981.57], 'look': [-24406.98, -965.56, -28992.4], 'ahead': True}, {'at_ms': 22945, 'position': [-24348.38, -960.56, -28978.26], 'look': [-24411.86, -965.56, -28988.45], 'ahead': True}, {'at_ms': 25260, 'position': [-24349.27, -959.56, -28970.57], 'look': [-24353.27, -959.56, -28967.57]}], 'events': [{'at_ms': 2450, 'say': 635960}, {'at_ms': 10540, 'say': 635961}, {'at_ms': 17000, 'say': 635962}, {'at_ms': 17160, 'emote_id': 97}, {'at_ms': 2520, 'emote_id': 97}, {'at_ms': 10600, 'emote_id': 75}, {'at_ms': 19160, 'stand_emote_id': 50}], 'still': True}, {'creature_id': 68372, 'name': 'Phineas Platform (rides u0)', 'rides': 0, 'below_m': 0.0, 'keys': [], 'events': []}]}, 'crossing': {'after_boss': 0, 'end_ms': 8000, 'units': [{'creature_id': 68342, 'name': 'Phineas A. Rotostar', 'still': True, 'birth': False, 'keys': [{'at_ms': 0, 'position': [-24349.27, -959.56, -28970.57], 'look': [-24353.27, -959.56, -28967.57]}, {'at_ms': 500, 'position': [-24349.27, -959.56, -28970.57], 'look': [-24504.89, -974.75, -28857.48], 'ahead': True}, {'at_ms': 6500, 'position': [-24434.61, -959.56, -28840.26], 'look': [-24445.92, -959.56, -28825.13]}, {'at_ms': 7300, 'position': [-24435.11, -960.06, -28839.76], 'look': [-24445.92, -959.56, -28825.13]}], 'events': []}, {'creature_id': 68372, 'name': 'Phineas Platform (rides u0)', 'rides': 0, 'below_m': 0.0, 'birth': False, 'keys': [], 'events': []}]}, 'crossing_back': {'after_boss': 1, 'end_ms': 8000, 'units': [{'creature_id': 68342, 'name': 'Phineas A. Rotostar', 'still': True, 'birth': False, 'keys': [{'at_ms': 0, 'position': [-24435.11, -960.06, -28839.76], 'look': [-24445.92, -959.56, -28825.13]}, {'at_ms': 500, 'position': [-24435.11, -960.06, -28839.76], 'look': [-24445.92, -959.56, -28825.13], 'ahead': True}, {'at_ms': 7500, 'position': [-24383.51, -959.56, -28921.12], 'look': [-24374.13, -959.56, -28932.24]}], 'events': []}, {'creature_id': 68372, 'name': 'Phineas Platform (rides u0)', 'rides': 0, 'below_m': 0.0, 'birth': False, 'keys': [], 'events': []}]}, 'phineas2': {'circle': 3, 'hold': True, 'end_ms': 24870, 'mark_ms': 16100, 'units': [{'creature_id': 68342, 'name': 'Phineas A. Rotostar', 'keys': [{'at_ms': 0, 'position': [-19785.54, -936.44, -29474.25], 'look': [-19809.34, -934.44, -29490.44]}, {'at_ms': 15940, 'position': [-19785.54, -936.44, -29474.25], 'look': [-19809.34, -936.44, -29490.44]}, {'at_ms': 15950, 'position': [-19785.54, -936.44, -29474.25], 'look': [-19809.34, -934.44, -29490.44], 'ahead': True}, {'at_ms': 17190, 'position': [-19797.04, -936.44, -29468.25], 'look': [-19800.29, -936.44, -29481.16], 'ahead': True}, {'at_ms': 18340, 'position': [-19796.84, -936.44, -29455.57], 'look': [-19785.25, -936.44, -29460.87], 'ahead': True}, {'at_ms': 20310, 'position': [-19745.0, -934.94, -29403.17], 'look': [-19783.31, -934.94, -29460.04], 'ahead': True}, {'at_ms': 22020, 'position': [-19725.94, -933.94, -29399.47], 'look': [-19719.42, -934.94, -29403.8], 'ahead': True}, {'at_ms': 23990, 'position': [-19733.23, -932.44, -29417.09], 'look': [-19777.14, -936.44, -29457.42]}], 'events': [{'at_ms': 500, 'say': 640598}, {'at_ms': 14320, 'say': 640601}, {'at_ms': 540, 'stand_emote_id': 75}, {'at_ms': 14340, 'stand_emote_id': 97}, {'at_ms': 15950, 'stand_emote_id': 30}], 'still': True, 'smooth': True, 'walls': [[[-19725.3, -946.08, -29397.44], [-19737.47, -942.76, -29385.09], [-19725.3, -949.08, -29397.44]]], 'wall_margin_m': 1.0}, {'creature_id': 68372, 'name': 'Phineas Platform (rides u0)', 'rides': 0, 'below_m': 0.0, 'keys': [], 'events': []}]}, 'phineas3': {'circle': 6, 'hold': True, 'end_ms': 18000, 'mark_ms': 16720, 'units': [{'creature_id': 68342, 'name': 'Phineas A. Rotostar', 'keys': [{'at_ms': 0, 'position': [-15785.42, -898.15, -29613.89], 'look': [-15760.69, -903.64, -29638.53]}, {'at_ms': 5490, 'position': [-15785.42, -898.15, -29613.89], 'look': [-15760.69, -903.64, -29638.53]}, {'at_ms': 5500, 'position': [-15785.42, -898.15, -29613.89], 'look': [-15760.69, -903.64, -29638.53], 'ahead': True}, {'at_ms': 5900, 'position': [-15784.36, -898.15, -29614.95], 'look': [-15760.69, -903.64, -29638.53], 'ahead': True}, {'at_ms': 6500, 'position': [-15784.35, -895.65, -29617.07], 'look': [-15760.69, -903.64, -29638.53], 'ahead': True}, {'at_ms': 7100, 'position': [-15786.47, -891.65, -29617.07], 'look': [-15760.69, -903.64, -29638.53], 'ahead': True}, {'at_ms': 11500, 'position': [-15830.26, -885.4, -29581.71], 'look': [-15849.51, -885.4, -29576.71]}, {'at_ms': 13180, 'position': [-15840.01, -880.4, -29574.71], 'look': [-15846.01, -880.4, -29583.71]}, {'at_ms': 16500, 'position': [-15846.8, -881.9, -29570.49], 'look': [-15760.69, -904.84, -29638.53]}, {'at_ms': 17500, 'position': [-15846.8, -880.9, -29570.49], 'look': [-15760.69, -904.84, -29638.53]}], 'events': [{'at_ms': 500, 'say': 642575}, {'at_ms': 7300, 'say': 642577}, {'at_ms': 11700, 'say': 644440}], 'still': True, 'smooth': True}, {'creature_id': 68372, 'name': 'Phineas Platform (rides u0)', 'rides': 0, 'below_m': 0.0, 'keys': [], 'events': []}]}, 'wrathbone': {'restage': True, 'replay_on_change': True, 'end_ms': 6000, 'units': [{'creature_id': 67944, 'name': 'Wrathbone (where and how he gets up)', 'keys': [{'at_ms': 0, 'position': [-15824.51, -895.4, -29586.21], 'look': [-15820.51, -895.4, -29588.71]}, {'at_ms': 3600, 'position': [-15824.51, -895.4, -29586.21], 'look': [-15820.51, -895.4, -29588.71]}, {'at_ms': 4150, 'position': [-15822.51, -897.9, -29588.21], 'look': [-15820.51, -897.9, -29588.71]}], 'events': [], 'faction': 219}]}, 'provenance': 'guess', 'basis': 'Scenes of `BezgelorWorld.Script.Scene`, each tuned on the client with `/c scene use <name>`. phineas1, phineas2, phineas3: Phineas A. Rotostar (Creature2 68342) at the first ready circle of the Basic Confrontation Zone, of the Intermediate Survival Seminar and of the Mandatory Review Zone (`circle`: the boss whose circle it is; the boss appears when the scene ends). From a tester\'s recollection of the live dungeon (guess: no recording): in the first room he appears when the circle fills, does his intro and flies up to the side of the room; in the other two he is there when the group arrives (`hold`) and flies up when the circle fills, in the Review Zone to above Wrathbone\'s place. His lines are the client\'s texts that carry his voice-over visual 45378 (derived that they are his and the dungeon\'s: 635960 to 635962 follow his welcome 635784; 640598 and 640601 speak of roles and "this next room"; 644440 names Wrathbone); which room each belongs to is our reading of the words, and their times are guesses (no table has a voice-over\'s length). He stands on his Phineas Platform (Creature2 68372 "[UPJ] Phineas Platform - Floating Phineas - Protogames Academy": derived that it is his and this dungeon\'s; a tester on the client: he was on his moving platform in the rooms), a unit that `rides` him: it has his keys, `below_m` under him (guess: 0). He is `still`: carried through his flights with no movement state, so that he does not run on the spot (guess that this is what stops it: not yet seen on the client). Every position and flight is a guess to be tuned; phineas1 is as a tester set it on the client with the Scene Tuner on 2026-12-05 (a baseline, not final). wrathbone: where Wrathbone appears and which way he faces while his birth sequence plays (the boss is created at this scene\'s first key): a tester on the client saw him get up a quarter turn to the left of where he should, and not in the fire. Guess: the middle of the three Fire_Ground_5m_RED props of the map\'s area files (ids 6227264, 6227267, 6227268) and his former yaw of 31.9 degrees turned 90 degrees clockwise (which faces the ready circle from there). In a preview he stands as faction 219 so that nobody fights him. crossing: when the first boss falls (`after_boss`: its index), he flies from where phineas1 left him to above the far side of Gromka\'s platform and turns to it (a tester on the client: he flies across as the first boss dies). The flight is as a tester set it on the client with the Scene Tuner on 2026-12-05; guess: that he says nothing; his units are made without their appearing (`birth` false), since he is there already. crossing_back: when the second boss falls he flies back from where crossing left him to the first platform, this time on its other side (a tester on the client: he watches from the group\'s right, no longer its left). It starts where crossing ends and ends where a tester put him on the client on 2026-12-05, in one straight flight between; guess: that he says nothing. phineas2 is as a tester set it on the client on 2026-12-05 (a baseline), and `smooth`: he goes through its keys on a curve (a natural cubic spline over each run of keys at different places, C2 as a curve, at each key at its time), not in straight lines, and does not cross the back wall of the room (`walls`: three points of its plane that a tester read off on the client; guess: the 1 m kept clear of it). `mark_ms` of a circle\'s scene is when its boss appears, while Phineas goes on (a tester on the client: in the Seminar he brings the boss in mid-scene); set to each scene\'s end until tuned. phineas3 (2026-12-05, a tester\'s account of the live dungeon): from where a tester put him on the client he says 642575 ("It\'s time for your final review, contestants. This will be your most difficult test yet."), makes a tight half turn on a small arc as it ends, flies back to the fire pit at about the same height saying 642577 ("Remember everything you\'ve learned!"), says 644440 as he reaches it, flies high over the pit, settles just behind where Wrathbone appears and turns back to the group; Wrathbone appears as he settles (`mark_ms`). 642575 and 642577 are the client\'s texts (derived that they are his: found by their words); every time, the arc (1.5 m), the heights (6 m, 18 m over the pit) and the 8 m behind Wrathbone are guesses. phineas3 and wrathbone are as a tester set them on the client on 2026-12-05. The boss follows wrathbone\'s track: until its last key he is not to be fought, then he is an ordinary boss at that place (his home) and attacks the nearest player.'},
        'holocrypts': {
            'creature_id': 36495, 'wake_m': 3.0,
            'stations': [{'position': [-24398.37, -974.83, -29015.54], 'yaw': 3.2289}, {'position': [-24541.98, -974.71, -28849.04], 'yaw': -1.5708},
                         {'position': [-19834.91, -945.61, -29498.26], 'yaw': -2.0333}, {'position': [-15751.26, -905.08, -29625.81], 'yaw': 1.2479}],
            'provenance': 'guess',
            'basis': ('Creature2 36495 "[Dungeon] Generic Holocrypt - Repairs" (guess: the dungeon has no Holo-Crypt of its own in the tables). `stations`: one on each platform of the first room, one in the Seminar and one in the Review Zone, '
                      'there from the start; a player who dies wakes `wake_m` (3 m: guess) in front of the nearest, facing away from it, so a group that wipes on Gromka comes back on her side. '
                      "Placed on the client by a tester from a player's recollection of the live dungeon"),
        },
        'transfers': {
            'positions': {'gromka': GATHER_GROMKA, 'iruki': GATHER1, 'seminar': SEMINAR_FLOOR, 'review': GATHER3},
            'launcher': {
                'creature_id': 67539, 'telegraph_spell4_id': 76175, 'launch_spell4_id': 77524, 'to': ['gromka', 'iruki'],
                'from': {'gromka': [-24360.83, -973.99, -28943.64], 'iruki': _mid},
                'land': {'gromka': [-24512.6, -974.72, -28866.48], 'iruki': [-24412.31, -974.34, -28987.58]},
                'flight': {'ms': 3000, 'height': 40.0, 'spins': 2.3, 'fall_damage': False, 'hitch': {'after_m': 37.5, 'right_m': 2.0}},
                'provenance': 'guess',
                'basis': ('Creature2 67539 "[UPJ] Room 1 - Launcher [DNT]" and its spells are the client\'s (derived): Launcher (Target Selection) 76174 proxies Launcher (Telegraph) 76175, a 10 m '
                          'circle (TelegraphDamage 14043) with no end (duration 0xFFFFFFFF), which proxies Launcher (Launch) 77524 after 500 ms: a ForcedMove of kind 9 (to a unit) over 3 s, with '
                          "40.0 in dataBits06, and an AbilityRestriction of 3 s; all three reach 200 m. From a player's recollection of the live dungeon (guess: no recording): the circle appears in "
                          'the middle of the room the moment the boss dies, does not move, and stays until everybody has been thrown; the throw takes about 3 s, the player turns on the way '
                          "(`flight.spins`: 2.3 turns, the Launch's dataBits08; the recollection is two), and"
                          ' just above the fence of the room it leaves the path has a second point a little to the right (`flight.hitch`). Guess: `from`, the middle of each room '
                          "(his room's: placed on the client by a tester from a player's recollection; `gromka_room.center` for hers) and `land`, where a throw comes down when it is not the gather volume (Gromka's, and Iruki's for the throw back: placed the same way); `flight.height` 40 m is the Launch's dataBits06, the height of the arc (NexusForever's ForcedMove handler: reference); "
                          "`flight.hitch.after_m` 37.5 m, half the 75 m of the room's Nuke Platform telegraph (TelegraphDamage 14038, a 162 m x 75 m rectangle), and `right_m` 2 m. The spell pipeline "
                          'does not send a ForcedMove for a player target (it moves creatures only), so the server flies the player with the commands of ' "NexusForever's" ' forced movement (reference): control taken, position, velocity, rotation and state keys every 100 ms (falling, turning while it falls), the landing, the '
                          'control given back. `flight.fall_damage` false: the landing of this throw does no fall damage (a player\'s recollection; the server has no fall damage yet)'),
            },
            'arrive': {'seminar': A(48292), 'review': A(48294)},
            'exit': {'creature_id': 69790, 'entity_type': 14, 'faction': 219, 'position': A(50167), 'yaw_degrees': 137.6, 'provenance': 'guess',
                     'basis': 'Creature2 69790 "[UPJ] Exit Protogames Academy - Exit Instance Portal" (InstancePortal 188, portal type 3 = exit; CreationTypeEnum 14, an InstancePortal: derived), with its own display. It appears when Wrathbone falls, near where the ready circle of the Review Zone was, as a rift in the air (a tester\'s review of recordings of the live dungeon, 2026-12-05; guess: no recording is cited). `position`: WL50167, an anchor of the zone 2.86 m above the gather point WL48850 and facing the same way (derived position; guess: that it is the portal\'s)'},
            'teleporter': {
                'creature_id': 62475, 'entity_type': 32, 'faction': 219, 'radius_m': 3.0, 'from': {'seminar': GATHER1, 'review': GATHER2}, 'yaw_degrees': {'seminar': 230.0, 'review': 230.0},
                'provenance': 'guess',
                'basis': 'The group walks into a teleporter to reach the Intermediate Survival Seminar and the Mandatory Review Zone (a tester\'s review of recordings of the live dungeon, 2026-12-05; guess: no recording is cited). `from`: where the teleporter to each place stands, the WorldLocation2 of its turnstile objective (derived: objective 4501 "Go to the next event!" at WL48842 for the Seminar, 4500 at WL48846 for the Review Zone). Guess: the unit. The objectives\' target groups name creatures of other zones (TargetGroup 7936: 20727, 7939: 52619) and the Academy has no teleporter of its own in Creature2, so the teleporter of its sister dungeon stands in: Creature2 62475 "[UP] Protogames Teleporter". Guess: `radius_m` 3 m, the pad a player has to stand on; that it appears the moment the boss falls, stays until nobody is left on its side and carries each player with the loading screen. It is created as its Creature2 row says: CreationTypeEnum 20, which the retail captures carry as entity type 32, SimpleCollidable (reference: `tools/designed_spawns/generate.py`), so that it has a body a player can step onto, and faction 219 (derived)',
            },
            'provenance': 'guess',
            'basis': ('Between assessments the group goes on to the next one: WL48843 (4493, Gromka), WL48842 (4492, Iruki), WL48846 (4491 / 4494, the Seminar) and WL48850 (4345, Phineas and '
                      'Wrathbone); positions derived (WorldLocation2). Inside the first room the Launcher throws the players over (`launcher`) and the ready circle of the next boss opens at the last landing '
                      '(guess). To the Seminar and the Review Zone the group took a teleporter (objectives 4500 / 4501); the target groups of those objectives name creatures of other zones '
                      '(TargetGroup 7939: 52619, 7936: 20727), so the teleporter is in no table: a stand-in appears where the boss\'s ready circle was the moment he falls and carries each player who '
                      "walks into it, with the client's loading screen (`teleporter`; guess) `arrive`: where a player who takes the teleporter to an area is put down when that is not its gather volume. "
                      "The Review Zone: WL48294, the zone's other anchor, 137 m behind the gather volume of objective 4345 and facing the same way (derived position; guess: that it is the arrival "
                      'point; a tester on the client: the group arrives further back than the gather volume). The Seminar\'s point (`positions.seminar`: the ready circle; the teleporter stays at the anchor) is 1.4 m below WL48846: a tester on the client found the anchor 1.4 m above the floor there. The Seminar: WL48292, 19 m from its gather volume (derived position; a tester on the client placed the arrival at -19819.95, -945.21, -29494.92, 0.3 m from this anchor).'),
        },
    }
    srcs = doc.get('sources', [])
    for u in [JHE, WG, WF + 'Protogames_Academy', P0303, P0929, P0330,
              JH + 'invulnotron-471', JH + 'gromka-the-flamewitch-471', JH + 'iruki-boldbeard-471', JH + 'seek-n-slaughter-472', JH + 'borerbot-472',
              JH + 'super-invulnotron-472', JH + 'wrathbone-473']:
        if u not in srcs:
            srcs.append(u)
    doc['sources'] = srcs
    notes = [n for n in doc.get('notes', []) if not n.startswith('Level 2')]
    notes.append('Level 2 (docs/research/2026-10-12-protogames-academy.md): encounter scripts, kits, event 667 definition: tools/research/protogames_academy.py')
    doc['notes'] = notes
    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    write_definitions()
    print('patched protogames-academy.json: %d spawns, %d kits, %d bosses; wrote public_event_dungeons.json'
          % (len(doc['spawns']), len(doc['trash']), len(doc['encounters'])))


if __name__ == '__main__':
    main()
