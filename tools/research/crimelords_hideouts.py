"""The gangs' hideouts of the Crimelords of Whitevale: the Meatlocker, the Void's Fury, Sub-Basement 101 and the Holding Cells.

Each is an interior of the same world (1323), 430 to 920 m from its door, and the client has all of it: a teleporter pad outside and one
inside (Map props 2461577 to 2461584, each under a WorldLocation2), the place of the captive, one spline from there to the pad inside that
nothing else uses, and arrows along that way (QuestDirection 585 to 599). The pads work by `eldan_teleporters.json` (`crimelords-*`); this
module places the units: the pads' names, the three doors that stand in the way, and who attacks an escort.
"""
from crimelords_common import A, ids, vet_of

GENERIC_EXIT = 45167   # "Teleport Pad - Generic Micro Exit - AdvWhitevale (Teleporter)"
# key: name, pad outside (WorldLocation2, its unit, map prop, place, yaw), pad inside (the same), the captive's place, the way out
# (Spline2), where the captive is spoken to outside.
HIDEOUTS = {
    'meatlocker': {'name': 'the Meatlocker', 'gang': 'darkspur', 'captive': 30739, 'spline': 11654, 'talk': 30745,
                   'out': (18197, 38961, 2461582, [4511.298, -876.64, -930.352], -172.87),
                   'in': (18198, GENERIC_EXIT, 2461581, [4826.869, -908.52, -1294.761], -165.93)},
    'void': {'name': "the Void's Fury", 'gang': 'redmoon', 'captive': 30740, 'spline': 11655, 'talk': 30746,
             'out': (18202, 38962, 2461584, [4412.97, -939.684, -518.643], 144.56),
             'in': (18200, GENERIC_EXIT, 2461583, [5052.971, -1024.887, -1172.646], -176.44)},
    'basement': {'name': 'Sub-Basement 101', 'gang': 'protostar', 'captive': 30741, 'spline': 11656, 'talk': 30747,
                 'out': (18201, 38963, 2461578, [4870.923, -933.973, -570.565], -161.68),
                 'in': (18199, GENERIC_EXIT, 2461577, [5004.094, -958.336, -1303.528], -180.0)},
    'cells': {'name': 'the Holding Cells', 'gang': None, 'captive': 32017, 'spline': 11952, 'talk': 32044,
              'out': (32003, 39855, 2461580, [4565.891, -884.211, -894.976], 137.9),
              'in': (32004, GENERIC_EXIT, 2461579, [4961.646, -998.273, -1016.388], -180.0)},
}

# The client keeps a door prop shut until a door unit bound to it says open. Three stand between a pad inside and the places behind them
# (walked on the client's own geometry, tools/placement_check/room_walk.py): 39677 "Shiphand Door - Can Open - Whitevale Adventure" is the
# adventure's own unit with the props' model.
DOOR_UNIT, DOOR_DISPLAY = 39677, 24764
DOORS = [
    ('void', 51445120577630, [4891.328, -1024.674, -1168.007], 91.82, 'between the deck and the cabins, at the arrow of WorldLocation2 38499'),
    ('basement', 2364454, [4869.389, -963.234, -1266.497], -180.0, 'of the conference hall, beside the Emergency Door Release (WorldLocation2 37692)'),
    ('basement', 2364494, [4902.065, -955.611, -1303.57], -90.0, "of the vice president's office (WorldLocation2 31838)"),
]

# The escorts. `ambush`: where attackers come as the freed person gets near (the client's arrows on the way), a stretch of floor each.
AMBUSH = {
    'meatlocker': [([4683.0, -907.6, -1266.0], 3), ([4720.7, -910.7, -1311.8], 3), ([4773.0, -911.2, -1294.0], 4)],
    'void': [([4848.0, -1021.7, -1150.0], 3), ([4931.7, -1024.7, -1169.3], 3), ([5019.5, -1024.7, -1171.5], 4)],
    'basement': [([4869.2, -963.4, -1268.0], 3), ([4924.0, -958.5, -1273.0], 3), ([4969.0, -958.3, -1304.0], 4)],
}
# An attacker row of each gang, normal and veteran pairs are the generator's.
RAIDER = {'darkspur': 23807, 'redmoon': 23840, 'protostar': 23823}


def inside(key):
    return A(HIDEOUTS[key]['in'][0])


def escort(key, unit, objectives, waves, foes=(), gate=None):
    """The `escort` of a variant: `unit` walks the hideout's way out; reaching the pad fulfils `objectives` (the first is failed when the
    unit dies); `waves` are `[place, creature, count]`; `foes` are creatures of the step itself that hold the unit up too; `gate` opens."""
    h = HIDEOUTS[key]
    e = {'unit': rows(unit), 'spline': h['spline'], 'to': list(inside(key)), 'objectives': list(objectives),
         'waves': [{'at': list(at), 'creature_id': ids(cid), 'count': n} for at, cid, n in waves], 'foes': [r for f in foes for r in rows(f)]}
    if gate:
        e['gate'] = gate
    return e


def rows(cid):
    return [r for r in (cid, vet_of(cid)) if r]


def hostage_escort(key, unit, objective, captors):
    gang = HIDEOUTS[key]['gang']
    return escort(key, unit, [objective], [(at, RAIDER[gang], n) for at, n in AMBUSH[key]], foes=captors)
