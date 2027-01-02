#!/usr/bin/env python3
"""The Hycrest Insurrection, Level 1 and Level 2 (docs/research/2026-10-13-hycrest-insurrection.md).

Patches apps/bezgelor_data/priv/data/instances/hycrest-insurrection.json (the research pass that produced the file is
docs/dungeons/hycrest-insurrection.md) and writes the adventure's public events (418, 419, 420-434, 445) into
public_event_dungeons.json. Every value carries a label:

  derived    from the client tables (the table and row are in the basis)
  reference  from a public guide, an archived database page or a patch note (the URL is in the basis)
  guess      our extrapolation (the reasoning is in the basis)

What the client tables hold and do not hold: the PublicEvent / PublicEventObjective / PublicEventVote rows (what each stage is,
its objectives, counts, failure timers, anchors, the five votes), the Creature2 rows tagged "Hycrest Adventure" with the stage
they belong to ("PE424 Tactical 2"), the Spell4 rows named for the encounter (Arsenax, "Major Rhadmina"'s seals, "T5 Mercy" for
the Suppressionbot) and the objectives' flags (0x01 initial, 0x10 completes the event: they give the order of every stage).
They do not hold the branch rules (which stage 3 follows which choices), positions of anything but the anchors, the cadence of
abilities, or the medal rule. The creature health is the corrected formula (BaseHealth' + 14 x Stamina'), which equals the
archived Jabbithole figure for every creature checked (docs/research/2026-10-13-creature-health.md). The branch table comes from
GameSkinny's 2014 guide, the stage details from the Wildstar Life guide, the medal times from elijaa.org, the abilities and
healths from archived Jabbithole pages (Drop 4 and 5, 2015-2017: before the final game; the final-game rows agree on health).

    python3 -I tools/research/hycrest_insurrection.py

Needs the research cache (tools/research/q.py; RESEARCH_CACHE=...) only for the factions of new spawns.
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)

ROOT = os.path.join(HERE, '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
DOC_PATH = os.path.join(DATA, 'instances', 'hycrest-insurrection.json')

_main_cache = os.environ.get('RESEARCH_CACHE_FALLBACK', '')  # e.g. the main checkout's cache, from a worktree
if 'RESEARCH_CACHE' not in os.environ and not os.path.isdir(os.path.join(HERE, '.cache')) and os.path.isdir(_main_cache):
    os.environ['RESEARCH_CACHE'] = _main_cache
sys.path.insert(0, HERE)
try:
    from q import row as _row  # noqa: E402
except Exception:  # no research cache: keep the factions already in the file
    _row = None

N = 'normal'
LEVEL = 15

# -- sources -------------------------------------------------------------------------------------------------------------------
EL = 'https://www.elijaa.org/gaming_subdomain/2014/05/wildstar-hycrect-insurrection-adventure-guide.html'
GS = 'https://web.archive.org/web/20260308110901/https://www.gameskinny.com/tips/wildstar-adventure-guide-hycrest-insurrection-exiles/'
ML = 'https://web.archive.org/web/20260411085314/http://wildstar.mmorpg-life.com/guides/wildstar-hycrest-insurrection-adventure-guide/'
JHE = 'https://web.archive.org/web/20251011222445/http://www.jabbithole.com/public-events/the-hycrest-insurrection-419'
JH = 'https://web.archive.org/web/2017/http://www.jabbithole.com/npcs/'   # + slug-33 (Wayback resolves the nearest snapshot; Drop 4 and 5 pages)
ERA = 'Jabbithole is the Drop 4 and 5 era (2015-2017), before the final game; the final-game health agrees (docs/research/2026-10-13-creature-health.md)'
HEALTH = ('max health is the corrected creature formula (BaseHealth\' + 14 x Stamina\') and equals the archived Jabbithole figure (%d): no tuning')
D4 = 'https://web.archive.org/web/20150316193131/https://forums.wildstar-online.com/forums/index.php?/topic/121661-game-update-03-feb-2015-the-protogames-initiative/'

DAMAGE_SCALE = 1.0    # the retail formula unscaled (the dungeons' former 0.08 was a bot-simulator stopgap, GitHub #169)

doc0 = json.load(open(DOC_PATH))
ANCH = {a['world_location_id']: a['position'] for a in doc0['anchors']}
OBJ = {o['objective_id']: o for o in doc0['objectives']}


def A(wl):
    return list(ANCH[wl])


def mid(a, b, t=0.5):
    pa, pb = A(a), A(b)
    return [round(pa[i] + (pb[i] - pa[i]) * t, 2) for i in range(3)]


def faction_of(creature_id):
    if _row is None:
        return None
    r = _row('Creature2', creature_id)
    return (r and r.get('factionId')) or None


# -- trigger helpers ------------------------------------------------------------------------------------------------------------

def tr(tid, on, do, **kw):
    t = {'id': tid, 'on': on, 'do': do}
    t.update(kw)
    return t


def sp(ids, group=None, wl=None, at=None, **kw):
    v = {'spawn': ids}
    if group:
        v['group'] = group
    if wl is not None:
        v['wl'] = wl
    if at is not None:
        v['at'] = at
    v.update(kw)
    return v


def adv(obj, n=1, event=None):
    v = {'advance': obj}
    if n != 1:
        v['n'] = n
    if event:
        v['event'] = event
    return v


def P(wl, dx=0, dz=0):
    p = {'wl': wl}
    if dx:
        p['dx'] = dx
    if dz:
        p['dz'] = dz
    return p


# Terrain heights at the points `ring/5` uses, by "x,z" (derived: the client's Map/AdventureHycrest area files, tools/terrain/extract_terrain.py).
GROUND = {
    '-2273.8,-1359.7': -926.5, '-2277.8,-1355.7': -926.0, '-2281.8,-1359.7': -925.5, '-2277.8,-1363.7': -926.1, '-2358.8,-1294.7': -923.4, '-2362.8,-1290.7': -923.6,
    '-2366.8,-1294.7': -923.1, '-2362.8,-1298.7': -922.9, '-2323.8,-1389.7': -921.0, '-2327.8,-1385.7': -920.6, '-2331.8,-1389.7': -920.4, '-2327.8,-1393.7': -920.8,
    '-2354.9,-1547.5': -929.5, '-2358.9,-1543.5': -929.9, '-2362.9,-1547.5': -929.8, '-2358.9,-1551.5': -929.0, '-2246.9,-1393.0': -928.6, '-2258.9,-1386.1': -926.6,
    '-2258.9,-1399.9': -927.5, '-2457.3,-1451.8': -928.6, '-2469.3,-1444.9': -928.6, '-2469.3,-1458.8': -930.0, '-2267.9,-1280.4': -927.9, '-2279.9,-1273.5': -925.9,
    '-2279.9,-1287.3': -927.6, '-2579.9,-1793.6': -885.6, '-2585.9,-1787.6': -880.9, '-2591.9,-1793.6': -879.6, '-2585.9,-1799.6': -883.4, '-2467.6,-1838.1': -878.9,
    '-2471.3,-1827.8': -881.0, '-2480.8,-1822.3': -881.8, '-2491.6,-1824.2': -881.9, '-2498.6,-1832.6': -882.2, '-2498.6,-1843.6': -880.4, '-2491.6,-1852.0': -878.2,
    '-2480.8,-1853.9': -878.2, '-2471.3,-1848.4': -878.8, '-2281.6,-1916.2': -872.2, '-2286.1,-1908.4': -872.2, '-2295.1,-1908.4': -872.2, '-2299.6,-1916.2': -872.4,
    '-2295.1,-1924.0': -872.4, '-2286.1,-1924.0': -872.2,
}


def ring(wl, n, r=0, dx=0, dz=0):
    """`n` points on a ring of `r` m round an anchor plus offset (as `Stage.positions/1` puts them), each on the terrain under it.

    An anchor's height is the floor of its house or the ground at that one point; 10 to 60 m away the fields lie up to 5 m
    higher or lower, so a ring at the anchor's height buries some of its units and leaves others in the air.
    """
    x0, _, z0 = A(wl)
    pts = [(x0 + dx + r * math.cos(2 * math.pi * i / n), z0 + dz + r * math.sin(2 * math.pi * i / n)) for i in range(n)]
    return [[round(x, 2), GROUND['%.1f,%.1f' % (x, z)], round(z, 2)] for x, z in pts]


PROP = {'passive': True, 'stationary': True, 'invulnerable': True}   # an NPC or a prop that only stands there


def npc(ids, group, wl, **kw):
    return sp(ids, group, wl=wl, no_attack=True, **dict(PROP, **kw))


# -- the stages -------------------------------------------------------------------------------------------------------------------
# Every position is an anchor (WorldLocation2, derived) plus an offset (guess) unless the basis says otherwise. The creature
# lists of a stage are the Creature2 rows tagged with it ("PE420", "T1 Mercy"...); the objective order is the flags'.

STAGES = {}
DEFS = {}      # event id -> definition fields for public_event_dungeons.json
RALLY = {}     # stage event -> regroup objective of event 445
BASIS = {}     # event id -> why

# 418 Intro ------------------------------------------------------------------------------------------------------------------------
# The group starts in the hold of the drop ship (Creature2 17722, a Platform unit), parked at the first node of its loop over the
# barn (Spline2 4643, derived). Dawson stands on its deck: the 98 Jabbithole sightings of him lie on that loop, 5.3 m to its outer
# side and 4.4 m below it (reference); his spot in the hold was measured in a client test against a retail video. Vesna stands where Jabbithole saw her at the barn.
DROPSHIP = [-2522.0, -824.0, -1147.0]   # Spline2 4643, node 1 (the first travelled), facing 82.25 deg
DROPSHIP_START = {'position': [-2532.22, -825.94, -1148.55], 'yaw': 78.33, 'world_location_id': 13390}
DAWSON_DECK = [-2541.33, -827.42, -1148.27]   # his retail spot, measured in a client test against a retail video
VESNA = [-2527.5, -925.8, -1190.0]
CARETAKER = DAWSON_DECK   # where Dawson later stands (a client test against a retail video)
STAGES[418] = {
    'name': 'Intro',
    'triggers': [
        tr('vesna', 'start', [sp(17778, 'i_vesna', at=VESNA, no_attack=True, **PROP)]),
        # The intro as a retail video shows it (https://www.youtube.com/watch?v=z-pT1XFYwZU, timed in a client test against it;
        # times from the first arrival): the Caretaker (56685 "The Caretaker Disguise - Adventure Intro") appears on the deck of
        # the drop ship and says line 745369, the group green with the Transimulator
        # Synchronization (57750, a client test); 10 s later the ship sets off on its loop (Spline2 4643, 184 s) and keeps
        # circling, the Caretaker and Dawson riding on its deck; players who come later join the flying ship. His communicator
        # lines (534606, 534607, 12 s each) with line 745370 between them;
        # at 35 s he goes, the group desynchronizes (63103) and Dawson appears and says 162291, 162292 and 455316; at 59 s the
        # ship's door opens (StandState 4: a guess) and the group can jump. The lines' exact moments between are ours.
        # The ship's side doors are units of their own (Creature2 18338 / 28509 "Dominion Transport Door - Right / Left - Platform -
        # Hycrest Adventure", Platform units, derived), shut in flight; placed where a client test fitted them to a ship on the ground
        # (/c script spawn, /c place), moved onto the parked ship, and riding it, opened (StandState 4, as the game's doors) when the group may jump.
        tr('caretaker', 'signal:arrived', [sp(56685, 'i_caretaker', at=CARETAKER, yaw=-95.57, keep_height=True, ride=17722, no_attack=True, **PROP),
                                           sp(18338, 'i_ship_doors', at=[-2533.54, -827.08, -1161.6], yaw=79.55, keep_height=True, ride=17722, type=11, no_attack=True, **PROP),
                                           sp(28509, 'i_ship_doors', at=[-2536.78, -827.08, -1135.95], yaw=85.75, keep_height=True, ride=17722, type=11, no_attack=True, **PROP),
                                           {'aura': 'players', 'spell': 57750},
                                           {'say': 745369, 'by': 56685},
                                           {'timer': 'takeoff', 'ms': 10000},
                                           {'timer': 'caretaker1', 'ms': 3000}]),
        tr('takeoff', 'timer:takeoff', [{'launch': 17722}]),
        tr('caretaker1', 'timer:caretaker1', [{'talking_head': 534606, 'by': 56685, 'ms': 12000}, {'timer': 'caretaker_harm', 'ms': 13000}]),
        tr('caretaker_harm', 'timer:caretaker_harm', [{'say': 745370, 'by': 56685}, {'timer': 'caretaker2', 'ms': 4000}]),
        tr('caretaker2', 'timer:caretaker2', [{'talking_head': 534607, 'by': 56685, 'ms': 12000}, {'timer': 'caretaker_done', 'ms': 15000}]),
        tr('dawson', 'timer:caretaker_done', [{'despawn': 'i_caretaker'}, {'unaura': 'players', 'spell': 57750}, {'aura': 'players', 'spell': 63103},
                                              sp(18365, 'i_dawson', at=DAWSON_DECK, yaw=-95.57, keep_height=True, ride=17722, no_attack=True, **PROP),
                                              {'say': 162291, 'by': 18365}, {'timer': 'dawson2', 'ms': 8000}, {'timer': 'door', 'ms': 24000}]),
        tr('dawson2', 'timer:dawson2', [{'say': 162292, 'by': 18365}, {'timer': 'dawson3', 'ms': 8000}]),
        tr('dawson3', 'timer:dawson3', [{'say': 455316, 'by': 18365}]),
        tr('door', 'timer:door', [{'stand_state': 18338, 'state': 4}, {'stand_state': 28509, 'state': 4}]),
        # Vesna greets the group at the barn (line 160643) (reference: the
        # text; when it is said is a guess).
        tr('exit', 'done:189', [{'say': 160643, 'by': 17778}, {'log': 'the intro is over'}]),
    ],
}
DEFS[418] = {'sequence': [[2113], [2155], [189]], 'counts': {}, 'credit': {}}
BASIS[418] = ('Objectives 2113 (talk to Vice-Marshal Dawson), 2155 (a 20 s TimedWin: "Listen to the briefing"), 189 (meet Vesna Taranoft at WL13091; flag 0x10 completes the event) '
              'are in this order by their flags (2113 initial, 189 completes) (derived). The group starts in the drop ship (Creature2 17722, parked at the first node of Spline2 4643, 100 m above the barn) where Dawson stands, '
              'as the Jabbithole sightings and a retail video (https://www.youtube.com/watch?v=yzNJAjNUurc&t=0) show (reference); it jumps out to the barn for 189.')

# 420 The Farmer's Daughter ---------------------------------------------------------------------------------------------------------
# Where the archived Jabbithole database saw the two captives and who holds them (reference): Millithea once at each of three places, each with a
# cluster of Predator Drones round it; Prema (84 sightings) round three others, each time with the Shatterforce Responsebot (74 sightings). So each is
# at one of three places a run. The heights are the client's terrain. (captive, [guards]) per place.
MILLITHEA_AT = [
    ([-2479.0, -923.4, -1375.0], [[-2483.0, -923.8, -1368.0], [-2473.0, -923.5, -1379.0], [-2475.0, -923.6, -1366.0]]),
    ([-2473.0, -929.2, -1579.0], [[-2477.0, -929.9, -1573.0], [-2469.0, -929.6, -1572.0], [-2476.0, -929.4, -1585.0]]),
    ([-2290.0, -924.9, -1500.0], [[-2294.0, -924.6, -1494.0], [-2291.0, -924.9, -1489.0], [-2299.0, -924.2, -1493.0]]),
]
PREMA_AT = [
    ([-2512.0, -930.8, -1518.0], [[-2505.0, -931.2, -1512.0]]),
    ([-2362.0, -929.9, -1629.0], [[-2370.0, -929.5, -1626.0]]),
    ([-2258.0, -928.8, -1652.0], [[-2262.0, -928.0, -1660.0]]),
]


def held(trigger, captive, guard, places):
    """One of `places` at random: the captive there from the start, cowering (the client's Priority00 animation while 201 is open), and her guards."""
    return [tr('%s_%d' % (trigger, i + 1), 'signal:%s_%d' % (trigger, i + 1), [
        npc(captive, 's420_' + trigger, None, spots=[at]), sp(guard, 's420_%s_guards' % trigger, spots=guards)]) for i, (at, guards) in enumerate(places)]


STAGES[420] = {
    'name': "The Farmer's Daughter", 'rally': 1775,
    'triggers': [
        tr('farmer', 'start', [npc(17773, 's420_farmer', 24811, dx=-5, dz=5)]),
        tr('sites', 'done:1731', [{'signal': ['%s_%d' % (who, i) for i in (1, 2, 3)]} for who in ('millithea', 'prema')]),
        *held('millithea', 49490, 51026, MILLITHEA_AT),
        *held('prema', 17772, 18509, PREMA_AT),
        tr('millithea_free', 'activated:49490', [adv(201), {'leave': 's420_millithea', 'ms': 4000}], after='s420_millithea_guards'),
        tr('prema_free', 'activated:17772', [adv(201), {'leave': 's420_prema', 'ms': 4000}], after='s420_prema_guards'),
    ],
}
DEFS[420] = {'sequence': [[1731], [201]], 'counts': {}, 'credit': {}, 'script_only': [201]}
BASIS[420] = ('Objectives 1731 (talk to Farmer Tarquim Arcwulff, TG6711 = 17773) then 201 (rescue Prema Arcwulff 17772 and the milk maid 49490, TG6973; flag 0x10) (derived, flags). '
              'The guides (' + GS + '); the Shatterforce Responsebot, 43k health, is the largest '
              'mob (' + ML + '). Tarquim stands at Arcwulff Farm (WL24811). Each captive is at one of three places at random, where the archived Jabbithole database saw them: Millithea among Predator Drones, Prema by the Responsebot '
              '(reference). They stand there while the fight goes on; when it is won a player talks to each, she thanks the group and is gone a few seconds later (retail video: https://youtu.be/B48tvnxukb0?t=82, https://youtu.be/B48tvnxukb0?t=95, https://youtu.be/B48tvnxukb0?t=213). '
              'That a talk counts only once her guards are down is a guess, and so are three drones a place.')

# 421 The Science of Revenge ----------------------------------------------------------------------------------------------------------
STAGES[421] = {
    'name': 'The Science of Revenge', 'rally': 1775,
    'triggers': [
        tr('lab', 'start', [
            sp([50465, 50466, 17824], 's421_scientists', wl=40368, dx=0, dz=0, n=1, ring=12, aggro=False),
            sp([50473, 50476], 's421_farmers', wl=40368, dx=-14, dz=10, n=1, ring=4, passive=True, stationary=True, invulnerable=True, no_attack=True),
            sp(18575, 's421_field', wl=40368, dx=0, dz=0, passive=True, stationary=True, invulnerable=True, no_attack=True),
        ]),
        tr('groo', 'done:202', [sp(23503, 's421_groo', wl=40368, dx=0, dz=-6, aggro=True)]),
    ],
}
DEFS[421] = {'sequence': [[202], [1947]], 'counts': {'1947': 1}, 'credit': {'202': {'kill': [50465, 50466, 17824]}, '1947': {'kill': [23503]}}}
BASIS[421] = ('Objectives 202 (kill three Dominion Scientists "until one of them gives him up", KillEventObjectiveUnit) then 1947 (kill "Twitchy" Groo near Sinnatus\'s Barn, WL40368; flag 0x10) (derived). '
              'Scientists 50465 / 50466 are tagged "PE421 Tactical 1" (derived); Groo has 60,383 health (reference, ' + JH + 'twitchy-groo-33, Drop 5) and (' + ML + '). '
              'Which scientist is the third (17824) is a guess; the Cornered Farmers (50473 / 50476) are the lab\'s flavour (derived names, guess placement).')

# 422 Leveling the Field ----------------------------------------------------------------------------------------------------------------
PILE = 48056
# The thirteen places the archived Jabbithole database saw "Shield Parts" at (x, z: reference), on the terrain (derived).
SHIELD_PARTS = [
    [-2317, -925.6, -1312], [-2382, -922.6, -1302], [-2299, -925.1, -1327], [-2376, -924.2, -1279], [-2330, -922.9, -1338],
    [-2430, -922.2, -1402], [-2441, -922.9, -1403], [-2436, -922.1, -1388], [-2374, -923.4, -1293], [-2362, -923.8, -1290],
    [-2435, -922.9, -1405], [-2299, -923.5, -1345], [-2305, -923.0, -1357],
]
# The six places it saw the "Rebel Farmer" at, two in each of three buildings (x, z to a metre: reference), on the floor there (derived).
GRANARIES = [
    [-2479.5, -925.46, -1439.5], [-2488.5, -925.2, -1442.5], [-2289.4, -922.53, -1262.4], [-2281.5, -922.71, -1263.3],
    [-2447.5, -924.7, -1224.5], [-2436.5, -924.56, -1222.5],
]
# The client offers no press for a unit with neither an activate spell nor a `prerequisiteIdAnimState` in its Creature2 row (derived), and sends
# nothing for it. A trigger on such a unit fires for a player who has come this near (m; guess, the 5 m of the quest steps of the same kind).
REACH = 5.0
STAGES[422] = {
    'name': 'Leveling the Field', 'rally': 1775,
    'triggers': [
        tr('parts', 'start', [
            sp(PILE, 's422_parts', spots=SHIELD_PARTS, passive=True, stationary=True, invulnerable=True, no_attack=True),
            sp(50713, 's422_rebels', spots=GRANARIES, passive=True, stationary=True, invulnerable=True, no_attack=True),
            sp([17857, 17858], 's422_patrol_a', spots=ring(13115, 4, 4, 40, -30)),
            sp([17857, 17859], 's422_patrol_b', spots=ring(13115, 4, 4, -45, 35)),
            sp([17858, 17857], 's422_patrol_c', spots=ring(13115, 4, 4, -10, -60)),
        ]),
        tr('steal', 'activated:%d' % PILE, [{'aura': 'actor', 'spell': 57748}], repeat=True, needs='not_carrying', sets='carrying', despawn=True, returns_ms=30000),
        tr('give', 'activated:50713', [adv(1732), {'unaura': 'actor', 'spell': 57748}], repeat=True, needs='carrying', clears='carrying', reach=REACH),
    ],
}
DEFS[422] = {'sequence': [], 'counts': {}, 'credit': {}, 'succeed_with': {'1732': [191]}}
BASIS[422] = ('Objectives 191 (steal Shield Parts: the unit "Shield Parts" 48056 has the activate spell Stealing, 3 s cast, 49499, whose aura is "Carrying Shield Parts" 57748) and 1732 (return ten to Lysion\'s men in the granaries; both initial, 1732 completes) (derived). The client offers a part only while 191 is active (Prerequisite 22044 of its Creature2 row), so 191 succeeds with 1732 and not at the first part (derived). '
              '(' + ML + '). Thirteen parts (ten are needed) lie where the archived Jabbithole database saw them (reference, its positions of "Shield Parts"), and one that is taken is back at its place after 30 s, so that a part lost with its carrier (a death, the buff cancelled, a player who left) cannot leave the group short (guess). The client offers no press for the Rebel Farmer 50713 (no activate spell, no prerequisite: derived), so a carrier who comes within 5 m of one has handed the part over (guess). The three granaries are the buildings the same database saw the Rebel Farmers in, two in each '
              '(reference; near WL13111, WL38895 and WL13099); one part per trip (guess).')

# 423 The Great Escape ---------------------------------------------------------------------------------------------------------------------
# The three families live in the farmhouses of WL13099, WL13100 and WL13101 (derived: the client's rows stand in them). The archived Jabbithole
# database saw the twelve of them there and all along a way of 100 to 170 m each that ends at WL45919, WL45920 and WL45921, where it saw
# Dominion Soldiers and Techsmiths (reference; the order of the sightings is ours). The heights are the client's terrain (derived).
FAMILIES = {  # home, father, the way in stretches of 17 to 39 m, the patrol on the road, the ambush where the way ends
    'thatcher': {'home': 13099, 'father': 17884, 'way': [
        [[-2397.3, -924.8, -1226.1], [-2396.3, -924.5, -1227.6], [-2394.3, -925.5, -1230.7], [-2392.0, -925.6, -1234.3], [-2387.8, -926.1, -1241.2], [-2386.5, -925.9, -1243.5]],
        [[-2384.5, -925.6, -1246.5], [-2379.8, -925.4, -1248.5], [-2377.5, -925.1, -1249.5], [-2370.5, -923.8, -1246.5], [-2366.5, -923.1, -1240.5]],
        [[-2361.5, -922.3, -1234.5], [-2360.2, -922.2, -1231.8], [-2357.5, -922.6, -1226.5], [-2356.5, -922.4, -1215.5]],
        [[-2355.9, -922.2, -1207.1], [-2355.7, -922.0, -1204.3], [-2355.5, -921.5, -1201.5], [-2354.5, -920.7, -1195.7], [-2353.1, -919.9, -1187.0]],
    ], 'road': [[-2369.5, -924.0, -1240.5], [-2363.5, -922.6, -1240.5]],
    'ambush': [[-2347.1, -920.1, -1187.0], [-2356.1, -919.1, -1181.8], [-2356.1, -920.1, -1192.2]]},   # WL45919
    'bell': {'home': 13100, 'father': 50931, 'way': [
        [[-2266.2, -924.6, -1341.1], [-2266.7, -925.3, -1343.4], [-2267.8, -926.4, -1348.0], [-2268.2, -927.0, -1349.8], [-2269.2, -927.3, -1354.1], [-2269.5, -927.1, -1357.5], [-2274.5, -926.5, -1361.5]],
        [[-2276.5, -926.4, -1359.5], [-2278.5, -926.0, -1357.5], [-2278.8, -925.5, -1354.2], [-2279.5, -925.6, -1347.5], [-2283.5, -925.8, -1335.0], [-2287.5, -925.5, -1332.5]],
        [[-2288.5, -925.5, -1328.5], [-2288.5, -925.5, -1321.5], [-2289.8, -925.6, -1315.8], [-2291.2, -926.4, -1310.2], [-2292.5, -927.2, -1304.5]],
        [[-2289.8, -927.5, -1303.2], [-2287.2, -928.1, -1301.8], [-2284.5, -928.4, -1300.5], [-2281.0, -928.7, -1299.5], [-2277.5, -928.8, -1298.5], [-2268.5, -928.8, -1290.5]],
        [[-2257.5, -928.8, -1284.5], [-2245.1, -929.1, -1280.5], [-2242.0, -929.2, -1279.5], [-2235.5, -929.4, -1274.5]],
        [[-2230.5, -929.4, -1268.5], [-2224.3, -929.4, -1262.4]],
    ], 'road': [[-2295.5, -927.5, -1304.5], [-2289.5, -927.0, -1304.5]],
    'ambush': [[-2218.3, -929.9, -1262.4], [-2227.3, -929.3, -1257.2], [-2227.3, -929.6, -1267.6]]},   # WL45920
    'miller': {'home': 13101, 'father': 50935, 'way': [
        [[-2343.5, -927.2, -1493.5], [-2344.3, -926.9, -1491.5], [-2345.0, -927.0, -1489.8], [-2346.1, -927.9, -1487.1], [-2348.5, -927.8, -1481.0], [-2347.5, -927.8, -1477.8], [-2345.5, -926.2, -1472.2], [-2344.5, -925.7, -1469.5]],
        [[-2341.5, -925.3, -1467.5], [-2338.5, -925.1, -1465.5], [-2334.8, -925.3, -1465.5], [-2331.0, -925.7, -1465.5], [-2326.5, -925.7, -1457.0], [-2323.5, -926.0, -1457.0], [-2311.5, -926.0, -1457.0]],
        [[-2303.5, -926.1, -1456.5], [-2295.5, -926.6, -1460.5], [-2284.5, -927.5, -1466.0]],
        [[-2276.1, -928.5, -1467.5], [-2270.5, -928.8, -1468.5], [-2258.5, -929.1, -1474.5]],
        [[-2249.5, -929.5, -1476.5], [-2243.9, -929.5, -1479.1], [-2241.1, -929.3, -1480.5]],
    ], 'road': [[-2314.5, -926.0, -1457.0], [-2308.5, -926.0, -1457.0]],
    'ambush': [[-2235.1, -929.0, -1480.5], [-2244.1, -929.6, -1475.2], [-2244.1, -928.8, -1485.6]]},   # WL45921
}
s423 = [tr('start', 'start', [npc([f['father'] + i for i in range(4)], 's423_' + k, f['home'], n=1, ring=1.5) for k, f in FAMILIES.items()])]
for k, f in FAMILIES.items():
    s423 += [
        tr(k + '_go', 'activated:%d' % f['father'], [
            {'walk': 's423_' + k, 'id': 's423_' + k, 'path': f['way'], 'speed': 3.4, 'wait': 30},
            {'flags': 's423_' + k, 'set': {'stationary': False}},
            sp([17857, 17858], 's423_%s_road' % k, spots=f['road'], aggro=True),
        ], reach=REACH),
        tr(k + '_home', 'walked:s423_' + k, [sp([17857, 17857, 17859], 's423_%s_end' % k, spots=f['ambush'], aggro=True)]),
        tr(k + '_safe', 'cleared:s423_%s_end' % k, [adv(203), {'despawn': 's423_' + k}]),
    ]
STAGES[423] = {'name': 'The Great Escape', 'rally': 1772, 'triggers': s423}
DEFS[423] = {'sequence': [[203], [2171]], 'counts': {}, 'credit': {}}
BASIS[423] = ('Objectives 203 (help three families escape) then 2171 (return to the barn, WL13091; flag 0x10) (derived). The families are the 12 NPCs tagged "PE423 Merciful 2" (Bell 50931-50934, Miller 50935-50938) and "Side Mission #04" (Thatcher 17884-17887), '
              'all faction 762 (derived). (' + GS + ', ' + ML + '). '
              'The Thatchers live at WL13099, the Bells at WL13100 and the Millers at WL13101; each family goes the way the archived Jabbithole database saw it on, to WL45919, WL45920 and WL45921, where Dominion Soldiers and Techsmiths were seen (reference), at 3.4 m/s while a player is within 30 m; '
              'they meet a patrol half-way, and the three soldiers of the end come as an ambush (guess). No enemy attacks them: a retail video shows them duck during the fights, without a health bar (reference, https://www.youtube.com/watch?v=njFHvyNcXD8&t=546s).')

# 424 The Keymaster --------------------------------------------------------------------------------------------------------------------------
STAGES[424] = {
    'name': 'The Keymaster', 'rally': 1773,
    'triggers': [
        tr('agent', 'start', [sp(18445, 's424_fia', wl=13106, dx=0, dz=0, aggro=False)]),
        tr('w1', 'killed:18445', [sp(19130, 's424_w1', wl=13106, dx=0, dz=-6, aggro=True), sp(19115, 's424_w1', wl=13106, dx=0, dz=-6, n=3, ring=7, aggro=True)]),
        tr('w2', 'cleared:s424_w1', [sp(50677, 's424_w2', wl=13106, dx=0, dz=-6, aggro=True), sp(50676, 's424_w2', wl=13106, dx=0, dz=-6, n=3, ring=7, aggro=True)]),
        tr('codes', 'cleared:s424_w2', [npc(48129, 's424_codes', 13106, dx=0, dz=3)]),
    ],
}
DEFS[424] = {'sequence': [[209], [1971]], 'counts': {}, 'credit': {}}
BASIS[424] = ('Objectives 209 (activate the Encryption Codes 48129, TG6731, at WL13106) then 1971 (hide out in Ayita\'s Tavern, WL24804; flag 0x10) (derived). (' + ML + ') (' + GS + '). The Field Intelligence Agent has 28,076 health, a Superior (reference, ' + JH + 'field-intelligence-agent-33; map point (-2399, -1991) = WL13106); '
              'the agents are the "Intelligence Recovery Agent (Wave 1 / Wave 1 Leader / Wave 2 / Wave 2 Leader) - PE424 Tactical 2" rows (derived); three of the wave follow each leader (guess).')

# 425 Jailbreak ------------------------------------------------------------------------------------------------------------------------------
BLIMP = 49634
# The Warblimp's hull is a balloon with a flat top, 27 to 29 m above the model's origin, and the group stands on that top. The archived Jabbithole
# database saw the four Balance Stabilizers and the Navigation Array on it (reference, whole metres): with the model over the event's anchor, only
# one height (-854.25) and one facing put the top under all five (derived: the client's collision mesh). It is a Platform unit (CreationTypeEnum 11):
# sent as an ordinary unit it is not solid, and whoever rockets up falls through it.
DECK = dict(at=[-2639.12, -854.25, -1744.27], type=11, keep_height=True)
STABILIZERS = sp(18235, 's425_stabilizers', spots=[[-2646.5, -827.05, -1738.5], [-2633.5, -825.95, -1750.5], [-2644.5, -825.95, -1750.5], [-2632.5, -826.95, -1739.5]],
                 passive=True, stationary=True, invulnerable=True, no_attack=True, keep_height=True)
# The freed farmers' way from the cells to the gate, through places where the archived Jabbithole database saw the Hycrest Farmers (reference;
# their order is ours), round what stands in the yard (derived: the client's map).
FARMERS_WAY = [
    [[-2672.0, -880.9, -1752.0]],
    [[-2666.0, -880.9, -1745.0], [-2659.0, -881.0, -1740.0], [-2657.0, -881.0, -1741.0], [-2653.0, -881.0, -1747.0]],
    [[-2651.4, -880.9, -1754.0], [-2650.0, -880.5, -1760.4], [-2648.4, -880.9, -1766.0], [-2646.5, -880.8, -1774.5], [-2634.5, -880.8, -1786.5]],
]
# "Get the farmers past the guards": patrols. The archive saw a Soldier, a Shocktrooper and a Techsmith at the same places along these three lines
# (reference), which are read as three patrols that walk them back and forth (guess); the heights and the free way are the client's map (derived).
FARMERS_GUARDS = [
    [[-2672.5, -880.8, -1753.5], [-2672.5, -880.9, -1747.5], [-2670.5, -880.9, -1739.5], [-2665.5, -881.0, -1737.5]],
    [[-2653.5, -880.8, -1759.5], [-2652.5, -880.9, -1750.5], [-2649.5, -881.0, -1745.5], [-2647.5, -881.0, -1742.5], [-2641.5, -881.0, -1739.5]],
    [[-2635.5, -879.3, -1802.5], [-2626.5, -879.1, -1797.5], [-2629.5, -880.2, -1791.5], [-2620.5, -879.8, -1790.5]],
]


def patrol(group, way):
    """Three guards who walk `way` one behind the other: they start 2.5 m apart on its first stretch."""
    (x0, y0, z0), (x1, y1, z1) = way[:2]
    length = math.dist((x0, z0), (x1, z1))
    spots = [[round(a + (b - a) * 2.5 * i / length, 2) for a, b in ((x0, x1), (y0, y1), (z0, z1))] for i in range(3)]
    return sp([17857, 17858, 17859], group, spots=spots, patrol=way)


STILL = dict(PROP, no_attack=True)
STAGES[425] = {
    'name': 'Jailbreak', 'rally': 1776,
    'hazards': {},
    'triggers': [
        tr('cells', 'start', [
            npc([17992, 17993, 17994, 17995], 's425_farmers', 13108, n=1, ring=3),
            sp(48141, 's425_panels', at=[-2669.79, -878.5, -1771.37], yaw=180, keep_height=True, **STILL),   # on the front of the wall's brace
            sp([49122, 17859, 17858], 's425_guards0', spots=[[-2677.5, -880.9, -1765.5], [-2675.5, -880.8, -1761.5], [-2671.5, -880.9, -1757.5], [-2667.5, -880.9, -1763.5]]),
        ]),
        tr('freed', 'done:208', [
            {'despawn': 's425_farmers'},
            npc([18236, 18237, 18238, 18239, 18240], 's425_rebels', 13108, n=1, ring=3),
            {'walk': 's425_rebels', 'id': 's425_march', 'path': FARMERS_WAY[:1], 'speed': 3.2, 'wait': 40},
            patrol('s425_guards1', FARMERS_GUARDS[0]),
        ]),
        tr('p1', 'cleared:s425_guards1', [adv(1736)]),
        tr('p2', 'count:1736:1', [
            {'walk': 's425_rebels', 'id': 's425_march2', 'path': FARMERS_WAY[1:2], 'speed': 3.2, 'wait': 40},
            patrol('s425_guards2', FARMERS_GUARDS[1]),
        ]),
        tr('p2_down', 'cleared:s425_guards2', [adv(1736)]),
        tr('p3', 'count:1736:2', [
            {'walk': 's425_rebels', 'id': 's425_march3', 'path': FARMERS_WAY[2:], 'speed': 3.2, 'wait': 40},
            patrol('s425_guards3', FARMERS_GUARDS[2]),
        ]),
        tr('p3_down', 'cleared:s425_guards3', [adv(1736)]),
        tr('blimp', 'done:1736', [
            {'despawn': 's425_rebels'},
            {'activate': 1758},
            sp(18214, 's425_blimp', aggro=False, stationary=True, **DECK),
            STABILIZERS,
            sp(48254, 's425_jetpacks', spots=[[-2636.5, -881.0, -1780.5], [-2630.5, -881.0, -1778.5], [-2640.5, -881.0, -1775.5], [-2629.5, -880.8, -1788.5]], **STILL),
            sp(48255, 's425_rocketeers', spots=[[-2637.5, -881.0, -1775.5], [-2643.5, -881.0, -1774.5]], aggro=True),
        ]),
        tr('rocket', 'activated:48254', [{'push': 'actor', 'wl': BLIMP, 'dy': 29}], repeat=True),
        tr('again', 'retry:1758', [{'despawn': 's425_stabilizers'}, STABILIZERS], repeat=True),
        tr('overload', 'activated:18235', [adv(1758, 4), {'kill': 's425_blimp'}, adv(1737), {'despawn': 's425_stabilizers'}],
           window={'need': 4, 'ms': 11000}),
    ],
}
DEFS[425] = {'sequence': [[208], [1736], [1737], [2170]], 'counts': {}, 'credit': {}, 'may_fail': [1758], 'retry': [1758]}
BASIS[425] = ('Objectives 208 (free the imprisoned farmers: a Detention Center Control Panel 48141, TG6733), 1736 (get the farmers past the guards: a script objective of three; each group of guards on their way counts, guess), 1737 (destroy the Chua Warblimp, TG6753 = 18214 + 17991), '
              '1758 (overload the Balance Stabilizers 18235, TG6752, four within 11 s; flag 0x04 not required) and 2170 (hide in the farmhouse; flag 0x10) (derived). (' + ML + '). '
              'The client offers the one panel only while 208 is active and the stabilizers only while 1758 is (Prerequisites 19667 and 20749), so 1758 opens with the blimp and its 11 s start again when they run out, with new stabilizers if some had been used (guess); the jetpack puts the player on the blimp (the Rocketeering spell 46658 is a forced move; guess: a push). '
              'The overload\'s CSI minigame (Overloading (CSI) 49353) is the client\'s. The panel, the stabilizers, the jetpacks, the rocketeers, the guards and the farmers\' way are where the archived Jabbithole database saw them (reference); that three guards walk each of the three lines of sightings as a patrol is a guess. The blimp is over WL49634 (derived), at the height that puts the top of its hull under the stabilizers, and a Platform unit, which one can stand on (derived: its model).')

# 426 Breach of Protocol ------------------------------------------------------------------------------------------------------------------------
# Where the ambushers come from: places at which the archived Jabbithole database saw them, on the field and the road east and north of the mill, at the
# ground's height. Six at a time.
AMBUSH = [
    [[-2392, -910.4, -1748], [-2385, -910.4, -1754], [-2378, -910.4, -1761], [-2377, -910.4, -1769], [-2375, -910.4, -1777], [-2372, -910.4, -1784]],
    [[-2394, -910.4, -1754], [-2389, -910.4, -1760], [-2381, -910.4, -1767], [-2370, -910.4, -1756], [-2370, -910.4, -1769], [-2371, -910.4, -1778]],
    [[-2415, -905.9, -1761], [-2408, -906.8, -1760], [-2396, -910.4, -1748], [-2386, -910.4, -1748], [-2376, -910.4, -1753], [-2368, -910.4, -1762]],
    [[-2391, -910.4, -1757], [-2383, -910.4, -1762], [-2376, -910.4, -1774], [-2374, -910.4, -1786], [-2370, -908.5, -1790], [-2368, -910.4, -1748]],
]


def ambushers(n):
    return sp(17954, 's426_wave%d' % n, spots=AMBUSH[n - 1], aggro=True)


STAGES[426] = {
    'name': 'Breach of Protocol', 'rally': 1776,
    'triggers': [
        tr('ayita', 'start', [npc(56411, 's426_ayita', 13109, yaw=227.1, keep_height=True)]),
        tr('ambush', 'done:207', [
            sp(48373, 's426_boss', at=[-2396.5, A(13109)[1], -1781.5], yaw=227.1, keep_height=True, passive=True, stationary=True, invulnerable=True),
            ambushers(1),
        ]),
        *[tr('wave%d' % n, 'cleared:s426_wave%d' % (n - 1), [ambushers(n)]) for n in (2, 3, 4)],
        tr('ambusher_down', 'killed:17954', [adv(1767)], repeat=True),
        tr('duel', 'cleared:s426_wave4', [{'engage': 's426_boss'}]),
        tr('boss_down', 'cleared:s426_boss', [adv(1767)]),
        tr('boss_left', 'signal:arsenax_left', [adv(1767)]),
    ],
}
DEFS[426] = {'sequence': [[207], [1767]], 'counts': {'1767': 25}, 'credit': {}}
BASIS[426] = ('Objectives 207 (meet Ayita Sinnatus, TG8522 = 56411 "T3 Merciful", at WL13109: on the steps of the mill, looking out) then 1767 (survive the ambush; flag 0x10) (derived). '
              'Two retail videos (reference): the tracker counts the attackers still left, 25 at the start (https://www.youtube.com/watch?v=B48tvnxukb0&t=352s); Arsenax Severus stands at the mill\'s door beside Ayita, untouched, until '
              'one remains (t=372s, t=376s; also https://www.youtube.com/watch?v=fU8VxLH47Ag&t=975s): 24 Dominion Ambushers and him; at half his health he is immune, says that they win this round and is gone (26.7k of 58.9k when it shows, B48tvnxukb0 t=395s). '
              'The ambushers come from where the archived Jabbithole database saw them, outside the mill (reference); that they come in four waves of six, the next when one is down, is a guess (about six are seen at once, t=366s). '
              'Ambusher 17954 has 18,780 health (reference, ' + JH + 'dominion-ambusher-33). No buff spell of his exists in the tables, so there is nothing to dispel (guess).')

# 427 The Thresher Initiative -----------------------------------------------------------------------------------------------------------------
# The four Basement Entrances: the map has a leaning door of its own at each (reference: the archived Jabbithole database saw ours at the same
# whole metres), so each stands as that one does: its position, yaw and pitch (derived: the client's map props). A unit's model is turned half round
# against a map prop of the same rotation (a unit looks along -Z), so a prop's yaw and pitch become yaw + 180 and -pitch. The door reaches from
# -0.6 to 3.4 m of its origin along Z: without the half turn it stood in front of the map's (client test).
BASEMENT_DOORS = [([-2510.6, -886.46, -1802.9], 127.0, 11.8), ([-2597.99, -866.13, -1933.3], 134.9, -5.1),
                  ([-2365.5, -867.85, -2000.07], 180.0, -3.3), ([-2272.61, -872.76, -1905.61], 84.1, -22.2)]
# The archived Jabbithole database saw the Basement Exit at (-2505, -922, -1781), 8 m from its anchor WL38793, where one arrives (reference). It
# keeps whole metres, cut off towards zero (the four Basement Entrances and the Cellar Door against their anchors), so the door stood up to
# 1 m further into the cellar. The cellar has a door of its own there (prop 1196 of its dressing, at -2505.62, -922.91, -1781.36, yaw 0: derived);
# this one stands in front of it, so that it is seen and not inside the other one's frame.
BASEMENT_EXIT = [-2505.62, -922.95, -1781.8]
STAGES[427] = {
    'name': 'The Thresher Initiative', 'rally': 1773,
    'triggers': [
        tr('daggers', 'start', [
            npc(48397, 's427_daggers', 38788),
            npc(48397, 's427_daggers', 38784),
            npc(48397, 's427_daggers', 38787),
        ]),
        # the guards of the square, the gate and the street to the church, where retail sightings put them (as the video does: https://youtu.be/XsdZ2TV0kv4?t=166)
        tr('watch', 'start', [sp(17929, 's427_watch', at=at, yaw=yaw) for at, yaw in (
            ([-2475.5, -879.1, -1840.5], 0.0), ([-2489.5, -878.1, -1848.5], 270.0), ([-2476.5, -881.9, -1823.5], 180.0), ([-2485.5, -882.75, -1808.5], 90.0),
            ([-2481.5, -882.5, -1812.5], 90.0), ([-2286.5, -872.1, -1926.5], 0.0), ([-2292.5, -872.0, -1932.5], 0.0), ([-2333.5, -868.6, -1956.5], 90.0))]),
        tr('door', 'done:1771', [sp(48383, 's427_door', at=at, yaw=yaw, pitch=pitch, no_attack=True, **PROP) for at, yaw, pitch in BASEMENT_DOORS]
           + [sp(51080, 's427_exit', at=BASEMENT_EXIT, yaw=0.0, stays=True, no_attack=True, **PROP)]),
        tr('descend', 'activated:48383', [{'push': 'actor', 'wl': 38793}], repeat=True),
        tr('ascend', 'activated:51080', [{'push': 'actor', 'wl': 38789, 'dx': -2.4, 'dz': 1.8}], repeat=True, after_stage=True),
        tr('farmer', 'done:1962', [npc(48399, 's427_farmer', 38797, dx=0, dz=0)]),
        tr('perpetrators', 'done:2173', [
            sp(27148, 's427_ici', spots=[[-2500.0, -928.2, -1799.0], [-2507.0, -928.2, -1797.0], [-2504.0, -928.2, -1802.0]], aggro=True),
            sp(27150, 's427_ici', at=[-2503.0, -928.2, -1794.0], aggro=True),
        ]),
        tr('done', 'cleared:s427_ici', [adv(563)]),
    ],
}
DEFS[427] = {'sequence': [[1771], [1962], [2173], [563]], 'counts': {'563': 1}, 'credit': {}, 'locations': {'1962': 38797}}
BASIS[427] = ('Objectives 1771 (investigate two disappearances: Bloodstained Daggers 48397), 1962 (go into the basement by the Basement Entrance 48383; the row has no anchor of its own: the basement, WL38797, is its area), 2173 (investigate the Dead Farmer 48399 at WL38797) and 563 (kill the perpetrators; '
              'flag 0x10) (derived). (' + ML + '). The ICI Assassin (19,858 health) and ICI Agent Corkus (39,617) stand where the archived database saw them most, in the west half of the basement (reference, ' + JH + 'ici-assassin-33, ici-agent-corkus-33; Drop 3). '
              'The basement lies 44 m under the town (WL38797 at -927, the terrain above it at -883.5: derived), so its door has to stand in the town: the archived Jabbithole database saw the Bloodstained Dagger at WL38788, WL38784 and WL38787, '
              'the Basement Entrance at WL38789, WL38790, WL38791 and WL38792 and the Basement Exit (51080, "PE427 Tactical 3") at (-2505, -922, -1781), 8 m from WL38793, where one arrives (reference). Eight Hycrest Watchmen (17929) stand at the gate, on the town square and on the street to the church while the stage runs, each where the archived database saw one (reference; the video shows them there: https://youtu.be/XsdZ2TV0kv4?t=166; that these eight belong to this stage: guess). Any two of the three daggers count; the group may use any of the four entrances, and all lead to WL38793 (guess: retail may have opened one of them at a time); the exit leads back to the front of the entrance right above it, WL38789 (guess), and stays when the stage is done, so that nobody is locked in. '
              'Each player uses the doors for themselves and as often as they like, so one who died and woke at the start can come back (guess).')

# 428 Midnight Counterstrike --------------------------------------------------------------------------------------------------------------------
# The nine places the archived Jabbithole database saw a "Pile of Parts" at (x, z: reference), on the terrain (derived).
WEAPON_PARTS = [
    [-2451, -921.9, -1367], [-2421, -921.2, -1405], [-2474, -925.6, -1302], [-2482, -924.6, -1335], [-2434, -924.9, -1435],
    [-2462, -928.0, -1269], [-2406, -923.5, -1447], [-2460, -923.1, -1391], [-2495, -925.8, -1370],
]
STAGES[428] = {
    'name': 'Midnight Counterstrike', 'rally': 1772,
    'triggers': [
        tr('parts', 'start', [
            sp(17955, 's428_parts', spots=WEAPON_PARTS, passive=True, stationary=True, invulnerable=True, no_attack=True),
            npc(21647, 's428_lysion', 40202),
            sp([17857, 17858], 's428_patrol', spots=ring(13186, 4, 4, 30, -30)),
        ]),
        tr('ammo', 'done:1950', [
            npc(49285, 's428_turrets', 40202, dx=8, dz=-8),
            sp(17991, 's428_blimps', wl=40202, dx=-30, dz=-30, dy=26, n=2, ring=18, aggro=True, stationary=True),
            {'timer': 'flak', 'ms': 45000},
        ]),
        tr('flak', 'timer:flak', [{'kill': 's428_blimps'}]),
        tr('run', 'active:1956', [
            sp(21913, 's428_mines', at=mid(40202, 13091, 0.2), n=1, ring=9, passive=True),
            sp(21913, 's428_mines', at=mid(40202, 13091, 0.5), n=1, ring=9, passive=True),
            sp(21913, 's428_mines', at=mid(40202, 13091, 0.8), n=1, ring=9, passive=True),
        ]),
        tr('home', 'done:1956', [{'kill': 's428_blimps'}, {'despawn': 's428_mines'}, adv(193)]),
    ],
}
DEFS[428] = {'sequence': [[192], [1946], [1950], [1956], [193]], 'counts': {}, 'credit': {}}
BASIS[428] = ('Objectives 192 (get to Sinnatus\'s barn, WL13186), 1946 (gather five Weapon Parts, TG6921 = Pile of Parts 17955), 1950 (give Lysion the ammo, TG7290 = 21647, WL40202), 193 (take out the Warblimps overhead; flag 0x10) and 1956 (return to the Exile safehouse "as fast as you can. And don\'t look back!", WL13091) (derived). '
              '(' + ML + '). The order 1956 before 193 follows the flags (193 completes the event); the Anti-Air Turret 49285 and the Mine Bomb 50596 are '
              '"T3 Escape" rows (derived): the turrets stand by Lysion, the Land Mines (21913, Detonate 29061: a 10 m circle, knockdown) are on the way home, the nine piles lie where the archived Jabbithole database saw them (reference); the Warblimps fire until Lysion\'s flak takes them down after 45 s or the group is home (guess).')

# 429 Clearance ------------------------------------------------------------------------------------------------------------------------------
# The five places by the checkpoint (WL24880) at which the archived Jabbithole database saw parked Securitybots again and again (67 sightings of
# all, most of them bots that a player drove), and 47 of its 88 sightings of the Fleeing Farmers, at least 1.5 m apart: the rows between the barbed
# wire before the gate (x, z to a metre: reference), on the terrain there (derived).
SECURITYBOTS = [
    [-2349.5, -922.5, -1305.5], [-2351.5, -924.62, -1282.5], [-2392.5, -924.12, -1283.5], [-2375.5, -923.5, -1290.5], [-2388.5, -921.75, -1307.5],
]
FLEEING_FARMERS = [
    [-2328.5, -923.88, -1245.5], [-2326.5, -924.25, -1245.5], [-2338.5, -923.75, -1244.5], [-2336.5, -923.62, -1244.5], [-2340.5, -923.88, -1243.5], [-2334.5, -923.62, -1243.5],
    [-2324.5, -924.25, -1243.5], [-2341.5, -923.88, -1241.5], [-2334.5, -923.75, -1241.5], [-2324.5, -924.0, -1241.5], [-2329.5, -923.88, -1240.5], [-2341.5, -923.88, -1239.5],
    [-2334.5, -923.88, -1239.5], [-2340.5, -923.88, -1237.5], [-2324.5, -923.75, -1237.5], [-2340.5, -923.75, -1235.5], [-2335.5, -923.88, -1235.5], [-2330.5, -923.88, -1235.5],
    [-2324.5, -923.75, -1234.5], [-2335.5, -923.88, -1233.5], [-2339.5, -923.75, -1232.5], [-2335.5, -923.88, -1231.5], [-2330.5, -923.88, -1230.5], [-2338.5, -923.75, -1229.5],
    [-2335.5, -923.88, -1228.5], [-2324.5, -923.88, -1227.5], [-2339.5, -923.75, -1226.5], [-2335.5, -923.88, -1225.5], [-2339.5, -923.75, -1224.5], [-2330.5, -923.88, -1224.5],
    [-2336.5, -923.75, -1223.5], [-2325.5, -923.88, -1223.5], [-2336.5, -923.75, -1221.5], [-2330.5, -923.88, -1221.5], [-2331.5, -923.88, -1219.5], [-2325.5, -923.88, -1218.5],
    [-2331.5, -923.88, -1215.5], [-2337.5, -923.88, -1212.5], [-2331.5, -923.88, -1211.5], [-2338.5, -923.75, -1210.5], [-2332.5, -923.75, -1207.5], [-2338.5, -923.75, -1206.5],
    [-2332.5, -923.75, -1205.5], [-2333.5, -923.75, -1202.5], [-2338.5, -923.75, -1201.5], [-2337.5, -923.75, -1198.5], [-2334.5, -923.75, -1198.5],
]
STAGES[429] = {
    'name': 'Clearance', 'rally': 1774,
    'triggers': [
        tr('bots', 'start', [
            sp(48438, 's429_bots', spots=SECURITYBOTS, passive=True, stationary=True, invulnerable=True, no_attack=True),
            sp([49118, 50378], 's429_guards', wl=24880, dx=10, dz=-20, n=2, ring=5),
            sp([48434, 50805], 's429_farmers', spots=FLEEING_FARMERS, passive=True, stationary=True, invulnerable=True, no_attack=True),
        ]),
        tr('hack', 'activated:48438', [adv(541)], repeat=True, despawn=True, returns_ms=30000),
        tr('reinforcements', 'done:541', [sp([50378, 50834], 's429_reinforcements', wl=39184, dx=20, dz=-14, n=2, ring=5)]),
        tr('scan', 'scanned:48434', [adv(1923)], repeat=True, despawn=True),
        tr('scan2', 'scanned:50805', [adv(1923)], repeat=True, despawn=True),
        tr('approved', 'done:1923', [{'dismount': 48438}]),
    ],
}
DEFS[429] = {'sequence': [[541, 1923], [2167]], 'counts': {'1923': 42}, 'credit': {}}
BASIS[429] = ('Objectives 541 (hack the Securitybot, TG1994 = faction 219: "Securitybot (Vehicle) - PE429 Merciful 4"; both initial by their flags, and the client offers the bot only while 1923 is active, Prerequisite 20789), 1923 (scan Fleeing Farmers 48434 / 50805 to approve them for travel, at WL39184, r18) and 2167 (meet Ayita in the farmhouse, WL39450; flag 0x10) (derived). '
              '(' + ML + '). A player who uses a parked bot rides one with ActionBarShortcutSet 440 (the scan, Spell4 46792 "Security Clearance": a cone of 10 m whose area group, TargetGroup 6786, is the two farmers) and creatures leave the pilot alone (Piloting Security Bot 49814: AggroImmune) (derived; that it is a ride of ours and set 440 rather than its twin 1572: guess). '
              '42 farmers are to be scanned, who stand in rows between barbed wire before the gate (retail video: https://youtu.be/B48tvnxukb0?t=446; the places are sightings). A used bot is back at its place after 30 s (guess). The Guardbots (17,030 health, Drop 4) stand at (-2323, -1439) in the Raid Warning silo and by the checkpoint (reference, ' + JH + 'dominion-guardbot-33).')

# 430 Raid Warning --------------------------------------------------------------------------------------------------------------------------
RW_VIDEO = 'https://www.youtube.com/watch?v=sJxeHRUsXWs'
# (disarm, attackers, skiff, its place, the three places on the terrain round the attackers' WorldLocation2)
SKIFFS = [(1814, 2161, 50448, 13130, [[-2279.16, -925.88, -1360.18], [-2276.66, -926.25, -1358.18], [-2281.66, -925.5, -1358.18]]),
          (1815, 2162, 50449, 13111, [[-2503.16, -928.88, -1427.4], [-2500.66, -929.0, -1425.4], [-2505.66, -929.0, -1425.4]]),
          (1816, 2163, 50450, 38895, [[-2298.33, -926.25, -1284.76], [-2295.83, -926.13, -1282.76], [-2300.83, -926.13, -1282.76]])]
# Who comes goes by which skiff it is, the first, second or third, not by the place.
ATTACKERS = [[18516, 18517, 18517], [17949, 49118, 49118], [17949, 17949, 17949]]
s430 = [tr('vesna', 'start', [npc(17778, 's430_vesna', 38898, dx=3, dz=3), npc(48534, 's430_skiff', 38898, dx=-4, dz=4)])]
for disarm, attack, skiff, wl, places in SKIFFS:
    s430 += [
        tr('skiff_%d' % disarm, 'active:%d' % disarm, [npc(skiff, 's430_skiff_%d' % disarm, wl, dx=0, dz=0, keep_height=True)]),
        tr('left_%d' % disarm, 'done:%d' % disarm, [{'despawn': 's430_skiff_%d' % disarm}, {'activate': attack}, {'signal': 'attack_%d' % attack, 'in_turn': 'attack'}]),
    ]
    # (counted by the group, not by the kind: Trackers and Lizards walk the map as well)
    s430 += [tr('down_%d' % attack, 'fell:s430_attack_%d' % attack, [adv(attack)], repeat=True)]
    s430 += [tr('attack_%d_%d' % (attack, n + 1), 'signal:attack_%d_%d' % (attack, n + 1), [sp(who, 's430_attack_%d' % attack, spots=places, aggro=True)])
             for n, who in enumerate(ATTACKERS)]
STAGES[430] = {'name': 'Raid Warning', 'rally': 1776, 'triggers': s430}
DEFS[430] = {'sequence': [[205], [1814, 1815, 1816, 2161, 2162, 2163], [2169]], 'script_activates': [2161, 2162, 2163],
             'counts': {'1814': 1, '1815': 1, '1816': 1, '2161': 3, '2162': 3, '2163': 3},
             'credit': {}}
BASIS[430] = ('Objectives 205 (an 18 s TimedWin at the barn: "Wait for Vesna to inspect the Weapons Skiff acquired by Thrumfort\'s team", WL38898), 1814 / 1815 / 1816 (disarm the skiffs 50448 / 50449 / 50450 at the farmhouse, the silo and the silo by Checkpoint Gamma: ActivateTargetGroup), '
              '2161 / 2162 / 2163 (eliminate the Dominion attackers at each: WL40215, WL40216, WL40217) and 2169 (report to Vesna at the Arcwulff Farmhouse; flag 0x10) (derived). (' + GS + '). '
              'The memory game is the client\'s (Disarming (CSI) 48637). All three skiffs are open at once, in any order, each with its three attackers when it is disarmed and no wait between (retail video: ' + RW_VIDEO + '&t=850s, t=934: reference), so the client\'s three further 18 s waits 2148-2150 stay unused. '
              'The attackers go by the order: a Dominion Tracker 18516 and two Tracking Lizards 18517 first (t=940), an Engineering Officer 17949 and two Guardbots 49118 second (t=996), Engineering Officers last (t=1030: two are seen, the third is a guess); '
              'the archived Jabbithole database saw each kind at more than one of the places (reference). They stand at the three WorldLocation2 of their objectives (derived), 2 to 3 m apart (guess).')

# 431 The Underground ---------------------------------------------------------------------------------------------------------------------------
BUNKER, DISK = 40635, 13112   # the two ends of the tunnel: the Bunker Door and the Datadisk
# The Cellar Door: WL40634's place at the height the archived Jabbithole database saw it (-930.0 to -931.0: reference). Its model is a pair of
# planks that rise from 0.45 to 3.4 m above its origin towards its front (derived): the low end lies in the ground (terrain -929.9), the high
# end leans towards the barn, and WL38816, where one comes up again, is before the low end (guess: the way round, the exact height).
# The Bunker Door faces the end of the tunnel where one arrives (WL38785, WL38835: guess).
CELLAR, CELLAR_YAW = [-2377.23, -930.9, -1539.92], 142.7
STAGES[431] = {
    'name': 'The Underground', 'rally': 1776,
    'hazards': {'rocks': {'spell': 46833, 'wl': DISK, 'radius': 200.0, 'count': 2, 'every_ms': 6000, 'first_ms': 5000, 'jitter_ms': 1500, 'linger_ms': 2800}},
    'triggers': [
        tr('cellar', 'start', [sp(48462, 's431_cellar', at=CELLAR, yaw=CELLAR_YAW, no_attack=True, **PROP), sp(21647, 's431_lysion', at=[-2508.5, -918.5, -1678.5], **STILL)]),
        tr('down', 'activated:48462', [
            {'hazard': 'rocks', 'on': True},
            sp(49464, 's431_mines', at=[-1821.9, -1048.9, -2106.9], passive=True, stationary=True),
            sp(49464, 's431_mines', at=[-1870.0, -1049.2, -2077.0], passive=True, stationary=True),
            npc(50577, 's431_bunker', BUNKER, yaw=-176.0, stays=True),
            npc(48457, 's431_disk', DISK),
        ]),
        tr('enter', 'activated:48462', [{'push': 'actor', 'wl': 38835}], repeat=True),
        tr('agents', 'done:204', [
            sp([27148, 27148, 27150], 's431_ici', spots=[[-1881.8, -1050.3, -2046.1], [-1878.5, -1050.3, -2040.3], [-1885.2, -1050.3, -2036.9]], aggro=True),
            sp([27148, 27148], 's431_ici', spots=[[-1835.0, -1049.8, -2105.6], [-1828.6, -1048.8, -2102.3]], aggro=True),
        ]),
        tr('out', 'cleared:s431_ici', [adv(1960)]),
        tr('safe', 'done:1960', [{'hazard': 'rocks', 'on': False}]),
        tr('up', 'activated:50577', [{'push': 'actor', 'wl': 38816}], repeat=True, after_stage=True),
    ],
}
DEFS[431] = {'sequence': [[204], [1960], [2168]], 'counts': {'1960': 1}, 'credit': {}}
BASIS[431] = ('Objectives 204 (recover the Datadisk 48457, TG6799, "from the tunnels beneath the rubble of Sinnatus\'s Barn", WL38816), 1960 (protect the Datadisk from ICI Agents) and 2168 (meet Lysion at the farmhouse near Hycrest, WL39000; flag 0x10) (derived). '
              '(' + ML + ') (' + GS + '). '
              'Sinnatus\'s Armory is the tunnel between WorldLocation2 38835 / 40635 and 13112, with WL38848-38892 strung along it from the one to the other (zones 1374 and 1326, derived). The archived Jabbithole database saw the Cellar Door at WL40634 (the barn, 3 m under the row\'s height, on the ground), the Bunker Door at WL40635 and the Datadisk at WL13112 (reference): '
              'the group comes in by the Bunker Door, the disk is at the far end and they run back. The doors are teleports of the player who uses them, as often as they are used, so that one who died and woke at the start can come back (guess); Falling Rocks (46833: a 7 m circle, 2 s cast, stun 2.5 s) '
              'fall on two players every 6 s from the first way down until the agents are dead, Collapsing Mines (49464) and the agents stand on positions of WL38848-38892 (guess: cadence, count, which of them).')

# 432 All Aboard ----------------------------------------------------------------------------------------------------------------------------------
CHECK = 13143
# The train is the client's: PE432's own Platform units (Creature2, "T5 Mercy") and the three splines whose nodes run down the road to
# WL13143. The lead car's (4508) ends there after 179.7 s, which is the 180 s of the two objectives; the other two (15012, 14981) are the same road
# from 49 and 101 m further back, so the cars keep that distance when all three start together, and stand behind the lead car when it stops.
# Places aboard are relative to the car: they are read from its model (PRP_Vehicle_Train_Imperiummilitary.m3), whose front is turned to our +z: sandbagged
# deck 6.05 from z 8, roof 12.0, cabin floor 3.82, doorways 5 m wide and 7.6 m high in the middle of both sides (x 3.7 to 7.5, z -2.5 to 2.5), the cabin's
# hold behind them (z -2.5 to -13, x to 4). The shield's model (PRP_Door_Generic_Forcefield_000.m3) is 6.1 x 7.0 m at its scale of 0.25.
LEAD, CARS = [-2584.8, -916.3, -1633.9], (([-2570.8, -910.3, -1680.3], 15012), ([-2559.6, -908.5, -1731.4], 14981))
FARMERS432 = [17992, 17993, 17994, 17995]


def aboard(ids, group, car, spots, **kw):
    return sp(ids, group, aboard=car, spots=spots, **kw)


SHIELDS = aboard(48890, 's432_shields', 's432_lead', [[-5.6, 4.4, 0.0], [5.6, 4.4, 0.0]], yaw=90, type=11, keep_height=True, **STILL)


def troops(group, bots, shocks):
    return [sp(49118, group, spots=bots, aggro=True), sp(17858, group, spots=shocks, aggro=True)]


STAGES[432] = {
    'name': 'All Aboard', 'rally': None,
    'hazards': {
        'cannon': {'caster': 50761, 'spell': 49944, 'wl': 13142, 'radius': 60.0, 'count': 3, 'every_ms': 15000, 'first_ms': 7000, 'jitter_ms': 8000, 'linger_ms': 4000},
        'pulse': {'caster': 50761, 'spell': 49969, 'wl': 13142, 'radius': 60.0, 'count': 1, 'every_ms': 22000, 'first_ms': 16000, 'jitter_ms': 8000, 'linger_ms': 9000, 'turned': True},
    },
    'triggers': [
        tr('ayita', 'start', [npc(48032, 's432_ayita', 39450, dx=2, dz=2)]),
        tr('road', 'active:1976', [adv(1976)]),
        tr('train', 'active:190', [
            sp(17741, 's432_lead', at=LEAD, rail=4508, type=11, keep_height=True, **STILL),
            *[sp(48971, 's432_car%d' % (i + 1), at=at, rail=spline, type=11, keep_height=True, **STILL) for i, (at, spline) in enumerate(CARS)],
            *[aboard(48972, 's432_cage%d' % i, 's432_car%d' % i, [[0.0, 6.3, 0.0]], type=11, keep_height=True, **STILL) for i in (1, 2)],
            *[aboard(FARMERS432, 's432_captives%d' % i, 's432_car%d' % i, [[-2.0, 7.1, -3.0], [2.0, 7.1, -1.0], [-1.0, 7.1, 1.5], [1.5, 7.1, 4.0]], keep_height=True, **STILL) for i in (1, 2)],
            aboard(17742, 's432_guards', 's432_lead', [[-4.0, 6.1, 13.0], [4.0, 6.1, 13.0], [-3.5, 6.1, 16.5], [3.5, 6.1, 16.5]], yaw=180, type=13, keep_height=True),
            aboard(26360, 's432_guards', 's432_lead', [[-3.0, 12.0, 3.0], [3.0, 12.0, 3.0]], yaw=180, type=13, keep_height=True),
            aboard(19110, 's432_gun', 's432_lead', [[0.0, 12.0, -9.0]], yaw=180, type=13, keep_height=True),
            aboard(50775, 's432_lever', 's432_lead', [[0.0, 6.1, 10.2]], keep_height=True, **STILL),
            aboard(17939, 's432_drive', 's432_lead', [[0.0, 3.9, -7.8]], keep_height=True, **STILL),
            SHIELDS,
        ]),
        tr('lever', 'activated:50775', [{'despawn': 's432_shields'}, {'timer': 's432_shields_up', 'ms': 30000}], repeat=True),
        tr('shields_up', 'timer:s432_shields_up', [SHIELDS], repeat=True),
        # (the client may also use it without its activate spell, which the event does not count for a unit that has one)
        tr('plant', 'activated:17939', [adv(190)]),
        tr('planted', 'done:190', [adv(2301, 6), {'cancel': 's432_shields_up'}, {'despawn': 's432_shields'}, {'despawn': 's432_lever'}]),
        tr('trap', 'done:1887', [
            {'halt': 's432_lead'}, {'halt': 's432_car1'}, {'halt': 's432_car2'},
            aboard(18502, 's432_blast', 's432_lead', [[0.0, 6.0, -6.0], [0.0, 6.0, 12.0]], keep_height=True, **STILL),
            {'visual': 's432_blast', 'effect': 912},
            {'kill': 's432_guards'}, {'kill': 's432_gun'}, {'despawn': 's432_drive'},
            {'timer': 's432_ambush', 'ms': 30000},
        ]),
        tr('wave1', 'timer:s432_ambush', [
            sp(50900, 's432_dome', at=[-2320.2, -924.2, -1436.0], type=11, **STILL),
            *troops('s432_w1', [[-2324.0, -923.2, -1429.0], [-2333.0, -922.2, -1424.0]], [[-2315.0, -923.0, -1420.0], [-2308.0, -925.0, -1432.0]]),
        ]),
        tr('wave2', 'cleared:s432_w1', [adv(1868), *troops('s432_w2', [[-2329.0, -923.2, -1434.0], [-2321.0, -923.0, -1424.0]], [[-2312.0, -923.5, -1424.0], [-2337.0, -923.0, -1436.0]])]),
        tr('boss', 'cleared:s432_w2', [adv(1868), sp(50758, 's432_boss', at=[-2318.0, -924.1, -1433.0], aggro=True),
                                       {'hazard': 'cannon', 'on': True}, {'hazard': 'pulse', 'on': True}]),
        tr('mkii', 'killed:50758', [{'hazard': 'cannon', 'on': False}, {'hazard': 'pulse', 'on': False}, {'despawn': 's432_dome'}, adv(1868), adv(2165)]),
    ],
}
DEFS[432] = {'sequence': [[1975], [1976], [190, 2301], [1887], [1868, 2165]], 'same_clock': {'1887': 190}, 'counts': {'1975': 1, '1976': 1, '2301': 6}, 'credit': {'2301': {'kill': [17742, 26360]}}, 'may_fail': []}
RETAIL432 = 'https://www.youtube.com/watch?v=B48tvnxukb0'
BASIS[432] = ('Objectives 1975 (talk to Ayita in the safe house, WL39450), 1976 (get to the farmers), 1887 (a 180 s TimedWin: "Wait for Ayita to spring the trap at the checkpoint", WL13143) with 190 (plant explosives in the transport: a 180 s limit, the PEC Drive System 17939, TG6862) '
              'and 2301 (kill the guards), which the client shows one after the other under the same countdown (reference, ' + RETAIL432 + '&t=556s: 2:13 to plant, &t=684s: 0:05 to the trap), then 1868 (three waves of troops) and 2165 (the Suppressionbot Mk. II); no row has flag 0x10, so the event ends when every required Main objective is done (derived). The course is a retail recording\'s (reference, ' + RETAIL432 + ' from 8:55): '
              'the clock runs as soon as the group is out of the house, so 1976 is passed at once; the train drives down the road for those 180 s; four Suppression Specialists with flamethrowers on the lead car\'s rear deck and two Suppression Snipers on its roof are the six of 2301, the Tank Gun beside them does not count; '
              'the Force Field Lever on the deck takes down the shields of the cabin\'s two doors, inside it the drive system takes the charge; at 0 the lead car blows up and the train stands; 31 s later a dome closes over the field and the first wave stands there (Guardbots and Shocktroopers), the second follows, the third is the Suppressionbot alone, '
              'while the Battlecruiser above fires on the field (the Orbital Strike Cannon 49944 and Pulse 49969 of its unit 50761). The cars, their three splines and the 180 s of the first are the client\'s (derived), the places aboard from the car\'s model and the archived Jabbithole sightings along the road (derived / reference). '
              'Guess: how long the shields stay down (30 s; Ayita says it will not be long), two Guardbots and two Shocktroopers a wave and where they stand, how often the cannon and the pulse come, the visual of the blast, and that guards still alive count when the charge is planted and die in the blast. A failed 190 fails the stage and it starts again (the director\'s rule, guess).')

# 433 Priority Target -------------------------------------------------------------------------------------------------------------------------------
CHURCH, RALLY433 = 45046, 45894
# The Security Controls are furniture of the buildings: two desks of the Town Hall and a control panel of the barracks, each a prop of the building's
# layout (derived: the client's own map; the prop is (its id in the layout << 32) | the building's id on the map). The unit takes the prop's place and turn
# (the client draws a unit turned by half a turn). (prop, position, yaw, pitch, the two guards beside it)
SYSTEMS = [((50 << 32) | 5295088, [-2522.85, -879.81, -1832.79], 128.5, None, [[-2518.5, -879.75, -1825.5], [-2521.5, -879.75, -1828.5]]),
           ((96 << 32) | 5295088, [-2493.47, -881.09, -1797.67], -140.3, None, [[-2498.5, -881.06, -1800.5], [-2494.5, -881.06, -1804.5]]),
           ((189 << 32) | 5295788, [-2360.01, -863.37, -1974.16], 87.4, 38.1, [[-2365.5, -864.29, -1973.5], [-2370.5, -864.29, -1968.5]])]
# The open front of the church, 10 m wide between its two pillars (derived: the client's own map); the force field is 25 m wide.
CHURCH_FRONT, CHURCH_FRONT_YAW = [-2311.3, -868.35, -1881.4], 69.0
STAGES[433] = {
    'name': 'Priority Target', 'rally': None,
    'triggers': [
        tr('systems', 'start', [
            *[sp(49485, 's433_systems', at=at, yaw=yaw, prop=prop, keep_height=True, no_attack=True, **dict(PROP, **({'pitch': pitch} if pitch else {}))) for prop, at, yaw, pitch, _ in SYSTEMS],
            *[sp(17745, 's433_watch', spots=guards) for *_, guards in SYSTEMS],
            sp([17733, 17734, 17735, 17736, 17737, 17738], 's433_crowd', spots=ring(RALLY433, 6, 9, -20, 20), passive=True, stationary=True, invulnerable=True, no_attack=True),
            sp(27205, 's433_door', at=CHURCH_FRONT, yaw=CHURCH_FRONT_YAW, keep_height=True, type=11, no_attack=True, **PROP),
        ]),
        tr('open', 'done:1969', [
            {'despawn': 's433_door'},
            sp(32047, 's433_rebel', at=[-2322.7, -868.59, -1887.0], yaw=69.0, no_attack=True, **PROP),
        ]),
        tr('arsenax', 'done:780', [
            sp(17928, 's433_boss', wl=CHURCH, dx=0, dz=0, faction=219, passive=True, stationary=True, invulnerable=True),
        ]),
        tr('guards', 'done:2177', [
            # (the second one's own faction in the client's table is 219, friendly to everybody: nobody could fight him, and Severus would never turn)
            sp([17932, 52719], 's433_guard', wl=CHURCH, dx=0, dz=-14, n=1, ring=6, aggro=True, faction=1452),
        ]),
        tr('hostile', 'cleared:s433_guard', [
            adv(196, 2),
            {'faction': 's433_boss', 'to': 1452},
            {'engage': 's433_boss'},
        ]),
    ],
}
DEFS[433] = {'sequence': [[1969], [780], [195], [2177], [196]], 'counts': {'196': 3}, 'credit': {'196': {'kill': [17928]}}}
BASIS[433] = ('Objectives 1969 (disable three Security Controls 49485, "T5 Assassinate"), 780 (gather outside the church, WL45894, r10), 195 (confront Arsenax Severus, TG7505 = 17928, at WL45046), 2177 (a 21 s TimedWin: "Listen to Arsenax Severus") and 196 (assassinate him; flag 0x10) (derived). '
              '(' + ML + '; ' + GS + '). '
              'The three Security Controls are two desks of the Town Hall and a control panel of the barracks themselves: furniture of the client\'s map where the archived Jabbithole database saw the Security Controls (derived places, reference), and the whole desk lights up in a retail video (' + RW_VIDEO + '&t=1144s, t=1165, t=1220: reference). '
              'Two Shatterforce Troopers 17745 guard each, at places where that database saw them (reference; two each: guess). The Hycrest Church Door 27205, a force field 25 m wide, closes the open front of the church (derived model and opening; that it stands there: guess) until the third control is off, which the game then reports (t=1228: reference). '
              'Arsenax stands in the church friendly until he has spoken (his table faction is 219), then sends two Shatterforce Vanguards, and turns on the group once they are down: the tracker counts three left to kill while he is still friendly (t=1350 to 1358: reference; that the three are the two Vanguards and he: guess). Both Vanguards fight for the Dominion (1452), as the first of the two does by his table row; the second (52719) is of faction 219 there, friendly to everybody, and could not be fought (ours). '
              'A Hycrest Rebel 32047 waits before the church (t=1322: reference).')

# 434 Coup de Grace -------------------------------------------------------------------------------------------------------------------------------------
CONTROLS, SQUARE, FIND, FERAAKH = 38945, 38946, 38947, 39437
# Lysion's way from the farmhouse through the town gate to the Warblimp controls: through the places where the archived Jabbithole database saw
# him (reference; their order is ours), round the walls, trees and platforms
# between them and on the ground of the client's map (derived), in stretches of 6 to 50 m. He waits for the group at the
# end of each.
LYSIONS_WAY = [
    [[-2504.5, -918.5, -1682.0], [-2501.1, -918.5, -1679.1], [-2498.8, -918.4, -1677.1], [-2497.5, -918.8, -1676.0], [-2496.7, -918.9, -1676.0], [-2495.5, -919.2, -1676.0],
     [-2494.5, -919.2, -1677.0], [-2492.9, -918.9, -1685.9], [-2492.5, -918.6, -1688.0], [-2492.5, -918.5, -1691.0]],
    [[-2494.9, -918.7, -1694.0], [-2496.5, -918.4, -1696.0], [-2499.9, -917.5, -1698.1], [-2503.2, -915.7, -1700.0], [-2506.5, -914.3, -1702.0], [-2517.5, -911.6, -1705.5], [-2520.0, -910.8, -1707.0],
     [-2523.6, -910.3, -1710.0], [-2526.0, -909.6, -1712.0], [-2526.0, -909.0, -1718.0], [-2530.0, -908.6, -1720.0], [-2533.9, -908.3, -1721.0]],
    [[-2538.5, -908.0, -1727.5], [-2540.3, -908.0, -1737.1], [-2541.5, -907.2, -1743.5], [-2542.8, -906.6, -1746.0], [-2546.5, -903.9, -1753.5]],
    [[-2547.5, -901.7, -1759.5], [-2547.5, -900.5, -1763.0], [-2547.5, -899.6, -1766.5], [-2549.5, -896.8, -1776.5], [-2556.3, -893.4, -1786.9], [-2561.4, -890.0, -1794.7], [-2563.0, -889.0, -1797.1], [-2566.5, -886.5, -1802.5]],
    [[-2574.5, -883.3, -1808.8], [-2579.5, -881.3, -1814.5], [-2582.5, -880.6, -1815.3], [-2585.5, -880.3, -1816.1], [-2591.5, -879.1, -1817.6]],
    [[-2596.0, -878.9, -1815.2], [-2604.5, -877.9, -1810.6], [-2607.5, -877.9, -1807.6], [-2607.7, -878.1, -1801.9], [-2608.2, -879.9, -1792.0]],
    [[-2608.4, -880.1, -1788.0], [-2608.5, -880.6, -1784.6], [-2606.5, -880.1, -1783.6], [-2604.6, -879.2, -1783.0], [-2603.5, -879.2, -1782.6]],
]
CONTROL_PANEL = dict(at=[-2601.32, -876.06, -1783.41], yaw=105.0)   # on its console, as placed in the client; the archived database saw it at (-2599, -876, -1783)
STAGES[434] = {
    'name': 'Coup de Grace', 'rally': None,
    'triggers': [
        tr('lysion', 'start', [sp(17777, 's434_lysion', at=[-2508.5, -918.5, -1678.5], **STILL)]),
        tr('escort', 'done:1841', [
            {'walk': 's434_lysion', 'id': 's434_lysion', 'path': LYSIONS_WAY, 'speed': 3.6, 'wait': 30},
            {'flags': 's434_lysion', 'set': {'stationary': False}},
            sp([17857, 17858, 17859], 's434_road1', spots=[[-2562.5, -887.3, -1802.5], [-2564.5, -888.1, -1799.0], [-2568.5, -887.3, -1799.0],
                                                       [-2570.5, -885.8, -1802.5], [-2568.5, -885.0, -1806.0], [-2564.5, -885.7, -1806.0]], aggro=True),
            sp([17858, 17857], 's434_road2', spots=ring(CONTROLS, 4, 6, 14, -10), aggro=True),
        ]),
        tr('panels', 'walked:s434_lysion', [sp(48597, 's434_panels', **CONTROL_PANEL, **STILL)]),
        tr('hack', 'active:1824', [
            sp([17857, 17858, 17859], 's434_w1', wl=CONTROLS, dx=-14, dz=14, n=2, ring=10, aggro=True),
        ]),
        tr('w2', 'cleared:s434_w1', [adv(1824), sp([17857, 17858], 's434_w2', wl=CONTROLS, dx=-14, dz=14, n=2, ring=10, aggro=True), sp(18509, 's434_w2', wl=CONTROLS, dx=-14, dz=14, aggro=True)]),
        tr('w3', 'cleared:s434_w2', [adv(1824), sp(48778, 's434_twilo', wl=CONTROLS, dx=-16, dz=16, aggro=True), sp([17857, 17858], 's434_w3', wl=CONTROLS, dx=-14, dz=14, n=2, ring=10, aggro=True)]),
        tr('square', 'killed:48778', [adv(1824), {'despawn': 's434_panels'}]),
        tr('rhadman', 'done:1824', [
            sp(48613, 's434_rhadman', wl=SQUARE, dx=0, dz=0, aggro=False),
            sp([17733, 17734, 17735, 17736, 17737, 17738, 18131, 18132, 18133], 's434_citizens', spots=ring(SQUARE, 9, 16), passive=True, stationary=True, invulnerable=True, no_attack=True),
        ]),
        tr('incite', 'activated:17733', [{'timer': 'rebels', 'ms': 1500}], repeat=True, despawn=True, reach=3.0),
        tr('incite2', 'activated:17734', [{'timer': 'rebels', 'ms': 1500}], repeat=True, despawn=True, reach=3.0),
        tr('incite3', 'activated:17735', [{'timer': 'rebels', 'ms': 1500}], repeat=True, despawn=True, reach=3.0),
        tr('incite4', 'activated:17736', [{'timer': 'rebels', 'ms': 1500}], repeat=True, despawn=True, reach=3.0),
        tr('incite5', 'activated:17737', [{'timer': 'rebels', 'ms': 1500}], repeat=True, despawn=True, reach=3.0),
        tr('incite6', 'activated:17738', [{'timer': 'rebels', 'ms': 1500}], repeat=True, despawn=True, reach=3.0),
        tr('fire', 'timer:rebels', [{'hurt_pct': 48613, 'pct': 1.5}], repeat=True),
        tr('find', 'done:1827', [sp(48617, 's434_feraakh', wl=FERAAKH, dx=0, dz=0, aggro=False), npc(51122, 's434_guard', FIND, dx=0, dz=0)]),
    ],
}
DEFS[434] = {'sequence': [[1841], [1823], [1824], [1826, 1827], [1828], [1829]], 'counts': {'1827': 1}, 'credit': {'1827': {'kill': [48613]}},
             # (Feraakh stands in his yard from Rhadman's death on, 70 m from the place of 1828, and does not come back)
             'early_kills': [1829]}
BASIS[434] = ('Objectives 1841 (escort Lysion Sinnatus, TG6836 = 17777 / 18426 / 21647, to the Warblimp controls), 1823 (help him hack the controls: a Control Panel 48597, TG6821, WL38945), 1824 (protect him while he disables the Warblimps: three waves), 1826 + 1827 (incite the citizens and kill Major Rhadman in the Town Square, WL38946), '
              '1828 (find Arsenax Severus, WL38947) and 1829 (kill Lieutenant Feraakh, WL39437; flag 0x10) (derived). (' + ML + '; ' + GS + '). Feraakh can be fought as soon as Rhadman is down; if he falls before anyone has been to the place of 1828, his death counts when 1829 opens (ours: he does not come back). The citizens\' help is a hit of 1.5% of his health for each one incited (guess); the escort is a walk of 3.6 m/s that waits for a player (guess).')

# 445 Regroup ---------------------------------------------------------------------------------------------------------------------------------------------
STAGES[445] = {'name': 'Regroup', 'triggers': []}
DEFS[445] = {'sequence': [], 'counts': {}, 'credit': {}}
BASIS[445] = ('Five gather objectives (1772 the abandoned barn WL24803, 1773 Ayita\'s Tavern WL24804, 1774 the Bell Farmhouse WL24806, 1775 Sinnatus\'s Barn WL24808, 1776 Arcwulff Farm WL24811), each flag 0x10 (derived). (' + ML + '). '
              'After a stage the director activates the rally point of that stage (the stage\'s own last objective names it where there is one; The Farmer\'s Daughter, Leveling the Field, Breach of Protocol and The Thresher Initiative as retail videos show it, reference; the others are the nearest, guess) and the vote follows when the group is there.')

# Retail videos (reference) show Sinnatus's Barn after The Farmer's Daughter (https://www.youtube.com/watch?v=B48tvnxukb0&t=218s) and after Leveling
# the Field (https://www.youtube.com/watch?v=njFHvyNcXD8&t=390s), Arcwulff Farm after Breach of Protocol (B48tvnxukb0&t=400s) and
# Ayita's Tavern after The Thresher Initiative (https://www.youtube.com/watch?v=XsdZ2TV0kv4&t=329s).
RALLIES = {420: 1775, 421: 1775, 422: 1775, 423: 1772, 424: 1773, 425: 1776, 426: 1776, 427: 1773, 428: 1772, 429: 1774, 430: 1776, 431: 1776}
for k, v in RALLIES.items():
    STAGES[k]['rally'] = v

# -- what is said -------------------------------------------------------------------------------------------------------------------------------------
# The client has the adventure's lines as LocalizedText rows (455474-466829); all but two of them are named by no table, so retail's server sent
# them, and the tables name neither the speaker nor the moment. A line's words are derived. Its speaker and its moment are read from the words
# ("Father, ..." is Ayita, "took out my barn" is Lysion: the client calls it Sinnatus's Barn) and from its neighbours: guess.
VESNA, AYITA, LYSION, ARSENAX, CARETAKER = 17778, 48032, 17777, 17928, 53455


def say(line, by, ms=None):
    """`by` says the line in the world (a list: one line, or one speaker, at random)."""
    return {'line': line, 'by': by, **({'ms': ms} if ms else {})}


def call(line, by, ms=None):
    """The line on everybody's communicator, with the portrait of `by`."""
    return dict(say(line, by, ms), head=True)


SAID = {  # stage -> trigger -> what it says besides what it does
    # reference: https://www.youtube.com/watch?v=B48tvnxukb0&t=97s (Millithea), t=214s (Prema), t=216s (Ayita)
    420: {'millithea_free': [say(446755, 49490)], 'prema_free': [say(447119, 17772), dict(call(444044, AYITA, 2500), after_stage=True)]},
    425: {'blimp': [call(456354, LYSION)], 'overload': [call(456355, LYSION)]},
    # reference: https://www.youtube.com/watch?v=B48tvnxukb0&t=338s (Ayita, Arsenax), t=366s, t=395s
    426: {'ambush': [say(458771, 56411, 300), say(458781, 48373, 2500)], 'duel': [say(458676, 48373, 300)],
          'boss_left': [say(440673, 48373, 200), dict(call(458881, AYITA, 6000), after_stage=True)]},
    427: {'perpetrators': [say([465496, 465498], 27148, 1500), say([465499, 465501], 27148, 9000)]},
    428: {'parts': [call(457990, LYSION, 1000), call(457991, LYSION, 9000)], 'ammo': [say(464275, 21647, 500)]},
    429: {'reinforcements': [say([466689, 466691, 466692, 466693], [48434, 50805], 2000), say([466690, 466694, 466698], [48434, 50805], 8000),
                      say([466695, 466696, 466697], [48434, 50805], 14000)],
          'approved': [say(466812, [48434, 50805], 500), say(466815, [48434, 50805], 7000)]},
    430: {'vesna': [call(458084, LYSION, 8000)],
          # (what Vesna says goes by the first skiff and the first group that is down, wherever it is)
          **{'left_%d' % d: [{'signal': 'skiff', 'in_turn': 'skiff'}] for d, *_ in SKIFFS},
          **{'attack_%d_2' % a: [say([463564, 463566], 49118, 3000)] for _, a, *_ in SKIFFS}, **{'attack_%d_3' % a: [say(463565, 17949, 3000)] for _, a, *_ in SKIFFS}},
    431: {'cellar': [call(464269, LYSION, 9000)], 'agents': [call(464392, LYSION, 500)]},
    # reference: https://www.youtube.com/watch?v=B48tvnxukb0 (t=526 in the house, 550 the train, 672 the lever, 686 planted, 696 the blast, 706 to 716
    # the Battlecruiser, 762 to 845 its strikes); which of Arsenax's cries comes when is ours
    432: {'road': [say(444080, AYITA, 500)], 'train': [call(461071, AYITA, 15000)], 'lever': [call(461072, AYITA, 500)], 'planted': [call(461073, AYITA, 2000)],
          'trap': [call(461076, AYITA, 7000), call(461082, VESNA, 17000), call(461084, ARSENAX, 21000), call(461092, AYITA, 27500)],
          'boss': [call(461080, AYITA, 500), *[call([461056, 461057, 461058, 461059, 461060, 461061, 461062], ARSENAX, ms) for ms in (7000, 15000, 29000, 55000, 75000, 90000)]]},
}
SPOKEN = {  # triggers that only speak
    430: [tr('trackers', 'done:205', [say(458086, VESNA, 500), say(458096, VESNA, 7500)]),
          # reference: https://www.youtube.com/watch?v=sJxeHRUsXWs&t=934s, t=958s
          tr('first_skiff', 'signal:skiff_1', [call(459342, VESNA, 500)]), tr('first_down', 'signal:down_1', [call(459345, VESNA, 2000)]),
          *[tr('down_%d' % a, 'done:%d' % a, [{'signal': 'down', 'in_turn': 'down'}]) for _, a, *_ in SKIFFS]],
    # reference: https://www.youtube.com/watch?v=sJxeHRUsXWs&t=1147s (the controls, in the order they are switched off), t=1224s (Vesna), t=1322s (the
    # rebel), t=1350s (Arsenax); that Vesna reports the controls is a guess
    433: [tr('briefing', 'start', [call(466372, VESNA, 3000)]),
          *[tr('control_%d' % n, 'count:1969:%d' % n, [call(line, VESNA, 300)]) for n, line in ((1, 466373), (2, 466374))],
          tr('control_3', 'done:1969', [call(466382, VESNA, 300), call(466383, VESNA, 5000)]),
          tr('go', 'done:780', [say(285062, 32047, 500)]),
          tr('speech', 'active:2177', [say(465698, ARSENAX, 500), say(465699, ARSENAX, 7500), say(466029, ARSENAX, 14500)])],
}
for ev, by_trigger in SAID.items():
    for tid, lines in by_trigger.items():
        next(t for t in STAGES[ev]['triggers'] if t['id'] == tid)['do'] += lines
for ev, triggers in SPOKEN.items():
    STAGES[ev]['triggers'] += triggers


def facing(at, to):
    """The yaw (degrees) with which a unit at `at` looks at `to`; forward is -Z at yaw 0."""
    return round(math.degrees(math.atan2(at[0] - to[0], at[2] - to[2])), 1)


def standing(creature, at, to, **kw):
    return dict({'spawn': creature, 'at': at, 'yaw': facing(at, to)}, **dict(STILL, **kw))


# The archived Jabbithole database saw Vesna, Ayita and Lysion at the five rally points (whole metres), and Tarquim Arcwulff at two of them and
# Prema at one (reference); the heights are the floors of the client's map under those places (derived). It did not see Vesna at the third
# (1774): she stands with the others there (guess).
RALLY_AT = {
    1772: (24803, {VESNA: [-2527.9, -925.82, -1190.0], AYITA: [-2523.5, -923.21, -1190.5], LYSION: [-2522.5, -925.82, -1193.5], 51048: [-2498.7, -928.41, -1205.5]}),
    1773: (24804, {VESNA: [-2477.5, -877.62, -1974.0], AYITA: [-2473.3, -876.54, -1973.5], LYSION: [-2474.5, -877.62, -1976.5]}),
    1774: (24806, {VESNA: [-2260.2, -924.81, -1328.5], AYITA: [-2258.5, -924.81, -1329.5], LYSION: [-2258.5, -924.81, -1332.5]}),
    1775: (24808, {VESNA: [-2394.5, -926.28, -1530.5], AYITA: [-2389.5, -923.58, -1528.5], LYSION: [-2392.5, -926.28, -1524.5]}),
    1776: (24811, {VESNA: [-2510.5, -918.54, -1680.5], AYITA: [-2506.5, -918.47, -1679.5], LYSION: [-2508.5, -918.48, -1678.5], 51048: [-2509.5, -918.54, -1686.5],
                   51047: [-2505.5, -917.42, -1687.5]}),
}


def council():
    rallies = {}
    for objective, (wl, members) in RALLY_AT.items():
        rallies[str(objective)] = [standing(c, at, A(wl), **({'after': 420} if c == 51047 else {})) for c, at in members.items()]
    church, square, dome = [-2320.5, -868.4, -1885.0], [-2320.0, -869.8, -1950.5], [-2318.0, -924.1, -1433.0]
    rebel_f, rebel_m, officer, guard = 51281, 51095, 51097, 51122
    return {
        'provenance': 'guess',
        'basis': ('Vesna, Ayita and Lysion stand at each rally point where the archived Jabbithole database saw them (reference), before every vote. What they say is the client\'s LocalizedText '
                  '(derived): for each vote they argue for the missions it offers, and whose mission is chosen sends the group off. Who says which line, their order and pace are read from the words (guess). '
                  'After a finale: the captured officers and their guards in the church are the "Tactical End" rows (51119-51122) where the archive saw a Lieutenant Feraakh, three Captured Guards and Vesna (reference); '
                  'Mayor Lysion (51094) and the farmers of the "Militant End" rows stand where the exit is (guess), as do the farmers after All Aboard (guess).'),
        'twins': {str(LYSION): [LYSION, 21647], str(AYITA): [AYITA, 56411], str(VESNA): [VESNA]},
        'first_rally': 1772, 'first_ms': 2000, 'gap_ms': 7000, 'leave_ms': 12000,
        'rallies': rallies,
        'votes': {
            '45': [say(464075, AYITA), say(464076, LYSION), say(464079, VESNA), say(464083, LYSION), say(464084, AYITA), say(464089, VESNA)],
            '46': [say(464175, LYSION), say(464191, VESNA), say(464213, AYITA), say(464234, VESNA), say(464254, AYITA), say(464259, LYSION)],
            '47': [say(464268, VESNA), say(464271, LYSION), say(464272, AYITA), say(464277, LYSION)],
            '48': [say(464274, VESNA), say(464280, AYITA), say(464278, VESNA), say(464285, AYITA), say(464292, VESNA)],
            '49': [say(464301, LYSION), say(464331, VESNA), say(464333, LYSION), say(464340, VESNA)],
        },
        'sent': {
            '420': say(465550, AYITA), '421': say(465551, VESNA), '422': say(465552, LYSION),
            '423': say(465556, AYITA), '424': say(465557, VESNA), '425': say(465558, LYSION),
            '429': say(465559, AYITA), '430': say(465560, VESNA), '431': say(465561, LYSION),
        },
        'done': {'426': call(461016, VESNA), '427': call(461021, AYITA), '428': call(461022, LYSION), '430': call(464399, VESNA)},
        'ends': {
            '432': {'stand': [standing(AYITA, [-2308.5, -924.7, -1428.0], dome), standing(48434, [-2306.0, -924.83, -1430.0], dome),
                              standing(50805, [-2306.5, -924.83, -1425.5], dome), standing(48434, [-2304.0, -924.83, -1428.0], dome), standing(50805, [-2309.5, -924.2, -1424.5], dome)],
                    'verdict_ms': 38000,  # the Caretaker waits for them
                    # (reference: the same video, t=865, 884 and 905; the farmers' two lines after them are guess)
                    'say': [call(466392, ARSENAX, 500), call(466500, 48613, 14000), call(466307, AYITA, 30000), say(466306, 48434, 40000), say(466308, 48434, 47000)]},
            '433': {'stand': [standing(VESNA, [-2315.0, -868.19, -1884.0], church), standing(51120, [-2320.5, -868.32, -1885.5], [-2315.0, -868.2, -1884.0]),
                              standing(51119, [-2322.5, -868.39, -1887.0], [-2315.0, -868.2, -1884.0]), standing(51121, [-2324.5, -868.39, -1888.5], [-2315.0, -868.2, -1884.0]),
                              standing(guard, [-2328.5, -868.29, -1888.5], church), standing(guard, [-2327.5, -868.39, -1890.5], church), standing(guard, [-2331.5, -868.29, -1889.5], church),
                              standing(rebel_f, [-2325.5, -868.39, -1885.5], church)],
                    'say': [say(465700, VESNA, 1500), say(465707, VESNA, 9500), say(465713, VESNA, 17500)]},
            '434': {'stand': [standing(51094, [-2314.5, -870.75, -1951.5], square), standing(rebel_m, [-2311.5, -871.12, -1949.0], square), standing(rebel_f, [-2311.8, -870.83, -1953.5], square),
                              standing(rebel_m, [-2309.5, -870.66, -1956.0], square), standing(rebel_f, [-2309.0, -871.31, -1947.0], square),
                              standing(officer, [-2316.5, -869.72, -1957.0], square), standing(officer, [-2318.5, -869.44, -1958.0], square)],
                    'say': [say(465520, 51094, 1500), say(465521, 51094, 8500), say([466824, 466825, 466828], [rebel_m, rebel_f], 15500), say([466826, 466827], [rebel_m, rebel_f], 21500)]},
        },
        # The Caretaker's verdict on the simulation: the medal, the third mission and the finale are named by the words (derived), the order is ours.
        'verdict': {
            'by': CARETAKER, 'first_ms': 4000, 'gap_ms': 10000,
            'medals': {'1': 455476, '2': 455475, '3': 455474}, 'third': {'426': 455508, '427': 455509, '428': 455510}, 'finales': {'432': 455499, '433': 455500, '434': 455507},
        },
    }


# -- the encounters -----------------------------------------------------------------------------------------------------------------------------------
HAZARD = 56572          # "Suppression Field" invisible unit: a caster that stands where a telegraph must be (Kel Voreth, Protogames)
HOSTILE = 691


def hz(creature, linger, scale=DAMAGE_SCALE):
    return {'creature': creature, 'linger_ms': linger, 'level': LEVEL, 'faction': HOSTILE, 'damage_scale': scale}


def ab(name, spell, first, every, target, label, basis, phases=None, jitter=1000, hazard=None, actions=None):
    a = {'name': name, 'spell4_id': spell, 'first_ms': first, 'every_ms': every, 'jitter_ms': jitter, 'target': target}
    if phases:
        a['phases'] = phases
    if hazard:
        a['hazard'] = hazard
    if actions:
        a['actions'] = actions
    a['provenance'] = 'guess' if 'guess' in label else ('reference' if label.startswith('reference') else 'derived')
    a['basis'] = '%s. %s' % (label, basis)
    return a


def ph(pid, below, label, basis, on_enter=None):
    p = {'id': pid, 'health_below': below, 'provenance': 'guess' if 'guess' in label else 'reference', 'basis': '%s. %s' % (label, basis)}
    if on_enter:
        p['on_enter'] = on_enter
    return p


def signal(name):
    return {'signal': 'map', 'name': name}


def boss_script(module, label, basis, enc):
    s = {'provenance': 'guess', 'basis': '%s. %s' % (label, basis), 'encounter': enc}
    if module:
        s['module'] = module
    return s


def enc_common(auto, abilities, phases, leash=90.0, stationary=False, tuning_scale=DAMAGE_SCALE, on_death=None, on_aggro=None, on_reset=None, enrage=True, extra=None, armor=None):
    e = {
        'tuning': {N: {'damage_scale': tuning_scale}},
        'leash_range': leash,
        'auto_attack': auto,
        'abilities': abilities,
        'phases': phases,
        'on_aggro': on_aggro or [],
        'on_reset': on_reset or [],
        'on_death': on_death or [],
    }
    if stationary:
        e['stationary'] = True
    if armor is not None:
        e['interrupt_armor'] = armor
    if enrage:
        e['enrage'] = {'after_ms': 480000, 'actions': [{'damage_scale': 3.0}]}
    if extra:
        e['extra'] = extra
    return e


def encounter(eid, name, creature, notes, script, objective=None, role='boss', sources=None):
    e = {'id': eid, 'name': name, 'creature_id': {N: creature}, 'notes': notes, 'role': role, 'script': script, 'sources': sources or [], 'provenance': 'reference', 'basis': notes}
    if objective:
        e['objective_id'] = objective
    return e


SEV = 'Spell4 26839 "The Severus Special" (summons the Shatterforce Mine 17964) and 26842 "Severus Mine Explosion" (a 4 m circle, 2.5 s cast, knockdown 2.5 s) are "Arsenax - Hycrest Adventure" rows (derived); Slash, Onslaught and Slice are on his archived page (reference, ' + JH + 'arsenax-severus-33, Drop 5)'


def arsenax(eid, creature, flee):
    abilities = [
        ab('Onslaught', 66105, 7000, 12000, 'target', 'derived (spell: a 6 m cone and circle, 2.4 s telegraph) / guess (cadence)', SEV),
        ab('The Severus Special', 26839, 12000, 20000, 'random_player', 'derived (spell: 1.5 s cast, summons a Shatterforce Mine) / guess (cadence)', SEV,
           actions=[{'spawn': 17964, 'count': 2, 'radius': 7.0, 'tag': 'mines', 'attack': False, 'level': LEVEL}]),
    ]
    phases = [ph(1, 100, 'reference', 'one phase: his abilities from the page, the mines and (in Priority Target) the Vanguards it comes with (%s; %s)' % (ML, GS))]
    on_death = [signal('arsenax_down'), {'despawn': 'mines'}]
    if flee:
        phases.append(ph(2, 50, 'reference (https://www.youtube.com/watch?v=B48tvnxukb0&t=395s: immune at 26.7k of 58.9k) / guess (exactly half)', 'at half his health he says so and leaves: untouchable, the map script is told; the objective counts him gone',
                         on_enter=[{'flags': {'invulnerable': True, 'passive': True}}, signal('arsenax_left'), {'despawn': 'mines'}, {'set_phase_after': 2500, 'phase': 3}]))
        phases.append(ph(3, 0, 'guess', 'gone', on_enter=[{'despawn': 'self'}]))
    return encounter(eid, 'Arsenax Severus' + (' (Breach of Protocol)' if flee else ' (Priority Target)'), creature,
                     'Arsenax Severus, Prime, 58,900 health (reference, %sarsenax-severus-33; %s). %s' % (JH, ERA, 'Ambush variant "T3 Ambush": he leaves at half his health' if flee else 'End boss "End Boss - Hycrest Adventure"'),
                     boss_script(None, 'derived (spells, mines) / reference (health, abilities, mines, adds) / guess (cadence, the flight, the enrage)',
                                 'Health: ' + HEALTH % 58900 + '. ' + SEV + '. (%s). Damage scale %s, the retail formula unscaled (the former 0.08 was a bot-simulator stopgap, GitHub #169). Soft enrage after eight minutes (guess: no source gives one)' % (ML, DAMAGE_SCALE),
                                 enc_common([65950, 65951], abilities, phases, on_death=on_death, on_reset=[{'despawn': 'mines'}])),
                     sources=[JH + 'arsenax-severus-33', ML, GS])


RHAD = 'Rhadman: Blast, Shot, three Precision Blasts and Wild Barrage on his archived page (reference, ' + JH + 'major-rhadman-33, Drop 5); Seal of Blindness 48823, Disorientation 48844 and Knockdown 48846 are "Major Rhadmina - T5" rows (a 4 m circle, 1.5 s cast: blind, disorient or knockdown 3 s, and the seal is gone) (derived); the Seal creatures are 50571 / 50574 / 50575'


def rhadman():
    abilities = [
        ab('Precision Blast', 78165, 5000, 9000, 'target', 'derived (spell: a 26 m cone, 1.5 s telegraph) / guess (cadence)', RHAD),
        ab('Wild Barrage', 66359, 9000, 14000, 'random_player', 'derived (spell: a 3 m circle, 25 m range, cooldown 5 s) / guess (cadence)', RHAD, hazard=hz(HAZARD, 3500)),
        ab('Seal of Blindness', 48823, 10000, 21000, 'random_player', 'derived (spell) / reference (the seals fall where the players stand) / guess (cadence, that the boss lays them)', RHAD,
           hazard=hz(50571, 2000)),
        ab('Seal of Disorientation', 48844, 16000, 21000, 'random_player', 'derived (spell) / guess (cadence)', RHAD, hazard=hz(50574, 2000)),
        ab('Seal of Knockdown', 48846, 22000, 21000, 'random_player', 'derived (spell) / guess (cadence)', RHAD, hazard=hz(50575, 2000)),
    ]
    phases = [ph(1, 100, 'reference', 'one phase: ranged shots and the seals (%s)' % ML)]
    return encounter('rhadman', 'Major Rhadman', 48613, 'Major Rhadman, Prime, 108,900 health (reference, %smajor-rhadman-33; %s). "A pretty fast boss that moves among players; the citizens you incite help you"' % (JH, ERA),
                     boss_script(None, 'derived (spells, seals) / reference (health, abilities) / guess (cadence)', 'Health: ' + HEALTH % 108900 + '. ' + RHAD + '. Damage scale %s, the retail formula unscaled (GitHub #169). Soft enrage after eight minutes (guess)' % DAMAGE_SCALE,
                                 enc_common([65794, 65795], abilities, phases, on_death=[signal('rhadman_down')])), sources=[JH + 'major-rhadman-33', ML])


FER = 'Feraakh: Slice, Dice, Wallop, Feet of Fury, Slicing Arcs and Slashing Strikes on his archived page (reference, ' + JH + 'lieutenant-feraakh-33, Drop 5); the blinding AoE is the Unstable Razordisk Volley 49245 / Explosion 49293 ("Shadow Dart Volley - Hycrest Adventure - T5": a 2 m circle, blind 3 s) (derived; that it is his, guess)'


def feraakh():
    abilities = [
        ab('Wallop', 66358, 6000, 15000, 'target', 'derived (spell: stun 1.5 s) / guess (cadence)', FER),
        ab('Feet of Fury', 66354, 9000, 11000, 'target', 'derived (spell: two 17 m lines, 1 s cast, cooldown 5 s) / guess (cadence)', FER),
        ab('Slicing Arcs', 66355, 13000, 17000, 'target', 'derived (spell: a cone and four arcs, 1.5 s cast) / guess (cadence)', FER),
        ab('Slashing Strikes', 66353, 19000, 17000, 'target', 'derived (spell: two 60 degree cones, 3.6 s channel) / guess (cadence)', FER),
        ab('Unstable Razordisk Volley', 49293, 8000, 16000, 'random_player', 'derived (spell: a 2 m circle, 1 s cast, blind 3 s) / reference / guess (cadence)', FER,
           hazard=hz(51200, 1500)),
    ]
    phases = [ph(1, 100, 'reference', 'one phase: claws and the blinding AoE (%s)' % ML)]
    return encounter('feraakh', 'Lieutenant Feraakh', 48617, 'Lieutenant Feraakh, Superior, 61,020 health (reference, %slieutenant-feraakh-33; %s). "Can be easily defeated"' % (JH, ERA),
                     boss_script(None, 'derived (spells) / reference (health, abilities, the blind) / guess (cadence)', 'Health: ' + HEALTH % 61020 + '. ' + FER + '. Damage scale %s, the retail formula unscaled (GitHub #169)' % DAMAGE_SCALE,
                                 enc_common([65715, 65716], abilities, phases, on_death=[signal('feraakh_down')], enrage=False)), sources=[JH + 'lieutenant-feraakh-33', ML])


GRO = 'Groo: Mortar Barrage, Plasma Shot, Shell Storm, Electric Flechettes and Longshot on his archived page (reference, ' + JH + 'twitchy-groo-33, Drop 5); Electric Flechettes 30216 (a 20 m cone, 1.5 s cast) and its shocking DoT 30219 (50% move speed) are "Chua Side Mission Boss" rows (derived)'


def groo():
    abilities = [
        ab('Shell Storm', 66281, 6000, 11000, 'target', 'derived (spell: a 17 m cone and a 15 m circle) / guess (cadence)', GRO),
        ab('Electric Flechettes', 30216, 10000, 16000, 'target', 'derived (spell: a 20 m 60 degree cone, 1.5 s cast) / guess (cadence)', GRO),
        ab('Longshot', 66282, 14000, 17000, 'target', 'derived (spell: a 20 m line) / guess (cadence)', GRO),
        ab('Mortar Barrage', 69344, 8000, 10000, 'random_player', 'derived (spell: a 2.5 m circle, range 60) / reference / guess (cadence)', GRO, hazard=hz(HAZARD, 3000)),
    ]
    phases = [ph(1, 100, 'reference', 'one phase: strong damage output and circle telegraphs (%s)' % ML)]
    return encounter('groo', '"Twitchy" Groo', 23503, 'Twitchy Groo, Superior, 60,383 health (reference, %stwitchy-groo-33; %s)' % (JH, ERA),
                     boss_script(None, 'derived (spells) / reference (health, abilities) / guess (cadence)', 'Health: ' + HEALTH % 60383 + '. ' + GRO + '. Damage scale %s, the retail formula unscaled (GitHub #169)' % DAMAGE_SCALE,
                                 enc_common([65717], abilities, phases, on_death=[signal('groo_down')], enrage=False)), sources=[JH + 'twitchy-groo-33', ML])


TWI = ('Twilo Pim: Suppressing Fire (two), Plasma Shot, Sticky Bomb (two), Chain Lightning and Chain Lightning Shot on his archived page (reference, ' + JH + 'twilo-pim-33, Drop 5); the Land Mine 21913 and its Detonate 29061 '
       '(a 10 m circle, 1.2 s cast, knockdown) are "Hycrest Adventure" rows (derived)')


def twilo():
    abilities = [
        ab('Chain Lightning Shot', 66288, 6000, 9000, 'target', 'derived (spell: a 23 m cone, 5 s cooldown) / guess (cadence)', TWI),
        ab('Suppressing Fire', 69307, 11000, 15000, 'target', 'derived (spell: a 20 m cone, 2 s channel) / guess (cadence)', TWI),
        ab('Sticky Bomb', 69310, 14000, 18000, 'random_player', 'derived (spell: four 1 m circles, 4 s) / guess (cadence)', TWI, hazard=hz(HAZARD, 4200)),
        ab('Land Mines', None, 9000, 14000, 'self', 'reference / guess (cadence, count)', TWI,
           actions=[{'spawn': 21913, 'count': 3, 'radius': 9.0, 'tag': 'mines', 'attack': False, 'level': LEVEL}]),
    ]
    phases = [ph(1, 100, 'reference', 'one phase: shots, bombs and the mines (%s)' % ML)]
    return encounter('twilo_pim', 'Twilo Pim', 48778, 'Twilo Pim, Superior, 60,383 health (reference, %stwilo-pim-33; %s). "A 61k boss that likes to drop landmines"' % (JH, ERA),
                     boss_script(None, 'derived (spells) / reference (health, abilities, mines) / guess (cadence)', 'Health: ' + HEALTH % 60383 + '. ' + TWI + '. Damage scale %s, the retail formula unscaled (GitHub #169)' % DAMAGE_SCALE,
                                 enc_common([65717], abilities, phases, on_death=[signal('twilo_down'), {'despawn': 'mines'}], on_reset=[{'despawn': 'mines'}], enrage=False)), sources=[JH + 'twilo-pim-33', ML])


FIA = 'Field Intelligence Agent: Slice, Slash, Demolition Shout and Triple Threat on his archived page (reference, ' + JH + 'field-intelligence-agent-33, Drop 5)'


def fia():
    abilities = [
        ab('Triple Threat', 66275, 6000, 10000, 'target', 'derived (spell: two 130 degree cones and a 17 m line, progressive) / guess (cadence)', FIA),
        ab('Demolition Shout', 66279, 12000, 18000, 'self', 'derived (spell: a point-blank AoE, damage taken +, 15 s) / guess (cadence)', FIA),
    ]
    phases = [ph(1, 100, 'reference', 'one phase: a tank with a point-blank shout')]
    return encounter('field_intelligence_agent', 'Field Intelligence Agent', 18445, 'Field Intelligence Agent, Superior, 28,076 health (reference, %sfield-intelligence-agent-33; %s)' % (JH, ERA),
                     boss_script(None, 'derived (spells) / reference (health, abilities) / guess (cadence)', 'Health: ' + HEALTH % 28076 + '. ' + FIA + '. Damage scale %s, the retail formula unscaled (GitHub #169)' % DAMAGE_SCALE,
                                 enc_common([65950, 65951], abilities, phases, on_death=[signal('fia_down')], enrage=False, leash=70.0)), sources=[JH + 'field-intelligence-agent-33'])


MK2 = ('Suppressionbot Mk. II: Smash, Swipe, Rock \'Em, Carpet Bombing, Exterminate and Eradicate on its archived page (reference, ' + JH + 'suppressionbot-mk-ii-33, Drop 5); the "T5 Mercy - PE432 Merciful 5" rows: Anti-Personnel Blast 27539, '
       'Suppressing Flames 32258, Punch 50115, Drop-Off 50198, Orbital Strike Cannon 49944 and the Pulling Lever 58497 (derived)')


def mk2():
    abilities = [
        ab('Anti-Personnel Blast', 27539, 8000, 14000, 'random_player', 'derived (spell: three circles, 3 s channel, cooldown 4 s) / guess (cadence)', MK2, hazard=hz(HAZARD, 4200)),
        ab('Suppressing Flames', 32258, 12000, 17000, 'target', 'derived (spell: a 10 m 45 degree cone, 3 s channel, slows) / guess (cadence)', MK2),
        ab('Eradicate', 66395, 16000, 20000, 'target', 'derived (spell: a 15 m 120 degree cone, 4.2 s telegraph) / guess (cadence)', MK2),
        ab('Exterminate', 66397, 20000, 22000, 'random_player', 'derived (spell: a 4 m circle, 4.65 s cast, five more circles) / guess (cadence)', MK2),
        ab('Drop-Off', 50198, 30000, 36000, 'self', 'derived (spell: a 15 m circle, 2.3 s cast, damage 2, forced move) / guess (cadence)', MK2),
        ab('Carpet Bombing', 69333, 25000, 30000, 'random_player', 'derived (spell: six 3.5 m circles in two lines) / guess (cadence)', MK2, hazard=hz(HAZARD, 2600)),
    ]
    phases = [ph(1, 100, 'reference', 'telegraphs all over the field, nobody with it and no second phase (%s, 12:35 to 14:30; %s)' % (RETAIL432, GS))]
    return encounter('suppressionbot_mk_ii', 'Suppressionbot Mk. II', 50758, 'Suppressionbot Mk. II, Superior, 63,569 health, the third wave of the holdout (reference, %ssuppressionbot-mk-ii-33; %s). "The hardest": telegraphs all over' % (JH, ERA),
                     boss_script(None, 'derived (spells) / reference (health, abilities) / guess (cadence)', 'Health: ' + HEALTH % 63569 + '. ' + MK2 + '. Damage scale %s, the retail formula unscaled (GitHub #169). Soft enrage after eight minutes (guess)' % DAMAGE_SCALE,
                                 enc_common([65779, 65780], abilities, phases, on_death=[signal('mkii_down')], leash=100.0)),
                     sources=[JH + 'suppressionbot-mk-ii-33', RETAIL432, GS, ML])


def kit(kid, name, creature, spells, auto=None, stationary=False, mine=None, label_note=None, scale=None, leash=60.0, page=None):
    """A creature of the stages: its archived abilities (Jabbithole) with a cadence of ours."""
    abilities = []
    for sp_ in spells:
        nm, spell, first, every, target = sp_[:5]
        h = sp_[5] if len(sp_) > 5 else None
        abilities.append(ab(nm, spell, first, every, target, 'derived (spell) / reference (the ability is on the archived page) / guess (cadence)',
                            'Spell4 %d; the page lists the ability (%s), the cadence is ours' % (spell, JH + (page or 'page') if page else 'Jabbithole'), hazard=h))
    enc = {'leash_range': leash, 'auto_attack': auto if auto is not None else True, 'events': False, 'abilities': abilities,
           'phases': [ph(1, 100, 'derived', 'one phase: adds have no thresholds')]}
    if stationary:
        enc['stationary'] = True
    if scale:
        enc['tuning'] = {N: {'damage_scale': scale}}
    if mine:
        enc['extra'] = {'mine': mine, 'basis': 'a mine casts one spell on itself and is gone (guess: the fuse and the trigger range are ours)'}
    block = {'provenance': 'guess', 'basis': label_note or 'Cadences are guesses; casts, telegraphs and cooldowns are the spells\' own (derived); the ability list is archived Jabbithole (reference)',
             'encounter': enc}
    if mine:
        block['module'] = 'HycrestInsurrection.Mine'
    return {'id': kid, 'name': name, 'role': 'trash', 'creature_id': {N: creature}, 'provenance': 'derived',
            'basis': 'Creature2 %d (%s)' % (creature, label_note or 'derived, with the abilities of its archived page'), 'script': block}


def kits():
    out = []
    out.append(kit('dominion-soldier', 'Dominion Soldier', 17857, [('Shell Storm', 66281, 5000, 12000, 'target'), ('Mortar Barrage', 69344, 9000, 14000, 'random_player', hz(HAZARD, 3000, 1.0))], auto=[65717], page='dominion-soldier-33'))
    out.append(kit('dominion-ambusher', 'Dominion Ambusher', 17954, [('Shell Storm', 66281, 5000, 12000, 'target'), ('Mortar Barrage', 69344, 9000, 14000, 'random_player', hz(HAZARD, 3000, 1.0))], auto=[65717], page='dominion-ambusher-33'))
    out.append(kit('dominion-shocktrooper', 'Dominion Shocktrooper', 17858, [('Slashing Strikes', 66353, 6000, 14000, 'target'), ('Feet of Fury', 66354, 10000, 12000, 'target')], auto=[65715, 65716], page='dominion-shocktrooper-33'))
    out.append(kit('dominion-guardbot', 'Dominion Guardbot', 49118, [('Chain Gun', 66148, 5000, 11000, 'target'), ('Default Attack Sequence', 66352, 9000, 15000, 'target')], auto=[65735], page='dominion-guardbot-33'))
    for cid in (50465, 50466, 17824):
        out.append(kit('dominion-scientist-%d' % cid, 'Dominion Scientist', cid, [('Flametorch', 66020, 6000, 12000, 'target'), ('Napalm Grenade', 66273, 10000, 18000, 'random_player', hz(HAZARD, 8600, 1.0))], auto=[65717], page='dominion-scientist-33'))
    out.append(kit('suppression-specialist', 'Suppression Specialist', 17742, [('Suppressing Flames', 32258, 1500, 6000, 'target')], auto=False, stationary=True, page='suppression-specialist-33'))
    out.append(kit('suppression-sniper', 'Suppression Sniper', 26360, [('Snipe', 27324, 2500, 8000, 'random_player')], auto=False, stationary=True, page='suppression-sniper-33'))
    out.append(kit('rapid-response-commando', 'Rapid Response Commando', 50378, [('Flametorch', 66020, 6000, 12000, 'target')], auto=[65717], page='rapid-response-commando-33'))
    out.append(kit('ici-assassin', 'ICI Assassin', 27148, [], auto=[65794, 65795], page='ici-assassin-33'))
    out.append(kit('ici-agent-corkus', 'ICI Agent Corkus', 27150, [('Plasma Whip', 31401, 7000, 16000, 'random_player'), ('Whirlwind', 31399, 12000, 15000, 'self')], auto=[65950, 65951], page='ici-agent-corkus-33'))
    for cid in (19115, 50676):
        out.append(kit('intelligence-recovery-agent-%d' % cid, 'Intelligence Recovery Agent', cid, [('Precision Blast', 78165, 5000, 10000, 'target'), ('Wild Barrage', 66359, 9000, 14000, 'random_player', hz(HAZARD, 3500, 1.0))], auto=[65794, 65795], page='intelligence-recovery-agent-33'))
    for cid in (19130, 50677):
        out.append(kit('intelligence-recovery-agent-%d' % cid, 'Intelligence Recovery Agent (leader)', cid, [('Triple Threat', 66275, 6000, 10000, 'target'), ('Demolition Shout', 66279, 12000, 18000, 'self')], auto=[65950, 65951], page='intelligence-recovery-agent-33'))
    for cid in (17932, 52719):
        out.append(kit('shatterforce-vanguard-%d' % cid, 'Shatterforce Vanguard', cid, [], auto=[65794, 65795], page='shatterforce-vanguard-33'))
    out.append(kit('hycrest-watchman', 'Hycrest Watchman', 17929, [('Precision Blast', 78165, 5000, 11000, 'target'), ('Wild Barrage', 66359, 9000, 15000, 'random_player', hz(HAZARD, 3500, 1.0))], auto=[65794, 65795], page='hycrest-watchman-33'))
    out.append(kit('shatterforce-responsebot', 'Shatterforce Responsebot', 18509, [("Rock 'Em", 66398, 5000, 14000, 'target'), ('Eradicate', 66395, 9000, 17000, 'target'), ('Exterminate', 66397, 15000, 21000, 'random_player')], auto=[65779, 65780], page='shatterforce-responsebot-33', scale=DAMAGE_SCALE))
    out.append(kit('chua-warblimp', 'Chua Warblimp', 17991, [('Gatling Blast', 48587, 4000, 12000, 'random_player')], auto=False, stationary=True, page='chua-warblimp-33',
                   label_note='the Gatling Blast (48587: two 8 m squares, 4 s cast and 4 s channel) is on the archived page (reference)'))
    out.append(kit('shatterforce-mine', 'Shatterforce Mine', 17964, [], auto=False, stationary=True, mine={'mode': 'fuse', 'spell': 26842, 'after_ms': 2000, 'gone_ms': 3200},
                   label_note='the mine Arsenax Severus\' Severus Special summons; Severus Mine Explosion 26842 (derived)'))
    out.append(kit('land-mine', 'Land Mine', 21913, [], auto=False, stationary=True, mine={'mode': 'proximity', 'spell': 29061, 'range': 5.0, 'poll_ms': 500, 'gone_ms': 1800},
                   label_note='Landmine - Hycrest Adventure; Detonate 29061 (derived)'))
    return out


# -- everybody on the floor -------------------------------------------------------------------------------------------------------------------------------
# An anchor's height is that of its own point: a group on a ring round it can hang over a slope or stand in a wall or a fence. The positions below
# replace those of the spawn verbs they name ("stage/trigger/group/which verb of the trigger"): the nearest places to the ones above where the
# client's own map has a floor and room for a body of 0.5 m (derived: tools/traversal on the client archive; which group stands where stays as given above).
ON_THE_FLOOR = {
    '420/farmer/s420_farmer/0': [[-2511.3, -918.51, -1678.2]],
    '421/lab/s421_scientists/0': [[-2368.9, -925.03, -1463.5], [-2386.87, -923.87, -1455.11], [-2386.9, -924.07, -1474.4]],
    '422/parts/s422_patrol_b/3': [[-2358.84, -923.58, -1294.67], [-2362.84, -923.71, -1290.67], [-2366.84, -923.31, -1294.67], [-2361.8, -923.05, -1298.7]],
    '423/start/s423_miller/2': [[-2340.0, -927.24, -1502.9], [-2340.5, -927.24, -1501.4], [-2342.0, -927.24, -1502.9], [-2340.5, -927.24, -1504.4]],
    '423/start/s423_thatcher/0': [[-2397.82, -925.2, -1219.2], [-2399.32, -925.25, -1217.7], [-2400.6, -925.33, -1218.8], [-2399.32, -925.38, -1220.7]],
    '423/start/s423_bell/1': [[-2262.16, -924.81, -1332.6], [-2263.7, -924.81, -1331.6], [-2265.16, -924.81, -1332.6], [-2263.66, -924.81, -1334.1]],
    '423/thatcher_home/s423_thatcher_end/0': [[-2346.8, -920.05, -1186.6], [-2356.1, -919.11, -1181.8], [-2356.1, -920.14, -1192.2]],
    '424/agent/s424_fia/0': [[-2400.0, -868.12, -1992.3]],
    '424/w2/s424_w2/1': [[-2393.72, -868.11, -1997.02], [-2404.7, -868.14, -1990.7], [-2404.22, -868.26, -2003.08]],
    '424/w1/s424_w1/1': [[-2393.72, -868.11, -1997.02], [-2404.7, -868.14, -1990.7], [-2404.22, -868.26, -2003.08]],
    '425/cells/s425_farmers/0': [[-2668.03, -880.88, -1769.21], [-2671.03, -880.88, -1766.21], [-2674.03, -880.88, -1769.21], [-2669.7, -880.88, -1773.0]],
    '425/freed/s425_rebels/1': [[-2668.03, -880.88, -1769.21], [-2671.0, -880.87, -1765.9], [-2673.46, -880.88, -1767.45], [-2673.46, -880.88, -1770.97],
        [-2670.1, -880.88, -1772.6]],
    '427/farmer/s427_farmer/0': [[-2482.4, -928.21, -1800.0]],
    '428/run/s428_mines/0': [[-2502.0, -929.25, -1244.9]],
    '428/run/s428_mines/1': [[-2511.3, -929.12, -1224.7]],
    '428/parts/s428_parts/0': [[-2451, -921.38, -1367], [-2421, -921.19, -1405], [-2474, -925.62, -1302], [-2482, -924.44, -1335], [-2434, -924.75, -1435],
        [-2462, -927.88, -1269], [-2406, -923.44, -1447], [-2460, -923.19, -1391], [-2495, -925.5, -1370]],
    '428/run/s428_mines/2': [[-2520.6, -925.82, -1204.4]],
    '429/bots/s429_guards/1': [[-2353.0, -921.61, -1312.3], [-2358.0, -921.98, -1307.3], [-2363.0, -921.89, -1312.3], [-2358.0, -921.56, -1317.3]],
    '429/reinforcements/s429_reinforcements/0': [[-2308.4, -924.44, -1236.3], [-2313.4, -922.78, -1231.3], [-2318.4, -923.2, -1236.3], [-2313.41, -923.89, -1241.34]],
    '430/vesna/s430_skiff/1': [[-2529.2, -925.82, -1189.8]],
    '430/vesna/s430_vesna/0': [[-2523.0, -925.82, -1191.2]],
    '430/skiff_1814/s430_skiff_1814/0': [[-2268.9, -924.81, -1379.0]],
    '433/guards/s433_guard/0': [[-2280.2, -868.64, -1880.9], [-2269.8, -868.64, -1877.0]],
    '433/systems/s433_crowd/6': [[-2281.55, -872.25, -1916.19], [-2286.05, -872.25, -1908.4], [-2294.8, -872.25, -1908.0], [-2299.55, -872.25, -1916.19],
        [-2295.05, -872.38, -1923.98], [-2286.05, -872.13, -1923.98]],
    '434/w2/s434_w2/2': [[-2614.8, -881.0, -1769.1]],
    '434/w3/s434_twilo/1': [[-2615.9, -881.0, -1767.6]],
    '434/hack/s434_w1/0': [[-2604.7, -881.0, -1770.9], [-2608.9, -881.0, -1761.0], [-2618.92, -879.75, -1760.95], [-2623.9, -880.98, -1769.6],
        [-2618.9, -881.0, -1778.3], [-2608.9, -881.0, -1778.3]],
    '434/w3/s434_w3/2': [[-2604.7, -881.0, -1770.9], [-2613.92, -879.54, -1759.61], [-2623.9, -880.98, -1769.6], [-2613.9, -881.0, -1779.6]],
    '434/rhadman/s434_rhadman/0': [[-2483.6, -878.17, -1838.1]],
    '434/w2/s434_w2/1': [[-2604.7, -881.0, -1770.9], [-2613.92, -879.54, -1759.61], [-2623.9, -880.98, -1769.6], [-2613.9, -881.0, -1779.6]],
}


def on_the_floor():
    for key, spots in ON_THE_FLOOR.items():
        ev, trigger, group, k = key.split('/')
        verbs = next(t for t in STAGES[int(ev)]['triggers'] if t['id'] == trigger)['do']
        v = verbs[int(k)]
        assert v['group'] == group, key
        for old in ('wl', 'at', 'dx', 'dy', 'dz', 'ring', 'n'):
            v.pop(old, None)
        v['spots'] = spots


on_the_floor()

# -- spawns and entrances -----------------------------------------------------------------------------------------------------------------------------
DROPSHIP_BASIS = ('Creature2 17722 "Dominion Drop Ship - Hycrest Adventure" is a Platform unit (CreationTypeEnum 11, model PRP_Ship_Imperium_Transport_001, display 23787) (derived). '
                  'Its place is the first node of the client\'s Spline2 4643 (world 1149), a closed loop of 184 s about 100 m above the abandoned barn (derived); the run\'s start marker WL13390 is 10 m from that node and '
                  'the Jabbithole sightings of Vice-Marshal Dawson (98, y -827 to -834) lie on the same loop, about 5 m to its outer side and 4.4 m below it: he rode the ship (reference, Jabbithole archive). '
                  'A retail video (2015) starts in its dark hold, the player jumps out and lands at the barn unhurt: https://www.youtube.com/watch?v=yzNJAjNUurc&t=0 (reference). '
                  'Its yaw is node 0\'s facing (derived). It waits there and sets off on the loop 10 s after the first arrival (a client test against a retail video). '
                  'A fall from it is forgiven for 20 s (the jump to the barn takes about 6 s in the video; guess).'
                  ' A player who steps off it gets Spell4 47734 "Hycrest Adventure - Fire Jetpack / Rocketpack" (3 s GravityMultiplier 0.1 and FallingDamageMultiplier 0, the rocket pack\'s visual group 10216; derived from the client tables).'
                  ' It fires 0.8 s into the fall and lasts 5 s (the retail video; the client row has 3 s, spell_effect_overrides.json).')
START_BASIS = ('WorldLocation2 13390 (zone 4149 Abandoned Orchards, 100 m above the barn) is the start of contributed world data and lies in the drop ship\'s hold, 10 m from the first node of its loop (Spline2 4643) and 2.4 m above where Dawson stood on its deck (derived / reference: Jabbithole). '
               'A retail video (2015) starts there: https://www.youtube.com/watch?v=yzNJAjNUurc&t=0. The group jumps out and lands at the abandoned barn (WL13091), where objectives 189, 2171 and 1956 meet (derived).')
EXIT = {'creature_id': 36869, 'instance_portal_id': None}
START = A(13091)
ENTRANCES = [
    {'kind': 'exit_portal', 'label': 'Exit Simulation (portal)', 'world_id': 1149, 'creature_id': 36869, 'position': [START[0] + 7.0, START[1], START[2] + 3.0], 'yaw': 0.0, 'provenance': 'guess',
     'basis': 'Creature2 36869 "Exit Simulation - Adventure - Exits Instance" (derived: the exit the adventures share); beside the start, the abandoned barn WL13091 (guess). The last stage puts one beside the finale\'s rally'},
]


def carry_over(spawns, old):
    """A spawn that is in the file already keeps its factions (no table needed) and, while it stands where it stood, the
    note of the floor-height pass (tools/spawn_heights)."""
    was = {s['id']: s for s in old}
    for s in spawns:
        o = was.get(s['id'])
        if o is None or o['creature_id'] != s['creature_id']:
            continue
        for k in ('faction1', 'faction2'):
            s.pop(k, None)
            if k in o:
                s[k] = o[k]
        if 'height' in o and o['position'] == s['position']:
            s['height'] = o['height']
    return spawns


def in_order(new, old):
    """`new` with its keys in the order the file has them, so that a run changes only what differs."""
    if isinstance(new, dict) and isinstance(old, dict):
        keys = [k for k in old if k in new] + [k for k in new if k not in old]
        return {k: in_order(new[k], old.get(k)) for k in keys}
    if isinstance(new, list) and isinstance(old, list) and len(new) == len(old):
        return [in_order(n, o) for n, o in zip(new, old)]
    return new


def spawn_entry(sid, creature, name, pos, yaw, basis, **extra):
    s = {'id': sid, 'creature_id': {N: creature}, 'name': name, 'position': pos, 'yaw': yaw, 'provenance': 'guess', 'basis': basis}
    s.update(extra)
    f = faction_of(creature)
    if f:
        s['faction1'] = f
        s['faction2'] = f
    return s


def spawns():
    out = [spawn_entry('hyc-exit-start', 36869, 'Exit Simulation', [START[0] + 7.0, START[1], START[2] + 3.0], 0.0,
                       'Creature2 36869 (the exit the adventures share): an exit beside the start so that a group can leave before the first stage (guess). Entity type 14 (portal) with the display of the entrance portal of the Ruins of Kel Voreth (guess).',
                       role='portal', phase=0, entity_type=14, display_info=22237)]
    out.append(spawn_entry('hyc-intro-dropship', 17722, 'Dominion Drop Ship', DROPSHIP, 82.25, DROPSHIP_BASIS,
                           role='platform', phase=0, entity_type=11, display_info=23787, platform={'parked': True, 'spline': 4643, 'mode': 2, 'fall_grace_ms': 20000, 'leave_spell': 47734, 'leave_spell_delay_ms': 800}))
    bosses = [  # (id, creature, name, position, phase, encounter, why)
        ('hyc-arsenax-ambush', 48373, 'Arsenax Severus', [A(13109)[0], -906.62, A(13109)[2]], 3, 'arsenax_ambush', 'Breach of Protocol: the ambush at WL13109 (derived anchor); the stage script spawns him'),
        ('hyc-groo', 23503, '"Twitchy" Groo', A(40368), 1, 'groo', 'The Science of Revenge: WL40368 (objective 1947, derived)'),
        ('hyc-fia', 18445, 'Field Intelligence Agent', [-2400.0, -868.12, -1992.3], 2, 'field_intelligence_agent', 'The Keymaster: WL13106 (objective 209 and the archived map point, derived / reference)'),
        ('hyc-mkii', 50758, 'Suppressionbot Mk. II', mid(CHECK, CHECK, 0), 5, 'suppressionbot_mk_ii', 'All Aboard: the checkpoint WL13143 (derived)'),
        ('hyc-arsenax', 17928, 'Arsenax Severus', A(CHURCH), 5, 'arsenax', 'Priority Target: the church, WL45046 (objectives 195 / 196, derived)'),
        ('hyc-rhadman', 48613, 'Major Rhadman', [-2483.6, -878.17, -1838.1], 5, 'rhadman', 'Coup de Grace: the Town Square, WL38946 (objectives 1826 / 1827, derived)'),
        ('hyc-feraakh', 48617, 'Lieutenant Feraakh', A(FERAAKH), 5, 'feraakh', 'Coup de Grace: WL39437 (objective 1829, derived)'),
        ('hyc-twilo', 48778, 'Twilo Pim', [-2615.92, -881.0, -1767.61], 5, 'twilo_pim', 'Coup de Grace: the third wave at the controls, WL38945 (derived anchor, guess offset)'),
    ]
    for sid, cid, name, pos, phase, enc, why in bosses:
        out.append(spawn_entry(sid, cid, name, pos, 0.0, '%s. Phase %d: the stage script spawns it when its objective comes (guess)' % (why, phase), role='boss', encounter=enc, phase=phase))
    return out + population()


# The creatures that stand on the map whatever the group does: (Creature2, name, places). A place is where the archived Jabbithole
# database saw the creature more than once within 8 m (world 1149; reference), at the height of the client's terrain under it (derived). Left
# out: places within 18 m of a stage's own spawns, 30 m of a boss, 35 m of a rally point and 60 m of the start, and a second place of the same
# creature close to the first (a patrol seen twice). That these stood there in every stage is a guess: a sighting does not name its stage.
# Without the Dominion Scientists (17824): their deaths count for The Science of Revenge.
POPULATION = [
    (17857, 'Dominion Soldier', [
        (-2312, -926.5, -1294),
        (-2300, -923.1, -1392), (-2375, -910.4, -1725),
    ]),
    (17858, 'Dominion Shocktrooper', [
        (-2327, -925.8, -1268), (-2315, -923.0, -1419), (-2485, -931.1, -1502), (-2249, -928.8, -1283),
        (-2400, -921.0, -1316), (-2593, -878.4, -1822), (-2391, -910.4, -1742),
    ]),
    (17859, 'Dominion Techsmith', [
        (-2593, -878.6, -1820), (-2401, -919.2, -1311),
        (-2323, -925.6, -1269), (-2338, -925.5, -1264),
    ]),
    (18516, 'Dominion Tracker', [
        (-2301, -926.1, -1285), (-2351, -928.6, -1684),
    ]),
    (18517, 'Dominion Tracking Lizard', [
        (-2529, -932.3, -1547), (-2401, -914.7, -1708), (-2396, -926.5, -1687),
    ]),
    (17856, 'Dominion Scout', [
        (-2493, -926.5, -1302), (-2415, -929.0, -1636), (-2433, -925.8, -1282), (-2406, -929.9, -1568), (-2504, -927.1, -1401),
        (-2422, -908.9, -1727), (-2442, -915.4, -1708), (-2366, -918.8, -1370), (-2346, -900.1, -1797),
    ]),
    (17823, 'Dominion Recon Specialist', [
        (-2365, -908.8, -1797), (-2512, -929.5, -1495), (-2356, -922.4, -1433),
    ]),
    (49122, 'Predator Drone', [
        (-2619, -880.8, -1735),
    ]),
    (17745, 'Shatterforce Trooper', [
        (-2373, -869.0, -1948), (-2592, -879.0, -1818), (-2454, -880.4, -1941), (-2433, -880.2, -1908), (-2426, -880.2, -1920),
        (-2405, -880.4, -1891), (-2371, -867.6, -1959),
    ]),
    (17804, 'Dominion Commando', [
        (-2317, -867.4, -1981), (-2302, -868.4, -1983), (-2425, -880.0, -1936), (-2438, -878.9, -1937),
    ]),
    (17932, 'Shatterforce Vanguard', [
        (-2301, -868.3, -1880),
    ]),
    (17929, 'Hycrest Watchman', [
        (-2409, -880.2, -1876), (-2455, -881.2, -1810), (-2417, -880.4, -1881),
    ]),
    (18465, 'Elite Shatterforce Enforcer', [
        (-2358, -872.6, -1910), (-2348, -872.9, -1913), (-2356, -872.4, -1921), (-2357, -870.9, -1931),
    ]),
    (17733, 'Hycrest Citizen', [
        (-2460, -878.8, -1844),
    ]),
    (17734, 'Hycrest Citizen', [
        (-2538, -877.6, -1858),
    ]),
    (17735, 'Hycrest Citizen', [
        (-2449, -881.0, -1891),
    ]),
    (17736, 'Hycrest Citizen', [
        (-2404, -879.8, -1911),
    ]),
    (17737, 'Hycrest Citizen', [
        (-2512, -878.4, -1878),
    ]),
    (17738, 'Hycrest Citizen', [
        (-2463, -880.8, -1895),
    ]),
    (18131, 'Hycrest Citizen', [
        (-2530, -876.8, -1876),
    ]),
    (18132, 'Hycrest Citizen', [
        (-2474, -878.8, -1865),
    ]),
    (48880, 'Hycrest Freedom Fighter', [
        (-2287, -926.2, -1280), (-2272, -926.5, -1345),
    ]),
    (48882, 'Hycrest Freedom Fighter', [
        (-2400, -926.0, -1242),
    ]),
]
# Patrols: (Creature2, name, whether the way is a round, the way). The sightings of these creatures lie along lines, which are the ways here: all
# sightings of one line are one creature that walks it, not one each (derived from the sightings, reference; the heights are the client's terrain).
# How many walk a line, that they turn around at its end, and that they walk at the model's pace is a guess.
PATROLS = [
    (18211, 'Shatterforce Suppressionbot', False, [  # the road over Miller's Hill
        (-2267.0, -921.9, -1725.0), (-2268.0, -921.6, -1728.0), (-2269.0, -920.8, -1732.5), (-2270.0, -920.2, -1737.0), (-2269.0, -919.4, -1744.0), (-2273.5, -918.6, -1747.5),
        (-2278.0, -917.8, -1751.0), (-2282.0, -917.2, -1755.0), (-2286.0, -916.1, -1759.0), (-2291.0, -914.0, -1765.0), (-2296.0, -913.0, -1767.5), (-2301.0, -911.8, -1770.0),
        (-2307.5, -910.9, -1770.0), (-2314.0, -909.6, -1770.0), (-2319.0, -908.6, -1771.0), (-2325.0, -907.2, -1776.0), (-2328.0, -904.5, -1783.0), (-2327.0, -902.5, -1789.0),
        (-2330.5, -901.0, -1792.5), (-2334.0, -900.2, -1796.0), (-2336.5, -898.9, -1800.0), (-2339.0, -897.8, -1804.0), (-2341.3, -895.1, -1810.3), (-2343.7, -893.2, -1816.7),
        (-2346.0, -891.4, -1823.0),
    ]),
    (18211, 'Shatterforce Suppressionbot', False, [  # through the Southern Orchards
        (-2591.0, -921.5, -1588.0), (-2586.0, -922.0, -1585.7), (-2581.0, -922.4, -1583.3), (-2576.0, -923.4, -1581.0), (-2571.0, -924.1, -1578.7), (-2566.0, -925.1, -1576.3),
        (-2561.0, -925.8, -1574.0), (-2556.5, -926.6, -1568.0), (-2552.0, -929.2, -1562.0), (-2546.8, -930.1, -1559.6), (-2541.6, -930.5, -1557.2), (-2536.4, -931.1, -1554.8),
        (-2531.2, -931.9, -1552.4), (-2526.0, -932.4, -1550.0), (-2520.4, -932.2, -1549.0), (-2514.8, -931.9, -1548.0), (-2509.2, -930.8, -1547.0), (-2503.6, -930.4, -1546.0),
        (-2498.0, -929.9, -1545.0), (-2492.0, -929.8, -1542.5), (-2486.0, -929.1, -1540.0), (-2480.5, -929.0, -1539.5), (-2475.0, -929.0, -1539.0), (-2469.6, -929.1, -1539.2),
        (-2464.2, -929.1, -1539.4), (-2458.8, -929.2, -1539.6), (-2453.4, -929.4, -1539.8), (-2448.0, -929.5, -1540.0),
    ]),
    (17823, 'Dominion Recon Specialist', False, [
        (-2409.0, -930.6, -1612.0), (-2409.0, -930.4, -1617.0), (-2409.0, -930.4, -1622.0), (-2408.0, -930.1, -1628.0), (-2407.0, -930.0, -1634.0), (-2406.0, -930.0, -1639.2),
        (-2405.0, -929.9, -1644.5), (-2404.0, -929.9, -1649.8), (-2403.0, -929.8, -1655.0),
    ]),
    (18516, 'Dominion Tracker', False, [
        (-2462.0, -921.6, -1687.0), (-2457.5, -922.1, -1685.5), (-2453.0, -923.1, -1684.0), (-2446.0, -923.4, -1685.0), (-2440.5, -923.6, -1685.0), (-2435.0, -924.0, -1685.0),
    ]),
    (18516, 'Dominion Tracker', False, [
        (-2504.0, -927.8, -1443.0), (-2503.5, -927.5, -1437.0), (-2503.0, -928.6, -1431.0), (-2499.0, -929.0, -1428.0), (-2494.0, -927.1, -1422.0),
    ]),
]

# The people of the town and more of its guards, each where the database saw one (reference; single sightings too, since a retail video of The
# Thresher Initiative shows the streets as full as these places make them: https://youtu.be/XsdZ2TV0kv4?t=160). In that video citizens stand
# in twos to fives along the streets and sit on the town square under guard (https://youtu.be/XsdZ2TV0kv4?t=172). Sightings closer
# than 1.5 m (citizens) or 7 m (guards) to another are taken as the same one. Which of the rows of their name stands where is a guess.
TOWN_GUARDS = [
    (17745, 'Shatterforce Trooper', [
        (-2581, -879.6, -1820), (-2514, -882.0, -1819), (-2426, -880.2, -1892), (-2420, -880.2, -1908), (-2396, -877.1, -1933), (-2394, -877.2, -1913),
        (-2379, -868.2, -1953), (-2363, -873.4, -1881), (-2293, -869.9, -1969), (-2278, -872.6, -1826),
    ]),
    (18465, 'Elite Shatterforce Enforcer', [
        (-2374, -873.2, -1908), (-2368, -873.0, -1918), (-2365, -873.0, -1909), (-2353.5, -873.0, -1891.5), (-2344, -872.9, -1905), (-2340, -871.6, -1922),
        (-2338, -872.5, -1912),
    ]),
]
CITIZENS = (17733, 17736, 17734, 17737, 17735, 17738, 18131, 18134, 18132, 18135, 18133)
TOWN_CITIZENS = [
    (-2584, -877.4, -1829), (-2575, -878.0, -1826), (-2565, -877.4, -1832), (-2535, -877.2, -1863), (-2532, -878.2, -1861), (-2530, -877.2, -1874),
    (-2515, -881.0, -1860), (-2514, -881.0, -1862), (-2512, -881.1, -1860), (-2512, -880.9, -1863), (-2510, -881.0, -1862), (-2509, -877.6, -1880),
    (-2503, -881.1, -1852), (-2493, -878.85, -1855), (-2491, -879.1, -1858), (-2491, -878.2, -1851), (-2479, -878.5, -1866), (-2479, -878.6, -1856),
    (-2478, -878.8, -1860), (-2477, -878.0, -1874), (-2475, -878.6, -1852), (-2474, -878.8, -1857), (-2472, -878.9, -1855), (-2469, -879.2, -1873),
    (-2468, -878.9, -1861), (-2468, -878.8, -1852), (-2465, -878.8, -1846), (-2463, -880.5, -1899), (-2463, -878.8, -1854), (-2462, -878.8, -1838),
    (-2462, -878.9, -1834), (-2461, -878.8, -1854), (-2461, -878.9, -1830), (-2460, -878.9, -1838), (-2457, -878.8, -1848), (-2456, -878.9, -1836),
    (-2456, -875.2, -1860), (-2447, -880.6, -1885), (-2446, -880.6, -1889), (-2416, -880.2, -1896), (-2410, -880.2, -1915), (-2382, -874.4, -1919),
    (-2271, -871.0, -1936), (-2270, -871.1, -1926),
]
FRIENDS = (17733, 17734, 17735, 17736, 17737, 17738, 18131, 18132, 18133, 18134, 18135, 48880, 48882)


def population():
    out = []
    for cid, name, places in POPULATION:
        for i, place in enumerate(places):
            n = len(out)
            out.append(spawn_entry('hyc-map-%03d' % (n + 1), cid, name, list(place), float(n * 137 % 360),
                                   'Seen here more than once in retail (Jabbithole, world 1149: reference); that it stands in every stage, and its facing: guess',
                                   role='npc' if cid in FRIENDS else 'trash', phase=0))
    for cid, name, loop, way in PATROLS:
        n = len(out)
        out.append(spawn_entry('hyc-map-%03d' % (n + 1), cid, name, list(way[0]), facing(way[0], way[1]),
                               'Walks along a line of sightings (Jabbithole, world 1149: reference); that one creature walks it, all the time and in every stage: guess',
                               role='trash', phase=0, patrol=[list(p) for p in way], patrol_mode='cyclic' if loop else 'back_and_forth'))
    seen = 'Seen here in retail (Jabbithole, world 1149: reference; the town as full as this: https://youtu.be/XsdZ2TV0kv4?t=160); that it stands in every stage, '
    for cid, name, places in TOWN_GUARDS:
        for place in places:
            n = len(out)
            out.append(spawn_entry('hyc-map-%03d' % (n + 1), cid, name, list(place), float(n * 137 % 360), seen + 'and its facing: guess', role='trash', phase=0))
    for i, place in enumerate(TOWN_CITIZENS):
        n = len(out)
        others = [p for p in TOWN_CITIZENS if p != place and math.dist(p, place) < 5]
        # those who stand together face each other
        yaw = facing(place, [sum(c) / len(others) for c in zip(*others)]) if others else float(n * 137 % 360)
        sits = on_the_square(place)
        out.append(spawn_entry('hyc-map-%03d' % (n + 1), CITIZENS[i % len(CITIZENS)], 'Hycrest Citizen', list(place), yaw,
                               seen + 'which of the rows of that name it is' + (', that it sits (the video shows citizens sitting on the square)' if sits else '') + ' and its facing: guess',
                               role='npc', phase=0, **({'stand_state': 1} if sits else {})))
    return [s for s in out if s['id'] not in IN_THE_WAY]


# Within 18 m of a stage's own enemies (12 m of its props): All Aboard's last fight (005), Breach of Protocol's ambushers (010, 029), the
# attackers of Raid Warning (001, 015, and 067, whose line of sightings is where
# they stand) and Priority Target's guards (039, 069, 074) and force field (044).
IN_THE_WAY = {'hyc-map-%03d' % n for n in (1, 5, 10, 15, 29, 39, 44, 67, 69, 74)}


# All Aboard's train runs down the road over Miller's Hill, on which a Suppressionbot walks and a Tracking Lizard stands (client test: they went through each
# other). The adventure's last stage takes both kinds from the map; whether retail's were there then is not known (guess).
STAGES[432]['triggers'][0]['do'] += [{'despawn_creature': 18211}, {'despawn_creature': 18517}]

def on_the_square(place):
    """The town square, where the video shows the citizens sitting (StandState 1, the client's /sit)."""
    return -2480 <= place[0] <= -2456 and -1866 <= place[2] <= -1830 and place[1] < -876


def definitions():
    """Event definitions for public_event_dungeons.json."""
    events = []
    # the main event: the medal
    events.append({
        'id': 419, 'name': 'The Hycrest Insurrection (world 1149)', 'start': {'kind': 'script'}, 'scope': 'instance', 'medal': 'points',
        'thresholds': [5000, 7500, 10000],
        'points': {'1708': 5000, '5237': 2500, '5238': 2500},
        'bonus': [5237, 5238, 5239], 'hold_unless_failed': [5237, 5238, 5239], 'may_fail': [5237, 5238, 5239],
        'provenance': 'guess',
        'basis': ('designed. The objectives of event 419 are the client rows: 1708 "Lead the Hycrest Rebels to victory" (the adventure), 5183 the rookie challenge (not built) and 5237-5239, three hidden Main objectives with no text (flags 0x01 initial, 0x04 not required). '
                  'Every medalPointValue is 0, so the medal is ours (guess): 1708 is 5000 points (bronze: the adventure is won), 5237 holds 2500 points unless the 30 minutes pass (silver) and 5238 holds 2500 more unless the 25 minutes pass or the group wipes (gold) '
                  '(' + EL + '; ' + ML + ' gives 30 and 35: the sources disagree and the first is kept, and InstancePortal 96\'s expected completion time is 30 minutes, derived). '
                  '5239 holds unless a player dies (the achievements "Hycrest Survivalist" and "Insurrection Master"; no points: guess that the medal does not depend on deaths). Thresholds 5000 / 7500 / 10000.'),
    })
    INTRO_PAY = ' It pays nothing itself (no_pay, designed): it is a talk and a briefing with no fight, before the adventure (419) begins.'
    for ev, st in STAGES.items():
        d = DEFS[ev]
        e = {'id': ev, 'name': '%s (Hycrest Insurrection)' % st['name'], 'start': {'kind': 'script'}, 'scope': 'instance'}
        if ev not in (418, 445):
            e['thresholds'] = [1, 1, 1]
        e['sequence'] = d['sequence']
        if d.get('counts'):
            e['counts'] = d['counts']
        if d.get('credit'):
            e['credit'] = d['credit']
        for key in ('may_fail', 'retry', 'same_clock', 'succeed_with', 'script_only', 'script_activates', 'early_kills'):
            if d.get(key):
                e[key] = d[key]
        if d.get('locations'):
            e['locations'] = d['locations']
        if ev == 418:
            e['no_pay'] = True
        e['provenance'] = 'guess'
        e['basis'] = ('designed. ' + BASIS[ev] + (INTRO_PAY if ev == 418 else '') + (' Reward tier: any contribution is the top tier (guess: "blue gear at each regroup", ' + ML + ').' if ev not in (418, 445) else ''))
        events.append(e)
    return events


def main():
    doc = json.load(open(DOC_PATH))
    encounters = [arsenax('arsenax', 17928, False), arsenax('arsenax_ambush', 48373, True), rhadman(), feraakh(), groo(), twilo(), fia(), mk2()]
    doc['encounters'] = encounters
    doc['trash'] = kits()
    doc['spawns'] = carry_over(spawns(), doc0['spawns'])
    doc['entrances'] = [e for e in doc['entrances'] if e.get('kind') != 'exit_portal'] + ENTRANCES
    for e in doc['entrances']:
        if e.get('kind') == 'start':
            e.update(DROPSHIP_START, basis=START_BASIS, provenance='reference')
    doc['level'] = {'creature_level': LEVEL, 'queue_min': 15, 'normal_creature_level': LEVEL}
    doc['faction'] = 'Exile'
    doc['routes'] = {
        'votes': {
            '45': {'event': 419, 'options': [420, 421, 422], 'provenance': 'derived', 'basis': 'PublicEventVote 45 "The Hycrest Insurrection": the three missions, in the order of its option texts (432875-432877)'},
            '46': {'event': 419, 'options': [423, 424, 425], 'provenance': 'derived', 'basis': 'PublicEventVote 46 (option texts 432884-432886)'},
            '47': {'event': 419, 'options': [429, 430, 431], 'provenance': 'derived', 'basis': 'PublicEventVote 47 (option texts 432893-432895)'},
            '48': {'event': 419, 'options': [429, 430], 'provenance': 'derived', 'basis': 'PublicEventVote 48 (option texts 432901-432902)'},
            '49': {'event': 419, 'options': [431, 430], 'provenance': 'derived', 'basis': 'PublicEventVote 49 (option texts 432907-432908: The Underground, Raid Warning)'},
            '54': {'event': 418, 'options': ['skip', 'stay'], 'provenance': 'guess', 'basis': 'PublicEventVote 54 "Bypass Intro" (Skip Ahead / Stay Put) is tied to no event in the tables; that it is the Hycrest intro (418) is a guess (it follows the Hycrest votes)'},
        },
        'branches': {
            'votes': {},
            'third': {
                'table': {'420,424': 426, '421,424': 427, '420,425': 427, '421,425': 428, '420,423': 426, '422,423': 427, '422,424': 428, '421,423': 426, '422,425': 428},
                'pool': [426, 427, 428],
                'provenance': 'reference',
                'basis': ('GameSkinny (2014) (' + GS + '). Elijaa and Wildstar Life call the third task random. Retail videos show The Farmer\'s '
                          'Daughter, then The Great Escape: Breach of Protocol (https://www.youtube.com/watch?v=B48tvnxukb0, https://www.youtube.com/watch?v=fU8VxLH47Ag, https://www.youtube.com/watch?v=6CCRdURgG-U); a retail video shows Leveling the Field, then The Great Escape: The Thresher Initiative (https://www.youtube.com/watch?v=njFHvyNcXD8); a retail video shows Leveling the Field, then The Keymaster: '
                          'Midnight Counterstrike (https://youtu.be/wzlKJl_OeJU?t=1717). The last two follow the missions\' tags in the client\'s Creature2 and Spell4 descriptions (derived): every stage has '
                          'a Merciful, a Tactical and a Militant mission (PE420/423 Merciful, PE421/424/427 Tactical, PE422/425 Militant; Breach\'s Ayita is "T3 Merciful"). '
                          'The seven reported pairs give one rule: two alike keep their kind, Merciful with Tactical gives Merciful, Tactical with Militant gives '
                          'Militant, Merciful with Militant gives Tactical. So The Science of Revenge, then The Great Escape: Breach of Protocol; Leveling the Field, '
                          'then Jailbreak: Midnight Counterstrike (guess; each stage 3 comes from three pairs)')},
            'fourth': {'426': 48, '427': 47, '428': 49},
            'finale': {'429': 432, '430': 433, '431': 434},
            'finale_basis': 'GameSkinny (' + GS + '); '
                            'the third stage decides the vote that follows: Thresher offers all three, Breach Clearance or Raid Warning, Midnight The Underground or Raid Warning (PublicEventVote 47 / 48 / 49, derived)',
        },
        'medals': {
            'main_obj': 1708, 'silver_obj': 5237, 'gold_obj': 5238, 'deathless_obj': 5239, 'silver_ms': 1_800_000, 'gold_ms': 1_500_000,
            'provenance': 'guess',
            'basis': 'Gold under 25 minutes without a wipe, silver under 30 (' + EL + '); the clocks start when the intro is over (guess); the carriers are the three hidden Main objectives of event 419 (guess)',
        },
        'exit': {'creature_id': 36869, 'entity_type': 14, 'display_info': 22237, 'provenance': 'guess',
                 'by_finale': {'432': [-2304.0, -924.3, -1417.0], '433': [-2263.0, -865.0, -1862.0], '434': {'wl': FERAAKH, 'dx': 5, 'dz': 0}},
                 'basis': 'Creature2 36869 (the shared adventure exit); after the finale one stands where the finale ended: by the church after Priority Target, where the archived Jabbithole database saw it (reference), in the field beside the train after All Aboard and where Feraakh fell after Coup de Grace (guess); display of the entrance portal of the Ruins of Kel Voreth (guess)'},
        'achievements': {
            'medals': {'1': 3347, '2': 3348, '3': 3349}, 'finales': {'432': 3350, '433': 3351, '434': 3352},
            'speedster': 4684, 'survivalist': 4685, 'master': 4686, 'provenance': 'derived',
            'basis': ('Achievement rows of category 95, type 12 (awarded by the script; the client says what for): Rebel, Guerilla and Freedom Fighter (a bronze, silver, gold medal; the last gives title 132), Humanitarian Effort, Cunning Stroke and Martial Glory '
                      '(All Aboard, Priority Target and Coup de Grace completed), Hycrest Speedster (under 25 minutes), Hycrest Survivalist (no team deaths) and Insurrection Master (both). Revolutionary 3353 (type 7, title 133) follows from the three finales by itself. '
                      'A better medal also gives those below it, as the public event achievements (type 57) count a medal of at least their tier (guess for these)'),
        },
        'crowd': {'guards': [17929, 17932, 52719, 17745, 18465], 'provenance': 'guess',
                  'basis': ('The Hycrest Citizens (17733-17738, 18131-18135) are tagged "Hide in Crowds" and the spell Hide Players - Hycrest Citizen (27231) says; the guards tagged the same way are the Watchman 17929, '
                            'the Vanguards 17932 / 52719, the Shatterforce Trooper 17745 and Enforcer 18465 (derived). (' + ML + '). '
                            'The disguise itself is not modelled: while every living player is within 10 m of a crowd, those guards ignore the group (guess)')},
        'holocrypts': {
            'stations': [{'name': 'the abandoned barn', 'position': A(13091), 'yaw': 0.0}],
            'provenance': 'guess',
            'basis': ('Where a player who died wakes: by the abandoned barn (WorldLocation2 13091), '
                      'the instance\'s start before the drop ship (guess, unchanged). '
                      'The start itself is no place to wake: the ship flies off 10 s after the group arrives, and its parked place is 100 m up in the air'),
        },
        'council': council(),
        'stages': {str(ev): st for ev, st in STAGES.items()},
    }
    doc['routes']['branches'].pop('votes')
    doc['generated_by'] = 'tools/research/hycrest_insurrection.py (Level 2, 2026-10-13) over the research pass of docs/dungeons/hycrest-insurrection.md (2026-10-10)'
    doc['lockout'] = {'period': 'none', 'provenance': 'reference', 'basis': 'Adventures had no lockout (reference: they were repeatable; ' + EL + ')'}
    doc['medals'] = {'event_id': 419, 'provenance': 'guess', 'basis': 'See public_event_dungeons.json event 419: bronze 5000, silver 7500 (under 30 minutes), gold 10000 (under 25 minutes, no wipe).'}
    srcs = doc.get('sources', [])
    for u in [EL, GS, ML, JHE, D4] + [JH + s + '-33' for s in ('arsenax-severus', 'major-rhadman', 'lieutenant-feraakh', 'suppressionbot-mk-ii', 'twitchy-groo', 'twilo-pim', 'field-intelligence-agent',
                                                              'dominion-ambusher', 'dominion-guardbot', 'dominion-scientist', 'dominion-shocktrooper', 'dominion-soldier', 'ici-assassin', 'ici-agent-corkus',
                                                              'intelligence-recovery-agent', 'rapid-response-commando', 'shatterforce-responsebot', 'shatterforce-vanguard', 'hycrest-watchman')]:
        if u not in srcs:
            srcs.append(u)
    doc['sources'] = srcs
    notes = [n for n in doc.get('notes', []) or [] if not n.startswith('Level 2')]
    notes.append('Level 2 (docs/research/2026-10-13-hycrest-insurrection.md): stages, branches, bosses, kits and the event definitions: tools/research/hycrest_insurrection.py')
    doc['notes'] = notes
    json.dump(in_order(canonicalise(doc), doc0), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    write_definitions(definitions())
    print('patched hycrest-insurrection.json: %d spawns, %d kits, %d bosses, %d stages; wrote %d events into public_event_dungeons.json'
          % (len(doc['spawns']), len(doc['trash']), len(doc['encounters']), len(STAGES), len(definitions())))


def write_definitions(events):
    """The adventure's events into the dungeons' definitions (other dungeons' entries stay)."""
    path = os.path.join(DATA, 'public_event_dungeons.json')
    d = json.load(open(path))
    byid = {e['id']: i for i, e in enumerate(d['events'])}
    for ev in events:
        if ev['id'] in byid:
            d['events'][byid[ev['id']]] = ev
        else:
            d['events'].append(ev)
    json.dump(canonicalise(d), open(path, 'w'), indent=2)


if __name__ == '__main__':
    main()
