#!/usr/bin/env python3
"""Ultimate Protogames, Level 1 and Level 2 (docs/research/2026-10-12-ultimate-protogames.md).

Patches apps/bezgelor_data/priv/data/instances/ultimate-protogames.json (the research pass that
produced the file is docs/dungeons/ultimate-protogames.md) and writes the dungeon's public event
definition (public_event_dungeons.json, event 594). Every value carries a label:

  derived    from the client tables (the table and row are in the basis)
  reference  from a public guide, an archived database page or a patch note (the URL is in the basis)
  guess      our extrapolation (the reasoning is in the basis)

What the client tables hold and do not hold: Creature2 has no link to its spells, so an ability
belongs to a creature when a Spell4 row's developer text names the encounter ("e2680 - Vending
Machine - ...", "Slimy Feast - ...", "e2675 - Hut-Hut - ...", "e2674 - ...", "e2678 - Sneaky Prison
- ...", "e2673 - Crate Destruction - ...", "Squirg - ...", "e2676 - Tank ...", "e2677 - Super Smash
- ...", "[UP] Critter - ..."); casts, cooldowns, telegraphs, interrupt armor spells and Moments of
Opportunity are the spells' own (derived). The health of the bosses is Jabbithole's (archived
creature pages, the final-game level 50 figures). The order of the abilities, their cadence, the
health thresholds, the rooms' waves and every score are not in any table or any surviving guide
(Dulfy's coverage ends in August 2014, six months before the dungeon): guess, said so in the basis.

    python3 tools/research/ultimate_protogames.py

Needs the research cache (tools/research/q.py; RESEARCH_CACHE=...) only for the Creature2
factions of new spawns; without it the factions already in the file stay.

The starts, bosses' places and doors of 2026-12 were measured on the client's geometry
(tools/placement_check/room_walk.py) and changed in the JSON by hand; they are carried here too, but
this script has not been run over the file since. Compare its output with the file before it replaces it.
"""
import json
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)

ROOT = os.path.join(HERE, '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
DOC_PATH = os.path.join(DATA, 'instances', 'ultimate-protogames.json')

_main_cache = os.environ.get('RESEARCH_CACHE_FALLBACK', '')  # e.g. the main checkout's cache, from a worktree
if 'RESEARCH_CACHE' not in os.environ and not os.path.isdir(os.path.join(HERE, '.cache')) and os.path.isdir(_main_cache):
    os.environ['RESEARCH_CACHE'] = _main_cache
sys.path.insert(0, HERE)
try:
    from q import row as _row  # noqa: E402
except Exception:  # no research cache: keep the factions already in the file
    _row = None

WF = 'https://wildstar.fandom.com/wiki/'
D4 = 'https://web.archive.org/web/20150316193131/https://forums.wildstar-online.com/forums/index.php?/topic/121661-game-update-03-feb-2015-the-protogames-initiative/'
JH = 'https://web.archive.org/web/'           # + the snapshot URL the fact store records (python3 -I tools/ground_truth/query.py creature <id>)
JHE = 'https://web.archive.org/web/20150317171612/http://www.jabbithole.com/public-events/ultimate-protogames-594'
JHA = 'https://web.archive.org/web/20150416193618/http://www.jabbithole.com/achievements/protogames-expert-5978'
FILM = 'https://www.youtube.com/watch?v=eZsj02Rm_NA'  # the film of a retail run
P0210 = WF + 'Patch_02/10/2015'
P0303 = WF + 'Patch_03/03/2015'
P0317 = WF + 'Patch_03/17/2015'
P0505 = WF + 'Patch_05/05/2015'
P0929 = WF + 'Patch_09/29/2015'
P0308 = WF + 'Patch_03/08/2017'
GT = 'apps/bezgelor_data/priv/data/ground_truth/jabbithole_creatures.json'

N = 'normal'


def nv(normal, veteran=None):
    """A value that differs by difficulty (BezgelorWorld.Script.EncounterSpec resolves it). The dungeon has one."""
    return {N: normal}


def ab(name, spell, first, every, target, label, basis, phases=None, jitter=0, hazard=None, burst=None,
       actions=None, difficulty=None, while_casting=False):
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
    if while_casting:
        a['while_casting'] = True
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


SIGNAL_MAP = lambda name, boss: {'signal': 'map', 'name': name, 'data': {'boss': boss}}  # noqa: E731
LEVEL = 50               # the instance is level 50 only (the client only queues it as Prime; creatures exist once)
HOSTILE = 691            # Creature2 faction of the invisible hazard casters of Kel Voreth (hostile to players)
HAZARD = 56572           # "Suppression Field" invisible unit: a caster that stands where a telegraph must be
DAMAGE_SCALE = 1.0       # the retail formula unscaled (the former 0.08 was a bot-simulator stopgap, GitHub #169)
ENRAGE_MIN = 10          # guess (see enrage())

# Jabbithole health (archived creature pages through the Wayback Machine, level 50, Group; the fact store:
# python3 -I tools/ground_truth/query.py creature <Creature2 id>). Game version of the page in the comment.
HP = {
    'hut_hut': 2400000,          # Drop 5, snapshot 2016-04-09
    'bev_o_rage': 2538856,       # Drop 5, snapshot 2022-05-19 (the page pools 33,882 to 2,538,856: the top is the level 50 figure)
    'slimy_feast': 2500014,      # Drop 4, snapshot 2015-04-17
    'elemental_master': 1302657,  # Drop 5, snapshot 2021-01-24
    'warden': 830314,            # Drop 4, snapshot 2015-04-18
    'mondos_monstrosity': 1369030,  # Drop 4, snapshot 2015-04-17
    'bubbles': 1430014,          # Drop 4, snapshot 2015-04-16
    'incinerator': 1000000,      # Drop 5, snapshot 2017-09-15
    'ruffles': 3420014,          # Drop 4, snapshot 2015-04-17
    'tank': 1563977,             # Drop 4, Busted Red Tank 62542
}
HP_PAGE = {
    'hut_hut': '20160409144059/http://www.jabbithole.com/npcs/hut-hut-204-veteran',
    'bev_o_rage': '20220519173501/http://www.jabbithole.com/npcs/bev-o-rage-177-veteran',
    'slimy_feast': '20150417133541/http://www.jabbithole.com/npcs/slimy-feast-167-veteran',
    'elemental_master': '20210124180401/http://www.jabbithole.com/npcs/elemental-master-162-veteran',
    'warden': '20150418094929/http://www.jabbithole.com/npcs/warden-167-veteran',
    'mondos_monstrosity': '20150417134251/http://www.jabbithole.com/npcs/mondos-monstrosity-164',
    'bubbles': '20150416193105/http://www.jabbithole.com/npcs/bubbles-169-veteran',
    'incinerator': '20170915065737/http://www.jabbithole.com/npcs/incinerator-173-veteran',
    'ruffles': '20150417025510/http://www.jabbithole.com/npcs/ruffles-181-veteran',
    'tank': None,
}


def tuning(key, health=None):
    return {N: {'health': health or HP[key], 'damage_scale': DAMAGE_SCALE}}


def tuning_basis(key):
    return ('health %d (reference, archived Jabbithole creature page %s%s, level 50, Group); damage scale %s, the retail formula unscaled (the former 0.08 was a bot-simulator stopgap, GitHub #169)'
            % (HP[key], JH, HP_PAGE[key], DAMAGE_SCALE))


def enrage(extra_scale=3.0, minutes=ENRAGE_MIN):
    """A soft enrage: every dungeon boss needs one at Level 1 (guess: no source gives any for this dungeon)."""
    return {'after_ms': minutes * 60000, 'actions': [{'damage_scale': round(DAMAGE_SCALE * extra_scale, 3)}, {'say': 'The audience is getting restless!'}]}


ENRAGE_BASIS = ('soft enrage after %d minutes (guess: no source gives an enrage for this dungeon; the longest optional time in the client table is Chronophobia, 10 minutes for a whole room)' % ENRAGE_MIN)


def hz(linger, creature=HAZARD, scale=DAMAGE_SCALE):
    return {'creature': creature, 'linger_ms': linger, 'level': LEVEL, 'faction': HOSTILE, 'damage_scale': scale}


def spawn(creature, count=1, radius=8.0, tag='adds', faction=None, attack=False, at=None):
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
    return a


# --------------------------------------------------------------------------------------
# Anchors (WorldLocation2 rows of world 2980, derived: docs/dungeons/ultimate-protogames.md)
# --------------------------------------------------------------------------------------

_doc0 = json.load(open(DOC_PATH))
ANCH = {a['world_location_id']: a['position'] for a in _doc0['anchors']}


def A(wl):
    return list(ANCH[wl])


LOBBY = A(42236)             # PublicEvent 594 anchor and the TalkTo objective 4535: the start lobby
ROOM_AT = {
    'hut_hut': A(46229), 'bev_o_rage': A(45901), 'slimy_feast': A(45907), 'elemental_hospital': A(41714),
    'prototentiary': A(41759), 'lost_and_found': A(41745), 'squirgnasium': A(41755), 'destruct_o_derby': A(41754),
    'petting_zoo': A(41741), 'hms_phineas': A(41756), 'proto_plunge': A(46473),
}
BEV_BUTTON = A(41747)        # objective 4669 "Use Bev-O-Rage" anchor (r7), next to the Vend-a-tron


def src(url, text):
    return '%s (%s)' % (text, url)


# --------------------------------------------------------------------------------------
# The bosses
# --------------------------------------------------------------------------------------

def boss_script(key, module, label, basis, enc):
    enc.setdefault('tuning', tuning(key))
    enc.setdefault('leash_range', 100.0)
    enc.setdefault('enrage', enrage())
    s = {'label': label, 'basis': basis + ' ' + tuning_basis(key) + '; ' + ENRAGE_BASIS, 'encounter': enc}
    if module:
        s['module'] = module
    return s


def sig(name, boss):
    return SIGNAL_MAP(name, boss)


def bev_script():
    cd = {'spells': [79320], 'armor': 0, 'window_ms': 10300, 'moo': 79329, 'shield': False, 'event': 'carbonated_destruction',
          'fail': {'hurt_share': 0.5}, 'name': 'Carbonated Destruction'}
    return boss_script(
        'bev_o_rage', 'UltimateProtogames.Boss',
        'derived (spells, telegraphs, interrupt armor, Moments of Opportunity) / reference (health, Carbonated Destruction, Stir, Shake, Reboot, Beverage Barrage, the coins) / guess (cadence, phases, thresholds, the shield window)',
        ('Spell4 "e2680 - Vending Machine - ..." rows are his kit (derived). Jabbithole lists Carbonated Destruction, Stir and Shake (reference, %s%s). '
         'Patch notes: "Reboot ... kicks players into the Gauntlet ... now removes the Carbonated Destruction DoT" (%s), "Exact Change 3.0 will now cast Beverage Barrage properly. The damage, castbar, and telegraphs have all been synced" (%s), '
         '"will now properly reset and begin combat in his Vend-bot position" (%s). The client objectives name the mechanics: stopping his anti-theft attempts gives coins (3207), fewer than five Spark hits (3205), '
         '20%% of his health within 15 s (3210), the obstacle course (3209). The Carbonated Destruction spell is a 10 s cast over a 50 m circle with "interrupt armor 0" and a 2 s Moment of Opportunity (79329); each interrupt that '
         'gets through it is "stopping his anti-theft attempt" and gives 25 coins here (guess: the Anti-Theft Protection Shield, Spell4 75064, is a 75 s cast that a script cannot end early, so it is not cast). '
         'Order and cadence are ours.' % (JH, HP_PAGE['bev_o_rage'], P0303, D4, P0929)),
        {
            'auto_attack': [71196, 71197],
            'stationary': True,
            'interrupt_armor': -1,
            'on_aggro': [sig('boss_engaged', 'bev_o_rage')],
            'on_reset': [sig('boss_reset', 'bev_o_rage')],
            'on_death': [sig('boss_down', 'bev_o_rage')],
            'phases': [
                ph(1, 100, 'guess', 'Sparks and Tri Burst: the opening (the client objective 3205 counts Spark hits)'),
                ph(2, 75, 'guess', 'Beverage Barrage and the first Carbonated Destruction'),
                ph(3, 50, 'guess (Reboot is derived)', 'Reboot (Spell4 79319) kicks the group into the Barrel Roll gauntlet, then Steam Blast and Lazer Spark',
                   on_enter=[{'cast': 79319, 'target': 'self'}]),
                ph(4, 25, 'guess', 'Everything faster; Carbonated Destruction twice as often'),
            ],
            'abilities': [
                ab('Spark', 71110, 6000, 11000, 'random_player', 'derived (spell: 2 m x 7.5 m square, 2 s cast) / guess (cadence)',
                   'Spell4 71110 "e2680 - Vending Machine - Spark - Base"; a Spark unit (Creature2 61469) on the player casts the square', jitter=1500,
                   hazard=hz(2300, creature=61469), burst={'count': 3, 'every_ms': 1200}, phases=[1, 2, 3]),
                ab('Spark', 71110, 5000, 8000, 'random_player', 'derived (spell) / guess (cadence)', 'as above, faster in the last phase',
                   jitter=1000, hazard=hz(2300, creature=61469), burst={'count': 4, 'every_ms': 1000}, phases=[4]),
                ab('Tri Burst', 71182, 12000, 17000, 'target', 'derived (spell: three 7.5 m 60 degree cones, 1.5 s cast) / guess (cadence)', 'Spell4 71182 "e2680 - Vending Machine - Tri Burst - Base"; client objective 3208 counts hits',
                   jitter=1500),
                ab('Beverage Barrage', 71515, 14000, 22000, 'random_player', 'derived (spell: 5 m x 9 m square, 0.25 s cast) / reference (the 2015-02-03 patch note) / guess (cadence)',
                   'Spell4 71515 "e2680 - Vending Machine - Beverage Barrage - Damage TAE"; random target selection 71615; a unit on each target casts the square',
                   jitter=2000, hazard=hz(600, creature=61469), burst={'count': 5, 'every_ms': 700}, phases=[2, 3, 4]),
                ab('Carbonated Destruction', 79320, 30000, 60000, 'self', 'derived (spell: 10 s cast, 50 m circle, interrupt armor 0, MoO 79329) / reference (name) / guess (cadence)',
                   'Spell4 79320 "e2680 - Vending Machine - Carbonated Destruction - BEAX"; the DoT 79322 follows a cast that completes', jitter=2000, phases=[2, 3]),
                ab('Carbonated Destruction', 79320, 20000, 40000, 'self', 'derived (spell) / guess (cadence)', 'as above, more often in the last phase', jitter=2000, phases=[4]),
                ab('Steam Blast', 72390, 18000, 24000, 'random_player', 'derived (spell: 2 m x 15 m square) / guess (cadence)', 'Spell4 72390 "e2680 - Vending Machine - Steam Blast - Base"',
                   jitter=2000, hazard=hz(1500, creature=61469), phases=[3, 4]),
                ab('Lazer Spark', 71111, 10000, 20000, 'random_player', 'derived (spell: a 20 m beam, 1 s cast) / guess (cadence)', 'Spell4 71111 "e2680 - Vending Machine - Lazer Spark - Base"',
                   jitter=2000, hazard=hz(1300, creature=61469), phases=[3, 4]),
            ],
            'extra': {
                'armored': [cd],
                'burst': {'pct': 20, 'ms': 15000, 'event': 'burst_20'},
                'basis': ('Carbonated Destruction: armor 0 and the 2 s Moment of Opportunity are the spell\'s own; if it completes every player loses half their health (guess: the DoT 79322 is the retail punishment); '
                          'an interrupt through it is an anti-theft attempt stopped: 25 coins, 3207 wants 75, so three (guess); '
                          'burst_20: 20% of his health within 15 s (the client objective 3210 "Out of Order")'),
            },
        })


def slimy_script():
    gastric = {'spells': [74681], 'armor': 0, 'window_ms': 7300, 'moo': 72392, 'shield': False, 'event': 'gastric_rupture', 'name': 'Gastric Rupture',
               'fail': {'hurt_share': 0.7}}
    devour = {'spells': [71350], 'armor': 1, 'window_ms': 7300, 'moo': None, 'shield': False, 'event': 'devour', 'name': 'Devour'}
    return boss_script(
        'slimy_feast', 'UltimateProtogames.SlimyFeast',
        'derived (spells, telegraphs, food and buff units, Moment of Opportunity) / reference (health, ability names, the food and bomb rule) / guess (cadence, phases, how food is fed and denied)',
        ('Spell4 "Slimy Feast - ..." rows are his kit (derived). Jabbithole lists Acid Reflux, Heat Wave, Radioactive Waste, Devour, Loftite Lift, Sputter, Splattered Parts and Gastric Rupture (reference, %s%s). '
         'The client objectives name the rule: deprive him of food for 30 s (3148), feed him ten pieces without a purge (3149), purge him with a bomb within 15 s (3150), kill him in three minutes (3151), '
         'give him all three food buffs at once (3152). The food units are Creature2 61537-61540 (Loftite, Accelerite, power cell, explosive barrel) and the Sludgeon Bomb 61541; Gastric Rupture is a 7 s cast over a 100 m circle '
         'followed by a 10 s Moment of Opportunity (72392). The script is ours: food appears, he runs to it and eats it unless the group destroys it; a bomb makes him purge.' % (JH, HP_PAGE['slimy_feast'])),
        {
            'auto_attack': [71105, 71106],
            'interrupt_armor': -1,
            'on_aggro': [sig('boss_engaged', 'slimy_feast')],
            'on_reset': [sig('boss_reset', 'slimy_feast'), {'despawn': 'food'}],
            'on_death': [sig('boss_down', 'slimy_feast'), {'despawn': 'food'}],
            'phases': [
                ph(1, 100, 'guess', 'Acid Reflux and Heat Wave; food starts to drop'),
                ph(2, 66, 'guess', 'Sputter joins; he is hungrier (more food, faster)'),
                ph(3, 33, 'guess', 'Splattered Parts and Devour: Hangry'),
            ],
            'abilities': [
                ab('Acid Reflux', 72525, 8000, 14000, 'random_player', 'derived (spell: 3 m circle, 0.3 s cast; the damage proxy 72524 summons an Acid Reflux unit) / reference (name) / guess (cadence)',
                   'Spell4 72525 "Slimy Feast - Acid Reflux - Proxy 2"; Creature2 66249 "Acid Reflux - PPAE Unit" casts it', jitter=1500, hazard=hz(700, creature=66249), burst={'count': 3, 'every_ms': 900}),
                ab('Heat Wave', 72475, 20000, 40000, 'self', 'derived (spell: a 10 s channel, four rotating 8 m 90 degree cones) / reference (name) / guess (cadence)',
                   'Spell4 72475 "Slimy Feast - Heat Wave"; the cones 72492-72495', jitter=2000),
                ab('Sputter', 77471, 14000, 24000, 'self', 'derived (spell: missiles on three targets, 3 m circles, 1.5 s cast) / reference (name) / guess (cadence)', 'Spell4 77471 "Slimy Feast - Sputter - Base - BEAX"',
                   jitter=2000, phases=[2, 3]),
                ab('Splattered Parts', 72414, 10000, 18000, 'random_player', 'derived (spell: 2.5 m circle on a player) / reference (name) / guess (cadence)', 'Spell4 72415 "Slimy Feast - Splattered Parts - PPAE for Player"',
                   jitter=2000, phases=[3], hazard=hz(900, creature=66249)),
                ab('Devour', 71350, 22000, 40000, 'target', 'derived (spell: 7 s cast, knockdown 3 s; the devoured player is disabled) / reference (name) / guess (cadence, armor)',
                   'Spell4 71350 "Slimy Feast - Devour Player"', jitter=2000, phases=[3]),
            ],
            'extra': {
                'armored': [gastric, devour],
                'food': {
                    'drop_every_ms': [24000, 18000, 14000],   # per phase
                    'first_ms': 8000, 'eat_after_ms': 9000, 'spawn_radius': 22.0, 'bomb_one_in': 5,
                    'crystals': {'loftite': 61537, 'accelerite': 61538, 'radioactive': 61539, 'explosive': 61540}, 'bomb': 61541, 'food': 61525,
                    'buff_spells': {'loftite': 71189, 'accelerite': 71190, 'radioactive': 71191, 'explosive': 71192},
                    'buff_for_ms': 40000, 'item_health': 4000,
                    'gastric_after_bomb_ms': 1500, 'no_soup_ms': 30000, 'binge': 10,
                },
                'basis': ('food: one item every 24 / 18 / 14 s (by phase), one in five a Sludgeon Bomb (guess); he runs to the nearest and eats it 9 s after it lands unless the group kills it (item health is a guess); '
                          'a crystal gives its buff (Loftite Lift 71222 knock-ups, Accelerite Dash 71226, Radioactive Waste 71228, Sputter 77471 at 79343) for 40 s; a bomb makes him cast Gastric Rupture (7 s, armor 0) '
                          'which a group should interrupt for the 10 s Moment of Opportunity; after a completed Rupture everyone loses 70% health (guess)'),
            },
        })


def hut_script():
    return boss_script(
        'hut_hut', 'UltimateProtogames.HutHut',
        'derived (spells, telegraphs, absorb shield, fumble, endzone and lineman units) / reference (health, ability names, the football rule) / guess (cadence, phases, the football is simplified)',
        ('Spell4 "e2675 - Hut-Hut - ..." rows are his kit (derived). Jabbithole lists Swipe, Tackle, Going All The Way and Celebration Dance (reference, %s%s). '
         'The client objectives name the rules: force a fumble within 30 s (2878), score without fumbling the Protostar Intern (2879), score an extra point (4541, 2880), do not let him score (2882), '
         'beat him in five minutes (2884). Going All The Way is a line charge with a 35 s absorb shield (72695); breaking it makes him Fumble (Butterfingers 72698); if it holds he scores (the Boss Touchdown, 72061) and '
         'dances (Celebration Dance 71709, 5 s, Lowered Morale 71710). "Players now respawn inside of the starter ring upon a wipe" (%s). Team Evil linemen (61691) and special teams (63032, 65694) come with him. '
         'Carrying the Intern to the Player Endzone (61608) is not built: the group scores by breaking the shield.' % (JH, HP_PAGE['hut_hut'], P0303)),
        {
            'auto_attack': [71107, 71108],
            'interrupt_armor': -1,
            'on_aggro': [sig('boss_engaged', 'hut_hut')],
            'on_reset': [sig('boss_reset', 'hut_hut'), {'despawn': 'adds'}],
            'on_death': [sig('boss_down', 'hut_hut'), {'despawn': 'adds'}],
            'phases': [
                ph(1, 100, 'guess', 'Swipe and Tackle; Going All The Way every 45 s; two linemen'),
                ph(2, 66, 'guess', 'special teams join (Self-Destruct, Force Fumble)', on_enter=[spawn(63032, count=2, radius=12.0, tag='adds', faction=1322, attack=True)]),
                ph(3, 33, 'guess', 'Strength In Numbers: more linemen, faster charges', on_enter=[spawn(61691, count=2, radius=12.0, tag='adds', faction=1322, attack=True)]),
            ],
            'abilities': [
                ab('Tackle', 71240, 14000, 20000, 'random_player', 'derived (spell: 20 m circle, 1.5 s cast, forced move) / reference (name) / guess (cadence)', 'Spell4 71240 "e2675 - Hut-Hut - Tackle"', jitter=2000),
                ab('Strength In Numbers', 77618, 4000, None, 'self', 'derived (spell: a 25 m aura, +25% damage dealt, 75% less damage taken near his linemen) / guess (applied at the pull)', 'Spell4 77618 "e2675 - Hut-Hut - Buff Aura"'),
                ab('Linemen', None, 2000, None, 'self', 'derived (creature) / guess (two at the pull)', 'Creature2 61691 "Team Evil Lineman"', actions=[spawn(61691, count=2, radius=12.0, tag='adds', faction=1322, attack=True)]),
            ],
            'extra': {
                'armored': [],
                'charge': {
                    'spell': 71261, 'shield_spell': 72695, 'fumble_spell': 72698, 'dance_spell': 71709, 'moo_spell': 71612,
                    'every_ms': [45000, 45000, 32000], 'first_ms': 20000, 'shield_ms': 35000, 'shield_share': 0.035, 'fumble_stun_ms': 8000, 'dance_ms': 5000,
                },
                'basis': ('Going All The Way: the absorb shield is 3.5% of his health (guess) and has to be broken in 35 s (derived: the shield channel); broken it is a Fumble (stun 8 s, guess) and the 15 s Touchdown Vulnerability (71612); '
                          'unbroken he scores, dances 5 s and the group is Lowered Morale (71710); charges every 45 s, 32 s in the last phase (guess)'),
            },
        })


def elemental_script():
    forms = [('fire', 'Fire', 'Blast Back', 75920, 'Fire Storm', 75921, 72013), ('water', 'Water', 'Ice Field', 75925, 'Cold Snap', 75926, 72014),
             ('air', 'Air', 'Lightning Field', 75922, 'Conjure Twister', 75924, 72015), ('earth', 'Earth', 'Restless Roots', 75928, 'Rapid Overgrowth', 75929, 72016)]
    phases = [ph(1, 100, 'guess', 'Fire form (Elemental Roulette 75893 chooses the form; Fire Attuned 72013)', on_enter=[{'cast': 72013, 'target': 'self'}, {'set_phase_after': 22000, 'phase': 2}])]
    abilities = []
    ids = {}
    n = 1
    for rnd in range(2):
        for k, (key, name, a1n, a1, a2n, a2, att) in enumerate(forms):
            pid = n
            ids[(rnd, key)] = pid
            if n > 1:
                phases.append(ph(pid, 0, 'guess', '%s form (Elemental Roulette 75893, %s Attuned %d)' % (name, name, att),
                                 on_enter=[{'cast': att, 'target': 'self'}] + ([{'set_phase_after': 22000, 'phase': n + 1}] if n < 8 else [])))
            n += 1
    # the first phase of each round enters by time (set_phase_after), health_below 0 = never by damage
    for p in phases[1:]:
        p['health_below'] = 0.0
    phases.append(ph(9, 20, 'guess', 'Below 20%: every form at once (the roulette stops)', on_enter=[{'cast': 72013, 'target': 'self'}]))
    for rnd in range(2):
        for k, (key, name, a1n, a1, a2n, a2, att) in enumerate(forms):
            pid = ids[(rnd, key)]
            abilities.append(ab(a1n, a1, 3000, 9000, 'random_player' if key in ('air', 'water') else 'self',
                                'derived (spell %d, "e2674 - Mini Boss - %s - Telegraph #1") / reference (name) / guess (cadence)' % (a1, name), 'Spell4 %d' % a1, jitter=1000, phases=[pid, 9] if rnd == 0 else [pid]))
            abilities.append(ab(a2n, a2, 8000, 12000, 'random_player' if key in ('fire', 'earth') else 'self',
                                'derived (spell %d, "e2674 - Mini Boss - %s - Telegraph #2") / reference (name) / guess (cadence)' % (a2, name), 'Spell4 %d' % a2, jitter=1000, phases=[pid, 9] if rnd == 0 else [pid]))
    return boss_script(
        'elemental_master', None,
        'derived (spells, telegraphs, the attunement and booster spells, the four disguises) / reference (health, ability names) / guess (form order and length, the second round)',
        ('Spell4 "e2674 - Mini Boss - ..." rows are his kit (derived). Jabbithole lists Elemental Bolt, Blast Back, Elemental Missile, Burning, Rapid Overgrowth, Swat, Pound, Restless Roots, Ice Field, Conjure Twister, Lingering Venom, Cold Snap '
         'and Lightning Field (reference, %s%s). He has four disguises (Creature2 67340-67343) and "Elemental Roulette" (75893) changes his form; the client calls him the Mixed Wave miniboss. The order and the 22 s a form lasts are ours; '
         'two rounds of the four forms, then every form at once below 20%%.' % (JH, HP_PAGE['elemental_master'])),
        {
            'auto_attack': [76215, 76216],
            'interrupt_armor': -1,
            'on_aggro': [sig('boss_engaged', 'elemental_master')],
            'on_reset': [sig('boss_reset', 'elemental_master')],
            'on_death': [sig('boss_down', 'elemental_master')],
            'phases': phases,
            'abilities': abilities,
            'extra': {'basis': 'forms: fire, water, air, earth, 22 s each, twice (guess); below 20% every ability (guess)'},
        })


def prisons():
    """Gatekeeper (Creature2 62428, no archived page) and Warden (62324)."""
    gk_hp = 771409
    gate = {
        'label': 'derived (spells, telegraphs, Moment of Opportunity) / guess (health, which of the Sneaky Prison spells are his, cadence, thresholds)',
        'basis': ('Spell4 "e2678 - Sneaky Prison - ..." rows: Divide and Conquer (72538, three 12 m 45 degree cones), Lockdown (72543, pull), Smoke \'em Out (72544, 5 s cast, blind), Control the Battlefield (72586) and Shield Matrix '
                  '(72590, a 180 s channel with a 50 m 90 degree protected quadrant) are the gate guardian\'s kit by name (guess: the table does not say which creature casts which, and no archived page lists the Gatekeeper). '
                  'Health %d is the client\'s creature formula (derived: no page of his exists). Damage scale %s. ' % (gk_hp, DAMAGE_SCALE) + ENRAGE_BASIS),
        'encounter': {
            'tuning': {N: {'health': gk_hp, 'damage_scale': DAMAGE_SCALE}},
            'leash_range': 90.0,
            'auto_attack': [72717, 72718],
            'interrupt_armor': -1,
            'on_aggro': [sig('boss_engaged', 'gatekeeper')],
            'on_reset': [sig('boss_reset', 'gatekeeper'), {'despawn': 'adds'}],
            'on_death': [sig('boss_down', 'gatekeeper'), {'despawn': 'adds'}],
            'enrage': enrage(),
            'phases': [
                ph(1, 100, 'guess', 'Divide and Conquer and Lockdown'),
                ph(2, 60, 'guess', 'Smoke \'em Out and the Shield Matrix: only the unprotected quadrants can be hit'),
                ph(3, 30, 'guess', 'Control the Battlefield and Detain', on_enter=[spawn(62322, count=2, radius=10.0, tag='adds', faction=1322, attack=True)]),
            ],
            'abilities': [
                ab('Divide and Conquer', 72538, 6000, 14000, 'random_player', 'derived (spell: three cones, 4 s cast) / guess (cadence)', 'Spell4 72538 "e2678 - Sneaky Prison - Divide and Conquer - Base"', jitter=1500),
                ab('Lockdown', 72543, 12000, 22000, 'self', 'derived (spell: tech damage and a pull) / guess (cadence)', 'Spell4 72543 "e2678 - Sneaky Prison - Lockdown - Base"', jitter=2000),
                ab('Smoke \'em Out', 72544, 15000, 26000, 'self', 'derived (spell: 5 s cast, circles that blind) / guess (cadence)', 'Spell4 72544', jitter=2000, phases=[2, 3]),
                ab('Shield Matrix', 72632, 20000, 50000, 'self', 'derived (spell: a protected quadrant) / guess (cadence)', 'Spell4 72632 "e2678 - Sneaky Prison - Shield Matrix - Base"', jitter=2000, phases=[2, 3]),
                ab('Control the Battlefield', 79083, 14000, 30000, 'self', 'derived (spell: subdue, stun and walls) / guess (cadence)', 'Spell4 79083 "Control the Battlefield - Find Random Target"', jitter=2000, phases=[3]),
                ab('Detain', 75966, 18000, 28000, 'self', 'derived (spell: a 4 s cast, root) / guess (cadence)', 'Spell4 75966 "e2678 - Sneaky Prison - Detain - Find Random Target - Standard"', jitter=2000, phases=[3]),
            ],
        },
    }
    warden = boss_script(
        'warden', None,
        'derived (spells, telegraphs) / reference (health, ability names) / guess (cadence, thresholds, the Radio Reinforcements)',
        ('Jabbithole lists Ripper, Guillotine and Shredder Slice (reference, %s%s). Guillotine (72579, a 12 m 60 degree cone, 2 s cast), Lunge (72599, knockdown), Tear (72602) and Radio Reinforcements (72179, a 5 s cast that '
         'summons a heavy guard, an overwatch guard and a guard dog) are the "Sneaky Prison" spells that fit a melee boss (guess). The client objective 2855 wants him dead within 90 s ("Undetectable").' % (JH, HP_PAGE['warden'])),
        {
            'auto_attack': [72473, 72474],
            'interrupt_armor': -1,
            'on_aggro': [sig('boss_engaged', 'warden')],
            'on_reset': [sig('boss_reset', 'warden'), {'despawn': 'adds'}],
            'on_death': [sig('boss_down', 'warden'), {'despawn': 'adds'}],
            'phases': [ph(1, 100, 'guess', 'Guillotine and Lunge'), ph(2, 60, 'guess', 'Radio Reinforcements'), ph(3, 30, 'guess', 'Tear: bleeds')],
            'abilities': [
                ab('Guillotine', 72579, 7000, 13000, 'target', 'derived (spell) / reference (name) / guess (cadence)', 'Spell4 72579 "e2678 - Sneaky Prison - Guillotine - Base"', jitter=1500),
                ab('Lunge', 72599, 11000, 19000, 'random_player', 'derived (spell: 2.3 s cast, knockdown) / guess (cadence)', 'Spell4 72599 "e2678 - Sneaky Prison - Lunge - Base"', jitter=2000),
                ab('Radio Reinforcements', 72179, 16000, 45000, 'self', 'derived (spell: 15 m circle, 5 s cast, summons 62321, 62322, 62323) / guess (cadence)', 'Spell4 72179 "e2678 - Sneaky Prison - Radio Reinforcements - Base"',
                   jitter=2000, phases=[2, 3], actions=[spawn(62322, count=1, radius=8.0, tag='adds', faction=1322, attack=True), spawn(62323, count=1, radius=8.0, tag='adds', faction=1322, attack=True)]),
                ab('Tear', 72602, 9000, 12000, 'target', 'derived (spell: 7 m cone, bleed) / guess (cadence)', 'Spell4 72602 "e2678 - Sneaky Prison - Tear - Base"', jitter=1500, phases=[3]),
            ],
        })
    return gate, warden


def mondo_script():
    pursuit = {'spells': [72818], 'armor': 1, 'window_ms': 1800, 'moo': 72820, 'shield': False, 'event': 'burrowed_pursuit', 'name': 'Burrowed Pursuit'}
    shield = {'spells': [75310], 'armor': 0, 'window_ms': 5000, 'moo': 77015, 'shield': True, 'event': 'crate_shield', 'name': 'Shield'}
    return boss_script(
        'mondos_monstrosity', 'UltimateProtogames.Boss',
        'derived (spells, telegraphs, Moments of Opportunity) / reference (health, ability names) / guess (cadence, thresholds, which spells are his)',
        ('Jabbithole lists Piercing Poison, Earthquake and Snap (reference, %s%s). The "e2673 - Crate Destruction" spells that fit a miniboss: Pinch (72814) and Snap (72815) with the Piercing Poison stacks (75312), Earthquake (72816, an 8.25 s channel), '
         'Burrowed Pursuit (72818, summons an invisible crate monster, Moment of Opportunity 72820), Entomb (72821), Pounce (72797), Crush (75322), Shield (75310, a 5 s channel) and Report in Triplicate! (76785) (guess for the assignment). '
         'The client objectives 2926 and 2941 want him dead within 60 s of the big crate breaking.' % (JH, HP_PAGE['mondos_monstrosity'])),
        {
            'auto_attack': [72814, 72815],
            'interrupt_armor': -1,
            'on_aggro': [sig('boss_engaged', 'mondos_monstrosity')],
            'on_reset': [sig('boss_reset', 'mondos_monstrosity')],
            'on_death': [sig('boss_down', 'mondos_monstrosity')],
            'phases': [ph(1, 100, 'guess', 'Earthquake and Pounce'), ph(2, 65, 'guess', 'Burrowed Pursuit and Entomb'), ph(3, 30, 'guess', 'Shield, Crush and Report in Triplicate!')],
            'abilities': [
                ab('Earthquake', 72816, 9000, 24000, 'self', 'derived (spell: 8.25 s channel, damage and knock on each pulse 77247) / reference (name) / guess (cadence)', 'Spell4 72816 "e2673 - Crate Destruction - Earthquake - Base"', jitter=2000),
                ab('Pounce', 72797, 14000, 20000, 'random_player', 'derived (spell: 1 s cast, forced move) / guess (cadence)', 'Spell4 72797 "e2673 - Crate Destruction - Pounce - Base"', jitter=2000),
                ab('Burrowed Pursuit', 72818, 18000, 32000, 'self', 'derived (spell: 1.5 s cast, summons the crate monster 63092; MoO 72820) / guess (cadence)', 'Spell4 72818 "e2673 - Crate Destruction - Burrowed Pursuit - Base"', jitter=2000, phases=[2, 3]),
                ab('Entomb', 72821, 12000, 22000, 'random_player', 'derived (spell: 1.5 s cast, 20 s disable) / guess (cadence)', 'Spell4 72821 "e2673 - Crate Destruction - Entomb - Base"', jitter=2000, phases=[2, 3]),
                ab('Shield', 75310, 12000, 40000, 'self', 'derived (spell: 5 s channel, 99% damage reduction) / guess (cadence)', 'Spell4 75310 "e2673 - Crate Destruction - Shield - Base"', jitter=2000, phases=[3]),
                ab('Crush', 75322, 9000, 16000, 'target', 'derived (spell) / guess (cadence)', 'Spell4 75322 "e2673 - Crate Destruction - Crush - Base"', jitter=2000, phases=[3]),
                ab('Report in Triplicate!', 76785, 16000, 26000, 'random_player', 'derived (spell: 1 s cast, stun 2 s) / guess (cadence)', 'Spell4 76785 "e2673 - Crate Destruction - Report in Triplicate! - Base"', jitter=2000, phases=[3]),
            ],
            'extra': {'armored': [pursuit, shield], 'basis': 'Burrowed Pursuit has one point of armor and a 4.5 s Moment of Opportunity, the Shield one point and the 4 s MoO "with points" (77015) (guess)'},
        })


def bubbles_script():
    pulverize = {'spells': [72140], 'armor': 1, 'window_ms': 15300, 'moo': 76675, 'shield': False, 'event': 'pulverize', 'name': 'Pulverize', 'fail': {'ability': 'Pound'}}
    return boss_script(
        'bubbles', 'UltimateProtogames.Bubbles',
        'derived (spells, telegraphs, Moment of Opportunity, the squirg units) / reference (health, ability names, the ink shield phase) / guess (cadence, thresholds, the shield rule)',
        ('Jabbithole lists Swipe, Leeching Squirg and Pulverize (reference, %s%s). Pulverize (72140) is a 15 s cast of ground pounds (72142, 5x damage each; the client objective 3200 "Jump Jump" counts 15); '
         'Squirg Toss (72191) throws a Leeching Squirg (72194, a damage-over-time that disorients); Call of the Squirg (72196, a 3 s cast and a 55 s channel) is the ink shield: "Squirg now stop chasing players at the end of his Ink Shield phase" and '
         '"Squirglings during his ink phase will no longer all target the same player" (%s). Bubbles is the Squirg Gorganoth (Creature2 62010). The shield phases at 66%% and 33%% and their rule (he is untouchable until his squirglings are down) are ours.' % (JH, HP_PAGE['bubbles'], P0929)),
        {
            'auto_attack': [72137, 72138],
            'interrupt_armor': -1,
            'on_aggro': [sig('boss_engaged', 'bubbles')],
            'on_reset': [sig('boss_reset', 'bubbles'), {'despawn': 'squirglings'}],
            'on_death': [sig('boss_down', 'bubbles'), {'despawn': 'squirglings'}],
            'phases': [ph(1, 100, 'guess', 'Pulverize and Squirg Toss'), ph(2, 66, 'reference (the ink shield phase exists) / guess (66%)', 'Ink Shield: Call of the Squirg'), ph(3, 33, 'reference / guess (33%)', 'Ink Shield again')],
            'abilities': [
                ab('Squirg Toss', 72191, 8000, 16000, 'random_player', 'derived (spell: 0.5 s cast, Leeching Squirg 72194) / reference (name) / guess (cadence)', 'Spell4 72191 "Squirg - Gorganoth - Squirg Toss"', jitter=2000),
                ab('Pulverize', 72140, 14000, 38000, 'self', 'derived (spell: 15 s cast, ground pounds 72142; MoO 76675) / reference (name) / guess (cadence)', 'Spell4 72140 "Squirg - Gorganoth - Pulverize"', jitter=2000),
                ab('Pound', 72142, 3600000, None, 'random_player', 'derived (spell: 0.6 s cast, 5x damage, the part 2 of Pulverize) / reference (15 pounds: objective 3200) / guess (one every 0.9 s)',
                   'Spell4 72142 "Squirg - Gorganoth - Pulverize - Part 2"; started by the module when a Pulverize completes (its first_ms is an hour: it never starts by itself)', hazard=hz(900), burst={'count': 15, 'every_ms': 900}, while_casting=True),
            ],
            'extra': {
                'armored': [pulverize],
                'pounds': {'spell': 72142, 'count': 15, 'every_ms': 900, 'creature': HAZARD},
                'ink': {'spell': 72196, 'phases': [2, 3], 'squirglings': 62371, 'count': 4, 'shield_ms': 40000},
                'basis': ('Pulverize: 15 pounds, one a second on random players after the 15 s cast if it was not interrupted (guess); an interrupt gives MoO 76675 (4 s). Ink Shield: untouchable while '
                          'his four squirglings live or 40 s pass (guess)'),
            },
        })


def incinerator_script():
    return boss_script(
        'incinerator', None,
        'derived (spells, telegraphs, Moment of Opportunity) / reference (health, ability names) / guess (cadence, thresholds)',
        ('Jabbithole lists On Fire, Incinerate and Blast (reference, %s%s). Incinerate (72616) is a 2 s cast line with the On Fire debuff (72628) and the 15 s Turret Vulnerability (77314); '
         'Heal (77333) is his combat heal. The Environmentalist objective (2873) wants On Fire to hit one player the whole room.' % (JH, HP_PAGE['incinerator'])),
        {
            'auto_attack': [72615],
            'stationary': True,
            'interrupt_armor': -1,
            'on_aggro': [sig('boss_engaged', 'incinerator')],
            'on_reset': [sig('boss_reset', 'incinerator')],
            'on_death': [sig('boss_down', 'incinerator')],
            'phases': [ph(1, 100, 'guess', 'Incinerate on one player'), ph(2, 50, 'guess', 'Incinerate faster, Heal')],
            'abilities': [
                ab('Incinerate', 72616, 6000, 14000, 'random_player', 'derived (spell: 2 s cast, a line, On Fire 72628, MoO 77314) / reference (name) / guess (cadence)', 'Spell4 72616 "e2676 - Turret - Line Attack (Proxy)"', jitter=1500),
                ab('Heal', 77333, 25000, 45000, 'self', 'derived (spell) / guess (cadence)', 'Spell4 77333 "e2676 - Turret - Combat Heal"', jitter=2000, phases=[2]),
                ab('Incinerate', 72616, 12000, 9000, 'random_player', 'derived (spell) / guess (cadence)', 'as above, faster in the second phase', jitter=1000, phases=[2]),
            ],
        })


def ruffles_script():
    return boss_script(
        'ruffles', None,
        'derived (spells, the final-game "BEAX" rows) / reference (health, older ability names) / guess (cadence, thresholds, what the eggs hatch)',
        ('Jabbithole (Drop 4, 2015-04) lists Tear, Swipe and Crush (reference, %s%s): "[UP] Critter - Ravenok" Auto-Attack #1 and #2 (75270, 75271) and Crush (75273, proxy 75278). The tables of the final game '
         '(post-Reloaded, rows tagged BEAX) add Pounce (77293, 0.5 s cast, 16 m), Chomp (77309), Rush (77312), Lay Eggs (77267, a 7.3 s cast) and Grow (77272) and a "Tasty Jabbits" row (77290); we use the final set. '
         'He is the "Rampant Ravenok" critter the group hunts (challenge 4561 "Hunt Ruffles"); the rampage at half health is ours.' % (JH, HP_PAGE['ruffles'])),
        {
            'auto_attack': [75270, 75271],
            'interrupt_armor': -1,
            'on_aggro': [sig('boss_engaged', 'ruffles')],
            'on_reset': [sig('boss_reset', 'ruffles')],
            'on_death': [sig('boss_down', 'ruffles')],
            'phases': [ph(1, 100, 'guess', 'Pounce, Chomp and Crush'), ph(2, 50, 'guess', 'Rampage: Rush, Lay Eggs and faster casts')],
            'abilities': [
                ab('Pounce', 77293, 7000, 13000, 'random_player', 'derived (spell: 0.5 s cast, 16 m, BEAX row) / guess (cadence)', 'Spell4 77293 "[UP] Critter - Ravenok - Pounce - Base - BEAX"', jitter=2000),
                ab('Chomp', 77309, 5000, 9000, 'target', 'derived (spell: 0.35 s cast, BEAX row) / guess (cadence)', 'Spell4 77309 "[UP] Critter - Ravenok - Chomp - Base - BEAX"', jitter=1500),
                ab('Crush', 75273, 10000, 16000, 'random_player', 'derived (spell) / reference (name, Drop 4) / guess (cadence)', 'Spell4 75273 "[UP] Critter - Ravenok - Crush - Base"', jitter=2000),
                ab('Rush', 77312, 12000, 18000, 'random_player', 'derived (spell: 20 m, BEAX row) / guess (cadence)', 'Spell4 77312 "[UP] Critter - Ravenok - Rush - Base - BEAX"', jitter=2000, phases=[2]),
                ab('Lay Eggs', 77267, 20000, 40000, 'self', 'derived (spell: a 7.3 s cast, BEAX row) / guess (cadence; the eggs 77274 / 77276 are the spell\'s own)', 'Spell4 77267 "[UP] Critter - Ravenok - Lay Eggs - Base - BEAX"', jitter=2000, phases=[2]),
            ],
        })


def marauder_script():
    """The light marauder (Grimvoid Brawler 61822), the 'encounter' of the Phineas room."""
    return {
        'label': 'derived (spells) / reference (health, ability names) / guess (cadence)',
        'basis': ('Jabbithole lists Left Jab, Right Hook and Uppercut for the Grimvoid Brawler (reference, archived creature page, fact store: python3 -I tools/ground_truth/query.py creature 61822); health 62,700 (reference). '
                  'Uppercut is Spell4 72478 "e2677 - Super Smash - Uppercut - Base". The light marauder is the room\'s basic wave unit. Damage scale %s.' % DAMAGE_SCALE),
        'encounter': {
            'tuning': {N: {'health': 62700, 'damage_scale': DAMAGE_SCALE}},
            'leash_range': 80.0, 'auto_attack': [72470, 72026], 'events': False,
            'abilities': [ab('Uppercut', 72478, 6000, 12000, 'target', 'derived (spell: 1 s cast, forced move) / reference (name) / guess (cadence)', 'Spell4 72478', jitter=2000)],
            'phases': [ph(1, 100, 'derived', 'a wave unit: no thresholds')],
        },
    }


# --------------------------------------------------------------------------------------
# Kits: the creatures that come with the rooms (Creature2 rows tagged [UP]); data only except where a module is named
# --------------------------------------------------------------------------------------

# Health of the wave units, guards and critters: the original game's (guesses of 12,000 to 150,000 until 1.2.13). The things to
# break (crystals, barrels, crates) keep ours. place_health.json has the one value that lowers the place again.
PAGE_HEALTH = {62451: 398594, 62452: 426600, 62468: 412147, 62469: 412095, 62470: 385042, 62471: 328692, 62472: 404843}  # reference
RATIO_HEALTH = {62473: 398647}  # derived: the formula's 478,376 by the ratio (1.2) of the other seven's pages to theirs
FORMULA_HEALTH = {61691: 226783, 63032: 849458, 62321: 583113, 62322: 533113, 62323: 303113, 62320: 525932, 62576: 129307,
                  61992: 188771, 62371: 195415, 62011: 511988, 62595: 16611, 62597: 9930, 62598: 400300, 62674: 868000,
                  62266: 195415, 62267: 554197, 62270: 195415}  # derived
HEALTH_SOURCE = [(PAGE_HEALTH, "health the archived page's (reference)"),
                 (RATIO_HEALTH, "health the client's creature formula by the ratio of the other seven's pages to theirs (derived)"),
                 (FORMULA_HEALTH, "health the client's creature formula (derived)")]


def kit(tid, name, ids, spells, hp, armor=None, note=None, stationary=False, auto=True, invulnerable=False, passive=False, leash=80.0,
        module=None, extra=None, phases=None, label=None):
    """spells: [(name, spell, first, every, target, label)] -> one phase, abilities with guessed cadence."""
    cid = ids[N] if isinstance(ids, dict) else ids
    for healths, source in HEALTH_SOURCE:
        if cid in healths:
            hp = healths[cid]
            note = re.sub(r'health a guess( \(the light marauder has 62,700 in Jabbithole\))?', source, note or '')
    abilities = []
    for s in spells:
        nm, spell, first, every, target, lab = s[:6]
        a = ab(nm, spell, first, every, target, lab, 'Spell4 %s; the kit is the Spell4 rows named for the encounter (derived), the cadence is ours' % json.dumps(spell, separators=(',', ':')), jitter=1000 if every else 0)
        abilities.append(a)
    enc = {'leash_range': leash, 'auto_attack': auto, 'events': False, 'abilities': abilities,
           'phases': phases or [ph(1, 100, 'derived', 'one phase: adds have no thresholds')],
           'tuning': {N: {'health': hp, 'damage_scale': DAMAGE_SCALE}}}
    if armor is not None:
        enc['interrupt_armor'] = armor
    if stationary:
        enc['stationary'] = True
    flags = {}
    if invulnerable:
        flags['invulnerable'] = True
    if passive:
        flags['passive'] = True
    if flags:
        enc['on_spawn'] = [{'flags': flags}]
    if extra:
        enc['extra'] = extra
    s = {'label': label or 'derived (spells) / reference (kit) / guess (cadence, health)',
         'basis': 'Cadences and health are guesses unless the basis names a source; casts, telegraphs and cooldowns are the spells\' own', 'encounter': enc}
    if module:
        s['module'] = module
    return {'id': tid, 'name': name, 'role': 'trash', 'creature_id': {N: ids} if not isinstance(ids, dict) else ids, 'source': 'derived',
            'basis': note or 'Creature2 %s' % json.dumps(ids), 'script': s}


def S(name, spell, first, every, target, lab='derived (spell) / guess (cadence)'):
    return (name, spell, first, every, target, lab)


WAVE_HP = 70000      # guess; every wave unit has its own (HEALTH_SOURCE)
CRIT_HP = 12000      # guess; every critter has its own (HEALTH_SOURCE)
CRATE_HP = 3000      # guess: one smash of a group
FOOD_HP = 4000


def kits():
    k = []
    # Hut-Hut room
    e = kit('team-evil-lineman', 'Team Evil Lineman', 61691,
            [S('Shock Wave', 75745, 6000, 12000, 'self', 'derived (spell: rings 5-6 and 8-9 m) / guess (cadence)'),
             S('Bionic Bash', 75746, 12000, 20000, 'target', 'derived (spell: 5.5 s cast, 15 m cones, knockback) / guess (cadence)')],
            90000, note='Creature2 61691 "[UP] e2675 - Hut-Hut - NPC Player - Lineman"; Swipe 75662 / 75663, Shock Wave 75745, Bionic Bash 75746, Fatigue 75664 (derived); health a guess')
    e['script']['encounter']['auto_attack'] = [75662, 75663]
    k.append(e)
    k.append(kit('team-evil-special-teams', 'Team Evil Special Teams', {N: 63032},
                 [S('Force Fumble', 72772, 5000, 14000, 'random_player', 'derived (spell: 8 m circle, 2.5 s cast) / guess (cadence)'),
                  S('Self-Destruct', 72781, 24000, None, 'self', 'derived (spell: 1.5 s cast, 10 m x 30 m squares, despawns it) / guess (it blows up 24 s after it appears)')],
                 110000, note='Creature2 63032 "Team Evil Special Teams" (65694 is its "Interrupt Unit" twin, not spawned here); Force Fumble 72772, Self-Destruct 72072 slow / 72781 fast, Moment of Opportunity 75107 (derived); health a guess'))
    # Slimy Feast: food and bombs
    for tid, cid, nm in (('loftite', 61537, 'Loftite Crystal'), ('accelerite', 61538, 'Accelerite Crystal'), ('power-cell', 61539, 'Power Cell'),
                         ('explosive-barrel', 61540, 'Explosive Barrel'), ('sludgeon-bomb', 61541, 'Sludgeon Bomb')):
        k.append(kit('slimy-' + tid, nm, cid, [], FOOD_HP, stationary=True, auto=False, leash=200.0,
                     note='Creature2 %d "[UP] Slimy Feast - %s": a food unit the script drops (Slimy Feast eats it unless it is destroyed); health a guess' % (cid, nm),
                     label='derived (creature) / guess (health, behaviour)'))
    # Elemental Hospital waves
    waves = [
        ('stumpkin', 'Smoldering Stumpkin', 62451, [72945, 72946], [S('Growing Purge', 72947, 6000, 14000, 'self'), S('Root Eruption', 72948, 10000, 16000, 'random_player')]),
        ('flammable-dracus', 'Flammable Dracus', 62452, [72952, 72953], [S('Ichor Nipped', 72954, 6000, 13000, 'target'), S('Whirling Sludge', 72955, 11000, 18000, 'self')]),
        ('icey-hordling', 'Icey Hordling', 62468, [72956, 72957], [S('Careful Coating', 72958, 6000, 12000, 'target'), S('Repugnant Flow', 72994, 9000, 14000, 'random_player')]),
        ('tundra-packmember', 'Tundra Packmember', 62469, [72960, 72961], [S('Howling Shards', 72962, 8000, 20000, 'self'), S('Ice Shield', 72963, 12000, 24000, 'self'),
                                                                          S('Leaping Slam', 72964, 7000, 12000, 'random_player')]),
        ('muddy-rockhorde', 'Muddy Rockhorde', 62470, [72969, 72970], [S('Careful Coating', 72971, 6000, 12000, 'target'), S('Repugnant Flow', 72994, 9000, 14000, 'random_player')]),
        ('earthen-arachnid', 'Earthen Arachnid', 62471, [72973, 72974], [S('Burrowed Ambush', 72975, 6000, 16000, 'random_player'), S('Pincer Flurry', 72976, 9000, 14000, 'target'),
                                                                         S('Sharpened Fangs', 72977, 14000, 22000, 'self')]),
        ('frenzied-gale', 'Frenzied Gale', 62472, [72978, 72982], [S('Thunder Bolts', 72983, 6000, 14000, 'random_player'), S('Thunder Storm', 72986, 12000, 20000, 'random_player'),
                                                                   S('Wind Bombs', 72987, 9000, 16000, 'random_player')]),
        ('storm-raptor', 'Storm Raptor', 62473, [72990, 72991], [S('Keen Talons', 72992, 6000, 12000, 'target'), S('Razor Wind', 72993, 10000, 16000, 'random_player')]),
    ]
    for tid, nm, cid, autos, spells in waves:
        e = kit(tid, nm, cid, spells, WAVE_HP, note='Creature2 %d "[UP] e2674 - ... Wave"; spells "e2674 - ... Wave - %s" (derived); health a guess' % (cid, nm))
        e['script']['encounter']['auto_attack'] = autos
        k.append(e)
    # Prototentiary guards
    for tid, nm, cid, autos, spells in (
        ('heavy-guard', 'Heavy Guard', 62321, [72633, 72634], [S('Eradication Protocol', 72551, 8000, 22000, 'target', 'derived (spell: 10 s channel, 40 m 10 degree beam) / guess (cadence)')]),
        ('overwatch-guard', 'Overwatch Guard', 62322, [75328, 75329], [S('Supercharged Shot', 72565, 6000, 12000, 'target')]),
        ('chomper', 'Chomper', 62323, [73148], [S('Gnash', 73148, 5000, 9000, 'target')]),
    ):
        e = kit(tid, nm, cid, spells, 80000, note='Creature2 %d "[UP] e2678 - Sneaky Prison - %s"; spells "e2678 - Sneaky Prison - ..." (derived); health a guess' % (cid, nm))
        e['script']['encounter']['auto_attack'] = autos
        k.append(e)
    k.append(kit('sniper', 'Sniper', 62320, [S('Snipe', 72152, 5000, 11000, 'random_player', 'derived (spell: a 3 s cast, a 200 m line, 2.5 damage) / guess (cadence)')], 70000, stationary=True, auto=False,
                 note='Creature2 62320 "[UP] e2678 - Sneaky Prison - Sniper"; Snipe 72152 -> 72075 (derived); the stealth rule (challenge 2859 "Low Profile") is not built'))
    # Lost and Found
    k.append(kit('crate', 'Crate', 62548, [], CRATE_HP, stationary=True, auto=False, passive=True, leash=200.0,
                 note='Creature2 62548 "[UP] e2673 - Crate Destruction - Crate": one of the 80 crates of objective 2673 (the group destroys them); health a guess', label='derived (creature) / guess (health)'))
    e = kit('mondos-crate', "Mondo's Crate", 62549, [], 40000, stationary=True, auto=False, passive=True, leash=200.0,
            note='Creature2 62549 "[UP] e2673 - Crate Destruction - Big Crate": breaking it releases Mondo\'s Monstrosity (challenge 2920 "Mondo\'s Crate": within 60 s); health a guess',
            label='derived (creature) / guess (health)')
    # The group finder only offers Prime, which runs as a veteran instance, and a tuning has no fallback to another difficulty:
    # without this row the crate keeps its Creature2 health override of 10,000,000,000 and the room can't end.
    e['script']['encounter']['tuning']['veteran'] = dict(e['script']['encounter']['tuning'][N])
    k.append(e)
    e = kit('stray-swarmling', 'Stray Swarmling', 62576, [S('Pounce', 72797, 6000, 14000, 'random_player')], 30000,
            note='Creature2 62576 "[UP] e2673 - Crate Destruction - Stray Swarmling"; Swipe 72795, Swing 72796 (derived); health a guess')
    e['script']['encounter']['auto_attack'] = [72795, 72796]
    k.append(e)
    # Squirgnasium
    for tid, nm, cid, autos, spells in (
        ('squirg-zombie', 'Squirg Zombie', {N: 61992}, [72135, 72136], [S('Toxic Fling', 72167, 6000, 14000, 'random_player'), S('Ink Burst', 72168, 12000, 20000, 'self')]),
        ('squirg-bomber', 'Squirg Bomber', 62371, [], [S('Squirg Burst', 72114, 4000, None, 'self',
                                                          'derived (spell: 0.8 s cast, 15 damage on a short fuse) / reference (the 2015-09-29 patch: its telegraph "now has a cast wave") / guess (it bursts 4 s after it arrives)')]),
        ('squirg-belcher', 'Squirg Belcher', 62011, [72116, 72117], [S('Sticky Spit', 75118, 8000, 16000, 'random_player'), S('One-Ton Bounce', 75117, 14000, 22000, 'random_player')]),
    ):
        e = kit(tid, nm, cid, spells, WAVE_HP if tid != 'squirg-bomber' else 25000, note='Creature2 %s "[UP] Squirg Holdout - %s"; spells "Squirg - ..." (derived); health a guess' % (cid, nm))
        e['script']['encounter']['auto_attack'] = autos if autos else False
        k.append(e)
    belcher = k[-1]
    belcher['script']['module'] = 'UltimateProtogames.Boss'
    belcher['script']['encounter']['interrupt_armor'] = -1
    belcher['script']['encounter']['extra'] = {
        'armored': [{'spells': [72112], 'armor': 0, 'window_ms': 3800, 'moo': None, 'shield': False, 'event': 'squirg_onslaught', 'name': 'Squirg Onslaught'}],
        'basis': 'Squirg Onslaught (72112, 3.5 s cast, summons a Squirg Bomber): one interrupt stops it (challenge 3198 "Squirg Defuser": interrupt three Belchers)'}
    belcher['script']['encounter']['abilities'].append(
        ab('Squirg Onslaught', 72112, 5000, 18000, 'self', 'derived (spell: 3.5 s cast, summons Creature2 62371) / reference (the client objective 3198) / guess (cadence)',
           'Spell4 72112 "Squirg - Skug Queen - Squirg Onslaught - Summon"', jitter=1000))
    # Destruct-O-Derby tanks
    tank_note = 'Creature2 %d "[UP] e2676 - Tank Destruction - %s": one of the three tanks of objective 2676; health %d (reference for the red tank, archived Jabbithole, fact store Creature2 62542; the others a guess: the same)'
    for tid, nm, cid, spells in (
        ('busted-red-tank', 'Busted Red Tank', 62542, [S('Discharge', 79309, 8000, 18000, 'random_player', 'derived (spell: 2.5 s cast, damage over time, forced move) / reference (name) / guess (cadence)'),
                                                         S('Pulse Burst', 76276, 14000, 22000, 'self')]),
        ('wrecked-blue-tank', 'Wrecked Blue Tank', 62543, [S('Missile Swarm', 76252, 8000, 20000, 'self', 'derived (spell: 2.7 s cast, six 5 s tracking missiles) / guess (cadence)')]),
        ('malfunctioning-yellow-tank', 'Malfunctioning Yellow Tank', 62546, [S('Explicit Menace Paralysis', 76250, 8000, 20000, 'random_player', 'derived (spell: a mine, 2.5 s cast, stun 5 s) / guess (cadence)'),
                                                                           S('Pulse Burst', 76276, 14000, 22000, 'self')]),
    ):
        k.append(kit(tid, nm, cid, spells, HP['tank'], auto=False, stationary=True, leash=200.0, note=tank_note % (cid, nm, HP['tank'])))
    # Petting Zoo critters
    k.append(kit('jabbit', 'Jabbit', 62595, [], CRIT_HP, auto=False, passive=True, leash=200.0,
                 note='Creature2 62595 "[UP] Critter - Jabbit": the critters of Pest Control (objective 2672); a harmless critter, health a guess', label='derived (creature) / guess (health, behaviour)'))
    k.append(kit('explosive-splorg', 'Explosive Splorg', 62597, [S('Explode', 72357, 5000, None, 'self', 'derived (spell: 1.5 s cast, 10 m) / guess (it explodes 5 s after it appears)')], CRIT_HP, auto=False,
                 note='Creature2 62597 "[UP] Critter - Splorg"; Explode 72357 (derived); the explosion hurts the critters near it (challenge 2930, not built)'))
    k.append(kit('rowsdower', 'Rowsdower', 62598, [], CRIT_HP * 2, auto=False, passive=True, leash=200.0,
                 note='Creature2 62598 "[UP] Critter - Rowsdower" (challenge 2927 "Rowsdower Round-Up"); a harmless critter, health a guess', label='derived (creature) / guess (health, behaviour)'))
    k.append(kit('runaway-veggie', 'Runaway Veggie', 62674, [], 60000, auto=False, passive=True, leash=200.0,
                 note='Creature2 62674 "[UP] Critter - Runaway Carrot": challenge 2899 (kill it within 45 s); a harmless critter, health a guess', label='derived (creature) / guess (health, behaviour)'))
    # H.M.S. Phineas marauders
    for tid, nm, cid, autos, spells in (
        ('grimvoid-sharpshooter', 'Grimvoid Sharpshooter', 62266, [72471, 72472], [S('Explosive Shot', 72480, 6000, 14000, 'random_player')]),
        ('grimvoid-heavy', 'Grimvoid Heavy', 62267, [72473, 72474], [S('Ravager', 72483, 8000, 16000, 'target')]),
        ('grimvoid-subjugator', 'Grimvoid Subjugator', 62270, [72476, 72477], [S('Insanity Grenade', 72489, 7000, 16000, 'random_player'), S('Undercut', 72491, 12000, 20000, 'target')]),
    ):
        e = kit(tid, nm, cid, spells, 90000 if tid != 'grimvoid-heavy' else 150000,
                note='Creature2 %d "[UP] e2677 - Marauder"; spells "e2677 - Super Smash - ..." (derived); health a guess (the light marauder has 62,700 in Jabbithole)' % cid)
        e['script']['encounter']['auto_attack'] = autos
        kick = 90000 if tid != 'grimvoid-heavy' else 150000
        e['script']['module'] = 'UltimateProtogames.Marauder'
        e['script']['encounter']['extra'] = {
            'kick': {'damage': kick},
            'basis': "it goes overboard and counts as a kick once it has taken %d damage, the health it had until 1.2.13 (designed: the players' Cosmic Kick, 71680, is not built)" % kick}
        k.append(e)
    k.append(kit('asteroid', 'Asteroid', 62081, [], 20000, auto=False, stationary=True, passive=True, leash=200.0,
                 note='Creature2 62081 "[UP] e2677 - Super Smash - Asteroid": the combo meter (2700) also counts the asteroids; health a guess', label='derived (creature) / guess (health)'))
    # creatures with a short fuse (Scripts.UltimateProtogames.Fuse): the spell is cast by the module after_ms after they appear
    fuses = {
        'team-evil-special-teams': {'spell': 72781, 'after_ms': 24000, 'gone_ms': 1800, 'notify': []},
        'squirg-bomber': {'spell': 72114, 'after_ms': 4000, 'gone_ms': 1200, 'notify': [62010]},
        'explosive-splorg': {'spell': 72357, 'after_ms': 5000, 'gone_ms': 1800, 'notify': []},
    }
    for e in k:
        enc = e['script']['encounter']
        if e['id'] in fuses:
            e['script']['module'] = 'UltimateProtogames.Fuse'
            enc.setdefault('extra', {})['fuse'] = fuses[e['id']]
            enc['extra']['basis'] = ('it casts Spell4 %d on itself %d s after it appears and is gone %.1f s later unless it is killed first (guess: the retail fuse is the spell\'s own cast; the delay is ours)'
                                     % (fuses[e['id']]['spell'], fuses[e['id']]['after_ms'] // 1000, fuses[e['id']]['gone_ms'] / 1000))
            enc['abilities'] = [a for a in enc['abilities'] if a['spell4_id'] != fuses[e['id']]['spell']]
            enc['interrupt_armor'] = -1
        if e['id'].startswith('slimy-'):
            enc['on_spawn'] = [{'flags': {'passive': True, 'stationary': True}}]
    return k


# --------------------------------------------------------------------------------------
# The rooms (routes.rooms): what Scripts.UltimateProtogames runs
# --------------------------------------------------------------------------------------

POINTS = {'main_boss': 1500, 'main_event': 1000, 'optional': 500, 'challenge': 250}
CAT = {'main': 0, 'optional': 1, 'challenge': 3}

PHASE = {'bev_o_rage': 1, 'slimy_feast': 2, 'hut_hut': 3, 'elemental_master': 4, 'gatekeeper': 5, 'warden': 6, 'mondos_monstrosity': 7, 'bubbles': 8, 'incinerator': 9, 'ruffles': 10}
LOBBY_PHASE = 0

BOSS_AT = {
    'bev_o_rage': (A(45901), 'Objective 2680 anchor WL45901 (derived), facing the lane as WL45901 does (derived)'),
    'slimy_feast': (A(45907), 'Objective 2671 anchor WL45907 r60 (derived)'),
    'hut_hut': ([-12503.82, -788.21, -6876.03],
                'WorldLocation2 45855 in the middle of the field, facing the end zone where the group arrives (derived point). That he stands there: the film of a '
                'retail run shows him in the center circle (reference: ' + FILM + ', 35:38), the point is matched to it by eye (guess)'),
    'elemental_master': (A(41714), 'Objective 2674 anchor WL41714 r12 (derived)'),
    'gatekeeper': (A(49824), 'Objective 2847 anchor WL49824 r5 "Hack the Gate Console" (derived): the gate guardian stands at the gate (guess)'),
    'warden': (A(49683), 'Objective 2855 "Undetectable" anchor WL49683 (derived): the Warden stands by the cage'),
    'mondos_monstrosity': (A(41745), 'Objective 2926 anchor WL41745 (derived)'),
    'bubbles': (A(41755), 'Objective 2670 anchor WL41755 (derived)'),
    'incinerator': (A(41754), 'Objective 2867 anchor WL41754 (derived); the Incinerator stands 42 m before the tanks (the capture of the earlier research pass, guess)'),
    'ruffles': (A(41741), 'Objective 2672 anchor WL41741 (derived)'),
}
BOSS_AT['incinerator'] = ([-29046.68, -940.84, 1532.78], BOSS_AT['incinerator'][1])
BOSS_AT['warden'] = ([-20711.74, -945.68, -6945.45], BOSS_AT['warden'][1])
BOSS_AT['gatekeeper'] = ([-20819.11, -940.86, -7005.36], BOSS_AT['gatekeeper'][1])
BOSS_YAW = {'bev_o_rage': 180.0, 'hut_hut': -97.7}
PRISON_START = [-20812.42, -946.02, -7027.07]   # WorldLocation2 48490


def plus(p, dx, dz):
    return [round(p[0] + dx, 2), p[1], round(p[2] + dz, 2)]


ROOM_BASIS = {
    'bev_o_rage': 'Event room "Refreshment\'s Last Stand" (WorldZone 4331, objective 2680, anchor WL45901, derived); a boss room (guess: see routes.order). The boss stands at the anchor. Start: WorldLocation2 41747 (derived), the far end of the lane, 0.5 m over its floor: the location of objective 4669 and the target of the room\'s teleport effect (Spell4 72389). The film of a retail run shows the group arrive there and come back there after a wipe (reference: ' + FILM + ', 22:45 and 24:39).',
    'slimy_feast': 'Event room "Slimy Feast" (WorldZone 4352, objective 2671, anchor WL45907 r60, derived); a boss room (guess). The group starts 35 m from the boss (guess).',
    'hut_hut': 'Event room "Hut-Hut-Hike!" (WorldZone 4376, objective 2675, anchor WL46229, derived); the final boss room (reference, a gold medal run; guess for the slot). Start: the anchor itself (derived point), the end zone, where the film of a retail run shows the group arrive (reference: ' + FILM + ', 35:38).',
    'elemental_hospital': 'Event room "Master the Elements" (WorldZone 4343, objective 2674 count 6, anchor WL41714 r12, derived). Five waves of the four elements (Creature2 62451-62473, derived), then the Elemental Master: six steps (guess for the waves\' sizes and order; the count 6 is the table\'s).',
    'prototentiary': 'Event room "Sneak through the Prototentiary" (WorldZone 4333, objectives 2847, 2864 and 2678, anchors WL49824 and WL49683, derived). The stealth is not built: the room is the Gatekeeper at the gate, then the Warden by the cage (guess). Start: WorldLocation2 48490 (derived point), in the court before the first gate; that the group arrives there is a guess (the other rooms have such a point beside their arrival).',
    'lost_and_found': 'Event room "Clear the Lost and Found" (WorldZone 4351, objective 2673 count 80, anchor WL41745, derived). Four waves of crates (80 in all, derived count), the big crate (62549) releases Mondo\'s Monstrosity (guess: the table says only that he exists).',
    'squirgnasium': 'Event room "Survive the Blitzsquirg!" (WorldZone 4337, objective 2670 count 6, anchor WL41755, derived). Six timed waves 45 s apart (guess), Bubbles with the fourth.',
    'destruct_o_derby': 'Event room "Destruct-O-Derby" (WorldZone 4336, objective 2676, a 180 s limit, anchor WL41754, derived). The three tanks (62542, 62543, 62546) must be destroyed within 180 s (derived); the Incinerator (62902) shoots at the group meanwhile.',
    'petting_zoo': 'Event room "Pest Control" (WorldZone 4348, objective 2672, a 180 s TimedWin, anchor WL41741, derived). Waves of critters 12 s apart for 180 s; Ruffles with the seventh (guess).',
    'hms_phineas': 'Event room "Cosmic Kick Marauders" (WorldZone 4334, objective 2677, 300 s, the combo meter 2700 of 100, anchor WL41756, derived). Marauder waves 9 s apart; a kick is a kill (a marauder goes overboard at the damage of its extra.kick), 100 in 300 s win (guess).',
}


def rule(oid, cat, kind, text, label, basis, **kw):
    r = {'id': oid, 'category': cat, 'kind': kind, 'text': text, 'points': POINTS[cat], 'label': label, 'basis': basis}
    r.update(kw)
    return r


def unbuilt(oid, cat, text, why):
    return rule(oid, cat, 'unbuilt', text, 'derived (objective) / guess (not built)', 'client objective %d: %s. Not built: %s. It is failed when the room begins, so that no points are given for it (leftover issue)' % (oid, text, why))


def within(oid, cat, text, ms, frm, to, basis):
    return rule(oid, cat, 'within', text, 'derived (objective, its time) / guess (what starts the clock)',
                'client objective %d: %s, %d s (derived, failureTimeMs); %s' % (oid, text, ms // 1000, basis), ms=ms, **{'from': frm, 'to': to})


def ev(oid, cat, text, name, basis, **kw):
    return rule(oid, cat, 'event', text, 'derived (objective) / guess (how it is counted)', 'client objective %d: %s. %s' % (oid, text, basis), name=name, **kw)


def rooms():
    R = {}
    marauders = [61822, 62266, 62267, 62270]
    # -- the three boss rooms
    R['bev_o_rage'] = dict(
        name="Refreshment's Last Stand (Bev-O-Rage)", kind='boss', objective=2680, extra_main=[4669], zone=4331, start=BEV_BUTTON,
        bosses=[{'enc': 'bev_o_rage', 'phase': 1}], waves=[], done={'boss': 'required'},
        rules=[
            rule(3205, 'challenge', 'hits', 'Coordination: as a group, get hit by less than five Sparks', 'derived (objective, its count) / guess (which spells)',
                 'client objective 3205 (five); the Spark spells 71109, 71110 and 71111 hit a player', spells=[71109, 71110, 71111], max=4),
            within(3206, 'optional', 'Caffeinated: defeat Bev-O-Rage within the time limit', 420000, 'engage:bev_o_rage', 'boss:bev_o_rage', 'from the pull'),
            ev(3207, 'optional', 'Make It Rain: collect 75 coins by stopping his anti-theft attempts', 'carbonated_destruction', 'Each interrupt of Carbonated Destruction gives 25 coins here; three interrupts are 75 (guess)', n=3),
            ev(3210, 'challenge', 'Out of Order: deal 20% of his health within 15 s', 'burst_20', 'The boss counts the damage in a sliding 15 s window', n=1),
            unbuilt(3208, 'challenge', 'Happy Feet: as a group, get hit by Tri Burst less than five times within 30 s', 'the start of the 30 s window is not in any table'),
            unbuilt(3209, 'challenge', 'Lightning Round!: complete the obstacle course within 70 s', 'the Reboot gauntlet is a cast of the Barrel Roll spell, its obstacle course has no positions'),
        ])
    R['slimy_feast'] = dict(
        name='Slimy Feast (Employee Cafeteria)', kind='boss', objective=2671, extra_main=[], zone=4352, start=plus(BOSS_AT['slimy_feast'][0], 35.0, 0.0),
        bosses=[{'enc': 'slimy_feast', 'phase': 2}], waves=[], done={'boss': 'required'},
        rules=[
            ev(3148, 'challenge', 'No Soup for Y\'all: deprive Slimy Feast of any food for 30 s', 'no_soup', 'The boss module reports a 30 s stretch in which the group destroyed everything he could eat', n=1),
            ev(3149, 'challenge', 'Binge Eating: feed Slimy Feast 10 pieces of food without purging', 'binge', 'Ten food items eaten in a row with no bomb in between', n=1),
            ev(3150, 'challenge', 'Purge: make Slimy Feast purge by feeding him a bomb in the next 15 s', 'purge_quick', 'A bomb eaten within 15 s of dropping starts Gastric Rupture (the clock is the bomb)', n=1),
            within(3151, 'optional', 'Fast Feast: defeat Slimy Feast within 3 minutes', 180000, 'engage:slimy_feast', 'boss:slimy_feast', 'from the pull'),
            ev(3152, 'optional', 'One of Each: force Slimy Feast to have all 3 food buffs at once', 'one_of_each', 'Three different crystal buffs at the same time (the module counts)', n=1),
        ])
    R['hut_hut'] = dict(
        name='Hut-Hut (Intern Disposal Facility)', kind='boss', objective=2675, extra_main=[], zone=4376, start=A(46229),
        bosses=[{'enc': 'hut_hut', 'phase': 3}], waves=[], done={'boss': 'required'}, final=True,
        rules=[
            ev(2878, 'challenge', 'Butterfingers: force a fumble on Hut-Hut within 30 s', 'fumble_30', 'A fumble (the absorb shield broken) within 30 s of the pull', n=1),
            ev(2882, 'optional', 'Shut Out: defeat Hut-Hut without letting him score any points', 'hut_scored', 'He scores when a Going All The Way shield holds', none=True),
            within(2884, 'optional', 'Total Domination: defeat Hut-Hut in under 5 minutes', 300000, 'engage:hut_hut', 'boss:hut_hut', 'from the pull'),
            unbuilt(2879, 'challenge', 'Teamwork: score without fumbling the Protostar Intern', 'carrying the Protostar Intern to the endzone is not built'),
            unbuilt(2880, 'challenge', 'Slick Moves: score an extra point without fumbling once', 'the football is not built'),
            unbuilt(4541, 'optional', 'Extra Point: score an extra point within 45 s', 'the football is not built'),
        ])
    # -- the event rooms (three of these are drawn)
    R['elemental_hospital'] = dict(
        name='Master the Elements (Elemental Hospital)', kind='event', objective=2674, extra_main=[], zone=4343, start=plus(A(41714), 6.0, 0.0),
        bosses=[{'enc': 'elemental_master', 'phase': 4}], mode='clear', gap_ms=6000, first_ms=8000, radius=14.0, center=A(41714),
        waves=[
            {'spawn': [(62451, 3), (62452, 2)], 'what': 'fire'},
            {'spawn': [(62468, 3), (62469, 2)], 'what': 'water'},
            {'spawn': [(62470, 3), (62471, 2)], 'what': 'earth'},
            {'spawn': [(62472, 3), (62473, 2)], 'what': 'air'},
            {'spawn': [(62451, 2), (62469, 2), (62471, 2), (62473, 2)], 'what': 'mixed'},
            {'spawn': [], 'boss': True, 'what': 'the Elemental Master'},
        ],
        done={'boss': 'required', 'waves': 'cleared'}, advance_per_wave=True,
        rules=[
            ev(2885, 'challenge', 'Panic Pronto: complete the next wave in under 30 s', 'wave_fast', 'A wave cleared within 30 s of appearing', n=1),
            within(2888, 'challenge', 'Quick Visit: defeat the Elemental Master in under 3 minutes', 180000, 'engage:elemental_master', 'boss:elemental_master', 'from the pull'),
            within(2890, 'optional', 'Chronophobia: complete the event in under 10 minutes', 600000, 'room', 'room', 'from the first wave'),
            unbuilt(2886, 'challenge', 'Claustrophobic Skip: complete the next wave without taking any telegraph damage', 'telegraph hits by wave are not tracked'),
            unbuilt(2887, 'challenge', 'Escaped Patient: stop the Protostar Intern from escaping and deliver a punishment', 'the escaping intern (Creature2 67452) has no route in any table'),
            unbuilt(2891, 'optional', 'Atychiphobia: complete the event without buffing a creature with Elemental Overload', 'the beacon carrying (Porta-Beacon 62274 and its shields) is not built'),
            unbuilt(2892, 'optional', 'Toxophobia: complete the event without breathing in any toxic air', 'the room hazard Toxic Air (72234) has no cloud positions'),
        ])
    R['prototentiary'] = dict(
        name='Sneak through the Prototentiary', kind='event', objective=2678, extra_main=[2847, 2864], zone=4333, start=PRISON_START,
        bosses=[{'enc': 'gatekeeper', 'phase': 5}, {'enc': 'warden', 'phase': 6}], waves=[], done={'boss': 'required'}, stealth=PRISON_STEALTH,
        rules=[
            within(2853, 'challenge', 'Drive-by: defeat the next section\'s gate guardian within the time limit', 120000, 'room', 'boss:gatekeeper', 'from the first step'),
            within(2855, 'optional', 'Undetectable: defeat the Warden within the time limit', 90000, 'engage:warden', 'boss:warden',
                   'from the pull, as with the other bosses of the dungeon: no retail source that says when the clock starts was found (guess)'),
            rule(2857, 'optional', 'no_death', 'No Deaths: complete the current event without anyone in your group dying', 'derived (objective) / guess (scope)', 'client objective 2857'),
            within(2863, 'optional', 'Fast Hands: sneak through the Prototentiary within the time limit', 210000, 'room', 'room', 'from the first step'),
            ev(2852, 'challenge', 'Shadowstepping: complete the next section without being detected by any drones', 'drone_spotted', 'Lost when a Detector Drone sees a player', none=True),
            ev(2856, 'challenge', 'Keen Senses: complete the next section while avoiding all the traps', 'trap_sprung', 'Lost when a Girrok Trap closes on a player', none=True),
            ev(2858, 'optional', 'Ghosts: complete the event without triggering any alarms', 'alarm', 'Lost when a drone ends its Trigger Alarm (interrupted, there is no alarm)', none=True),
            unbuilt(2859, 'challenge', 'Low Profile: complete the next section without attracting the attention of the Sniper', 'the Sniper\'s sight is not built'),
            ev(4648, 'optional', 'Disable the Alarm', 'alarm_off', 'The Alarm Panel (68916) used while the alarm rings', n=1),
            unbuilt(4657, 'optional', 'Deputy', 'the Deputy (Creature2 68949) has no place in any table'),
        ])
    R['lost_and_found'] = dict(
        name='Clear the Lost and Found', kind='event', objective=2673, extra_main=[], zone=4351, start=plus(A(41745), 5.0, 5.0),
        bosses=[{'enc': 'mondos_monstrosity', 'phase': 7}], mode='clear', gap_ms=5000, first_ms=6000, radius=26.0, center=A(41745),
        waves=[
            {'spawn': [(62548, 20)], 'what': 'crates'},
            {'spawn': [(62548, 20), (62576, 2)], 'what': 'crates and swarmlings'},
            {'spawn': [(62548, 19), (62549, 1), (62576, 2)], 'what': 'crates and the big crate', 'boss_on': 62549},
            {'spawn': [(62548, 20), (62576, 3)], 'what': 'the last crates'},
        ],
        done={'boss': 'if_spawned', 'waves': 'cleared'}, count_creatures=[62548, 62549], count_goal=80,
        rules=[
            ev(2920, 'challenge', "Mondo's Crate: break Mondo's Crate within the time limit", 'big_crate_fast', 'The big crate destroyed within 60 s of its wave appearing', n=1),
            within(2921, 'optional', 'Spring Cleaning: clear the Lost and Found Department of crates and enemies within the time limit', 360000, 'room', 'room', 'from the first wave'),
            rule(2924, 'challenge', 'kills', 'Dust Storm: destroy 20 crates within the time limit', 'derived (objective) / guess (how crates are counted)', 'client objective 2924: 20 crates in 20 s', creatures=[62548, 62549], n=20, ms=20000),
            within(2926, 'challenge', 'Monstrosity Massacre: defeat Mondo\'s Monstrosity within the time limit', 60000, 'spawn:mondos_monstrosity', 'boss:mondos_monstrosity', 'from the big crate breaking'),
            within(2941, 'challenge', 'Quick Reflexes: defeat Mondo\'s Monstrosity within the time limit', 60000, 'spawn:mondos_monstrosity', 'boss:mondos_monstrosity', 'the same rule as 2926 (the table has both)'),
            unbuilt(2928, 'optional', 'Kings and Queens of the Hill: complete the event without anyone getting knocked off the edge', 'the edge (Ring Out 75292) has no positions'),
            unbuilt(2929, 'challenge', 'Friend of Crate: do not allow any enemy creatures to destroy crates', 'enemy creatures do not attack crates'),
            unbuilt(4649, 'optional', 'Welcome to the Thunderdome: destroy a crate every 5 s during the storm', 'the Thunderstorm (72328) is not built'),
            unbuilt(4692, 'challenge', 'Quick Reflexes: defeat the Misplaced Mammoth within the time limit', 'the Misplaced Mammoth (63312) comes from a crate\'s random contents, which are not built'),
            unbuilt(4737, 'optional', 'Exterminate', 'the table gives no text'),
        ])
    R['squirgnasium'] = dict(
        name='Survive the Blitzsquirg (Squirgnasium)', kind='event', objective=2670, extra_main=[], zone=4337, start=plus(A(41755), 5.0, 5.0),
        bosses=[{'enc': 'bubbles', 'phase': 8}], mode='timed', first_ms=6000, every_ms=45000, radius=24.0, center=A(41755),
        waves=[
            {'spawn': [(61992, 5), (62371, 1)], 'what': 'zombies and a bomber'},
            {'spawn': [(61992, 5), (62371, 2), (62011, 1)], 'what': 'with a belcher'},
            {'spawn': [(61992, 6), (62371, 2), (62011, 1)], 'what': 'bigger'},
            {'spawn': [(61992, 4), (62371, 2), (62011, 1)], 'what': 'with Bubbles', 'boss': True},
            {'spawn': [(61992, 6), (62371, 3), (62011, 2)], 'what': 'bigger'},
            {'spawn': [(61992, 6), (62371, 3), (62011, 2)], 'what': 'the last wave'},
        ],
        done={'boss': 'required', 'waves': 'cleared'}, advance_per_wave=True,
        rules=[
            ev(2951, 'challenge', 'Clean Sweep: defeat each Squirg wave before the next wave arrives', 'wave_late', 'A wave still alive when the next one arrives loses it', none=True),
            within(2947, 'optional', 'Speedy Slaughterfest: eliminate the Squirg within the time limit', 270000, 'room', 'room', 'from the first wave'),
            ev(3198, 'challenge', 'Squirg Defuser: interrupt Squirg Belchers before they can finish casting Squirg Onslaught', 'squirg_onslaught', 'Three interrupted Squirg Onslaughts', n=3),
            rule(3199, 'optional', 'hits', 'Twinkle Toes: avoid getting hit by Squirg Bombers\' Squirg Burst', 'derived (objective) / guess (which spell)', 'client objective 3199; Squirg Burst is Spell4 72114', spells=[72114], max=0),
            unbuilt(3200, 'challenge', 'Jump Jump: jump to avoid each ground pound from Bubbles\'s Pulverize', 'whether a player jumped is not visible to the server'),
        ])
    R['destruct_o_derby'] = dict(
        name='Destruct-O-Derby (Waste Management Facility)', kind='event', objective=2676, extra_main=[], zone=4336, start=plus(A(41754), 0.0, -22.0),
        bosses=[{'enc': 'incinerator', 'phase': 9}], mode='clear', gap_ms=0, first_ms=1000, radius=0.0, center=A(41754),
        waves=[{'spawn': [(62542, 1), (62543, 1), (62546, 1)], 'at': [[-29048.98, -940.84, 1574.81], [-29018.98, -940.84, 1574.81], [-29033.98, -940.84, 1589.81]], 'what': 'the tanks', 'boss': True,
                'tank': True}],
        done={'boss': 'optional', 'waves': 'cleared', 'fail_ms': 180000},
        rules=[
            ev(2868, 'challenge', 'Tank Trample: destroy a tank within the time limit', 'tank_fast', 'A tank down within 60 s of the room starting', n=1),
            ev(2869, 'challenge', 'Can Crusher: completely destroy one tank', 'tank_down', 'Any tank down', n=1),
            within(2872, 'optional', 'Going Green: completely destroy all three pieces of junk within the time limit', 150000, 'room', 'room', 'from the room starting (the patch of 2015-02-10 gave this room more time)'),
            rule(2873, 'optional', 'hits', 'Environmentalist: allow the Incinerator\'s On Fire debuff to hit only one party member for the entire event', 'derived (objective) / guess (which spell)',
                 'client objective 2873; On Fire is Spell4 72628', spells=[72628], max=1, distinct=True),
            rule(2871, 'optional', 'no_death', 'No Deaths: complete the event without anyone in your group dying', 'derived (objective) / guess (scope)', 'client objective 2871'),
            unbuilt(2867, 'challenge', 'Incinerate: hit all 3 tanks with Incinerate without letting Incinerate hit more than one player', 'the Incinerator\'s line does not hurt the tanks'),
            rule(2870, 'challenge', 'health_low', 'Redemption Value: get all of the tanks to 50% health without destroying any of them', 'derived (objective) / guess (how it is counted)',
                 'client objective 2870: Redemption Value: get all of the tanks to 50% health without destroying any of them. All three tanks stand at 50% of their health or less at one moment, looked at every 0.5 s; it is lost when one is destroyed before that',
                 creatures=[62542, 62543, 62546], pct=50),
        ])
    R['petting_zoo'] = dict(
        name='Pest Control (Protostar Petting Zoo)', kind='event', objective=2672, extra_main=[], zone=4348, start=plus(A(41741), 5.0, 5.0),
        bosses=[{'enc': 'ruffles', 'phase': 10}], mode='timed', first_ms=4000, every_ms=12000, radius=24.0, center=A(41741),
        waves=[{'spawn': [(62595, 8)], 'what': 'jabbits'} for _ in range(5)] +
              [{'spawn': [(62595, 8), (62597, 2)], 'what': 'jabbits and splorgs'}, {'spawn': [(62595, 8), (62598, 2)], 'what': 'rowsdowers', 'boss': True},
               {'spawn': [(62595, 8), (62597, 3)], 'what': 'splorgs'}, {'spawn': [(62595, 8), (62598, 2)], 'what': 'rowsdowers'},
               {'spawn': [(62595, 8), (62674, 1)], 'what': 'the veggie', 'veggie': True}, {'spawn': [(62595, 10), (62597, 3)], 'what': 'the last jabbits'}],
        done={'boss': 'optional', 'waves': 'none', 'after_ms': 180000}, count_creatures=[62595, 62597, 62598, 62674],
        rules=[
            rule(2898, 'challenge', 'kills', 'Slaughterhouse: kill as many critters as you can (40)', 'derived (objective, its count) / guess (which creatures)', 'client objective 2898: 40 critters', creatures=[62595, 62597, 62598, 62674], n=40),
            ev(2899, 'challenge', 'Runaway Veggie: kill the Runaway Veggie before it escapes', 'veggie_fast', 'The Veggie killed within 45 s of appearing', n=1),
            rule(2925, 'challenge', 'kills', 'Splorg Spree: kill 7 Splorg within 20 s', 'derived (objective) / guess', 'client objective 2925', creatures=[62597], n=7, ms=20000),
            rule(2927, 'challenge', 'kills', 'Rowsdower Round-Up: kill 6 Rowsdowers', 'derived (objective) / guess', 'client objective 2927', creatures=[62598], n=6),
            ev(4561, 'challenge', 'Hunt Ruffles', 'ruffles_down', 'Ruffles defeated', n=1),
            rule(4524, 'optional', 'hits', 'Splorg Stepper: avoid getting hit by the Splorg explosion', 'derived (objective) / guess (which spell)', 'client objective 4524; Explode is Spell4 72357', spells=[72357], max=0),
            unbuilt(2901, 'optional', 'Another Jabbit: kill one more jabbit', 'the extra jabbit after the timer is not built'),
            unbuilt(2930, 'challenge', 'Damage Control: prevent the Splorg from killing any other critter', 'the explosion does not hurt critters'),
        ])
    R['hms_phineas'] = dict(
        name='Cosmic Kick Marauders (H.M.S. Phineas)', kind='event', objective=2677, extra_main=[2700], zone=4334, start=plus(A(41756), 5.0, 5.0),
        bosses=[], mode='timed', first_ms=4000, every_ms=9000, radius=24.0, center=A(41756),
        waves=[{'spawn': [(61822, 3), (62266, 2), (62267, 1), (62270, 1)], 'what': 'marauders'} for _ in range(30)],
        done={'boss': 'none', 'waves': 'none', 'kills': {'creatures': marauders + [62081], 'n': 100}, 'fail_ms': 300000}, count_creatures=marauders + [62081],
        rules=[
            rule(2923, 'challenge', 'kills', 'Kick 10 Marauders', 'derived (objective, its count) / guess (a kick is a kill)', 'client objective 2923', creatures=marauders, n=10),
            rule(2954, 'challenge', 'kills', 'Kick 20 Marauders', 'derived (objective, its count) / guess (a kick is a kill)', 'client objective 2954', creatures=marauders, n=20),
            rule(2955, 'challenge', 'kills', 'Kick 40 Marauders', 'derived (objective, its count) / guess (a kick is a kill)', 'client objective 2955', creatures=marauders, n=40),
            rule(2956, 'challenge', 'kills', 'Kick 80 Marauders', 'derived (objective, its count) / guess (a kick is a kill)', 'client objective 2956', creatures=marauders, n=80),
            rule(2922, 'challenge', 'kills', 'Rapid Fire: kick 3 marauders within 10 s of each other', 'derived (objective) / guess', 'client objective 2922', creatures=marauders, n=3, ms=10000),
            rule(2952, 'optional', 'lifetime', 'Accelerated Eradication: do not allow any Marauder to live longer than 25 s', 'derived (objective, its time) / guess (the age counted from its wave\'s arrival)', 'client objective 2952: a marauder of a wave still alive 25 s after the wave arrived fails it', creatures=marauders, ms=25000),
            unbuilt(2953, 'challenge', 'Sixth Sense: as a group, do not get hit by more than 5 telegraphs within 25 s', 'the 25 s window has no start in any table'),
            unbuilt(2957, 'optional', 'Perfect Precision: never miss with a Cosmic Kick', 'the Cosmic Kick (71680) is a player action bar the kill model does not see'),
        ])
    # points for the mains, flags
    fail_ms = {o['objective_id']: o['fail_ms'] for o in _doc0['objectives']}
    for k, r in R.items():
        r['main_points'] = POINTS['main_boss'] if r['kind'] == 'boss' else POINTS['main_event']
        r['key'] = k
        # An objective with a failure time runs its own clock from the moment it is activated (a TimedWin one wins when
        # it runs out): the script activates it only at the moment it is decided. The main objectives of the three timed
        # rooms are never activated early either.
        for ru in r['rules']:
            ru['timed'] = bool(fail_ms.get(ru['id']))
        r['activate_main'] = k not in ('destruct_o_derby', 'petting_zoo', 'hms_phineas')
        r['basis'] = ROOM_BASIS[k]
        r['provenance'] = 'guess'
    return R


ROOM_ORDER = {
    'boss_rooms': ['bev_o_rage', 'slimy_feast', 'hut_hut'],
    'event_pool': ['elemental_hospital', 'prototentiary', 'lost_and_found', 'squirgnasium', 'destruct_o_derby', 'petting_zoo', 'hms_phineas'],
    'not_built': ['proto_plunge'],
}


# --------------------------------------------------------------------------------------
# Spawns and entrances
# --------------------------------------------------------------------------------------

def faction_of(creature_id):
    if _row is None:
        return None
    r = _row('Creature2', creature_id)
    f = r and r.get('factionId')
    return f or None


ENTRANCES = [
    {'kind': 'exit_portal', 'label': 'Leave the Ultimate Protogames (portal)', 'world_id': 2980, 'creature_id': 67513, 'instance_portal_id': 152,
     'position': plus(LOBBY, 6.0, 4.0), 'yaw': 0.0, 'provenance': 'guess',
     'basis': 'Creature2 67513 "[UP] Exit the Ultimate Protogames - Dungeon Exit Portal" (InstancePortal 152, derived); beside the start lobby WL42236 (guess). The last room puts one beside its start too'},
]


# Doors of the client's map that the group has to get through: the client keeps such a prop shut as long as no unit is
# bound to it (ActivePropId). (prop, place, yaw)
BEV_WALL = (6134539, [-12737.68, -825.45, 1352.04], -180.0)
PRISON_GATES = [
    (6054494, [-20826.54, -944.86, -7014.0], 105.6), (6054527, [-20859.98, -945.43, -6984.42], 139.9),
    (6054531, [-20888.42, -945.26, -6949.65], 175.7), (6054538, [-20883.12, -945.32, -6879.51], -122.3),
    (6054576, [-20858.95, -945.11, -6854.47], -143.6), (6054579, [-20782.44, -945.57, -6844.6], -74.9),
    (6876346, [-20746.29, -945.43, -6867.76], -44.9), (6054585, [-20718.09, -944.94, -6904.65], 170.8),
]


# The first two halls behind gate 1, measured on the client's floors: about 45 m long and 20 to 30 m wide.
PRISON_STEALTH = {
    'hack_objective': 2847, 'gate_ms': 60000,
    'drones': [{'from': [-20831.0, -945.5, -6999.0], 'to': [-20845.0, -946.0, -7013.0]}, {'from': [-20856.0, -946.0, -7010.0], 'to': [-20840.0, -945.5, -6994.0]}],
    'drone_speed': 3.0, 'drone_pause_ms': 1500, 'drone_blind_ms': 8000,
    'traps': [[-20878.1, -946.3, -6978.6], [-20872.7, -946.3, -6974.2], [-20867.3, -946.3, -6969.8], [-20861.9, -946.3, -6965.4],
              [-20884.0, -946.4, -6969.4], [-20878.5, -946.4, -6965.0], [-20873.0, -946.0, -6960.6]],
    'panel': {'at': [-20825.8, -945.1, -6997.3], 'yaw': -71.0},
    'guards': {'creatures': [62321, 62323], 'at': [[-20856.0, -946.1, -6989.0], [-20853.0, -946.1, -6986.0]], 'every_ms': 20000, 'waves': 3},
    'provenance': 'guess',
    'basis': ('What is in the halls and what it does is derived: Detector Drone 68273 (Detector 72074, Trigger Alarm 72111), Girrok Trap 62325 (72091, 72126), Alarm Panel 68916 (objective 4648), Heavy Guard 62321 and Chomper 62323; '
              'the objectives name one section for the drones (2852) and one for the traps (2856). The panel is at WorldLocation2 46215, one of six markers 0.9 m up a wall of each hall (derived point; that it is the panel\'s is a guess). '
              'Guesses: which hall is which section, the two ways of the drones and their 3 m/s, the seven traps, the guards, two every 20 s and three times at most, the 8 s in which a drone that has seen somebody is blind, '
              'and the minute after the Gatekeeper\'s death when the first gate opens by itself'),
}


def doors():
    def door(sid, creature, name, at, basis):
        prop, pos, yaw = at
        return spawn_entry(sid, {N: creature}, name, pos, yaw, basis, role='object', phase=LOBBY_PHASE, entity_type=4, active_prop_id=prop, open=True)

    shut = 'which stays shut in the client as long as no unit is bound to it (ActivePropId). The unit: Creature2 %d, a door by its creation type, named for this %s in the tables and placed by nothing (derived). That it belongs to this prop is a guess: Creature2 67715, a door of the same display group, is placed by nothing either. '
    out = [door('up-bev-lane-wall', 65751, "Bev-O-Rage's Lane Wall", BEV_WALL,
                'The invisible wall across the lane between the start and the boss: map prop %d (position and rotation: derived), ' % BEV_WALL[0] + shut % (65751, 'wall')
                + 'Open from the start: the film of a retail run shows the group walk the lane before the pull and again during the fight (reference: ' + FILM + ', 22:45 to 23:15, 27:40 and 29:00); when retail shut it is not known')]
    for n, at in enumerate(PRISON_GATES, 1):
        opens = ('Shut until the group uses the Gate Console (UltimateProtogames.Prototentiary): in the film of a retail run the first gate opens at the console of objective 2847 (reference: ' + FILM + ', 11:48)') if n == 1 else (
                 'Open from the start: designed. In the film of a retail run a later gate opens when its guards are down (reference: ' + FILM + ', 13:50); which one is not known, and the tables name no opener')
        out.append(door('up-prison-gate-%d' % n, 62328, 'Prototentiary Gate %d' % n, at,
                        'Gate %d of 8 on the way from the start to the Warden: map prop %d, a laser fence (position and rotation: derived), ' % (n, at[0]) + shut % (62328, 'room') + opens))
    del out[1]['open']
    out.append(spawn_entry('up-prison-console', {N: 62987}, 'Gate Console', [-20822.0, -945.4, -7008.8], -28.8,
                           'Creature2 62987 "[UP] e2678 - Sneaky Prison - Gate Console" (activate spell 72723 "Hack the Gate", 3 s; the client offers it while objective 2847 is active; derived). Within the 5 m of the objective\'s WorldLocation2 49824 (derived), by the wall on the near side of gate 1, on the floor (guess for the offset)',
                           role='object', phase=LOBBY_PHASE))
    return out


def spawn_entry(sid, creature, name, pos, yaw, basis, source='guess', **extra):
    s = {'id': sid, 'creature_id': creature, 'name': name, 'position': pos, 'yaw': yaw, 'source': source, 'basis': basis}
    s.update(extra)
    return s


# --------------------------------------------------------------------------------------
# The public event (594 "Ultimate Protogames")
# --------------------------------------------------------------------------------------

def event_594(R, doc):
    counts_table = {o['objective_id']: o['count'] for o in doc['objectives']}
    points = {}
    counts = {}
    may_fail = []
    for k, r in R.items():
        points[str(r['objective'])] = r['main_points']
        may_fail.append(r['objective'])
        for m in r.get('extra_main', []):
            may_fail.append(m)
        for ru in r['rules']:
            if ru['kind'] != 'unbuilt':
                points[str(ru['id'])] = ru['points']
        for oid in [r['objective']] + [ru['id'] for ru in r['rules']] + r.get('extra_main', []):
            if counts_table.get(oid, 0) == 0:
                counts[str(oid)] = 1
    for ru_id in (3250,):
        counts.setdefault(str(ru_id), 1)
    # a room objective that the table counts (80 crates, 6 waves, 100 combo) keeps its count
    return {
        'id': 594,
        'name': 'Ultimate Protogames (world 2980)',
        'label': ('designed. Objectives, texts, counts and failure times are the client tables (derived); every medalPointValue in the table is 0, so the points are ours (guess): a room 1000 points '
                  '(a boss room 1500), an optional objective 500, a challenge 250 (%s: "optional objectives earn bonus points and challenges point multipliers"; the multiplier is written as a flat bonus because no source gives it). '
                  'Thresholds (guess): bronze 6500 (the six rooms, one may fail), silver 10000, gold 14000. Which rooms are played is drawn per run (routes.rooms of the instance data).' % D4),
        'start': {'kind': 'script'},
        'scope': 'instance',
        'medal': 'points',
        'thresholds': [6500, 10000, 14000],
        'points': points,
        'counts': counts,
        'may_fail': sorted(set(may_fail)),
    }


# --------------------------------------------------------------------------------------
# Main
# --------------------------------------------------------------------------------------

# the table says 219 (friendly) for creatures that the room turns on ("Activate Vending Machine"): hostile here (guess)
FACTION_OVERRIDE = {61463: 1322, 62902: 1322, 62542: 1322, 62543: 1322, 62546: 1322}

ENC_RENAME = {   # old id of the research pass -> (new id, script builder)
    'hut_hut': 'hut_hut', 'bev_o_rage': 'bev_o_rage', 'slimy_feast': 'slimy_feast', 'elemental_master': 'elemental_master',
    'prototentiary': 'warden', 'lost_and_found': 'mondos_monstrosity', 'destruct_o_derby': 'incinerator', 'hms_phineas': 'hms_phineas',
    'squirgnasium': 'bubbles', 'petting_zoo': 'ruffles',
}
ENC_NAME = {
    'warden': 'The Warden (Sneaky Prison)', 'mondos_monstrosity': "Mondo's Monstrosity (Lost and Found)", 'incinerator': 'The Incinerator (Destruct-O-Derby)',
    'hms_phineas': 'Grimvoid marauders (H.M.S. Phineas)', 'bubbles': 'Bubbles (Squirgnasium)', 'ruffles': 'Ruffles (Protostar Petting Zoo)',
}


def main():
    doc = json.load(open(DOC_PATH))
    gate, warden = prisons()
    scripts = {
        'bev_o_rage': bev_script(), 'slimy_feast': slimy_script(), 'hut_hut': hut_script(), 'elemental_master': elemental_script(),
        'gatekeeper': gate, 'warden': warden, 'mondos_monstrosity': mondo_script(), 'bubbles': bubbles_script(),
        'incinerator': incinerator_script(), 'ruffles': ruffles_script(), 'hms_phineas': marauder_script(),
    }
    old = {e['id']: e for e in doc['encounters']}
    encounters = []
    for oid, nid in ENC_RENAME.items():
        e = old.get(oid) or old.get(nid)
        if e is None:
            continue
        e['id'] = nid
        e['name'] = ENC_NAME.get(nid, e['name'])
        if nid == 'warden':
            e['creature_id'] = {N: 62324}
            e['objective_id'] = 2678
        encounters.append(e)
    encounters.append({'id': 'gatekeeper', 'name': 'The Gatekeeper (Sneaky Prison)', 'objective_id': 2847, 'creature_id': {N: 62428},
                       'notes': 'Creature2 62428 "[UP] e2678 - Sneaky Prison - Gatekeeper" (Group Prime). No archived Jabbithole page lists him; the kit is the "Sneaky Prison" spells by name (guess).',
                       'abilities': [], 'sources': []})
    order = ['bev_o_rage', 'slimy_feast', 'hut_hut', 'elemental_master', 'gatekeeper', 'warden', 'mondos_monstrosity', 'bubbles', 'incinerator', 'ruffles', 'hms_phineas']
    encounters.sort(key=lambda e: order.index(e['id']))
    for e in encounters:
        e['script'] = scripts[e['id']]
        e['role'] = 'boss' if e['id'] != 'hms_phineas' else 'trash'
    doc['encounters'] = encounters
    doc['trash'] = kits()

    R = rooms()
    # spawns: the lobby (always there) and every boss in the phase of its room (the map script spawns the phase)
    spawns = [
        spawn_entry('up-start-button', {N: 65900}, 'Start Button', plus(LOBBY, 3.0, 0.0), 0.0,
                    'Creature2 65900 "[UP] w2980 - Ultimate Protogames Initiation Button" (activate spell 75609, 3 s cast; objective 3250 "Click on the Start Button", derived) in the start lobby WL42236 (derived anchor, guess for the offset)',
                    role='object', phase=LOBBY_PHASE),
        spawn_entry('up-exit-lobby', {N: 67513}, 'Exit the Ultimate Protogames', plus(LOBBY, 6.0, 4.0), 0.0,
                    'Creature2 67513 (InstancePortal 152): an exit in the lobby, so that a group can leave before the run begins (guess). Entity type 14 (portal) with the display of the entrance portal of the Ruins of Kel Voreth (guess).',
                    role='portal', phase=LOBBY_PHASE, entity_type=14, display_info=22237),
    ]
    boss_creature = {'bev_o_rage': 61463, 'slimy_feast': 61468, 'hut_hut': 61417, 'elemental_master': 63319, 'gatekeeper': 62428, 'warden': 62324,
                     'mondos_monstrosity': 62575, 'bubbles': 62010, 'incinerator': 62902, 'ruffles': 65794}
    for enc, cid in boss_creature.items():
        pos, why = BOSS_AT[enc]
        sp = spawn_entry('up-' + enc.replace('_', '-'), {N: cid}, [e['name'] for e in encounters if e['id'] == enc][0], pos, BOSS_YAW.get(enc, 0.0),
                         '%s. Phase %d: the map script spawns it when its room begins (the rooms are islands and are drawn per run) (guess)' % (why, PHASE[enc]),
                         role='boss', encounter=enc, phase=PHASE[enc])
        spawns.append(sp)
    spawns += doors()
    for s in spawns:
        ids = s['creature_id']
        first = ids.get(N)
        f = FACTION_OVERRIDE.get(first) or faction_of(first)
        if f:
            s['faction1'] = f
            s['faction2'] = f
    doc['spawns'] = spawns

    # room data, with the wave creatures' factions
    out_rooms = {}
    for key, r in R.items():
        r = json.loads(json.dumps(r))
        for w in r['waves']:
            w['spawn'] = [{'creature': c, 'count': n, 'faction': FACTION_OVERRIDE.get(c) or faction_of(c) or 1322} for c, n in w['spawn']]
        out_rooms[key] = r
    doc['routes'] = {
        'rooms': out_rooms,
        'order': dict(ROOM_ORDER, basis=('Six rooms per run (reference https://wildstaronline-archive.fandom.com/wiki/Ultimate_Protogames: "rooms 1, 3 and 5 random"; ' + D4 + ': "a variety of randomly selected event rooms"). '
                                         'The client has three boss slots ("[DNT] Boss 1 / 2 / 3 Medal Holder", objectives 4660-4662) and Hut-Hut is the final boss (reference, a gold medal run), so we run rooms 2, 4 and 6 as '
                                         'Bev-O-Rage, Slimy Feast and Hut-Hut and draw rooms 1, 3 and 5 from the seven event rooms we built (guess: which rooms fill the fixed slots is documented nowhere). Proto-Plunge needs the Power Plunge '
                                         'jump action (Spell4 71497) and is not drawn.'),
                    provenance='guess'),
        'lobby': {'position': LOBBY, 'provenance': 'derived', 'basis': 'WorldLocation2 42236, the anchor of PublicEvent 594 and of the TalkTo objective 4535 (derived)'},
        'exit': {'creature_id': 67513, 'entity_type': 14, 'display_info': 22237, 'provenance': 'guess',
                 'basis': 'Creature2 67513 (InstancePortal 152); the last room puts one beside its start, with the display of the entrance portal of the Ruins of Kel Voreth (guess)'},
        'start_button': {'creature_id': 65900, 'provenance': 'derived', 'basis': 'Creature2 65900 "Start Button" (activate spell 75609, objective 3250)'},
        'transfer': {'loot_ms': 20000, 'arrive_ms': 6000, 'turnstiles': [3271, 3272, 3273, 3274, 3275], 'provenance': 'guess',
                     'basis': ('Between rooms the retail group clicked a Protogames Teleporter (Creature2 62475) or a Teleporter Pad (67928) for "Go to the Next Event!" (the turnstile objectives 3271-3281, derived); '
                               'neither is captured. After a room is done and the loot is taken (20 s) the script puts the group at the next room\'s start and begins it 6 s later (guess, the same as Protogames Academy)')},
        'exit_ms': 15000,
    }
    doc['generated_by'] = 'tools/research/ultimate_protogames.py (Level 2, 2026-10-12) over the research pass of docs/dungeons/ultimate-protogames.md (2026-10-10)'
    doc['level'] = {'creature_level': 50, 'queue_min': 50, 'normal_creature_level': 50}
    doc['difficulties'] = {'prime': {'matching_game_map_ids': [71, 126], 'note': 'the client only queues Prime; creature rows exist once, level 50 (derived). One difficulty: data under "normal"'}}
    doc['entrances'] = [e for e in doc['entrances'] if e.get('kind') != 'exit_portal'] + ENTRANCES
    doc['lockout'] = {
        'period': 'none', 'source': 'reference',
        'basis': 'Dungeons had no lockout: they could be run repeatedly (rewards were gated by medals and the daily queue bonus, not saves). Killing a boss saves nothing; an instance is bound to the group while it runs and closes empty after 10 minutes (Instances).',
    }
    doc['medals'] = {
        'event_id': 594, 'source': 'guess',
        'basis': ('The client tables give no medal points (all 0). The points are ours: a room 1000 (a boss room 1500), an optional 500, a challenge 250; bronze 6500, silver 10000, gold 14000 (event 594 of public_event_dungeons.json). '
                  + D4 + ' says: "Players earn points by defeating enemies, completing challenges and optional objectives, completing the dungeon under the timer and having no deaths"; the table has no timer objective for this dungeon.'),
    }
    srcs = doc.get('sources', [])
    for u in [D4, JHE, JHA, P0210, P0303, P0317, P0505, P0929, P0308] + [JH + HP_PAGE[k] for k in HP_PAGE if HP_PAGE[k]]:
        if u not in srcs:
            srcs.append(u)
    doc['sources'] = srcs
    notes = [n for n in doc.get('notes', []) or [] if not n.startswith('Level 2')]
    notes.append('Level 2 (docs/research/2026-10-12-ultimate-protogames.md): encounter scripts, kits, rooms, event 594 definition: tools/research/ultimate_protogames.py')
    doc['notes'] = notes
    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    write_definitions(event_594(R, doc))
    print('patched ultimate-protogames.json: %d spawns, %d kits, %d bosses, %d rooms; wrote public_event_dungeons.json'
          % (len(doc['spawns']), len(doc['trash']), len(doc['encounters']), len(out_rooms)))


def write_definitions(ev):
    """Event 594 into the dungeons' definitions (other dungeons' entries stay)."""
    path = os.path.join(DATA, 'public_event_dungeons.json')
    d = json.load(open(path))
    ids = [e['id'] for e in d['events']]
    if 594 in ids:
        d['events'][ids.index(594)] = ev
    else:
        d['events'].append(ev)
    json.dump(canonicalise(d), open(path, 'w'), indent=2)


if __name__ == '__main__':
    main()
