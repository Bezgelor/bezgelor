"""The places, public events and spawns of the Bay of Betrayal as playable data (Level 2).

The client's tables give the events with their objectives (type, count, failure time, flags, texts), the creatures and their spells, 160 WorldLocation2 anchors
(of which fifteen are the QuestDirection waypoints of the way through the map, in order) and the spells of every mechanic. They do not give where each pack
stands, the size of a wave or the length of a hallway: those are ours and labelled guess; the walkthrough [QT] gives the order of the rooms and what happens in each.

The way through the map (derived, QuestDirection 2376-2381 read from the player's end to the target): the shore and the forest and the Stalker's Den (zones 4593,
4595, 4597) -> the Star-Comm Station hall and the canimid tunnel (4601) -> Sublevel Theta (4638-4640) -> the Elder Vault (4604, 4603) -> Security Hub Sigma
(4642, 4643). The event of each part is read from its objectives' directions (2380 the cave, 2381 the den's waves, 2377 the vault, 2378 the teleporter, 2379 the
breach at the end of Theta, 2376 the way to Calidor).

Written into instances/bay-of-betrayal.json (`adventure`, `spawns`) and public_event_dungeons.json.
"""
import json

from bay_common import *  # noqa: F401,F403
from bay_common import A, off, ring, lerp, ids, cname, centroid, DATA, DOC_PATH, QT, DD, JHE, JHZ, N, V, toward  # noqa: E402
import bay_bosses as BB  # noqa: E402

_doc = json.load(open(DOC_PATH))
OBJ = {(o['event_id'], o['objective_id']): o for o in _doc['objectives']}

# -- the places (anchors: derived; their roles are ours) --------------------------------------------------------------------------------------------

ARRIVE = A(49003)        # Levian Bay (4593), facing -95.6: where the group arrives (guess: an anchor beside the intro NPC's)
HERALD_AT = A(49005)     # the anchor beside it (facing 124.7, toward the arrival): Herald Anku'mar
MOB_AT = A(49004)        # the third anchor of the trio (facing 165): the attackers of the intro
EVOCATOR_AT = A(49583)   # QuestDirectionEntry 3826, the target of directions 2380: the Grand Evocator (objectives 4362, 4363, 4672)
CAVE_WL = 49582          # QuestDirectionEntry 3827 (r10): the "race to the cave" volume (objective 4362)
CAVE = A(49582)
DEN = A(48410)           # QuestDirectionEntry 3828 (r12), the target of direction 2381: the den where the waves of the Trial of Will come
OVERLOOK = A(48641)      # Seaspine Point (zone 4610, parent Star-Comm Station): an anchor on the way to the hall; Team Alpha's post
HALL_ENTRY_WL = 49584    # objective 4365 "Quickly Locate the Augmented Canimids" (r1)
HALL_ENTRY = A(49584)
HALL_WEST = A(49328)
TUNNEL_WL = 48411        # objective 4368, QuestDirectionEntry 3814: the canimid tunnel (r2)
TUNNEL = A(48411)
HALL_C = centroid([49324, 49325, 49326, 49327, 49328, 49329, 49330, 49331, 49332, 49333, 49334, 49335])
BALCONY = centroid([48608, 48609, 48610, 48611, 48612, 48613])   # six anchors 37.7 higher than the hall (y -1030): Team Beta's post ("run upstairs", [QT])
THETA_IN = A(48412)      # Spell4 76680's teleport target (the tunnel to Sublevel Theta)
THETA_A, THETA_B, THETA_C = A(49574), A(49575), A(48413)   # QuestDirectionEntry 3815-3817
BREACH_WL = 49575        # r10 at the end of Theta: the "Breach the Elder Vault" volume (objective 4435, direction 2379)
VAULT_IN = A(49576)      # QuestDirectionEntry 3818: where the Elder Vault begins
VAULT_MID = A(49577)     # 3819 (r8)
SENTINELS = [A(w) for w in (48652, 48653, 48654, 48655, 48656)]   # five anchors in the vault's hall: where the Security Sentinels come from (guess)
PACK_SPOTS = [A(w) for w in (48614, 48615, 48616, 48617, 48618)]   # six anchors at the panel: the Eldan Batteries of the gauntlet (guess)
PANEL = A(49580)         # QuestDirectionEntry 3825: the Teleporter Control Panel (direction 2378)
SENTINEL_AT = A(48619)   # QuestDirectionEntry 3824 (direction 2377's target)
TELEPORT_PAD = A(48420)  # QuestDirectionEntry 3820: the pad beside the panel
SIGMA_IN = A(48408)      # the top of Security Hub Sigma
SIGMA_RACE_WL = 49578    # QuestDirectionEntry 3821 (r6): "Race to the entrance to Security Hub Sigma" (objective 4367)
SIGMA_CONFRONT_WL = 49579   # QuestDirectionEntry 3822 (r6): "Confront Calidor" (objective 4652)
BOSS_AT = BB.ARENA_START
START_WALK = [ARRIVE]

PHASE_BASE = 0


def phase_of(eid, stage):
    return eid * 10 + stage


def along(points, t):
    """The point at fraction `t` along a polyline of positions (y interpolated)."""
    lens = [dist(points[i], points[i + 1]) for i in range(len(points) - 1)]
    total = sum(lens) or 1.0
    d = t * total
    for i, l in enumerate(lens):
        if d <= l or i == len(lens) - 1:
            f = 0.0 if l == 0 else min(d / l, 1.0)
            return lerp(points[i], points[i + 1], f)
        d -= l


def dist(a, b):
    return ((a[0] - b[0]) ** 2 + (a[2] - b[2]) ** 2) ** 0.5


HALL2 = [DEN, OVERLOOK, HALL_ENTRY]
THETA = [THETA_IN, THETA_A, THETA_B, THETA_C]
VAULT = [VAULT_IN, VAULT_MID]

# -- units ------------------------------------------------------------------------------------------------------------------------------------------


def U(stage, cid, n, at, r=0.0, role='trash', note=None, faction=None, entity_type=None, tag=None, yaw=0.0):
    return {'stage': stage, 'cid': cid, 'n': n, 'at': list(at), 'r': r, 'role': role, 'note': note, 'faction': faction, 'tag': tag, 'yaw': yaw}


def pack(stage, along_pts, t, members, label):
    """A pack of trash `members` ([(cid, n)]) standing at fraction `t` along a route."""
    c = along(along_pts, t)
    out = []
    k = 0
    for cid, n in members:
        for j in range(n):
            ang = 360.0 * (k) / max(sum(m[1] for m in members), 1) + 17 * t * 100
            p = ring(c, 3.0 + 0.6 * len(members), 1, ang)[0]
            out.append(U(stage, cid, 1, p, 0.0, 'trash', '%s (%s)' % (label, cname(cid))))
            k += 1
    return out


INTERACT = 'interactable'


def e672():
    """The intro: kill the attackers of Herald Anku'mar, talk to him, listen to his speech."""
    return {
        'chain': [[4564], [4357], [4563]],
        'units': [U(0, 69994, 3, MOB_AT, 5.0, 'enemy', 'The mob that attacks Herald Anku\'mar: kill it to start the event, then talk to him ([QT] "Kill the mob attacking Herald Anku\'mar to start up the event, and talk to him"; Exterminate 4564 "Protect Herald Anku\'mar")')],
        'credit': {4564: {'kill': [69994]}, 4357: {'interact': [68376]}},
        'counts': {4564: 3, 4357: 1, 4563: 1},
        'no_complete': [4563],
        'order_basis': ('The objectives in the order of the walkthrough ([QT]: "Kill the mob attacking Herald Anku\'mar to start up the event, and talk to him to begin after his little spiel"): the Exterminate "Protect Herald Anku\'mar" (4564, the only initial objective: flag 0x1) first, '
                        'then "Talk to Herald Anku\'mar" (4357), then the 30 s speech (4563, a TimedWin)'),
    }


def e674():
    """Trial of Will: the hallway to the Grand Evocator's cave, the Evocator, his 28 s speech, three waves of augmented Malverine in the den."""
    units = []
    # the first hallway: [QT] bombs, tethers, a sentry, "Opportunity" rods; the Stage 1 creatures of the table are the mobs
    units += [U(0, 67694, 1, off(CAVE, -6.0, -9.0), 0.0, 'miniboss', 'Hill Runner (Stage 1, Group Superior) at the cave mouth')]
    units += [U(0, 67697, 2, off(CAVE, 7.0, -8.0), 3.0, 'trash', 'Mottled Fur Beta (Stage 1)'), U(0, 67696, 1, off(CAVE, 10.0, -4.0), 0.0, 'trash', 'Mottled Fur Alpha (Stage 1)')]
    units += [U(0, 67698, 1, lerp(HERALD_AT, DEN, 0.5), 0.0, 'miniboss', 'Rockside Growler (Stage 1, Group Superior) between the shore and the den')]
    units += [U(0, 67691, 1, off(lerp(ARRIVE, CAVE, 0.5), 4.0, 6.0), 0.0, 'trash', 'Seaside Tunneler (Stage 1)'), U(0, 67692, 1, off(lerp(ARRIVE, CAVE, 0.5), -4.0, 7.0), 0.0, 'trash', 'Seaside Crusher (Stage 1)'),
              U(0, 67752, 1, off(DEN, -9.0, 8.0), 0.0, 'trash', 'Augmented Rockpaw (Stage 1) at the den\'s mouth')]
    # the things to use (Technopathy, [QT])
    units += [U(0, 67481, 1, off(ARRIVE, 5.0, 4.0), 0.0, INTERACT, 'Eldan Pylon: the group charges here before the run ([QT]: "keep your DPS fully charged using the battery rods the entire time")'),
              U(0, 67482, 1, off(ARRIVE, 6.5, -3.0), 0.0, INTERACT, 'Eldan Battery: the second charger of the hallway'),
              U(0, 67602, 1, off(CAVE, -2.0, -14.0), 0.0, INTERACT, 'Unstable Node: a bomb ([QT] "they look like a relic node; they will one-shot anybody; the most effective way to kill mobs")'),
              U(0, 67602, 1, off(CAVE, 14.0, -2.0), 0.0, INTERACT, 'Unstable Node: a bomb'),
              U(0, 67601, 1, off(lerp(ARRIVE, CAVE, 0.5), -9.0, -2.0), 0.0, INTERACT, 'Fauna Subjugator: the tether rod ([QT]: "the tether will aggro mobs once it is activated so you can run away")'),
              U(0, 67599, 1, off(lerp(HERALD_AT, DEN, 0.3), 5.0, 6.0), 0.0, INTERACT, 'Inactive Construct: the sentry ([QT]: "a folded-up robot that will activate and patrol, aggroing mobs")'),
              U(0, 67603, 1, off(DEN, 6.0, -12.0), 0.0, INTERACT, 'Vulnerability Analyzer: the "Opportunity" rod ([QT]: "a circle that provides an elongated Moment of Opportunity")')]
    units += [U(0, 67704, 1, EVOCATOR_AT, 0.0, 'npc', 'The Grand Evocator at the cave (QuestDirectionEntry 3826, direction 2380: objectives 4362, 4363, 4672)', yaw=62.6)]
    # the first wave stands in the chain's step 3; waves 2 and 3 come from the map script (waves, below)
    units += [U(3, cid, n, off(DEN, 0.0, 0.0), 8.0, 'enemy', 'Wave 1 of the Trial of Will') for cid, n in WAVES[0]]
    credit = {4363: {'interact': [67704]}, 4569: {'kill': WAVE_IDS}}
    counts = {4363: 1, 4672: 1, 4364: 3, 4569: sum(n for w in WAVES for _c, n in w)}
    return {'chain': [[4362], [4363], [4672], [4364, 4569]], 'units': units, 'credit': credit, 'counts': counts, 'no_complete': [4364],
            'locations': {4362: CAVE_WL}, 'waves': WAVES}


# the three waves of augmented Malverine ([QT] "an AoE heavy room"; the table: objective 4364 count 3): our sizes (guess)
WAVES = [
    [(68325, 1), (68326, 2), (68337, 3)],
    [(68325, 1), (68326, 3), (68337, 3), (67700, 2)],
    [(68325, 2), (68326, 3), (68337, 4), (67700, 2)],
]
WAVE_IDS = [68325, 68326, 68337, 67700]


def e675():
    """Trial of Cunning: the hallway to the Star-Comm hall (locate the canimids), the canimids and the battery, the tunnel."""
    units = []
    mixes = [[(67748, 2), (67749, 1)], [(67750, 2), (67751, 1)], [(67747, 2), (67748, 1)], [(67750, 1), (67749, 2), (67751, 1)], [(67747, 1), (67750, 2)]]
    for i, mix in enumerate(mixes):
        units += pack(0, HALL2, 0.12 + 0.17 * i, mix, 'Stage 2 pack %d of the second hallway' % (i + 1))
    units += [U(0, 67748, 2, off(HALL_ENTRY, -6.0, 8.0), 3.0, 'trash', 'Fogtalon Flayers at the hall\'s entry'),
              U(0, 67602, 1, off(along(HALL2, 0.4), 4.0, 3.0), 0.0, INTERACT, 'Unstable Node: a bomb for the hallway\'s packs ([QT] "make the most of all the bombs in the vicinity")'),
              U(0, 67602, 1, off(along(HALL2, 0.8), -4.0, 3.0), 0.0, INTERACT, 'Unstable Node'),
              U(0, 67481, 1, off(along(HALL2, 0.3), 0.0, -5.0), 0.0, INTERACT, 'Eldan Pylon'), U(0, 67482, 1, off(HALL_ENTRY, 4.0, -4.0), 0.0, INTERACT, 'Eldan Battery at the entry of the hall')]
    # step 1: the room of the canimids
    units += [U(1, 68206, 1, off(HALL_C, -10.0, 0.0), 0.0, 'boss', 'Varmintron (68206): QT "Second Room - Varmintron and Gopherzoid"'),
              U(1, 68207, 1, off(HALL_C, 10.0, 0.0), 0.0, 'boss', 'Gopherzoid (68207)'),
              U(1, 68600, 1, HALL_C, 0.0, INTERACT, 'The Overcharged Battery in the middle of the room ([QT] "there is a battery in the center of the room")')]
    # step 2: the tunnel the canimids dig
    units += [U(2, 67908, 1, TUNNEL, 0.0, 'npc', 'Tunnel to Sublevel Theta (Creature2 67908; its activation is Spell4 76680, a teleport to WorldLocation2 48412)')]
    return {'chain': [[4365], [4366], [4368]], 'units': units, 'credit': {}, 'counts': {4366: 1}, 'no_complete': [4366, 4368], 'locations': {}}


THUMPERS = [
    # (pair id, thumpers, the corridor's pulse points, label)
    ('t1', [A(49152), A(49155)], [lerp(A(49152), A(49107), 0.5)], 'the first set of thumpers ([QT]: "one person controls the first thumper, a second the second, a third re-controls the first before the first person\'s Charge dies")'),
    ('t2', [A(49154), A(49108)], [lerp(A(49154), A(49108), 0.5)], 'the second set of thumpers ([QT]: "we had a more difficult time on the second set")'),
]


def e676():
    """Trial of Endurance: Sublevel Theta (the thumpers), the Elder Vault (the security room, the gauntlet), the race to Sigma."""
    units = []
    for i, mix in enumerate([[(68471, 2), (68473, 1)], [(67755, 2), (67754, 1)], [(67756, 1), (68473, 1), (68471, 1)], [(68471, 2), (67754, 2)]]):
        units += pack(0, THETA, 0.18 + 0.22 * i, mix, 'Stage 3 pack %d of the third hallway' % (i + 1))
    for key, thumpers, _pts, label in THUMPERS:
        for j, p in enumerate(thumpers):
            units.append(U(0, 68565, 1, p, 0.0, INTERACT, 'Malfunctioning Thumper %s%d: %s' % (key, j + 1, label), tag=key))
    units += [U(0, 67481, 1, off(THETA_IN, 5.0, 2.0), 0.0, INTERACT, 'Eldan Pylon at the start of Sublevel Theta'), U(0, 67482, 1, off(THETA_IN, 5.0, -3.0), 0.0, INTERACT, 'Eldan Battery at the start of Sublevel Theta'),
              U(0, 67481, 1, off(THETA_A, 12.0, -3.0), 0.0, INTERACT, 'Eldan Pylon between the thumper sets'), U(0, 67602, 1, off(THETA_A, 22.0, 5.0), 0.0, INTERACT, 'Unstable Node'),
              U(0, 67599, 1, off(THETA_A, 30.0, 2.0), 0.0, INTERACT, 'Inactive Construct'),
              U(0, 67905, 1, THETA_C, 0.0, 'npc', 'Teleport Pad - Elder Vault - Entrance (Creature2 67905) at the end of Theta (QuestDirectionEntry 3817, direction 2379)')]
    # step 1: the Elder Vault. The security room: three control panels (68625 / 68626 / 68628), the receptacle of the grapple beam, the pillars, the force field
    pa, pb, pc = lerp(VAULT_IN, VAULT_MID, 0.30), lerp(VAULT_IN, VAULT_MID, 0.62), lerp(VAULT_IN, VAULT_MID, 0.92)
    units += [U(1, 68625, 1, pa, 0.0, INTERACT, 'Security Control Panel Alpha (Creature2 68625; its activation is Spell4 77819 "Disable Security", range 3)'),
              U(1, 68626, 1, pb, 0.0, INTERACT, 'Security Control Panel Beta (68626)'), U(1, 68628, 1, pc, 0.0, INTERACT, 'Security Control Panel Gamma (68628)'),
              U(1, 68606, 1, off(VAULT_IN, 3.0, 6.0), 0.0, INTERACT, 'Grapple Beam Receptacle (68606; its activation is Spell4 77804 "Grapple": a forced move to the first panel; [QT] "tether balls at the top of the room")'),
              U(1, 68615, 1, lerp(VAULT_IN, pa, 0.5), 0.0, INTERACT, 'Security Plate (68615, "v2 - Interactable"): the pillar that holds the first red floor ([QT] "have someone control the middle pillar")'),
              U(1, 68615, 1, lerp(pa, pb, 0.5), 0.0, INTERACT, 'Security Plate: the pillar of the second red floor'), U(1, 68615, 1, lerp(pb, pc, 0.5), 0.0, INTERACT, 'Security Plate: the pillar of the third red floor'),
              U(1, 68647, 1, off(VAULT_MID, 0.0, 10.0), 0.0, 'npc', 'Force Field (68647, "Hazard Room"): closes the room until the three panels are disabled'),
              U(1, 67481, 1, off(VAULT_IN, -4.0, 3.0), 0.0, INTERACT, 'Eldan Pylon at the vault\'s entrance'), U(1, 67482, 1, off(VAULT_IN, 4.0, 2.0), 0.0, INTERACT, 'Eldan Battery at the vault\'s entrance'),
              U(1, 67906, 1, TELEPORT_PAD, 0.0, 'npc', 'Teleport Pad - Elder Vault - Exit (67906) beside the control panel (QuestDirectionEntry 3820)'),
              U(1, 67937, 1, PANEL, 0.0, INTERACT, 'Teleporter Control Panel (67937; QuestDirectionEntry 3825): charged with Battery Packs while the Charging Station runs (it stands with the vault, not with the Charging Station: it is used again to leave), then activated (Spell4 77386)')]
    return {'chain': [[4435], [4369], [4367]], 'units': units, 'credit': {}, 'counts': {4369: 1}, 'no_complete': [4369], 'locations': {4435: BREACH_WL, 4367: SIGMA_RACE_WL},
            'panels': {'A': pa, 'B': pb, 'C': pc}}


def e695():
    """Charging Station: the Grand Evocator speaks, Security Sentinels come and drop Battery Packs, the packs charge the teleporter's panel."""
    units = [U(0, 67704, 1, off(PANEL, -6.0, 4.0), 0.0, 'npc', 'The Grand Evocator in the vault ("Listen to the Grand Evocator", objective 4695, 18 s)', yaw=0.0),
             ]
    for i, p in enumerate(PACK_SPOTS):
        units.append(U(1, 67482, 1, p, 0.0, INTERACT, 'Eldan Battery of the gauntlet room (anchor %d): drained by Technopathy to destroy the panel\'s shield ([QT])' % (48614 + i)))
    return {'chain': [[4695], [4433, 4440]], 'units': units, 'credit': {4433: {'kill': [67932]}}, 'counts': {4433: 1, 4440: 100, 4695: 1}, 'no_complete': [4440], 'locations': {}}


def e_sigma():
    """Security Hub Sigma: Calidor, the door, the batteries (the map script spawns them when the group arrives)."""
    units = [U(0, 67701, 1, BOSS_AT, 0.0, 'boss', 'Calidor Antevian at the end of the way (QuestDirectionEntry 3823, WorldLocation2 48409, facing 180)', yaw=180.0)]
    for i, p in enumerate(BB.BATTERY_SPOTS):
        units.append(U(0, BB.BATTERY, 1, p, 0.0, INTERACT, 'Overcharged Battery %d of the room ([QT] "four batteries around the outside of the room")' % (i + 1)))
    return units


EVENT_BUILDERS = {672: e672, 674: e674, 675: e675, 676: e676, 695: e695}


# -- spawns from units --------------------------------------------------------------------------------------------------------------------------

def spawn_records(eid, builder_out):
    out = []
    for ui, u in enumerate(builder_out['units']):
        pts = ring(u['at'], u['r'], u['n'], 23 * ui) if u['n'] > 1 and u['r'] else [list(u['at'])] * u['n']
        for k, p in enumerate(pts):
            cid = u['cid']
            s = {'id': 'bay-%d-%d-%d' % (eid, ui, k), 'creature_id': ids(cid), 'name': cname(cid), 'position': p, 'yaw': u.get('yaw', 0.0), 'provenance': 'guess',
                 'basis': '%s; event %d, step %d of the chain. Creature2 %d (derived). The place is %s (guess)' % (
                     u['note'], eid, u['stage'], cid, 'an anchor of the client\'s (derived), the offset ours' if u['at'] in ANCH.values() else 'placed along the route between derived anchors'),
                 'role': u['role'], 'phase': phase_of(eid, u['stage']), 'event': eid, 'variant': 0}
            if u.get('tag'):
                s['group'] = u['tag']
            out.append(s)
    return out


def sigma_spawns():
    out = []
    for ui, u in enumerate(e_sigma()):
        cid = u['cid']
        out.append({'id': 'bay-sigma-%d' % ui, 'creature_id': ids(cid), 'name': cname(cid), 'position': u['at'], 'yaw': u.get('yaw', 0.0), 'provenance': 'guess',
                    'basis': '%s. Creature2 %d (derived); the batteries stand at the corners of a 40 m by 28 m box round the arena\'s centre (guess)' % (u['note'], cid), 'role': u['role'], 'phase': phase_of(677, 0), 'event': 677, 'variant': 0})
    return out


def static_spawns():
    from_faction = lambda cid: (row('Creature2', cid) or {}).get('factionId')
    out = [
        {'id': 'bay-herald', 'creature_id': ids(68376), 'name': cname(68376), 'position': HERALD_AT, 'yaw': 124.7, 'provenance': 'guess', 'role': 'npc', 'phase': 0, 'faction1': from_faction(68376), 'faction2': from_faction(68376),
         'basis': 'Herald Anku\'mar (Creature2 68376, "Intro - Levian Bay Adventure"): the anchor beside the arrival (WorldLocation2 49005, facing toward 49003; derived), the role ours; [QT] "Kill the mob attacking Herald Anku\'mar ... and talk to him"'},
        {'id': 'bay-exit-start', 'creature_id': ids(36869), 'name': cname(36869), 'position': off(ARRIVE, -4.0, 5.0), 'yaw': 0.0, 'provenance': 'guess', 'role': 'portal', 'phase': 0, 'entity_type': 14, 'display_info': 22237,
         'basis': 'Creature2 36869 "Exit Simulation - Adventure - Exits Instance" (derived: the exit every adventure shares), beside the arrival (guess)'},
    ]
    return out


# -- event definitions ------------------------------------------------------------------------------------------------------------------------

BASIS = ('Objectives, counts, failure times, flags and texts: PublicEventObjective rows (derived). Creatures and places: ours where the tables give none (guess); the way the '
         'map script drives the events is designed: see the adventure block of bay-of-betrayal.json and docs/research/2026-10-13-bay-of-betrayal.md. ')
MEDALS = (5243, 5244, 5245)


def event_definitions():
    out = []
    out.append({
        'id': 673, 'name': 'Levian Bay Adventure (Bay of Betrayal)', 'start': {'kind': 'script'}, 'scope': 'instance', 'cooldown_ms': 0, 'idle_reset_ms': 3_600_000,
        'medal': 'points', 'thresholds': [1000, 2000, 3000], 'bonus': list(MEDALS), 'hold_unless_failed': list(MEDALS), 'may_fail': list(MEDALS) + [4360, 4361, 4629],
        'abilities': {'4358': {'spell4_id': 76094, 'creatures': []}},
        'points': {str(m): 1000 for m in MEDALS}, 'counts': {'4358': 1, '4713': 1, '4714': 1, '4715': 1, '4359': 1, '4360': 5, '4361': 5, '4629': 1, '4638': 1, '4689': 1, '5188': 1},
        'locations': {'4652': SIGMA_CONFRONT_WL}, 'no_complete': [4358, 4713, 4714, 4715], 'provenance': 'guess',
        'basis': BASIS + ('The adventure\'s own event: "Survive the Trials" (4358) with the three trials (4713 / 4714 / 4715), the race against the rival teams (4629 "Quickly Engage Your Competition", 45 s; 4360 and 4361 "Kill Your Competition"; 4638 "Stop your Competitors", 240 s), '
                           'Calidor (4652 confront, 4689 the 38 s meeting, 4359 the kill), the rookie challenge (5188, not built) and three unnamed initial Script objectives 5243-5245 (derived: flags 0x2000205, no text) taken for the bronze, silver and gold medal (guess, as the other adventures\' carriers): '
                           'bronze holds for completion, silver unless the group wiped or no rival team could be killed, gold unless the group wiped or a rival team moved on unengaged; each worth 1000 points against the thresholds 1000 / 2000 / 3000 (designed).'
                           ' Technopathy (Spell4 76094) stands on the tracker beside 4358 for the whole run (`abilities`; it credits nothing itself). A team that is not engaged in its 45 s (4629) or not killed (4360, 4361) is missed and does not lose the run (`may_fail`): the client offers the teleporter only once none of 4360, 4361 and 4638 is active, so they end without a kill too (derived, prerequisite 36881)')})
    ev = {672: ('The Truth Will Set You Free (Bay of Betrayal)', 'The Truth Will Set You Free', e672()), 674: ('Trial of Will (Bay of Betrayal)', 'Trial of Will', e674()), 675: ('Trial of Cunning (Bay of Betrayal)', 'Trial of Cunning', e675()),
          676: ('Trial of Endurance (Bay of Betrayal)', 'Trial of Endurance', e676()), 695: ('Charging Station (Bay of Betrayal)', 'Charging Station', e695())}
    for eid, (name, _short, d) in ev.items():
        e = {'id': eid, 'name': name, 'start': {'kind': 'script'}, 'scope': 'instance', 'cooldown_ms': 0, 'idle_reset_ms': 3_600_000, 'provenance': 'guess',
             'basis': BASIS + d.get('order_basis', 'The chain: the objectives in the order of the walkthrough [QT] (guess).') + ' Events: ' + QT}
        if d['credit']:
            e['credit'] = {str(k): v for k, v in sorted(d['credit'].items())}
        if d['counts']:
            e['counts'] = {str(k): v for k, v in sorted(d['counts'].items())}
        if d.get('no_complete'):
            e['no_complete'] = d['no_complete']
        if d.get('locations'):
            e['locations'] = {str(k): v for k, v in d['locations'].items()}
        out.append(e)
    return out


def write_definitions():
    import os
    from bay_common import canonicalise
    path = os.path.join(DATA, 'public_event_dungeons.json')
    doc = json.load(open(path))
    new = event_definitions()
    new_ids = {e['id'] for e in new}
    keep = [e for e in doc['events'] if e['id'] not in new_ids]
    doc['events'] = sorted(keep + new, key=lambda e: e['id'])
    json.dump(canonicalise(doc), open(path, 'w'), indent=2)
    return len(new)


def chain_events():
    """The `adventure.events` block: chains, phases and units' phases per event."""
    out = {}
    names = {672: 'The Truth Will Set You Free', 674: 'Trial of Will', 675: 'Trial of Cunning', 676: 'Trial of Endurance', 695: 'Charging Station'}
    for eid, builder in EVENT_BUILDERS.items():
        d = builder()
        stages = sorted({u['stage'] for u in d['units']})
        out[str(eid)] = {'name': names[eid], 'variants': [{'label': 'the walkthrough\'s order', 'chain': d['chain'], 'phases': {str(s): phase_of(eid, s) for s in stages}}], 'deadline_ms': {},
                         'provenance': 'guess', 'basis': 'Chain: the objectives in the order of the walkthrough [QT] (guess); units and credit: tools/research/bay_events.py'}
    return out
