"""The 43 public events of the Crimelords of Whitevale adventure as playable data (Level 2).

An event here is a chain of steps (objectives that become active together), the creatures each step brings, and what credits each
objective (a kill, an activation, a conversation, a presence). The objectives, counts, failure times and texts are the client's
(PublicEventObjective rows, derived); which creatures serve an objective is read from the objective texts and the creature table's
`PE<n>` descriptions (derived); the places are the objectives' WorldLocation2 anchors where they have one, and points on the route
between anchors where they do not (guess); the order of the steps follows the texts and, where known, the walkthrough (reference, [WOA]).
Written into instances/crimelords-of-whitevale.json (`adventure`, `spawns`) and public_event_dungeons.json.
"""
from crimelords_common import *  # noqa: F401,F403
from crimelords_common import A, off, ring, lerp, ids, nv, N, V, vet_of  # noqa: E402
from crimelords_hideouts import HIDEOUTS, escort, hostage_escort, inside  # noqa: E402

NULL = A(18018)      # the Null Point / Geargrinder headquarters: the hub
CLUB = A(32286)      # the Blood Scions Clubhouse
BASIS_STD = ('Objectives, counts and failure times: PublicEventObjective rows (derived). Creatures: Creature2 rows named for the event (derived). '
             'Order of the steps: the objective texts and ' + WOA + ' (reference). Places: ')


def both(cs):
    out = []
    for c in cs:
        out.append(c)
        v = vet_of(c)
        if v:
            out.append(v)
    return out


def U(stage, cid, n, at, r=4.0, role='enemy', note=None, ids_=None, yaw=0.0, replaces=None):
    """A unit group: `n` creatures of `cid` (+ its veteran row) on a circle of `r` around `at`, arriving with step `stage` of the chain;
    `replaces`: the creature that leaves as they arrive (the same person's row for the step before)."""
    return {'stage': stage, 'cid': cid, 'n': n, 'at': list(at), 'r': r, 'role': role, 'note': note, 'ids': ids_, 'replaces': replaces}


# the districts of Thermock (no anchors: guess, points on rings around the hub)
DISTRICT = [off(NULL, 90, 40), off(NULL, -100, 60), off(NULL, 20, -110)]

EVENTS = {}
# Of the events that happen in a hideout: where an `enter` objective is reached when that is not its own WorldLocation2 ({objective: (place,
# metres)}), and the escort of each variant (`crimelords_hideouts.escort`).
AREAS, ESCORTS = {}, {}


def ev(eid, name, cat, variants, credit=None, counts=None, enter=None, gang=None, deadline=None, step_of=None, bonus=None, notes='', finish_last=True,
       timers=None, points=None, early_kills=None):
    """variants: list of (label, chain, units). chain = [[objective ids], ...]; units = [U(...)]."""
    EVENTS[eid] = {'id': eid, 'name': name, 'cat': cat, 'gang': gang, 'variants': variants, 'credit': credit or {}, 'counts': counts or {},
                   'enter': enter or [], 'deadline': deadline or {}, 'notes': notes, 'finish_last': finish_last, 'timers': timers or {},
                   'early_kills': early_kills or []}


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


GANGS = ('darkspur', 'redmoon', 'protostar')
# Gang trash by role (Creature2 normal rows; veteran rows are paired by the generator)
G_MINION = {'darkspur': 23805, 'redmoon': 23842, 'protostar': 23818}
G_GRUNT = {'darkspur': 23807, 'redmoon': 23840, 'protostar': 23823}
G_TOUGH = {'darkspur': 23806, 'redmoon': 23838, 'protostar': 23812}
G_ASSASSIN = {'darkspur': 24705, 'redmoon': 24756, 'protostar': 24757}
G_NEGOTIATOR = {'darkspur': 38330, 'redmoon': 38415, 'protostar': 38416}
G_NAME = {'darkspur': 'Darkspur', 'redmoon': 'Redmoon Marauders', 'protostar': 'Protostar'}

# -- 109 No Place Like Home (the intro) -----------------------------------------------------------------------------
SURV, RIC, BIKE = A(17450), A(17448), A(17512)
ev(109, 'No Place Like Home', 'intro',
   [('the intro', [[1396], [269], [270], [274, 307], [1404, 1405, 1406], [1485], [1407]], [
       U(0, 40297, 5, SURV, 10, 'survivor', 'Blood Scion Grunt (Exile): the survivors to check (objective 1396 counts 10; TG5163)'),
       U(0, 40514, 5, off(SURV, 6, 4), 10, 'survivor', 'Blood Scion Grunt (Dominion)'),
       U(2, 23782, 1, RIC, 0, 'npc', 'Ric Longshanks, who meets the Blood Scions in Thermock (objective 270)'),
       U(3, 23843, 1, NULL, 0, 'boss', 'Goonbot at the Geargrinder headquarters (objective 274)'),
       U(3, 23844, 2, off(NULL, 8, 6), 6, 'enemy', 'Grinder Gunbot: Goonbot\'s guards'),
       U(3, 23845, 2, off(NULL, -8, 6), 6, 'enemy', 'Grinder Smashbot: Goonbot\'s guards'),
       U(4, 40363, 1, A(32301), 0, 'object', 'Flammable Canister: scout the Redmoon Marauders (objective 1404, TG5183)'),
       U(4, 40372, 1, A(32302), 0, 'object', 'Darkspur Hoverbike: scout the Darkspur Cartel (1405, TG5182)'),
       U(4, 40369, 1, A(32303), 0, 'object', 'Map of Thermock: scout Protostar (1406, TG5185)'),
       U(5, 39707, 1, A(31607), 0, 'npc', 'Ric Longshanks (Protostar Ch.1 version, TG5115): follow him to the Null Point (1485), return to him (1407)'),
   ])],
   credit={1396: activate(40297, 40514), 270: interact(23782), 274: kill(23843), 1404: activate(40363), 1405: activate(40372), 1406: activate(40369),
           1485: interact(39707)},
   counts={1396: 10}, enter=[269, 307, 1407],
   notes='The intro: reach Thermock on the Hoverbikes (a turnstile, built as presence), meet Ric, defeat Goonbot, check ten survivors, scout the three gangs, return to Ric ([WOA], [JH]).')

# -- Criminal Enterprise ------------------------------------------------------------------------------------------------------
ev(111, 'Criminal Enterprise: Overclock', 'criminal',
   [(d[0], [[p], [s]], [U(0, 23695, 1, DISTRICT[i], 0, 'npc', 'Shady Character, who sells Overclock chips (%s)' % d[0]),
                         U(1, 23698, 6, off(DISTRICT[i], 20, 0), 14, 'object', 'Clockhead Freebot: a buyer (objective %d, TG2540)' % s)])
    for i, (d, p, s) in enumerate([(("Clocker's Corner",), 275, 1688), (('Downtown Thermock',), 1112, 1689), (('Synergy Park',), 1113, 1690)])],
   credit={275: interact(23695), 1112: interact(23695), 1113: interact(23695), 1688: activate(23698), 1689: activate(23698), 1690: activate(23698)},
   counts={1688: 6, 1689: 6, 1690: 6}, notes='Pick up Overclock from a Shady Character and sell it to six Clockhead Freebots in one of three districts.')

ev(112, 'Criminal Enterprise: Extortion', 'criminal',
   [(lab, [[m], [g]], [U(0, mc, 1, A(wl), 0, 'npc', 'a merchant to shake down (objective %d)' % m),
                       U(1, 24189, 9, off(A(wl), 6, 0), 10, 'object', 'Crate of Parts to break (objective %d: 25 goods, 150 s)' % g),
                       U(1, 24190, 8, off(A(wl), -6, 4), 10, 'object', 'Barrel of Fish'), U(1, 24191, 8, off(A(wl), 0, -8), 10, 'object', 'Container of Spices')])
    for lab, m, g, wl, mc in (('Merchant Andus', 306, 276, 17549, 24192), ('Merchant Zolo', 1117, 1119, 29851, 24193), ('Quartermaster Hillary', 1118, 1120, 29852, 24194))],
   credit={306: interact(24192), 1117: interact(24193), 1118: interact(24194), 276: kill(24189, 24190, 24191), 1119: kill(24189, 24190, 24191), 1120: kill(24189, 24190, 24191)},
   counts={276: 25, 1119: 25, 1120: 25}, notes='Shake down a merchant, then break 25 goods in 150 s.')

ev(113, 'Criminal Enterprise: Robbery', 'criminal',
   [('site %d' % (i + 1), [[o]], [U(0, 24306, 1, A(wl), 0, 'npc', 'Rollo the Fence, to whom the goods go (objective %d)' % o),
                                   U(0, 24302, 12, off(A(wl), 10, 0), 22, 'object', 'Crate of Valuables to steal and deliver (objective %d: 12)' % o)])
    for i, (o, wl) in enumerate([(277, 17955), (1051, 33408), (1052, 33407), (1095, 33406)])],
   credit={o: activate(24302) for o in (277, 1051, 1052, 1095)}, counts={277: 12, 1051: 12, 1052: 12, 1095: 12},
   notes='Steal twelve Crates of Valuables for Rollo the Fence. Carrying a crate is not built: activating one counts as delivering it (leftover).')

ev(114, 'Criminal Enterprise: Hoverbike Theft', 'criminal',
   [('route %d' % (i + 1), [[o]], [U(0, 24365, 6, A(wl), 12, 'object', 'Darkspur Hoverbike to steal (objective %d: 6 in 240 s)' % o)])
    for i, (o, wl) in enumerate([(278, 17550), (1121, 29857), (1122, 29858)])],
   credit={o: activate(24365) for o in (278, 1121, 1122)}, counts={278: 6, 1121: 6, 1122: 6},
   notes='Steal six Darkspur Hoverbikes in 240 s. Driving them to the shipping containers is not built: activating a bike counts as delivering it (leftover).')

ev(310, 'Criminal Enterprise: Arson', 'criminal',
   [(lab, [[o]], [U(0, 37816, 1, A(wl), 0, 'object', 'Burning Building (flavor)'),
                  U(0, 42212, 5, off(A(wl), 8, 0), 14, 'object', 'Crate (NCB Arson Target): set alight (objective %d: 90 percent in 240 s)' % o),
                  U(0, 42213, 5, off(A(wl), -8, 3), 14, 'object', 'Barrel (NCB Arson Target)'), U(0, 37842, 2, off(A(wl), 0, 12), 8, 'enemy', 'Cartel Firefighter')])
    for lab, o, wl in (('the Bar', 1149, 29891), ('the Club', 1150, 29892), ('Reclamation Alley', 1151, 29893))],
   credit={o: activate(42212, 42213) for o in (1149, 1150, 1151)}, counts={1149: 9, 1150: 9, 1151: 9},
   notes='Burn down a building in 240 s: each crate or barrel set alight is a ninth of it (Molotov Cocktail and Burning are the client\'s; the objective counts 90 percent, here nine things).')

ev(315, 'Criminal Enterprise: Intimidation', 'criminal',
   [('site %d' % (i + 1), [[o]], [U(0, 25379, 5, A(wl), 10, 'enemy', 'Redmoon Thug: rival gang members (objective %d, 210 s)' % o),
                                   U(0, 23847, 5, off(A(wl), 8, 8), 10, 'enemy', 'Thrasher Thug')])
    for i, (o, wl) in enumerate([(1157, 29919), (1158, 29921), (1159, 29918)])],
   credit={o: kill(25379, 23847) for o in (1157, 1158, 1159)}, counts={1157: 10, 1158: 10, 1159: 10}, notes='Kill ten rival gang members in 210 s.')

ev(317, 'Criminal Enterprise: Marking Territory', 'criminal',
   [('site %d' % (i + 1), [[o]], [U(0, 41426, 3, off(DISTRICT[i], 0, 0), 14, 'object', 'Blank Canvas to paint (objective %d: 3 in 210 s)' % o)])
    for i, o in enumerate((1165, 1166, 1167))],
   credit={o: activate(41426) for o in (1165, 1166, 1167)}, counts={1165: 3, 1166: 3, 1167: 3}, notes='Paint three Blank Canvases in 210 s.')

# -- War in the Streets ---------------------------------------------------------------------------------------------------------
def war_variants(builder):
    return [(G_NAME[g], ) + builder(g, i) for i, g in enumerate(GANGS)]

ASS_OBJ = {'darkspur': (1053, 1054, 1055), 'redmoon': (1056, 1057, 1058), 'protostar': (1059, 1060, 1061)}


def assassination(g, i):
    n, c, a = ASS_OBJ[g]
    base = DISTRICT[i]
    return ([[n, c], [a]], [U(0, G_NEGOTIATOR[g], 1, base, 0, 'enemy', 'the %s Negotiator (objective %d)' % (G_NAME[g], n)),
                              U(0, G_MINION[g], 3, off(base, 8, 0), 6, 'enemy', 'the couriers (objective %d: 3)' % c),
                              U(1, G_ASSASSIN[g], 1, off(base, 16, 6), 0, 'boss', 'the %s Assassin (objective %d)' % (G_NAME[g], a))])


ev(281, 'War in the Streets: Assassination', 'war',
   war_variants(assassination),
   credit={1053: kill(38330), 1056: kill(38415, 43608), 1059: kill(38416), 1054: kill(23805), 1057: kill(23842), 1060: kill(23818),
           1055: kill(24705), 1058: kill(24756), 1061: kill(24757)},
   counts={1054: 3, 1057: 3, 1060: 3, 1055: 1, 1058: 1, 1061: 1}, notes='Kill the negotiator and three couriers of the chosen gang, then its assassin. (Find the assassin, 120 s, is not built.)')

AMB_OBJ = {'darkspur': (1062, 1064, (52063, 52064, 52066, 52067), 52075), 'redmoon': (1065, 1067, (52068, 52069, 52070, 52073), 52076),
           'protostar': (1068, 1070, (52074, 52082, 52083, 24427), 52077)}


def ambush(g, i):
    c, v, guards, vip = AMB_OBJ[g]
    base = DISTRICT[i]
    return ([[c], [v]], [U(0, guards[0], 3, base, 8, 'enemy', 'convoy guards (objective %d)' % c), U(0, guards[1], 3, off(base, 6, 6), 8, 'enemy', 'convoy guards'),
                          U(0, 37801, 2, off(base, 0, 10), 6, 'object', 'Contraband Pallet (flavor)'),
                          U(1, vip, 1, off(base, 12, 0), 0, 'boss', 'the VIP of the convoy (objective %d)' % v)])


ev(282, 'War in the Streets: Ambush', 'war', war_variants(ambush),
   credit={1062: kill(52063, 52064, 52066, 52067), 1065: kill(52068, 52069, 52070, 52073), 1068: kill(52074, 52082, 52083, 24427),
           1064: kill(52075), 1067: kill(52076), 1070: kill(52077)}, counts={1062: 6, 1065: 6, 1068: 6, 1064: 1, 1067: 1, 1070: 1},
   notes='Ambush a convoy (its guards), then its VIP.')

PIL_OBJ = {'darkspur': (1075, 1078, A(30418)), 'redmoon': (1071, 1074, A(30421)), 'protostar': (1079, 1082, A(30425))}


def pilfer(g, i):
    loot, stash, at = PIL_OBJ[g]
    return ([[loot], [stash], [1472]], [U(0, 37967, 15, at, 18, 'object', 'Crate of Contraband (objective %d: 15 in 210 s)' % loot),
                                        U(0, G_MINION[g], 4, off(at, 10, 0), 8, 'enemy', 'guards of the %s loot' % G_NAME[g]),
                                        U(1, 23803, 1, off(at, 0, 14), 0, 'object', "Pile of Loot: the gang's hidden stash (objective %d, 180 s)" % stash),
                                        U(2, 24306, 1, off(NULL, -30, 20), 0, 'npc', 'Rollo the Fence: deliver the loot (objective 1472)')])


ev(283, 'War in the Streets: Pilfer', 'war', war_variants(pilfer),
   credit={1071: activate(37967), 1075: activate(37967), 1079: activate(37967), 1074: activate(23803), 1078: activate(23803), 1082: activate(23803), 1472: interact(24306)},
   counts={1071: 15, 1075: 15, 1079: 15}, notes='Steal fifteen crates of contraband from a gang in 210 s, retrieve its hidden stash in 180 s and deliver it to Rollo (first of the three loot sites).')

CLAIM_OBJ = {'darkspur': (1098, 1099, 30261), 'redmoon': (1101, 1102, 30249), 'protostar': (1104, 1105, 30258)}


def claim(g, i):
    k, c, wl = CLAIM_OBJ[g]
    return ([[k], [c]], [U(0, G_MINION[g], 4, A(wl), 12, 'enemy', 'gang members to clear (objective %d)' % k), U(0, G_GRUNT[g], 3, off(A(wl), 8, 8), 12, 'enemy', ''),
                         U(0, G_TOUGH[g], 1, off(A(wl), -6, 6), 4, 'enemy', '')])


ev(284, 'War in the Streets: Claim Turf', 'war', war_variants(claim),
   credit={1098: kill(23805, 23807, 23806), 1101: kill(23842, 23840, 23838), 1104: kill(23818, 23823, 23812)}, counts={1098: 8, 1101: 8, 1104: 8},
   enter=[1099, 1102, 1105], notes='Clear a gang\'s corner of its members, then claim it by standing there.')

INTEL_OBJ = {'darkspur': ([[1453], [1106, 1107], [1487]], 43051), 'redmoon': ([[1453], [1108, 1109], [1481]], 44966), 'protostar': ([[1453], [1110, 1111]], 41768)}


def intel(g, i):
    chain, t = INTEL_OBJ[g]
    base = DISTRICT[i]
    u = [U(0, 38394, 1, base, 0, 'npc', 'Tony Two-Tongues, who talks (objective 1453)')]
    if g == 'darkspur':
        u += [U(1, 43051, 2, off(base, 10, 0), 6, 'object', 'Stolen Hoverbike: gather intelligence (objectives 1106, 1107)'), U(2, 23805, 2, off(base, 14, 8), 6, 'enemy', 'the Darkspur thieves (objective 1487)')]
    elif g == 'redmoon':
        u += [U(1, 44966, 2, off(base, 10, 0), 6, 'enemy', 'Marauders to question (objectives 1108, 1109)'), U(1, 44967, 2, off(base, 14, 6), 6, 'enemy', ''),
              U(2, 23841, 1, off(base, 0, 14), 0, 'npc', 'Redmoon Scallywag to talk to (objective 1481)')]
    else:
        u += [U(1, 41768, 3, off(base, 10, 0), 6, 'enemy', 'Protostar Accruals Supervisor: intelligence on Protostar (objectives 1110, 1111)')]
    return (chain, u)


ev(285, 'War in the Streets: Gather Intelligence', 'war', war_variants(intel),
   credit={1453: interact(38394), 1106: activate(43051), 1107: activate(43051), 1108: kill(44966, 44967), 1109: kill(44966, 44967), 1110: kill(41768), 1111: kill(41768),
           1481: interact(23841), 1487: kill(23805)}, counts={1108: 2, 1109: 2, 1110: 3, 1111: 3, 1487: 2},
   notes='Talk to Tony Two-Tongues, then gather intelligence on a gang. Hacking the datachron and the other hidden pieces are not built.')

SAB = [  # (label, gang, objective, creature(s), kind, count)
    ('Darkspur: Destroy the Speeders', 'darkspur', 1083, 38209, 'kill', 8), ('Darkspur: Instigate Goons', 'darkspur', 1084, 38364, 'activate', 8),
    ('Darkspur: Poison the Drinks', 'darkspur', 1085, 38531, 'activate', 8), ('Marauders: Poison Barrels', 'redmoon', 1087, 38298, 'activate', 8),
    ('Marauders: Throw Bottles', 'redmoon', 1088, 38451, 'kill', 6), ('Marauders: Sabotage Ship Controls', 'redmoon', 1089, 38471, 'activate', 6),
    ('Protostar: Hack the Assembly Controls', 'protostar', 1091, 38574, 'activate', 5), ('Protostar: Override the Shipments', 'protostar', 1092, 39160, 'activate', 8),
    ('Protostar: Disable the Inconspicuators', 'protostar', 1093, 39196, 'activate', 6)]
ev(286, 'War in the Streets: Sabotage', 'war',
   [(lab, [[o]], [U(0, (38451 if o == 1088 else c), n, DISTRICT[i % 3], 16, 'enemy' if k == 'kill' else 'object', 'target of objective %d' % o)]
    + ([U(0, 38453, 2, off(DISTRICT[i % 3], 8, 8), 8, 'enemy', ''), U(0, 38454, 2, off(DISTRICT[i % 3], -8, 8), 8, 'enemy', ''), U(0, 38452, 2, off(DISTRICT[i % 3], 0, -10), 8, 'enemy', '')] if o == 1088 else [])
    + ([U(0, 38366, 4, off(DISTRICT[i % 3], 10, 0), 8, 'enemy', 'Darkspur Patron (flavor)')] if o == 1084 else []))
    for i, (lab, g, o, c, k, n) in enumerate(SAB)],
   credit={1083: kill(38209), 1084: activate(38364, 52134), 1085: activate(38531), 1087: activate(38298), 1088: kill(38451, 38452, 38453, 38454), 1089: activate(38471),
           1091: activate(38574), 1092: activate(39160), 1093: activate(39196)},
   counts={1083: 8, 1084: 8, 1085: 8, 1087: 8, 1088: 6, 1089: 6, 1091: 5, 1092: 8, 1093: 6},
   notes='One of nine sabotage jobs (three per gang). The CSI minigames (hacking, disabling) are not built: activating the target counts.')

# -- the Vengeance chains ------------------------------------------------------------------------------------------------------------
W_GAL, W_FIX = A(32186), A(32157)
ev(288, 'Sinking Suspicion', 'vengeance',
   [('the Darkspur line, 1', [[1384], [1129], [1385]], [
       U(0, 23808, 3, W_FIX, 12, 'enemy', 'Darkspur Goon: the attackers to stop (objective 1384, Exterminate)'), U(0, 23805, 3, off(W_FIX, 8, 6), 12, 'enemy', 'Darkspur Gunman'),
       U(0, 23807, 2, off(W_FIX, -8, 6), 12, 'enemy', 'Darkspur Enforcer'),
       U(1, 40069, 1, W_GAL, 0, 'npc', '"Loose Lips" Galixio, sinking in the water (objectives 1129 rescue, 1385 resuscitate x3)'),
       U(1, 39982, 1, off(W_GAL, 3, 0), 0, 'object', 'Body Bag (flavor)')])],
   credit={1384: kill(23808, 23805, 23807), 1129: activate(40069), 1385: activate(40069)}, counts={1384: 8, 1385: 3}, gang='darkspur',
   notes='Stop the Darkspur at the dock, untie Galixio\'s anchor and revive him three times (Reviving CSI, Spell4 41835/44197).')

LTS = [(40047, 'Bragg', A(32189), 1376), (40051, 'Zorgg', A(32190), 1377), (40052, 'Vincenzok', A(32191), 1378), (40054, 'Grazati', A(32192), 1379)]
ev(289, "Galixio's List", 'vengeance',
   [('the Darkspur line, 2', [[1130], [1376, 1377, 1378, 1379]], [U(0, 40237, 1, A(32188), 0, 'npc', '"Loose Lips" Galixio with the list (objective 1130)')]
    + [U(1, cid, 1, at, 0, 'boss', 'Krogg lieutenant %s (objective %d)' % (nm, o)) for cid, nm, at, o in LTS]
    + [U(1, 23807, 2, off(at, 6, 4), 6, 'enemy', 'his guards') for cid, nm, at, o in LTS])],
   credit={1130: interact(40069, 40237, 52185), 1376: kill(40047), 1377: kill(40051), 1378: kill(40052), 1379: kill(40054)}, gang='darkspur',
   deadline={1: 360000}, notes='Talk to Galixio, then kill the four Krogg lieutenants in 360 s.')

# The leaders stand in the room behind the captive's place (WorldLocation2 32140, 30 m wide, which the client's arrow for them names), Tragg
# at his own marker 35288.
LEADERS = A(32140)
ev(290, 'The Meatlocker', 'vengeance',
   [('the Darkspur line, 3', [[1131], [1372]], [
       U(1, 23801, 1, A(35288), 0, 'boss', 'Tragg, the Darkspur boss (objective 1489 confront)'),
       U(1, 45227, 1, off(LEADERS, 11, 6), 0, 'boss', '"Scars" Bragg (PE290)'), U(1, 45228, 1, off(LEADERS, 3, 9), 0, 'boss', '"Hot Stuff" Grazati (PE290)'),
       U(1, 45229, 1, off(LEADERS, -7, 1), 0, 'boss', '"Double Tap" Vincenzok (PE290)'), U(1, 45230, 1, off(LEADERS, 15, -5), 0, 'boss', '"Bigtime" Zorgg (PE290)'),
       U(1, 23805, 4, [4668.0, -910.5, -1241.0], 3, 'enemy', 'Darkspur Gunman'), U(1, 23807, 3, [4712.0, -909.3, -1314.0], 3, 'enemy', 'Darkspur Enforcer')])],
   credit={1372: kill(23801, 45227, 45228, 45229, 45230), 1489: kill(23801)}, counts={1372: 5}, enter=[1131], gang='darkspur',
   notes='Get inside the Meatlocker, kill the four Darkspur leaders and Tragg.')
AREAS[290] = {1131: (inside('meatlocker'), 20)}

ev(291, 'Liquid Leverage', 'vengeance',
   [('the Redmoon line, 1', [[1132], [1365], [1425]], [
       U(0, 39785, 1, A(31967), 0, 'object', "Mama Barugh's Moonshine: steal it (objective 1132, TG5051)"),
       U(0, 39887, 3, off(A(31967), 8, 6), 12, 'enemy', 'Redmoon Bruiser guarding the moonshine'), U(0, 39884, 2, off(A(31967), -8, 6), 12, 'enemy', 'Police Patrolman'),
       U(1, 39793, 1, A(31968), 0, 'npc', 'First Mate Barugh: talk (1365), blackmail (1425)')])],
   credit={1132: kill(39785), 1365: interact(39793, 52174), 1425: activate(39793, 52174)}, gang='redmoon',
   notes='Steal Mama Barugh\'s Moonshine, talk to First Mate Barugh and blackmail him with it.')

# The cell at the far end of the Holding Cells (Barugh at WorldLocation2 32017), the way out past the cages, Skarn at the client's arrow 38529.
ev(292, 'Redmoon Rescue', 'vengeance',
   [('the Redmoon line, 2', [[1133], [1367], [1368, 1369], [1370]], [
       U(1, 39877, 1, [4963.0, -992.1, -893.5], 0, 'object', 'Gate Controls (objective 1367)'), U(1, 39878, 1, [4961.0, -992.05, -890.0], 0, 'object', 'Prison Gate, which the controls open'),
       U(1, 40952, 3, [4947.0, -995.1, -929.0], 2.5, 'enemy', 'Escaped Prisoner'), U(1, 40951, 1, [4938.0, -995.1, -954.0], 0, 'enemy', 'Escaped Prisoner (Lasersaw)'),
       U(1, 39853, 1, A(32017), 0, 'npc', 'First Mate Barugh in his cell'),
       U(2, 68151, 1, A(38529), 0, 'boss', 'Bad Cop Skarn, jailer of the Holding Cells, who stands in the way (the escape, objective 1369)'),
       U(2, 40949, 2, [4954.0, -998.3, -971.0], 1.5, 'object', 'Police Constable (dead)'),
       U(3, 39853, 1, A(32044), 0, 'npc', 'First Mate Barugh, freed (objective 1370 talk)', replaces=39853)])],
   credit={1367: activate(39877), 1370: interact(39853, 52177)}, counts={1369: 1}, enter=[1133], gang='redmoon',
   notes='Get into the Holding Cells, deactivate the gate controls, bring First Mate Barugh out alive past Bad Cop Skarn and talk to him.')
AREAS[292] = {1133: (inside('cells'), 20)}
ESCORTS[292] = [escort('cells', 39853, [1368, 1369], [([4947.0, -995.1, -934.0], 40952, 3)], foes=[40952, 40951, 68151], gate=39878)]

ev(293, 'I, Captain', 'vengeance',
   [('the Redmoon line, 3', [[1134], [1431], [1371]], [
       U(0, 43478, 1, off(NULL, 40, 30), 0, 'npc', 'First Mate Barugh: meet up (objective 1134)'),
       U(1, 23832, 1, A(32026), 0, 'boss', "Captain Onghr in the cabin of the Void's Fury (objective 1371)"),
       U(1, 23839, 3, [4931.7, -1024.7, -1169.3], 3, 'enemy', 'Redmoon Pirate'), U(1, 23840, 3, [4848.0, -1021.7, -1150.0], 2.5, 'enemy', 'Redmoon Privateer'),
       U(1, 23841, 2, [4873.0, -1021.6, -1141.0], 2, 'enemy', 'Redmoon Scallywag'), U(1, 23842, 3, [5011.0, -1024.8, -1172.0], 3, 'enemy', 'Redmoon Deckhand')])],
   credit={1134: interact(43478, 52194), 1371: kill(23832)}, enter=[1431], gang='redmoon',
   notes="Meet First Mate Barugh, board the Void's Fury and kill Captain Onghr.")
AREAS[293] = {1431: (inside('void'), 20)}

LEDGER = A(31607)
ev(294, 'Cornering the Market', 'vengeance',
   [('the Protostar line, 1', [[1374], [1375], [1135]], [
       U(0, 39524, 1, LEDGER, 0, 'npc', 'Protostar Accruals Agent (objective 1374)'), U(1, 42081, 1, off(LEDGER, 4, 0), 0, 'object', 'Dropped Ledger (objective 1375)'),
       U(2, 39531, 1, off(LEDGER, 30, 10), 0, 'npc', 'Business Owner 1 (objective 1135: 3 owners)'), U(2, 39539, 1, off(LEDGER, -30, 14), 0, 'npc', 'Business Owner 2'),
       U(2, 39540, 1, off(LEDGER, 10, -34), 0, 'npc', 'Business Owner 3')])],
   credit={1374: interact(39524), 1375: activate(42081), 1135: interact(39531, 39539, 39540)}, counts={1135: 3}, gang='protostar',
   notes='Speak with the Accruals Agent, take the Dropped Ledger and talk to three business owners.')

ROOMS = [(A(31701), A(31698), 1136, 1343, (39498, 39499), 39543), (A(31703), A(31699), 1344, 1345, (39500, 39501), 39545), (A(31705), A(31700), 1346, 1347, (39502, 39503), 39546)]
ev(295, 'The Contractors', 'vengeance',
   [('the Protostar line, 2', [[ROOMS[0][2]], [ROOMS[0][3]], [ROOMS[1][2]], [ROOMS[1][3]], [ROOMS[2][2]], [ROOMS[2][3]]], (
       [x for i, r in enumerate(ROOMS) for x in (U(2 * i, r[4][0], 1, off(r[0], 2, 0), 0, 'object', 'Dead Scion Recruit (objective %d)' % r[2]),
                                                 U(2 * i, r[4][1], 1, off(r[0], -2, 0), 0, 'object', 'Dead Scion Recruit'),
                                                 U(2 * i + 1, r[5], 1, r[1], 0, 'boss', 'the assassin of room %d (objective %d)' % (i + 1, r[3])))]))],
   credit={1136: activate(39498, 39499), 1344: activate(39500, 39501), 1346: activate(39502, 39503), 1343: kill(39543), 1345: kill(39545), 1347: kill(39546)},
   counts={1136: 1, 1344: 1, 1346: 1}, gang='protostar',
   notes='Three rooms: find the dead recruits, then kill the assassin who killed them (Wric, Jensen, Alcina). The gates between the rooms are not built.')

# In Sub-Basement 101: the hologram at WorldLocation2 31638, the ambush in the hall (38503), the door release at 37692, the office at 31838.
ev(296, 'Consumer Conference', 'vengeance',
   [('the Protostar line, 3', [[1137], [1355], [1426], [1356]], [
       U(0, 39641, 1, A(31638), 0, 'npc', "Protostar Executive hologram: attend the Consumer Conference (objective 1137)"),
       U(1, 23818, 4, [4864.0, -966.3, -1309.0], 5, 'enemy', 'Protostar Hammerbot: the ambush (objective 1355)'), U(1, 23816, 3, [4846.0, -966.3, -1333.0], 3, 'enemy', 'Protostar Battlebot'),
       U(1, 23823, 3, [4835.0, -966.3, -1342.0], 3, 'enemy', 'Protostar Saboteur'),
       U(2, 40801, 1, A(37692), 0, 'object', 'Emergency Door Release: open the door and vent the gas (objective 1426)'),
       U(3, 23859, 1, A(31838), 0, 'npc', 'VP of Alternative Investments: confront (objective 1356)')])],
   credit={1137: interact(39641), 1355: kill(23818, 23816, 23823), 1426: activate(40801), 1356: interact(23859)}, counts={1355: 10}, gang='protostar',
   notes='Attend the conference in Sub-Basement 101, survive the ambush, vent the gas and confront the VP.')

# -- alliances ----------------------------------------------------------------------------------------------------------------------------
ev(350, 'The Rocktown Rollers', 'alliance',
   [('Rocktown Rollers, 1', [[1364], [1327]], [U(1, 52078, 4, A(31193), 16, 'enemy', 'Rowdy Marauder: a bar fight (objective 1327: 7)'), U(1, 52079, 3, off(A(31193), 6, 6), 16, 'enemy', 'Rowdy Marauder'),
                           U(1, 40425, 2, off(A(31193), 0, 6), 6, 'object', 'Rocktown Rollers Beer (flavor)')])],
   credit={1327: kill(52078, 52079)}, counts={1327: 7}, enter=[1364], gang='rollers', notes='Go to the bar in Brewer\'s Row and quell seven bar fights.')
ev(298, 'The Battle of Rocktown', 'alliance',
   [('Rocktown Rollers, 2', [[1335]], [U(0, 23847, 8, off(NULL, -60, -40), 24, 'enemy', 'Thrasher Thug (objective 1335)'), U(0, 23848, 4, off(NULL, -50, -30), 10, 'ally', 'Roller Ruffian: the allies')])],
   credit={1335: kill(23847)}, counts={1335: 8}, gang='rollers', notes='Kill the Thrasher Thugs with the Rollers.')
ev(299, 'Blood Feud', 'alliance',
   [('Rocktown Rollers, 3', [[1140]], [U(0, 39373, 1, A(31492), 0, 'boss', '"Ma" Thrasher (objective 1140)'), U(0, 39242, 4, off(A(31492), 8, 6), 12, 'enemy', 'Thrasher Thug'),
                                      U(0, 23848, 2, off(A(31492), -10, 4), 8, 'ally', 'Roller Ruffian')])],
   credit={1140: kill(39373)}, gang='rollers', notes='Defeat "Ma" Thrasher.')
ev(300, 'Death Before Dishonor', 'alliance',
   [('Sons of Ravok, 1', [[1141], [1304], [1307], [1310]], [U(0, 39987, 1, A(32601), 0, 'npc', 'Zok the Butcher (objective 1141)')]
    + [U(1 + i, c, 1, off(A(32601), 50 + 40 * i, -30 * i), 0, 'boss', 'Deserter %s (objective %d)' % (nm, o)) for i, (c, nm, o) in enumerate([(39011, 'Drekaar', 1304), (39012, 'Kolaza', 1307), (39013, 'Zania', 1310)])])],
   credit={1141: interact(39987), 1304: kill(39011), 1307: kill(39012), 1310: kill(39013)}, gang='ravok', notes='Talk to Zok the Butcher and kill the three deserters. (Finding them, 1303/1306/1309, is not built.)')
ev(301, 'Big Trouble in Little Mikros', 'alliance',
   [('Sons of Ravok, 2', [[1142]], [U(0, 39096, 1, A(31122), 0, 'boss', 'Assassin Kozrek (objective 1142)'), U(0, 39099, 1, off(A(31122), 12, 0), 0, 'object', 'Medical Station (the antidote)')])],
   credit={1142: kill(39096)}, gang='ravok', notes='Find and kill Assassin Kozrek.')
ev(302, 'Training Day', 'alliance',
   [('Sons of Ravok, 3', [[1143], [1324], [1452]], [U(0, 23847, 10, A(31153), 20, 'enemy', 'Thrasher Thug: lure into the kill zone (objective 1143: 10)'),
                                                    U(1, 39358, 3, off(A(31153), 6, 6), 12, 'enemy', 'Thrasher Blademaster (objective 1324: 5)'), U(1, 39359, 2, off(A(31153), -6, 6), 12, 'enemy', 'Thrasher Blademaster'),
                                                    U(2, 39362, 1, A(31326), 0, 'boss', '"Pa" Thrasher (objective 1452)')])],
   credit={1143: kill(23847), 1324: kill(39358, 39359), 1452: kill(39362)}, counts={1143: 10, 1324: 5, 1452: 1}, gang='ravok',
   notes='Lure Thrasher Thugs and Blademasters into the kill zone (here: kill them), then Pa Thrasher.')
ev(338, 'Data Distribution', 'alliance',
   [('Geargrinders, 1', [[1428], [1292]], [U(0, 38928, 1, LEDGER, 0, 'npc', 'Mister Fuzion (objectives 1428, 1292)'),
                                          U(1, 23844, 4, off(LEDGER, 30, 20), 12, 'enemy', 'Grinder Gunbot: the attackers'), U(1, 23845, 4, off(LEDGER, -30, 20), 12, 'enemy', 'Grinder Smashbot')])],
   credit={1428: interact(38928), 1292: kill(23844, 23845)}, counts={1292: 8}, gang='geargrinders', notes='Talk to Mister Fuzion and protect him while his data goes out.')
ev(339, 'The Great Bot Robbery', 'alliance',
   [('Geargrinders, 2', [[1429], [1488], [1302]], [U(0, 38928, 1, A(30966), 0, 'npc', 'Mister Fuzion (objective 1429)'), U(1, 39004, 1, A(35224), 0, 'object', 'Bot Part: the first piece (objective 1488)'),
                                                     U(2, 39004, 8, A(35224), 14, 'object', 'Bot Part (objective 1302: 8 bot parts to the Depositorium)'),
                                                     U(2, 39005, 1, A(31108), 0, 'object', 'Bot Depositorium (objective 1302)')])],
   credit={1429: interact(38928), 1488: activate(39004), 1302: activate(39004)}, counts={1488: 1, 1302: 8}, gang='geargrinders', notes='Collect bot parts and deposit them (carrying is not built: taking a part counts as depositing it).')
ev(340, 'The Salvagers', 'alliance',
   [('Geargrinders, 3', [[1433], [1317]], [U(0, 38928, 1, A(31108), 0, 'npc', 'Mister Fuzion (objective 1433)'), U(1, 39074, 6, A(34946), 16, 'enemy', 'Haywire Bot (objective 1317)'),
                                           U(1, 39130, 1, off(A(34946), 14, 0), 0, 'object', 'Fix-O-Tron (the reprogrammer)')])],
   credit={1433: interact(38928), 1317: kill(39074)}, counts={1317: 6}, gang='geargrinders', notes='Wrangle the Haywire Bots (here: defeat them).')

# -- interludes and the Null Point ------------------------------------------------------------------------------------------------------------------
HOST = {308: (38621, 42897, 'Mercenary Krugar'), 320: (38619, 42896, 'Bloody Zena'), 321: (38618, 42895, 'Cogs')}
LOCS = ['meatlocker', 'void', 'basement']
# The captors: a floor beside the captive, on the way out (two spots of each hideout).
CAPTORS = {'meatlocker': ([4609.0, -913.5, -1218.0], [4634.0, -914.4, -1229.0]), 'void': ([4804.0, -1018.7, -1152.0], [4838.0, -1021.7, -1149.0]),
           'basement': ([4846.0, -966.3, -1333.0], [4864.0, -966.3, -1309.0])}
# Hostage Rescue is written out per location (objective ids from the tables: get, find, free, protect, talk).
HRES = {308: [(1147, 1175, 1176, 1177, 1178), (1179, 1180, 1181, 1182, 1183), (1184, 1185, 1186, 1187, 1188)],
        320: [(1189, 1190, 1191, 1192, 1193), (1194, 1195, 1196, 1197, 1198), (1199, 1200, 1201, 1202, 1203)],
        321: [(1204, 1205, 1206, 1207, 1208), (1209, 1210, 1211, 1212, 1213), (1214, 1215, 1216, 1217, 1218)]}
for eid, (hc, freed, hn) in HOST.items():
    vs = []
    for key, (get, find, free, prot, talk) in zip(LOCS, HRES[eid]):
        h, (near, far) = HIDEOUTS[key], CAPTORS[key]
        gang = h['gang']
        vs.append((h['name'], [[get], [find], [free], [prot], [talk]], [
            U(1, hc, 1, A(h['captive']), 0, 'npc', '%s, held captive (objective %d)' % (hn, free)),
            U(1, G_MINION[gang], 3, near, 2.5, 'enemy', 'the captors, of the gang of the hideout'), U(1, G_GRUNT[gang], 2, far, 2.5, 'enemy', 'the captors, of the gang of the hideout'),
            U(3, freed, 1, A(h['captive']), 0, 'npc', '%s, freed: to be protected on the way out (objective %d)' % (hn, prot), replaces=hc),
            U(4, freed, 1, A(h['talk']), 0, 'npc', '%s, outside (objective %d)' % (hn, talk), replaces=freed)]))
        AREAS.setdefault(eid, {}).update({get: (inside(key), 20), find: (A(h['captive']), 12)})
        ESCORTS.setdefault(eid, []).append(hostage_escort(key, freed, prot, [G_MINION[gang], G_GRUNT[gang]]))
    ev(eid, 'Hostage Rescue (%s)' % hn, 'interlude', vs,
       credit={**{f[2]: activate(hc) for f in HRES[eid]}, **{f[4]: interact(freed) for f in HRES[eid]}}, enter=[o for f in HRES[eid] for o in f[:2]],
       notes='Get into a prison (the Meatlocker, the Void\'s Fury or Sub-Basement 101), find the hostage within the client\'s 180 s, free and bring out the hostage, and talk outside.')

ev(309, 'Protect Your Reputation', 'interlude',
   [('the street', [[1174]], [U(0, 38583, 2, A(30744), 8, 'enemy', 'Thermock Hater (objective 1174: 6 in 210 s)'), U(0, 38584, 2, off(A(30744), 6, 6), 8, 'enemy', ''),
                                U(0, 38585, 2, off(A(30744), -6, 6), 8, 'enemy', '')])],
   credit={1174: kill(38583, 38584, 38585, 38586, 38587, 38588)}, counts={1174: 6}, notes='Beat up six Thermock Haters in 210 s.')

FIRES = [off(NULL, 30, 30), off(NULL, -30, 30), off(NULL, 30, -30), off(NULL, -30, -30)]
ev(313, 'Return to the Null Point', 'interlude',
   [('the blizzard', [[1156]], [U(0, 61384, 1, f, 0, 'object', 'Fire: warmth in the blizzard (objective 2206)') for f in FIRES]
    + [U(0, 23852, 2, off(NULL, 60, 0), 10, 'enemy', 'Police Constable (objective 2207: avoid the police)')])],
   enter=[1156], notes='Back to the Null Point through a blizzard (stand near a fire or indoors) and the police (pickpocketing is not built).')

ev(151, 'Defend the Null Point!', 'defend',
   [('the attack', [[331], [361], [332]], [U(0, 24773, 3, off(NULL, 14, 14), 8, 'object', 'Big Fire: put out the fires (objective 361)'),
                                           U(0, 24774, 4, off(NULL, -20, 10), 8, 'enemy', 'Redmoon Torcher: the Marauder arsonists (objective 331)'),
                                           U(0, 24453, 4, off(NULL, 20, -10), 8, 'enemy', 'Darkspur Highwayman: the Darkspur robbery (objective 330, not built)'),
                                           U(2, 24737, 1, off(NULL, 0, -40), 0, 'boss', 'Protostar Hackerbot (objective 332)')])],
   credit={331: kill(24774), 361: activate(24773), 332: kill(24737)}, counts={331: 4, 361: 3},
   notes='The Null Point is attacked: stop the arsonists, put out the fires and kill the Protostar Hackerbot. (Disrupt the Darkspur robbery, 330, is a second way to end the event in the tables; it is not built.)')

# -- the finales (Loose Ends) -----------------------------------------------------------------------------------------------------------------------
CLUBM, CLUBH = A(32288), A(32359)
ev(367, 'Loose Ends (Protostar)', 'finale',
   [('Protostar', [[1398], [1399], [1400]], [U(1, 40256, 1, A(32232), 0, 'object', 'Protostar Special Delivery (objective 1399)'),
                                              U(1, 40326, 4, off(A(32232), 10, 8), 10, 'enemy', 'Protostar Delivery Specialist: the onslaught'),
                                              U(2, 23809, 1, off(A(32232), 0, 12), 0, 'boss', 'Overbot (objective 1400)')])],
   credit={1399: activate(40256), 1400: kill(23809)}, enter=[1398], gang='protostar', notes='Get to the clubhouse, investigate the special delivery and defeat Overbot.')
ev(368, 'Loose Ends (Redmoon)', 'finale',
   [('Redmoon', [[1394], [1395], [1397]], [U(1, 40311, 1, CLUBM, 0, 'boss', "Cap'n Barugh (objective 1395 meet, 1397)"),
                                            U(2, 23839, 4, off(CLUBM, -10, 6), 10, 'enemy', 'Redmoon Pirate: the onslaught (objective 1397)'), U(2, 23840, 4, off(CLUBM, 10, 6), 10, 'enemy', 'Redmoon Privateer'),
                                            U(2, 23842, 4, off(CLUBM, 0, 14), 10, 'enemy', 'Redmoon Deckhand')])],
   credit={1397: kill(23839, 23840, 23842, 40311)}, counts={1397: 13}, enter=[1394, 1395], gang='redmoon', notes='Get to the clubhouse and defeat the Redmoon Marauders and Cap\'n Barugh.')
ev(369, 'Loose Ends (Darkspur)', 'finale',
   [('Darkspur', [[1411], [1412], [1413], [1414]], [U(1, 40406, 1, CLUBH, 0, 'boss', 'Haggar the Hammer (objectives 1412, 1414)'),
                                                     U(2, 40440, 3, off(CLUBH, -12, 8), 10, 'enemy', 'Darkspur Felon: the attack (objective 1413)'), U(2, 40441, 3, off(CLUBH, 12, 8), 10, 'enemy', 'Darkspur Gunman'),
                                                     U(2, 40442, 3, off(CLUBH, 0, 16), 10, 'enemy', 'Darkspur Button Man'), U(2, 40443, 2, off(CLUBH, 0, -12), 10, 'enemy', 'Darkspur Lackey')])],
   credit={1413: kill(40440, 40441, 40442, 40443), 1414: kill(40406)}, counts={1413: 11}, enter=[1411, 1412], early_kills=[1414], gang='darkspur', notes='Get to the clubhouse, survive the Darkspur attack and kill Haggar the Hammer.')
