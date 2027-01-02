#!/usr/bin/env python3
"""Rage Logic (shiphand, world 1627, public events 213 and 214): Level 1.

    python3 -I tools/research/shiphand_rage_logic.py

Writes apps/bezgelor_data/priv/data/instances/rage-logic.json and the entries of events 213 and 214 in public_event_expeditions.json
(docs/research/2026-10-13-shiphands.md). The tables give two events in one world: 213 "Choose a Vehicle" on the bridge of the Positron, the
group's ship, and 214 the assault on asteroid DU-23, its Ragebot factory and Axiom's control room (the creature descriptions say `W1627`). Where the
creatures stand is the Jabbithole sightings of the normal mission (shiphand_rage_logic_spots.py); the order of the steps is a player's account of retail.
"""
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from shiphand_common import *  # noqa: F401,F403
from shiphand_common import Build, definition, write_definition, wl, off, lerp, ids, N, V, T, VET_OVERRIDE, open_world_portals
import shiphand_kits as K  # noqa: E402
import shiphand_rage_logic_spots as J  # noqa: E402
from expedition_door_props import RAGE_LOGIC_DOORS, RAGE_LOGIC_HULL, INFESTATION_DOOR, rage_logic_door_basis  # noqa: E402

VET_OVERRIDE.update({32323: 69094, 32322: 69095, 32302: 69096, 32324: 69097, 32303: 69098, 32326: 69099, 32325: 69100, 32368: 69101, 32370: 69102,
                     43273: 69103, 43276: 69104, 43284: 69105, 43827: 69106, 44232: 69107, 43879: 69179})

EV = 214
LOBBY = 213
b = Build('rage-logic', 'Rage Logic', 1627, 'Map/ShiphandRageLogic', EV,
          zones=sorted({r['worldZoneId'] for r in T['WorldLocation2'] if r['worldId'] == 1627 and r['worldZoneId']}),
          matching_maps=[75, 82, 118], level_n=28, level_v=50, entry_level=27, extra_events=[LOBBY],
          level_basis='reference: MatchingGameType 61 "Expeditions - 27+" (derived); the archived Jabbithole pages give the Ragebots levels 28 to 29 (Overseerbot 29, Rage Driller 28)',
          entrance_wl=24958, entrance_basis='NF world DB Instance/Expedition/Rage Logic.sql: map_entrance (mapId 1627, team 0, WorldLocation2 24958), on the bridge of the Positron',
          doc_basis='the PublicEventObjective rows of events 213 and 214, WorldLocation2 of world 1627, Creature2, TargetGroup and the archived Jabbithole pages')
b.sources = [
    'http://web.archive.org/web/20140803144713/http://www.jabbithole.com/public-events/shiphand-rage-logic-214 and .../shiphand-rage-logic-213 (event pages)',
    'https://web.archive.org/web/20250815110929/https://wildstaronline-archive.fandom.com/wiki/Shiphand_Missions (shiphands: 1 to 5 players, scale with the group)',
    'https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded (guide arrows added to objectives that were missing them)',
]
b.portals = open_world_portals({32244}, 'the door "Transport to the Positron" of the quest givers')

START = wl(24756)
# The speeders stand in a row of six across the bay, two of each kind (z of each; the driven ones were seen on the way to the hatch).
SPEEDERS = [(-1770, 43810), (-1780, 43809), (-1788, 32249), (-1796, 32249), (-1804, 43809), (-1813, 43810)]
HATCH = (1151, 6, -1789)
FACTORY_DOOR = wl(36417)
# Overseerbots: 99 of their 117 sightings are within 20 m of these three anchors.
OVERSEER_SITES = [49058, 49059, 49060]
# The thrusters of 784, the machines of 787, the signal relay of 1529 and the teleporter of 790 are props of the client's map: the units stand on them,
# with the prop's own place and rotation (yaw, pitch, roll in degrees). The thrusters are props of Map/ShiphandRageLogic's area files, the others of the
# factory's layout STR_JaggedRockMine_009 (.1.dgn, placed by the map as prop 1346535; ActivePropId = (prop << 32) | placement). A unit's rotation is the
# prop's times a half turn, read as yaw, then pitch, then roll (the order the captures have for WorldLocation2 rotations).
FACTORY_LAYOUT = 1346535
# (map prop, position, rotation)
THRUSTERS = [(2612890, (-79.43, -688.64, 112.43), (-89.5, 57.0, -175.0)), (2612889, (93.83, -690.79, 46.72), (-89.6, 40.6, -175.3)),
             (2612876, (-29.23, -702.06, -127.89), (-89.5, 51.7, -175.1))]
# (Creature2, WorldLocation2 at the machine, layout prop, position, yaw)
MACHINES = [(44528, 45940, 589, (-65.21, -815.17, -174.04), 85.3), (44528, 45939, 580, (-30.99, -817.74, -30.40), 85.3),
            (32422, 45936, 587, (-97.51, -815.48, -151.12), 55.2), (32422, 45938, 531, (25.13, -808.34, 117.12), 100.4),
            (32423, 45937, 539, (81.36, -818.15, 157.01), 29.5), (32423, 45935, 568, (20.45, -816.88, -31.80), 80.3)]
RELAY = (560, (90.28, -815.84, -95.86), 123.1)
TELEPORTER = (559, (94.07, -815.84, -90.41), 119.9)
# Electrified Puddles of Axiom's control room: every sighting of the normal mission. The six sightings of the factory's Fire Hazard (32376) are at its
# vents, four in the floor and two in a wall: the fire that Scripts.RageLogicVents blows out of them.
PUDDLES = [(-312, -837, -67), (-357, -831, -54), (-205, -837, -85), (-311, -834, -39), (-242, -837, -70), (-187, -837, -29)]
# The two Escape Pods of Axiom's control room: props of its layout STR_Ship_ShipHands_002, which the map places as prop 1343232.
CONTROL_ROOM = 1343232
PODS = [(6861, (-149.81, -837.44, -70.84), (123.0, 25.6, 0.0)), (6862, (-240.64, -837.27, -73.74), (-173.7, 25.6, 2.7))]
RAGEBOTS = 233
AXIOM_AT = wl(36880)
ARRIVAL = 24962
JH_BASIS = 'Jabbithole sightings of the normal mission (archived data, 2014-2017)'
SPOT_BASIS = 'a spot of the ' + JH_BASIS + ', gathered in clusters of 8 m (reference; tools/research/shiphand_rage_logic_spots.py); how many stand there is a guess'
# A spot whose height has decimals hung in the air at its sighting's and has the floor's (shiphand_rage_logic_spots.py says how it was found).
FLOOR_BASIS = '; the height is the floor\'s straight below the sighting, from the client\'s collision (derived)'
# Axiom's Log (DatacubeVolume 16, seven entries, seven sightings): (phase, place). Which place holds which entry is a guess: in the order a
# group passes them. (The sightings are whole metres; the log at -312 stands half a metre on, on its ledge: at z -74 the floor is 3.6 m under it.)
LOGS = [(1, (-100, -688, 142)), (1, (364, -731, -82)), (2, (-34, -817, -32)), (2, (-60, -815, -171)), (2, (35, -807, 132)),
        (3, (-312, -834.09, -74.5)), (3, (-201, -836, -73))]


def facing(frm, to):
    """Yaw in degrees for a unit at `frm` that looks at `to`: a unit's forward is -Z at yaw 0 (seen in the client on the speeders)."""
    return round(math.degrees(math.atan2(frm[0] - to[0], frm[2] - to[2])), 1)


def spots(phase, cid, places, towards, what):
    """One creature at each of the places picked from its sightings, facing where the group comes from."""
    for p in places:
        basis = '%s; Creature2 %d "%s" (derived); %s' % (what, cid, cname(cid), SPOT_BASIS)
        b.add(phase, cid, p, facing(p, towards), basis=basis + (FLOOR_BASIS if p[1] % 1 else ''), prov='reference')


# Phase 0: the vehicles on the Positron (event 213). Phase 1: the asteroid's surface, which comes in when event 214 starts.
for z, cid in SPEEDERS:
    p = (1251, 9, z)
    b.add(0, cid, p, facing(p, HATCH), basis='Objective 781 (event 213, at WorldLocation2 24890 r27, TargetGroup 3820) (derived); Creature2 %d "%s" ("OBJ 781 - Vehicle", derived); at its place in the row, seen there on normal and veteran, Jabbithole sightings (archived data, 2014-2017) (reference); facing the hatch, https://www.youtube.com/watch?v=FTnnJb4gIVo&t=54s (reference)' % (cid, cname(cid)), prov='reference')

# The map's doors (issue 1251): a door unit bound to each door prop (expedition_door_props.py), shut: the script opens the ones inside the ship as a player comes near and the factory's when 786 succeeds, the hull's stay shut.
for prop, pos, yaw in RAGE_LOGIC_DOORS:
    s = b.add(0, INFESTATION_DOOR, pos, yaw, basis=rage_logic_door_basis(prop), prov='derived', name='Shiphand Door', faction=219,
              entity_type=4, display=24764)
    s['active_prop_id'] = prop

# The asteroid's surface. The client's own list for 783 (its reward pane's TargetGroup 12644) is the Swarmers, Exterminators, Scanners,
# Defenders, Overseerbots and Infected Freebots: the creatures the sightings have on the surface, and none of the factory's.
# Spare speeders where the group lands (WorldLocation2 24756), each at a sighting of its kind there.
for cid, p in ((32249, (-300, -709, -20)), (43810, (-299, -710, -45)), (43809, (-289, -709, -51))):
    b.add(1, cid, p, -90.0, basis='Creature2 %d "%s" (derived); at a sighting of it by the landing place, Jabbithole sightings (archived data, 2014-2017) (reference); that it is there for a player who lost theirs is designed' % (cid, cname(cid)), prov='reference')

SURFACE = 'Objective 783 (50, Script, TargetGroup 12644) (derived)'
spots(1, 32302, J.SWARMERS, START, SURFACE)
spots(1, 32324, J.EXTERMINATORS, START, SURFACE)
spots(1, 32322, J.DEFENDERS, START, SURFACE)
spots(1, 32323, J.FREEBOTS, START, SURFACE)
for p in ((-112, -694, 10), (-109, -687, 7), (-36, -682, 46), (19, -685, 77), (92, -695, -14), (-55, -673, 16)):
    b.add(1, 43827, p, 0.0, basis='Objective 1493 (6, optional, TargetGroup 6064) (derived); Creature2 43827 "%s" (derived); at one of its sightings in the air on normal, Jabbithole sightings (archived data, 2014-2017) (reference), the start of its route (Scripts.RageLogicAsteroid; which sightings make one route is a guess)' % cname(43827), prov='reference')
for k, (prop, p, (yaw, pitch, roll)) in enumerate(THRUSTERS):
    s = b.add(1, 32365, p, yaw, basis='Objective 784 (3, TargetGroup 3770 = Creature2 32365 "Asteroid Thruster") (derived); on the map\'s own thruster, prop %d of Map/ShiphandRageLogic (the creature\'s model; position and rotation: derived), within 3 m of its one sighting there, %s (reference); bound to the prop by ActivePropId, as the captures bind units that stand on a prop; checklist entry %d (designed)' % (prop, JH_BASIS, k), prov='derived')
    s['pitch'], s['roll'] = pitch, roll
    s['active_prop_id'] = prop
    s['quest_checklist_idx'] = k

# The factory (phase 2, active:786): the tunnel behind its door, the mine above the factory (height -780) and the factory floor (-816).
FACTORY = 'Objective 789 (20, KillEventUnit) (derived)'
HACK = 'Objective 1496 (3, optional, TargetGroup 12647) (derived)'
spots(2, 43276, J.TUNNEL_SCRAPPERS + J.MINE_SCRAPPERS + J.FACTORY_SCRAPPERS, FACTORY_DOOR, FACTORY)
spots(2, 43284, J.TUNNEL_PICKERS + J.MINE_PICKERS + J.FACTORY_PICKERS, FACTORY_DOOR, FACTORY)
spots(2, 43273, J.MINE_ENFORCERS + J.FACTORY_ENFORCERS, FACTORY_DOOR, FACTORY)
spots(2, 32325, J.MINE_DRILLERS + J.FACTORY_DRILLERS, FACTORY_DOOR, HACK)
LAYOUT_PROP = 'on prop %d of the factory\'s layout STR_JaggedRockMine_009 (placed by the map as prop 1346535; position and rotation: derived)'
for k, (cid, a, prop, p, yaw) in enumerate(MACHINES):
    s = b.add(2, cid, p, yaw, basis='Objective 787 (6, TargetGroup 3774 = Creature2 44528 Rage Transmitter / 32422 Generator / 32423 Assembly Station) (derived); %s, the creature\'s model, at WorldLocation2 %d (derived); bound to it by ActivePropId; checklist entry %d (designed)' % (LAYOUT_PROP % prop, a, k), prov='derived')
    s['active_prop_id'] = (prop << 32) | FACTORY_LAYOUT
    s['quest_checklist_idx'] = k
prop, p, yaw = RELAY
s = b.add(2, 32420, p, yaw, basis='Objective 1529 (TargetGroup 6210 = Creature2 32420) at WorldLocation2 37124 (derived); %s, the creature\'s model; bound to it by ActivePropId' % (LAYOUT_PROP % prop), prov='derived')
s['active_prop_id'] = (prop << 32) | FACTORY_LAYOUT
prop, p, yaw = TELEPORTER
s = b.add(2, 32410, p, yaw, basis='Objective 790; Creature2 32410 "Teleport to Axiom" (derived); %s, PRP_Quest_Teleporter_000 beside the relay, at the unreferenced anchor 24994 (derived); bound to it by ActivePropId and shown as that model (display 27559): the creature\'s own is a floating platform, which the retail run does not show there' % (LAYOUT_PROP % prop), display=27559)
s['active_prop_id'] = (prop << 32) | FACTORY_LAYOUT

# Phase 3 (succeeded:790): the corridor to Axiom's control room, and Axiom.
CORRIDOR = 'the corridor from the arrival (WorldLocation2 24962) to Axiom\'s control room'
spots(3, 32303, J.CORRIDOR_INFECTORS, wl(ARRIVAL), CORRIDOR)
spots(3, 43273, J.CORRIDOR_ENFORCERS, wl(ARRIVAL), CORRIDOR)
b.add(3, 32326, AXIOM_AT, facing(AXIOM_AT, wl(ARRIVAL)), basis='Objective 791 (TargetGroup 6143, flags 0x2000010: completes the event) (derived); Creature2 32326 "Axiom" (Exile Warbot - Boss, difficulty 5, level 28: derived); on WorldLocation2 36880 (derived), the end of the control room where its sightings lie (100, x -214 to -179, z -65), ' + JH_BASIS + ' (reference); hostile: the row\'s faction 219 is neutral, the archived page has 233, the Ragebots\' (reference)',
      prov='reference', role='boss', encounter='axiom', faction=RAGEBOTS)
for p in PUDDLES:
    b.add(3, 32377, p, 0.0, basis='Creature2 32377 "Electrified Puddle" (derived); at one of its six sightings, %s (reference; the height is rounded to a metre); its shock is Zone.Hazards' % JH_BASIS, prov='reference')

# Phase 4 (succeeded:783): the Overseerbots, with their objective.
for a in OVERSEER_SITES:
    p = wl(a)
    b.add(4, 44232, p, facing(p, START), basis='Objective 1499 (optional) (derived); Creature2 44232 "Overseerbot" ("Optional objective", derived); on WorldLocation2 %d (derived), where most of its sightings lie, %s (reference); that it comes when 783 is done is from a player\'s account of the retail mission (reference)' % (a, JH_BASIS), prov='reference')

# The journals.
for k, (phase, p) in enumerate(LOGS):
    s = b.add(phase, 32270, p, 0.0, basis='Creature2 32270 "Axiom\'s Log" (DatacubeVolume 16, seven entries) (derived); at its sighting, %s (reference); entry %d here is a guess' % (JH_BASIS, k), prov='reference')
    s['quest_checklist_idx'] = k
b.add(3, 32300, (-265, -837, -57), 0.0, basis='Creature2 32300 "Tynes\'s Account" (DatacubeVolume 18) (derived); at its sighting, %s (reference)' % JH_BASIS, prov='reference')

# -- the events ---------------------------------------------------------------------------------------------------------------
LOBBY_DEF = definition(
    LOBBY, 'Rage Logic: the Positron (shiphand, world 1627)',
    'designed. The one objective, 781 "Choose a Vehicle", is the client table (derived); boarding one of the three Speeder units (Creature2 32249 / 43809 / 43810) counts for it. The event goes on until the group has driven through the hatch '
    '(no_complete; reference: a player\'s account of the retail mission), then Scripts.RageLogicSpeeders ends it, starts event 214 and takes the group to the asteroid (the two events and their two areas, 1250,9,-1789 and -297,-709,-35, are the tables\')',
    [[781]], {781: {'activate': [32249, 43809, 43810]}}, [], bonus=[], counts={781: 1})
LOBBY_DEF['no_complete'] = [781]
SEQ = [[783, 784], [786], [787, 789], [1529], [790], [5107], [791]]
CREDIT = {
    783: {'kill': [32302, 69096, 32324, 69097, 43827, 69106, 32322, 69095, 32323, 69094, 44232, 69107]},
    789: {'kill': [43273, 69103, 43276, 69104, 43284, 69105]},
    1493: {'kill': [43827, 69106]},
    1499: {'kill': [44232, 69107]},
    791: {'kill': [32326, 69099]},
}
PHASE_ON = [{'phase': 1, 'on': 'start'}, {'phase': 4, 'on': 'succeeded:783'}, {'phase': 2, 'on': 'active:786'}, {'phase': 3, 'on': 'succeeded:790'}]
b.definition = definition(
    EV, 'Rage Logic (shiphand, world 1627)',
    'designed. The objectives with their flags, counts, target groups and WorldLocation2 areas are the client tables (derived). The order is a player\'s account of the retail mission (reference): the Ragebots (783), the three thrusters (784) and the '
    'optional scanners (1493) from the start; the Overseerbots (1499, optional) when 783 is done; the factory\'s entrance (786, the whole group) when 783 and 784 are both done, within the client\'s blue ring there (Creature2 58819 "Gather Marker - PE214 - Cave", whose model has a radius of 21.5 m: derived; that it stands on the objective\'s WorldLocation2 is a guess); the factory (787), its defenders (789) and the optional drillers (1496) together; then the '
    'signal relay (1529), the teleporter (790), Axiom\'s control room (5107) and Axiom (791). The infected Freebots\' objective (788, the client\'s NotRequired flag 0x4) is not opened: that account does not have it, and the Freebots stood on the surface, where '
    '783 counts them. The hoverbike objective 4688 (ram 100 Ragebots) is opened on veteran alone, by Scripts.RageLogicAsteroid (reference: two retail recordings and the archived wiki page). The broadcast transmitter 4691 (a veteran boss) is not built. The drillers are hacked with the tracker\'s ability Spell4 43616 (derived: "W1627 Rage Driller Spell - Hack", its cast group 5923 is the Drillers); its creatures are empty here because the script counts each Driller once (Scripts.RageLogicAsteroid), which also gives the three Overseerbots a minute from the first kill (guess). The gold medal needs the scanners, the hacked drillers, the Overseerbots and the 25 minute timer 4704',
    SEQ, CREDIT, PHASE_ON, bonus=[1493, 4704], hold=[],
    enter=[], counts={783: 50, 789: 20, 1493: 6, 1496: 3, 1499: 3, 5107: 1, 790: 1},
    # Axiom (791) comes in with the teleporter (790), and his step opens only at a marker of 5 m in his control room (5107): killed
    # with nobody at it yet, he counts when it is reached. He does not come back.
    extra={'radii': {'786': 21.5}, 'locations': {'790': 24994}, 'alongside': {'787': [1496]},
           'abilities': {'1496': {'spell4_id': 43616, 'creatures': []}}, 'early_kills': [791]})

# -- the encounters -------------------------------------------------------------------------------------------------------------
# Smash N' Trash is not on the archived page of Axiom; its row names him.
SMASH = 43502
b.encounters = [
    K.boss('axiom', 'Axiom', 791, ids(32326), 'axiom-96', None, level=28, scale=1.0, add=[("Smash N' Trash", SMASH)],
           notes='The Exile Warbot that took over the Positron\'s sister ship; his adds are Trash Crawlers (Creature2 43879), which come with the debris of his Smash N\' Trash (Scripts.RageLogicAxiom).'),
]
for a in b.encounters[0]['script']['encounter']['abilities']:
    if a['spell4_id'] == SMASH:
        a['target'] = 'self'
        a['actions'] = [{'signal': 'map', 'name': 'smash_n_trash'}]
        a['basis'] = ('Spell4 43502 "Smash N\' Trash" ("Exile Warbot (Axiom Only W1627)"): cast 1.5 s, an 8 m circle round him, a knockdown of 2 s (derived); the signal brings the falling '
                      'debris and the Trash Crawlers (Scripts.RageLogicAxiom); the order and the timing are ours (guess)')
TRASH = [(32302, 'ragebot-swarmer-96'), (43273, 'ragebot-enforcer-96'), (43276, 'rage-scrapper-96'), (43284, 'rage-picker-96'), (32324, 'ragebot-exterminator-96'),
         (32325, 'ragebot-driller-96'), (43827, 'ragebot-scanner-94'), (44232, 'overseerbot-94'), (32323, 'infected-freebot-96'), (32322, 'rage-defender-96')]
b.trash = [K.trash('t_%d' % cid, cname(cid), ids(cid), slug, level=28) for cid, slug in TRASH if slug in K.J.ABIL]

b.notes = [
    'Rage Logic is a shiphand (renamed expedition by the 2015 Reloaded patch). Matching maps 75 (normal), 82 (veteran), 118 (Prime); entered through the group finder, the Transport to the Positron door of the quest givers, or !instance enter 1627.',
    'The mission has two public events in one world: 213 on the Positron (choose a vehicle), 214 on asteroid DU-23. The map script starts 213 on load; Scripts.RageLogicSpeeders has the group ride the chosen speeders through the hatch, starts 214 and lands the group on the asteroid.',
    'Not built: the broadcast transmitter (4691, a veteran boss).',
]

b.extra['shiphand'] = {
    'start_event': LOBBY,
    # (Scripts.RageLogicSpeeders makes this move; it stands here for whoever is left behind on the Positron: Scripts.Shiphand)
    'events': {str(LOBBY): {'on_success': {'teleport': 24756}}},
    'teleports': {'3': ARRIVAL},
    'exit': [{'creature': 44977, 'entity_type': 10, 'at': list(p), 'yaw': yaw, 'pitch': pitch, 'roll': roll, 'active_prop_id': (prop << 32) | CONTROL_ROOM,
              'provenance': 'derived',
              'basis': 'Creature2 44977 "Escape Pod" ("W1627 - Shiphand: Rage Logic"), whose activate spell 35940 is "W1627 - Zone Home"; on prop %d of the control room\'s layout STR_Ship_ShipHands_002, its model (derived), 1 m from its sighting (Jabbithole, reference). Its animation prerequisite 18002 names event 214, so it is of use when the event is over' % prop}
             for prop, p, (yaw, pitch, roll) in PODS],
    'objective_activates': [{'on': {'event': EV, 'objective': 783, 'status': 'succeeded'}, 'activate': [{'event': EV, 'objective': 1499}]}],
    'provenance': 'guess',
    'basis': ('The mission has two events in one world (213 on the Positron, 214 on the asteroid) and no source says how the retail mission moved from one to the other: the map script starts 213 on load, and when a rider is through the hatch Scripts.RageLogicSpeeders ends it, starts 214 and takes the group to '
              'WorldLocation2 24756 (event 214\'s own location, derived). The teleporter of the factory (Creature2 32410 "Teleport to Axiom", Spell4 35942 "W1627 - Enter Boss Room") takes the group to that spell\'s own WorldLocation2, 24962, the far end of the corridor to Axiom\'s control room (derived), when objective 790 succeeds (phase 3). The Overseerbots\' objective 1499 opens when 783 is done (reference: a player\'s account of the retail mission)'),
}


if __name__ == '__main__':
    write_definition(LOBBY_DEF)
    b.write()
