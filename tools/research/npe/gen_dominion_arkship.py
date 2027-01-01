"""Generate the Dominion arkship tutorial (the Destiny, world 1634) instance data
(bezgelor.instance.v2 plus a `tutorial` block, variant "arkship") from the client
tables, as gen_arkship.py does for the Exile one. No spawn capture of this map
exists: a spawn stands on a WorldLocation2 anchor of the map, labelled derived when
the anchor is the creature's own (its quest's receiver location, its objective's
marker) and guess otherwise. docs/dungeons/dominion-arkship.md explains the joins.

    RESEARCH_CACHE=<dir with tbl.pkl> python3 tools/research/npe/gen_dominion_arkship.py
"""
import json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, '../..', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)
from gen_npe import WL, loc, pos, spawn, DESTINATIONS  # noqa: E402
from gen_arkship import ring  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, '..', '..', '..'))
OUT = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/instances/dominion-arkship.json')

LOCATIONS = {
    'cap_start': loc(50231, 'Cryo Awakening Protocol start', 'guess',
                     'WorldLocation2 50231 (with 50637/50638 on the same spot) at the far end of zone 4844: the zone\'s anchors '
                     'line up from it to Noelia (50629), as in the Exile map'),
    'cryo_recovery': loc(25027, 'Cryo-Recovery (awake)', 'guess',
                         'WorldLocation2 25027 at the end of the hall, facing down it; the reacclimation area (39820) is at the other end'),
    'garden': loc(25753, 'Garden of the Vigilant, the tram stop', 'guess',
                  'WorldLocation2 25753: one of the anchors 25750-25757 the quest texts link for each area of the ship, this one the '
                  'Garden\'s, on the line of the tram (x 802-806) and at its end of the Garden', zone=1681, yaw=180.0),
    'research': loc(25756, 'Behavioral Research Facility, the teleporter from Mondo\'s Lab', 'guess',
                    'WorldLocation2 25756 (25224 and 40349 on the same spot): the anchor the quest texts link for the facility, 12 units '
                    'from Kezrek Warbringer (40616)'),
    'bridge': loc(25507, 'Main Bridge, the teleporter from the Arkship Intellicore', 'guess',
                  'WorldLocation2 25507 at the end of the bridge (zone 3021), facing Axis Pheydra (50384) and the Sanctorium behind her'),
    'departures': loc(40664, 'Departures Terminal B, the teleporter from the Imperial Sanctorium', 'derived',
                      'WorldLocation2 40664, the only anchor of zone 2994, the zone objective 19189 is done in; it faces Artemis Zin (40658)'),
}


def at(wl_id):
    return pos(WL[wl_id])


def later(spawns):
    """These come when a step of a quest asks for them (`stages` and `defences`), not with the map."""
    return [dict(s, phase=1) for s in spawns]


STAGED = (
    later([spawn('pheydra_tram', 'Axis Pheydra (at the tram)', 71210, 50529, 'derived', 'Objective 19190 marker', role='helper'),
           spawn('jaillyn_boss', 'Psi-Armored Jaillyn Sweetspur', 71195, 40631, 'derived', 'Objective 12806 marker', role='boss'),
           spawn('jaillyn_defeated', 'Jaillyn Sweetspur (defeated)', 71178, 50373, 'guess',
                 'Anchor in the middle of the Intellicore, 4 units from where she fought (40631), inside objective 19186\'s area (50587)',
                 role='object'),
           spawn('jaillyn_prisoner', 'Jaillyn Sweetspur (secured)', 71176, 50373, 'guess',
                 'Creature2 71176 "FOLLOWER": takes the place of 71178 once she is secured', role='helper')])
    + later(ring('subject_a', 'Mordesh Test Subject', 71168, 50360, 14.0, 2, 'Objective 16104, TargetGroup 14042: first wave', start=0.6)
            + ring('subject_b', 'Mordesh Test Subject', 71169, 50360, 14.0, 3, 'Objective 16104, TargetGroup 14042: second wave', start=1.6)
            + ring('subject_c', 'Mordesh Test Subject', 71168, 50360, 14.0, 1, 'Objective 16104, TargetGroup 14042: last wave', start=3.9)
            + [spawn('ringleader', 'Subject 112676, the Ringleader', 71206, 50357, 'guess',
                     'Creature2 71206 "Q7013 - Prisoner 112676, the Ringleader"; an anchor of Mordesh Observation 22 units from the Orderly')])
)

SPAWNS = (
    # Cryo Awakening Protocol 10108 (zone 4844)
    [spawn('noelia', 'Noelia', 47431, 50629, 'derived', 'Cryo Awakening Protocol 10108 receiver location', role='helper')]
    + ring('holobot_w', 'Holobot', 47436, 50633, 8.0, 5, 'Objective 19320 area 1 (radius 15) of TargetGroup 13001')
    + ring('holobot_e', 'Holobot', 47436, 50634, 8.0, 5, 'Objective 19320 area 2 (radius 15)')
    # Cryo-Recovery: Rise and Shine 6992
    + [spawn('pheydra_cryo', 'Axis Pheydra', 49941, 42427, 'guess',
             'Rise and Shine giver; an anchor of the hall that faces the waking place (25027), 19 units before it', role='helper'),
       spawn('scanner_console', 'Cerebral Scanner Console', 50312, 39821, 'derived', 'Objective 12875 marker', role='object'),
       spawn('suspicious_citizen', 'Particularly Suspicious Citizen', 54184, 42659, 'derived', 'Objective 19154 marker', role='object')]
    + ring('phantom', 'Jaillyn\'s Phantom', 71087, 50326, 14.0, 5, 'Objective 19156 area (radius 45), TargetGroup 14036')
    + ring('scared_sentinel_a', 'Destiny Sentinel (scared)', 71115, 50326, 17.0, 1, 'Objective 19156 names 71115',
           role='flavour', start=0.2)
    + ring('scared_sentinel_b', 'Destiny Sentinel (scared)', 71119, 50326, 17.0, 1, 'Creature2 71119, the same guards', role='flavour', start=2.7)
    + [spawn('myrcalus_cryo', 'Emperor Myrcalus', 52584, 42655, 'derived', 'Rise and Shine 6992 receiver location', role='helper')]
    # Mondo's Lab: Moving Targets 6994
    + [spawn('mondo', 'Mondo Zax', 54243, 25217, 'derived',
             'Objective 16149 marker; Jabbithole\'s users saw him there too, at (691, -928)', role='helper'),
       spawn('rehabilitator', 'Cerebral Rehabilitator', 52246, 41283, 'derived', 'Objective 19183 marker', role='object')]
    + ring('citizen_a', 'Unfortunate Citizen', 52178, 25733, 10.0, 3, 'Objective 12873 area 1 (radius 29), TargetGroup 14041')
    + ring('citizen_b', 'Unfortunate Citizen', 52178, 41305, 12.0, 3, 'Objective 12873 area 2 (radius 37)', start=0.5)
    + [spawn('teleporter_lab_a', 'Teleporter', 54267, 50347, 'derived', 'Objective 16058 marker 1', role='object'),
       spawn('teleporter_lab_b', 'Teleporter', 54267, 50851, 'derived', 'Objective 16058 marker 2', role='object')]
    # Behavioral Research Facility: 7013, 7017, 7018
    + [spawn('kezrek', 'Kezrek Warbringer', 32864, 40616, 'derived',
             'Misplaced Mordesh 7013 and 7017 receiver location (Moving Targets 6994 has 25529, 26 units away)', role='helper'),
       spawn('orderly', 'Chief Orderly', 71165, 50360, 'derived', 'Objective 16103 marker', role='helper')]
    + [spawn('sapling_%d' % i, 'Sapling', 50883, w, 'guess',
             'Anchor of Aurin Observation inside objective 16111\'s area (40514, radius 93); TargetGroup 7482', role='object')
       for i, w in enumerate([41533, 41534, 41535, 41550], 1)]
    + ring('aurin_subject_f', 'Aurin Test Subject', 50119, 40514, 12.0, 2, 'Objective 16111 area; Creature2 50119 "Q7017"', role='flavour')
    + ring('aurin_subject_m', 'Aurin Test Subject', 50120, 40514, 12.0, 2, 'Objective 16111 area; Creature2 50120 "Q7017"', role='flavour', start=1.6)
    + [spawn('teleporter_bridge', 'Teleporter', 54266, 40676, 'derived', 'Objective 19185 marker 1', role='object')]
    # Main Bridge and Imperial Sanctorium: the end of 7018, the start of 7057
    + [spawn('teleporter_bridge_end', 'Teleporter', 54265, 25507, 'guess', 'Creature2 54265 "Main Bridge (Dest Only)", at the arrival', role='object'),
       spawn('pheydra_bridge', 'Axis Pheydra', 71182, 50384, 'derived', 'Objective 19185 marker 2', role='helper'),
       spawn('commander', 'Highborn Commander', 50531, 50562, 'guess', 'Creature2 50531 "Bridge Flavor" on a free anchor of the bridge'),
       spawn('myrcalus_sanctorium', 'Emperor Myrcalus', 32857, 43038, 'guess',
             'Creature2 32857 "Q7057 - Bridge"; the anchor facing the Sanctorium\'s entrance (43037)', role='helper'),
       spawn('pheydra_sanctorium', 'Axis Pheydra', 52557, 41413, 'derived', 'Seizing the Saboteur 7018 receiver location', role='helper'),
       spawn('teleporter_departures', 'Teleporter', 54269, 42729, 'derived', 'Objective 19189 marker', role='object')]
    # Departures Terminal B: Ready for the Big Time 7057
    + [spawn('artemis', 'Artemis Zin', 51117, 40658, 'derived', 'Objective 16131 marker', role='helper'),
       spawn('juro', 'Chancellor Juro Takigurian', 62234, 46190, 'derived', 'Objective 19198 marker', role='helper'),
       spawn('terminal_lb', 'Departures Terminal: Levian Bay', 51014, 26122, 'derived', 'Objective 12936 marker', role='object'),
       spawn('terminal_ci', 'Departures Terminal: Crimson Isle', 33803, 26123, 'derived', 'Objective 17992 marker', role='object')]
    + STAGED
)


def pad(quest, objective, anchors, basis, to=None, radius=4.0, credit=True):
    p = {'quest': quest, 'objective': objective, 'at': [at(w) for w in anchors], 'world_location_ids': anchors, 'radius': radius,
         'credit': credit, 'source': 'guess', 'basis': basis}
    return dict(p, to=to) if to else p


PADS = [
    pad(6994, 16148, [41412], 'Moving Targets, the tram', to='garden', radius=5.0),
    pad(6994, 16058, [50347, 50851], 'Moving Targets, the teleporters of Mondo\'s Lab', to='research'),
    pad(7013, 16101, [40318], 'Misplaced Mordesh: the marker is the doorway', radius=8.0),
    pad(7017, 16109, [40319], 'Burning Trees, Busting Skulls: the marker is the doorway', radius=8.0),
    pad(7018, 19184, [40352], 'Seizing the Saboteur: the marker is the doorway', radius=8.0),
    pad(7018, 19185, [40676], 'Seizing the Saboteur: marker 1 is the teleporter, marker 2 '
                              'Axis Pheydra on the bridge, who takes the prisoner', to='bridge', credit=False),
    pad(7018, 19187, [43037], 'Seizing the Saboteur: the marker is the doorway', radius=8.0),
    pad(7057, 19189, [42729], 'Ready for the Big Time, the teleporter to Departures Terminal B', to='departures'),
]

STAGES = [
    {'quest': 6992, 'after': 19156, 'spawn': 'pheydra_tram',
     'basis': 'Creature2 49941 (Pheydra of the hall) is hidden once objective 19156 is done (prerequisite 38176); 71210 "At Tram" follows her'},
    {'quest': 7018, 'after': 19184, 'until': 12806, 'spawn': 'jaillyn_boss', 'basis': 'Objective 12806 follows 19184'},
    {'quest': 7018, 'after': 12806, 'until': 19186, 'spawn': 'jaillyn_defeated', 'inert': True,
     'basis': 'Creature2 71178 "DEFEATED, NEEDS SECURING"'},
    {'quest': 7018, 'after': 19186, 'until': 19185, 'spawn': 'jaillyn_prisoner', 'inert': True, 'follow': True,
     'basis': 'Creature2 71176 "FOLLOWER ... SECURED 02"'},
]

DEFENCES = [
    {'quest': 7013, 'objective': 16104,
     'waves': [['subject_a_1', 'subject_a_2'], ['subject_b_1', 'subject_b_2', 'subject_b_3'], ['subject_c_1', 'ringleader']],
     'communicator': 7839, 'source': 'guess',
     'basis': 'Objective 16104 of Misplaced Mordesh is CompleteEvent 628, a row the client now uses for another '
              'map\'s event (world 3010). The attackers are the objective\'s TargetGroup 14042 and the Ringleader (71206, "Q7013"); how many '
              'come and in what order is ours. CommunicatorMessages 7839: Kezrek once it is over'},
]

PROMPTS = [
    {'on': 'arrival', 'tutorials': [122, 124], 'basis': 'Tutorial 122 Movement, 124 Camera, as in the Exile arkship'},
    {'on': 'accepted', 'quest': 10108, 'tutorials': [363, 128, 276, 277, 278, 279, 280, 281],
     'basis': 'Tutorial 363/128 Limited Action Set, 276-281 Class Resource, as in the Exile arkship'},
    {'on': 'accepted', 'quest': 6992, 'tutorials': [154, 360, 371], 'basis': 'Tutorial 154 Objective Directions, 360/371 quest icons'},
    {'on': 'objective', 'quest': 6992, 'index': 1, 'communicator': 5228,
     'basis': 'CommunicatorMessages 5228 (flag 1); prerequisite 23306, step 3 of 6992'},
    {'on': 'objective', 'quest': 6992, 'index': 2, 'communicator': 7010, 'tutorials': [73, 271],
     'basis': 'CommunicatorMessages 7010 (flag 1; 7666, 7667 and 7908 follow it): prerequisite 20627, step 4 of 6992; Tutorial 73 '
              'Telegraphs, 271 Dash (the first real fight)'},
    {'on': 'objective', 'quest': 6994, 'index': 0, 'communicator': 7702,
     'basis': 'CommunicatorMessages 7702 (flag 1); prerequisite 38116, step 2 of 6994'},
    {'on': 'objective', 'quest': 7017, 'index': 0, 'communicator': 5037,
     'basis': 'CommunicatorMessages 5037 (flag 1; 7740 follows it, prerequisite 38438, step 2 of 7017)'},
    {'on': 'achieved', 'quest': 7017, 'communicator': 7742,
     'basis': 'CommunicatorMessages 7742 (flag 1): prerequisite 38439, 7017 achieved and not handed in'},
    {'on': 'accepted', 'quest': 7018, 'tutorials': [318], 'communicator': 7791,
     'basis': 'CommunicatorMessages 7791 (flag 3; 7743 follows it): prerequisite 38385, step 1 of 7018; Tutorial 318 Interrupt Armor'},
    {'on': 'accepted', 'quest': 7057, 'tutorials': [157], 'basis': 'Tutorial 157 Map (the departure choice)'},
]

TUTORIAL = {
    'variant': 'arkship',
    'faction': 'dominion',
    'label': 'guess',
    'basis': 'The 2015 Reloaded Destiny as the client\'s tables hold it (Quest2 zone 1678 tree: Cryo Awakening Protocol, Rise and Shine, '
             'Moving Targets, Misplaced Mordesh, Burning Trees Busting Skulls, Seizing the Saboteur, Ready for the Big Time), in the order '
             'of the quests\' prerequisites. No Spell4 Teleport effect points into world 1634, so the tram and the teleporters are '
             'the server\'s: `pads`.',
    'first_quest_giver': 47431,
    'quest_teleports': [{'quest': 10108, 'state': 'completed', 'to': 'cryo_recovery',
                         'basis': 'the Reloaded flow: after the Cryo Awakening Protocol the character wakes up aboard'}],
    'pads': PADS,
    'stages': STAGES,
    'defences': DEFENCES,
    'voyage': 7057,
    'briefing': 19198,
    'departures': [
        {'creature_id': 51014, 'destination': 'levian_bay', 'objective_id': 12936},
        {'creature_id': 33803, 'destination': 'crimson_isle', 'objective_id': 17992},
    ],
    'locations': LOCATIONS,
    'destinations': {k: DESTINATIONS[k] for k in ('levian_bay', 'crimson_isle')},
    'prompts': PROMPTS,
}

DOC = {
    'schema': 'bezgelor.instance.v2',
    'generated_by': 'tools/research/npe/gen_dominion_arkship.py (client tables via tools/research/q.py; no capture exists)',
    'slug': 'dominion-arkship',
    'name': 'The Destiny (Dominion arkship tutorial)',
    'kind': 'tutorial',
    'world_id': 1634,
    'world_asset': 'Map/DominionArkShipTutorial',
    'zone_ids': [1678, 1679, 1681, 1682, 1684, 1685, 1686, 1687, 2962, 2963, 2964, 2965, 2994, 2995, 2996, 2997, 2999, 3021, 3022, 4844],
    'public_event_ids': [],
    'level': {'min': 1, 'max': 3, 'source': 'derived', 'basis': 'Quest2 conLevel 1-3'},
    'group_size': {'max': 1, 'source': 'guess', 'basis': 'As the Exile arkship (world 1537): the steps are scripted per player'},
    'lockout': {'period': 'none', 'source': 'guess', 'basis': 'A tutorial'},
    'coordinate_note': 'position = [x, y, z] with y up; yaw in degrees about +y',
    'labels': {'derived': 'client tables', 'reference': 'public record', 'guess': 'extrapolated; see basis'},
    'entrances': [dict(LOCATIONS['cap_start'], kind='start')],
    'spawns': SPAWNS,
    'encounters': [],
    'tutorial': TUTORIAL,
    'sources': ['https://wildstar.fandom.com/wiki/The_Destiny'],
}

if __name__ == '__main__':
    with open(OUT, 'w') as f:
        json.dump(canonicalise(DOC), f, indent=1)
        f.write('\n')
    print('wrote', OUT, len(SPAWNS), 'spawns')
