#!/usr/bin/env python3
"""Initialization Core Y-83, Levels 1-2 (docs/research/2026-10-14-initialization-core-y83.md).

Patches apps/bezgelor_data/priv/data/instances/initialization-core-y83.json (the research pass that produced
the file is docs/raids/initialization-core-y83.md) and writes the raid's public event definition (event 595
in public_event_dungeons.json). Every value carries a label:

  derived    from the client tables (the table and row are in the basis)
  reference  from a public guide, addon, wiki or patch note (the URL is in the basis)
  guess      our extrapolation (the reasoning is in the basis)
  designed   a value chosen here (docs/design/designed-values.md "Initialization Core Y-83")

The client tables give the spells (casts, telegraphs, effects), the creatures, the public event's objectives and
the WorldLocation2 anchors. Creature2 links to no spell, so a kit is the Spell4 rows whose developer text names the
encounter ("[IC] e2681 - Augmentors - Digitize ...", "[IC] Trash - Mining Bot - ..."); the archived Jabbithole pages
of the creatures list the same spells per creature (fact store: tools/ground_truth/query.py creature 50472). Timers,
phases and positions come from RaidCore (Encounters/Y83, commit 48173d4) and the patch notes; the rest (cadences,
the places of trash and panels, the fight's shape between the 60 % and 20 % switches) is labelled guess.

    RESEARCH_CACHE=<path of tools/research/.cache> python3 tools/research/initialization_core_y83.py

Idempotent: it rewrites the blocks it owns from the research blocks already in the file (`est_max_health` of the
creatures, which the corrected creature formula and tools/ground_truth/apply_facts.py set, is read, never written;
creatures the scripts spawn that the research blocks do not list are added with `gen_common.creature_obj`, which
needs the table cache).
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
DOC_PATH = os.path.join(DATA, 'instances', 'initialization-core-y83.json')
EVENTS_PATH = os.path.join(DATA, 'public_event_dungeons.json')

sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, 'tools', 'provenance'))
from canon import canonicalise  # noqa: E402
from datascape import ab, ph, tuning, RAID_HEALTH_FACTOR, DAMAGE_SCALE, SPELL, CADENCE  # noqa: E402

WIKI = 'https://wildstar.fandom.com/wiki/'
RAIDCORE = 'https://github.com/Immemor/RaidCore/blob/48173d4/Encounters/Y83'
LUI = 'https://github.com/laserloui/LUI-BossMods/blob/master/Encounters/Y83/Augmentors.lua'
DOC = 'docs/raids/initialization-core-y83.md'
MODULE_ROOT = 'InitializationCoreY83.'
FACTS = 'fact store (tools/ground_truth/query.py guide "Y-83": the archived wiki article and the 2015 patch notes; creature 50472 and the trash: archived Jabbithole)'
RC = RAIDCORE + '/PrimeEvolutionaryOperant.lua'

WORLD = 3040
EVENT = 595
OPERANT = 50472
DISTRIBUTOR = 50423
CONTROLLER = 50979
STERNUM_BUSTER = 50425
BREAKER = 61597
INCINERATOR_PANEL = 65932
INCINERATOR_BALL = 65780
INCINERATOR_CASTER = 70784
DOOR = 66047
PANEL = 68824
FREEBOT = 68859
DRILLBOT = 69130
CORPSES = [69224, 69776, 69777, 69778, 69779, 69780]
FALLOUT_UNIT = 65752
FIELD_UNIT = 16623
EXIT_PORTAL = 70392


def rc(name):
    return 'reference (RaidCore ' + RAIDCORE + '/' + name + ')'


def script(label, basis, module, enc):
    s = {'label': label, 'basis': basis, 'encounter': enc}
    if module:
        s['module'] = MODULE_ROOT + module
    return s


def sp(n, s, f, e, t, note, b, **kw):
    return ab(n, s, f, e, t, SPELL + ' / ' + note, b, **kw)


def engaged(boss):
    return {
        'on_aggro': [{'signal': 'map', 'name': 'boss_engaged', 'data': {'boss': boss}}],
        'on_reset': [{'signal': 'map', 'name': 'boss_reset', 'data': {'boss': boss}}],
    }


# ---------------------------------------------------------------------------------------------
# positions (derived: WorldLocation2 rows of world 3040; the Operants' are the addons' live positions)

START = (1269.3, -762.69, 1372.2)  # 45914, zone External Access Chamber
DOOR_AT = (1268.54, -765.11, 1059.08)  # 49904, the Quarantine Door (objective 2682)
CORRIDOR = (1268.53, -745.99, 1172.45)  # 49903, objectives 2681 and 4633, radius 100
CENTRE = (1268.0, -800.5, 876.0)  # RaidCore ORGANIC_INCINERATOR; WorldLocation2 47530 / 49795 (1268.09, -800.16, 877.12)
OPERANTS = {  # LUI-BossMods Aug[1..3] (reference); RaidCore tells W / E by x relative to the Incinerator
    'north': (1268.16, -800.51, 830.32),
    'west': (1227.63, -800.51, 900.47),
    'east': (1308.60, -800.51, 900.56),
}
REGROUP = {'west': (1238.03, -800.51, 894.45), 'north': (1268.17, -800.51, 842.32), 'east': (1298.20, -800.51, 894.57)}  # RaidCore INCUBATION_REGROUP_ZONE


def facing(pos, towards):
    """Yaw in degrees for a unit at `pos` looking at `towards` (the data's yaw is degrees)."""
    return round(math.degrees(math.atan2(towards[0] - pos[0], towards[2] - pos[2])) % 360.0, 1)


def floor_y(z):
    """The floor of the way in, by the anchors' y: 45914 (z 1372), 49829 (1312), 49903 (1172), 49904 (1059), 50188 (1039)."""
    pts = [(1372.2, -762.69), (1312.63, -766.64), (1172.45, -745.99), (1059.08, -765.11), (1039.27, -765.85)]
    for (z1, y1), (z2, y2) in zip(pts, pts[1:]):
        if z2 <= z <= z1:
            return round(y1 + (y2 - y1) * (z - z1) / (z2 - z1), 2)
    return pts[-1][1]


# ---------------------------------------------------------------------------------------------
# health: the retail value where an archived page gave one, else the corrected client-table formula, times the raid factor.
# Health set by the encounter simulator (Level 3), in place of formula x RAID_HEALTH_FACTOR: see
# docs/community/test-reports/initialization-core-y83-sim-*.md (the 20-bot raid's damage and the kill time).

SIM_TUNED = {OPERANT: 2_400_000}
# The same ratio to the formula x 0.45 (2,400,000 / 6,733,602 = 0.356) for the creatures nobody simulated (trash, the Sternum Buster): designed.
SIM_RATIO = SIM_TUNED[OPERANT] / round(14_963_560 * RAID_HEALTH_FACTOR)


# ---------------------------------------------------------------------------------------------
# The Prime Evolutionary Operants (the one encounter), e2681

def operant_script(health):
    p = ['p1', 'p60', 'p20']
    enc = {
        'tuning': tuning(health),
        'leash_range': 140.0,
        'auto_attack': True,
        'stationary': True,
        'aggro_range': 120.0,
        'interrupt_armor': -1,
        **engaged('prime_evolutionary_operants'),
        'phases': [
            ph('p1', 100, 'reference', 'Cleave and the beams: two Operants are tanked, one is compromised (Prime Phage Distributor): ' + rc('PrimeEvolutionaryOperant.lua')),
            ph('p60', 60, 'reference', '60 %: the compromised Operant starts Transmission and the compromise moves on ("switch boss occur at 60% and 20% of health": RaidCore header)',
               on_enter=[{'signal': 'self', 'name': 'threshold', 'data': {'level': 60}}]),
            ph('p20', 20, 'reference', '20 %: the second switch; when the last Operant reaches it the Decontamination Sequence begins',
               on_enter=[{'signal': 'self', 'name': 'threshold', 'data': {'level': 20}}]),
        ],
        'abilities': [
            sp('Digitize', 48699, 8000, 22000, 'target', 'derived (cast 3 s, channel 6 s, rect 11 x 80, two layers; Spell4 48699 -> 71279) / reference (tanks aim the beam into the links; damage cut 15 % on 2015-10-21: ' + WIKI + 'Patch_10/21/2015) / ' + CADENCE,
               'Spell4 48699: the beam goes where the Operant looks (at its tank); a link (Circuit Breaker 61597) in the beam is broken and its Nanostrain stacks go (the module)', phases=p),
            sp('Corruption Spike', 71282, 14000, 24000, 'random_player', 'derived (cast 1.5 s, channel 6 s, three parallel rects 1.2 x 110, Spell4 71282 -> 71283) / ' + CADENCE,
               'Spell4 71282: three lines at a selected target', phases=p),
            sp('Strain Injection', 48599, 10000, 20000, 'random_other', 'derived (cast 1.5 s, circle r5, Spell4 48599 -> 71280 -> Strain Incubation 49303) / reference (OJ guide via search: players hit need cleansing) / ' + CADENCE,
               'Spell4 48599: the players it hits carry Strain Incubation (the module: 40 s, then a Sternum Buster)', phases=p),
        ],
    }
    return script('derived (spells, telegraphs, creatures, Jabbithole ability lists) / reference (positions, the 60 and 20 % switches, Radiation Bath timers, Nanostrain at 15 stacks: RaidCore, LUI-BossMods, patch 05/05/2015) / guess (cadences, the shape of the fight between the switches, links, enrage)',
                  DOC + ' "Encounter: Prime Evolutionary Operants"; the switches, Strain Incubation, Nanostrain Infusion and the links are InitializationCoreY83.Operants; the fight (Radiation Bath, Transmission, the maze, the Decontamination Sequence) is InitializationCoreY83.Controller; health: ' + 'set by the encounter simulator (SIM_TUNED, Level 3: a 20-bot raid kills the three in about eight minutes)',
                  'Operants', enc)


def controller_script():
    enc = {
        'tuning': tuning(None, None),
        'leash_range': 400.0,
        'auto_attack': False,
        'stationary': True,
        'events': False,
        'phases': [ph(1, 100, 'derived', 'The invisible controller of the encounter (Creature2 50979 "Augmenters God Unit"): no phases of its own')],
        'abilities': [],
    }
    return script('derived (the unit) / reference (the encounter has a controller: RaidCore header) / guess (what it runs)',
                  DOC + ' "Encounter"; InitializationCoreY83.Controller runs the fight: Radiation Bath, Transmission, the Fallout maze, the switches, Strain Incubation, the Decontamination Sequence and the enrage',
                  'Controller', enc)


def unit_script(name, health, abilities, module=None, interrupt_armor=None, label=None, events=False, aggro_range=None):
    enc = {
        'tuning': tuning(health),
        'leash_range': 140.0,
        'auto_attack': True,
        'events': events,
        'phases': [ph(1, 100, 'derived', 'One phase')],
        'abilities': abilities,
    }
    if interrupt_armor is not None:
        enc['interrupt_armor'] = interrupt_armor
    if aggro_range:
        enc['aggro_range'] = aggro_range
    return script(label or 'derived (spells) / guess (cadence)', 'Kit: the Spell4 rows whose developer text names ' + name + ' (derived); cadences are guesses; health: formula x ' + str(RAID_HEALTH_FACTOR) + ' x ' + str(round(SIM_RATIO, 3)) + ' (the simulator\'s ratio for the Operants; designed)', module, enc)


def units(h):
    return [
        ('controller', 'Augmenters God Unit', CONTROLLER, 'prime_evolutionary_operants', controller_script()),
        ('sternum_buster', 'Sternum Buster', STERNUM_BUSTER, 'prime_evolutionary_operants', unit_script('the Chest Burster (Sternum Buster)', h(STERNUM_BUSTER), [
            sp('Swell', 48832, 1000, 60000, 'self', 'derived (30 s channel, Spell4 48832 -> 59427: Scale and +damage) / ' + CADENCE, 'Spell4 48832: it grows for 30 s', while_casting=True),
            sp('Gut Reaction', 48691, 31000, 60000, 'self', 'derived (cast 3 s, circle r2.5: the self-destruct, Spell4 48691) / reference (Chestacabra: it swells, then bursts: ' + RC + ')', 'Spell4 48691'),
        ], label='derived (spells, Jabbithole: Bite 50072) / reference (Chest Burster mechanic) / guess (timing of the burst)')),
    ]


def trash_script(cid, name, abilities):
    return {'label': 'derived (spells) / guess (cadence)',
            'basis': 'Kit: the Spell4 rows whose developer text names the role (derived), and the abilities archived Jabbithole lists for ' + name + '; the cadences are guesses',
            'encounter': {'tuning': tuning(None), 'leash_range': 60.0, 'auto_attack': True, 'events': False,
                          'phases': [ph(1, 100, 'derived', 'Trash: one phase')], 'abilities': abilities}}


TRASH_KITS = {
    FREEBOT: [
        sp('Grinder', 77970, 6000, 14000, 'target', 'derived (cast 2 s, rect 8 x 50, then Shredded 78169, a 30 s DoT) / reference (Jabbithole lists Grinder, Shredded, Mega Punch, Crush, Pummel) / ' + CADENCE, 'Spell4 77970 -> 77937 -> Shredded 78169'),
        sp('Mega Punch', 78204, 10000, 20000, 'self', 'derived (cast 0.5 s, circle r20, root 0.5 s) / ' + CADENCE, 'Spell4 78204 -> 78205'),
    ],
    DRILLBOT: [
        sp('Recursive Reaction', 78265, 8000, 24000, 'random_player', 'derived (cast 5 s, squares and a ring, distributed damage) / ' + CADENCE, 'Spell4 78265 -> 78266 -> Recursive Overload 78268'),
        sp('Tainted Suppression Field', 78286, 5000, 16000, 'random_player', 'derived (cast 3 s, rect 6 x 30, a threat-cutting DoT field) / ' + CADENCE, 'Spell4 78286 -> field 78287 / debuff 78288'),
    ],
}
# the corpses burst when something comes near: Burst (Spell4 78311) summons a Sternum Buster and knocks down
CORPSE_KIT = [sp('Burst', 78311, 800, 120000, 'self', 'derived (cast 0.75 s, circle r3: a Sternum Buster 50425 and a knockdown, Spell4 78311) / reference (Jabbithole: Infested Corpse) / ' + CADENCE, 'Spell4 78311')]

# Trash packs: (id, centre z, [creature ids], basis). Positions are guesses along the corridor the objectives give.
PACKS = [
    ('ic-corridor-1', 1290.0, [FREEBOT, FREEBOT], 'the first room of the Central Access Corridor: two Phagetouched Freebots (objective 4633 asks for four kills)'),
    ('ic-corridor-2', 1225.0, [FREEBOT, FREEBOT, DRILLBOT], 'mid corridor: two Freebots and a Drillbot'),
    ('ic-corridor-3', 1150.0, [DRILLBOT, DRILLBOT, CORPSES[0]], 'near the Control Panels: Drillbots and an Infested Corpse'),
    ('ic-corridor-4', 1100.0, [DRILLBOT, FREEBOT, CORPSES[2]], 'before the Quarantine Door'),
]
PANEL_ZS = [1262.0, 1232.0, 1202.0, 1172.0, 1142.0, 1112.0]


def ring(centre, n, radius):
    x, y, z = centre
    if n == 1 or radius == 0:
        return [(x, y, z)] * n
    return [(round(x + radius * math.cos(2 * math.pi * k / n), 2), y, round(z + radius * math.sin(2 * math.pi * k / n), 2)) for k in range(n)]


def objectives_block():
    return {'kill': 2683, 'immortal': 2684,
            'challenges': {'hard_mode': {'id': 4636, 'mode': 'earned'}},
            'way_in': {'freebots': 4633, 'panels': 2681, 'door': 2682},
            'placeholders': [4637],
            'provenance': 'derived',
            'basis': 'PublicEventObjective 2683 (the kill), 2684 (Immortal) and 4636 (Evolutionary Revolutions: defeat the Operants with the Organic Incinerator active; renamed from Smooth Operator on 2015-06-23) of event 595 (derived); '
                     '4637 "Challenge 2" is a placeholder with no text or mechanic in the tables, so nothing advances it; a held challenge succeeds when the boss dies unless a script failed it, an earned one when a script earned it'}


def cid_of(x):
    """A record's Creature2 id (research blocks hold an int, the blocks this tool writes `{"normal": id}`)."""
    c = x['creature_id']
    return c['normal'] if isinstance(c, dict) else c


def main():
    doc = json.load(open(DOC_PATH))
    doc['generated_by'] = 'tools/research/gen_raid.py (research), tools/research/initialization_core_y83.py (Levels 1-2)'
    wired = ' Wired into code: tools/research/initialization_core_y83.py, BezgelorWorld.Scripts.InitializationCoreY83.'
    doc['meta']['description'] = doc['meta']['description'].replace(' Not wired into code.', '').replace(wired, '') + wired

    bosses_old = [e for e in doc['encounters'] if e.get('role') != 'miniboss']
    boss = next(e for e in bosses_old if e['id'] == 'prime_evolutionary_operants')

    # creatures the scripts spawn that the research blocks do not list
    extra = [c for c in [CONTROLLER, BREAKER, INCINERATOR_PANEL, INCINERATOR_BALL, INCINERATOR_CASTER, DOOR, FIELD_UNIT, FALLOUT_UNIT, EXIT_PORTAL, STERNUM_BUSTER] + CORPSES
             if not any(cid_of(x) == c for x in boss['creatures'] + boss['adds'] + doc['trash'])]
    if extra:
        from gen_common import creature_obj  # noqa: E402  (needs RESEARCH_CACHE)
        for c in extra:
            boss['adds'].append(creature_obj(c))

    est = {}
    for c in boss['creatures'] + boss['adds'] + doc['trash']:
        est[cid_of(c)] = c.get('est_max_health')

    def h(cid):
        if cid in SIM_TUNED:
            return SIM_TUNED[cid]
        v = est.get(cid)
        return int(round(v * RAID_HEALTH_FACTOR * SIM_RATIO)) if v and v > 1000 else None

    doc['level'] = {'normal_creature_level': 50, 'veteran_creature_level': 50, 'queue_min': 50, 'provenance': 'derived',
                    'basis': 'Creature2 levels of every [IC] unit are 50 (initialization-core-y83.json creatures); the wiki gives level 50 (' + FACTS + ')'}
    doc['difficulties'] = {
        'normal': {'note': 'the raid has one difficulty in the tables (Raid Prime 20 Man rows); the hard mode is the Organic Incinerator panel (Disintegration Resistant Coating), not a second difficulty'},
        'veteran': {'note': 'the game mode dialog offers raids as veteran only (Instances.Rules.game_mode_dialog); the same creatures and tuning'},
    }
    doc['expected_completion_minutes'] = 30
    doc['expected_completion_basis'] = 'reference: "boss in a box, under 30 minutes" (the developers, 2015-08-04: https://www.gamewatcher.com/news/2015-08-04-carbine-studios-discuss-new-upcoming-20-player-raid-in-mmo-wildstar)'
    doc['coordinate_note'] = 'position = [x, y, z] with y up (WorldLocation2 position0..2)'

    portal = next(e for e in doc['entrances'] if e['kind'] == 'open_world_portal')
    portal['basis'] = ('Creature2 70314 "Augmentor\'s Teleporter" ("Q9960 Augmentor\'s Teleporter Unit - The Defile", derived) stands in the Defile in the NexusForever world capture our creature spawns come from; InstancePortal 202; '
                       'the housing decor teleporter Spell4 79904 -> WorldLocation2 49911 (1061, Promenade of Ruin) is the only world position the tables give (derived)')
    portal['provenance'] = 'derived'
    doc['entrances'] = [
        {'kind': 'start', 'position': list(START), 'yaw': 0.0, 'world_location_id': 45914, 'world_id': WORLD, 'provenance': 'derived',
         'basis': 'WorldLocation2 45914, zone 4749 External Access Chamber (the first room of the raid; derived)'},
        portal,
        {'kind': 'exit_portal', 'creature_id': EXIT_PORTAL, 'instance_portal_id': 203, 'world_id': WORLD, 'position': [START[0] + 6.0, START[1], START[2] - 4.0], 'provenance': 'guess',
         'basis': 'Creature2 70392 "Exit Panel" ("[IC] w3040 - Exit Panel - Instance Exit Teleporter", InstancePortal 203, spell 79872 "Return to Nexus", derived); beside the start, 6 m off (guess); '
                  'a second one stands in the boss room after the kill (designed)'},
    ]
    doc['lockout'] = {'period': 'weekly', 'provenance': 'reference',
                      'basis': 'weekly, Wednesday 2am PST; the kill of the Operants saves (' + WIKI + 'Raid); the single encounter of this file saves on its kill'}

    # -- spawns ------------------------------------------------------------------------------
    spawns = []

    def add(sid, cid, pos, role, encounter, basis, provenance='guess', yaw=0.0, **kw):
        s = {'id': sid, 'creature_id': {'normal': cid}, 'position': [round(c, 2) for c in pos], 'yaw': yaw, 'role': role, 'encounter': encounter,
             'faction1': 1209, 'faction2': 1209, 'provenance': provenance, 'basis': basis}
        s.update(kw)
        spawns.append(s)

    for side, pos in OPERANTS.items():
        add('operant_' + side, OPERANT, pos, 'boss', 'prime_evolutionary_operants',
            'the %s Operant: LUI-BossMods Aug[] position (reference), the addons recorded it from the live unit; facing the middle of the room (the Organic Incinerator) is a guess' % side,
            provenance='reference', yaw=facing(pos, CENTRE))
    add('controller', CONTROLLER, CENTRE, 'unit', 'prime_evolutionary_operants',
        'the invisible controller stands at the Organic Incinerator\'s place: RaidCore ORGANIC_INCINERATOR (1268, -800, 876), WorldLocation2 47530 / 49795 (derived)', provenance='derived')
    add('organic_incinerator_panel', INCINERATOR_PANEL, (CENTRE[0], CENTRE[1], CENTRE[2] + 2.0), 'prop', 'prime_evolutionary_operants',
        'the hard-mode panel (Creature2 65932 "[IC] e2681 - Augmentors - Panel") at the centre of the room, "where is the Organic Incinerator button" (RaidCore); 2 m off the centre (guess)', provenance='reference')
    for side, pos in OPERANTS.items():
        x, y, z = pos
        cx, cz = CENTRE[0] - x, CENTRE[2] - z
        d = math.hypot(cx, cz)
        link = (x + cx / d * 28.0, y, z + cz / d * 28.0)
        add('link_' + side, BREAKER, link, 'prop', 'prime_evolutionary_operants',
            'the Operant\'s link (Creature2 61597 "Circuit Breaker", an invisible 1-unit object): 28 m from the Operant towards the middle of the room, on the line to its tank (designed; RaidCore draws 22 static lines from the walls to the Operants)', provenance='guess')
    doc['doors'] = [{'id': 'quarantine_door', 'creature_id': DOOR, 'name': 'Quarantine Door', 'position': list(DOOR_AT), 'yaw': 0.0, 'opens_on_objective': 2682, 'provenance': 'derived',
                     'basis': 'Creature2 66047 "Quarantine Door (Boss Room)" ("[IC] e2681 - Augmentors - Quarantine Door"), the place of objective 2682 (WorldLocation2 49904; derived); closed until the six Control Panels are used (objective 2681)'}]
    for i, z in enumerate(PANEL_ZS):
        side = -12.0 if i % 2 == 0 else 12.0
        add('control_panel-%d' % (i + 1), PANEL, (1268.5 + side, floor_y(z) + 0.0, z), 'prop', None,
            'Control Panels of objective 2681 (target group 12539 -> Creature2 68824; derived), six of them along the corridor, alternating sides (their places are a guess)', provenance='guess')
    for pid, z, ids, basis in PACKS:
        for i, (cid, pos) in enumerate(zip(ids, ring((1268.5, floor_y(z), z), len(ids), 4.0))):
            add('%s-%d' % (pid, i + 1), cid, (pos[0], floor_y(pos[2]), pos[2]), 'trash', None, basis + '; places on a 4 m ring around a point in the corridor (guess)', pack=pid)
            spawns[-1].pop('encounter')
    doc['spawns'] = spawns

    # -- the encounter -------------------------------------------------------------------------
    boss['role'] = 'boss'
    boss['creature_id'] = {'normal': OPERANT}
    boss['defeated_by'] = [OPERANT]
    boss['defeated_count'] = 3
    boss['script'] = operant_script(h(OPERANT))
    boss['objectives'] = objectives_block()
    boss['location'] = {'position': list(CENTRE), 'provenance': 'derived', 'basis': 'WorldLocation2 47530 (derived); objective 2683 is anchored at 45913 (1268.2, -800.6, 922.0)'}
    doc['encounters'] = [boss]

    # -- units (scripted parts of the encounter) -----------------------------------------------------
    us = []
    for uid, name, cid, enc, sc in units(h):
        us.append({'id': uid, 'name': name, 'creature_id': {'normal': cid}, 'encounter': enc, 'script': sc})
    doc['units'] = us

    # -- trash ---------------------------------------------------------------------------------------
    trash = []
    for t in doc['trash']:
        cid = t['creature_id'] if isinstance(t['creature_id'], int) else t['creature_id']['normal']
        t['id'] = 'trash_%d' % cid
        t['creature_id'] = {'normal': cid}
        t['role'] = 'trash' if cid in TRASH_KITS else 'prop'
        if cid in TRASH_KITS:
            t['script'] = trash_script(cid, t['name'], TRASH_KITS[cid])
            t['script']['encounter']['tuning'] = tuning(h(cid))
            t['script']['basis'] += '; health: formula x ' + str(RAID_HEALTH_FACTOR) + ' x ' + str(round(SIM_RATIO, 3)) + ' (the simulator\'s ratio for the Operants; designed)'
        trash.append(t)
    known = {t['creature_id']['normal'] for t in trash}
    from gen_common import creature_obj  # noqa: E402
    for cid in CORPSES:
        if cid not in known:
            c = creature_obj(cid)
            c['id'] = 'trash_%d' % cid
            c['creature_id'] = {'normal': cid}
            c['role'] = 'trash'
            c['script'] = trash_script(cid, c['name'], CORPSE_KIT)
            c['script']['encounter']['tuning'] = tuning(h(cid))
            c['script']['encounter']['auto_attack'] = False
            c['script']['encounter']['aggro_range'] = 12.0
            trash.append(c)
    missing = {cid for _, _, ids, _ in PACKS for cid in ids} - {t['creature_id']['normal'] for t in trash}
    assert not missing, missing
    doc['trash'] = trash

    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    open(DOC_PATH, 'a').write('\n')

    write_event()
    print('initialization-core-y83.json: %d spawns, %d encounters, %d units, %d trash; event 595 written' % (len(spawns), len(doc['encounters']), len(us), len(trash)))


# ---------------------------------------------------------------------------------------------
# public event 595

def write_event():
    ev = json.load(open(EVENTS_PATH))
    ev['events'] = [e for e in ev['events'] if e.get('id') != EVENT]
    ev['events'].append({
        'id': EVENT,
        'name': 'Corrupted WiFi (Initialization Core Y-83, world 3040)',
        'label': 'designed. Objectives, texts, counts and anchors are the client tables (derived, PublicEvent 595 / PublicEventObjective 2681-2684, 4633, 4636, 4637). '
                 'The order is the public record\'s (reference, ' + WIKI + 'Initialization_Core_Y-83 and the 2015-05-05 patch notes: "this new single-boss 20-player raid"): kill the Freebots (4633) and activate six '
                 'Control Panels (2681) to unlock the Quarantine Door, open it (2682), then the Prime Evolutionary Operants (2683). Immortal (2684) and Evolutionary Revolutions (4636, the Organic Incinerator active) '
                 'are bonus objectives held by the map script (InitializationCoreY83); "Challenge 2" (4637) has no text or mechanic in the tables and is never advanced. The three Operants are three units of Creature2 50472: '
                 'the map script advances 2683 when the third dies (a creditless objective: the event\'s kill credit counts each unit). No medal: raids had none.',
        'start': {'kind': 'script'},
        'scope': 'instance',
        'sequence': [[4633, 2681], [2682], [2683]],
        'bonus': [2684, 4636, 4637],
        'counts': {'2684': 1, '4636': 1, '4637': 1},
        'credit': {'4633': {'kill': [FREEBOT]}},
        # the Operants' objective carries the completes-the-event flag; the map script ends the event itself, after the challenges
        'no_complete': [2683],
        # the tracker shows objectives as the group reaches them (docs/design/designed-values.md, "Revealing per instance")
        'reveal': 'area',
        'alongside': {'2683': [2684, 4636, 4637]},
    })
    json.dump(canonicalise(ev), open(EVENTS_PATH, 'w'), indent=2, ensure_ascii=False)
    open(EVENTS_PATH, 'a').write('\n')


if __name__ == '__main__':
    main()
