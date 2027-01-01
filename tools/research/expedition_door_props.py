#!/usr/bin/env python3
"""The door props of the expeditions' maps, and the door units bound to them (issues 1575, 1251, 1240, 3747, 3748).

    python3 -I tools/research/expedition_door_props.py --index <Patch/ClientData.index> [--check]

The client draws a door prop of its own map (a PROp record of the area files, or a prop of a layout the map places)
shut until a door unit bound to it (ServerEntityCreate's ActivePropId) says open; an unbound door unit standing on
it is drawn inside the shut prop (Outpost M-13's bridge door, Fragment Zero's iris doors, Stormtalon's Lair's Stone
Walls). A map prop's ActivePropId is its id; a layout prop's is (prop << 32) | placement, the placement being the
map's PROp record that places the layout (tools/research/npe/prop_bindings.py, which this reads them with).

Without --check this lists, for each world, every door prop of the map and of its layouts and the instance spawn
bound to it, if any. --check exits 1 when a bound spawn of the instance documents does not stand within 0.05 m of
its prop, or when a binding below names a prop the map does not have.

The bindings (the generators read them: expedition_phases.py, shiphand_infestation.py, shiphand_rage_logic.py,
shiphand_gauntlet.py, shiphand_space_madness.py, shiphand_deep_space.py):

* Evil from the Ether (world 3404): the capture's ten door units stand within 1 mm of a door prop each, nine of the
  map and one of the Shade's layout (STR_ShipHand_003 .6.dgn, placed as 7024516). Map/ShiphandHungerFromtheVoid has
  three more door props that no unit stands on: the Skyrunner's airlock (7024525), the shuttle's (7024528), and the
  one between the Crew Quarters and the upper deck (7024520); they stay shut (the group is moved past them).
* Infestation (world 1232): no capture. Map/ShiphandInfestation has three door props, each on the way the event
  takes: the Blue Sparrow's door onto the X-82 (1070889, 13 m past objective 1005's anchor 33174 where reports 1746
  and 2200 were filed), the door between the medical supplies and the cargo bay (2209465, beside the Medical
  Supplies at (-64.7, -512.9, 138.8)) and the one between the medical supplies and the Medical Bay (1070904). Each
  gets Creature2 22494, the mission's own door (CreationTypeEnum 4, display 24764, the prop's model), shut until
  Scripts.InfestationDoors opens it: the airlock when the vents are closed, the cargo bay's when the hull breaches are
  sealed, the Medical Bay's at its panel (shiphand_infestation.py writes them; this table gives their places).
* Rage Logic (world 1627): no capture. Map/ShiphandRageLogic has seven door props: six on the Positron (the
  bridge's door 1351900, 2.8 m from report 1903, and the ones between the bridge and the speeder bay of objective
  781) and the Ragebot factory's on the asteroid (2617564, 10.8 m from the anchor 36417 of objective 786, the way
  into the factory). The Positron's layout adds three door props of its own, two within 0.7 m of the map's. The
  mission has no door Creature2 of its own: Infestation's 22494 stands in (the prop's model, display 24764, and no
  animation prerequisite, unlike Outpost M-13's 23591): the factory's is open from the start, those inside the ship open as a player
  comes near (Scripts.RageLogicSpeeders), the ones in the Positron's hull (RAGE_LOGIC_HULL) are shut, since a player walks out into space through them.
* The Gauntlet (world 2183): no capture. Map/ShiphandGauntlet places the Suspicious Shuttle's layout (STR_Ship_ShipHand_Shuttle_000
  .2.dgn, prop 3020032) and the arena ship's (STR_Shiphands_Custom_000 .5.dgn, prop 3020035). The shuttle has two pairs of
  PRP_Shiphand_Door_Airlock_000: the pair at x 529 stands between the room and the airlock of objective 1818
  (WorldLocation2 38909, x 523), the pair at x 521 is the airlock's outer door and stays shut. The arena ship has nineteen
  PRP_Fence_ProtostarSpaceGeneric_011, the model of the mission's own Creature2 48512 "Fence Gate - W2183 - Shiphand
  Gauntlet" (CreationTypeEnum 4); each gets that unit, open from the start. Its seven PRP_Shiphand_Door_000 lead
  behind the arenas and stay shut.
* Space Madness (world 2149): no capture, but recordings of retail (SPACE_MADNESS_DOORS says which). Nine
  PRP_Shiphand_Door_000 stand on the way from the shuttle to engineering: eight of Map/ShiphandSpaceMadness and the
  Shuttle Corridor's, of the station's layout (STR_Ship_ShipHand_Custom_005 .1.dgn, prop 5799525, turned by half a
  circle). Each gets Creature2 22494, as in Rage Logic: the mission's own row, 45811 "Shiphand Door - W2149", has the
  animation prerequisite 4106. The shuttle's own airlock pair (props 130 and 131, PRP_Shiphand_Door_Airlock_000) needs
  none: the client draws it open. The other ship doors lead nowhere the event goes and stay shut.
* Deep Space Exploration (world 2188): recordings of retail as well (DEEP_SPACE_DOORS). The map holds the Galactic
  Observer three times, right side up, on end and upside down, each with door props of its own, and the Steel Serpent.
  Nine doors stand on the way: seven of Map/ShiphandDeepSpaceDisappearance on the three ships, the engine room's of the
  upside-down ship's layout (STR_Ship_ShipHand_Custom_003 .3.dgn, prop 3032788) and Captain Rotfin's, the only door of
  the Steel Serpent (PRP_Ikthian_Door_000). Each gets the mission's own row for its model, Creature2 49125 "Shiphand
  Hull Door" or 50037 "Ikthian Barrier - Door". The Airlock Hatch of objective 2000 (Creature2 49043) is a ship door
  too: the unit players use stands on prop 3371758, between the Starlab and the airlock of the ship on end. The
  shuttles' airlock pairs (PRP_Shiphand_Door_Airlock_000) need none: the client draws them open.
"""
import argparse
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))

NEAR = 0.05

# Evil from the Ether: instance spawn id -> ActivePropId.
EFTE_BINDINGS = {
    'p4-2': 7059789,
    'p6-1': 7059788,
    'p8-1': 7059787,
    'p8-2': (11757 << 32) | 7024516,
    'p8-3': 7024518,
    'p10-1': 7024519,
    'p11-1': 7059786,
    'p15-2': 7024521,
    'p17-2': 7024522,
    'p17-3': 7024523,
}

EFTE_BASIS_MAP = (" Bound by ActivePropId to the map prop %d, PRP_Shiphand_Door_000 (a PROp record of "
                  "Map/ShiphandHungerFromtheVoid's area files, within 1 mm of the capture's position, same yaw: derived): "
                  "the client draws that prop shut over an unbound door unit (issue 1575); a map prop's ActivePropId is its id.")
EFTE_BASIS_LAYOUT = (" Bound by ActivePropId to prop 11757, PRP_Shiphand_Door_000, of the Shade's layout STR_ShipHand_003 "
                     "(.6.dgn, placed by the map as prop 7024516, dressing 6; within 1 mm of the capture's position: derived): "
                     "the client draws that prop shut over an unbound door unit (issue 1575); a layout prop's ActivePropId is "
                     "(prop << 32) | placement.")


def efte_basis(spawn_id):
    prop = EFTE_BINDINGS[spawn_id]
    return EFTE_BASIS_LAYOUT if prop >= 2 ** 32 else EFTE_BASIS_MAP % prop


# The shiphands' door props, as the map places them: (prop, position, yaw in degrees), the yaw by the layout rule
# 2 atan2(y, w) + 180 degrees of the prop's rotation. Each gets a door unit bound to it.
INFESTATION_DOORS = [
    (1070889, [0.01, -497.2, 100.75], -180.0),
    (2209465, [-72.39, -512.68, 139.18], -90.0),
    (1070904, [-34.13, -522.84, 86.57], -180.0),
]
INFESTATION_DOOR = 22494
RAGE_LOGIC_DOORS = [
    (1351900, [1129.9, 22.54, -1788.82], -90.0),
    (1350561, [1151.69, 6.24, -1788.78], -90.0),
    (1351896, [1168.19, 22.54, -1788.74], -90.0),
    (1351895, [1247.78, 12.11, -1836.85], -180.0),
    (1350551, [1247.78, 12.11, -1740.14], -180.0),
    (1350565, [1321.56, 22.25, -1889.97], -90.0),
    # The Positron's layout (STR_ShipHands_006 .1.dgn, placed as 1350125) has door props of its own, three of them
    # within 0.7 m of the map's or at the bay's far end: (prop << 32) | placement; the yaw is the layout prop's
    # through the placement's.
    ((13 << 32) | 1350125, [1247.7, 11.77, -1704.03], 0.1),
    ((14 << 32) | 1350125, [1151.53, 6.84, -1788.71], 90.6),
    ((15 << 32) | 1350125, [1321.56, 21.91, -1889.96], 90.1),
    # The factory's door lies tilted in the asteroid (rotation (0.391, -0.391, -0.589, 0.589)): the yaw is that
    # rotation's by the same rule.
    (2617564, [207.06, -756.1, -114.55], 112.9),
]
# The doors in the Positron's hull: the hatch the speeders leave by (x 1151, below the bridge), and the ones at (1247, -1704) and (1321, -1890).
RAGE_LOGIC_HULL = {1350561, 1350565, (13 << 32) | 1350125, (14 << 32) | 1350125, (15 << 32) | 1350125}
RAGE_LOGIC_DOOR_BASIS = ('The door %s, PRP_Shiphand_Door_000 (position and rotation: derived), %s (issue 1251). It is bound to '
                         'the prop by ActivePropId (%s), '
                         'since the client keeps an unbound door prop shut. Guess: the unit, Creature2 22494 "Shiphand Door - W1232 - '
                         'Shiphand Infestation - Door" (CreationTypeEnum 4, display 24764, the prop\'s model, no animation '
                         'prerequisite): the mission has no door row of its own. %s')
RAGE_LOGIC_DOOR_FACTORY = ('Shut until objective 786 succeeds: derived (Creature2 44410 "W1627 - Rage Logic - Mine Door" has this door\'s display, and its animation prerequisites '
                           '17709 and 17710 show it shut while 786 has not succeeded and open once it has), Scripts.RageLogicSpeeders')
RAGE_LOGIC_DOOR_NEAR = 'Shut until a player stands before it (a player\'s account of retail; the 15 m after a retail video, https://www.youtube.com/watch?v=FuS35KQq2RQ&t=67s), Scripts.RageLogicSpeeders'
RAGE_LOGIC_DOOR_SHUT = 'Shut: it is in the ship\'s hull, and a player walked out into space through it (a community tester in the client)'
RAGE_LOGIC_DOOR_WHERE = {
    1351900: "the Positron bridge's door",
    2617564: "the way into the Ragebot factory, 10.8 m from objective 786's anchor 36417",
}
RAGE_LOGIC_DOOR_ON_THE_SHIP = 'on the Positron, between the bridge and the speeder bay of objective 781'


def rage_logic_door_basis(prop):
    where = RAGE_LOGIC_DOOR_WHERE.get(prop, "in the Positron's hull" if prop in RAGE_LOGIC_HULL else RAGE_LOGIC_DOOR_ON_THE_SHIP)
    state = RAGE_LOGIC_DOOR_SHUT if prop in RAGE_LOGIC_HULL else RAGE_LOGIC_DOOR_FACTORY if prop == 2617564 else RAGE_LOGIC_DOOR_NEAR
    if prop >= 2 ** 32:
        return RAGE_LOGIC_DOOR_BASIS % (
            'prop %d of the Positron\'s layout STR_ShipHands_006 (.1.dgn, placed by Map/ShiphandRageLogic as prop %d)'
            % (prop >> 32, prop & 0xFFFFFFFF), where, '(prop << 32) | placement', state)
    return RAGE_LOGIC_DOOR_BASIS % ('of Map/ShiphandRageLogic\'s area files placed as prop %d' % prop, where, 'a map prop\'s own id', state)


# The Gauntlet's doors (issue 2720): props of the two layouts the map places, neither of them turned, so a unit's yaw
# is the layout prop's own.
GAUNTLET_SHUTTLE = 3020032
GAUNTLET_ARENA = 3020035
GAUNTLET_GATE = 48512
GAUNTLET_AIRLOCK_DOORS = [
    ((433 << 32) | GAUNTLET_SHUTTLE, [529.1, 0.02, -507.98], -90.0),
    ((489 << 32) | GAUNTLET_SHUTTLE, [529.13, 0.01, -507.8], 90.0),
]
GAUNTLET_GATES = [
    ((8862 << 32) | GAUNTLET_ARENA, [-1007.3, 2.67, 1118.49], 0.0),
    ((7697 << 32) | GAUNTLET_ARENA, [-1007.32, 2.67, 1081.66], 0.0),
    ((7694 << 32) | GAUNTLET_ARENA, [-1006.82, 0.0, 1046.1], -180.0),
    ((7630 << 32) | GAUNTLET_ARENA, [-1003.65, 0.48, 1007.57], 58.0),
    ((7261 << 32) | GAUNTLET_ARENA, [-1030.78, 0.0, 967.38], 90.0),
    ((7314 << 32) | GAUNTLET_ARENA, [-1035.68, 0.0, 963.69], 146.8),
    ((6961 << 32) | GAUNTLET_ARENA, [-1007.35, 0.48, 925.03], 0.0),
    ((8583 << 32) | GAUNTLET_ARENA, [-1009.95, 0.48, 838.61], -112.0),
    ((7374 << 32) | GAUNTLET_ARENA, [-1066.36, 2.61, 967.44], 90.0),
    ((7435 << 32) | GAUNTLET_ARENA, [-953.79, 0.0, 966.94], -90.0),
    ((7626 << 32) | GAUNTLET_ARENA, [-984.7, 0.0, 963.93], 155.7),
    ((8045 << 32) | GAUNTLET_ARENA, [-997.4, 1.5, 898.15], -0.2),
    ((8046 << 32) | GAUNTLET_ARENA, [-1016.98, 1.5, 898.11], 179.3),
    ((8073 << 32) | GAUNTLET_ARENA, [-962.96, 5.3, 1003.51], -91.5),
    ((8075 << 32) | GAUNTLET_ARENA, [-972.88, 5.3, 1003.55], -118.9),
    ((8217 << 32) | GAUNTLET_ARENA, [-1016.43, 1.5, 863.75], 179.3),
    ((8218 << 32) | GAUNTLET_ARENA, [-997.83, 1.5, 863.91], -0.2),
    ((9177 << 32) | GAUNTLET_ARENA, [-956.08, 6.04, 1139.15], -90.0),
    ((9179 << 32) | GAUNTLET_ARENA, [-1058.01, 6.04, 1139.73], 90.0),
]
GAUNTLET_AIRLOCK_BASIS = (
    'The door between the Suspicious Shuttle\'s room and its airlock, where objective 1818 gathers the group (WorldLocation2 38909, '
    '6 m past it): prop %d, PRP_Shiphand_Door_Airlock_000, of the shuttle\'s layout STR_Ship_ShipHand_Shuttle_000 (.2.dgn, placed by '
    'Map/ShiphandGauntlet as prop 3020032; position and rotation: derived), bound by ActivePropId ((prop << 32) | placement), since the '
    'client keeps an unbound door prop shut (issue 2720). Guess: the unit, Creature2 22494 "Shiphand Door - W1232": the mission\'s own '
    'row, 48585 "Shuttle Airlock Door", has the same display 24764 but the animation prerequisite 4106 (level < 1), which the client '
    'draws shut for every player. Open from the start: designed (when retail opened it is not in the data)')
GAUNTLET_GATE_BASIS = (
    'A gate of the arena ship: prop %d, PRP_Fence_ProtostarSpaceGeneric_011, of the layout STR_Shiphands_Custom_000 (.5.dgn, placed by '
    'Map/ShiphandGauntlet as prop 3020035; position and rotation: derived), bound by ActivePropId ((prop << 32) | placement), since the '
    'client keeps an unbound door prop shut (issue 2720). Creature2 48512 "Fence Gate - W2183 - Shiphand Gauntlet" (CreationTypeEnum 4, '
    'display 28548, the prop\'s model: derived). Open from the start: designed (which step opened which gate is not in the data)')

# Space Madness's doors (issue 3747), in the order the group meets them: (prop, position, yaw, which door, what the
# recordings show, how it opens here). "How" is `True` (open from the start) or the entry of the instance document's
# `shiphand` block (`BezgelorWorld.Scripts.Shiphand.Doors`): a `range` in metres, or the objective that opens it.
SPACE_MADNESS_STATION = 5799525
SPACE_MADNESS_DOOR = 22494
SPACE_MADNESS_RANGE = 10.0
SPACE_MADNESS_BY_ITSELF = {'range': SPACE_MADNESS_RANGE}
SPACE_MADNESS_DOORS = [
    ((135 << 32) | SPACE_MADNESS_STATION, [-35.29, 4.96, 316.61], -0.6, 'the Shuttle Corridor, before Major Lee Barmy',
     'open when first seen, before the talk with him (7ieC9Iman2M 1:36, fmjwmw9I-Pw 0:04, XEB1TLO5KuE 0:12)', True),
    (2801146, [-35.34, 5.15, 278.54], 180.0, "the airlock's outer door",
     'shut, and opens by itself for who comes near (7ieC9Iman2M 1:51, fmjwmw9I-Pw 0:10.75, XEB1TLO5KuE 0:16.75); it shuts '
     'behind the player (XEB1TLO5KuE 0:18.0)', SPACE_MADNESS_BY_ITSELF),
    (2801143, [-35.36, 5.15, 263.2], 180.0, "the airlock's inner door",
     'shut, and opens a second after the group has gathered in the airlock (objective 1602; XEB1TLO5KuE 0:18.0 and 0:19.0, '
     'fmjwmw9I-Pw 0:13.25, 7ieC9Iman2M 1:53.25); open to a player who comes back (7ieC9Iman2M 6:48.75)',
     {'open_on': {'event': 390, 'objective': 1602, 'status': 'succeeded'}}),
    (2801138, [-35.32, 5.15, 215.17], 180.0, 'Access Control to the corridor',
     'shut, and opens by itself for who comes near (7ieC9Iman2M 3:18)', SPACE_MADNESS_BY_ITSELF),
    (2801064, [-72.28, 0.15, 140.0], -90.0, 'the corridor to the Research Lab',
     'shut, and opens by itself for who comes near, before and after the deck computer, and shuts again (7ieC9Iman2M 7:33.5 and '
     '9:53.25, XEB1TLO5KuE 5:29.5, fmjwmw9I-Pw 4:33.5)', SPACE_MADNESS_BY_ITSELF),
    (2801029, [-0.55, 0.3, 79.03], 180.0, 'the Hazmat Storage Closet in the Research Lab',
     'shut until the last wave of the lab is dead (fmjwmw9I-Pw 3:46, 7ieC9Iman2M 11:49.0); here the closet\'s control panel '
     'and the suit stand inside it (WorldLocation2 37708) and are used before the waves, so a shut door would lock them in',
     True),
    (2801024, [20.97, -2.96, 150.97], -135.0, 'the Research Lab to the Livestock Containment',
     'open when seen after the suit (7ieC9Iman2M 12:12)', True),
    (2800992, [72.8, -2.94, 202.81], -135.0, 'the way into the Livestock Containment',
     'open when first seen (7ieC9Iman2M 13:18.5)', True),
    (2800572, [163.46, -2.94, 293.41], -135.0, 'the way into Engineering',
     'open when first seen (7ieC9Iman2M 15:14.5)', True),
]
SPACE_MADNESS_DOOR_BASIS = (
    'A door on the way (%s): %s, position and rotation derived, bound by ActivePropId (%s), since the client keeps an unbound door '
    'prop shut (issue 3747). %s Guess: the unit, Creature2 22494 "Shiphand Door - W1232": the mission\'s own row, 45811 '
    '"Shiphand Door - W2149", has the same display 24764 but the animation prerequisite 4106 (level < 1), which the client draws '
    'shut for every player')


def space_madness_door_basis(prop, where, seen):
    if prop >= 2 ** 32:
        what = ("prop %d of the station's layout STR_Ship_ShipHand_Custom_005 (.1.dgn, placed by Map/ShiphandSpaceMadness as prop %d)"
                % (prop >> 32, prop & 0xFFFFFFFF))
        rule = '(prop << 32) | placement'
    else:
        what, rule = "Map/ShiphandSpaceMadness's prop %d" % prop, "a map prop's own id"
    return SPACE_MADNESS_DOOR_BASIS % (where, what, rule, 'Recordings of retail: %s.' % seen)

# Deep Space Exploration's doors (issue 3748), as SPACE_MADNESS_DOORS, in the order the recordings meet them. The ranges:
# 10 m, as in Space Madness; the client's own anchor on Captain Rotfin's door; and 13 m for the upside-down airlock's
# door, whose origin hangs 8 m above the floor (10 m along the floor).
DEEP_SPACE_UPSIDE_DOWN = 3032788
DEEP_SPACE_ROTFINS_DOOR = 3717601
# The unit of a door, by its model: (Creature2, display, name, its description).
DEEP_SPACE_HULL_DOOR = (49125, 24764, 'Shiphand Hull Door', 'Shiphand Hull Door - Shiphand: Deep-Space Disappearance')
DEEP_SPACE_IKTHIAN_DOOR = (50037, 30114, 'Ikthian Barrier - Door', 'Ikthian Barrier - Door - PE447 - W2188')
DEEP_SPACE_BY_ITSELF = {'range': 10.0}
DEEP_SPACE_ROTFIN = {'range': 12.0}
DEEP_SPACE_HANGING = {'range': 13.0}
DEEP_SPACE_RANGE_BASIS = {
    10.0: 'The distance is designed: 10 m, as in Space Madness',
    12.0: 'The distance is the radius of the client\'s own anchor on the door, WorldLocation2 39522 (12 m; derived)',
    13.0: 'The distance is designed: 13 m from the prop, whose origin hangs 8 m above the floor of the upside-down ship, so 10 m '
          'along the floor, as in Space Madness',
}
DEEP_SPACE_DOORS = [
    (3371749, [1009.69, 4.86, -866.41], -180.0, 'the Galactic Observer right side up, the airlock to the Starlab',
     'shut, and opens by itself for who comes near (diqMhhqKxmM 1:16.75, 2UgIv7TrNeM 0:50)', DEEP_SPACE_BY_ITSELF),
    (3371755, [1128.14, 14.97, -863.23], -180.0, 'the Galactic Observer right side up, the corridor to the Starhelm Command Deck',
     'shut, and opens by itself for who comes near (diqMhhqKxmM 1:40.66, 2UgIv7TrNeM 1:10)', DEEP_SPACE_BY_ITSELF),
    (DEEP_SPACE_ROTFINS_DOOR, [-441.55, -88.12, -608.63], -90.0, "the Steel Serpent, the central hall to Captain Rotfin's Command Quarters",
     'shut, and opens for who comes near while the step is to infiltrate the quarters (diqMhhqKxmM 11:21.5, 2UgIv7TrNeM 12:16, '
     'jivxnj7UcLQ 18:21, p81teNkaTyc 14:10); nobody stood before it earlier, so that it would open before that step is a guess',
     DEEP_SPACE_ROTFIN),
    (3371756, [1094.89, -65.05, 1176.1], -180.0, 'the Galactic Observer on end, the Starhelm Command Deck to the corridor',
     'open when first seen, by the maintenance drone (diqMhhqKxmM 13:50, 2UgIv7TrNeM 15:16, jivxnj7UcLQ 24:52)', True),
    (3371759, [1026.97, 32.51, 1075.12], -180.0, 'the Galactic Observer on end, the Starlab to the Cryo-Cabin',
     'open when first seen, by the maintenance drone (diqMhhqKxmM 15:23, 2UgIv7TrNeM 16:40, jivxnj7UcLQ 26:07)', True),
    (3371763, [-1032.96, -5.32, 863.49], -180.0, 'the Galactic Observer upside down, the airlock to the Starlab',
     'shut, and opens by itself for who comes near (diqMhhqKxmM 16:11.25, 2UgIv7TrNeM 17:25.33)', DEEP_SPACE_HANGING),
    ((11230 << 32) | DEEP_SPACE_UPSIDE_DOWN, [-1069.81, -0.35, 1124.71], -90.0,
     'the Galactic Observer upside down, the corridor to the Engine Room',
     'open when first seen (diqMhhqKxmM 17:29, 2UgIv7TrNeM 19:05)', True),
    (3368941, [1009.67, 4.83, -1004.13], -180.0, 'the Galactic Observer righted, the Datacenter to the Cryo-Cabin',
     'shut, and opens by itself for who comes near (diqMhhqKxmM 18:56.3, 2UgIv7TrNeM 20:46)', DEEP_SPACE_BY_ITSELF),
    (3368943, [1009.67, 4.83, -963.87], -180.0, 'the Galactic Observer righted, the Cryo-Cabin to the Starlab',
     'shut, and opens by itself for who comes near (diqMhhqKxmM 18:58.6, 2UgIv7TrNeM 20:49)', DEEP_SPACE_BY_ITSELF),
]
# The Airlock Hatch of objective 2000: the door prop it stands on, its position and yaw.
DEEP_SPACE_HATCH = (3371758, [1026.97, 32.51, 1173.02], -180.0)
DEEP_SPACE_HATCH_BASIS = (
    '. The hatch is the ship door between the Starlab and the airlock, Map/ShiphandDeepSpaceDisappearance\'s prop %d, 1.2 m from the '
    'anchor (position and rotation: derived): Creature2 49043 wears that door\'s model (display 24764), and in a recording of retail the '
    'shut door itself is what the player opens (diqMhhqKxmM 15:43 to 15:47; reference). Bound by ActivePropId (a map prop\'s own id), since '
    'the client draws the unbound prop as a second, shut door before it (issue 3748)' % DEEP_SPACE_HATCH[0])


def deep_space_door(prop):
    """The unit of the door on that prop: (Creature2, display, name, description)."""
    return DEEP_SPACE_IKTHIAN_DOOR if prop == DEEP_SPACE_ROTFINS_DOOR else DEEP_SPACE_HULL_DOOR


def deep_space_door_basis(prop, where, seen):
    if prop >= 2 ** 32:
        what = ("prop %d of the ship's layout STR_Ship_ShipHand_Custom_003 (.3.dgn, placed by Map/ShiphandDeepSpaceDisappearance as prop %d)"
                % (prop >> 32, prop & 0xFFFFFFFF))
        rule = '(prop << 32) | placement'
    else:
        what, rule = "Map/ShiphandDeepSpaceDisappearance's prop %d" % prop, "a map prop's own id"
    return ('A door on the way (%s): %s, position and rotation derived, bound by ActivePropId (%s), since the client keeps an unbound '
            'door prop shut (issue 3748). Recordings of retail: %s. Creature2 %d "%s" (CreationTypeEnum 4, display %d, the '
            'prop\'s model) is the mission\'s own row (derived)'
            % (where, what, rule, seen, deep_space_door(prop)[0], deep_space_door(prop)[3], deep_space_door(prop)[1]))


WORLDS = {
    3404: ('Map/ShiphandHungerFromtheVoid', 'evil-from-the-ether'),
    1232: ('Map/ShiphandInfestation', 'infestation'),
    1627: ('Map/ShiphandRageLogic', 'rage-logic'),
    2183: ('Map/ShiphandGauntlet', 'the-gauntlet'),
    2149: ('Map/ShiphandSpaceMadness', 'space-madness'),
    2188: ('Map/ShiphandDeepSpaceDisappearance', 'deep-space-exploration'),
}


def _rot(q, v):
    x, y, z, w = q
    vx, vy, vz = v
    tx, ty, tz = 2 * (y * vz - z * vy), 2 * (z * vx - x * vz), 2 * (x * vy - y * vx)
    return (vx + w * tx + (y * tz - z * ty), vy + w * ty + (z * tx - x * tz), vz + w * tz + (x * ty - y * tx))


def _door(model):
    """A door's model (PRP_Shiphand_Door_000, PRP_Door_*, the Gauntlet's gate), not a door's light or frame."""
    m = model.lower()
    return ('door' in m and 'doorlight' not in m) or m == 'prp_fence_protostarspacegeneric_011.m3'


def door_props(index_path, map_path):
    """{ActivePropId: (position, model)} of every door prop of the map's area files and of the layouts they place."""
    sys.path.insert(0, os.path.join(ROOT, 'tools', 'archive'))
    sys.path.insert(0, os.path.join(HERE, 'npe'))
    import unpack  # noqa: E402
    import prop_bindings as pb  # noqa: E402

    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    stem = map_path.split('/')[-1].lower()
    names = {e.path.lower() for e in index.entries
             if e.path.lower().startswith('%s/%s.' % (map_path.lower(), stem)) and e.path.lower().endswith('.area')}
    area = pb.area_records(index, archive, names)
    paths = [e.path for e in index.entries if e.path.lower().endswith('.dgn')]
    out = {}
    for pid, (pos, model, dressing, _yaw, q) in area.items():
        if _door(model):
            out[pid] = (list(pos), model)
        if not model.lower().endswith('.dgn') or dressing == 0xFFFFFFFF:
            continue
        layout = [p for p in paths if p.split('/')[-1].lower() == '%s.%d.dgn' % (model[:-4].lower(), dressing)]
        for lp in layout:
            for uid, (lpos, m, _ly) in pb.read_layout(index_path, lp).items():
                if _door(m):
                    out[(uid << 32) | pid] = ([pos[i] + r for i, r in enumerate(_rot(q, lpos))], m)
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--index', required=True, help='Patch/ClientData.index of your client')
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    import json
    bad = []
    named = {3404: set(EFTE_BINDINGS.values()),
             1232: {p for p, _, _ in INFESTATION_DOORS},
             1627: {p for p, _, _ in RAGE_LOGIC_DOORS},
             2183: {p for p, _, _ in GAUNTLET_AIRLOCK_DOORS + GAUNTLET_GATES},
             2149: {d[0] for d in SPACE_MADNESS_DOORS},
             2188: {d[0] for d in DEEP_SPACE_DOORS} | {DEEP_SPACE_HATCH[0]}}
    for world, (map_path, slug) in sorted(WORLDS.items()):
        props = door_props(args.index, map_path)
        doc = json.load(open(os.path.join(ROOT, 'apps/bezgelor_data/priv/data/instances/%s.json' % slug)))
        bound = {s['active_prop_id']: s for s in doc['spawns'] if s.get('active_prop_id')}
        for pid in sorted(named[world] - set(props)):
            bad.append('%s: no door prop %d in %s' % (slug, pid, map_path))
        for pid, s in sorted(bound.items()):
            if pid not in props:
                bad.append('%s: %s is bound to %d, not a door prop of the map' % (slug, s['id'], pid))
            elif math.dist(props[pid][0], s['position']) > NEAR:
                bad.append('%s: %s stands %.3f m from its prop %d' % (slug, s['id'], math.dist(props[pid][0], s['position']), pid))
        if not args.check:
            print('== %s (world %d): %d door props' % (slug, world, len(props)))
            for pid, (pos, model) in sorted(props.items(), key=lambda kv: kv[1][0]):
                s = bound.get(pid)
                print('  %-16d %-28s %s  %s' % (pid, model, [round(v, 2) for v in pos], ('%s %s' % (s['id'], s['creature_id'])) if s else 'unbound'))
    for b in bad:
        print(b, file=sys.stderr)
    if bad:
        sys.exit(1)


if __name__ == '__main__':
    main()
