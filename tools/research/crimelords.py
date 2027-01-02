#!/usr/bin/env python3
"""Crimelords of Whitevale, Level 1 and Level 2 (docs/research/2026-10-13-crimelords-of-whitevale.md).

Patches apps/bezgelor_data/priv/data/instances/crimelords-of-whitevale.json (the research pass is docs/dungeons/crimelords-of-whitevale.md)
and writes the adventure's public event definitions (public_event_dungeons.json: events 146 and the 42 sub-events). Every value carries a
label: derived (client tables), reference (an archived public source, the URL in the basis) or guess.

    python3 tools/research/crimelords.py

Needs the research cache (tools/research/q.py; RESEARCH_CACHE=...) for the paired veteran creature rows, spell metadata and factions.
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from crimelords_common import *  # noqa: F401,F403,E402
from crimelords_common import (DOC_PATH, DATA, canonicalise, N, V, nv, A, off, ring, ids, vet_of, faction_of, cname, ab, ph, hazard, tuning, WOA, JH, JHP)  # noqa: E402
import crimelords_events as CE  # noqa: E402
import crimelords_bosses as CB  # noqa: E402
import crimelords_hideouts as CH  # noqa: E402
from crimelords_kits import kit  # noqa: E402

PHASE_MULT = 1000


def phase_of(eid, variant, stage):
    """The spawn phase of one stage of one variant of an event (the event script brings it in when the stage's objectives activate)."""
    return eid * PHASE_MULT + (variant + 1) * 100 + stage


# -- the bosses ---------------------------------------------------------------------------------------------------------------

def encounters():
    out = CB.all_bosses()
    out += CB.krogg_set('', [(40047, 52180), (40051, 52181), (40052, 52182), (40054, 52184)], [1376, 1377, 1378, 1379], '35', "Galixio's List")
    out += CB.krogg_set('_290', [(45227, 52198), (45230, 52201), (45229, 52200), (45228, 52199)], [None, None, None, None], '197', 'The Meatlocker')
    return out


# -- the gang trash --------------------------------------------------------------------------------------------------------------

def trash():
    k = []
    add = k.append
    # Darkspur
    add(kit('darkspur-goon', 'Darkspur Goon', ids(23808), 'darkspur-goon-35', 'darkspur-goon-35-veteran'))
    add(kit('darkspur-gunman', 'Darkspur Gunman', ids(23805), 'darkspur-gunman-35', 'darkspur-gunman-35-veteran'))
    add(kit('darkspur-enforcer', 'Darkspur Enforcer', ids(23807), 'darkspur-enforcer-35', 'darkspur-enforcer-35-veteran'))
    add(kit('darkspur-capo', 'Darkspur Capo', ids(23806), 'darkspur-capo-197', 'darkspur-capo-197-veteran'))
    add(kit('darkspur-triggerman', 'Darkspur Triggerman', ids(23804), 'darkspur-triggerman-197', None))
    for cid, nm in ((40440, 'Darkspur Felon'), (40441, 'Darkspur Gunman (clubhouse)'), (40442, 'Darkspur Button Man'), (40443, 'Darkspur Lackey')):
        add(kit('darkspur-%d' % cid, nm, ids(cid), 'darkspur-gunman-35', 'darkspur-gunman-35-veteran',
                note='Creature2 %d "PE369 - %s - ... FlakShot / ShellStorm": the Darkspur attackers of the clubhouse; the kit is the Darkspur Gunman\'s (the archived page of the PE369 row does not exist: guess)' % (cid, nm)))
    # Redmoon
    for cid, nm, s in ((23842, 'Redmoon Deckhand', 'redmoon-deckhand-35'), (23838, 'Redmoon Buccaneer', 'redmoon-buccaneer-35'), (23839, 'Redmoon Pirate', 'redmoon-pirate-35'),
                       (23840, 'Redmoon Privateer', 'redmoon-privateer-35'), (23841, 'Redmoon Scallywag', 'redmoon-scallywag-35'), (25379, 'Redmoon Thug', 'redmoon-thug-35'),
                       (24774, 'Redmoon Torcher', 'redmoon-torcher-35')):
        add(kit('redmoon-%d' % cid, nm, ids(cid), s, s + '-veteran'))
    for cid, nm, s in ((38451, 'Redmoon Bruiser', 'redmoon-bruiser-35'), (38453, 'Redmoon Slasher', 'redmoon-slasher-35'), (38454, 'Redmoon Pounder', 'redmoon-pounder-35'),
                       (38452, 'Redmoon Bullseye', 'redmoon-bullseye-35')):
        add(kit('redmoon-%d' % cid, nm + ' (sabotage)', ids(cid), s, s + '-veteran'))
    add(kit('redmoon-39887', 'Redmoon Bruiser (Liquid Leverage)', ids(39887), 'redmoon-bruiser-35', 'redmoon-bruiser-35-veteran'))
    add(kit('redmoon-negotiator', 'Redmoon Negotiator', ids(38415), 'redmoon-negotiator-35', 'redmoon-negotiator-35-veteran'))
    # Protostar and the bots
    add(kit('protostar-hammerbot', 'Protostar Hammerbot', ids(23818), 'protostar-hammerbot-35', 'protostar-hammerbot-35-veteran'))
    add(kit('protostar-battlebot', 'Protostar Battlebot', ids(23816), 'protostar-battlebot-35', 'protostar-battlebot-35-veteran'))
    add(kit('protostar-drillbot', 'Protostar Drillbot', ids(23812), 'protostar-drillbot-35', None))
    add(kit('grinder-smashbot', 'Grinder Smashbot', ids(23845), 'grinder-smashbot-35', 'grinder-smashbot-35-veteran'))
    # the minor gangs
    add(kit('thrasher-thug', 'Thrasher Thug', ids(23847), 'thrasher-thug-35', 'thrasher-thug-35-veteran'))
    add(kit('thrasher-thug-loyalty', 'Thrasher Thug (Ravok loyalty)', ids(39242), 'thrasher-thug-35', 'thrasher-thug-35-veteran'))
    add(kit('ravok-goon', 'Ravok Goon', ids(23849), 'ravok-goon-35', 'ravok-goon-35-veteran'))
    add(kit('roller-ruffian', 'Roller Ruffian', ids(23848), 'roller-ruffian-35', 'roller-ruffian-35-veteran'))
    for cid in (39358, 39359):
        add(kit('thrasher-blademaster-%d' % cid, 'Thrasher Blademaster', ids(cid), 'pa-thrasher-35', 'pa-thrasher-35-veteran', drop=('Pounce',),
                note='Creature2 %d (Group Grunt): no archived page; the kit is Pa Thrasher\'s without Pounce (guess)' % cid))
    return k


# -- spawns --------------------------------------------------------------------------------------------------------------------------

def spawn_entry(sid, cid_ids, name, pos, yaw, basis, source='guess', **extra):
    s = {'id': sid, 'creature_id': cid_ids, 'name': name, 'position': pos, 'yaw': yaw, 'source': source, 'basis': basis}
    s.update(extra)
    f = faction_of(cid_ids.get(N) or cid_ids.get(V))
    if f and 'faction1' not in s:
        s['faction1'] = f
        s['faction2'] = f
    return s


def replaced(cid):
    """The creature that leaves, by difficulty where it has a veteran row."""
    return ids(cid) if vet_of(cid) else cid


def event_spawns():
    out = []
    for eid, e in sorted(CE.EVENTS.items()):
        for vi, (label, chain, units) in enumerate(e['variants']):
            for ui, u in enumerate(units):
                n, at, r = u['n'], u['at'], u['r']
                pts = ring(at, r, n, 17 * ui) if n > 1 else [list(at)]
                for k, p in enumerate(pts):
                    cid = u['cid']
                    nm = cname(cid)
                    basis = ('%s; event %d "%s", %s, step %d of the chain. Creature2 %d %s (derived). The place is %s'
                             % (u['note'] or nm, eid, e['name'], label, u['stage'], cid, 'and its veteran row %s' % vet_of(cid) if vet_of(cid) else '(no veteran row)',
                                'the objective\'s WorldLocation2 anchor or a point on a ring around one (guess)'))
                    out.append(spawn_entry('cw-%d-%d-%d-%d' % (eid, vi + 1, ui, k), ids(cid), nm, p, 0, basis, role=u['role'], phase=phase_of(eid, vi, u['stage']),
                                           event=eid, variant=vi + 1, **({'replaces': replaced(u['replaces'])} if u['replaces'] else {})))
    return out


def base_population():
    """The ambient city: the gangs' packs near their scouting anchors (hostile), citizens and police (friendly flavor)."""
    out = []
    packs = {'darkspur': (A(32302), [23808, 23805, 23807]), 'redmoon': (A(32301), [23842, 23840, 23841]), 'protostar': (A(32303), [23818, 23816, 23823])}
    for g, (at, members) in packs.items():
        for p in range(3):
            center = off(at, 30 * (p - 1), 20 * ((p % 2) * 2 - 1))
            pts = ring(center, 4.0, len(members), 60 * p)
            for i, cid in enumerate(members):
                out.append(spawn_entry('cw-base-%s-%d-%d' % (g, p, i), ids(cid), cname(cid), pts[i], 0,
                                       'A %s pack of the city\'s base population (Creature2 %d, derived) near the scouting anchor of the gang (WorldLocation2, derived); the pack\'s place and members are a guess (the archived city had gang members around each headquarters)' % (G_NAME(g), cid),
                                       role='enemy', pack='cw-base-%s-%d' % (g, p), phase=0))
    for i, cid in enumerate((23891, 23892, 23893, 23894, 23895, 23899, 23900, 23901)):
        out.append(spawn_entry('cw-citizen-%d' % i, {N: cid}, 'Thermock Citizen', off(NULL_POS, 12 * (i - 4), 25 + (i % 3) * 8), 0,
                               'Thermock Citizen (Creature2 %d): flavor around the Null Point (guess)' % cid, role='npc', phase=0))
    return out + hideouts()


def hideouts():
    """The pads of the four hideouts and the doors inside them, each on its prop of the client's map."""
    out = []
    for key, h in CH.HIDEOUTS.items():
        for side in ('out', 'in'):
            wl, cid, prop, at, yaw = h[side]
            out.append(spawn_entry('cw-pad-%s-%s' % (key, side), {N: cid}, cname(cid), at, yaw,
                                   'The pad %s %s: prop %d, PRP_Quest_Teleporter_000, of Map/AdventureWhitevale (place and rotation: derived) under WorldLocation2 %d; Creature2 %d has the same model '
                                   '(derived). It carries who steps onto it by eldan_teleporters.json' % ('outside' if side == 'out' else 'inside', h['name'], prop, wl, cid),
                                   source='derived', role='object', phase=0, active_prop_id=prop))
    for i, (key, prop, at, yaw, where) in enumerate(CH.DOORS):
        out.append(spawn_entry('cw-door-%s-%d' % (key, i), {N: CH.DOOR_UNIT}, 'Door', at, yaw,
                               'The door %s in %s: prop %d, PRP_Shiphand_Door_000 (place and rotation: derived), bound by ActivePropId, since the client keeps an unbound door prop shut. Creature2 %d '
                               '"Shiphand Door - Can Open - Whitevale Adventure" (derived). Open from the start: designed, so that no door can lock a part of the group out'
                               % (where, CH.HIDEOUTS[key]['name'], prop, CH.DOOR_UNIT),
                               source='derived', role='door', phase=0, entity_type=4, display_info=CH.DOOR_DISPLAY, active_prop_id=prop, open=True))
    return out


NULL_POS = CE.NULL


def G_NAME(g):
    return CE.G_NAME[g]


# -- the event definitions ----------------------------------------------------------------------------------------------------------------

_TAB = {o['objective_id']: o for o in json.load(open(DOC_PATH))['objectives']}


def finalize_counts(e):
    """An objective whose table count is 0 never succeeds by counting; unless it is a gather (type 6, every member in its area), it needs one credit."""
    for _, chain, _ in e['variants']:
        for step in chain:
            for o in step:
                t = _TAB[o]
                if t['count'] == 0 and o not in e['counts'] and t['type'] != 6:
                    e['counts'][o] = 1


_FLAGS = {r['ID']: r.get('publicEventObjectiveFlags', 0) for r in json.load(open(os.path.join(DATA, 'public_event_objectives.json')))['publiceventobjective']}


def no_complete(e):
    """The objectives with flag 0x10 (which wins the event the moment they succeed) that are not the last step of their chain: the script ends the event."""
    out = set()
    for label, chain, _ in e['variants']:
        for i, step in enumerate(chain):
            for o in step:
                if _FLAGS.get(o, 0) & 0x10 and i != len(chain) - 1:
                    out.add(o)
    return sorted(out)


def event_definition(e):
    finalize_counts(e)
    d = {'id': e['id'], 'name': '%s (Crimelords of Whitevale)' % e['name'], 'start': {'kind': 'script'}, 'scope': 'instance', 'cooldown_ms': 0,
         'idle_reset_ms': 3_600_000, 'provenance': 'guess',
         'basis': (CE.BASIS_STD + 'the objectives\' WorldLocation2 anchors or points near them (guess). The order and the creatures that credit each objective are designed: '
                   'see the adventure block of crimelords-of-whitevale.json and docs/research/2026-10-13-crimelords-of-whitevale.md. ' + e['notes'])}
    if e['credit']:
        d['credit'] = {str(k): v for k, v in sorted(e['credit'].items())}
    if e['counts']:
        d['counts'] = {str(k): v for k, v in sorted(e['counts'].items())}
    if e['enter']:
        d['enter'] = sorted(e['enter'])
    areas = CE.AREAS.get(e['id'])
    if areas:
        d['centers'] = {str(o): at for o, (at, _) in sorted(areas.items())}
        d['radii'] = {str(o): r for o, (_, r) in sorted(areas.items())}
    nc = no_complete(e)
    if nc:
        d['no_complete'] = nc
    if e['early_kills']:
        d['early_kills'] = e['early_kills']
    return d


MAIN = {
    'id': 146, 'name': 'Crimelords of Whitevale (adventure)', 'start': {'kind': 'script'}, 'scope': 'instance', 'cooldown_ms': 0, 'idle_reset_ms': 3_600_000,
    'medal': 'points', 'thresholds': [1000, 2000, 3000], 'bonus': [5225, 5226, 5227], 'hold_unless_failed': [5225, 5226, 5227], 'may_fail': [5225, 5226, 5227],
    'points': {'5225': 1000, '5226': 1000, '5227': 1000}, 'counts': {'309': 1}, 'provenance': 'guess',
    'basis': ('The adventure\'s own event: six main objectives (derived: PublicEventObjective 309, 315, 318, 1482, 1483, 1484) driven by the map script, and three unnamed '
              'initial objectives 5225-5227 (derived: flags 0x2000505, no text, no target) that we take for the bronze, silver and gold medal (guess): bronze holds unless the adventure is lost, '
              'silver unless an hour passes, gold unless somebody dies (reference: the achievements "under 60 minutes" and "no team deaths", ' + WOA + ' and the achievement category 82); '
              'each is worth 1000 points against the thresholds 1000 / 2000 / 3000 (designed). '
              'The retail medal combined deaths, time and notoriety ([WOA]); notoriety is not built.'),
}


def write_definitions():
    path = os.path.join(DATA, 'public_event_dungeons.json')
    doc = json.load(open(path))
    keep = [e for e in doc['events'] if e['id'] not in set(CE.EVENTS) | {146}]
    new = [MAIN] + [event_definition(e) for _, e in sorted(CE.EVENTS.items())]
    doc['events'] = sorted(keep + new, key=lambda e: e['id'])
    json.dump(canonicalise(doc), open(path, 'w'), indent=2)
    return len(new)


# -- the adventure block -----------------------------------------------------------------------------------------------------------

def variant_gang(label):
    first = label.split(':')[0].split()[0].lower()
    return {'darkspur': 'darkspur', 'redmoon': 'redmoon', 'marauders': 'redmoon', 'protostar': 'protostar'}[first]


def adventure():
    evs = {}
    for eid, e in sorted(CE.EVENTS.items()):
        finalize_counts(e)
        vs = []
        for vi, (label, chain, units) in enumerate(e['variants']):
            stages = sorted({u['stage'] for u in units} | set(range(len(chain))))
            v = {'label': label, 'chain': chain, 'phases': {str(s): phase_of(eid, vi, s) for s in stages if any(u['stage'] == s for u in units)}}
            if e['cat'] == 'war':
                v['gang'] = variant_gang(label)
            if eid in CE.ESCORTS:
                v['escort'] = CE.ESCORTS[eid][vi]
            vs.append(v)
        evs[str(eid)] = {'name': e['name'], 'category': e['cat'], 'gang': e['gang'], 'variants': vs,
                         'deadline_ms': {str(k): v for k, v in e['deadline'].items()}, 'notes': e['notes'],
                         'provenance': 'guess',
                         'basis': 'Chain, units and credit: tools/research/crimelords_events.py (' + e['notes'] + ')'}
    return {
        'main_event': 146, 'intro_event': 109, 'defend_event': 151,
        'provenance': 'guess',
        'basis': ('The tables hold the events, their objectives and the votes (derived: PublicEvent, PublicEventObjective, PublicEventVote 24 and 28-37, 38) but not the rule '
                  'that picks the next event; the documented gold route is Redmoon blackmail, Rocktown Rollers alliance and curfew, a random Criminal Enterprise, Rollers gang war, '
                  'jailbreak, Void\'s Fury, clubhouse defence ([WOA], reference). The flow below is our reading of it.'),
        'retaliation': {'vote': 24, 'options': ['darkspur', 'redmoon', 'protostar'], 'default': 'redmoon',
                        'basis': 'PublicEventVote 24 "Retaliation" (90 s; derived); nobody voting defaults to the Redmoon line, the documented gold route (reference, [WOA])'},
        'rounds': {'count': 6, 'vengeance_steps': 3, 'per_category_max': 2,
                   'basis': 'Six rounds: the three steps of the chosen gang\'s vengeance line and three of the other categories (guess, from the gold route: Vengeance, Alliance, Criminal Enterprise, Alliance, Vengeance, Vengeance). '
                            'A category is offered at most twice; when the rounds left equal the vengeance steps left, vengeance is not a choice any more.'},
        'next_votes': {'28': ['vengeance', 'alliance'], '29': ['vengeance', 'criminal'], '30': ['vengeance', 'war'],
                       '31': ['alliance', 'criminal'], '32': ['alliance', 'war'], '33': ['criminal', 'war']},
        'alliance_votes': {'34': ['rollers', 'ravok', 'geargrinders'], '35': ['rollers', 'ravok'], '36': ['rollers', 'geargrinders'], '37': ['ravok', 'geargrinders']},
        'vengeance': {'darkspur': [288, 289, 290], 'redmoon': [291, 292, 293], 'protostar': [294, 295, 296]},
        'alliances': {'rollers': [350, 298, 299], 'ravok': [300, 301, 302], 'geargrinders': [338, 339, 340]},
        'criminal': [111, 112, 113, 114, 310, 315, 317], 'war': [281, 282, 283, 284, 285, 286],
        'interludes': {'after_criminal': [309], 'after_alliance:rollers': [313], 'after_round:4': [308, 320, 321], 'before_finale': [151]},
        'finales': {'darkspur': 369, 'redmoon': 368, 'protostar': 367},
        'finale_objectives': {'367': {'onslaught': 1399, 'boss': 1400}, '368': {'onslaught': 1395, 'boss': 1397}, '369': {'onslaught': 1413, 'boss': 1414}},
        'main_objectives': {'mount': 309, 'find_out': 315, 'gangsters': 318, 'return': 1482, 'survive': 1483, 'avenge': 1484},
        'medal_objectives': {'bronze': 5225, 'silver': 5226, 'gold': 5227}, 'timer_minutes': 60,
        'rematch_vote': 38,
        'events': evs,
    }


# The arrival: WorldLocation2 32423 (zone 2244 "Blood Scions Clubhouse", its facing 34.3 degrees: derived), 75 units from the
# clubhouse's own anchor 32286, which objectives 1394 / 1398 / 1411 "Get to the Blood Scions Clubhouse" use as their goal. The row
# is the start of contributed world data (michaeln23; their first drop's instance entrance): a guess until seen in the game.
START = A(32423)
ENTRANCES = [
    {'kind': 'start', 'position': START, 'yaw': 34.3, 'world_location_id': 32423, 'world_id': 1323, 'provenance': 'guess',
     'basis': 'WorldLocation2 32423 in the Blood Scions Clubhouse (zone 2244, derived), 75 units from the clubhouse anchor 32286 that objectives 1394 / 1398 / 1411 '
              '"Get to the Blood Scions Clubhouse" use as their goal (derived): the adventure begins where the Blood Scions return to find their members killed '
              '(reference, [WOA]); the retail start was a cinematic at the clubhouse (Spell4 42036 intro sky, derived); this row is the start in contributed world data '
              '(michaeln23), not on the objectives\' goal (guess)'},
]


def main():
    doc = json.load(open(DOC_PATH))
    # Not in the group finder before a whole run works on both difficulties (`BezgelorWorld.Matching.Data.available?/1`).
    # Then drop these two lines and their fields in the file. (`way_in` is what the finder tells who asks for it.)
    doc['group_finder'] = False
    doc['way_in'] = 'the Simulation Entrance in Sim Core W-28, in Northern Wilderrun'
    doc['level']['normal_creature_level'] = 40
    doc['level']['veteran_creature_level'] = 50
    # Level 2: bosses with scripts, kits, spawns
    doc['encounters'] = encounters()
    doc['trash'] = trash()
    spawns = base_population() + event_spawns()
    doc['spawns'] = spawns
    doc['adventure'] = adventure()
    doc['entrances'] = [e for e in doc['entrances'] if e.get('kind') != 'start'] + ENTRANCES
    doc['medals'] = {'event_id': 146, 'source': 'guess', 'timer_minutes': 60,
                     'basis': 'Bronze: the adventure is won; silver: within 60 minutes; gold: no deaths (achievements of category 82, reference [WOA]/[ACH]); implemented as the three bonus objectives 5225-5227 of event 146.'}
    doc['expected_completion_minutes'] = 60
    notes = [n for n in doc.get('notes', []) if not n.startswith('Level 2')]
    notes.append('Level 2 (docs/research/2026-10-13-crimelords-of-whitevale.md): bosses, kits, events, adventure flow: tools/research/crimelords.py')
    doc['notes'] = notes
    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    n = write_definitions()
    print('patched crimelords-of-whitevale.json: %d spawns, %d bosses, %d kits, %d events; wrote %d event definitions' %
          (len(spawns), len(doc['encounters']), len(doc['trash']), len(CE.EVENTS), n))


if __name__ == '__main__':
    main()
