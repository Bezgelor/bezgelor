#!/usr/bin/env python3
"""The Gauntlet (shiphand, world 2183, public event 446): Level 1.

    python3 -I tools/research/shiphand_gauntlet.py

Writes apps/bezgelor_data/priv/data/instances/the-gauntlet.json and the event's entry in public_event_expeditions.json
(docs/research/2026-10-13-shiphands.md). The tables give the event's 35 objectives, the anchors of a game-show station (the Suspicious Shuttle, the Proving
Ground, the arenas Swarm Pit, Chamber of Choices, Faction Friction, Charnel Chamber, Brawling Alley, the Main Event, the Safe Zone) and a large cast
(`PE446`, `W2183`, "Arena 2/Type 2", "Type 3", "x5 Horde Fodder Waves"); the archived Jabbithole pages give levels, health and abilities. The arenas the
group fights in, their order and where the packs stood are ours: the tables hold more fights (Rockstar Yeti, the Championator, the Voodoo Kin, the
houndmasters, Pyro and Maniac, Showtime, Brick Braggor, the dance-off, the Splorg trial) than one run uses.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from shiphand_common import *  # noqa: F401,F403
from shiphand_common import Build, definition, wl, facing, ring, off, lerp, ids, N, V, T, VET_OVERRIDE, open_world_portals, cname
import shiphand_kits as K  # noqa: E402
from expedition_door_props import (GAUNTLET_AIRLOCK_BASIS, GAUNTLET_AIRLOCK_DOORS, GAUNTLET_GATE, GAUNTLET_GATE_BASIS,  # noqa: E402
                                   GAUNTLET_GATES, INFESTATION_DOOR)

VET_OVERRIDE.update({48454: 69280, 48458: 69281, 48516: 69302, 48518: 69303, 48519: 69304, 48554: 69305, 48557: 69306, 48558: 69307, 48588: 69309,
                     48589: 69310, 48591: 69311, 48590: 0, 48461: 69237, 48765: 69239, 48793: 69240, 48833: 69241, 48835: 69242, 48842: 69243, 48843: 69244,
                     48844: 69246, 48863: 69247, 48865: 69248, 48866: 69250, 48867: 69251, 48689: 69286, 48695: 69287, 48697: 69288, 48721: 69289, 48723: 69290,
                     48728: 69291, 49209: 69274, 49212: 69275, 49213: 69273, 49214: 69276, 49399: 69277, 48618: 69688})

EV = 446
b = Build('the-gauntlet', 'The Gauntlet', 2183, 'Map/ShiphandGauntlet', EV,
          zones=sorted({r['worldZoneId'] for r in T['WorldLocation2'] if r['worldId'] == 2183 and r['worldZoneId']}),
          matching_maps=[78, 85, 121], level_n=42, level_v=50, entry_level=41,
          level_basis='reference: MatchingGameType 64 "Expeditions - 41+" (derived); the archived Jabbithole pages give the contestants and the Main Event fighters level 42 (Shock King, Slice, Dice, the Handler) and the veteran rows are level 50',
          entrance_wl=38838, entrance_basis='NF world DB Instance/Expedition/Gauntlet.sql: map_entrance (mapId 2183, team 0, WorldLocation2 38838), in the Suspicious Shuttle',
          doc_basis='the 35 PublicEventObjective rows of event 446, WorldLocation2 of world 2183, Creature2, TargetGroup and the archived Jabbithole pages')
b.sources = [
    'http://web.archive.org/web/20140803140311/http://www.jabbithole.com/public-events/shiphand-the-gauntlet-446 (event page: objectives and NPCs)',
    'https://web.archive.org/web/20250815110929/https://wildstaronline-archive.fandom.com/wiki/Shiphand_Missions (shiphands: 1 to 5 players, scale with the group, some have random elements)',
    'https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded (Dance Off prompt 8 s; dying in arenas with a penalty box heals the player before returning)',
]
b.portals = open_world_portals({49827}, 'the "Nightflare Ladder" door ("Transport to Gauntlet") of the Malgrave quest')

PG = wl(38925)             # the Proving Ground (r30)
PG_ARRIVAL = 38910
SWARM = wl(39001)
CHOICES = wl(39559)
FRICTION = wl(38893)
MAIN = wl(39109)
SAFE = wl(39166)
ALLEY = wl(39287)


def pack(phase, center, kinds, radius, basis, prov='guess', start=0.0, faction=None):
    c = wl(center) if isinstance(center, int) else center
    for cid, p in zip(kinds, ring(c, radius, len(kinds), start)):
        b.add(phase, cid, p, facing(p, c), basis=basis, prov=prov, faction=faction)


# Phase 0: Pilot Taboro, the judges, the golden skulls, the contestants in trouble.
b.add(0, 48580, wl(38922), 0.0, basis='Objective 1821 "Speak to Pilot Taboro in the shuttle" (TargetGroup 6818 = Creature2 48580) at WorldLocation2 38922 (derived)', prov='derived')
b.add(0, 48945, off(SAFE, -3.0, 0.0), 0.0, basis='Objective 1914 "Talk to Judge Kain before leaving the Gauntlet" (TargetGroup 6898 = Creature2 48945, completes the event) at WorldLocation2 39166 (derived)', prov='derived')
b.add(0, 48950, off(SAFE, 3.0, 0.0), 0.0, basis='Objective 1915 "Talk to Agent Lex before leaving the Gauntlet" (TargetGroup 6899 = Creature2 48950, completes the event) at WorldLocation2 39166 (derived)', prov='derived')
SKULLS = [39342, 39343, 39344, 39345, 39877, 39900, 39901, 39902, 39903, 38837]
for a in SKULLS:
    b.add(0, 49375, wl(a), 0.0, basis='Objective 1957 "Jump to collect Golden Skulls hidden all over the ship" (10, optional, Creature2 49375 "Golden Skull") (derived); one on each of ten unreferenced anchors of the Chamber of Choices, Brawling Alley and the Proving Ground is a guess')
for k, (cid, p) in enumerate(zip([49220, 49221, 49222], ring(ALLEY, 12.0, 3, 30.0))):
    b.add(0, cid, p, facing(p, ALLEY), basis='Objective 1951 "Save Gauntlet Contestants from the Darkspur" (3, optional, at WorldLocation2 39287 r34) (derived); Creature2 %d "Gauntlet Contestant" (faction 1132, level 42 to 50: derived); three in Brawling Alley is a guess' % cid)
pack(0, ALLEY, [49212, 49214, 49213, 49209, 49399, 49209], 20.0, 'Objective 1951: the Darkspur who attack the contestants: Creature2 49212 Enforcer / 49214 Heavy / 49213 Commando / 49209 Bandit / 49399 Chompacabra (faction 218, level 42: derived); six round the alley is a guess', start=45.0)

# Phase 1 (succeeded:1818, everyone in the shuttle's airlock): the Proving Ground (the group is taken there): the Bash Brothers.
pack(1, PG, [48454, 48458], 10.0, 'Objective 1822 "Kill the Bash Brothers" (2) (derived); Creature2 48454 Exile Battlebot / 48458 Dominion Battlebot "Bash Brother" (faction 218, level 42: derived); two in the Proving Ground is a guess')
# Phase 2 (active:1837): the electrified room's door locks.
for k, (cid, a) in enumerate(zip([48682, 48683, 48684], [38977, 38980, 38981])):
    b.add(2, cid, wl(a), 0.0, basis='Objective 1837 "Activate Switches to escape the electrified room" (3, TargetGroup 6831 = Creature2 48682 / 48683 / 48684 "Door Lock") (derived); one at each of the two unreferenced anchors of the Generator Room (38977, 38980; zone 2618, a part of the Proving Ground; the map has a control panel at each) and at the one beside the gate out (38981, 4 m from it), in this order, is a guess (three anchors with neighboring ids, three locks)')
# Phase 3 (active:1834): the Handler and his pets.
pack(3, PG, [48516, 48518, 48519], 12.0, 'Objective 1834 "Kill The Handler and his pets" (3) (derived); Creature2 48516 The Handler / 48518 Chompers / 48519 Spud (level 42: derived); in the Proving Ground is a guess. Designed: hostile (faction 218, as the mission\'s other foes; their rows have 219, which stands by until it is attacked), so that they come at the group as their step begins', faction=218)
# Phase 4 (active:1854): the Swarm Pit: three waves of five Arena-Frenzied creatures, each led by one of the first three kinds.
WAVES = [[48461, 48833, 48835, 48842, 48843], [48765, 48844, 48863, 48865, 48866], [48793, 48867, 48833, 48835, 48842]]
for k, wave in enumerate(WAVES):
    pack(4, SWARM, wave, 6.0 + 2.0 * k, 'Objective 1854 "Survive the first Arena and its waves of awful creatures" (3, at WorldLocation2 39001 r9) (derived); the "x5 Horde Fodder Waves": Creature2 48461 Chomper, 48765 Shocker, 48793 Moodie, 48833 Skitterbot, 48835 Scurrier, 48842 Razortail, 48843 Peeper, 48844 Skeech, 48863 Arachnid, 48865 Spikehorde, 48866 Stumpkin, 48867 Vulcarrion (faction 218, level 41-42: derived); three waves of five, each led by one kind, all at once, is a guess', start=72.0 * k)
# Phase 5 (active:1977): the Chamber of Choices: the five products to endorse.
for cid, a in zip([49218, 49429, 49486, 49536, 49573], [39238, 39239, 39342, 39343, 39344]):
    b.add(5, cid, wl(a), 0.0, basis='Objective 2001 "Choose a Sponsored Product to endorse" (optional, TargetGroup 7038 = Creature2 49218 / 49429 / 49486 / 49536 / 49573 "Endorse ...", at the Chamber of Choices) (derived); one on each of five unreferenced anchors is a guess')
# Phase 6 (active:1835): Faction Friction: the opposing faction's trio (both trios are put out; killing three counts).
pack(6, FRICTION, [48689, 48695, 48697], 9.0, 'Objective 1835 "Kill the opposing faction\'s team" (3) (derived); the Dominion trio: Creature2 48689 Pistolier Jakra / 48695 Deathblade Vytene / 48697 Nightstalker Accia ("Arena 2 Type 3", faction 218, level 42: derived); the retail arena put out the trio opposed to the player\'s faction, here both do (guess)')
pack(6, FRICTION, [48721, 48723, 48728], 9.0, 'Objective 1835: the Exile trio: Creature2 48721 Gunslinger Zynri / 48723 Skullcrusher Panzox / 48728 Shadowblade Ivan ("Arena 2 Type 3", faction 218, level 42: derived)', start=60.0)
# Phases 7 to 9 (active:1869, 1871, 1874): the Main Event's three rounds.
b.add(7, 48588, off(MAIN, 0.0, -14.0), facing(off(MAIN, 0.0, -14.0), MAIN), basis='Objective 1869 "Defeat the Goon Squad" (3, TargetGroup 6863 = Creature2 48588 "Bonebreaker" Zoragg / 48589 Fist / 48591 Goonbot) in the Main Event (WorldLocation2 39109) (derived)', prov='derived', role='miniboss', encounter='zoragg')
for cid, p in zip([48589, 48591, 48590], ring(off(MAIN, 0.0, -14.0), 6.0, 3)):
    b.add(7, cid, p, facing(p, MAIN), basis='Objective 1869: the Goon Squad (Creature2 %d "%s", faction 219, level 42: derived); round their leader is a guess' % (cid, cname(cid)))
b.add(8, 48557, off(MAIN, -8.0, -12.0), facing(off(MAIN, -8.0, -12.0), MAIN), basis='Objective 1871 "Defeat Slice and Dice" (2, TargetGroup 6865 = Creature2 48557 Slice / 48558 Dice) in the Main Event (derived)', prov='derived', role='miniboss', encounter='slice')
b.add(8, 48558, off(MAIN, 8.0, -12.0), facing(off(MAIN, 8.0, -12.0), MAIN), basis='Objective 1871 "Defeat Slice and Dice": Dice, Creature2 48558 (derived)', prov='derived', role='miniboss', encounter='dice')
b.add(9, 48554, off(MAIN, 0.0, -14.0), facing(off(MAIN, 0.0, -14.0), MAIN), basis='Objective 1874 "Defeat the Shock King" (TargetGroup 6867 = Creature2 48554, difficulty 5, level 42) in the Main Event (derived)', prov='derived', role='boss', encounter='shock_king')

# The shuttle's airlock door and the arena ship's gates (issue 2720): a door unit bound to each prop, open from the start.
for doors, cid, name, display, basis in ((GAUNTLET_AIRLOCK_DOORS, INFESTATION_DOOR, 'Shuttle Airlock Door', 24764, GAUNTLET_AIRLOCK_BASIS),
                                         (GAUNTLET_GATES, GAUNTLET_GATE, 'Fence Gate', 28548, GAUNTLET_GATE_BASIS)):
    for prop, pos, yaw in doors:
        s = b.add(0, cid, pos, yaw, basis=basis % (prop >> 32), prov='derived', name=name, faction=219, entity_type=4, display=display)
        s['active_prop_id'] = prop
        s['open'] = True

# -- the event ------------------------------------------------------------------------------------------------------------------
# 1821 (talk to Pilot Taboro) comes first and 1818 (everyone into the shuttle's airlock, WorldLocation2 38909) second: 1821 carries the
# client's start flag (PublicEventObjective flags 0x1, which the first objective of most events carries and BezgelorWorld.PublicEvent
# opens at the start), 1818 does not (derived flags; that the airlock follows the talk is inferred).
SEQ = [[1821], [1818], [1819], [1822], [1837], [1834], [1842], [1854], [1977], [1857], [1835], [1858], [1869], [1871], [1874], [1914, 1915]]
CREDIT = {
    1822: {'kill': [48454, 48458, 69280, 69281]},
    1834: {'kill': [48516, 48518, 48519, 69302, 69303, 69304]},
    1854: {'kill': [48461, 48765, 48793, 69237, 69239, 69240]},
    1835: {'kill': [48689, 48695, 48697, 48721, 48723, 48728, 69286, 69287, 69288, 69289, 69290, 69291]},
    1951: {'kill': [49212, 49214, 49213, 69273, 69275, 69276]},  # (with their veteran rows)
    1957: {'activate': [49375]},
    1914: {'interact': [48945]},
    1915: {'interact': [48950]},
}
PHASE_ON = [{'phase': 1, 'on': 'succeeded:1818'}, {'phase': 2, 'on': 'active:1837'}, {'phase': 3, 'on': 'active:1834'}, {'phase': 4, 'on': 'active:1854'},
            {'phase': 5, 'on': 'active:1977'}, {'phase': 6, 'on': 'active:1835'}, {'phase': 7, 'on': 'active:1869'}, {'phase': 8, 'on': 'active:1871'}, {'phase': 9, 'on': 'active:1874'}]
b.definition = definition(
    EV, 'The Gauntlet (shiphand, world 2183)',
    'designed. The 35 objectives with their texts, flags, counts, target groups and WorldLocation2 areas are the client tables (derived); the retail run chose among arenas and fights (the tables hold the Rockstar Yeti, the Championator, the Voodoo Kin, the houndmasters, Pyro and Maniac, Showtime, '
    'the Charnel Chamber, Brick Braggor\'s final fight, the Splorg trial, the dance-off, the score tokens and the penalty boxes), a run here is the Proving Ground, the Swarm Pit, the Chamber of Choices, Faction Friction and the Main Event with three rounds (Goon Squad, Slice and Dice, the Shock King), '
    'then the Safe Zone (guess). The run opens with 1821 (talk to Pilot Taboro, the client\'s start flag 0x1) and then 1818 (everyone into the shuttle\'s airlock), whose success takes the group to the Proving Ground (derived flags; the order inferred). 1914 and 1915 carry the completes-the-event flag; "Brick" Braggor (an announcer in the normal rows, the final boss of the veteran fight 4671) is not built. The gold medal needs the rescued contestants, the ten golden skulls, an endorsement and the 20 minute timer 4707',
    SEQ, CREDIT, PHASE_ON, bonus=[1951, 1957, 2001, 4707], hold=[],
    enter=[1819], counts={1821: 1, 1819: 1, 1822: 2, 1834: 3, 1854: 3, 1835: 3, 1869: 3, 1871: 2, 1874: 1, 1951: 3, 1957: 10, 1914: 1, 1915: 1},
    extra={})

# -- the encounters -------------------------------------------------------------------------------------------------------------
b.encounters = [
    K.boss('shock_king', 'Shock King', 1874, ids(48554), 'shock-king-134', 'shock-king-134-veteran', level=42, notes='The Main Event\'s last round: a Pell showman.'),
    K.boss('slice', 'Slice', 1871, ids(48557), 'slice-134', 'slice-134-veteran', level=42, role='miniboss', notes='Half of Slice and Dice (Dreg Berserkers).'),
    K.boss('dice', 'Dice', 1871, ids(48558), 'dice-134', 'dice-134-veteran', level=42, role='miniboss', notes='Half of Slice and Dice.'),
    K.boss('zoragg', '"Bonebreaker" Zoragg', 1869, ids(48588), 'bonebreaker-zoragg-134', None, level=42, role='miniboss', notes='The Goon Squad\'s leader.'),
]
TRASH = [(48454, 'bash-brother-134'), (48516, 'the-handler-134'), (48518, 'chompers-134'), (48519, 'spud-134'), (48589, 'fist-134'), (48591, 'goonbot-134'),
         (48689, 'pistolier-jakra-134'), (48695, 'deathblade-vytene-134'), (48697, 'nightstalker-accia-134'), (48721, 'gunslinger-zynri-134'), (48723, 'skullcrusher-panzox-134'),
         (48728, 'shadowblade-ivan-134'), (49209, 'darkspur-bandit-134'), (49212, 'darkspur-enforcer-134'), (49213, 'darkspur-commando-134'), (49214, 'darkspur-heavy-134')]
b.trash = [K.trash('t_%d' % cid, cname(cid), ids(cid), slug, level=42) for cid, slug in TRASH if slug in K.J.ABIL]

b.notes = [
    'The Gauntlet is a shiphand (renamed expedition by the 2015 Reloaded patch). Matching maps 78 (normal), 85 (veteran), 121 (Prime); entered through the group finder, the Nightflare Ladder door of the Malgrave quest, or !instance enter 2183.',
    'The shuttle (x 537, z -506) and the Proving Ground (x -1007, z 1184) are far apart: the group is taken to the Proving Ground once Pilot Taboro has been spoken to and everyone stands in the shuttle\'s airlock (objective 1818, WorldLocation2 38909) (designed; the retail flight is a cinematic).',
    'Not built: the penalty boxes, the dance-off (Spell4 48026, 48042, 48052, 48535), the Splorg trial (1967), the score tokens (1974, 4670), the electric beams and hazards, the cameras and poses, the Charnel Chamber, the other Main Event fights, Brick Braggor and his pet Splorg (veteran), the opposing-faction choice.',
]

b.extra['shiphand'] = {
    'teleports': {'1': 38910},
    'phase_engages': {'3': {'at': 38925, 'range': 30.0}},
    'phase_engages_basis': 'Phase 3 (The Handler and his pets, step 1834): they go for the nearest player in the Proving Ground (WorldLocation2 38925, radius 30: derived) as the step begins. By its own notice a creature leaves a player four levels above it alone, and the mission is open to every level from 41, so without this they would stand by for most groups (designed)',
    'provenance': 'guess',
    'basis': ('The Suspicious Shuttle (x 537, z -506) and the Proving Ground (x -1007, z 1184) are far apart in the map (derived: WorldLocation2 38838 and 38910); the 2014-07-31 patch notes say "Players are now teleported to the start of the gauntlet, instead being pushed there" (reference: '
              'http://web.archive.org/web/20150325043451/http://dulfy.net/2014/07/31/wildstar-drop-2-sabotage-patch-notes): speaking to Pilot Taboro (1821) and then gathering in the shuttle\'s airlock (1818) takes the group to WorldLocation2 38910 (phase 1)'),
}


if __name__ == '__main__':
    b.write()
