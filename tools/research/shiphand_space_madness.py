#!/usr/bin/env python3
"""Space Madness (shiphand, world 2149, public event 390): Level 1.

    python3 -I tools/research/shiphand_space_madness.py

Writes apps/bezgelor_data/priv/data/instances/space-madness.json and the event's entry in public_event_expeditions.json
(docs/research/2026-10-13-shiphands.md). The tables give the event's 26 objectives, the Venture Labs station's anchors (the shuttle, the corridor,
the airlock, the observation deck, the research lab, the hazmat storage, the livestock containment, engineering) and the creatures of the
hallucination waves (`Fire Wave 2 .. 6`, `Electric Wave`, `Shadow Wave`, each with a boss) and the lab event boss (`Exact Change 3.0`); the
archived Jabbithole pages give levels, health and abilities. The order of the steps and where the packs stood are ours.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from shiphand_common import *  # noqa: F401,F403
from shiphand_common import Build, definition, wl, facing, ring, off, lerp, ids, N, V, T, VET_OVERRIDE, cname
import shiphand_kits as K  # noqa: E402
from expedition_door_props import (SPACE_MADNESS_BY_ITSELF, SPACE_MADNESS_DOOR, SPACE_MADNESS_DOORS,  # noqa: E402
                                   SPACE_MADNESS_RANGE, space_madness_door_basis)

# veteran twins: the descriptions mark them "(Veteran)" after the wave name, which the generic pairing does not normalise
VET_OVERRIDE.update({45724: 69137, 45726: 69138, 45729: 69139, 45730: 69140, 45727: 69171, 45728: 69172,
                     46856: 69145, 46858: 69146, 46882: 69148, 46881: 69147, 46883: 69149, 46884: 69150, 46885: 69151, 46887: 69152, 46889: 69153,
                     48098: 69154, 48099: 69155, 48101: 69156, 48102: 69157, 48103: 69158, 48104: 69159, 48105: 69160, 48106: 69161, 48107: 69162,
                     48345: 69163, 48346: 69164, 48347: 69165, 48349: 69166, 48350: 69167, 48351: 69168, 48352: 69169, 48353: 69170, 48348: 69173,
                     46483: 69204, 46186: 69195, 46714: 69205, 46661: 69199, 46720: 69206, 46721: 69207, 46722: 69208, 46723: 69209, 46724: 69210,
                     46123: 69213, 46124: 69214, 46126: 69215, 46127: 69216, 46128: 69217, 46130: 69218, 46132: 69219, 46133: 69220, 46135: 69221,
                     58798: 69222, 58783: 69223, 46131: 0, 45903: 0, 45904: 0, 46062: 0, 46063: 0})

EV = 390
b = Build('space-madness', 'Space Madness', 2149, 'Map/ShiphandSpaceMadness', EV,
          zones=sorted({r['worldZoneId'] for r in T['WorldLocation2'] if r['worldId'] == 2149 and r['worldZoneId']}),
          matching_maps=[76, 83, 119], level_n=32, level_v=50, entry_level=31,
          level_basis='reference: MatchingGameType 62 "Expeditions - 31+" (derived); the archived Jabbithole pages give the creatures level 32 (Exact Change 3.0, Captain Tero, every nightmare) and the veteran rows are level 50',
          entrance_wl=37466, entrance_basis='NF world DB Instance/Expedition/Space Madness.sql: map_entrance (mapId 2149, team 0, WorldLocation2 37466), aboard the Starchaser shuttle',
          doc_basis='the 26 PublicEventObjective rows of event 390, WorldLocation2 of world 2149, Creature2, TargetGroup and the archived Jabbithole pages')
b.sources = [
    'http://web.archive.org/web/20140804040228/http://www.jabbithole.com/public-events/shiphand-space-madness-390 (event page: objectives and NPCs)',
    'https://web.archive.org/web/20250815110929/https://wildstaronline-archive.fandom.com/wiki/Shiphand_Missions (shiphands: 1 to 5 players, scale with the group)',
    'https://web.archive.org/web/20211021025431/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/2015-05-05 (the Foaming Roandoe and Maddened Roanstag pursue players further) and https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded (security cameras cannot be damaged)',
]
TRANSPORT_PAGE = 'https://web.archive.org/web/20170915170635/http://www.jabbithole.com/npcs/transport-to-space-station-venture-28'
EXIT_PAGE = 'https://web.archive.org/web/20200112091235/http://www.jabbithole.com/npcs/leave-space-station-venture-121'
TERO_PAGE = 'https://web.archive.org/web/20170915171254/http://www.jabbithole.com/npcs/captain-tero-28'
b.sources.append('%s and %s (where the transports and the way out stood) and %s (where the captain who sends the players there stood)'
                 % (TRANSPORT_PAGE, EXIT_PAGE, TERO_PAGE))
# The transports in Farside, one per faction: no capture has them, so tools/designed_spawns/generate.py stands them where this says.
for cid, quest, loc, side in ((46003, 8794, 37726, 'Exile, Touchdown Site Bravo'), (51705, 8793, 41069, "Dominion, Sovereign's Landing")):
    b.portals.append({
        'kind': 'open_world_portal', 'label': 'Transport to Space Station Venture (%s)' % side, 'world_id': 1421, 'world_location_id': loc, 'creature_id': cid,
        'instance_portal_id': 60, 'faction': 167 if quest == 8794 else 166, 'quest_id': quest, 'position': wl(loc), 'yaw': 0.0, 'provenance': 'reference',
        'basis': ("Creature2 %d (its description names this world and event 390; CreationTypeEnum 14, InstancePortal 60) (derived); the archived Jabbithole page of the Transport to "
                  "Space Station Venture (%s) has its users' sightings at (4424, -5587) and (3968, -5125), each on the map marker of one of the two quests' step \"Use the transport ship\" "
                  '(quest %d: WorldLocation2 %d), which gives the place (reference); its facing is a guess' % (cid, TRANSPORT_PAGE, quest, loc))})
# The way back: the client's own exit of this world, aboard the shuttle.
EXIT = [-10.0, 5.1, 352.0]
EXIT_BASIS = ('Creature2 46014 "Leave Space Station Venture" (Exit Instance; CreationTypeEnum 14, InstancePortal 62 of type 3 = exit, activate spell 44931 with an effect of type 17) '
              "(derived); the archived Jabbithole page of that name (" + EXIT_PAGE + ") has its users' sighting at (-10, 352), aboard the shuttle 21 m from where players arrive (its Captain Tero, "
              '(-15, 337), is on WorldLocation2 37670 to the metre); the height is that of the shuttle floor at the locations round it (5.1 to 5.2) and the facing is a guess')
b.entrances_extra.append({'kind': 'exit_portal', 'label': 'Leave Space Station Venture (the shuttle)', 'world_id': 2149, 'creature_id': 46014, 'instance_portal_id': 62,
                          'position': EXIT, 'yaw': 180.0, 'provenance': 'reference', 'basis': EXIT_BASIS})

LAB = wl(37993)          # the research lab (the stages of madness), r25
OBS = wl(37705)          # the observation deck (r112)
LIVESTOCK = wl(37709)    # r42
HELMS = wl(37710)        # r114
ENGINEERING = wl(40117)  # r30


def pack(phase, center, kinds, radius, basis, prov='guess', start=0.0):
    c = wl(center) if isinstance(center, int) else center
    for cid, p in zip(kinds, ring(c, radius, len(kinds), start)):
        b.add(phase, cid, p, facing(p, c), basis=basis, prov=prov)


# Phase 0 (the station from the start): the people, the consoles, the datapads.
b.add(0, 45900, wl(37670), 0.0, basis='Objective 1579 "Talk to Captain Tero before leaving the shuttle" (TargetGroup 6342 = Creature2 45900) at WorldLocation2 37670 (derived)', prov='derived')
b.add(0, 45812, wl(37703), 0.0, basis='Objective 1588 "Talk to Major Lee Barmy" (TargetGroup 6358 = Creature2 45812) at WorldLocation2 37703 (derived)', prov='derived')
b.add(0, 45972, wl(37704), 0.0, basis='Objective 1589 "Access the Observation Deck Computer" (TargetGroup 6356 = Creature2 45972) at WorldLocation2 37704 (derived)', prov='derived')
b.add(0, 46092, wl(37708), 0.0, basis='Objective 1592 "Open the Hazmat Storage Closet using the nearby control panel" (TargetGroup 12651 = Creature2 46092 "Security Control Panel") at WorldLocation2 37708 (derived)', prov='derived')
b.add(0, 45981, off(wl(37708), 3.0, 0.0), 0.0, basis='Objective 1656 "Equip a Hazmat Suit from the storage closet in the lab" (Script, TargetGroup 5628, at WorldLocation2 37708) (derived); Creature2 45981 "Hazmat Suit" (Space Madness, "Hazmat Suit Human_M"); beside the control panel is a guess')
b.add(0, 45973, wl(37714), 0.0, basis='Objective 1603 "Use the Engineering Computer to report that the lab is safe" (TargetGroup 6372 = Creature2 45973, completes the event) at WorldLocation2 37714 (derived)', prov='derived')
b.add(0, 46437, wl(37657), 0.0, basis='Objective 1595 "Activate Air Scrubber Controls" (TargetGroup 6371 = Creature2 45861 Main Vent Lever / 46437 Air Scrubber Controls "Waves Starter Object") at WorldLocation2 37657 (derived)', prov='derived')
for k, p in enumerate(ring(OBS, 40.0, 6, 15.0)):
    b.add(0, 45993, p, 0.0, basis='Objective 1596 "Access log files contained on crew Datapads" (6, TargetGroup 6384 = Creature2 45993 "Datapad") at WorldLocation2 37705 (r112) (derived); six on a circle of 40 m round the anchor is a guess')
# The way out, last, so that the ids of the units above stay as they are.
b.add(0, 46014, EXIT, 180.0, basis=EXIT_BASIS, prov='reference', entity_type=14)
# The doors of the way, each on its prop of the map (expedition_door_props.py; issue 3747).
for prop, pos, yaw, where, seen, how in SPACE_MADNESS_DOORS:
    s = b.add(0, SPACE_MADNESS_DOOR, pos, yaw, basis=space_madness_door_basis(prop, where, seen), prov='derived', name='Shiphand Door',
              faction=219, entity_type=4, display=24764)
    s['active_prop_id'] = prop
    if how is True:
        s['open'] = True

# Phase 1 (active:1590): the panicked workers and the nightmares that attack them.
for k, p in enumerate(ring(OBS, 14.0, 8)):
    b.add(1, 46062 if k % 2 == 0 else 46063, p, facing(p, OBS), basis='Objective 1590 "Save Panicked Workers from the nightmares attacking them" (8, at WorldLocation2 37705) (derived); Creature2 46062 / 46063 "Panicked Worker" (Obj 4: derived); eight round the anchor is a guess')
for k, (cid, p) in enumerate(zip([46131] * 4 + [46721] * 2 + [46720] * 2, ring(OBS, 9.0, 8, 22.5))):
    b.add(1, cid, p, facing(p, OBS), basis='Objective 1590: the nightmares that attack them (Creature2 %d "%s", faction 218, level 32: derived); eight among the workers is a guess' % (cid, cname(cid)))

# Phase 6 (active:1593): the livestock; the hallucinating workers who need helms (optional 1594).
LIVE = [45724, 45726, 45727, 45728, 45729, 45724, 45726, 45727, 45729, 45730]
pack(6, LIVESTOCK, LIVE, 18.0, 'Objective 1593 "Kill Hallucinating Livestock" (10, KillEventObjectiveUnit, at WorldLocation2 37709 r42) (derived); Creature2 45724 Hallucinating Cubig / 45726 Maddened Roanstag / 45727 Foaming Roandoe / 45728 Raging Oxianbull / 45729 Violent Oxiancow / 45730 Rampaging Oxian (champion) (faction 218, level 32: derived); ten round the anchor is a guess')
for k, p in enumerate(ring(HELMS, 45.0, 6, 30.0)):
    b.add(6, 45903 if k % 2 == 0 else 45904, p, facing(p, HELMS), basis='Objective 1594 "Give emergency air helms to Hallucinating Workers" (6, optional, TargetGroup 6370 = Creature2 45903 / 45904, at WorldLocation2 37710 r114) (derived); six on a circle of 45 m is a guess')

# -- the event ----------------------------------------------------------------------------------------------------------------
SEQ = [[1579], [1588], [1602], [1589, 1590], [1591], [1592], [1656], [1662], [1593], [1595], [2115], [1603]]
CREDIT = {
    1590: {'kill': [46131, 46721, 46720]},
    1656: {'activate': [45981]},
    1593: {'kill': [45724, 45726, 45727, 45728, 45729, 45730, 69137, 69138, 69139, 69140, 69171, 69172]},
    1594: {'interact': [45903, 45904]},
    1595: {'activate': [45861, 46437]},
}
PHASE_ON = [{'phase': 1, 'on': 'active:1590'}, {'phase': 6, 'on': 'active:1593'}]
b.definition = definition(
    EV, 'Space Madness (shiphand, world 2149)',
    'designed. The 26 objectives with their texts, flags, counts, target groups and WorldLocation2 areas are the client tables (derived); the order (the captain, the major, the airlock, the observation deck and its workers, the lab, the hazmat suit, the waves of the lab, '
    'the livestock, the air scrubbers and their waves, the engineering computer) follows the objective texts and the station\'s geography (the anchors run from the shuttle at z 337 through the airlock at z 270, the deck at z 158, the lab at z 120 and the storage at z 72 '
    'to the livestock at z 232 and engineering at z 322) (guess). The four waves of 1662 are the lab\'s (three waves and the lab event boss) and the six of 2115 the air scrubbers\' (a coloured theme with a boss in the sixth); each wave cleared counts one (the holdouts of the instance document\'s shiphand block). '
    'The veteran-only collect objectives (4709-4711: Creature2 69899-69901, and 4712 that counts them) open with the lab's first three waves (the shiphand block's collects) and are beside the medal. The volatile Rowsdowers (4708) and the duplicate hazmat closet row (4736) are not built; the gold medal needs the helms, the datapads and the 35 minute timer 4705',
    SEQ, CREDIT, PHASE_ON, bonus=[1594, 1596, 4705], hold=[],
    enter=[], counts={1579: 1, 1588: 1, 1589: 1, 1590: 8, 1593: 10, 1662: 4, 2115: 6, 1594: 6, 1596: 6, 1603: 1},
    extra={'beside_medal': [4709, 4710, 4711, 4712], 'advance_with': {'4712': {'4709': 1, '4710': 1, '4711': 1}}})

# -- Level 1+: the waves ---------------------------------------------------------------------------------------------------------
def w(cid, n):
    return {'creature': ids(cid), 'count': n}


LAB_WAVES = [
    [w(46131, 4), w(46720, 2)],                     # wave 1: guess (the Worst-Nightmare rows of the lab)
    [w(46721, 3), w(46124, 2)],                     # wave 2: guess
    [w(46723, 3), w(46722, 3)],                     # wave 3: derived (Creature2 46722 "Lab Wave 3 Smoke Monster", 46723 "Lab Wave 3 Eyeballs")
    [w(46483, 1), w(46186, 4)],                     # the lab event boss and its Beverage Swarm
]
FIRE = [[w(46661, 1), w(46714, 3)], [w(46856, 2), w(46858, 2)], [w(46881, 2), w(46882, 2)], [w(46883, 2), w(46884, 2)], [w(46885, 2), w(46887, 2)], [w(46889, 1)]]
ELECTRIC = [[w(46476, 3)], [w(48098, 2), w(48099, 2)], [w(48101, 2), w(48102, 2)], [w(48103, 2), w(48104, 2)], [w(48105, 2), w(48106, 2)], [w(48107, 1)]]
SHADOW = [[w(46621, 3)], [w(48345, 2), w(48346, 2)], [w(48347, 2), w(48348, 2)], [w(48349, 1), w(48350, 3)], [w(48351, 2), w(48352, 2)], [w(48353, 1)]]

DOOR_RANGE_BASIS = ('. The distance is designed: %g m, looked at four times a second, so that the door has sunk away before a running player '
                    'reaches it (the recordings show it begin at 6 to 8 m)' % SPACE_MADNESS_RANGE)

# Veteran's escaped experiments: (id, stage, Creature2, objective, WorldLocation2, its facing in radians, the stage in words).
EXPERIMENTS = [('slank', 1, 69899, 4709, 49630, -0.827, 'first'), ('rockmite', 2, 69900, 4710, 49631, -0.843, 'second'),
               ('downgrazer', 3, 69901, 4711, 49632, -0.841, 'third')]

b.extra['shiphand'] = {
    'holdouts': [
        {'id': 'lab', 'start': {'event': EV, 'objective': 1662, 'status': 'active'}, 'site': 37993, 'radius': 14.0, 'gap_ms': 4000, 'aggro': True,
         'advance': {'event': EV, 'objective': 1662, 'amount': 1}, 'waves': LAB_WAVES,
         'provenance': 'guess',
         'basis': ('Objective 1662 "Fight off waves of hallucinations as you descend further into madness" counts 4 (derived; at WorldLocation2 37993 r25). The rows hold "Lab Wave 3 Smoke Monster" and "Lab Wave 3 Eyeballs" (Creature2 46722, 46723) and a "Lab Event Boss" '
                   '(Exact Change 3.0, 46483, difficulty 5) (derived): four waves, the last the boss with a Beverage Swarm. Waves 1 and 2 are the "Worst-Nightmare" rows (KLW) of the lab, which of them is ours. Each wave cleared counts one, the next comes 4 s after the one before is dead (guess)')},
        {'id': 'scrubbers', 'start': {'event': EV, 'objective': 2115, 'status': 'active'}, 'site': 40117, 'radius': 16.0, 'gap_ms': 4000, 'aggro': True,
         'advance': {'event': EV, 'objective': 2115, 'amount': 1}, 'variants': [FIRE, ELECTRIC, SHADOW],
         'provenance': 'guess',
         'basis': ('Objective 2115 "Fight off waves of Hallucinations until the air-scrubbing is done" counts 6 (derived; at WorldLocation2 40117 r30) and the rows hold three themes of waves 2 to 6 with a "BOSS" in the sixth: Fire (Scorched Mauler / Struther, Burnt Affliction / Brute, Charred Firefang / Brigand, '
                   'Blazing Succubus / Incubus, Inferno Intensity), Electric (Sparkriden, Shockwing, Sparkcharged, Voltmarked, Thunder Surger) and Shadow (Dark, Drifting and Stampeding Horror, Wretched, Smoldering, Decrepit Atrocity) (derived). One theme is drawn at random when the air scrubbers start '
                   '(the retail rule is not known: the "Some of them have random elements" of the Shiphand Missions page, reference); wave 1 of a theme is not in the rows we can tell apart (Fire Establisher and Blazing Crewmen, Mr. Sparkles, the Websack: guesses); a wave cleared counts one (guess)')},
    ],
    'collects': [
        {'id': i, 'start': {'event': EV, 'objective': 1662, 'status': 'active', 'count': n - 1}, 'difficulty': 'veteran', 'creature': cid, 'at': at, 'yaw': yaw,
         'activate': [{'event': EV, 'objective': 4712}, {'event': EV, 'objective': o}], 'provenance': 'guess',
         'basis': ('Objective %d (ActivateTargetGroup, TargetGroup of Creature2 %d, a part of 4712 "Collect escaped Experiments from the stages of madness", count 3) and the row\'s description "Veteran Collect Phase %d" (derived): veteran only. '
                   'WorldLocation2 %d is one of four places of 1 m in the middle of the lab (49630 to 49633) that no other row names (derived); that the experiments stood there is a guess, and so is that the %s stage is the lab\'s %s wave' % (o, cid, n, at, stage, stage))}
        for i, n, cid, o, at, yaw, stage in EXPERIMENTS],
    'doors': [{'prop': prop, **how, 'provenance': 'reference',
               'basis': 'Recordings of retail, %s: %s%s' % (where, seen, DOOR_RANGE_BASIS if how is SPACE_MADNESS_BY_ITSELF else '')}
              for prop, _pos, _yaw, where, seen, how in SPACE_MADNESS_DOORS if how is not True],
    'provenance': 'guess',
    'basis': 'The lab\'s four waves and the air scrubbers\' six, the doors that open on the way, and veteran\'s escaped experiments; the rest of the mission is the event\'s own (the definition and the phases)',
}

b.encounters = [
    K.boss('inferno_intensity', 'Inferno Intensity', 2115, ids(46889), 'inferno-intensity-121', 'inferno-intensity-121-veteran', level=32, notes='Wave 6 of the fire theme of the air scrubbers.'),
    K.boss('thunder_surger', 'Thunder Surger', 2115, ids(48107), 'thunder-surger-121', 'thunder-surger-121-veteran', level=32, notes='Wave 6 of the electric theme of the air scrubbers.'),
    K.boss('decrepit_atrocity', 'Decrepit Atrocity', 2115, ids(48353), 'decrepit-atrocity-121', 'decrepit-atrocity-121-veteran', level=32, notes='Wave 6 of the shadow theme of the air scrubbers.'),
    K.boss('exact_change', 'Exact Change 3.0', 1662, ids(46483), 'exact-change-30-121', 'exact-change-31-121-veteran', level=32, notes='The lab event boss, a vending machine; the veteran row is "Exact Change 3.1" (Creature2 69204).'),
]

TRASH = [(46721, 'hookfoot-nightmare-121'), (46723, 'eye-nightmare-121'), (46124, 'stinging-nightmare-121'), (46126, 'shocking-nightmare-121'), (46714, 'blazing-crewman-121'),
         (45724, 'hallucinating-cubig-121'), (45726, 'maddened-roanstag-121'), (45727, 'foaming-roandoe-121'), (45728, 'raging-oxianbull-121'), (45729, 'violent-oxiancow-121'),
         (45730, 'rampaging-oxian-121'), (46661, 'fire-establisher-121'), (46186, 'beverage-swarm-121'), (46476, 'sparkling-manifestation-121')]
b.trash = [K.trash('t_%d' % cid, cname(cid), ids(cid), slug, level=32) for cid, slug in TRASH if slug in K.J.ABIL]

b.notes = [
    'Space Madness is a shiphand (renamed expedition by the 2015 Reloaded patch). Matching maps 76 (normal), 83 (veteran), 119 (Prime); entered through the group finder, or !instance enter 2149.',
    'The retail spawn list does not survive; creatures stand on and round the client\'s anchors of the Venture Labs station. The positions are guesses.',
    'Level 1 with the lab\'s and the air scrubbers\' waves one after the other (a Level 2 part); not built: the sanity meter and the hazmat suit\'s protection (Spell4 44759-44761, 45018), the skybox changes, the vents (Fire, Vomit, Magic Vent spells), the showers, Rowsdower explosions (4708), the cameras, the web cocoons and the other flavour.',
]

if __name__ == '__main__':
    b.write()
