"""The public events of the Malgrave Trail as playable data (Level 2): the intro, the 20 destinations, the three ships, the road events and the camp fire.

An event here is a chain of steps (objectives that become active together), the creatures each step brings, and what credits each
objective (a kill, an activation, a conversation, a presence). The objectives, counts, failure times and texts are the client's
(PublicEventObjective rows, derived); which creatures serve an objective is read from the objective texts, the creature table's
descriptions ("<name> - Malgrave Adventure - Settler 1": the setpiece of a Path's trail) and the archived Jabbithole pages (reference);
the places are the objectives' WorldLocation2 anchors where they have one and points on rings round the destination's anchor where they
do not (guess); the order of the steps follows the objective texts and, where known, the guide ([WOA], reference).
What an event gives or costs the caravan (`gain`, `ok`, `bad`) is designed (guess).
Written into instances/malgrave-trail.json (`adventure`, `spawns`) and public_event_dungeons.json.
"""
from malgrave_common import *  # noqa: F401,F403
from malgrave_common import A, off, ring, lerp, ids, nv, N, V, vet_of, both, WOA  # noqa: E402

# the vote 2 start: Thirsty Creek, where the caravan forms (WorldLocation2 15846, 15733, 15735, 15759 are its places)
T_STORY, T_KURG, T_INN, T_TOWN = A(15846), A(15733), A(15735), A(15759)

BASIS_STD = ('Objectives, counts and failure times: PublicEventObjective rows (derived). Creatures: Creature2 rows named for the setpiece of the trail '
             '(derived: "<name> - Malgrave Adventure - Settler 1" and so on) and the archived Jabbithole pages (reference). '
             'Order of the steps: the objective texts and ' + WOA + ' (reference). Places: ')

# Caravan Master Braithwait (the map script puts him and the kurg at each destination); Caravan Members of both factions
BRAITHWAIT = [33173, 53379]
MEMBERS_EXILE = list(range(19388, 19398))
MEMBERS_DOMINION = list(range(19398, 19408))
MEMBERS = MEMBERS_EXILE + MEMBERS_DOMINION

EVENTS = {}


def U(stage, cid, n, at, r=4.0, role='enemy', note=None, entry=None):
    """A unit group: `n` creatures of `cid` on a circle of `r` around `at`, arriving with step `stage` of the chain. `entry` is the unit's own
    entry of a checklist objective (types 4 and 18): the client offers a unit for one only while that entry is open."""
    return {'stage': stage, 'cid': cid, 'n': n, 'at': list(at), 'r': r, 'role': role, 'note': note, 'entry': entry}


def ev(eid, name, variants, credit=None, counts=None, enter=None, deadline=None, gain=None, ok=None, bad=None, notes='', relative=False, node=None, abilities=None):
    """variants: list of (label, chain, units). chain = [[objective ids], ...]; units = [U(...)]."""
    EVENTS[eid] = {'id': eid, 'name': name, 'variants': variants, 'credit': credit or {}, 'counts': counts or {}, 'enter': enter or [],
                   'deadline': deadline or {}, 'gain': gain or [], 'ok': ok or [], 'bad': bad or [], 'notes': notes, 'relative': relative, 'node': node, 'abilities': abilities or {}}


def kill(*cs, amount=None):
    d = {'kill': both(cs)}
    if amount:
        d['amount'] = amount
    return d


def activate(*cs, amount=None):
    d = {'activate': both(cs)}
    if amount:
        d['amount'] = amount
    return d


def interact(*cs):
    return {'interact': both(cs)}


def either(*credits):
    """One credit of several kinds: a unit that may be talked to or pressed for the same objective."""
    return {how: cs for c in credits for how, cs in c.items()}


def asked(*cs):
    """Somebody to ask or to find in an objective of type 5: the client offers no talk for that type, it casts the unit's own
    activate spell. A talk counts as well."""
    return either(interact(*cs), activate(*cs))


def res(resource, n):
    return ['resource', resource, n]


def members(n, reason='event'):
    return ['members', n, reason]


# Blisterbone Dreg of the adventure (Group Cluster / Solo rows named "Blisterbone <x> - Malgrave Adventure")
RAIDER, SKINNER, FREAK, PARIAH, MEATFIEND, JUNKER, RUNT = 19513, 19515, 19516, 19517, 19518, 19519, 19520
DREG = [RAIDER, SKINNER, FREAK, PARIAH, MEATFIEND, JUNKER, RUNT]
BLACKSUN = [19500, 19501, 19502, 19507, 19508, 19509, 19510, 19511]
SKYWING = [19522, 19523, 19524, 19525, 19526, 19527, 19528]
CHOMP = [32445, 32486, 33675, 33676, 33677, 33402, 33403]

# -- 56 Exodus (the intro) -----------------------------------------------------------------------------------------------------
ev(56, 'Exodus', [('the intro', [[70], [72], [69, 73, 74], [175], [186], [71]], [
    U(0, 33173, 0, T_STORY, 0, 'npc', 'Caravan Master Braithwait is put at each stop by the map script'),
    U(2, MEMBERS_EXILE[0], 4, off(T_TOWN, 6, 0), 8, 'survivor', 'Caravan Member (Exile): the survivors to rally (objective 69 counts 8, TG1951: faction 170 and 171 units)'),
    U(2, MEMBERS_DOMINION[0], 4, off(T_TOWN, -6, 4), 8, 'survivor', 'Caravan Member (Dominion): the survivors to rally'),
    U(2, MEMBERS_EXILE[1], 1, T_INN, 0, 'survivor', 'A survivor at the inn (objective 73: "Rally the Survivors around the Inn")'),
    U(2, MEMBERS_DOMINION[1], 1, off(T_KURG, 20, -40), 0, 'survivor', 'A survivor at the wrecked ship (objective 74), guarded by pirates'),
    U(2, 34583, 5, off(T_KURG, 20, -40), 9, 'enemy', 'Blisterbone Runt (the Intro Sequence row): the pirates of the wrecked ship'),
    U(4, 19918, 5, off(T_KURG, -8, 6), 7, 'object', 'Food Crate: a supply to load onto the kurg (objective 186 counts 15, TG2199)'),
    U(4, 19919, 5, off(T_KURG, 8, 6), 7, 'object', 'Water Barrel: a supply to load'),
    U(4, 19920, 5, off(T_KURG, 0, -8), 7, 'object', 'Feed Sack: a supply to load'),
])],
   credit={70: interact(*BRAITHWAIT), 175: interact(*BRAITHWAIT), 71: interact(*BRAITHWAIT), 69: interact(*MEMBERS), 73: interact(*MEMBERS), 74: interact(*MEMBERS),
           186: activate(19918, 19919, 19920)},
   counts={69: 8, 73: 1, 74: 1, 186: 15},
   gain=[{'objective': 186, 'resource': 'all', 'per': 2}],
   notes='The intro: hear Braithwait, rally eight survivors (at the town centre, the inn and the wrecked ship, where pirates attack), load fifteen supplies onto the kurg (each is 2 food, 2 water and 2 kurg feed for the road), and talk to him by the kurg.')

# -- Explorer 1: Granite Lake (103) -------------------------------------------------------------------------------------------------
GL = A(14230)
ev(103, 'Granite Lake', [('the ambush', [[15], [244]], [
    U(1, RAIDER, 6, GL, 16, 'enemy', 'Blisterbone Raider: the first wave'),
    U(1, MEATFIEND, 4, off(GL, 10, 0), 22, 'enemy', 'Blisterbone Meatfiend: the second wave'),
    U(1, JUNKER, 4, off(GL, -10, 0), 30, 'enemy', 'Blisterbone Junker: the third wave, at range'),
    U(1, PARIAH, 2, off(GL, 0, 12), 34, 'enemy', 'Blisterbone Pariah'),
    U(1, FREAK, 2, off(GL, 0, -12), 34, 'enemy', 'Blisterbone Freak'),
])],
   credit={15: interact(*BRAITHWAIT), 244: kill(*DREG)}, counts={244: 18},
   ok=[res('water', 12)], bad=[members(2, 'ambush')],
   notes='Survive the Blisterbone ambush (objective 244: "defeat all waves"): eighteen Dreg in three waves of distances. A lake with some water after a hard rain: 12 water.', node='granite_lake')

# -- Settler 1: Braithwait Ranch (101) --------------------------------------------------------------------------------------------
BR = A(14235)
BRR = A(49628)
BRG = A(42092)
ev(101, 'Braithwait Ranch', [('the ranch', [[20], [243, 247], [2262, 2263, 2264]], [
    U(1, 20388, 3, BRR, 10, 'npc', 'Roan: Braithwait\'s roan to defend (objective 243, DefendObjectiveUnit, TG2433)'),
    U(1, 20387, 6, off(BRR, 24, 0), 14, 'enemy', 'Sunfeather Bloodbeak (Settler 1): the predators that attack the roan (TG2433)'),
    U(1, 20389, 7, off(BRR, -10, 8), 14, 'object', 'Hay Bale (Settler 1): burning (objective 247: 7 to douse with a Fire Extinguisher, 33332)'),
    U(1, 35146, 5, off(BRR, 8, -14), 10, 'object', 'Small Fire (Settler 1): flavor of the blaze'),
    U(2, 53427, 1, BRG, 0, 'object', 'Salvaged Hay (objective 2262, TG8103): kurg feed'),
    U(2, 53425, 1, off(BRG, 4, 0), 0, 'object', 'Leftover Water (objective 2263, TG8102): water'),
    U(2, 53430, 1, off(BRG, -4, 0), 0, 'object', 'Butchered Roan Meat (objective 2264, TG8104): food'),
])],
   credit={20: interact(*BRAITHWAIT), 243: kill(20387), 247: activate(20389), 2262: activate(53427), 2263: activate(53425), 2264: activate(53430)},
   counts={243: 6, 247: 7, 2262: 1, 2263: 1, 2264: 1},
   gain=[{'objective': 2262, 'resource': 'feed', 'per': 25}, {'objective': 2263, 'resource': 'water', 'per': 25}, {'objective': 2264, 'resource': 'food', 'per': 25}],
   bad=[res('feed', -10)],
   notes='Defend the roan against six Bloodbeaks and douse seven burning hay bales, then gather what Braithwait salvaged: hay (kurg feed), water, roan meat (food), 25 each.', node='braithwait_ranch')

# -- Scientist 1: Greenleaf Ridge (102) --------------------------------------------------------------------------------------------
GR = A(14243)
ev(102, 'Greenleaf Ridge', [('the well', [[25], [246, 1528], [2279]], [
    U(1, 20412, 1, GR, 0, 'object', 'Abandoned Well (Scientist 1): the well that is pumped'),
    U(1, 20411, 10, off(GR, 0, 0), 14, 'object', 'Thumper (Scientist 1): each thump pumps water and calls the stemdragons (objective 1528 counts 25 units of water; here ten thumps of 2.5 units)'),
    U(1, 20413, 6, off(GR, 0, 0), 38, 'enemy', 'Thirsty Pricklevine: the stemdragons that the thumping attracts'),
    U(2, 19481, 3, off(GR, 14, 8), 12, 'enemy', 'Pricklevine Leafspike: the stemdragons left (objective 2279)'),
    U(2, 19493, 3, off(GR, -14, 8), 12, 'enemy', 'Pricklevine Rootbinder'),
])],
   credit={25: interact(*BRAITHWAIT), 1528: activate(20411), 2279: kill(20413, 19481, 19493)}, counts={1528: 10, 2279: 6},
   gain=[{'objective': 1528, 'resource': 'water', 'per': 3.5}],
   deadline={}, ok=[], bad=[members(1, 'event')],
   notes='Defend the well for 180 s (objective 246) while ten thumpers pump it (the table counts 25 units of water; here ten thumps of 2.5 units, 3.5 water each: 35 water) and the stemdragons come; then kill what is left.', node='greenleaf_ridge')

# -- Soldier 1: Nelly\'s Fill-\'Em-Up (48) ----------------------------------------------------------------------------------------------
NF = A(24985)
ev(48, "Nelly's Fill-'Em-Up", [('the hostages', [[30], [58, 982]], [
    U(1, 19735, 5, NF, 30, 'npc', 'Hostage (Soldier Setpiece 1): freed with Free Hostage (Spell4 28135, 1 s); objective 58 counts 10'),
    U(1, 19736, 5, off(NF, 4, 4), 30, 'npc', 'Hostage (female)'),
    U(1, RAIDER, 4, off(NF, 0, 0), 34, 'enemy', 'Blisterbone Raider: the guards'),
    U(1, JUNKER, 3, off(NF, 8, 8), 34, 'enemy', 'Blisterbone Junker'),
    U(1, MEATFIEND, 3, off(NF, -8, 8), 34, 'enemy', 'Blisterbone Meatfiend'),
])],
   credit={30: interact(*BRAITHWAIT), 58: activate(19735, 19736)}, counts={58: 10},
   deadline={1: 241000}, ok=[['buff', 'reinforced']], bad=[],
   notes='Free ten hostages from the Dreg before they are executed (objective 982, 240 s). Success brings reinforcements: armed riders (the caravan loses fewer members to attacks); failure none.', node='nellys')

# -- Explorer 2: Rusty\'s Scrapyard (33) ---------------------------------------------------------------------------------------------
RU = A(14231)
ev(33, "Rusty's Scrapyard", [('the moisture collectors', [[16], [40], [3262]], [
    U(1, 19702, 8, RU, 22, 'object', 'Scrap Pile (Explorer Setpiece 2): the scrap to scavenge (Carrying Pipe, Bucket, Wheel: Spell4 28101-28103)'),
    U(1, 19717, 4, off(RU, 0, 0), 14, 'object', 'Broken Well: a Moisture Collector to repair (objective 40 counts 4)'),
    U(1, 19763, 6, off(RU, 0, 0), 40, 'enemy', 'Scrapsting Pincher (Explorer 2): the scrapyard\'s vermin'),
])],
   credit={16: interact(*BRAITHWAIT), 40: activate(19717)}, counts={40: 4},
   gain=[{'objective': 40, 'resource': 'water', 'per': 8}],
   notes='Repair up to four Moisture Collectors (objective 40, 240 s) with scrap, then wait for them to gather water (3262, 240 s): 8 water for each one repaired.', node='rustys')

# -- Settler 2: Sunfeather Nesting Grounds (38) -----------------------------------------------------------------------------------
SF = A(14236)
ev(38, 'Sunfeather Nesting Grounds', [('the nests', [[21], [45]], [
    U(1, 20566, 8, SF, 24, 'object', 'Ravenok Egg (Settler 2): food (Stealing Eggs, Spell4 77243)'),
    U(1, 20571, 3, off(SF, 6, 6), 20, 'object', 'Ravenok Eggs (double)'),
    U(1, 20570, 8, off(SF, -6, 6), 28, 'object', 'Cactosponge (Settler 2): water'),
    U(1, 19478, 3, off(SF, 0, 0), 30, 'enemy', 'Sunfeather Bloodbeak: guards the nests'),
    U(1, 19480, 3, off(SF, 10, 10), 30, 'enemy', 'Sunfeather Bladeclaw'),
    U(1, 35468, 1, off(SF, -16, -10), 0, 'enemy', 'Sunfeather Eviscerator (Group Superior, 531,161 hp): the nest\'s guardian'),
])],
   credit={21: interact(*BRAITHWAIT), 45: activate(20566, 20571, 20570)}, counts={45: 14},
   gain=[{'objective': 45, 'resource': 'food', 'per': 3}, {'objective': 45, 'resource': 'water', 'per': 3}],
   notes='Collect food and water from the ravenok eggs and the cactosponges in 280 s (objective 45): 3 food and 3 water for each of fourteen things taken, from under the Bloodbeaks\' beaks.', node='sunfeather')

# -- Settler 3: Area 77 (35) ----------------------------------------------------------------------------------------------------
A77 = A(14237)
EMPLOYEES = [19643, 19644, 19645, 19646, 19647, 19648, 19649, 19650]
ev(35, 'Area 77', [('the thief', [[22], [4383, 42], [213]], [
    U(1, EMPLOYEES[0], 1, off(A77, 8, 0), 0, 'npc', 'Junior Water Technician: a Protostar employee to question', entry=0),
    U(1, EMPLOYEES[1], 1, off(A77, -8, 0), 0, 'npc', 'Junior Security Supervisor', entry=1),
    U(1, EMPLOYEES[2], 1, off(A77, 0, 8), 0, 'npc', 'Junior Transport Processor', entry=2),
    U(1, EMPLOYEES[3], 1, off(A77, 6, 6), 0, 'npc', 'Senior Water Processor', entry=3),
    U(1, EMPLOYEES[4], 1, off(A77, -6, 6), 0, 'npc', 'Senior Security Technician', entry=4),
    U(1, EMPLOYEES[5], 1, off(A77, 6, -6), 0, 'npc', 'Senior Transport Supervisor', entry=5),
    U(1, EMPLOYEES[6], 1, off(A77, -6, -6), 0, 'npc', 'Lead Water Supervisor', entry=6),
    U(1, EMPLOYEES[7], 1, off(A77, 0, -10), 0, 'npc', 'Lead Security Processor: the thief (Accuse, Spell4 28041, Settler 3)', entry=7),
    U(2, 19652, 1, off(A77, 10, 10), 0, 'npc', 'Site Manager (TG3923): hears the report (objective 213)'),
    U(0, 19662, 2, off(A77, 14, -14), 6, 'enemy', 'Securitybot (Settler 3): the site\'s guards'),
])],
   credit={22: interact(*BRAITHWAIT), 4383: interact(*EMPLOYEES), 42: asked(EMPLOYEES[7]), 213: interact(19652)}, counts={4383: 5, 42: 1},
   bad=[], ok=[res('food', 6), res('water', 6)], deadline={},
   notes='Question five Protostar employees (objective 4383), accuse the thief (42, 240 s), report to the Site Manager (213). Finding the thief halves the price of the Protostar ship to Seaview Plateau (votes 9 and 22).', node='area77')

# -- Scientist 2: Winged Fury Crest (36) --------------------------------------------------------------------------------------------
WF_ = A(14244)
ev(36, 'Winged Fury Crest', [('the teleporter', [[26], [43]], [
    U(1, 21161, 8, WF_, 26, 'object', 'Scrap Pile (Scientist Setpiece 2): search for parts (Field Focuser, Fuel Cell, Matter Converger: Spell4 28048-28050)'),
    U(1, 19669, 1, A(15594), 0, 'object', 'Teleporter Controls (Scientist 2): the controls to repair'),
    U(1, 20706, 3, off(WF_, 14, 10), 10, 'enemy', 'Pell Ritualist: the Pell who keep to themselves, until disturbed'),
    U(1, 20708, 1, off(WF_, -14, 10), 0, 'enemy', 'Pell Summoner'),
])],
   credit={26: interact(*BRAITHWAIT), 43: activate(21161)}, counts={43: 3},
   notes='Search the scrap piles for three parts of the Teleporter Controls in 240 s (objective 43). Repaired in time the teleporter is good (vote 12: up to 20 members to Seaview Plateau); too late it is rough (vote 13: 25 to Rumbling Fields, 15 to Seaview).', node='wfc')

# -- Soldier 2: Dusthaven (51) --------------------------------------------------------------------------------------------------------
DH = A(14250)
ev(51, 'Dusthaven', [('the marauders', [[31], [64]], [
    U(1, 19508, 3, DH, 30, 'enemy', 'Blacksun Wrecker'),
    U(1, 19509, 3, off(DH, 10, 10), 30, 'enemy', 'Blacksun Evoker'),
    U(1, 19510, 3, off(DH, -10, 10), 30, 'enemy', 'Blacksun Equalizer'),
    U(1, 19511, 2, off(DH, 0, -12), 30, 'enemy', 'Blacksun Pounder'),
    U(1, 19501, 2, off(DH, 14, -6), 26, 'enemy', 'Blacksun Destroyer'),
    U(1, 20945, 3, off(DH, 0, 0), 20, 'object', 'Damaged Still (Soldier 2): the stills to save (objective 861, optional)'),
    U(1, 21273, 2, off(DH, -16, -16), 6, 'object', 'Dead Dusthaven Settler (flavor)'),
])],
   credit={31: interact(*BRAITHWAIT), 64: kill(*BLACKSUN)}, counts={64: 13},
   ok=[res('food', 10), res('water', 10)], bad=[members(1, 'event')],
   notes='Eliminate groups of Blacksun Marauders (objective 64; the stills, objective 861, are optional and not built). The survivors share 10 food and 10 water. The abandoned ship to Sandyhive and Rumbling Fields is event 46.', node='dusthaven')

# -- Explorer 3: Brokenhorn Valley (34) ---------------------------------------------------------------------------------------------------
BH = A(14232)
SPIRITS = [53141, 53142, 53143, 53144, 53543, 53212, 53213, 53214]
ev(34, 'Brokenhorn Valley', [
    ('the transmitter', [[17], [41], [46]], [
        U(1, 53934, 1, off(BH, 12, 0), 0, 'npc', 'Clanlord Vezrek (Explorer 3): his body holds the transmitter (objective 41)'),
        U(2, 20700, 1, off(BH, -10, 6), 0, 'npc', 'Leraak (TG3894): the controller is given to him (objective 46)'),
        U(1, 53213, 3, off(BH, 6, 10), 14, 'enemy', 'Blisterbone Meatfiend Ghost (Explorer 3): the Dreg dead of the valley'),
        U(1, 20731, 1, off(BH, 0, -12), 0, 'object', 'Eldan Relic (Explorer 3)'),
    ]),
    ('the spirits', [[17], [2285], [2252], [2253], [2265]], [
        U(1, 53934, 1, off(BH, 12, 0), 0, 'npc', 'Clanlord Vezrek (Explorer 3): found on the battlefield (objective 2285)'),
        U(2, 53141, 2, off(BH, 8, 8), 16, 'enemy', 'Anguished Spirit (attacks players): the spirits of the Dreg (objective 2252 counts 4)'),
        U(2, 53212, 2, off(BH, -8, 8), 16, 'enemy', 'Blisterbone Raider Ghost'),
        U(3, 32687, 1, off(BH, 12, 0), 0, 'npc', 'Spirit of Clanlord Vezrek (TG8061): spoken to twice (objectives 2253 and 2265)'),
        U(3, 20700, 1, off(BH, -10, 6), 0, 'npc', 'Leraak'),
    ]),
],
   credit={17: interact(*BRAITHWAIT), 41: asked(53934), 46: interact(20700, 53251), 2285: asked(53934), 2252: kill(*SPIRITS), 2253: interact(32687, 53250), 2265: interact(32687, 53250)},
   counts={2252: 4, 2253: 1, 2265: 1},
   ok=[res('water', 8)], bad=[],
   notes='Two chains in the table (the transmitter for Leraak: objectives 41 and 46; the spirits of the battlefield: 2285, 2252, 2253, 2265). Either is played; the later ids (2252-2285) are the later revision.', node='brokenhorn')

# -- Soldier 3: Rumbling Fields (37) ---------------------------------------------------------------------------------------------------
RF = A(14245)
ev(37, 'Rumbling Fields', [('the chompacabras', [[27], [44]], [
    U(1, 32445, 2, RF, 32, 'enemy', 'Roving Chompacabra (x5): a pack leader'),
    U(1, 32486, 4, off(RF, 6, 6), 34, 'enemy', 'Roving Chompacabra (follower)'),
    U(1, 33675, 2, off(RF, -8, 6), 34, 'enemy', 'Roving Chompacabra (x3)'),
    U(1, 33676, 1, off(RF, 0, -10), 30, 'enemy', 'Roving Chompacabra (x2)'),
    U(1, 33677, 1, off(RF, 10, -8), 30, 'enemy', 'Roving Chompacabra (x1)'),
    U(1, 33095, 1, off(RF, -20, -20), 0, 'enemy', 'Sandmaw Alpha (Dagun Pack): the field\'s fauna'),
])],
   credit={27: interact(*BRAITHWAIT), 44: kill(*CHOMP)}, counts={44: 10},
   ok=[res('food', 8)], bad=[res('food', -12), res('feed', -12)],
   notes='Protect the kurg and the caravan from the chompacabras (objective 44): ten of them. If the caravan is eaten out of 12 food and 12 kurg feed there is nobody to blame.', node='rumbling')

# -- Scientist 3: Sandyhive (55) ----------------------------------------------------------------------------------------------------------
SH = A(14251)
ev(55, 'Sandyhive', [('the hive', [[32], [68, 4530]], [
    U(1, RAIDER, 6, off(SH, 18, 10), 12, 'enemy', 'Blisterbone Raider: stands in for the Blisterbone Torchers of objective 68 (that row is not in our tables)'),
    U(1, 20157, 3, SH, 20, 'object', 'Malgrave Hellrose: the hellfire flowers that anger the buzzbings'),
    U(1, 19472, 4, off(SH, -14, -8), 14, 'enemy', 'Sandyhive Swarmer (Scientist 3 row 20471): the hive'),
    U(1, 19454, 3, off(SH, -18, -6), 16, 'enemy', 'Sandyhive Doomsting'),
    U(1, 68168, 6, off(SH, 4, -16), 12, 'enemy', 'Angry Swarm (Soldier 3): swarms the caravan (objective 4530)'),
    U(1, 20488, 3, off(SH, -6, 14), 8, 'object', 'Small Honey Deposit (Scientist 3): food'),
])],
   credit={32: interact(*BRAITHWAIT), 68: kill(RAIDER), 4530: kill(68168)}, counts={68: 6, 4530: 6},
   ok=[res('food', 20)], bad=[members(1, 'swarm')],
   notes='Shut off the hellfire flowers (not built) and kill six Dreg torchbearers (objective 68); exterminate the angry swarm (4530). Honey: 20 food.', node='sandyhive')

# -- Explorer 4: Bonebreaker Village (50) ----------------------------------------------------------------------------------------------------
BB = A(14233)
BB_DEF = A(15319)
ev(50, 'Bonebreaker Village', [('the siege', [[18], [38], [39], [63], [824]], [
    U(1, 20701, 1, A(15341), 0, 'npc', 'Ikmeer, the Bonebreaker Clanlord (TG4320)'),
    U(1, 20700, 1, off(BB, 6, 6), 0, 'npc', 'Leraak (TG3894)'),
    U(3, 20588, 3, BB_DEF, 14, 'npc', 'Bonebreaker Destroyer (Explorer 4): the defenders'),
    U(3, 20597, 6, off(BB_DEF, 0, 0), 28, 'enemy', 'Blisterbone Raider (Explorer 4): the besiegers'),
    U(3, 20598, 3, off(BB_DEF, 8, 8), 28, 'enemy', 'Blisterbone Defiler (Pariah row)'),
    U(3, 20599, 4, off(BB_DEF, -8, 8), 28, 'enemy', 'Blisterbone Meatfiend'),
    U(3, 20600, 3, off(BB_DEF, 0, -10), 28, 'enemy', 'Blisterbone Junker'),
    U(3, 20714, 2, off(BB_DEF, 10, -10), 20, 'enemy', 'Blisterbone Sapper'),
    U(4, 19665, 1, BB_DEF, 0, 'boss', "Ob'mar (Dregg boss, TG9093): objective 824"),
])],
   credit={18: interact(*BRAITHWAIT), 38: interact(20701), 39: interact(*BRAITHWAIT), 63: kill(20597, 20598, 20599, 20600, 20714), 824: kill(19665)}, counts={63: 18, 824: 1},
   ok=[res('food', 15), res('water', 15)], bad=[members(2, 'event')],
   notes="Talk to Ikmeer, defend the village against eighteen Dreg and defeat Ob'mar. The Draken thank the caravan with 15 food and 15 water.", node='bonebreaker')

# -- Settler 4: Skywing Outpost (104) --------------------------------------------------------------------------------------------------------------
SO = A(14238)
SO_STORM = A(25125)
ev(104, 'Skywing Outpost', [('the storm', [[23], [800, 4472]], [
    U(1, 34427, 1, SO_STORM, 0, 'boss', 'Skywing Stormmother (Group Champion, TG4131): objective 800'),
    U(1, 19524, 2, off(SO_STORM, 8, 4), 8, 'enemy', 'Skywing Stormcaller'),
    U(1, 19525, 3, off(SO_STORM, -8, 4), 8, 'enemy', 'Skywing Cloudsinger'),
    U(1, 19522, 2, off(SO_STORM, 0, -10), 8, 'enemy', 'Skywing Conqueror'),
    U(1, 19527, 3, off(SO_STORM, 12, -8), 10, 'enemy', 'Skywing Vanquisher'),
    U(1, 32908, 1, off(SO, 30, 0), 0, 'object', 'Violent Storm (Settler 4): the brewing lightning storm (objective 4472, 346 s)'),
    U(1, 20766, 3, off(SO, -20, 12), 8, 'object', 'Skywing Supply Cache: the outpost\'s supplies'),
])],
   credit={23: interact(*BRAITHWAIT), 800: kill(34427)}, counts={800: 1},
   deadline={1: 347000}, ok=[res('food', 12), res('feed', 12)], bad=[members(2, 'event')],
   notes="Defeat the Skywing Stormmother before the lightning storm breaks (objective 4472, 346 s: the storm is the deadline). The 'Find and defeat Ob'mar' objective (245) is not played here: Ob'mar is at Bonebreaker Village (824).", node='skywing_outpost')

# -- Explorer 5: Sunstorm Village (41) --------------------------------------------------------------------------------------------------------
SS = A(14234)
ev(41, 'Sunstorm Village', [
    ('aid Clan Sunstorm', [[19], [65], [51]], [
        U(1, 20940, 1, off(SS, 8, 0), 0, 'npc', 'Sunstorm Emissary (Explorer 5)'),
        U(1, 33293, 10, SS, 26, 'enemy', 'Bonebreaker Warmonger (Disguise): the Bonebreakers who came for the old score (objective 65 counts 10)'),
        U(1, 20918, 3, off(SS, -10, 6), 10, 'npc', 'Sunstorm Blademaster (the clan the group aids)'),
    ]),
    ('aid Clan Bonebreaker', [[19], [50], [51]], [
        U(1, 20941, 1, off(SS, 8, 0), 0, 'npc', 'Bonebreaker Emissary (Explorer 5)'),
        U(1, 33294, 10, SS, 26, 'enemy', 'Sunstorm Warmonger (Disguise): the Sunstorm clan (objective 50 counts 10)'),
        U(1, 20919, 3, off(SS, -10, 6), 10, 'npc', 'Sunstorm Savager'),
    ]),
],
   credit={19: interact(*BRAITHWAIT), 51: interact(*BRAITHWAIT), 65: kill(33293), 50: kill(33294)}, counts={65: 10, 50: 10},
   ok=[res('water', 15), res('food', 15), res('feed', 15)], bad=[],
   notes='Vote 23 asks which clan the group aids; option 0 (Sunstorm) kills the Bonebreaker warmongers (65), option 1 the Sunstorm warmongers (50). The winners give 15 of each resource. Last stage of the Explorer trail.', node='sunstorm')

# -- Settler 5: Skywing Village (79) ------------------------------------------------------------------------------------------------------------
SV = A(14242)
ev(79, 'Skywing Village', [('the onslaught', [[24], [954], [174]], [
    U(1, 34285, 1, off(SV, 6, 0), 0, 'npc', 'Sparrek Cloudborn (Settler 5, TG4107): the Falkrin leader, who summons the stormcallers'),
    U(2, 19522, 4, SV, 28, 'enemy', 'Skywing Conqueror'),
    U(2, 19523, 2, off(SV, 10, 10), 28, 'enemy', 'Skywing Juggernaut'),
    U(2, 19524, 3, off(SV, -10, 10), 30, 'enemy', 'Skywing Stormcaller'),
    U(2, 19525, 3, off(SV, 0, -12), 30, 'enemy', 'Skywing Cloudsinger'),
    U(2, 19526, 3, off(SV, 14, -4), 30, 'enemy', 'Skywing Mauler'),
    U(2, 19528, 3, off(SV, -14, -4), 30, 'enemy', 'Skywing Butcher'),
])],
   credit={24: interact(*BRAITHWAIT), 954: interact(34285), 174: kill(*SKYWING)}, counts={174: 18},
   ok=[res('food', 20), res('feed', 20)], bad=[members(3, 'event')],
   notes="Talk to the Falkrin leader (954), survive the Skywing Murgh onslaught (174: eighteen). The village is rich in supplies: 20 food and 20 kurg feed. Last stage of the Settler trail.", node='skywing_village')

# -- Scientist 4: Seaview Plateau (77) ------------------------------------------------------------------------------------------------------------
SV4 = A(14246)
ev(77, 'Seaview Plateau', [('the Elemental Horror', [[28], [172]], [
    U(1, 20706, 3, off(SV4, 14, 6), 8, 'enemy', 'Pell Ritualist (Scientist SetPiece 4): the summoners'),
    U(1, 20708, 1, off(SV4, 18, 0), 0, 'enemy', 'Pell Summoner'),
    U(1, 20584, 1, SV4, 0, 'boss', 'Elemental Horror (Scientist Setpiece 4, TG3768): objective 172'),
    U(1, 21435, 2, off(SV4, -16, 8), 4, 'object', 'Pell Summoner (flavor)'),
])],
   credit={28: interact(*BRAITHWAIT), 172: kill(20584)}, counts={172: 1},
   ok=[res('water', 10)], bad=[members(2, 'event')],
   notes='A Pell summoning on the plateau brings the Elemental Horror (objective 172); it splits into minor horrors (Elemental Split).', node='seaview')

# -- Soldier 4: Blisterbone Staging Grounds (82) --------------------------------------------------------------------------------------------------
BS = A(14252)
ev(82, 'Blisterbone Staging Grounds', [('the staging grounds', [[33], [180], [880], [181], [997]], [
    U(1, 21398, 6, BS, 30, 'object', 'Blisterbone Munitions Cache (Soldier 4): the weapons caches to destroy (objective 180 counts 6, TG2189)'),
    U(1, RAIDER, 6, off(BS, 8, 8), 30, 'enemy', 'Blisterbone Raider'),
    U(1, JUNKER, 3, off(BS, -8, 8), 30, 'enemy', 'Blisterbone Junker (Mortar Barrage)'),
    U(1, PARIAH, 3, off(BS, 0, -12), 30, 'enemy', 'Blisterbone Pariah'),
    U(2, 33842, 1, A(27359), 0, 'object', 'Blisterbone Drum (Soldier 4, TG4038): beaten to call out the Dreglord (objective 880)'),
    U(3, 19818, 1, A(26230), 0, 'boss', 'Blisterbone Dreglord (Group Superior, TG2195): objective 181'),
    U(3, 33073, 3, off(A(26230), 10, 6), 8, 'enemy', 'Warthide (Blisterbone, Group Solo): the Dreglord\'s guard'),
])],
   credit={33: interact(*BRAITHWAIT), 180: activate(21398), 880: activate(33842), 181: kill(19818), 997: interact(*BRAITHWAIT)}, counts={180: 6, 880: 1, 181: 1},
   ok=[res('feed', 10)], bad=[members(2, 'event')],
   notes='Destroy six weapons caches, call out the Dreglord at the drum and kill him, then speak to Braithwait (997).', node='blisterbone')

# -- Scientist 5: Clunk\'s Scrap-O-Teria (40) ----------------------------------------------------------------------------------------------------------
CK = A(14247)
ev(40, "Clunk's Scrap-O-Teria", [('the defense', [[29], [47], [858]], [
    U(1, 19946, 1, CK, 0, 'npc', 'Freebot Clunk (Scientist 5)'),
    U(1, 33798, 6, off(CK, 0, 0), 14, 'object', 'Scrap-O-Teria Freebot: stationed with Leading Freebot (Spell4 28180)'),
    U(1, 19863, 3, off(CK, 10, 6), 12, 'object', 'Blaster Turret Crate (Scientist 5): a turret to place (Carrying Turret, Spell4 28167)'),
    U(1, 19864, 4, off(CK, -10, 6), 12, 'object', 'Proximity Mine (Scientist 5): a mine to lay (Place Defenses, Spell4 70579)'),
    U(2, 19774, 4, CK, 40, 'enemy', 'Blisterbone Meatfiend (Scientist 5): the first waves'),
    U(2, 19775, 4, off(CK, 8, 8), 40, 'enemy', 'Blisterbone Runt'),
    U(2, 19776, 3, off(CK, -8, 8), 44, 'enemy', 'Blisterbone Junker'),
    U(2, 19777, 3, off(CK, 0, -12), 44, 'enemy', 'Blisterbone Freak'),
    U(2, 19778, 2, off(CK, 12, -10), 40, 'enemy', 'Freebot Basher (a defector)'),
])],
   credit={29: interact(*BRAITHWAIT), 47: activate(19863, 19864), 858: kill(19774, 19775, 19776, 19777, 19778)}, counts={47: 6, 858: 16},
   deadline={}, ok=[res('food', 15), res('water', 15), res('feed', 15)], bad=[members(2, 'event')],
   notes="Station Freebots, turrets and mines (objective 47, 120 s), then defend Clunk and the Freebots from the waves of Dreg (858). The Scrap-O-Teria's stock, for the last leg: 15 of each. Last stage of the Scientist trail.", node='clunks')

# -- Soldier 5: Uboshwa (54) ------------------------------------------------------------------------------------------------------------------------
UB = A(13667)
UB_FIGHT = A(14253)
ev(54, 'Uboshwa', [('the Bash Brothers', [[34], [67]], [
    U(1, 19509, 3, UB_FIGHT, 18, 'enemy', 'Blacksun Evoker: the marauders\' waves'),
    U(1, 19510, 3, off(UB_FIGHT, 6, 6), 22, 'enemy', 'Blacksun Equalizer'),
    U(1, 19508, 2, off(UB_FIGHT, -6, 6), 22, 'enemy', 'Blacksun Wrecker'),
    U(1, 19511, 2, off(UB_FIGHT, 0, -8), 22, 'enemy', 'Blacksun Pounder'),
    U(1, 20809, 4, UB, 10, 'npc', 'Lopp Villager: the village to save'),
    U(1, 20828, 1, off(UB_FIGHT, 30, -12), 0, 'boss', 'Gurk, one of the Blacksun Bash Brothers (Soldier SP4 Boss)'),
    U(1, 20814, 1, off(UB_FIGHT, 36, -4), 0, 'boss', 'Murk, the other (Soldier SP4 Boss)'),
])],
   credit={34: interact(*BRAITHWAIT), 67: kill(19509, 19510, 19508, 19511, 20828, 20814)}, counts={67: 12},
   ok=[res('food', 15), res('water', 15)], bad=[members(3, 'event')],
   notes="Save the Lopp village from the Blacksun Marauders (objective 67): ten of them, then Gurk and Murk. The village lets the caravan rest and resupply before the last leg; the Marauder ship to Fort Westwatch is event 47. Last stage of the Soldier trail.", node='uboshwa')

# -- the ships (45, 46, 47) ----------------------------------------------------------------------------------------------------------------------------
ev(45, 'The Flight to Seaview Plateau', [('the Protostar ship', [[57]], [
    U(0, 35822, 1, A(15595), 0, 'object', 'Protostar Ship (dummy taxi)'),
    U(0, 35823, 1, off(A(15595), 6, 0), 0, 'object', 'Protostar Ship Gangplank'),
    U(0, 35679, 1, off(A(15595), 8, 4), 0, 'npc', 'Transport Pilot'),
])], enter=[57], deadline={0: 30000},
   notes='Everyone gathers at the Protostar ship (objective 57); it leaves after 30 s and whoever is not on board walks (the Reloaded fix, [RL], reference).')
ev(46, 'The Flight to Safety (Dusthaven)', [('the abandoned ship', [[56]], [
    U(0, 35685, 1, A(15596), 0, 'object', 'Abandoned Transport (Scientist 3, crashed ship)'),
])], enter=[56], deadline={0: 90000},
   notes='Gather at the abandoned ship (objective 56). The deadline is designed (guess): the retail event had none in the table.')
ev(47, 'The Flight to Safety (Uboshwa)', [('the Marauder ship', [[55]], [
    U(0, 35787, 1, A(15597), 0, 'object', 'Blacksun Transport (the Marauder ship)'),
    U(0, 21018, 1, off(A(15597), 4, 4), 0, 'object', 'Gather Point (Soldier 5)'),
])], enter=[55], deadline={0: 90000},
   notes='Gather at the Marauder ship (objective 55); the ship takes the caravan to Fort Westwatch (Reloaded: directly, [RL], reference). The deadline is designed (guess).')

# -- the road events (relative: the creatures come where the caravan stops) --------------------------------------------------------------------------
Z = [0.0, 0.0, 0.0]
ev(513, 'Ambushed!', [('the ambushers', [[2248]], [
    U(0, PARIAH, 2, Z, 14, 'enemy', 'Blisterbone Pariah (the ambush pack of the event page, [JH] ambushed-513)'),
    U(0, MEATFIEND, 2, Z, 18, 'enemy', 'Blisterbone Meatfiend'),
    U(0, JUNKER, 2, Z, 22, 'enemy', 'Blisterbone Junker'),
    U(0, RUNT, 1, Z, 16, 'enemy', 'Blisterbone Runt'),
    U(0, RAIDER, 1, Z, 12, 'enemy', 'Blisterbone Raider'),
])], credit={2248: kill(*DREG)}, counts={2248: 8}, deadline={0: 150000}, bad=[members(3, 'ambush')], relative=True,
   notes='Kill eight Dreg ambushers attacking the caravan members; they pick off three members in 150 s.')
ev(514, 'Chompacabra Attack!', [('the chompacabras', [[2249]], [
    U(0, 33675, 3, Z, 16, 'enemy', 'Roving Chompacabra (x3)'),
    U(0, 33676, 3, Z, 22, 'enemy', 'Roving Chompacabra (x2)'),
    U(0, 33677, 3, Z, 26, 'enemy', 'Roving Chompacabra (x1)'),
])], credit={2249: kill(*CHOMP)}, counts={2249: 9}, deadline={0: 150000}, bad=[res('food', -15), res('feed', -15)], relative=True,
   notes='Three waves of chompacabras go for the caravan\'s supplies: nine of them; left alone they eat 15 food and 15 kurg feed.')
ev(515, 'Supply Thief!', [('the thief', [[2250]], [U(0, 53153, 1, Z, 24, 'enemy', 'Supply Thief (53153): makes off with the caravan supplies')])],
   credit={2250: kill(53153)}, counts={2250: 1}, deadline={0: 45000}, bad=[res('food', -10), res('water', -10), res('feed', -10)], relative=True,
   notes='Catch the Supply Thief in 45 s (objective 2250) or lose 10 of each resource.')
ev(219, 'Lost Caravan Member', [('the lost member', [[795]], [U(0, 53302, 1, Z, 60, 'npc', 'Starved Caravan Member (the lost one; Lost Caravan Member Signal Ping, Spell4 35904)')])],
   credit={795: interact(53302, 53303, 53304)}, counts={795: 1}, deadline={0: 60000}, bad=[members(1, 'event')], relative=True,
   notes='Find the lost caravan member in 60 s (objective 795) or lose him.')
ev(28, 'Gorgefly Swarm', [('the swarm', [[35]], [U(0, 19296, 8, Z, 10, 'enemy', 'Desert Drone: the swarm on the kurg (the gorgeflies of the text have no row)')])],
   credit={35: kill(19296)}, counts={35: 8}, deadline={0: 100000}, bad=[res('feed', -15)], relative=True,
   notes='Exterminate the bugs swarming the kurg (objective 35: Bug Bombs, 20155); left alone they foul 15 kurg feed.')
ev(29, 'Flux Outbreak', [('the outbreak', [[36]], [U(0, 19388, 4, Z, 8, 'npc', 'Caravan Member: an infected one (cured by a Medical Grenade, 20154; objective 36)')])],
   abilities={36: {'spell4_id': 35834, 'creatures': [19388], 'once_per_unit': True}}, counts={36: 4}, deadline={0: 100000}, bad=[members(2, 'disease')], relative=True,
   notes='Cure four infected caravan members (objective 36) in 100 s or lose two.')
ev(220, 'Hunting', [('the hunt', [[796]], [
    U(0, 19295, 6, Z, 30, 'enemy', 'Fat Jabbit: the hunt for food (Hunting, 150 s)'),
    U(0, 19616, 2, Z, 34, 'enemy', 'Stray Oxian'), U(0, 19298, 2, Z, 34, 'enemy', 'Sand Runner'), U(0, 19687, 2, Z, 30, 'enemy', 'Malgrave Sand Pincher')])],
   credit={796: kill(19295, 19616, 19298, 19687)}, counts={796: 12}, gain=[{'objective': 796, 'resource': 'food', 'per': 3}], relative=True,
   notes='Hunt the local fauna for food (objective 796, 150 s): 3 food for each of twelve animals. (Rotten meat on the ground is veteran only and not built.)')
ev(234, 'Dropped Supplies', [('the supplies', [[849]], [
    U(0, 19918, 2, Z, 12, 'object', 'Food Crate (Dropped Supplies)'), U(0, 19919, 2, Z, 14, 'object', 'Water Barrel'), U(0, 19920, 2, Z, 16, 'object', 'Feed Sack')])],
   credit={849: activate(19918, 19919, 19920)}, counts={849: 6}, deadline={0: 60000}, gain=[{'objective': 849, 'resource': 'all', 'per': 2}], relative=True,
   notes='Recover the dropped supplies in 60 s (objective 849): six, each 2 food, 2 water and 2 kurg feed.')
ev(239, 'Extinguish Fire in Your Camp', [('the fire', [[950]], [
    U(0, 35786, 5, Z, 8, 'object', 'Small Fire'), U(0, 20149, 1, Z, 4, 'object', 'Big Fire'), U(0, 20211, 1, Z, 10, 'object', 'Fire Extinguisher')])],
   abilities={950: {'spell4_id': 39073, 'creatures': [35786, 20149], 'once_per_unit': True}}, counts={950: 6}, deadline={0: 75000}, bad=[members(1, 'fire'), res('food', -10)], relative=True,
   notes='Put out the fires and burning caravan members with the Fire Extinguisher (objective 950) in 75 s or lose a member and 10 food.')
