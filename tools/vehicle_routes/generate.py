#!/usr/bin/env python3
"""The routes the quest vehicles fly (`apps/bezgelor_data/priv/data/vehicle_routes.json`, bez-2m8).

Every vehicle a 1-15 quest asks the player to ride is an EntityType 9 Taxi (Creature2
CreationTypeEnum 9) whose rider can't get out (the client never sends ClientVehicleDisembark from
a Taxi). Retail flew them somewhere: "Jump into the Stinger ... and travel to Tempest Refuge"
(4767), "Ride the Hoverbike to your destination" (6997, 7055), "Travel with the Greenbough Guardian
to Woodhaven" (6805), the city tours (9898-9900, 9903, 9904). No client table names a route for a
vehicle (no Creature2 field, Spline2 column, Spell4 effect or QuestDirection points at one), but the
client's Spline2 table holds splines no taxi route and no captured creature uses, and some of them
start at a quest vehicle and end where its quest goes next.

The vehicles: a creature with a spawn (`creature_spawns.json`, `designed_spawns.json`,
`designed_scenery.json`) that is a Taxi with a passenger seat (its UnitVehicle's numberPassengers)
and that a quest objective names (the objective's `data`, or `$(creature=ID)` in its text). Its
quest is that objective's quest. A Taxi no objective names whose Creature2 questAnimStateId names a
quest belongs to that quest's objective at questAnimObjectiveIndex: the Caravan Kurg of "On to
Sylvan Glade" (7006), 34531, questAnimStateId 7006, index 0, the step its "Embark on the Kurg"
spell (Spell4 56766, QuestAdvanceObjective 7006 index 0) advances too. Such a Taxi with no spawn, whose step is a
TalkTo, is what the talked-to unit gives: it takes that unit's spawn, the record names the unit (`boarded_from`) and
the question it asks (`asked_by`), the Spell4 with a ClientSideInteraction window (castMethod 5) that advances the
step; both of one level. 34531 (9) is the only one: the Kurg Caravan Dealer 35625 (9) asks 56766. Two copies of it in
Wilderrun, 50196 and 50197 (38, "Settler Taxi Imp"), kept its questAnimStateId.

A Taxi of MARKED_FOR_STEP belongs to the objective whose reward pane (`targetGroupIdRewardPane`, the units the
client marks for the step) holds it: the Infiltration Chopper 20221 of "High Level Infiltration" (5108), whose step
7319 says "the infiltration chopper" with no link and no `data`. (47728 is marked so too, for 11579; no recording of
that ride has been compared, so it gets no route.)

A ride that is no quest's: a Taxi with one twin (next paragraph) that no objective names, but whose activate spell asks
a yes/no question (castMethod 5, ClientSideInteraction type 4) that names a WorldZone. Its record has no quest: using the
twin, which is the yes, is the ride for whoever can use it. It goes where the question says: a spline that ends within
END_RANGE, sideways, of a unit standing in that WorldZone (`area_id` of the captured spawns). 54751 "Thermock Hoverbike
Taxi" (the three Thermock Hoverbikes 20136 at Thermock Hold ask 61176, to the Gas 'n' Guzzle) and 60248 "Exile
Hoverbike" (60247 outside Woodhaven asks 70672, to Grimveil Enclave) are the two. They ride as the recording of a
vehicle with their model shows (AS_KRAGS).

A Taxi with a passenger seat that has no spawn and no activate spell is a vehicle the quest's script
seats its rider in: it is boarded from its twin, a unit with a spawn and an activate spell that has the
same name, Creature2ModelInfo, Creature2DisplayGroup and level and that a quest objective names (itself,
or as a member of its TargetGroup), one to one. Where several units match, the twin is the one whose
internal description is the Taxi's without the word that says a script spawns it: the seven Protostar
Trams of "Housing of the Future" (9159, 9160), 56215 "Housing Taxi Spawned - Thayd - HOTF - Galeras
Entrance" from 54143 "Housing Taxi - Thayd - HOTF - Galeras Entrance", all seven of level 20. It takes the
twin's spawn and objective, and the record names the twin (`boarded_from`): using the twin flies the
route (BezgelorWorld.VehicleRoutes). Lukov's Speeder of "The Reaper's Harvest" (6901): the player uses
32821 ("Q6901 - Vhandir's Speeder ... (Quest Target)", Spell4 46148 "Embarking", "Embark on
$(creature=32821)", 12650) and rides 33812 ("... (Quest Utility)", UnitVehicle 414). The level tells the
two Lopp Caravans of "Convoy to Wigwalli" (5669) apart: 25221 "[Exiles]" (25) and 51507 "[Exiles] Ravel
Spawn" (25), 25417 "[Dominion]" (24) and 51506 "[Dominion] Ravel Spawn" (24). An ActivateTargetGroup
objective names the twins its TargetGroup (`data`) holds: 8437's is 2705, both caravans.

A Taxi that a zone script brings to the player who calls it (`unplaced` in `designed_spawns.json`, with the script's name)
stands at the marker of the step that names it: the Greenbough Guardian of "Journey to Woodhaven" (6805), 31734. Another
one the script brings, of the same name, model, display and level, takes the same route (`called_again`): 47728, which
the TargetGroup of the ride's own step holds. Such a vehicle is under way as its rider climbs on, as the recordings of
31734 have it.

Rule `spline` (derived): the route is a Spline2 of the vehicle's world that

  * no TaxiRoute and no captured creature (`entity_splines.json`) uses, and has no camera field of
    view on its nodes (`fovy`: the cinematic camera splines, such as 6560 beside the Stinger), but for a
    Taxi boarded from its twin, whose script may play it a timed path (below);
  * travels at least MIN_LENGTH;
  * starts (its first travelled node, ordinal 1) within START_RANGE of the vehicle, sideways;
  * ends (its last travelled node) within END_RANGE, sideways, of a place the quest goes (for an
    objective's marker, of the circle it counts in: its own radius, at least MARKER_RADIUS): the quest's
    receiver location (Quest2 WorldLocation2IdReceiver and the alternate receivers), a map marker of
    one of its objectives (QuestObjective worldLocationsIdIndicator00-03), or the receiver location or
    an objective marker of a quest that follows it (one with this quest in preq_quest0-02).

Where none ends so, the last node may lie in the receiver's own WorldZone instead (WorldLocation2 `worldZoneId`,
against the zone files of tools/terrain): the spline of the Stinger of "Getting Out Alive" (4930), 18515, ends in
Skywatch, 104 m from the quest's receiver there. It is the only one.

Of several, the one that starts nearest, then the one that ends nearest. The rider is set down at
the spline's end (`destination`), unless it hovers more than HOVER above the nearest unit standing
within STANDING of it sideways (and at most DROP below): then at that unit's height, or on the terrain where that is
higher (Point Firestorm, 30875: 0.27 m, in which the rider stood).

A ride that ends in the air: an end with no such unit, more than DROP over the terrain. The rider is let off at
the spline's last numbered node (Spline2Node `eventId`, `let_off_event`) and falls to the terrain below it
(`destination`), while the vehicle flies on. The two of Ish'amel's Leaky Blimp
(75500, 75504) end so, 25 m up; each has one numbered node, the last but one of its travelled nodes, 27 and 21 m
over the terrain. That
the rider was let go there is read from this, not seen: such a route is a guess, unless a
recording shows it (LET_OFF_SEEN).

A timed path: a linear Spline2 (splineType 0) with a field of view on its nodes and a `frameTime` on each. The
world's own ships fly such paths in the captures (8301 and 20280 in world 22, 20341 and 20342 in world 51, all at
speed -1, which plays the nodes' times). Seven that nothing uses, 20325, 20328, 20330 and 20337 to 20340, start
within 7 m of the seven housing trams and end at the exhibits' doors. A timed path comes before any other
candidate of a Taxi boarded from its twin, and `speed` is -1.

A vehicle that takes its rider in the air (`taken_in_air`): a Taxi with a passenger seat that has no spawn and no twin,
and whose internal description names a quest with a VirtualCollect step (QuestObjective type 22, which the server
counts by itself). The step's marker stands for the vehicle: the record is the best spline from it, `at` is that
spline's first travelled node, and a script puts the player in it there. The spline's own times (`speed` -1) when they
are not its nodes' distances. `passenger_spell4_id` is the Spell4 that has the vehicle's own tags in its description
("Q7414 - Freefall - Malgrave - 2 - RBG - Tier 1"): the rider's look on the way. One of these Taxis has such a spline: 58809 "Freefall - Q7414 - Malgrave", for "Leap from the top of
Scourwind Peak" (13779): 20031 starts 23 m under the marker and ends beside the receiver, 25.6 s, as a recording of the
ride shows it (docs/design/designed-values.md, "What Goes Up...: the leap from Scourwind Peak").
MISSION_RIDES adds the ride back after a path mission, which no quest names.

A vehicle a scene seats its rider in (AFTER_SCENE), also `taken_in_air`: a Taxi with no spawn that the unit it is
boarded from can't be matched to by the rules above, on a spline that starts where the scene has left off.
`hover_ms`: how long it stands in the air at the spline's end before it lets its rider off over `destination`.

Rule `designed` (guess), for a vehicle with no such spline: a straight line from the vehicle to its
quest's receiver location in the same world, else the first marker of a later objective of the
quest, else of a following quest. Points every STEP, each CRUISE above the highest terrain within
CLEARANCE of it (`BEZGELOR_TERRAIN_DIR`, the server's own ground heights: tools/terrain), the
heights smoothed so the climb and the descent are gentle; the taxi flight (BezgelorProtocol.
TaxiFlight) climbs straight up from the vehicle to the first point and comes straight down from
the last onto the destination, as a taxi does. With no terrain file for the world, no route.

The speed (`speed`) is one measured on a recording (MEASURED), else the vehicle's own, from its model
(Creature2ModelInfo; derived): `runLand` for a
route on the ground (`ground`: its travelled nodes stand a median of at most GROUND above the terrain,
where the terrain file knows the ground: a city's streets, bridges and tunnels are not in it), `runAir`
for one in the air. A spline route keeps its nodes' heights: the ground ones were laid on the ground.
With none measured, and no terrain file for the world or no model, no `speed`: the server flies it at the taxi speed
(BezgelorWorld.Taxi.flight_speed/0). MEASURED holds what a recording of the ride shows instead: the speed, that the
vehicle is made at the start of the route and leaves at once (`from_start`), and that it is gone as it arrives, its
rider dropping from `seat_height` metres, or leaves at once and comes down with its rider at `descent_speed`.
TOURS holds the four observation platforms of Farside's Bio-Domes: a yes to a panel's question is the ride, on the
unused spline that starts beside the panel, for whoever says it (the record names no quest: the panel's own condition in
the client is the player's side alone).
RECORDED_IN_AIR holds the vehicles whose recorded ride starts in the air (`taken_in_air`) and that no rule finds: nothing
in the tables says which quest they fly for. See docs/design/designed-values.md ("Quest vehicles fly a route") and
docs/research/2026-10-21-quest-vehicle-routes.md.

Of a vehicle that leaves so with no `seat_height` measured, the height is that of the spline's end over the
`destination`. `counts_at_end`, in MEASURED too: the boarding step itself is done as the rider is set down
(tools/escort_routes/generate.py makes a `ride` of it).

The lines (`lines`, derived): what a city tour's vehicle says at the numbered nodes (Spline2Node
`eventId`) of its spline, LINES below. The client's LocalizedText has the guides' lines (650145-657167)
and no table names them, so each was matched to a node by what it describes: the taxi kiosk, the bank,
the mailbox "on your left", the zone the node lies in. The node's `delay` agrees every time: the nodes
that wait 12 s or more have two lines, the ones that wait 5 to 8 s have one. Nodes with no line that
fits: 22114's 6 and 22115's 7, where the vehicle does not stop.

    python3 -I tools/vehicle_routes/generate.py [--data DIR] [--terrain DIR] [--out FILE] [--check] [--report]

`--data` defaults to $BEZGELOR_DATA_DIR when it holds Spline2.json, else priv/data. `--check` exits 1
when the committed file would change (2 without the client tables). `--report` prints every
vehicle's candidates.
"""
import argparse
import json
import math
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PRIV = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
OUT = os.path.join(PRIV, 'vehicle_routes.json')
DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')
sys.path.insert(0, os.path.join(ROOT, 'tools', 'terrain'))

BY_SCRIPT = 'BezgelorWorld.Scripts.'  # the reason of a unit of `unplaced` that a zone script brings
TAXI = 9                 # Creature2 CreationTypeEnum: EntityType 9 Taxi
START_RANGE = 30.0       # a route's first travelled node is this close to the vehicle, sideways
END_RANGE = 40.0         # ... and its last this close to where the quest goes: 29977 lands 39.0 m from its receiver
MARKER_RADIUS = 15.0     # the server counts an objective marker at least this wide (ObjectiveRules @min_radius)
MIN_LENGTH = 50.0        # shorter splines are a creature's fidget, not a ride
STANDING = 15.0          # the rider lands at the height of the nearest unit this close to the end, sideways ...
DROP = 15.0              # ... and at most this far below it, when the end hovers more than HOVER above it
HOVER = 3.0
LET_OFF_BASIS = (' That the rider is let off at that numbered node is a guess from the spline\'s end in the air; a recording '
                 'of the ride would settle it.')
STEP = 10.0              # designed route: a point every STEP along the line
CRUISE = 20.0            # ... this far above the highest terrain within CLEARANCE of it
CLEARANCE = 20.0
SMOOTH = 5               # ... heights: the highest of 2*SMOOTH+1 neighbours, then their average
GROUND = 3.0             # a route whose nodes stand a median of at most this above the terrain is on the ground
# Taxis whose let-off a recording shows -> the sentence for the basis.
LET_OFF_SEEN = {
    20221: 'A recording has the rider let out there (https://www.youtube.com/watch?v=cEjp957jYxA&t=726s).',
}
# Taxis whose step names them by its reward pane alone, each checked against a recording (see the docstring).
MARKED_FOR_STEP = {20221}
# Taxi -> (objective, Spline2, hover_ms, the ground under the spline's end, why).
# "Escape from Junction Snowshadow" (5112): the Infiltration Chopper on the roof is used as 52811 ("Extraction Chopper
# Activate"), a cinematic flies it over the base, and the player goes on in 20367 ("Extraction Chopper", UnitVehicle 292).
AFTER_SCENE = {
    20367: (7357, 17636, 2000, (4536.13, -946.9, -610.92),
            "Spline2 17636, which nothing else uses, is the way of 5503 (from the roof to Thermock Hold) from the place over "
            "the base where the scene ends: a recording has the ride begin there, hover over the pads of Thermock Hold for "
            "2 s and let its rider drop (https://www.youtube.com/watch?v=s81vlgryVcE&t=120s, 2:00 to 2:52). The ground under "
            "the spline's end is the floor of the client's geometry"),
}
# Spline2 -> its nodes' eventId -> the LocalizedText ids said there, in order.
LINES = {
    # Jakke's: taxi, mailbox, ships, Eldan dig, XAS HQ, guilds, business, crafting.
    22053: {1: [650145], 2: [650928], 3: [650151], 4: [650929],
            5: [650152, 650730], 6: [650153], 7: [650154, 650729], 8: [650303]},
    # Beraxa's: dyes, Traverse Tunnels, Court, Arborian Gardens, Shindig Hollow, bazaar, auctions, bank.
    22091: {1: [651189], 2: [651193], 3: [651194], 4: [651195],
            5: [651198], 6: [651199], 7: [651200, 651262], 8: [651201]},
    # Darak's: housing, Elder Gems, Black Hoods, transmat, mounts, merchants of war.
    22092: {1: [651190], 2: [651205, 651557], 3: [651206],
            4: [651207, 651559], 5: [653984, 653985], 6: [653986]},
    # Aexa's: taxi, ships, business, mailbox, Enigma Chamber, Parade Grounds, mounts, housing, transmat.
    22113: {1: [653250], 2: [654798], 3: [654806, 654808], 4: [654811], 5: [654813, 654814],
            6: [654817], 7: [654829, 654830], 8: [654831], 9: [654893, 654897]},
    # Vector's: crafting, dyes, Conqueror's Square, merchants of war, business, training grounds and chapel.
    22114: {1: [653249], 2: [654832], 3: [654833],
            4: [655360], 5: [655363, 655365], 7: [657164, 657167]},
    # Crydax's: guilds, market, Elder Gems, Cathedral, bank, the gate to Auroria.
    22115: {1: [653248], 2: [655374], 3: [655375, 655381],
            4: [655380], 5: [655382, 655748], 6: [655743]},
}
# A Taxi that takes the player back in the air after a path mission: no quest names it, a recording shows it. Creature:
# (world, Spline2, speed, basis).
MISSION_RIDES = {
    26513: (51, 7408, 20.0,
            'Its description names the Explorer mission of Whitevale tract 4 (PathMission 1317, "Flight of the '
            'Fluttersprite"). Spline2 7408 begins where the mission\'s own way (7400) ends and ends at the mission\'s '
            'place. A recording of the retail mission (https://www.youtube.com/watch?v=ywHQNHC3WYc, 1:42.5 to 2:36) '
            'shows the ride: 1072 m in some 53.5 s.'),
}
# Taxi -> what a recording of its ride shows, over what the tables give, and the sentence that says so.
MEASURED = {
    18515: ({'speed': 15.0, 'from_start': True, 'counts_at_end': True},
            ' Two recordings of the retail ride (https://www.youtube.com/watch?v=fQDqlfv93uA, 20:27.8 to 21:20.5, and '
            'https://www.youtube.com/watch?v=OXIxtCkO2M4, 4:56 to 5:49) have it under way at once, 51.5 s on the way '
            '(15 u/s) and gone as it arrives, its rider dropping to the ground; the step counts then, not on boarding.'),
    25119: ({'speed': 30.0, 'from_start': True, 'seat_height': 2.0},
            ' A recording of the retail ride (https://www.youtube.com/watch?v=AKXGAvAma9o, 22:28.7 to 23:09.5) has it under '
            'way at once, 40.7 s on the road (30 u/s) and gone as it stops, its rider dropping to the ground in 0.9 s; '
            '`seat_height` is a guess from the picture.'),
    25120: ({'speed': 30.0, 'from_start': True, 'seat_height': 2.0},
            ' A recording of the retail ride (https://www.youtube.com/watch?v=uueIsInCGe8, 12:32.6 to 13:03.7) has it under '
            'way at once, 31.1 s on the road (30 u/s) and gone as it stops, its rider dropping to the ground in 0.8 s; '
            '`seat_height` is a guess from the picture.'),
    34531: ({'speed': 15.0, 'from_start': True, 'seat_height': 4.0},
            ' A recording of the retail ride (https://www.youtube.com/watch?v=2usHgeVfuPU, 0:49.2 to 1:52.2) has it made at '
            'the start of the spline, under way at once, 63 s on the road (15 u/s) and gone as it stops, its rider '
            'dropping to the ground; `seat_height` is read from the fall and is a guess.'),
    20221: ({'speed': 35.7},
            " At 35.7 u/s, measured: the minimap of a recording runs 1.19 times as fast as ours does at the model's 30 "
            "(https://www.youtube.com/watch?v=cEjp957jYxA&t=679s, 11:19.7 to 12:06.2)."),
    20367: ({'speed': 28.3}, "at 28.3 u/s, measured on that recording: 49.2 s to where it hovers"),
    30875: ({'speed': 19.7, 'descent_speed': 14.0},
            ' Two recordings of the retail ride (https://www.youtube.com/watch?v=-dg_t2Me-fA, 17:44.3 to 19:18.8, and '
            'https://www.youtube.com/watch?v=nzL05sQgl4Y, 27:46.3 to 29:21.0) have it under way as its rider climbs on, '
            '94 s on the road (19.7 u/s), 0.6 s from the end of the spline down to the ground and gone as it is there.'),
    31734: ({'seat_height': 4.0},
            ' Two recordings of the retail ride (https://www.youtube.com/watch?v=Locb3H-F3X4, 0:19.7 to 1:28.0, and '
            'https://www.youtube.com/watch?v=UAxCB21ogxQ) have it under way as its rider climbs on, 68.3 s on the road '
            '(10 u/s) and gone as it stops, its rider dropping to the ground; `seat_height` is read from the fall and is a '
            'guess.'),
}
# Taxi of no quest -> (world, the unit whose question a yes answers, the question, its spline, speed, what shows it).
QUESTLESS = {
    33559: (22, 34088, 38238, 10266, 20.0,
            'Rio\'s ravenok, the way back from the race of Challenge 511 (the "Ch511 Return Taxi" of the client\'s tables). '
            'Boarded by a yes to the question (Spell4 38238) of 34088, who stands at the finish. A recording of the retail '
            'ride (https://www.youtube.com/watch?v=6E0y0Kt7RiA&t=402, 6:50 to 7:21) takes 31 s for it (20 u/s).'),
}
# The observation platforms of "Touring Bio-Dome 3" and "Touring Bio-Dome 4" on Farside (GitHub #4434): the step (quest,
# objective), the panel that asks at the step's marker, its question, the Spline2, the client's floor under its end (the ledge
# is a prop: the server's terrain heights lie under it), how sure, and what says so. The route is no quest's (see the docstring).
TOUR_SPEED = 15.0
TOURS = {
    45469: ((8787, 15751), 45490, 44552, 13767, -726.66, 'derived',
            'No recording of the ride is known: it is flown as that of its Dominion twin 45642, whose spline has the same '
            'numbered nodes.'),
    45642: ((8788, 15756), 45644, 44552, 13795, -720.02, 'reference',
            'A recording of the retail ride (https://www.youtube.com/watch?v=bt0WaOUo8I8, 0:02 to 2:47) has it made there, under '
            'way at once, 164 s on the way (15 u/s) and gone as it stops.'),
    45649: ((8789, 15757), 45652, 44622, 13796, -723.03, 'reference',
            'A recording of the retail ride (https://www.youtube.com/watch?v=vj4W0_Z50KA, 0:15 to 3:16) has it made there, under '
            'way at once, 181 s on the way (15 u/s) and gone as it stops.'),
    45650: ((8790, 15758), 45651, 44622, 13797, -725.42, 'reference',
            'Two recordings of the retail ride (https://www.youtube.com/watch?v=bt0WaOUo8I8&t=182, 3:04 to 6:08; '
            'https://www.youtube.com/watch?v=Zx1CipDk2UY) have it made there, under way at once, 182 s on the way (15 u/s) and '
            'gone as it stops.'),
}
# Taxi that a unit of no quest step sends off for everybody who may use it -> (world, that unit, its spline, the speed it
# comes down at from its spline's end, what the tables say). Of several copies of the unit, the one nearest the spline's
# start. A guess: the descent (the model's runHover).
SENT_OFF = {
    36693: (22, 34958, 10535, 10.0,
            'The Ikthian Transport Controls (34958, "Ikthian Disc Controller - Ellevar Tract 3.2") below the Diluvian '
            'Depths send off the "Ikthian Crawler Disc - Q6635 Taxi Lower".'),
    36696: (22, 34958, 10536, 10.0,
            'The Ikthian Transport Controls (34958, "Ikthian Disc Controller - Ellevar Tract 3.2") at the cave of the '
            'Diluvian Depths send off the "Ikthian Crawler Disc - Q6635 Taxi Upper".'),
}
# The other units that stand there for the ride of a SENT_OFF vehicle: 30844 "Ikthian Disc Controller - Q6635", which a
# player on that quest sees 3 m from the lower controls, in their place (visibility prerequisites 13180 and 13181). They
# send off only a player who is at the quest's step for them, its last (objective 10395): before it there are no
# controls at the cave for the way back.
ALSO_FROM = {36693: ([30844], 6635, 10395)}


def also_from(cid):
    if cid not in ALSO_FROM:
        return {}
    units, quest, objective = ALSO_FROM[cid]
    return {'also_from': units, 'also_quest_id': quest, 'also_objective_id': objective}


TALK_TO = 3                  # QuestObjectiveType: talk to creature `data`
CSI = 5                      # Spell4Base castMethod: a window the client answers
ADVANCE = 42                 # Spell4Effects effectType QuestAdvanceObjective: quest dataBits00, objective index dataBits01
ACTIVATE_TARGET_GROUP = 23   # QuestObjectiveType: activate a unit of TargetGroup `data`
OBJECTIVE_KEYS = ['objective0'] + ['objective0%d' % i for i in range(1, 6)]
CREATURE_LINK = re.compile(r'\$\(creature=(\d+)\)')
SCRIPT_SPAWNED = re.compile(r'\b(?:ravel )?spawn(?:ed)?\b')
LINEAR = 0               # Spline2 splineType
VIRTUAL_COLLECT = 22     # QuestObjectiveType: a virtual item, given by the server's own scripts
QUEST_TAG = re.compile(r'\bq(\d{4,5})\b', re.I)
# Taxis that recordings show taking their rider in the air, though no rule above finds their way: the step (quest,
# objective), the world, the Spline2, the ground under its end (the client's terrain there: the server needs no terrain
# file of these worlds), what the recordings show, and the sentence that says so.
RECORDED_IN_AIR = {
    27757: ((6181, 9467), 1421, 7892, -735.125, {'speed': 55.0, 'hover_ms': 500},
            ' Three recordings of the retail flight (https://www.youtube.com/watch?v=hQAoL32hfV0&t=861, '
            'https://www.youtube.com/watch?v=utqLhp-9PjI&t=460, https://www.youtube.com/watch?v=1cH0q-cNA1I) have it '
            'under way in the air as the quest is taken, 82 to 84 s on the way (55 u/s; the half second at the end is what '
            'the spline leaves of it) and gone as its rider drops to the ground.'),
}
OWN_TIMES = -1.0         # `speed`: the client plays the spline by its nodes' frameTime


def data_dir(arg):
    if arg:
        return arg
    env = os.environ.get('BEZGELOR_DATA_DIR')
    if env and os.path.exists(os.path.join(env, 'Spline2.json')):
        return env
    return PRIV


def read_json(path):
    with open(path, encoding='utf8') as f:
        return json.load(f)


def load(d, name):
    path = os.path.join(d, name)
    if not os.path.exists(path):
        path = os.path.join(PRIV, name)
    doc = read_json(path)
    if isinstance(doc, dict):
        lists = [k for k in doc if isinstance(doc[k], list)]
        return doc[lists[0]] if len(lists) == 1 else doc
    return doc


def h(a, b):
    return math.hypot(a[0] - b[0], a[2] - b[2])


def r(v, n=3):
    return round(v + 0.0, n)


def pos(row, prefix='position'):
    return (row[prefix + '0'], row[prefix + '1'], row[prefix + '2'])


class Tables:
    def __init__(self, d):
        self.splines = {s['ID']: s for s in load(d, 'Spline2.json')}
        self.nodes = {}
        for i in range(1, 5):
            for n in load(d, 'Spline2Node_part%d.json' % i):
                self.nodes.setdefault(n['splineId'], []).append(n)
        for ns in self.nodes.values():
            ns.sort(key=lambda n: n['ordinal'])
        self.taxi_splines = {t['spline2Id'] for t in load(d, 'TaxiRoute.json')}
        entity = read_json(os.path.join(PRIV, 'entity_splines.json'))['by_world']
        self.entity_splines = {e['spline']['spline_id'] for w in entity.values() for e in w}
        self.locations = {w['ID']: w for w in load(d, 'world_locations.json')}
        self.quests = {q['ID']: q for q in load(d, 'quests.json')}
        self.objectives = {o['ID']: o for o in load(d, 'quest_objectives.json')}
        texts = load(d, 'texts.json')
        self.texts = texts.get('texts', texts)
        self.creatures = {}
        for i in range(1, 5):
            for c in load(d, 'creatures_part%d.json' % i):
                self.creatures[c['ID']] = c
        self.spells = load(d, 'spells.json')
        self.vehicles = {v['ID']: v for v in load(d, 'UnitVehicle.json')}
        self.models = {m['ID']: m for m in load(d, 'Creature2ModelInfo.json')}
        self.spawns = []
        self.standing = {}       # (world, WorldZone) -> the captured units there
        for z in read_json(os.path.join(PRIV, 'creature_spawns.json'))['zone_spawns']:
            for s in z['creature_spawns']:
                self.spawns.append((z['world_id'], s['creature_id'], tuple(s['position'])))
                self.standing.setdefault((z['world_id'], s.get('area_id')), []).append((s['creature_id'], tuple(s['position'])))
        for name in ('designed_spawns.json', 'designed_scenery.json'):
            for s in read_json(os.path.join(PRIV, name))['spawns']:
                self.spawns.append((s['world_id'], s['creature_id'], tuple(s['position'])))
        self.called = sorted({u['creature_id'] for u in read_json(os.path.join(PRIV, 'designed_spawns.json'))['unplaced']
                              if u['reason'].startswith(BY_SCRIPT)})
        self.target_groups = {
            g['ID']: {v for k, v in g.items() if k.startswith('data') and v} if g.get('type') == 1 else set()
            for g in load(d, 'TargetGroup.json')}
        self.effects = load(d, 'Spell4Effects.json')
        self.base_spells = {s['id']: s.get('base_spell_id') for s in load(d, 'spells.json')}
        self.cast_methods = {b['ID']: b.get('castMethod') for b in load(d, 'Spell4Base.json')}
        windows = {w['ID']: w for w in load(d, 'ClientSideInteraction.json')}
        self.questions = {b['ID']: windows[b['clientSideInteractionId']]['localizedTextIdContext']
                          for b in load(d, 'Spell4Base.json')
                          if b.get('castMethod') == CSI and b.get('clientSideInteractionId') in windows
                          and windows[b['clientSideInteractionId']].get('interactionType') == YES_NO}
        self.zone_names = {z['id']: self.texts.get(str(z.get('name_text_id') or 0)) for z in load(d, 'zones.json')}
        self.next_quests = {}
        for q in self.quests.values():
            for k in ('preq_quest0', 'preq_quest01', 'preq_quest02'):
                if q.get(k):
                    self.next_quests.setdefault(q[k], []).append(q['ID'])
        for cid in self.called:
            if self.is_ridden_taxi(cid):
                for _qid, oid in self.objective_naming(cid)[:1]:
                    for wid in self.markers(oid)[:1]:
                        world, at = self.location(wid)
                        self.spawns.append((world, cid, at))

    def location(self, wid):
        w = self.locations.get(wid)
        return (w['worldId'], pos(w)) if w else None

    def question(self, qid, index):
        """The Spell4 with a window for the client's answer that advances objective `index` of quest `qid`, or None."""
        advancing = {e['spellId'] for e in self.effects if e.get('effectType') == ADVANCE
                     and e.get('dataBits00') == qid and e.get('dataBits01', 0) == index}
        found = [s for s in sorted(advancing) if self.cast_methods.get(self.base_spells.get(s)) == CSI]
        return found[0] if len(found) == 1 else None

    def asked_ride(self, cid, world):
        """(Spell4, [WorldZone]) of the yes/no question unit `cid`'s activate spell asks and the zones of `world` with
        captured units that it names, or None."""
        spell = (self.creatures.get(cid) or {}).get('spell4IdActivate00') or 0
        text = self.texts.get(str(self.questions.get(self.base_spells.get(spell)) or 0))
        named = [z for z, name in sorted(self.zone_names.items())
                 if name and text and re.search(r'\b%s\b' % re.escape(name), text) and (world, z) in self.standing]
        return (spell, named) if named else None

    def quest_objectives(self, qid):
        q = self.quests.get(qid) or {}
        return [q[k] for k in OBJECTIVE_KEYS if q.get(k) and q[k] in self.objectives]

    def markers(self, oid):
        o = self.objectives[oid]
        return [o['worldLocationsIdIndicator0%d' % i] for i in range(4) if o['worldLocationsIdIndicator0%d' % i]]

    def receivers(self, qid):
        q = self.quests.get(qid) or {}
        keys = ['WorldLocation2IdReceiver'] + ['worldLocation2IdAltReceiver0%d' % i for i in range(3)]
        return [q[k] for k in keys if q.get(k)]

    def called_again(self, cid):
        """The one other Taxi a script brings in place of `cid`, which it brings too, or None."""
        found = [o for o in self.called if o != cid and self.is_ridden_taxi(o) and self.look(o) == self.look(cid)]
        return found[0] if cid in self.called and len(found) == 1 else None

    def look(self, cid):
        c = self.creatures[cid]
        return (self.texts.get(str(c.get('localizedTextIdName') or 0)),
                *(c.get(k) for k in ('creature2ModelInfoId', 'creature2DisplayGroupId', 'minLevel', 'maxLevel')))

    def twin(self, cid):
        """The units Taxi `cid`, which has no activate spell, is boarded from (see the docstring)."""
        c = self.creatures.get(cid) or {}
        if c.get('spell4IdActivate00'):
            return []
        name = self.texts.get(str(c.get('localizedTextIdName') or 0))
        same = ('creature2ModelInfoId', 'creature2DisplayGroupId', 'minLevel', 'maxLevel')
        key = [c.get(k) for k in same]
        found = [o for o, u in sorted(self.creatures.items())
                 if o != cid and u.get('spell4IdActivate00') and u.get('CreationTypeEnum') != TAXI
                 and [u.get(k) for k in same] == key
                 and name and self.texts.get(str(u.get('localizedTextIdName') or 0)) == name]
        if len(found) > 1:
            return [o for o in found if self.unspawned(o) == self.unspawned(cid)] or found
        return found

    def unspawned(self, cid):
        """Creature `cid`'s internal description without the word that says a script spawns it, or spaces."""
        text = (self.creatures[cid].get('description') or '').lower()
        return ''.join(SCRIPT_SPAWNED.sub('', text).split())

    def levels(self, cid):
        c = self.creatures.get(cid) or {}
        return (c.get('minLevel'), c.get('maxLevel'))

    def is_ridden_taxi(self, cid):
        c = self.creatures.get(cid)
        if not c or c.get('CreationTypeEnum') != TAXI:
            return False
        v = self.vehicles.get(c.get('unitVehicleId') or 0)
        return bool(v and v.get('numberPassengers', 0) > 0)

    def objective_naming(self, cid, grouped=False):
        """(quest, objective) pairs whose objective names creature `cid`, in quest order; `grouped`: or
        counts it as a member of its TargetGroup."""
        found = []
        for qid in sorted(self.quests):
            for oid in self.quest_objectives(qid):
                o = self.objectives[oid]
                text = self.texts.get(str(o.get('localizedTextIdFull') or 0), '')
                named = {int(m) for m in CREATURE_LINK.findall(text)}
                members = self.target_groups.get(o.get('data'), set()) if o['type'] == ACTIVATE_TARGET_GROUP else set()
                if grouped:
                    members = members | self.target_groups.get(o.get('targetGroupIdRewardPane') or 0, set())
                if o.get('data') == cid or cid in named or cid in members:
                    found.append((qid, oid))
        if not found:
            c = self.creatures.get(cid) or {}
            objectives = self.quest_objectives(c.get('questAnimStateId') or 0)
            index = c.get('questAnimObjectiveIndex') or 0
            if index < len(objectives):
                found.append((c['questAnimStateId'], objectives[index]))
        if not found and cid in MARKED_FOR_STEP:
            found = [(qid, oid) for qid in sorted(self.quests) for oid in self.quest_objectives(qid)
                     if cid in self.target_groups.get(self.objectives[oid].get('targetGroupIdRewardPane') or 0, set())]
        return found


def targets(t, world, qid, oid):
    """Where quest `qid` goes, objective `oid` being the ride: [(what, WorldLocation2 id, position, rank, reach)],
    rank 0 for the quest's receiver, 1 for a marker of a later objective, 2 for a following quest's place
    and 3 for a marker of the ride's own or an earlier objective (a loop back to the vehicle); `reach`, how
    far from the position the place counts (an objective's marker: its own radius, at least MARKER_RADIUS)."""
    out = []

    def add(what, wid, rank, marker=False):
        loc = t.location(wid)
        if loc and loc[0] == world:
            reach = max(MARKER_RADIUS, t.locations[wid].get('radius') or 0.0) if marker else 0.0
            out.append((what, wid, loc[1], rank, reach))

    for wid in t.receivers(qid):
        add('the receiver of %d' % qid, wid, 0)
    objectives = t.quest_objectives(qid)
    ride = objectives.index(oid) if oid in objectives else -1
    for i, o in enumerate(objectives):
        for wid in t.markers(o):
            add('a marker of objective %d' % o, wid, 1 if i > ride else 3, True)
    for nq in t.next_quests.get(qid, []):
        for wid in t.receivers(nq):
            add('the receiver of %d (after %d)' % (nq, qid), wid, 2)
        for o in t.quest_objectives(nq):
            for wid in t.markers(o):
                add('a marker of objective %d of %d (after %d)' % (o, nq, qid), wid, 2, True)
    return out


def designed_goal(goals):
    """The destination of a designed route: the quest's receiver, else a later objective's marker, else a
    following quest's place (never back to the vehicle)."""
    ranked = sorted((g for g in goals if g[3] < 3), key=lambda g: g[3])
    return ranked[0] if ranked else None


def travelled(ns):
    return ns[1:-1] if len(ns) >= 4 else []


def length(points):
    return sum(math.dist(a, b) for a, b in zip(points, points[1:]))


def timed(s, ns):
    """Is Spline2 `s` (nodes `ns`) a timed path (see the docstring)?"""
    times = [n.get('frameTime') or 0.0 for n in travelled(ns)]
    return (s['splineType'] == LINEAR and all(n.get('fovy') for n in ns) and len(times) > 1
            and times[-1] > times[0] and all(a <= b for a, b in zip(times, times[1:])))


def candidates(t, world, at, goals, scripted=False, zone=None):
    """The splines from `at` to one of `goals`, best first; `scripted`: timed paths too, before the others; `zone`
    (`zone_for`): with none to a goal, those that end in the receiver's WorldZone (`zone_id`)."""
    out = []
    for sid, ns in t.nodes.items():
        s = t.splines.get(sid)
        if not s or s['worldId'] != world or sid in t.taxi_splines or sid in t.entity_splines:
            continue
        own_times = scripted and timed(s, ns)
        if any(n.get('fovy') for n in ns) and not own_times:
            continue
        tn = travelled(ns)
        if not tn:
            continue
        first, last = pos(tn[0]), pos(tn[-1])
        start = h(at, first)
        if start > START_RANGE:
            continue
        points = [pos(n) for n in tn]
        if length(points) < MIN_LENGTH:
            continue
        ends = sorted((h(last, p), what, wid, reach) for what, wid, p, _rank, reach in goals
                      if h(last, p) - reach <= END_RANGE)
        zone_id = None
        if zone and not ends:
            zone_id = zone(last[0], last[2])
            ends = sorted((h(last, p), what, wid, reach) for what, wid, p, rank, reach in goals
                          if rank == 0 and zone_id and t.locations[wid].get('worldZoneId') == zone_id)
        if ends:
            out.append(dict(spline_id=sid, start=start, end=ends[0][0], goal=ends[0][1], goal_wl=ends[0][2],
                            reach=ends[0][3], last=last, points=points, zone_id=zone_id,
                            seconds=tn[-1]['frameTime'] - tn[0]['frameTime'] if own_times else None))
    out.sort(key=lambda c: (c['seconds'] is None, round(c['start'], 3), round(c['end'], 3), c['spline_id']))
    return [c for c in out if not c['zone_id']] or out


def own_seconds(ns):
    """The time of a spline's travelled nodes `ns` when it is their own: None when the frameTimes are the distances
    travelled (within a tenth), as on the splines nobody timed."""
    tn = travelled(ns)
    seconds = tn[-1].get('frameTime', 0.0) - tn[0].get('frameTime', 0.0)
    metres = length([pos(n) for n in tn])
    return seconds if seconds > 0 and abs(seconds - metres) > metres / 10 else None


def last_heading(points):
    """The heading of the last segment that goes anywhere (a spline can end on one point twice)."""
    for a, b in reversed(list(zip(points, points[1:]))):
        if h(a, b) > 0.01:
            return heading(a, b)
    return 0.0


def recorded_in_air(t):
    """The routes of RECORDED_IN_AIR."""
    out = []
    for cid, ((qid, oid), world, spline, ground, measured, seen_so) in sorted(RECORDED_IN_AIR.items()):
        points = [pos(n) for n in travelled(t.nodes[spline])]
        x, y, z = points[-1]
        out.append({
            'creature_id': cid, 'world_id': world, 'quest_id': qid, 'objective_id': oid,
            'at': [r(v) for v in points[0]],
            'taken_in_air': True,
            'spline_ids': [spline],
            'destination': [r(x), r(ground), r(z)],
            'destination_yaw': r(last_heading(points), 4),
            **measured,
            'ground': False,
            'provenance': 'derived',
            'basis': ('No spawn. Spline2 %d, which nothing else uses, starts in the air near the giver of quest %d and ends '
                      '%.1f m over the ground beside it, %.0f m of travel.%s'
                      % (spline, qid, y - ground, length(points), seen_so)),
        })
    return out


def tags(description):
    return {part.strip().lower() for part in (description or '').split(' - ')}


def rider_spell(t, cid):
    """The one Spell4 whose description has every tag of creature `cid`'s, or None."""
    wanted = tags(t.creatures[cid].get('description'))
    found = [s['id'] for s in t.spells if wanted <= tags(s.get('description'))]
    return found[0] if len(found) == 1 else None


def mission_rides(t):
    """The rides of MISSION_RIDES, as vehicles that take their rider in the air."""
    out = []
    for cid, (world, spline, speed, basis) in sorted(MISSION_RIDES.items()):
        points = [tuple(n['position%d' % i] for i in range(3)) for n in t.nodes[spline]][1:-1]
        out.append({
            'creature_id': cid, 'world_id': world,
            'at': [r(v) for v in points[0]],
            'taken_in_air': True,
            'spline_ids': [spline],
            'destination': [r(v) for v in points[-1]],
            'destination_yaw': r(last_heading(points), 4),
            'speed': speed, 'ground': False,
            'provenance': 'reference', 'basis': basis,
        })
    return out


def taken_in_air(t, spawned, boarded):
    """The routes of the vehicles that take their rider in the air (see the docstring)."""
    out = []
    for cid, c in sorted(t.creatures.items()):
        if cid in spawned or cid in boarded or not t.is_ridden_taxi(cid):
            continue
        for qid in sorted({int(q) for q in QUEST_TAG.findall(c.get('description') or '')} & set(t.quests)):
            for oid in t.quest_objectives(qid):
                if t.objectives[oid]['type'] != VIRTUAL_COLLECT:
                    continue
                for wid in t.markers(oid):
                    world, at = t.location(wid)
                    found = candidates(t, world, at, [g for g in targets(t, world, qid, oid) if g[3] == 0])
                    if not found:
                        continue
                    s = found[0]
                    seconds = own_seconds(t.nodes[s['spline_id']])
                    spell = rider_spell(t, cid)
                    out.append({
                        'creature_id': cid, 'world_id': world, 'quest_id': qid, 'objective_id': oid,
                        'at': [r(v) for v in s['points'][0]],
                        'taken_in_air': True,
                        'spline_ids': [s['spline_id']],
                        'destination': [r(v) for v in ground_under(t, world, s['last'])],
                        'destination_yaw': r(last_heading(s['points']), 4),
                        **({'speed': OWN_TIMES, 'ground': False} if seconds else {}),
                        **({'passenger_spell4_id': spell} if spell else {}),
                        'provenance': 'derived',
                        'basis': ('No spawn: its description names quest %d. Spline2 %d, which nothing else uses, starts '
                                  '%.1f m from the step\'s marker (WorldLocation2 %d), %.1f m under it, and ends %.1f m from '
                                  '%s (WorldLocation2 %d), %.0f m of travel%s.'
                                  % (qid, s['spline_id'], s['start'], wid, at[1] - s['points'][0][1], s['end'], s['goal'],
                                     s['goal_wl'], length(s['points']),
                                     ' in %.1f s by its nodes\' own times' % seconds if seconds else '')
                                  + (' Its rider has Spell4 %d, which has the same tags.' % spell if spell else '')),
                    })
    return out


def after_scene(t):
    """The routes of the vehicles a scene seats its rider in (AFTER_SCENE)."""
    out = []
    for cid, (oid, sid, hover_ms, ground, why) in sorted(AFTER_SCENE.items()):
        world = t.splines[sid]['worldId']
        points = [pos(n) for n in travelled(t.nodes[sid])]
        measured, seen_so = MEASURED[cid]
        out.append({
            'creature_id': cid, 'world_id': world, 'quest_id': next(q for q in sorted(t.quests) if oid in t.quest_objectives(q)),
            'objective_id': oid,
            'at': [r(v) for v in points[0]],
            'taken_in_air': True,
            'hover_ms': hover_ms,
            'spline_ids': [sid],
            'destination': [r(v) for v in ground],
            'destination_yaw': r(last_heading(points), 4),
            **measured, 'ground': False,
            'provenance': 'reference',
            'basis': 'No spawn: seated by its scene. %s; %.0f m of travel %s.' % (why, length(points), seen_so),
        })
    return out


def questless(t):
    """The routes of QUESTLESS: the vehicle is made at the start of its spline, beside the unit that asks."""
    out = []
    for cid, (world, asker, question, spline, speed, seen_so) in sorted(QUESTLESS.items()):
        at = next(p for w, unit, p in t.spawns if w == world and unit == asker)
        points = [(n['position0'], n['position1'], n['position2']) for n in t.nodes[spline]]
        out.append({
            'creature_id': cid, 'world_id': world, 'at': [r(v) for v in at],
            'boarded_from': asker, 'asked_by': question, 'spline_ids': [spline],
            'destination': [r(v) for v in ground_under(t, world, points[-1])],
            'destination_yaw': r(last_heading(points), 4),
            'speed': speed, 'ground': True, 'from_start': True,
            'provenance': 'derived',
            'basis': '%s Spline2 %d, which nothing else uses, starts %.1f m from the unit and is %.0f m long.'
                     % (seen_so, spline, h(at, points[0]), length(points)),
        })
    return out


def tours(t):
    """The routes of TOURS: the platform is made at the start of its spline, beside the panel that asks."""
    out = []
    for cid, ((qid, oid), asker, question, spline, floor, provenance, seen_so) in sorted(TOURS.items()):
        world, at = t.location(t.markers(oid)[0])
        points = [pos(n) for n in travelled(t.nodes[spline])]
        end = points[-1]
        out.append({
            'creature_id': cid, 'world_id': world, 'at': [r(v) for v in at],
            'boarded_from': asker, 'asked_by': question, 'spline_ids': [spline],
            'destination': [r(end[0]), floor, r(end[2])],
            'destination_yaw': r(last_heading(points), 4),
            'speed': TOUR_SPEED, 'ground': False, 'from_start': True, 'seat_height': r(end[1] - floor),
            'provenance': provenance,
            'basis': ('The observation platform of quest %d (objective %d). Boarded by a yes to the question (Spell4 %d) of the '
                      'panel %d at the step\'s marker. Spline2 %d, which nothing else uses, starts %.1f m from it and is %.0f m '
                      'long; its rider drops %.1f m to the client\'s floor under its end. %s'
                      % (qid, oid, question, asker, spline, h(at, points[0]), length(points), end[1] - floor, seen_so)),
        })
    return out


def sent_off(t, height_of):
    """The routes of SENT_OFF: the vehicle is made at the start of its spline, plays it by its nodes' own times and
    comes down from its end with its rider."""
    out = []
    for cid, (world, unit, spline, descent, tables) in sorted(SENT_OFF.items()):
        ns = travelled(t.nodes[spline])
        points = [pos(n) for n in ns]
        at = min((p for w, c, p in t.spawns if w == world and c == unit), key=lambda p: h(p, points[0]))
        end = points[-1]
        height = height_of(world)
        ground = height(end[0], end[2]) if height else end[1]  # (no terrain file: the end itself)
        out.append({
            'creature_id': cid, 'world_id': world, 'at': [r(v) for v in at],
            'boarded_from': unit, **also_from(cid), 'spline_ids': [spline],
            'destination': [r(end[0]), r(ground), r(end[2])],
            'destination_yaw': r(last_heading(points), 4),
            'speed': OWN_TIMES, 'ground': False, 'descent_speed': descent,
            'provenance': 'derived',
            'basis': '%s Spline2 %d, which nothing else uses, starts %.1f m from them, is %.0f m long and ends %.1f m over '
                     'the ground; played by its nodes\' own times, %.1f s. The speed of the descent is a guess.'
                     % (tables, spline, h(at, points[0]), length(points), end[1] - ground, ns[-1]['frameTime']),
        })
    return out


def ground_under(t, world, end, height=None):
    """The rider's landing point under a spline's `end`: the end itself, unless it hovers more than HOVER above
    the nearest unit standing within STANDING sideways and at most DROP below it; then at that unit's height
    (the spawns stand on the ground or on a platform, which the terrain heights don't know), but never under the
    terrain (`height`)."""
    near = sorted((h(end, p), p[1]) for w, _c, p in t.spawns
                  if w == world and h(end, p) <= STANDING and 0.0 <= end[1] - p[1] <= DROP)
    if not near or end[1] - near[0][1] <= HOVER:
        return end
    ground = height(end[0], end[2]) if height else None
    return (end[0], near[0][1] if ground is None else max(near[0][1], ground), end[2])


def let_off(nodes, end, height):
    """(eventId, the terrain under it, metres over it) of the last numbered node of a spline whose `end` hangs more
    than DROP over the terrain, or None."""
    ground = height(end[0], end[2]) if height else None
    if ground is None or end[1] - ground <= DROP:
        return None
    for n in reversed(travelled(nodes)):
        if n.get('eventId'):
            x, y, z = pos(n)
            below = height(x, z)
            return (n['eventId'], (x, below, z), y - below) if below is not None else None
    return None


def heading(a, b):
    """The yaw facing from a to b (NexusForever's spline facing: atan2(-dx, -dz))."""
    return math.atan2(-(b[0] - a[0]), -(b[2] - a[2]))


def designed_points(at, dest, height):
    """A designed route from `at` to `dest` over the terrain `height(x, z)` (None off the map)."""
    dist = h(at, dest)
    steps = max(1, int(math.ceil(dist / STEP)))
    line = [(at[0] + (dest[0] - at[0]) * i / steps, at[2] + (dest[2] - at[2]) * i / steps) for i in range(steps + 1)]
    ground = []
    for x, z in line:
        around = [height(x + dx, z + dz) for dx, dz in
                  ((0, 0), (CLEARANCE, 0), (-CLEARANCE, 0), (0, CLEARANCE), (0, -CLEARANCE))]
        around = [v for v in around if v is not None]
        if not around:
            return None
        ground.append(max(around))
    # The ends are never lower than the vehicle and the destination stand.
    ground[0] = max(ground[0], at[1])
    ground[-1] = max(ground[-1], dest[1])
    peaks = [max(ground[max(0, i - SMOOTH):i + SMOOTH + 1]) for i in range(len(ground))]
    smooth = [sum(peaks[max(0, i - SMOOTH):i + SMOOTH + 1]) / len(peaks[max(0, i - SMOOTH):i + SMOOTH + 1])
              for i in range(len(peaks))]
    # Averaging may dip under a peak: never below the clearance itself.
    heights = [max(s, p) + CRUISE for s, p in zip(smooth, ground)]
    return [(x, y, z) for (x, z), y in zip(line, heights)]


YES_NO = 4                   # ClientSideInteraction interactionType: a question with a yes and a no
KRAGS_MODEL = 1913           # Creature2ModelInfo of Krag's Hoverbike 25119
# How a ride of no quest goes in a vehicle of that model: as the recorded ride of 25119.
AS_KRAGS = ({'speed': 30.0, 'from_start': True, 'seat_height': 2.0},
            ' No recording shows this ride. It is ridden as the recorded one of the vehicle with the same model and display, '
            'Krag\'s Hoverbike 25119 (https://www.youtube.com/watch?v=AKXGAvAma9o, 22:28.7 to 23:09.5): under way at once, '
            '40.8 s on the road (30 u/s) and gone as it stops, its rider dropping to the ground; `seat_height` is a guess '
            'from that picture.')


def free_ride(t, world, cid, at, twin, question, zones, height):
    """The route of Taxi `cid`, which a yes to `question` of its `twin` at `at` starts and no quest names: to one of
    `zones` (see the docstring)."""
    goals = [('unit %d' % unit, zone, place, 0, 0.0) for zone in zones for unit, place in t.standing[(world, zone)]]
    found = candidates(t, world, at, goals)
    if not found:
        return []
    c = found[0]
    measured, seen_so = AS_KRAGS if t.creatures[cid]['creature2ModelInfoId'] == KRAGS_MODEL else ({}, '')
    speed, speed_basis = route_speed(t, cid, c['points'], height)
    return [{
        'creature_id': cid, 'world_id': world,
        'at': [r(v) for v in at],
        'boarded_from': twin,
        'spline_ids': [c['spline_id']],
        'destination': [r(v) for v in ground_under(t, world, c['last'])],
        'destination_yaw': r(heading(c['points'][-2], c['points'][-1]), 4),
        **speed, **measured,
        'provenance': 'guess' if 'seat_height' in measured else 'derived',
        'basis': ('No quest\'s: a yes to the question (Spell4 %d, text %d) of %d, its twin (same name, model and display), '
                  'whose spawn it takes. Spline2 %d, which nothing else uses, starts %.1f m from the twin and ends %.1f m '
                  'from %s in WorldZone %d, which the question names, %.0f m of travel; the rider gets off at its end (rule '
                  '`spline`).%s%s'
                  % (question, t.questions[t.base_spells[question]], twin, c['spline_id'], c['start'], c['end'], c['goal'],
                     c['goal_wl'], length(c['points']), '' if 'speed' in measured else speed_basis, seen_so)),
    }]


def above_ground(points, height):
    """The median height of `points` above the terrain `height(x, z)`, over the points the terrain
    knows (None when it knows none)."""
    above = sorted(y - g for x, y, z in points for g in [height(x, z)] if g is not None)
    if not above:
        return None
    n = len(above)
    return above[n // 2] if n % 2 else (above[n // 2 - 1] + above[n // 2]) / 2


def model_speed(t, cid, ground):
    """(speed, what) of creature `cid`'s model: runLand on the ground, runAir in the air; None without
    a model row or that speed."""
    c = t.creatures.get(cid) or {}
    m = t.models.get(c.get('creature2ModelInfoId') or 0) or {}
    key = 'runLand' if ground else 'runAir'
    speed = m.get(key)
    return (speed, 'Creature2ModelInfo %d %s %g u/s' % (m['ID'], key, speed)) if speed else None


def route_speed(t, cid, points, height):
    """The `speed`, `ground` and a basis sentence for a route through `points` (see the docstring), or
    ({}, '') when the terrain or the model can't tell."""
    above = above_ground(points, height) if height else None
    if above is None:
        return {}, ''
    ground = abs(above) <= GROUND
    found = model_speed(t, cid, ground)
    if not found:
        return {}, ''
    speed, what = found
    return ({'speed': speed, 'ground': ground},
            ' At its model\'s speed %s (%s: its nodes stand a median of %.1f m above the terrain).'
            % (what, 'on the ground' if ground else 'in the air', above))


def map_file(world, terrain_dir, worlds, suffix):
    """The file of `terrain_dir` with `world`'s map name and `suffix`, or None."""
    name = ((worlds.get(world) or {}).get('assetPath') or '').replace('\\', '/').split('/')[-1]
    path = os.path.join(terrain_dir, name + suffix)
    return path if name and os.path.exists(path) else None


def terrain_for(world, terrain_dir, worlds):
    from check_spawns import Terrain
    path = map_file(world, terrain_dir, worlds, '.bzt')
    return Terrain(path).height if path else None


def zone_for(world, terrain_dir, worlds):
    """The WorldZone at (x, z) of `world`, as a function, or None without its zone file."""
    from check_zones import ZoneFile
    path = map_file(world, terrain_dir, worlds, '.bzz')
    return ZoneFile(path).zone if path else None


def build(d, terrain_dir, report=False):
    t = Tables(d)
    worlds = {w['ID']: w for w in load(d, 'World.json')}
    seen = {}
    stands = {}
    boarded_from = {}
    free = {}
    for world, cid, at in t.spawns:
        if t.is_ridden_taxi(cid):
            seen.setdefault((cid, world), at)
            stands.setdefault((cid, world), []).append(at)
    spawned = {cid for _w, cid, _at in t.spawns}
    twins = {cid: t.twin(cid) for cid in sorted(t.creatures) if cid not in spawned and t.is_ridden_taxi(cid)}
    for cid, found in twins.items():
        # One to one.
        if len(found) != 1 or sum(found == other for other in twins.values()) != 1:
            continue
        for twin in found:
            for world, unit, at in t.spawns:
                if unit != twin or (cid, world) in seen:
                    continue
                if t.objective_naming(twin, grouped=True):
                    seen[(cid, world)] = at
                    boarded_from[(cid, world)] = twin
                elif t.asked_ride(twin, world):
                    seen[(cid, world)] = at
                    boarded_from[(cid, world)] = twin
                    free[(cid, world)] = t.asked_ride(twin, world)
    asked_by = {}
    for cid in sorted(t.creatures):
        if cid in spawned or not t.is_ridden_taxi(cid) or any(c == cid for c, _w in seen):
            continue
        for qid, oid in t.objective_naming(cid)[:1]:
            step = t.objectives[oid]
            question = t.question(qid, t.quest_objectives(qid).index(oid)) if step['type'] == TALK_TO else None
            for world, unit, at in t.spawns:
                if question and unit == step.get('data') and t.levels(unit) == t.levels(cid) and (cid, world) not in seen:
                    seen[(cid, world)] = at
                    asked_by[(cid, world)] = (unit, question)
    routes = mission_rides(t)
    for (cid, world), at in sorted(seen.items()):
        twin = boarded_from.get((cid, world))
        if (cid, world) in free:
            routes += free_ride(t, world, cid, at, twin, *free[(cid, world)], terrain_for(world, terrain_dir, worlds))
            continue
        naming = t.objective_naming(twin or cid, grouped=bool(twin))
        if not naming or cid in TOURS:
            continue
        qid, oid = naming[0]
        goals = targets(t, world, qid, oid)
        # One that stands in several places: from the first with a way (the Deadrock Patrol Copter 37464 stands in three,
        # and Spline2 11288 starts by one of them).
        for stand in stands.get((cid, world), [at]):
            found = candidates(t, world, stand, goals, scripted=bool(twin), zone=zone_for(world, terrain_dir, worlds))
            if found:
                at = stand
                break
        if report:
            print('creature %d (world %d, quest %d, objective %d) at %s' % (cid, world, qid, oid, [round(c) for c in at]))
            for c in found:
                print('   spline %d: starts %.1f m from it, ends %.1f m from %s (WorldLocation2 %d), %.0f m long'
                      % (c['spline_id'], c['start'], c['end'], c['goal'], c['goal_wl'], length(c['points'])))
        record = {'creature_id': cid, 'world_id': world, 'quest_id': qid, 'objective_id': oid,
                  'at': [r(v) for v in at]}
        if twin:
            record['boarded_from'] = twin
        if t.called_again(cid):
            record['called_again'] = t.called_again(cid)
        asker, question = asked_by.get((cid, world), (None, None))
        if asker:
            record['boarded_from'] = asker
            record['asked_by'] = question
        measured, seen_so = MEASURED.get(cid, ({}, ''))
        height = terrain_for(world, terrain_dir, worlds)
        if found:
            c = found[0]
            others = ', '.join('%d (starts %.0f m away)' % (o['spline_id'], o['start']) for o in found[1:])
            dest = ground_under(t, world, c['last'], height)
            drop = c['last'][1] - dest[1]
            off = let_off(t.nodes[c['spline_id']], dest, height)
            if off:
                dest = off[1]
                record['let_off_event'] = off[0]
            speed, speed_basis = route_speed(t, cid, c['points'], height)
            if c['seconds']:
                speed = {**speed, 'speed': OWN_TIMES}
                speed_basis = ' Played by its nodes\' own times, %.1f s.' % c['seconds']
            speed = {**speed, **measured}
            if measured.get('from_start') and 'seat_height' not in measured and drop > 0.05:
                speed['seat_height'] = r(drop)
            if 'speed' in measured:
                speed_basis = ''
            record.update({
                'spline_ids': [c['spline_id']],
                'destination': [r(v) for v in dest],
                'destination_yaw': r(heading(c['points'][-2], c['points'][-1]), 4),
                **speed,
                'provenance': 'reference' if off and cid in LET_OFF_SEEN else
                              'guess' if off or 'seat_height' in measured else 'derived',
                'basis': ('%sSpline2 %d, which nothing else uses, starts %.1f m from the vehicle and ends %.1f m from %s '
                          '(WorldLocation2 %d%s), %.0f m of travel; the rider %s (rule `spline`).%s%s'
                          % ('Boarded by using %d, its twin (same name, model and display), whose spawn it takes. '
                             % twin if twin else
                             'Boarded by a yes to the question (Spell4 %d) of %d, whose spawn it takes. ' % (question, asker)
                             if asker else '',
                             c['spline_id'], c['start'], c['end'], c['goal'], c['goal_wl'],
                             ', in the same WorldZone %d' % c['zone_id'] if c['zone_id'] else
                             ', which counts within %.0f m' % c['reach'] if c['end'] > END_RANGE else '',
                             length(c['points']),
                             'is let off at its numbered node %d, %.1f m over the ground' % (off[0], off[2])
                             if off else 'gets off at its end' + (
                                 ', %.1f m down on %s' % (
                                     drop, 'the terrain' if height and dest[1] == height(dest[0], dest[2])
                                     else 'the ground the units beside it stand on')
                                 if drop > 0.05 else ''),
                             speed_basis + (' ' + LET_OFF_SEEN[cid] if off and cid in LET_OFF_SEEN else
                                            LET_OFF_BASIS if off else ''),
                             seen_so + (' Also matching: %s.' % others if others else ''))),
            })
            if c['spline_id'] in LINES:
                record['lines'] = [{'event': event, 'text_ids': ids}
                                   for event, ids in sorted(LINES[c['spline_id']].items())]
            routes.append(record)
            continue
        dest = designed_goal(goals)
        height = height if dest else None
        points = designed_points(at, dest[2], height) if height else None
        if report:
            print('   no spline; designed toward %s: %s' % (dest and dest[0], 'ok' if points else 'no terrain'))
        if not points:
            continue
        record.update({
            'points': [[r(v, 1) for v in p] for p in points],
            'destination': [r(v) for v in dest[2]],
            'destination_yaw': r(heading(points[-2], points[-1]) if len(points) > 1 else 0.0, 4),
            **route_speed(t, cid, points, height)[0],
            'provenance': 'guess',
            'basis': ('No unused Spline2 runs from the vehicle to where its quest goes: a designed line to %s '
                      '(WorldLocation2 %d), %.0f m, %d m above the highest terrain within %d m (rule `designed`). '
                      'A capture of the retail ride would settle it.'
                      % (dest[0], dest[1], h(at, dest[2]), CRUISE, CLEARANCE)),
        })
        routes.append(record)
    routes += questless(t)
    routes += tours(t)
    routes += sent_off(t, lambda world: terrain_for(world, terrain_dir, worlds))
    routes += taken_in_air(t, spawned, {cid for cid, _world in boarded_from})
    routes += after_scene(t)
    routes += recorded_in_air(t)
    routes.sort(key=lambda route: (route['creature_id'], route['world_id']))
    return {
        '_comment': ('The route each quest vehicle flies with its rider (BezgelorWorld.VehicleRoutes): generated by '
                     'tools/vehicle_routes/generate.py from the client tables, the spawns and the terrain (the rules '
                     'are in its docstring). `spline_ids`: the Spline2 the vehicle follows; `points`: a designed path '
                     'instead; `destination`: where the rider is set down, facing `destination_yaw`; '
                     '`let_off_event`: the spline\'s numbered node where the rider is let off in the air, over `destination`; `at`: the '
                     'vehicle the route starts from; `taken_in_air`: no such vehicle stands anywhere, a script puts the '
                     'player in it there, in the air; `hover_ms`: how long it stands in the air at its spline\'s end before it lets the '
                     'rider off over `destination`; `passenger_spell4_id`: the spell the rider has on the way; `speed`: one measured on a recording, else the vehicle model\'s own (runLand on the `ground`, '
                     'runAir in the air), else the taxi speed; `lines`: the LocalizedText ids the vehicle says at the '
                     'spline\'s numbered nodes (Spline2Node eventId). Flown with the taxi\'s takeoff and landing '
                     '(docs/design/designed-values.md, "Quest vehicles fly a route").'),
        'vehicle_routes': routes,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--data')
    parser.add_argument('--terrain', default=os.environ.get('BEZGELOR_TERRAIN_DIR') or os.path.join(DATA_HOME, 'terrain'))
    parser.add_argument('--out', default=OUT)
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--report', action='store_true')
    args = parser.parse_args()

    d = data_dir(args.data)
    if not os.path.exists(os.path.join(d, 'Spline2.json')):
        print('no client tables in %s' % d, file=sys.stderr)
        sys.exit(2)

    text = json.dumps(build(d, args.terrain, args.report), indent=1) + '\n'
    if args.check:
        current = open(args.out, encoding='utf8').read() if os.path.exists(args.out) else ''
        if current != text:
            print('%s is stale: run tools/vehicle_routes/generate.py' % os.path.relpath(args.out, ROOT), file=sys.stderr)
            sys.exit(1)
        return
    if not args.report:
        with open(args.out, 'w', encoding='utf8') as f:
            f.write(text)
        print('wrote %s (%d routes)' % (os.path.relpath(args.out, ROOT), len(json.loads(text)['vehicle_routes'])))


if __name__ == '__main__':
    main()
