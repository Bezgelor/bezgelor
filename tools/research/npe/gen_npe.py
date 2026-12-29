"""Generate the New Player Experience instance data (bezgelor.instance.v2 plus a
`tutorial` block) for world 3460, from the client tables and the NF capture.

    RESEARCH_CACHE=<dir with tbl.pkl> python3 tools/research/npe/gen_npe.py

Writes apps/bezgelor_data/priv/data/instances/new-player-experience.json.
Every location and spawn carries source (derived | reference | guess) and basis;
docs/research/2026-10-11-npe.md explains the joins and the guesses.
"""
import json, math, os, sys
import os as _os
import sys as _sys
_sys.path.insert(0, _os.path.join(_os.path.dirname(_os.path.abspath(__file__)), '../..', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
from gen_common import *  # noqa: E402,F401  (T, row, tx, spell_obj)

ROOT = os.path.abspath(os.path.join(HERE, '..', '..', '..'))
OUT = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/instances/new-player-experience.json')
WL = {r['ID']: r for r in T['WorldLocation2']}


def yaw_deg(w):
    """Yaw about +y in degrees from a WorldLocation2 facing quaternion (x, y, z, w)."""
    return round(math.degrees(2 * math.atan2(w['facing1'], w['facing3'])), 1)


def pos(w):
    return [round(w['position0'], 2), round(w['position1'], 2), round(w['position2'], 2)]


def loc(wl_id, label, source, basis, zone=None, yaw=None):
    w = WL[wl_id]
    return {'label': label, 'world_id': w['worldId'], 'zone_id': zone if zone is not None else w['worldZoneId'],
            'world_location_id': wl_id, 'position': pos(w), 'yaw': yaw if yaw is not None else yaw_deg(w),
            'source': source, 'basis': basis}


def spawn(sid, label, creature_id, at, source, basis, faction='both', group='always', yaw=None, role='flavour'):
    if isinstance(at, int):
        w = WL[at]
        position, y = pos(w), yaw_deg(w)
        basis = '%s (WorldLocation2 %d)' % (basis, at)
    else:
        position, y = [round(v, 2) for v in at], 0.0
    return {'id': sid, 'label': label, 'creature_id': {'normal': creature_id}, 'position': position,
            'yaw': yaw if yaw is not None else y, 'role': role, 'faction': faction, 'group': group,
            'source': source, 'basis': basis}


def ability(spell4_id, first_ms, every_ms, target='target', jitter_ms=1000):
    s = spell_obj(row('Spell4', spell4_id))
    return {'name': s['name'], 'spell4_id': spell4_id, 'first_ms': first_ms, 'every_ms': every_ms,
            'jitter_ms': jitter_ms, 'target': target, 'label': 'guess'}


# -- locations --------------------------------------------------------------------------

LOCATIONS = {
    'start': loc(51596, 'Rider\'s Reef cryo start (new characters)', 'derived',
                 'NF character_create (creationStart 4, every race) = WorldLocation2 51596, zone 6009'),
    'combat_exile': dict(loc(51615, 'Warfare Woods, Exile simulation arrival', 'guess', '', yaw=180.0),
                         position=[-173.1, -879.5, 263.1], basis=(
                             'A test character stood at (-173.1, -879.5, 263.1) in the Exile lane (x, height, z; in-game reports bez-shn8 / '
                             'bez-rp7a), and the project chose that spot for the player to warp in. An observed position, not a retail WorldLocation2, '
                             'so it is a guess (the height is the observed -879.5, the top of the landing pad; the terrain under it is -881.5 and landing there puts the character inside the pad, found in a client test, bez-shn8). The retail Dorian Walker (capture spawn 198, -167.5 -847.9 625.6) is 364 m from it, past '
                             'the 200 m view range (179 m from the old landing), so Dorian is also placed (spawn e_dorian_arrival) 12 m '
                             'ahead of this spot. The cinematic keeps its own camera spot')),
    'combat_dominion': loc(52853, 'Warfare Woods, Dominion lane start', 'guess',
                           'Unreferenced WorldLocation2 in zone 5967 at the same offset from the Virtual Defense Dagun '
                           'objective area (52898) as 51668 is from the Exile one'),
    'skyplot': loc(51611, 'Protostar\'s Model Skyplot arrival', 'guess',
                   'Unreferenced WorldLocation2 in zone 5969 facing into the skyplot, beside the hoverboard dispenser '
                   '(74780) and Phineas T. Rotostar (73421); 51617/51622 are the cinematic anchors'),
    'solitude': loc(51610, 'Solitude of Secrets arrival', 'guess',
                    'Unreferenced WorldLocation2 in zone 5968, 12 units from Dorian Walker / Artemis Zin (the '
                    'Lots in Store! receiver location 51743)'),
    'docking_exile': loc(51675, 'Gambler\'s Ruin docking bay (awake)', 'guess',
                         'WorldLocation2 in zone 5998 facing the room, 14 units from Dorian Walker 74812 (Deconstruct '
                         'the Construct receiver location 51693); its Dominion mirror is 52851'),
    'docking_dominion': loc(52851, 'Destiny docking bay (awake)', 'guess',
                            'WorldLocation2 in zone 5999 facing the room, 12 units from Artemis Zin 74863 (receiver '
                            'location 52906)'),
}
LOCATIONS['combat_exile'].pop('world_location_id')  # a chosen point, not a WorldLocation2

# Bon Voyage's receivers stand at the faction starting zones' landing sites (NF captures);
# the arrival is NF's veteran start beside them (NF character_create creationStart 3).
DESTINATIONS = {
    'northern_wilds': {'label': 'Northern Wilds landing (Scout Frostfield)', 'world_id': 426, 'zone_id': 0,
                       'position': [4110.71, -658.6249, -5145.48], 'yaw': round(math.degrees(0.317613), 1),
                       'source': 'derived', 'basis': 'NF character_create Exile Human/Granok Veteran; Scout Frostfield 53532 '
                       '(Bon Voyage 10528 receiver, WorldLocation2 42074) stands 22 units away'},
    'everstar_grove': {'label': 'Everstar Grove landing (Scout Frostfield)', 'world_id': 990, 'zone_id': 0,
                       'position': [-771.823, -904.2852, -2269.56], 'yaw': round(math.degrees(-1.1214035), 1),
                       'source': 'derived', 'basis': 'NF character_create Exile Aurin/Mordesh Veteran; Scout Frostfield 53533 '
                       '(Bon Voyage 10528 receiver) stands 6 units away'},
    'crimson_isle': {'label': 'Crimson Isle landing (Lieutenant Ticus)', 'world_id': 870, 'zone_id': 0,
                     'position': [-8261.398, -995.471, -242.3648], 'yaw': round(math.degrees(-2.215535), 1),
                     'source': 'derived', 'basis': 'NF character_create Dominion Draken/Chua Veteran; Lieutenant Ticus 53620 '
                     '(Bon Voyage 10530 receiver, WorldLocation2 42150) stands 7 units away'},
    'levian_bay': {'label': 'Levian Bay landing (Lieutenant Ticus)', 'world_id': 1387, 'zone_id': 0,
                   'position': [-3835.341, -980.2174, -6050.524], 'yaw': round(math.degrees(-0.45682), 1),
                   'source': 'derived', 'basis': 'NF character_create Dominion Cassian/Mechari Veteran; Lieutenant Ticus 53619 '
                   '(Bon Voyage 10530 receiver) stands 3 units away'},
}

# -- the flow (quest ids, Quest2 titles; roles are the research's reading of the chain) ---

FLOW = {
    'exile': {
        'quests': {'navigate_1': 10513, 'navigate_2': 10527, 'meet_guide': 10529, 'combat': 10518,
                   'housing': 10525, 'store': 10540, 'circuits': 10519, 'construct': 10520, 'voyage': 10528},
        'guide': [73491, 74812],
        'combat_location': 'combat_exile', 'docking_location': 'docking_exile', 'cinematic_combat': True,
        'zone_docking': 5998,
        'departures': [
            {'creature_id': 73606, 'destination': 'northern_wilds', 'objective_id': 21328, 'spell4_id': 34680},
            {'creature_id': 73605, 'destination': 'everstar_grove', 'objective_id': 21329, 'spell4_id': 34681},
        ],
        'objectives': {'manifestations': 21294, 'platform': 21295, 'construct_kill': 21296,
                       'mines': {73463: 21287, 73667: 21340, 73668: 21318}},
    },
    'dominion': {
        'quests': {'navigate_1': 10521, 'navigate_2': 10532, 'meet_guide': 10533, 'combat': 10524,
                   'housing': 10526, 'store': 10541, 'circuits': 10522, 'construct': 10523, 'voyage': 10530},
        'guide': [74861, 74863],
        'combat_location': 'combat_dominion', 'docking_location': 'docking_dominion', 'cinematic_combat': False,
        'zone_docking': 5999,
        'departures': [
            {'creature_id': 74773, 'destination': 'levian_bay', 'objective_id': 21349, 'spell4_id': 50279},
            {'creature_id': 74772, 'destination': 'crimson_isle', 'objective_id': 21350, 'spell4_id': 37270},
        ],
        'objectives': {'manifestations': 21307, 'platform': 21308, 'construct_kill': 21310,
                       'mines': {73463: 21313, 73667: 21314, 73668: 21315}},
    },
}

PROJECTORS = [
    {'creature_id': 73741, 'role': 'housing', 'zone_id': 4965, 'to': 'skyplot',
     'source': 'derived', 'basis': 'Creature2 73741 "Housing Projector" (Spell4 87061 Holo Teleport/Transport Projector); '
     'A Claim to Stake objective 21344/21377 "Right-click the Housing Projector ... to continue to the Protostar Model Skyplot" (EnterZone 4965)'},
    {'creature_id': 73743, 'role': 'store', 'zone_id': 4964, 'to': 'solitude',
     'source': 'derived', 'basis': 'Creature2 73743 "Mission Projector"; Lots in Store! objective 21373/21376 "... to continue to the Mission Simulation" (EnterZone 4964)'},
    {'creature_id': 73745, 'role': 'construct', 'zone_id': None, 'to': 'docking',
     'source': 'derived', 'basis': 'Creature2 73745 "Cryo Projector"; Deconstruct the Construct objective 21298/21311 "... to end the simulation and wake from cryosleep" (EnterZone 5998 Exile / 5999 Dominion)'},
]

# -- spawns the NF capture lacks (Dominion lane, script spawns) -----------------------------

D_BEAST_CENTER = WL[52898]
E_BEAST_CENTER = WL[51739]
# The Exile lane's 27 Virtual Battle Beasts (NF capture) moved to the Dominion objective area
# keeps their spread; heights take the Dominion anchor's (the two lanes' anchors lie within 3 units).
EXILE_BEASTS = [(-100.1, 352.6), (-101.0, 327.0), (-106.9, 310.9), (-111.9, 365.2), (-125.9, 369.3), (-130.9, 356.3),
                (-135.4, 340.5), (-140.3, 296.3), (-146.7, 358.8), (-158.1, 308.9), (-159.6, 349.0), (-165.1, 324.7),
                (-171.9, 314.1), (-172.3, 364.0), (-178.0, 331.3), (-84.2, 334.8)]


# The terrain's height under each Dagun (BezgelorData.Terrain.height("NewPlayerExperience", x, z), measured
# 2026-11-28): the anchor's flat -875.49 put them up to 5.1 m underground, where a player is attacked from below
# the ground until they move (owner report, Dominion lane).
DAGUN_GROUND = [-873.63, -873.1, -874.6, -873.22, -871.75, -874.35, -874.47, -876.74, -873.88, -873.64, -873.09, -873.33, -871.05, -871.11, -872.14, -870.39]


def dominion_daguns():
    dx = D_BEAST_CENTER['position0'] - E_BEAST_CENTER['position0']
    dz = D_BEAST_CENTER['position2'] - E_BEAST_CENTER['position2']
    out = []
    for i, (x, z) in enumerate(EXILE_BEASTS):
        out.append(spawn('dagun_%02d' % (i + 1), 'Virtual Defense Dagun', 73465,
                         [x + dx, DAGUN_GROUND[i], z + dz], 'guess',
                         'The Exile lane\'s Virtual Battle Beast %d (NF capture) translated by the offset between the two '
                         '"kill five" objective areas (WorldLocation2 51739 -> 52898); Face of the Enemy 10524 objective 21312'
                         '; height is the terrain\'s at that spot (the anchor\'s flat height put some of them up to 5 m underground)'
                         % (i + 1), faction='dominion', role='add'))
    return out


SPAWNS = (
    dominion_daguns() + [
        spawn('d_mine_1', 'Explosive Sim-Mine', 73463, 52899, 'derived', 'Objective 21313 marker', faction='dominion', role='object'),
        spawn('d_mine_2', 'Bigger Explosive Sim-Mine', 73667, 52900, 'derived', 'Objective 21314 marker (text names 73667)', faction='dominion', role='object'),
        spawn('d_mine_3', 'Biggest Explosive Sim-Mine', 73668, 52901, 'derived', 'Objective 21315 marker (text names 73668)', faction='dominion', role='object'),
        spawn('d_turret_1', 'Sim-Turret', 74862, 52902, 'derived', 'Objective 21316 marker 1', faction='dominion', role='add'),
        spawn('d_turret_2', 'Sim-Turret', 74862, 52903, 'derived', 'Objective 21316 marker 2', faction='dominion', role='add'),
        spawn('artemis_combat', 'Artemis Zin (Warfare Woods)', 74861, 52904, 'derived',
              'Objective 21358 "Accept the Quest from Artemis Zin" marker', faction='dominion', role='helper'),
        spawn('d_housing_projector', 'Housing Projector', 73741, 52905, 'derived', 'Objective 21377 marker', faction='dominion', role='object'),
        spawn('artemis_solitude', 'Artemis Zin (Solitude of Secrets)', 74861, 51743, 'derived',
              'Lots in Store! 10541 receiver location (shared with Dorian Walker\'s for 10540)', faction='dominion', role='helper'),
        spawn('artemis_docking', 'Artemis Zin (Destiny docking bay)', 74863, 52906, 'derived',
              'Deconstruct the Construct 10523 receiver location', faction='dominion', role='helper'),
        spawn('juro', 'Chancellor Juro Takigurian', 74778, 52750, 'derived', 'Bon Voyage objective 21347 marker',
              faction='dominion', role='helper'),
        spawn('terminal_levian', 'Departures Terminal: Levian Bay', 74773, 52748, 'derived',
              'Bon Voyage objective 21349 "via Levian Bay" marker', faction='dominion', role='object'),
        spawn('terminal_crimson', 'Departures Terminal: Crimson Isle', 74772, 52747, 'derived',
              'Bon Voyage objective 21350 "via Crimson Isle" marker', faction='dominion', role='object'),
        # The final "kill three" groups: neither TargetGroup's creatures are in the capture. The
        # combat cinematic's Legionnaire and Elite actors stand on WorldLocation2 52923-52926.
        spawn('e_legionnaire_1', 'Virtual Legionnaire', 73492, 52923, 'guess',
              'TargetGroup 14356 (objective 21290); the combat cinematic\'s Legionnaire actor stands here',
              faction='exile', group='combat_final', role='add'),
        spawn('e_legionnaire_2', 'Virtual Legionnaire', 73492, 52925, 'guess',
              'TargetGroup 14356; a cinematic Exile elite actor\'s spot', faction='exile', group='combat_final', role='add'),
        spawn('e_legionnaire_3', 'Virtual Legionnaire', 73492, 51740, 'guess',
              'TargetGroup 14356; centre of objective 21290\'s area', faction='exile', group='combat_final', role='add'),
        spawn('e_dorian_arrival', 'Dorian Walker', 73491, [-173.1, -881.5, 275.1], 'guess',
              '12 m ahead of the Exile arrival (observed -173.1 -879.5 263.1), so the guide is in view and in reach on '
              'arrival: the retail Dorian of the lane (capture spawn 198, -167.5 -847.9 625.6) is 364 m from it, past the 200 m '
              'view range (bez-rp7a). Height is the terrain\'s there', faction='exile', group='always'),
        spawn('d_artemis_arrival', 'Artemis Zin', 74861, [30.22, -877.9, 239.54], 'guess',
              '12 m ahead of the Dominion lane start (25.59 -877.18 228.47), facing it, so the guide is in view and in reach on '
              'arrival: the retail Artemis of the lane (objective 21358 marker, 52904: 142.5 -849.5 544.8) is 338 m from it, past the '
              'client\'s 200 m view range, so no Dominion character saw her (the Exile twin is e_dorian_arrival). Height is the '
              'terrain\'s there', faction='dominion', group='always', yaw=22.7),
        spawn('d_elite_1', 'Virtual Elite Exile', 73473, 52920, 'guess',
              'TargetGroup 14402 (objective 21317); unreferenced WorldLocation2 in the Dominion kill area 53015',
              faction='dominion', group='combat_final', role='add'),
        spawn('d_elite_2', 'Virtual Elite Exile', 73473, 52921, 'guess', 'TargetGroup 14402; Dominion kill area anchor',
              faction='dominion', group='combat_final', role='add'),
        spawn('d_elite_3', 'Virtual Elite Exile', 73473, 52810, 'guess', 'TargetGroup 14402; Dominion kill area anchor',
              faction='dominion', group='combat_final', role='add'),
        spawn('construct', 'Virtual Eldan Defense Construct', 73499, 51744, 'guess',
              'Objective 21296/21310 area centre (radius 27); appears once the player reaches the platform (objective '
              '21295/21308), as the quest text orders', group='construct', role='boss'),
    ]
)

# Creatures of the capture that only one faction meets (despawned for the other).
FACTION_ONLY = {
    'exile': [
        {'creature_id': 73491, 'near': [611.1, -399.6, 283.2], 'basis': 'Dorian Walker in the Solitude of Secrets (shared area); '
         'Artemis Zin stands there for the Dominion'},
    ],
}

def kit(spell4_id, basis):
    """A Spell4 row of a creature's kit, labelled by its basis."""
    s = {k: v for k, v in spell_obj(row('Spell4', spell4_id)).items() if k != 'label'}
    return dict(s, source='derived', basis=basis)


# The Sim-Turrets of The Face of the Enemy: "Interrupt the Sim-Turret ... then destroy it"
# (objectives 21288/21316). Each lane's turret has its own Charging row; the two share Turret
# Immune and the Moment of Opportunity.
TURRET_IMMUNE = 85474
TURRET_MOO = 85472
TURRET_BASIS = (
    'Spell4 %d "Turret Immune - NPEU - Part 2" (SpellEffectImmunity to Damage, until removed; "This turret is protected '
    'from damage unless it is interrupted while charging."), the lane\'s "Charging" (an 8 s cast at its primary target, '
    'a 30 m line telegraph 16212 and a Damage row; "While the turret charges, use an interrupt ability on it!") and '
    'Spell4 %d "Moment of Opportunity - NPEU - Part 2" (SpellForceRemove of Turret Immune, Vulnerability and Disable for '
    '15 s, Turret Immune again after 15 s; "The turret is vulnerable! This is your opportunity to attack!"). Charging '
    'needs its caster not under the Moment of Opportunity (Prerequisite 41722). The guide\'s call (CommunicatorMessages '
    '7972/8018: "use yer interrupt ability to stop their firin\' sequence. Once ya do, they\'ll be vulnerable") has the '
    'turrets fire at the player: they are Friendly To All (219), so they are made aggressive. Their aggro range is the '
    'telegraph\'s 30 m; the cadence (a charge every 10 s, 2 s after the last one ends) is a guess.'
) % (TURRET_IMMUNE, TURRET_MOO)


def turret(eid, name, creature_id, charging, objective):
    return {
        'id': eid, 'name': name, 'creature_id': {'normal': creature_id},
        'abilities': [kit(charging, 'Spell4 %d, the turret\'s Charging (objective %d)' % (charging, objective)),
                      kit(TURRET_IMMUNE, 'Spell4 %d "Turret Immune - NPEU - Part 2"' % TURRET_IMMUNE),
                      kit(TURRET_MOO, 'Spell4 %d "Moment of Opportunity - NPEU - Part 2"' % TURRET_MOO)],
        'script': {
            'label': 'guess',
            'basis': TURRET_BASIS,
            'encounter': {
                'creature_id': creature_id, 'name': 'Sim-Turret', 'aggressive': True, 'aggro_range': 30.0,
                'stationary': True, 'auto_attack': False, 'interrupt_armor': 0, 'despawn_on_reset': False,
                'passives': [TURRET_IMMUNE], 'moo_spell': TURRET_MOO,
                'abilities': [ability(charging, 1000, 10000, 'target', jitter_ms=0)],
            },
        },
    }


SWORD_KIT = (85438, 85439)
SWORD_BASIS = (
    'Spell4 85438 "Rapid Slash" (a 5.6 s cast, a 7 m cone telegraph that fills over the last 1.9 s, Damage and a Knockback) '
    'and 85439 "Sonic Blade" (a 5.8 s cast, two 1 x 16 m line telegraphs, a square and a circle, Damage), both tagged '
    '"Humanoid 2H Sword (NPE ONLY)": the sword kit of the Virtual Legionnaire (73492, the Exile lane\'s enemy) and the '
    'Virtual Elite Exile (73473, the Dominion lane\'s). Creature2 lists no spells, carries no armor and has no Moment of '
    'Opportunity of its own. The objective text ("using what you learned about your abilities and interrupts") has the '
    'player interrupt the long casts, so they have no interrupt armor: an interrupt that lands breaks the cast and gives '
    'the zone\'s generic Moment of Opportunity. The cadence (Rapid Slash 3 s into the fight and every 12 s, Sonic Blade 9 s '
    'and every 16 s) is a guess; between casts they swing.'
)


def swordsman(eid, name, creature_id, quest):
    return {
        'id': eid, 'name': name, 'creature_id': {'normal': creature_id},
        'abilities': [kit(i, 'Spell4 %d "Humanoid 2H Sword (NPE ONLY)" (%s)' % (i, quest)) for i in SWORD_KIT],
        'script': {
            'label': 'guess',
            'basis': SWORD_BASIS,
            'encounter': {
                'creature_id': creature_id, 'name': name, 'auto_attack': True, 'interrupt_armor': 0,
                'despawn_on_reset': False,
                'abilities': [ability(85438, 3000, 12000, 'target', jitter_ms=0),
                              ability(85439, 9000, 16000, 'target', jitter_ms=0)],
            },
        },
    }


ENCOUNTERS = [
    {
        'id': 'construct', 'name': 'Virtual Eldan Defense Construct', 'creature_id': {'normal': 73499},
        'abilities': [kit(i, 'Spell4 %d "(NPE Boss) Protector Bot"' % i) for i in (85523, 85535, 85550)],
        'script': {
            'label': 'guess',
            'basis': 'The construct\'s kit is the three Spell4 rows tagged "(NPE Boss) Protector Bot" (Vortex Grenades, '
                     'Ionic Discharge, Plasma Sweep); no cadence is published, so each is cast on a timer that leaves a '
                     'level 2 player time to read the telegraph and step out (docs/research/2026-10-11-npe.md).',
            'encounter': {
                'creature_id': 73499, 'name': 'Virtual Eldan Defense Construct', 'leash_range': 45.0,
                'despawn_on_reset': False, 'auto_attack': True,
                'abilities': [ability(85550, 4000, 12000, 'target'), ability(85535, 9000, 16000, 'self'),
                              ability(85523, 14000, 20000, 'target')],
                'phases': [{'id': 1, 'health_below': 100, 'label': 'guess'}],
            },
        },
    },
    swordsman('legionnaire', 'Virtual Legionnaire', 73492, 'the Exile lane\'s objective 21290'),
    swordsman('elite_exile', 'Virtual Elite Exile', 73473,
              'The Face of the Enemy\'s objective 21317, "using what you learned about your abilities and interrupts"'),
    turret('turret_exile_lane', 'Sim-Turret (Exile lane)', 73494, 85469, 21288),
    turret('turret_dominion_lane', 'Sim-Turret (Dominion lane)', 74862, 86978, 21316),
]

# Tutorial popups and communicator calls the server must send (the client raises
# none of these itself: decompiled tutorial manager 0x140437a10 call sites, and the
# CommunicatorMessages rows with flag 0x1). Which step shows which is matched by
# title against the objective texts: a design.
PROMPTS = [
    {'on': 'accepted', 'role': 'navigate_1', 'tutorials': [122, 124], 'communicator': {'exile': 7976, 'dominion': 7995},
     'basis': 'Tutorial 122 Movement, 124 Camera; CommunicatorMessages 7976/7995 "move onto the pad in the blue circle" (flag 1, no condition)'},
    {'on': 'objective', 'role': 'navigate_1', 'index': 1, 'tutorials': [399],
     'basis': 'Tutorial 399 Camera reminder; objective 3 of 5 "To rotate the camera ... hold the right mouse button"'},
    {'on': 'objective', 'role': 'navigate_1', 'index': 3, 'tutorials': [154],
     'basis': 'Tutorial 154 Quests: Objective Directions; objective 5 "Press ... to see a Direction Arrow"'},
    {'on': 'accepted', 'role': 'navigate_2', 'tutorials': [123],
     'basis': 'Tutorial 123 Jump; objective 1 "jump onto the high platform"'},
    {'on': 'objective', 'role': 'navigate_2', 'index': 0, 'tutorials': [400, 150],
     'basis': 'Tutorial 400 double jump (objective 2), 150 Interactive Objects (objective 3, the Hoverboard Projector)'},
    {'on': 'accepted', 'role': 'meet_guide', 'tutorials': [360, 371],
     'basis': 'Tutorial 360 Icons: Quest Available, 371 Icons: Talk To; the guide is the first quest NPC'},
    {'on': 'accepted', 'role': 'combat', 'tutorials': [363, 128, 276, 277, 278, 279, 280, 281], 'communicator': {'exile': 7970, 'dominion': 8001},
     'basis': 'Tutorial 363/128 Limited Action Set ("Use your Abilities on the Action Bar"), 276-281 Class Resource (the client shows the '
              'player class\'s by its prerequisite); CommunicatorMessages 7970/8001 (flag 1, The Face of the Enemy accepted)'},
    {'on': 'objective', 'role': 'combat', 'index': 0, 'tutorials': [73, 271], 'communicator': {'exile': 7975, 'dominion': 8007},
     'basis': 'Tutorial 73 Telegraphs, 271 Dash ("Detonate ... and avoid the telegraph"); CommunicatorMessages 7975/8007 "mines up ahead" (flag 1)'},
    {'on': 'objective', 'role': 'combat', 'index': 3, 'tutorials': [405, 390],
     'basis': 'Tutorial 405/390 Moments of Opportunity ("Interrupt the Sim-Turret ... then destroy it")'},
    {'on': 'objective', 'role': 'combat', 'index': 4, 'tutorials': [318],
     'basis': 'Tutorial 318 Interrupt Armor ("Kill ... using what you learned about your abilities and interrupts")'},
    {'on': 'completed', 'role': 'combat', 'tutorials': [370],
     'basis': 'Tutorial 370 Icons: Quest Complete (the guide now has a quest to give and turn in)'},
    {'on': 'accepted', 'role': 'housing', 'tutorials': [403], 'basis': 'Tutorial 403 Housing Info (A Claim to Stake)'},
    {'on': 'teleport', 'to': 'skyplot', 'communicator': {'exile': 8050, 'dominion': 8038},
     'basis': 'CommunicatorMessages 8050/8038 "Protostar puts on quite a show ... a skyplot showroom" (flag 1)'},
    {'on': 'accepted', 'role': 'store', 'tutorials': [396], 'basis': 'Tutorial 396 The In-Game Store (Lots in Store!)'},
    {'on': 'accepted', 'role': 'construct', 'tutorials': [345, 346, 347, 348, 349, 172],
     'basis': 'Tutorial 345-349/172 Innate Ability per class (the client shows the player class\'s by its prerequisite): the primal '
              'manifestations "increase your abilities"'},
    {'on': 'accepted', 'role': 'voyage', 'tutorials': [157], 'basis': 'Tutorial 157 Map (the departure choice; the minimap on Nexus)'},
    {'on': 'mine', 'communicator': {'exile': 7979, 'dominion': 8008},
     'basis': 'CommunicatorMessages 7979/8008 "Get out of the blast radius" (flag 1) when a sim-mine is set off'},
]

TUTORIAL = {
    'variant': 'npe',
    'prompts': PROMPTS,
    'label': 'guess',
    'basis': 'The order and the server\'s part (which quests it starts and completes, the teleports) are read from the '
             'Quest2 chain: quests with no Creature2 giver are started by the server, quests with no receiver are '
             'completed by it, and each "Right-click the ... Projector to continue to <zone>" objective is a teleport '
             'into that zone. See docs/research/2026-10-11-npe.md.',
    'factions': FLOW,
    'projectors': PROJECTORS,
    'manifestations': {'creature_id': 73500, 'buffs': [85708, 86888, 86889], 'source': 'derived',
                       'basis': 'TargetGroup 14425 (objective "Jump through Primal Manifestations"); Spell4 85708/86888/86889 '
                                '"Primal Power obj0/1/2 - Jump Buff", one per manifestation passed; the zone credits '
                                'passing through from movement (BezgelorWorld.Zone.PassThrough)'},
    'combat_projector': {'creature_id': 73735, 'source': 'derived',
                         'basis': 'Navigating Nexus objective 21325/21356 "Right-click the Combat Projector ... to continue to the Combat Simulation"'},
    'barrier': {'creature_id': 73610, 'source': 'guess',
                'basis': 'Creature2 73610 "Barrier" (NF capture) between the movement circles and the jump platform; '
                         'it goes when the first Navigating Nexus is done'},
    'locations': LOCATIONS,
    'destinations': DESTINATIONS,
    'faction_only': FACTION_ONLY,
}

DOC = {
    'schema': 'bezgelor.instance.v2',
    'generated_by': 'tools/research/npe/gen_npe.py (client tables via tools/research/q.py, NF world DB capture)',
    'slug': 'new-player-experience',
    'name': 'New Player Experience',
    'kind': 'tutorial',
    'world_id': 3460,
    'world_asset': 'Map/NewPlayerExperience',
    'zone_ids': [4961, 4962, 4963, 4964, 4965, 5966, 5967, 5968, 5969, 5997, 5998, 5999, 6009, 6010],
    'public_event_ids': [],
    'level': {'min': 1, 'max': 3, 'source': 'derived', 'basis': 'Quest2 conLevel 1-3 of the 18 quests'},
    'group_size': {'max': 1, 'source': 'guess',
                   'basis': 'World 3460 has flag 0x1 like the shiphand maps; one player per instance keeps every scripted '
                            'step (spawns, despawns, the construct) the player\'s own'},
    'lockout': {'period': 'none', 'source': 'guess', 'basis': 'A tutorial; nothing to save'},
    'spawn_source': 'world_spawns',
    'spawn_basis': 'The NF world database capture (Instance/Tutorial/New Player Experience.sql, 431 spawns): the Exile '
                   'side only. `spawns` below are what the map script adds: the Dominion side and the script spawns.',
    'coordinate_note': 'position = [x, y, z] with y up; yaw in degrees about +y',
    'labels': {'derived': 'client tables or NF capture', 'reference': 'public record', 'guess': 'extrapolated; see basis'},
    'entrances': [dict(LOCATIONS['start'], kind='start')],
    'spawns': SPAWNS,
    'encounters': ENCOUNTERS,
    'tutorial': TUTORIAL,
    'sources': [],
}

if __name__ == '__main__':
    with open(OUT, 'w') as f:
        json.dump(canonicalise(DOC), f, indent=1)
        f.write('\n')
    print('wrote', OUT, len(SPAWNS), 'spawns')
