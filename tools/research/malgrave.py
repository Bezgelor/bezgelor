#!/usr/bin/env python3
"""The Malgrave Trail, Level 1 and Level 2 (docs/research/2026-10-13-malgrave-trail.md).

Patches apps/bezgelor_data/priv/data/instances/malgrave-trail.json (the research pass is docs/dungeons/malgrave-trail.md) and writes the adventure's public
event definitions (public_event_dungeons.json: event 53 and the sub-events). Every value carries a label: derived (client tables), reference (an archived
public source, the URL in the basis) or guess.

    python3 -I tools/research/malgrave.py

Needs the research cache (tools/research/q.py; RESEARCH_CACHE=...) for creature rows, spell metadata and factions, and malgrave_jh.py (the facts of the
archived Jabbithole pages; `malgrave_jh_build.py` rebuilds it from the page cache).
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from malgrave_common import *  # noqa: F401,F403,E402
from malgrave_common import (DOC_PATH, DATA, canonicalise, N, V, A, off, ring, ids, vet_of, faction_of, cname, WOA, WF, RL)  # noqa: E402
import malgrave_events as ME  # noqa: E402
import malgrave_nodes as MN  # noqa: E402
import malgrave_bosses as MB  # noqa: E402
from malgrave_kits import kit_for  # noqa: E402

PHASE_MULT = 1000
BASIS_EV = ME.BASIS_STD


def phase_of(eid, variant, stage):
    return eid * PHASE_MULT + (variant + 1) * 100 + stage


# -- spawns -------------------------------------------------------------------------------------------------------------------------

def spawn_entry(sid, cid_ids, name, pos, yaw, basis, source='guess', **extra):
    s = {'id': sid, 'creature_id': cid_ids, 'name': name, 'position': pos, 'yaw': yaw, 'source': source, 'basis': basis}
    s.update(extra)
    f = faction_of(cid_ids.get(N) or cid_ids.get(V))
    if f and 'faction1' not in s:
        s['faction1'] = f
        s['faction2'] = f
    return s


def event_spawns():
    out = []
    for eid, e in sorted(ME.EVENTS.items()):
        for vi, (label, chain, units) in enumerate(e['variants']):
            for ui, u in enumerate(units):
                n, at, r = u['n'], u['at'], u['r']
                if n <= 0:
                    continue
                pts = ring(at, r, n, 17 * ui) if n > 1 else [list(at)]
                for k, p in enumerate(pts):
                    cid = u['cid']
                    nm = cname(cid)
                    basis = ('%s; event %d "%s", %s, step %d of the chain. Creature2 %d (derived). The place is %s'
                             % (u['note'] or nm, eid, e['name'], label, u['stage'], cid,
                                'an offset from the place where the caravan stopped (a road event; guess)' if e['relative']
                                else "the objective's WorldLocation2 anchor or a point on a ring around one (guess)"))
                    out.append(spawn_entry('mg-%d-%d-%d-%d' % (eid, vi + 1, ui, k), ids(cid), nm, p, 0, basis, role=u['role'], phase=phase_of(eid, vi, u['stage']),
                                           event=eid, variant=vi + 1, **({} if u['entry'] is None else {'quest_checklist_idx': u['entry']})))
    return out


# the ambient fauna and Dreg round each destination (phase 0): which animals live where is read from the setpiece names of the creature rows (derived)
# and the archived zone pages; the packs' places on a ring of 90 to 130 units round the anchor are a guess
FAUNA = {
    'granite_lake': [(32495, 3), (33096, 2)], 'braithwait_ranch': [(19476, 3), (19477, 3)], 'greenleaf_ridge': [(32893, 2), (19481, 2)], 'nellys': [(33399, 3), (33400, 2)],
    'rustys': [(19763, 4), (19496, 3)], 'sunfeather': [(19473, 2), (19479, 2)], 'wfc': [(19497, 3), (19498, 3)], 'dusthaven': [(33095, 2), (33096, 3)],
    'brokenhorn': [(19498, 3), (33116, 4)], 'area77': [(19687, 4), (19298, 2)], 'sandyhive': [(19457, 4), (19456, 3)], 'rumbling': [(33400, 3), (33399, 2)],
    'bonebreaker': [(20597, 3), (20599, 2)], 'skywing_outpost': [(19526, 2), (19527, 2)], 'seaview': [(19296, 4), (19616, 2)], 'blisterbone': [(19513, 3), (19519, 2)],
    'sunstorm': [(19524, 2), (19525, 2)], 'skywing_village': [(19526, 2), (19528, 2)], 'clunks': [(19774, 3), (19775, 3)], 'uboshwa': [(19500, 2), (19501, 2)],
}


def base_population(nodes):
    out = []
    for nid, packs in FAUNA.items():
        anchor = nodes[nid]['anchor']
        for i, (cid, n) in enumerate(packs):
            center = off(anchor, 90 + 40 * i, (-1) ** i * (60 + 30 * i))
            pts = ring(center, 5.0, n, 40 * i)
            for k, p in enumerate(pts):
                out.append(spawn_entry('mg-base-%s-%d-%d' % (nid, i, k), ids(cid), cname(cid), p, 0,
                                       'A pack of %s round %s (Creature2 %d, derived); the place on the ring round the anchor is a guess; which fauna lives there: the creature rows of the destination\'s setpiece (derived)'
                                       % (cname(cid), nodes[nid]['name'], cid), role='enemy', pack='mg-base-%s-%d' % (nid, i), phase=0))
    return out


def citizens():
    """Caravan members and kurg standing in Thirsty Creek at the start (flavor for the intro, guess)."""
    return []


# -- bosses and kits ------------------------------------------------------------------------------------------------------------

def kits(enemy_cids):
    out = []
    seen = set()
    boss_ids = {e['creature_id'][N] for e in MB.all_bosses()}
    for cid in sorted(enemy_cids):
        if cid in seen or cid in boss_ids:
            continue
        seen.add(cid)
        k = kit_for(cid)
        if k:
            out.append(k)
    return out


def enemy_ids():
    cids = set()
    for e in ME.EVENTS.values():
        for _, _, units in e['variants']:
            for u in units:
                if u['role'] in ('enemy',) and u['n'] > 0:
                    cids.add(u['cid'])
    for packs in FAUNA.values():
        for cid, _ in packs:
            cids.add(cid)
    return cids


# -- event definitions (public_event_dungeons.json) --------------------------------------------------------------------------------

_OBJ = {o['objective_id']: o for o in json.load(open(DOC_PATH))['objectives']}
_FLAGS = {r['ID']: r.get('publicEventObjectiveFlags', 0) for r in json.load(open(os.path.join(DATA, 'public_event_objectives.json')))['publiceventobjective']}


def finalize_counts(e):
    """An objective whose table count is 0 never succeeds by counting; unless it is a gather (type 6, every member in its area) or a timer (13), it needs one credit."""
    for _, chain, _ in e['variants']:
        for step in chain:
            for o in step:
                t = _OBJ.get(o)
                if t and t['count'] == 0 and o not in e['counts'] and t['type'] not in (6, 13):
                    e['counts'][o] = 1


def no_complete(e):
    """Objectives with flag 0x10 (which wins the event the moment they succeed) that are not in the last step of their chain: the script ends the event."""
    out = set()
    for label, chain, _ in e['variants']:
        for i, step in enumerate(chain):
            for o in step:
                if _FLAGS.get(o, 0) & 0x10 and i != len(chain) - 1:
                    out.add(o)
    return sorted(out)


def event_definition(e):
    finalize_counts(e)
    d = {'id': e['id'], 'name': '%s (Malgrave Trail)' % e['name'], 'start': {'kind': 'script'}, 'scope': 'instance', 'cooldown_ms': 0,
         'idle_reset_ms': 3_600_000, 'provenance': 'guess',
         'basis': (BASIS_EV + ('offsets from the place where the caravan stopped on the road (guess)' if e['relative'] else "the objectives' WorldLocation2 anchors or points near them (guess)")
                   + '. The order and the creatures that credit each objective are designed: see the adventure block of malgrave-trail.json and docs/research/2026-10-13-malgrave-trail.md. ' + e['notes'])}
    if e['abilities']:
        d['abilities'] = {str(k): v for k, v in sorted(e['abilities'].items())}
    if e['credit']:
        d['credit'] = {str(k): v for k, v in sorted(e['credit'].items())}
    if e['counts']:
        d['counts'] = {str(k): v for k, v in sorted(e['counts'].items())}
    if e['enter']:
        d['enter'] = sorted(e['enter'])
    nc = no_complete(e)
    if nc:
        d['no_complete'] = nc
    return d


MAIN = {
    'id': 53, 'name': 'The Malgrave Trail (adventure)', 'start': {'kind': 'script'}, 'scope': 'instance', 'cooldown_ms': 0, 'idle_reset_ms': 3_600_000,
    'medal': 'points', 'thresholds': [1000, 2000, 3000], 'bonus': [5222, 5223, 5224], 'hold_unless_failed': [5222, 5223, 5224], 'may_fail': [5222, 5223, 5224],
    'points': {'5222': 1000, '5223': 1000, '5224': 1000}, 'provenance': 'guess',
    'basis': ('The adventure\'s own event: "Lead the caravan to Fort Westwatch safely" (derived: PublicEventObjective 66, completes the event) and three unnamed initial objectives 5222-5224 '
              '(derived: flags 0x2000205, no text, no target) that we take for the bronze, silver and gold medal (guess, as the Crimelords of Whitevale\'s 5225-5227): bronze holds unless '
              'no caravan member is left, silver unless fewer than 20 are, gold unless any is lost (reference: ' + WF + ': bronze 1 settler survives, silver 20, gold all 30); each is worth 1000 points '
              'against the thresholds 1000 / 2000 / 3000 (designed). The retail medal may have combined more (the time, Path bonuses); the achievements (under 80 minutes, later 55; Pathfinder; '
              'no deaths) are not driven.'),
}


def write_definitions():
    path = os.path.join(DATA, 'public_event_dungeons.json')
    doc = json.load(open(path))
    new_ids = set(ME.EVENTS) | {53}
    keep = [e for e in doc['events'] if e['id'] not in new_ids]
    new = [MAIN] + [event_definition(e) for _, e in sorted(ME.EVENTS.items())]
    doc['events'] = sorted(keep + new, key=lambda e: e['id'])
    json.dump(canonicalise(doc), open(path, 'w'), indent=2)
    return len(new)


# -- the adventure block --------------------------------------------------------------------------------------------------------------

def adventure():
    evs = {}
    for eid, e in sorted(ME.EVENTS.items()):
        finalize_counts(e)
        vs = []
        for vi, (label, chain, units) in enumerate(e['variants']):
            stages = sorted({u['stage'] for u in units if u['n'] > 0})
            vs.append({'label': label, 'chain': chain, 'phases': {str(s): phase_of(eid, vi, s) for s in stages}})
        spec = {'name': e['name'], 'node': e['node'], 'variants': vs, 'deadline_ms': {str(k): v for k, v in e['deadline'].items()}, 'notes': e['notes'],
                'provenance': 'guess', 'basis': 'Chain, units and credit: tools/research/malgrave_events.py (' + e['notes'] + ')'}
        if e['relative']:
            spec['relative'] = True
            spec['timeout_ms'] = 600_000
        if e['gain']:
            spec['gain'] = e['gain']
        if e['ok']:
            spec['on_success'] = e['ok']
        if e['bad']:
            spec['on_failure'] = e['bad']
        evs[str(eid)] = spec
    nodes = MN.nodes()
    return {
        'event_timeout_ms': 1_500_000,
        'main_event': 53, 'intro_event': 56, 'start_node': 'thirsty_creek', 'start_vote': 2, 'fort': 'fort', 'main_objective': 66,
        'medal_objectives': {'bronze': 5222, 'silver': 5223, 'gold': 5224},
        'faction_vote': {'vote': 23, 'provenance': 'derived', 'basis': 'PublicEventVote 23 "Which Faction Will You Aid?": Clan Sunstorm / Clan Bonebreaker; Sunstorm Village objectives 50 and 65 (derived)'},
        'nodes': nodes, 'votes': MN.votes(), 'legs': MN.legs(), 'caravan': MN.caravan(), 'road': MN.road(), 'camp': MN.camp(),
        'caravan_units': {'master': 33173, 'kurg': 19195, 'kurg_count': 3, 'members': ME.MEMBERS, 'shown_members': 6, 'faction': 219, 'provenance': 'derived',
                          'basis': 'Caravan Master Braithwait 33173, Pack Kurg 19195 (3 of them), Caravan Members 19388-19407 (Creature2, derived); how many are drawn is a guess'},
        'boss_links': {'gurk': {'other': 20814, 'mourning': 39529, 'rage': 39382}, 'murk': {'other': 20828, 'mourning': 39529, 'rage': 39382},
                       'provenance': 'derived', 'basis': 'Spell4 39529 "Murk & Gurk - Mourning" (a 1.1 s channel) and 39382 "Confused Rage" (VulnerabilityWithAct 10 s): the survivor mourns (derived); that the survivor is the one to cast them is a guess'},
        'provenance': 'guess',
        'basis': ('The tables hold the events, their objectives and the votes (derived: PublicEvent, PublicEventObjective, PublicEventVote 2-23 and 55) but not the graph between the destinations: '
                  'the Paths\' trails of five stages (the setpiece names of the creatures and the water hole trails, derived), the three taxis (derived) and the documented easy route '
                  '(Greenleaf Ridge, Winged Fury Crest, Sandyhive, Seaview Plateau, Uboshwa; ' + WOA + ', reference) give it; which vote follows which destination is our reading. '),
        'events': evs,
    }


EXIT_BASIS = ('Creature2 36869 "Exit Simulation - Adventure - Exits Instance" (derived: the exit that every adventure shares; the Hycrest Insurrection places it the same way): '
              'one beside the start in Thirsty Creek and one in Fort Westwatch where the caravan ends (guess)')


def exits():
    here = A(15846)
    fort = A(15826)
    return [(ENTRANCES_EXIT_ID % 'start', off(here, 6.0, 4.0), 'start'), (ENTRANCES_EXIT_ID % 'fort', off(fort, 5.0, 4.0), 'Fort Westwatch')]


ENTRANCES_EXIT_ID = 'mg-exit-%s'

ENTRANCES = [
    {'kind': 'start', 'position': A(15846), 'yaw': 0.0, 'world_location_id': 15846, 'world_id': 1181, 'provenance': 'guess',
     'basis': 'Thirsty Creek, where Caravan Master Braithwait tells his story (WorldLocation2 15846, objectives 70 and 72, derived): the adventure begins there; the retail start was a cinematic (GC226 "Malgrave Adventure Intro", Creature2 70710, derived)'},
]


def main():
    doc = json.load(open(DOC_PATH))
    doc['level']['normal_creature_level'] = 45
    doc['level']['veteran_creature_level'] = 50
    nodes = MN.nodes()
    bosses = MB.all_bosses()
    doc['encounters'] = bosses
    doc['trash'] = kits(enemy_ids())
    spawns = base_population(nodes) + event_spawns() + [
        {'id': sid, 'creature_id': {N: 36869}, 'name': 'Exit Simulation', 'position': pos, 'yaw': 0.0, 'provenance': 'guess', 'basis': EXIT_BASIS, 'role': 'portal', 'phase': 0,
         'entity_type': 14, 'display_info': 22237, 'faction1': 219, 'faction2': 219} for sid, pos, _ in exits()]
    doc['spawns'] = spawns
    doc['adventure'] = adventure()
    doc['entrances'] = [e for e in doc['entrances'] if e.get('kind') not in ('start', 'exit_portal')] + ENTRANCES + [
        {'kind': 'exit_portal', 'label': 'Exit Simulation (%s)' % where, 'world_id': 1181, 'creature_id': 36869, 'position': pos, 'yaw': 0.0, 'provenance': 'guess', 'basis': EXIT_BASIS}
        for _, pos, where in exits()]
    doc['medals'] = {'event_id': 53, 'source': 'guess', 'timer_minutes': 80,
                     'basis': 'Bronze: at least one caravan member survives; silver: 20; gold: all 30 (reference: ' + WF + '); implemented as the three bonus objectives 5222-5224 of event 53.'}
    doc['expected_completion_minutes'] = 55
    doc['generated_by'] = 'tools/research/malgrave.py (Level 2, docs/research/2026-10-13-malgrave-trail.md)'
    notes = [n for n in doc.get('notes', []) if not n.startswith('Level 2')]
    notes.append('Level 2 (docs/research/2026-10-13-malgrave-trail.md): bosses, kits, events, the caravan and the road: tools/research/malgrave.py')
    doc['notes'] = notes
    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    n = write_definitions()
    print('patched malgrave-trail.json: %d spawns, %d bosses, %d kits, %d events; wrote %d event definitions' % (len(spawns), len(bosses), len(doc['trash']), len(ME.EVENTS), n))


if __name__ == '__main__':
    main()
