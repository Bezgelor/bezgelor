#!/usr/bin/env python3
"""Deep Space Exploration (shiphand, world 2188, public event 447): Level 1.

    python3 -I tools/research/shiphand_deep_space.py

Writes apps/bezgelor_data/priv/data/instances/deep-space-exploration.json and the event's entry in public_event_expeditions.json
(docs/research/2026-10-13-shiphands.md). The tables give the event's 28 objectives, 102 anchors in four places (the Galactic Observer right side up, the
same ship standing on end, the same ship upside down, and the Ikthian ship Steel Serpent) and the creatures (`PE447`, `W2188`, `Shiphand: Abduction`);
the archived Jabbithole pages give levels, health and abilities. The order of the steps, the teleports between the four places and where the packs
stood are ours; the three versions of the ship are read from the creature descriptions ("Vertical Ship", "Upsidedown Ship", "Right Side Up").
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from shiphand_common import *  # noqa: F401,F403
from shiphand_common import Build, definition, wl, facing, ring, off, lerp, ids, N, V, T, VET_OVERRIDE, open_world_portals, cname
import shiphand_kits as K  # noqa: E402
from expedition_door_props import (DEEP_SPACE_DOORS, DEEP_SPACE_HATCH, DEEP_SPACE_HATCH_BASIS, DEEP_SPACE_RANGE_BASIS,  # noqa: E402
                                   deep_space_door, deep_space_door_basis)

VET_OVERRIDE.update({48703: 69267, 48704: 69299, 48740: 69268, 48708: 69269, 48762: 69270, 48706: 69271, 48705: 69272, 48742: 69279, 48702: 69292,
                     49407: 69296, 48738: 69298, 49404: 0, 49406: 0, 49408: 0, 48713: 0, 48714: 0, 49389: 0, 49594: 0, 50024: 0})

EV = 447
b = Build('deep-space-exploration', 'Deep Space Exploration', 2188, 'Map/ShiphandDeepSpaceDisappearance', EV,
          zones=sorted({r['worldZoneId'] for r in T['WorldLocation2'] if r['worldId'] == 2188 and r['worldZoneId']}),
          matching_maps=[77, 84, 120], level_n=34, level_v=50, entry_level=33,
          level_basis='reference: MatchingGameType 63 "Expeditions - 33+" (derived); the archived Jabbithole pages give the Steelfin 34, Captain Rotfin and Riptide the Stone Serpent 35, and the veteran rows are level 50',
          entrance_wl=38906, entrance_basis='NF world DB Instance/Expedition/Deep Space Exploration.sql: map_entrance (mapId 2188, team 0, WorldLocation2 38906), on the shuttle of the Galactic Observer',
          doc_basis='the 28 PublicEventObjective rows of event 447, WorldLocation2 of world 2188, Creature2, TargetGroup and the archived Jabbithole pages')
b.sources = [
    'http://web.archive.org/web/20140707073833/http://www.jabbithole.com/public-events/deep-space-disappearance-447 (event page: objectives and NPCs)',
    'https://web.archive.org/web/20250815110929/https://wildstaronline-archive.fandom.com/wiki/Shiphand_Missions (shiphands: 1 to 5 players, scale with the group)',
    'https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded (the Cryo-Tranquilizer recharges faster; the quest level of the normal version fixed)',
]
b.portals = open_world_portals({48856, 48857}, 'the "Expedition Shuttle" the only step of the quest "Expedition: Into Deep Space" sends the player to '
                                               '(8874 for the Exiles, 8875 for the Dominion: EnterZone 2624, the Galactic Observer of world 2188), on the '
                                               'step\'s marker (WorldLocation2 39093, 39092)')
for e in b.portals:  # both stand on one continent: each names its faction, whose way back it is
    e['faction'] = {48856: 167, 48857: 166}[e['creature_id']]

# -- places --------------------------------------------------------------------------------------------------------------
TYRANIA = wl(39116)
STARLAB_C = wl(39183)         # the ship on end: Starlab (r100)
SERPENT_ARRIVAL = 39172
SECURITY = wl(39335)
CELLS = wl(39171)
HALL = wl(39567)              # the central hall of the Steel Serpent (r128)
ROTFIN = wl(39584)
DISSECTION = wl(39173)
CORTEX = wl(39174)
HATCH = wl(39175)
TURBINE = wl(39198)
ENGINE_B = wl(39170)
RIPTIDE_AT = wl(39664)
RESTABILIZER = wl(39763)
DATACENTER = wl(39859)
CREW_A = wl(39375)
ARRIVAL_B = 39178
ARRIVAL_A = 39512


def pack(phase, center, kinds, radius, basis, prov='guess', start=0.0):
    c = wl(center) if isinstance(center, int) else center
    for cid, p in zip(kinds, ring(c, radius, len(kinds), start)):
        b.add(phase, cid, p, facing(p, c), basis=basis, prov=prov)


# Phase 0 (the right-side-up ship): Captain Tyrania and the flight crew on the Starhelm Command Deck.
b.add(0, 48900, TYRANIA, 0.0, basis='Objective 1844 "Talk to Captain Tyrania in the Galactic Observer\'s Starhelm Command Deck" (TargetGroup 6873 = Creature2 48900) at WorldLocation2 39116 (derived)', prov='derived')
for k, p in enumerate(ring(wl(39025), 5.0, 2, 90.0)):
    b.add(0, 48929, p, 0.0, basis='Creature2 48929 "Flight Technician" (W2188 PE447 "Flight Crew") on the Starhelm Command Deck: flavour, a guess')
# The two science officers at the arrival, one per faction: the hand-in of "Expedition: Into Deep Space" (8874 Exile, 8875 Dominion).
for cid, name, row, way_in, inside in [(50371, 'Flight Recruiter Adra', 'Officer Adra', 8874, 10130),
                                       (50372, 'Flight Recruiter Reginald', 'Cartographer Reginald', 8875, 10131)]:
    b.add(0, cid, wl(38906), 89.9, basis='Creature2 %d "W2188 - CoGS %s - Flavor/Ambient Spawn", the only receiver of Quest2 %d ("Speak to %s on the Galactic Observer") and giver and receiver of %d, at their receiver location WorldLocation2 38906 (derived)' % (cid, row, way_in, name, inside), prov='derived')
# The doors of the way, each on its prop of the map, on all three ships and the Steel Serpent (expedition_door_props.py; issue 3748).
for prop, pos, yaw, where, seen, how in DEEP_SPACE_DOORS:
    row, display, name, _description = deep_space_door(prop)
    s = b.add(0, row, pos, yaw, basis=deep_space_door_basis(prop, where, seen), prov='derived', name=name, faction=219, entity_type=4,
              display=display)
    s['active_prop_id'] = prop
    if how is True:
        s['open'] = True

# Phase 1 (succeeded:1844): the ship stands on end; its life support fails.
ls = [48994, 49799] * 4
pack(1, STARLAB_C, ls, 40.0, 'Objective 1851 "Restore Life Support System" (8, TargetGroup 6903 = Creature2 48994 / 49799, at WorldLocation2 39183 r100) (derived); eight on a circle of 40 m round the anchor is a guess')
hatch = b.add(1, 49043, DEEP_SPACE_HATCH[1], DEEP_SPACE_HATCH[2], basis='Objective 2000 "Access the Airlock Hatch aboard the Galactic Observer" (TargetGroup 7039 = Creature2 49043) at WorldLocation2 39649 (derived)' + DEEP_SPACE_HATCH_BASIS, prov='derived')
hatch['active_prop_id'] = DEEP_SPACE_HATCH[0]
b.add(1, 49289, wl(39294), 0.0, basis='Objective 1966 "Access Maintenance Drone Controls to remotely control a Maintenance Drone" (optional, WorldLocation2 39294) (derived); Creature2 49289 "Maintenance Drone Controls": flavour, not credited (guess)')
pack(1, wl(39183), [50024, 50024, 48750, 48750], 25.0, 'Creature2 48750 "Nomadic Parasite" (faction 356, level 34) / 50024 "Terramaw" (W2188 "Terramaw Space Foot"): the vermin that came aboard with the cargo; a pack in the Starlab is a guess', prov='guess')

# Phase 2 (succeeded:2000): aboard the Steel Serpent; the lasers (objective 1965).
b.add(2, 49427, SECURITY, 0.0, basis='Objective 1965 "Access the Security Interface to stop the lasers" (TargetGroup 6954 = Creature2 49427) at WorldLocation2 39335 (derived)', prov='derived')
pack(2, SECURITY, [48738, 48702, 48702, 48705, 48705, 48708], 12.0, 'Creature2 48738 Steelfin Xenonaut / 48702 Abductor / 48705 Constrainer / 48708 Experimenter (faction 340 and 218, level 34: derived), the Steelfin who guard the Steel Serpent; a pack round the security interface is a guess')
for k, p in enumerate(ring(TURBINE, 30.0, 6, 10.0)):
    b.add(2, [49073, 49074, 49075, 49076, 49073, 49074][k], p, 0.0, basis='Objective 1848 "Collect Engineer Clamp\'s parts" (6, optional, TargetGroup 6916 = Creature2 49073 Arm / 49074 Leg / 49075 Head / 49076 Torso, at WorldLocation2 39198 r132) (derived); six round the Turbine Stabilizer Room is a guess')
b.add(2, 50684, wl(40214), 0.0, basis='Objective 2156 "Assemble Engineer Clamp" (optional, TargetGroup 7311 = Creature2 50684 "Ikthian Workbench") at WorldLocation2 40214 (derived)', prov='derived')
for k, p in enumerate(ring(wl(39989), 25.0, 4, 45.0)):
    b.add(2, 50302, p, 0.0, basis='Objective 2112 "Clog the Steel Serpent\'s Engines in the Turbine Stabilizer Room" (4, optional, TargetGroup 7174 = Creature2 50302 "Turbine Engine", at WorldLocation2 39989 r60) (derived); four round the anchor is a guess')

# Phase 3 (active:1845): the specimen cells.
for k, (cid, p) in enumerate(zip([48991, 49800, 49801, 49802], ring(CELLS, 14.0, 4))):
    b.add(3, cid, p, facing(p, CELLS), basis='Objective 1845 "Disable specimen Containment Cells in the Steel Serpent\'s Specimen Observation Chamber" (4, TargetGroup 6902 = Creature2 48991 / 49800 / 49801 / 49802 "Containment Cell Terminal") at WorldLocation2 39171 r25 (derived); four round the chamber is a guess')
pack(3, CELLS, [48708, 49389, 48708, 49389], 20.0, 'Creature2 48708 Steelfin Experimenter / 49389 Steelfin Electrotech (faction 340): the cells\' keepers; four in the chamber is a guess')

# Phase 4 (active:1846): the Steelfin forces in the central hall.
FORCES = [48713, 48714, 48738, 48702, 48706, 48740, 48742, 48762, 48705]
for k in range(6):
    center = ring(HALL, 70.0, 6, 30.0)[k]
    kinds = [FORCES[(k + j) % len(FORCES)] for j in range(4)]
    pack(4, center, kinds, 4.0, 'Objective 1846 "Kill Steelfin forces aboard the Steel Serpent" (20, at WorldLocation2 39567 r128) (derived); the Steelfin (Creature2 48702 Abductor, 48705 Constrainer, 48706 Enervator, 48713 Exoraider, 48714 Trespasser, 48738 Xenonaut, 48740 Hydroprober, 48742 Crushclaw, 48762 Bonestripper: faction 340, level 34: derived); six packs of four round the hall is a guess')
b.add(4, 49406, off(HALL, 0.0, 30.0), facing(off(HALL, 0.0, 30.0), HALL), basis='Creature2 49406 "Biolancer Goliath" (Steelfin Triton Guard, difficulty 5, level 34 to 50: derived); no objective names it: a mini boss of the hall is a guess', prov='guess', role='miniboss', encounter='biolancer_goliath')

# Phase 5 (active:1999): Captain Rotfin's quarters.
b.add(5, 48703, ROTFIN, facing(ROTFIN, off(ROTFIN, -20.0, 0.0)), basis='Objective 1998 "Kill Captain Rotfin aboard the Steel Serpent" (Creature2 48703, difficulty 5, level 35: derived) in Rotfin\'s Command Quarters (WorldLocation2 39584 r10) (derived)', prov='derived', role='boss', encounter='rotfin')
pack(5, ROTFIN, [49407, 49407], 9.0, 'Creature2 49407 "Steelfin Typhoon" (Ikthian Warbot, difficulty 5, level 34): Rotfin\'s guards; a pair is a guess')

# Phase 6 (active:1847): the abducted crew in the Research and Dissection rooms.
pack(6, DISSECTION, [49172, 50352, 49384, 50353, 49172, 50354, 50355, 49015, 49317], 28.0, 'Objective 1847 "Rescue the crew of the Galactic Observer" (8, TargetGroup 6908 = Creature2 48997 Engineer Clamp, 49015 Captain Tyrania, the Ikthian probing panels / grabbers / incubators that hold the others) at WorldLocation2 39173 r90 (derived); nine round the Research and Dissection rooms is a guess. Clamp has nothing to use, so First Officer Mello\'s Grabber (49172) stands there a second time: one person is rescued twice (guess)', prov='guess')
pack(6, DISSECTION, [48705, 48706, 48705, 48706, 48762, 48742], 45.0, 'Creature2 48705 Constrainer / 48706 Enervator / 48742 Crushclaw / 48762 Bonestripper (faction 340): the guards of the Research and Dissection rooms; six is a guess', start=20.0)

# Phase 7 (active:1849): the cortex, the escape hatch, Irontide.
b.add(7, 48996, CORTEX, 0.0, basis='Objective 1849 "Sabotage the Steel Serpent Mainframe Cortex" (TargetGroup 6905 = Creature2 48996) at WorldLocation2 39174 (derived)', prov='derived')
b.add(7, 48995, HATCH, 0.0, basis='Objective 1850 "Get to the Escape Hatch aboard the Steel Serpent" (a trigger volume at WorldLocation2 39175 r20; Creature2 48995 "Escape Hatch") (derived)', prov='derived')
b.add(7, 49594, off(CORTEX, 12.0, 0.0), facing(off(CORTEX, 12.0, 0.0), CORTEX), basis='Creature2 49594 "Cortex Controller" (Steelfin first officer, difficulty 5, level 34 to 35): the cortex\'s guard; a guess', role='miniboss')
b.add(7, 49404, wl(39673), 0.0, basis='Objective 1988 "Kill Irontide the Venom Snake aboard the Steel Serpent" (optional; Creature2 49404, difficulty 5, level 35: derived) near Rotfin\'s quarters (anchor 39673, r15) is a guess', prov='guess', role='miniboss', encounter='irontide')

# Phase 8 (succeeded:1850): the upside-down ship's engine room and the engine valves; the datacentre's Terramaws.
pack(8, ENGINE_B, [48992] * 5, 32.0, 'Objective 1853 "Activate the Engine Valves" (5, TargetGroup 6901 = Creature2 48992 "Engine Valve", at WorldLocation2 39170 r64) (derived); five on a circle of 32 m round the Engine Room is a guess')
pack(8, ENGINE_B, [48738, 48713, 48714, 48702], 18.0, 'Creature2 48738 Xenonaut / 48713 Exoraider / 48714 Trespasser / 48702 Abductor (faction 340): the boarding party in the Engine Room; four is a guess')
for k, p in enumerate(ring(DATACENTER, 80.0, 8)):
    b.add(8, 50024, p, facing(p, DATACENTER), basis='Objective 2108 "Freeze Terramaws causing damage to the Galactic Observer" (8, optional, TargetGroup 7125 = Creature2 50024 / 50172 "Terramaw", at WorldLocation2 39859 r154) (derived); eight on a circle of 80 m is a guess')

# Phase 9 (active:1852): Riptide the Stone Serpent.
b.add(9, 48704, RIPTIDE_AT, facing(RIPTIDE_AT, ENGINE_B), basis='Objective 1852 "Kill Riptide the Stone Serpent in the Galactic Observer\'s Engine Room" (Creature2 48704 "Shiphand End Boss", difficulty 5, level 35 to 50: derived) at WorldLocation2 39664 (r15) (derived)', prov='derived', role='boss', encounter='riptide')

# Phase 10 (active:2100): the gyroscopic restabilizer.
b.add(10, 50041, RESTABILIZER, 0.0, basis='Objective 2100 "Use the Gyroscopic Re-Stabilizer in the Engine Room" (TargetGroup 7103 = Creature2 50041) at WorldLocation2 39763 (derived)', prov='derived')

# Phase 11 (succeeded:2118): the ship is right side up again; the crew wait at the Starlab.
pack(11, CREW_A, [49474, 49475, 49476, 49477, 49479, 49480], 25.0, 'Objective 1968 "Talk to the Crew aboard the Galactic Observer" (6, TargetGroup 6966 = Creature2 49474 Engineer Clamp / 49475 Neshwari / 49476 Malini / 49477 Nodo / 49479 Onaka / 49480 Cottonstone, at WorldLocation2 39375 r128) (derived); objective 2435 "Gather at the Galactic Observer\'s Starlab" (WorldLocation2 43358, completes the event: flag 0x10) follows; six on a circle of 25 m is a guess')

# -- the event ------------------------------------------------------------------------------------------------------------------
SEQ = [[1843], [1844], [1851], [2000], [1965], [1845], [1846], [1999], [1998], [1847], [1849], [1850], [1853], [1852], [2100], [2118], [1968], [2435]]
CREDIT = {
    1846: {'kill': [48702, 48705, 48706, 48708, 48713, 48714, 48738, 48740, 48742, 48762, 49389, 49406, 69268, 69269, 69270, 69271, 69272, 69279, 69292, 69298]},
    1998: {'kill': [48703, 69267]},
    1988: {'kill': [49404]},
    1852: {'kill': [48704, 69299]},
    1851: {'activate': [48994, 49799]},
}
PHASE_ON = [{'phase': 1, 'on': 'succeeded:1844'}, {'phase': 2, 'on': 'succeeded:2000'}, {'phase': 3, 'on': 'active:1845'}, {'phase': 4, 'on': 'active:1846'},
            {'phase': 5, 'on': 'active:1999'}, {'phase': 6, 'on': 'active:1847'}, {'phase': 7, 'on': 'active:1849'}, {'phase': 8, 'on': 'succeeded:1850'},
            {'phase': 9, 'on': 'active:1852'}, {'phase': 10, 'on': 'active:2100'}, {'phase': 11, 'on': 'succeeded:2118'}]
b.definition = definition(
    EV, 'Deep Space Exploration (shiphand, world 2188)',
    'designed. The 28 objectives with their texts, flags, counts, target groups and WorldLocation2 areas are the client tables (derived); the order follows the story the creature descriptions tell (the ship is abducted by the Steelfin\'s Steel Serpent, shown in three '
    'positions: right side up, on end, upside down; the crew is rescued from the Steel Serpent, the ship is righted and the crew thanked at the Starlab) and the quest directions 641-655 (guess); the teleports between the four places are ours. The creature that completes each objective is '
    'read from the target groups (derived) or named in credit (guess). the maintenance drone 1966 and the Ikthian guns 4687 are not built; the gold medal needs Clamp\'s parts and his assembly, the clogged engines, the frozen Terramaws, Irontide and the 50 minute timer 4706',
    SEQ, CREDIT, PHASE_ON, bonus=[1848, 2156, 2112, 2108, 1988, 4706], hold=[],
    enter=[1999], counts={1999: 1, 1998: 1, 1852: 1, 1846: 20, 1988: 1, 1851: 8, 2108: 8},
    # Captain Rotfin (1998) comes in when "enter his quarters" (1999) opens, in the middle of the 10 m circle that does it: shot from
    # outside it with nobody inside, he is dead before his step opens. He does not come back.
    extra={'early_kills': [1998]})

# -- the encounters -------------------------------------------------------------------------------------------------------------
b.encounters = [
    K.boss('rotfin', 'Captain Rotfin', 1998, ids(48703), 'captain-rotfin-144', 'captain-rotfin-144-veteran', level=35, notes='The Steelfin captain of the Steel Serpent.'),
    K.boss('riptide', 'Riptide the Stone Serpent', 1852, ids(48704), 'riptide-the-stone-serpent-143', 'riptide-the-stone-serpent-143-veteran', level=35, notes='The shiphand\'s end boss, in the upside-down ship\'s engine room.'),
    K.boss('irontide', 'Irontide the Venom Snake', 1988, ids(49404), 'irontide-the-venom-snake-144', 'irontide-the-venom-snake-144-veteran', level=35, role='miniboss', notes='The optional Steel Serpent guard boss (objective 1988).'),
    K.boss('biolancer_goliath', 'Biolancer Goliath', None, ids(49406), 'biolancer-goliath-144', 'biolancer-goliath-144-veteran', level=34, role='miniboss', notes='A Triton Guard of the central hall; in no objective.'),
]
TRASH = [(48702, 'steelfin-abductor-144'), (48705, 'steelfin-constrainer-144'), (48706, 'steelfin-enervator-144'), (48708, 'steelfin-experimenter-144'),
         (48738, 'steelfin-xenonaut-144'), (48740, 'steelfin-hydroprober-144'), (48742, 'steelfin-crushclaw-144'), (48762, 'steelfin-bonestripper-144'),
         (49389, 'steelfin-electrotech-144'), (49407, 'steelfin-typhoon-144')]
b.trash = [K.trash('t_%d' % cid, cname(cid), ids(cid), slug, level=34) for cid, slug in TRASH if slug in K.J.ABIL]

b.notes = [
    'Deep Space Exploration is a shiphand (the Jabbithole event is called "Deep Space Disappearance"; renamed expedition by the 2015 Reloaded patch). Matching maps 77 (normal), 84 (veteran), 120 (Prime); entered through the group finder, the faction\'s Expedition Shuttle in Wilderrun (Creature2 48856, 48857) or !instance enter 2188.',
    'The map holds the Galactic Observer three times (right side up near x 1000 z -900, standing on end near x 1030 z 1150, upside down near x -1030 z 1000) and the Steel Serpent (x -250 to -760, z -1000 to -380). The retail ship transitions are spells (Spell4 48079 "Knocked Down - Upside down Ship Transition", 48289, 48688, 48488 "Knocked Forward"); here the group is teleported between the places (designed).',
    'Not built: the ship transitions as effects, the ice, goo and steam vents, the laser fences (Spell4 48489, 48490, 47249), the prison cages and CSI breakouts, the abduction scenes (Spell4 47117), the maintenance drone (1966) and Ikthian guns (4687), the stasis (Spell4 47110), the cinematics.',
]

b.extra['shiphand'] = {
    'teleports': {'1': 39183, '2': 39172, '8': 39178, '11': 39512},
    'doors': [{'prop': prop, **how, 'provenance': 'reference',
               'basis': 'Recordings of retail, %s: %s. %s' % (where, seen, DEEP_SPACE_RANGE_BASIS[how['range']])}
              for prop, _pos, _yaw, where, seen, how in DEEP_SPACE_DOORS if how is not True],
    'provenance': 'guess',
    'basis': ('The map holds the Galactic Observer three times and the Steel Serpent (derived: WorldLocation2 zones 2635-2639 right side up, 2645-2649 on end, 2650-2656 upside down, 2703-2710 the Steel Serpent) and the retail transitions are spells (Spell4 48079 "Knocked Down - Upside down Ship Transition", 48289, 48688, 48488); '
              'the group is taken to the first anchor of the next place when its step begins: the Starlab of the ship on end (39183, phase 1), the top of the Specimen Observation Chamber (39172, phase 2), the upside-down ship\'s airlock (39178, phase 8) and the Starlab right side up (39512, phase 11)'),
}


if __name__ == '__main__':
    b.write()
