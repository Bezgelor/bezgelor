"""The places and public events of War of the Wilds as playable data (Level 2): the map, the intro "The Short Straw" (events 170 / 171), the strategy
objectives (175 / 176), Assist Your Ally (165) and the adventure's own event (158).

The client's tables give the events with their objectives (type, count, failure time, flags, anchors, texts), the creatures and their spells, and a
handful of anchors (the Skeech and Moodie bases, the three shrines, the intro's places). The control points' places are the archived Jabbithole pages'. Nothing gives the
lanes, how big an army is or how it fights: those are ours and labelled guess; the client's own HUD addon (UI/AdventureNorthernWilds) and the guides give the shape.

Written into instances/war-of-the-wilds.json (`adventure`, `spawns`) and public_event_dungeons.json.
"""
import json
import re

from wotw_common import *  # noqa: F401,F403
from wotw_common import A, off, ring, ids, nv, N, V, vet_of, DATA, DOC_PATH, AW, TTH, OC, UI, dist, lerp  # noqa: E402

_doc = json.load(open(DOC_PATH))
OBJ = {(o['event_id'], o['objective_id']): o for o in _doc['objectives']}

# -- the map -----------------------------------------------------------------------------------------------------------------------------------

START = A(38048)                 # the middle of the line WorldLocation2 38046-38050 (zone "Coldburrow Cavern", one facing, as a party of five arrives; no table names them)
SKEECH_BASE = A(48741)           # QuestDirectionEntry 3694 (zone "Coldburrow Cavern", r8): the Skeech base
MOODIE_BASE = A(19299)           # PublicEvent 158's own anchor, objective 408 / 1659 (r10, zone "Samu-Samu Run"): the Giant Moodie Totem
VILLAGE_GATE = A(45903)          # the cavern's exit to Coldburrow Village
# (the client's direction arrows of the intro's first steps: QuestDirection 701 (508 / 542) points at 20262, 702 (509, 510 / 543, 544) at 20275 for a player in the cavern)
INTRO = dict(cave_npc=A(20262), node=A(20275), observe=A(20285), control_point=A(20336), warrior=A(20341), commander=A(20344))
SHRINE_WL = {'corrupter': 37997, 'hoarfrost': 37995, 'glaciax': 37996}   # the three Ancient Shrines: Icefury Canyon (north), the middle, Glaciax's Rise (south)

# The 13 control points. The first is the intro's retake point; the other twelve are places of the retail server's own totems: the archived Jabbithole pages of the Energy
# Node (25429), the Moodie Totem (26292) and the Skeech Totem (26291) give the same places, in whole metres cut toward zero (the middle of that metre is used here). Of the
# places on those pages exactly 13 have veteran units round them, the 13 totems of the guides ([AW]: veteran has fewer totems than normal); the thirteenth, (4565, -5629), is
# the one nearest the village and gives way to the intro's, which only the two held totems' pages show. The heights are the floor of the adventure's own map there (derived;
# the eighth stands on a prop's floor). The order is ours: toward the lair, without a leg back across the map (the two by the spider's shrine before the one by the giant's,
# as the guides' route has them), which makes the ninth the crossroads in the middle ("flag 9", [OC]). The armies march by it: 2271 m for one that visits every point.
TOTEMS = [
    (A(20336), 'WorldLocation2 20336, the intro\'s retake point (derived anchor)'),
    ([4510.5, -737.81, -5727.5], 'one side of the village road'),
    ([4549.5, -741.97, -5484.5], 'the other side of the village road'),
    ([4472.5, -742.75, -5555.5], 'between the village and the giant\'s shrine'),
    ([4455.5, -716.5, -5284.5], 'near the spider\'s shrine'),
    ([4398.5, -720.31, -5294.5], 'near the spider\'s shrine'),
    ([4312.5, -750.84, -5692.5], 'by the giant\'s shrine'),
    ([4168.5, -723.59, -5695.5], 'near the crystal guardian\'s shrine, on the floor of a ruin'),
    ([4242.5, -746.06, -5561.5], 'the crossroads in the middle'),
    ([4133.5, -745.72, -5566.5], 'past the crossroads'),
    ([4199.5, -703.41, -5304.5], 'on the way to the lair'),
    ([4152.5, -736.97, -5447.5], 'on the way to the lair'),
    ([3997.5, -726.16, -5481.5], 'the last before the lair'),
]
# the way from the Skeech base to the Moodie lair: the control points in their order
ROUTE = [SKEECH_BASE, VILLAGE_GATE] + [p for p, _ in TOTEMS] + [MOODIE_BASE]
GUARD_OFFSETS = [(5.0, 3.0), (-4.0, 4.5), (3.0, -5.0)]


# -- the intro: "The Short Straw" -----------------------------------------------------------------------------------------------------------------

SIDES = {
    'exile': dict(intro=170, strategy=175, professor=26867, commander=26868, warrior=26961, warrior_faction=170, champions='dominion', champion_faction=170, player_faction=167,
                  objectives=dict(meet=508, rootbrutes=509, build=510, observe=511, moodies=512, follow=513, retake=514, warrior=515, commander=516, briefing=2473),
                  strategy_obj=dict(nodes5=566, champions4=567, moodies20=568, shrine=569, survive=570, targeted=571, nodes3=2219), name='Commander Breza'),
    'dominion': dict(intro=171, strategy=176, professor=27056, commander=27057, warrior=27102, warrior_faction=171, champions='exile', champion_faction=171, player_faction=166,
                     objectives=dict(meet=542, rootbrutes=543, build=544, observe=545, moodies=546, follow=547, retake=549, warrior=550, commander=551, briefing=2474),
                     strategy_obj=dict(nodes5=572, champions4=573, moodies20=574, shrine=575, survive=576, targeted=577, nodes3=2220), name='Colonel Rakaar'),
}
PHASE_BASE = 17000
# The slope by the first Energy Node: the floor of the adventure's own map under two of the three Rootbrutes round it, by (x, z). The third stands at the node's height.
FLOORS = {(5080.72, -5700.34): -712.01, (5074.47, -5708.64): -712.33}
FOLLOW_RADIUS = 12.0              # metres round WorldLocation2 20285 (r4) that count as outside the cave with the professor (ours, guess)


def phase_of(eid, stage):
    return PHASE_BASE + eid * 10 + stage


def U(stage, cid, n, at, r=0.0, role='npc', note=None, faction=None, entity_type=None):
    return {'stage': stage, 'cid': cid, 'n': n, 'at': list(at), 'r': r, 'role': role, 'note': note, 'faction': faction}


def intro(side):
    """The intro of a side: a chain of ten steps, the units of each step and what credits each. The order is the texts': the group follows the professor outside
    the cave (513) before it observes the Skeech there (511) and clears the control point beyond (512); by their ids the way would lead out, on, and back again."""
    sp = SIDES[side]
    ob = sp['objectives']
    eid = sp['intro']
    order = [ob[k] for k in ('meet', 'rootbrutes', 'build', 'follow', 'observe', 'moodies', 'retake', 'warrior', 'commander', 'briefing')]
    node, totem = (26916, 26889)
    units = [
        U(0, sp['professor'], 1, INTRO['cave_npc'], note='Meet %s in the Skeech cave (%d)' % (cname(sp['professor']), ob['meet'])),
        U(1, 25961, 3, INTRO['node'], 6.0, 'enemy', 'Kill Rootbrutes guarding the mysterious energy source (%d, Exterminate, count designed 3)' % ob['rootbrutes'], faction=892),
        U(2, node, 1, INTRO['node'], note='Build a Skeech Totem on the mysterious energy source (%d, ActivateTargetGroup TG2983): the Energy Node, Control Point - NWADV - Intro' % ob['build'], faction=884),
        U(3, sp['professor'], 1, INTRO['observe'], note='Follow the professor outside the cave (%d) and observe the Skeech (%d, TalkTo at WL20285)' % (ob['follow'], ob['observe'])),
        U(5, 26046, 2, INTRO['control_point'], 6.0, 'enemy', 'Kill Moodies guarding the nearby control point (%d, KillTargetGroup TG2991, count 2)' % ob['moodies'], faction=891),
        U(6, totem, 1, INTRO['control_point'], note='Retake the captured Control Point (%d, ActivateTargetGroup TG2983: the Moodie Totem, Captured Control Point - NWADV - Intro)' % ob['retake'], faction=219),
        U(7, sp['warrior'], 1, INTRO['warrior'], note='Kill the %s Warrior (%d, Script at WL20341)' % ('Dominion' if side == 'exile' else 'Exile', ob['warrior']), role='enemy', faction=sp['warrior_faction']),
        U(8, sp['commander'], 1, INTRO['commander'], note='Meet with %s near the cave entrance (%d, TalkTo at WL20344)' % (cname(sp['commander']), ob['commander'])),
    ]
    chain = [[o] for o in order]
    credit = {
        ob['meet']: {'interact': [sp['professor']]},
        ob['build']: {'activate': [node]},
        ob['observe']: {'interact': [sp['professor']]},
        ob['retake']: {'activate': [totem]},
        ob['warrior']: {'kill': [sp['warrior']]},
        ob['commander']: {'interact': [sp['commander']]},
        ob['rootbrutes']: {'kill': [25961, 52511]},
    }
    counts = {ob['meet']: 1, ob['rootbrutes']: 3, ob['observe']: 1}
    return {'chain': chain, 'units': units, 'credit': credit, 'counts': counts, 'order': order}


def intro_spawns(side):
    d = intro(side)
    out = []
    eid = SIDES[side]['intro']
    for ui, u in enumerate(d['units']):
        pts = ring(u['at'], u['r'], u['n'], 23 * ui) if u['n'] > 1 and u['r'] else [list(u['at'])] * u['n']
        for k, p in enumerate(pts):
            p = [p[0], FLOORS.get((p[0], p[2]), p[1]), p[2]]
            cid = u['cid']
            s = {'id': 'wotw-%d-%d-%d' % (eid, ui, k), 'creature_id': ids(cid), 'name': cname(cid), 'position': p, 'yaw': 0, 'provenance': 'guess',
                 'basis': '%s; event %d, step %d of the chain. Creature2 %d (derived). The place is %s (guess)' % (
                     u['note'], eid, u['stage'], cid, 'a derived anchor' if u['at'] in (INTRO['observe'], INTRO['control_point'], INTRO['warrior'], INTRO['commander'], INTRO['cave_npc'], INTRO['node']) else 'ours'),
                 'role': u['role'], 'phase': phase_of(eid, u['stage']), 'event': eid, 'variant': 1}
            if u['faction']:
                s['faction1'] = u['faction']
                s['faction2'] = u['faction']
            out.append(s)
    return out


# -- event definitions ---------------------------------------------------------------------------------------------------------------------------------

BASIS = ('Objectives, counts, failure times, flags and texts: PublicEventObjective rows (derived). Creatures and places: ours where the tables give none (guess); the way the '
         'map script drives the events is designed: see the adventure block of war-of-the-wilds.json and docs/research/2026-10-13-war-of-the-wilds.md. ')


def event_definitions():
    out = []
    medals = (5228, 5229, 5230)
    out.append({
        'id': 158, 'name': 'War of the Wilds (adventure)', 'start': {'kind': 'script'}, 'scope': 'instance', 'cooldown_ms': 0, 'idle_reset_ms': 3_600_000,
        'medal': 'points', 'thresholds': [1000, 2000, 3000], 'bonus': list(medals), 'hold_unless_failed': list(medals), 'may_fail': list(medals),
        'points': {str(m): 1000 for m in medals}, 'counts': {'462': 1}, 'provenance': 'guess',
        'basis': ('The adventure\'s own event: the three resource bars (408 "Destroy the Giant Moodie Totem", 1658 "Skeech Totem Health", 1659 "Moodie Totem Health", ResourcePool of 100; derived) driven '
                  'by the map script, the optional "Request Assistance" (462), the rookie challenge (5185, not built) and three unnamed initial objectives 5228-5230 (derived: flags 0x2000205, no text, no target) '
                  'taken for the bronze, silver and gold medal (guess, as the Malgrave Trail\'s 5222-5224): bronze holds for completion, silver unless the conditions below are missed, gold unless the second '
                  'optional is missed; each is worth 1000 points against the thresholds 1000 / 2000 / 3000 (designed). The reference: bronze completion, silver 5 more champion kills than team deaths, all 13 totems '
                  'and one optional objective, gold two ([OC]; [AW] words the bronze differently)')})
    out.append({'id': 165, 'name': 'Assist Your Ally! (War of the Wilds)', 'start': {'kind': 'script'}, 'scope': 'instance', 'cooldown_ms': 0, 'idle_reset_ms': 3_600_000, 'provenance': 'guess',
                'counts': {'443': 1}, 'basis': BASIS + '"An Ally has requested your assistance" (derived: objective 443, a Script objective of count 1 with a 25 s limit): started when a player requests assistance (Spell4 31967), advanced when one answers (Spell4 31962).'})
    for side, sp in SIDES.items():
        d = intro(side)
        e = {'id': sp['intro'], 'name': 'The Short Straw (War of the Wilds, %s)' % side, 'start': {'kind': 'script'}, 'scope': 'instance', 'cooldown_ms': 0, 'idle_reset_ms': 3_600_000, 'provenance': 'guess',
             'basis': BASIS + 'Order: the texts\' (guess): meet the professor, kill the rootbrutes, build the first totem, follow the professor outside, observe the Skeech there, kill the Moodies, retake the control point, kill the warrior, meet the commander, the 41 s briefing. The first three steps have no WorldLocation2, only a direction arrow (QuestDirection 701 / 702, derived): `locations` marks the arrow\'s places too. The circle of the step outside is 12 m, not 4 (guess). ' + UI,
             'credit': {str(k): v for k, v in sorted(d['credit'].items())}, 'counts': {str(k): v for k, v in sorted(d['counts'].items())}, 'enter': [sp['objectives']['follow']], 'radii': {str(sp['objectives']['follow']): FOLLOW_RADIUS},
             'locations': {str(sp['objectives']['meet']): 20262, str(sp['objectives']['rootbrutes']): 20275, str(sp['objectives']['build']): 20275}}
        out.append(e)
        so = sp['strategy_obj']
        out.append({'id': sp['strategy'], 'name': '(Optional) Execute %s\'s Strategy (War of the Wilds)' % sp['name'], 'start': {'kind': 'script'}, 'scope': 'instance', 'cooldown_ms': 0, 'idle_reset_ms': 3_600_000,
                    'provenance': 'guess', 'sequence': [], 'counts': {str(so['survive']): 1, str(so['champions4']): 4, str(so['targeted']): 1},
                    'basis': BASIS + 'The seven strategy objectives (derived: %s; every one has the completes-the-event flag 0x10 and a failure time) are started one at a time by the map script (the '
                             'order is designed: [AW], [OC]); the Script objectives (kill champions, the targeted champion) are advanced by the map script, the others are credited by the engine (the Energy Node '
                             'and shrine activations, Moodie kills).' % ', '.join(str(v) for v in so.values())})
    return out


def write_definitions():
    path = os.path.join(DATA, 'public_event_dungeons.json')
    doc = json.load(open(path))
    new = event_definitions()
    new_ids = {e['id'] for e in new}
    keep = [e for e in doc['events'] if e['id'] not in new_ids]
    doc['events'] = sorted(keep + new, key=lambda e: e['id'])
    json.dump(canonicalise(doc), open(path, 'w'), indent=2)
    return len(new)
