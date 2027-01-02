#!/usr/bin/env python3
"""Infestation (shiphand, world 1232, public event 95): Level 1.

    python3 -I tools/research/shiphand_infestation.py

Writes apps/bezgelor_data/priv/data/instances/infestation.json and the event's entry in public_event_expeditions.json
(docs/research/2026-10-13-shiphands.md). The tables give the event's 12 objectives, the creatures (`W1232`, `Shiphand Infestation`) and the 66
anchors of the Blue Sparrow (the players' ship) and the X-82 Cargo Ship (Cargo Dock, Cargo Bay, Medical Hallway, Medical Bay); the archived Jabbithole
pages give levels, health and abilities. Where each creature stood and the order of the first steps are ours.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from shiphand_common import *  # noqa: F401,F403
from shiphand_common import Build, definition, wl, facing, ring, off, lerp, ids, N, V, T, VET_OVERRIDE, open_world_portals
import shiphand_kits as K  # noqa: E402
from expedition_door_props import INFESTATION_DOORS, INFESTATION_DOOR  # noqa: E402

VET_OVERRIDE.update({22669: 69018, 26833: 69019, 36505: 69020, 36506: 69021, 53820: 69023, 36852: 69089, 41722: 69022, 22670: 0, 23837: 0})

EV = 95
b = Build('infestation', 'Infestation', 1232, 'Map/ShiphandInfestation', EV,
          zones=sorted({r['worldZoneId'] for r in T['WorldLocation2'] if r['worldId'] == 1232 and r['worldZoneId']}),
          matching_maps=[74, 81, 117], level_n=20, level_v=50, entry_level=19,
          level_basis='reference: MatchingGameType 60 "Expeditions - 19+" (derived); the archived Jabbithole pages give the creatures levels 19 to 21 (Cyclopean Parasite level 21, '
                      'Lumbering Parasite 20-21, Contaminated Shiphand 19) and the veteran rows are level 50',
          entrance_wl=49654, entrance_basis='NF world DB Instance/Expedition/Infestation.sql: map_entrance (mapId 1232, team 0, WorldLocation2 15568 "or maybe 49654"); 15568 is not in the client table of this world, 49654 is (0, -499.9, 11.5) on the Blue Sparrow',
          doc_basis='the 12 PublicEventObjective rows of event 95, WorldLocation2 of world 1232, Creature2, TargetGroup and the archived Jabbithole pages')
b.sources = [
    'http://web.archive.org/web/20140804035723/http://www.jabbithole.com/public-events/shiphand-infestation-95 (event page: objectives and NPCs)',
    'https://web.archive.org/web/20250815110929/https://wildstaronline-archive.fandom.com/wiki/Shiphand_Missions (shiphands: 1 to 5 players, 15 to 45 minutes, scale with the group)',
    'https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded (the final medbay holdout boss of the veteran version always spawns)',
]
b.portals = open_world_portals({22988, 36831}, 'the doors "Transport to Blue Sparrow" of the Galeras and Auroria quests')

# -- places -------------------------------------------------------------------------------------------------------------------
CONTAINERS = [29049, 29082, 29086, 29088, 29089, 29091]   # Cargo Bay
BREACHES = [33169, 49449, 33173, 49450, 33167, 33168]     # the Cargo Dock and the near end of the Cargo Bay
BAY = wl(49445)                                       # Cargo Bay centre (r53)
HALL = [16461, 33171, 49418, 45841, 49451, 33166]     # Medical Hallway
MEDBAY = [29168, 32901, 49452, 49507, 49512, 49513, 49514, 49534, 49535, 49804]
HOLDOUT = wl(16400)
BOSS_AT = (0.58, -499.98, 32.55)                      # measured in the client by a community tester (retail); the Jabbithole sightings' median was 0/-499/46.5

# Retail places from the archived Jabbithole sightings (zone 21, world 1232; D:/.../jh-infestation.json): x, y, z as recorded.
JH_CONTAINERS = [(-22.0, -515.0, 131.0), (-88.0, -497.0, 101.0), (-89.0, -494.0, 134.0), (-120.0, -498.0, 180.0), (13.0, -497.0, 138.0), (-11.0, -497.0, 113.0)]
JH_SUPPLIES = (-78.0, -525.0, 51.0)
JH_BASIS = 'Jabbithole sighting (archived database, zone 21 "Shiphand: Infestation", world 1232) (reference)'


def pack(phase, anchor, kinds, radius, basis, prov='guess'):
    center = wl(anchor) if isinstance(anchor, int) else anchor
    for cid, p in zip(kinds, ring(center, radius, len(kinds))):
        b.add(phase, cid, p, facing(p, center), basis=basis, prov=prov)


# Phase 0 (the Blue Sparrow and the cargo bay).
# The vents come with their step, open (a community tester on retail): phase 7, when 228 opens. Each is an entry of the
# checklist objective 228 (QuestChecklistIdx 0 to 2): the client draws a vent open while 228 is active and its bit is clear
# (Creature2 22493 prerequisiteIdAnimState 7393: PublicEventObjectiveObject 228 NotEqual, PublicEventObjective 228 Active).
# Measured in the client by a community tester (x y z yaw), with what comes in beside each vent (retail).
# Creature2 22493's model is the map's own hinged vent (Creature2DisplayInfo 24987 = PRP_Vent_Hinged_Shiphand_000.m3), which the
# map places as area props 1070943, 1070942 and 1070941 on these spots, shut: a vent unit is bound to its prop by ActivePropId
# (as the doors are), or the shut prop stays drawn over it. The place and facing are the prop's (the area file: a rotation about
# the vertical of 2 * atan2(qy, qw)); what comes in beside each vent was measured in the client by a community tester.
VENT_PLACES = [(1070943, (-5.154, -500.0, 30.836), 58.75, (-5.17, -498.87, 30.57), [36505] * 4),
               (1070942, (11.230, -500.0, 67.815), -112.39, (10.58, -498.92, 67.77), [36506] * 2),
               (1070941, (-10.986, -500.0, 78.821), 121.62, (-11.09, -498.92, 78.27), [36505] * 4)]
VENTS = [p for _, p, _, _, _ in VENT_PLACES]
for k, (prop, p, yaw, measured, guards) in enumerate(VENT_PLACES):
    v = b.add(7, 22493, p, yaw, basis='Objective 228 "Close the ship vents on the Blue Sparrow" (3, TargetGroup 2324 = Creature2 22493 "Vent") (derived); on area prop %d, the map\'s hinged vent of the same model (derived: the client\'s area files), where a community tester measured it in the client (reference); checklist entry %d (designed)' % (prop, k), prov='derived')
    v['quest_checklist_idx'] = k
    v['active_prop_id'] = prop
    # (created open: StandState 4, State1, as a door the client opens; the map's prop and a unit in StandState 3 are shut, a
    # community tester saw them shut in the client)
    v['stand_state'] = 4
# What comes in beside each vent is Scripts.InfestationShip's: a group mixed at random of Lashing Horrors and Scuttling
# Shredders, never more than two shredders (a community tester on retail: https://youtu.be/TlsLQkC2tno?t=177).
for p in JH_CONTAINERS:
    b.add(0, 69877, p, 0.0, basis='Objective 4699 "Tag valuable cargo scattered around the ship" (6, TargetGroup 12593 = Creature2 69877 "Cargo Container") (derived); the place is a ' + JH_BASIS, prov='reference')
# The ship's three doors: Map/ShiphandInfestation places PRP_Shiphand_Door_000.m3 as area props 1070889 (the Blue Sparrow's
# airlock to the cargo ship), 2209465 (Cargo Bay to the Medical Hallway) and 1070904 (the hallway to the Medical Bay) (derived:
# the client's area files). Creature2 22494 "Shiphand Door - W1232 - Shiphand Infestation - Door" (CreationTypeEnum 4, display
# group 27351 = display 24764, the model of the door) is bound to each by ActivePropId and keeps it shut until it is opened:
# Scripts.InfestationDoors opens the airlock when the vents are closed (a community tester on retail: "it opens by itself"),
# the other two when the hull breaches are sealed (guess).
# The places are the props' (expedition_door_props.py INFESTATION_DOORS, which its --check holds against the map).
DOOR_WAYS = {1070889: 'the airlock from the Blue Sparrow to the cargo ship', 2209465: 'from the Cargo Bay to the Medical Hallway',
             1070904: 'from the Medical Hallway to the Medical Bay'}
for prop, p, yaw in INFESTATION_DOORS:
    d = b.add(0, INFESTATION_DOOR, p, 0.0, basis='Creature2 22494 "Shiphand Door - W1232" bound to area prop %d (PRP_Shiphand_Door_000.m3, identity rotation), %s (derived: the client\'s area files); shut until Scripts.InfestationDoors opens it' % (prop, DOOR_WAYS[prop]),
              prov='derived', entity_type=4, display=24764)
    d['active_prop_id'] = prop
# The journals (Datacube volumes 145-147 by their Creature2 rows: derived), at their Jabbithole sightings (reference): Captain
# Lairdell's Log (22780, four entries, four places), the Shipping Manifest Cassette (41188) and the Medical Log (41190).
# The four Captain Lairdell's Log objects are one Creature2 for the four entries of DatacubeVolume 145 (Datacube 404-407):
# the spawn's quest_checklist_idx says which entry an object opens (Lore.Datacubes). Which place holds which entry is a
# guess: the entries in the order a group passes the places.
JOURNALS = [(22780, (12.0, -498.0, 79.0), 0), (22780, (-13.0, -496.0, 120.0), 1), (22780, (-95.0, -492.0, 140.0), 2),
            (22780, (-41.0, -512.0, 146.0), 3), (41188, (-73.0, -495.0, 103.0), None), (41190, (-23.5, -524.35, 34.0), None)]
for cid, p, entry in JOURNALS:
    j = b.add(0, cid, p, 0.0, basis='Creature2 %d (W1232 journal object, activate 1817, Datacube volume) (derived); the place is a %s' % (cid, JH_BASIS), prov='reference')
    if entry is not None:
        j['quest_checklist_idx'] = entry
    # The Medical Log stood upright in the air at its archived spot; tipped by roll -90 degrees it lies flat on the desk
    # (placed in the client by a community tester with /c place).
    if cid == 41190:
        j['roll'] = -90.0
        j['keep_height'] = True
# Ensign Bardlet (Creature2 22686 "W1232 - Ensign Bartlett"), hiding in the Medical Bay at his Jabbithole sighting (reference): he
# speaks when a player comes near and is killed by a Lumbering Parasite when they come (Scripts.InfestationShip; a community
# tester on retail).
bard = b.add(0, 22686, (-34.0, -522.0, 57.0), 0.0, basis='Creature2 22686 "Ensign Bardlet" (W1232) (derived); the place is a ' + JH_BASIS, prov='reference')
bard['faction1'] = bard['faction2'] = 219
# The way out: Creature2 22806 "Return to Nexus - W1232 Shiphand Infestation - Instance Exit" (InstancePortal 8, an exit) on the
# Blue Sparrow, where a corpse (WorldLocation2 33170) was guessed before (a community tester on retail, measured in the client:
# 4.49 -500.00 -12.24 yaw 98.25; the panel 2 m above the floor, 0.4 m east and 0.8 m back from its face, as the tester placed it).
ext = b.add(0, 22806, (5.68, -498.0, -12.35), 98.25, basis='Creature2 22806 "Return to Nexus" (W1232 instance exit, InstancePortal 8 type 3, activate 29644) (derived); the place is measured in the client by a community tester on retail', prov='reference', entity_type=14)
ext['keep_height'] = True
# Captain Tolben (Creature2 71764 "W1232 - Q10127 - Quest Giver - Captain Tolben", gives and takes quest 10127) stands next to the
# start on the Blue Sparrow, where a corpse (WorldLocation2 50724) was guessed before (a community tester on retail, measured in
# the client: 4.27 -499.99 13.61 yaw 55.83).
tolben = b.add(0, 71764, (4.27, -499.99, 13.61), 55.83, basis='Creature2 71764 "Captain Tolben" (W1232, quest giver of 10127); the place is measured in the client by a community tester on retail', prov='reference')
tolben['faction1'] = tolben['faction2'] = 219

# The hull breaches (1007) and the shiphands they pull out (1006), the dock vent, Captain Tolben's warning and the medbay
# door's panel are Scripts.InfestationShip's. The cargo bay's packs, measured in the client by a community tester (retail):
# four Scuttling Shredders, two Shredders with a Lashing Horror (and a patrol of the same three, Scripts.InfestationShip).
pack(0, (-126.50, -510.21, 137.88), [36505] * 4, 2.5, 'Creature2 36505 "Scuttling Shredder" (faction 218: derived): four in the Cargo Bay (a community tester on retail: the place, reference); in a ring of 2.5 m (guess)', prov='reference')
pack(0, (-132.34, -510.26, 106.77), [36505, 36505, 36506], 2.5, 'Creature2 36505 "Scuttling Shredder" and 36506 "Lashing Horror" (faction 218: derived): two and one in the Cargo Bay (a community tester on retail: the place, reference); in a ring of 2.5 m (guess)', prov='reference')
# The panel that opens the door to the Medical Bay (a community tester on retail: "it needs a panel, as on Outpost M-13"):
# Creature2 22662 "Control Panel - W1232" (the model of M-13's Door Controls, 41221). Placed as M-13's controls stand by their
# gate (area prop 2502137, turned -26.1 degrees: the controls 4.98 m to one side, 2.49 m out from it and 2.43 m up), turned to
# the hallway side of this door (area prop 1070904, not turned); the archived Jabbithole sighting of the panel (-28 -521 88)
# agrees within 1.5 m (reference); moved 0.5 m east and 0.4 m north where a community tester saw it in the client. Kept at that
# height: it hangs on the wall.
pnl = b.add(0, 22662, (-28.65, -520.41, 88.66), 158.4, basis='Creature2 22662 "Control Panel - W1232 - Quest NPC" (activate spell 1817, 2 s) (derived); by the door to the Medical Bay at the distances of Outpost M-13\'s Door Controls from their gate (a community tester; derived from the two maps\' area props), the Jabbithole sighting agrees within 1.5 m (reference); Scripts.InfestationShip opens the door', prov='reference')
pnl['keep_height'] = True
# A second panel inside the Medical Bay, so a player shut in can open the door again (a community tester: "build one at
# -39.85 -522.53 83.25, at the same height and depth as the panel outside, turned round"): the outside panel stands 2.06 m out
# from the door (area prop 1070904, z 86.6) and 2.4 m above the deck, so this one stands 2.06 m in from it, at that height,
# facing the other way.
pnl2 = b.add(0, 22662, (-39.85, -520.41, 84.54), 158.4 - 180.0, basis='Creature2 22662 "Control Panel - W1232 - Quest NPC" (derived); the inside panel of the Medical Bay door: placed by a community tester in the client (x), mirrored from the outside panel through the door (height and distance from the door, turned 180 degrees) (designed); Scripts.InfestationShip opens the door', prov='reference')
pnl2['keep_height'] = True

# The six Lumbering Parasites of 229 come seven seconds after the medical supplies, at places measured on retail: Scripts.InfestationShip.

# Phase 3 (active:230): the medical supplies in the hallway, the contaminated shiphands.
# Where a community tester measured it in the client (retail shows it there, 4 m from the archived Jabbithole sighting, on the
# floor beside the map's own crate), kept at that height.
sup = b.add(0, 22489, (-81.64, -525.28, 46.19), 183.2, basis='Objective 230 "Find Medical Supplies aboard the X-82 Cargo Ship" (TargetGroup 2323 = Creature2 22489 "Medical Supplies") (derived); there from the start (the client lets it be used only while 230 is active and 4698 is not: prerequisite 7404, derived); in the Medical Bay where a community tester measured it in the client (the archived Jabbithole sighting -78 -525 51 is 4 m off)', prov='reference')
sup['keep_height'] = True
# The contaminated shiphands stand on the way back, in the Cargo Bay and the Cargo Dock: the five places of the archived
# Jabbithole sightings (Contaminated Shiphand, level 19, faction 843); 231 counts four of them.
JH_CONTAMINATED = [(-33.0, -515.0, 139.0), (-100.0, -512.0, 147.0), (-53.0, -514.0, 146.0), (-71.0, -497.0, 114.0), (3.0, -497.0, 111.0)]
for p in JH_CONTAMINATED:
    b.add(3, 23837, p, 0.0, basis='Objective 231 "Use medicine to heal Contaminated Shiphands" (derived; Exterminate, optional, 4); Creature2 23837 "Contaminated Shiphand" (faction 843, level 19: derived); when healing them opens (231, after the medical supplies: a community tester on retail); the place is a ' + JH_BASIS, prov='reference')

# The Medical Bay holds no pack (a community tester on retail).

# Phase 5 (active:4698): the attack on the medical bay.
b.add(5, 69871, off(HOLDOUT, 0.0, 8.0), facing(off(HOLDOUT, 0.0, 8.0), HOLDOUT), basis='Objective 4698 "Defeat the attack on medbay" (TargetGroup 12905 = Creature2 69871 "Lashing Fiend (Veteran) - Infestation Shiphand Holdout", at WorldLocation2 16400 r25) (derived); '
      'the tables hold only the veteran fiend and veteran "Lashing Spawn" (69870): the normal version has none, so the normal mission uses three Lashing Terrors as the attack (designed, guess)',
      prov='derived', role='boss', encounter='lashing_fiend', vet=69871)
b.spawns[-1]['creature_id'] = {'normal': 53820, 'veteran': 69871}
pack(5, HOLDOUT, [69870] * 5, 7.0, 'Creature2 69870 "Lashing Spawn (Veteran) - Infestation Shiphand Holdout" (faction 218, level 50: derived): the fiend\'s wave; the normal mission uses Lashing Terrors', prov='guess')
for s in b.spawns[-5:]:
    s['creature_id'] = {'normal': 53820, 'veteran': 69870}

# Phase 6 (active:1500): the Cyclopean Parasite.
b.add(6, 26833, BOSS_AT, 178.75, basis='Objective 1500 "Kill the Cyclopean Parasite aboard the X-82 Cargo Ship" (Exterminate, flags 0x2000020; Creature2 26833, faction 845, level 21, difficulty 5: derived); on the Blue Sparrow by the entrance, where a community tester placed it in the client (retail; the 166 Jabbithole sightings lie around it) and "grab the medical supplies and make your way back to the entrance" (reference: https://wildstar.fandom.com/wiki/Infestation)',
      prov='derived', role='boss', encounter='cyclopean_parasite')

# -- the event ----------------------------------------------------------------------------------------------------------------
# Retail (a community tester): proceed, the vents, find the Medical Bay (the hull breaches, 1007 with the optional rescue 1006, come
# in on the way: Scripts.InfestationShip), the medical supplies, then healing the contaminated shiphands (optional) with the
# Lumbering Parasites and the Cyclopean Parasite on the way back to the entrance. The attack on the medbay (4698) and the cargo
# (4699) are the veteran mission's (a community tester; 4698's target group holds only the veteran fiend): Scripts.InfestationShip
# activates them on veteran, and 4698 does not hold up the end (not_required).
SEQ = [[1005], [228], [1438], [230], [231, 229, 1500]]
CREDIT = {
    229: {'kill': [22669, 41722, 69018, 69022]},
    1500: {'kill': [26833, 69019]},
    4698: {'kill': [53820, 69871]},
    # 231 counts the shiphands healed with Administering Medicine (Spell4 29487): Scripts.InfestationShip advances it.
}
PHASE_ON = [{'phase': 7, 'on': 'active:228'}, {'phase': 3, 'on': 'active:231'},
            {'phase': 5, 'on': 'active:4698'}, {'phase': 6, 'on': 'active:1500'}]
b.definition = definition(
    EV, 'Infestation (shiphand, world 1232)',
    'designed. The 12 objectives with their texts, flags, counts, target groups and WorldLocation2 areas are the client tables (derived); no objective carries the completes-the-event flag, so the event ends when every main objective has succeeded '
    '(the rule of the client\'s event table); the order (vents and boarding, the hull breaches, the lumbering parasites, the medical supplies, the medical bay, the attack on the medbay, the Cyclopean Parasite) follows the objective texts and the '
    'ship\'s geography (the anchors run from the Blue Sparrow through the Cargo Dock, Cargo Bay and Medical Hallway to the Medical Bay) (guess). The creature that completes each objective is read from the target groups (derived) or named in credit (guess); '
    'the gold medal needs the rescue, the healing, the cargo and the 18 minute timer 4703; the rescue 1006 is on the tracker from the start and '
    'goes from it once a shiphand is lost (a retail player on reddit: https://www.reddit.com/r/WildStar/s/HNt6eXvEEt)',
    SEQ, CREDIT, PHASE_ON, bonus=[4703, 1006], hold=[],
    enter=[], counts={229: 6, 231: 4, 1006: 1, 1500: 1},
    extra={'locations': {'1438': 16400}, 'not_required': [4698],
           # Administering Medicine on the tracker while 231 is open, for a player who joins late too. No creatures: the event counts
           # one for every cast that reaches a listed creature, and Scripts.InfestationShip counts each shiphand once.
           'abilities': {'231': {'spell4_id': 29487, 'creatures': []}},
           # 1005 "Proceed onto the cargo ship": the table's marker (WorldLocation2 33174, r1) lies at the far end of the Blue Sparrow;
           # in retail the step completes a few metres into the Blue Sparrow (a community tester: 0.03 -499.88 20.49 with 10 m fired already at the start point 0.03 -499.92 11.48).
           # The area begins there, at z 21, and holds the rest of the ship up to its airlock (z 101): it is looked at once a second for one
           # player (the table's count is 1), and a circle of 5 m in a hall 26 m wide could be walked round or run through between two looks: then no vent came and the airlock stayed shut (issue 2581).
           # 1438 "Find the Medical Bay" completes at the door to it, in the hallway (a community tester: -34.41 -522.47 87.21; 6 m: 3 m was too small to notice).
           'centers': {'1005': [0.03, -499.88, 71.0], '1438': [-34.41, -522.47, 87.21]}, 'radii': {'1005': 50.0, '1438': 6.0}})

# -- the encounters -------------------------------------------------------------------------------------------------------------
b.encounters = [
    K.boss('cyclopean_parasite', 'Cyclopean Parasite', 1500, ids(26833), 'cyclopean-parasite-25', 'cyclopean-parasite-25-veteran', level=21, scale=1.0,
           # Divide and Conquer (Spell4 57345, Dracus, Summon: 3x SummonCreature 53325 "Spawnling": derived) is not in the
           # rotation: the boss casts it once, at 25 % health (a community tester on retail), from its module.
           notes='The final boss of the cargo ship: a Dracus parasite the size of the medical bay.'),
    K.boss('lashing_fiend', 'Lashing Fiend', 4698, {'normal': 53820, 'veteran': 69871}, 'lashing-terror-25', 'lashing-fiend-25-veteran', level=21, role='miniboss', scale=1.0,
           hp_normal=K.J.JH['lashing-terror-25'][0],
           notes='The attack on the medical bay. Retail: the veteran fiend of the holdout (Creature2 69871, no normal row); here a Lashing Terror stands in on normal (designed): its abilities and low-end health (the page pools its normal and veteran rows) are the Lashing Terror\'s, the veteran fiend\'s health is its own page\'s.',
           record_basis='Creature2 69871 Lashing Fiend (Veteran) - Infestation Shiphand Holdout; archived pages lashing-fiend-25-veteran (health) and lashing-terror-25 (abilities, normal health); 53820 Lashing Terror stands in on normal (designed)'),
]
# The Cyclopean Parasite's Spawnlings (Divide and Conquer) and the landings of its Splattering Slime are its own module's
# (Scripts.InfestationCyclopean): a creature with a script leaves its summons to that script.
b.encounters[0]['script']['module'] = 'InfestationCyclopean'
# Retail damage (a community tester: the dungeons' 0.08 hit far too softly): the bosses' ground hazards too.
for enc in b.encounters:
    for a in enc['script']['encounter']['abilities']:
        if isinstance(a.get('hazard'), dict):
            a['hazard'].pop('damage_scale', None)
# Burrowing Assault (Spell4 38501) is the boss's own: phase 1 takes it into the ground and to its target (ForcedMove kind 9,
# ModifyCreatureFlags 60 and a 1.4 s property row), phase 2 brings it out (the burrow visual 14091) and hits 5 m round it
# (TelegraphDamage 9299 at the caster; 9298 marks the target from the cast's start) (derived: Spell4Effects, SpellPhase). An
# invisible caster on the player drew the circle and hit there, but the boss never went into the ground (a client test).
for a in b.encounters[0]['script']['encounter']['abilities']:
    if a['spell4_id'] == 38501:
        a.pop('hazard', None)
        a['basis'] = a['basis'].replace(', ground-targeted: an invisible caster on the player',
                                        ', cast by the boss at a random player: it burrows to the player and comes up there')
# -- Level 2: what else the mission does ---------------------------------------------------------------------------------------------
b.extra['shiphand'] = {
    # The vents' contamination is the client's hazard meter 51 "Contamination" (Scripts.InfestationShip).
    'auras': [{
        'id': 'toxic_sky', 'points': [list(p) for p in VENTS], 'range': 60.0, 'spell': 30461, 'every_ms': 1000,
        'start': {'event': EV, 'objective': 228, 'status': 'active'}, 'stop': {'event': EV, 'objective': 228, 'status': 'succeeded'},
        'provenance': 'guess',
        'basis': ('Spell4 30461 "Toxic Fumes - Sky Change - W1232" (visual group 4662: the fumes seen) (derived) on whoever is aboard the Blue Sparrow (within 60 m of its vents) '
                  'while they are open (guess: no table says who casts it)')}],
    'waves': [{
        'id': 'medbay', 'creatures': [{'normal': 36506, 'veteran': 69870}, {'normal': 36505, 'veteran': 69870}], 'sites': [16400, 29168, 32901, 49452], 'pack': 3, 'cap': 9, 'radius': 6.0, 'every_ms': 14000, 'aggro': True,
        'start': {'event': EV, 'objective': 4698, 'status': 'active'}, 'stop': {'event': EV, 'objective': 4698, 'status': 'succeeded'},
        'provenance': 'guess',
        'basis': ('Objective 4698 "Defeat the attack on medbay" (at WorldLocation2 16400 r25) is the veteran "Infestation Shiphand Holdout": Creature2 69870 "Lashing Spawn (Veteran)" are the fiend\'s waves and the 2015-09-29 notes say "(Veteran) The final boss of the medbay holdout will always properly spawn" (reference: '
                  'https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded; derived: the rows); the normal mission has no rows of its own, so Lashing Horrors and Shredders attack in packs of three every 14 s while fewer than nine stand, '
                  'until the fiend (a Lashing Terror on normal) is dead (guess)')}],
    'provenance': 'guess',
    'basis': 'The vents\' fumes and the medical bay\'s waves; the rest of the mission is the event\'s own (the definition and the phases)',
}

b.trash = [
    # The veteran Lumbering Parasite has a kit of its own (its archived page: Muck Rake, Hard Water, Sludge Expulsion, Gurgling Splash,
    # Slime Trail), so each difficulty gets its own entry.
    K.trash('lumbering_parasite', 'Lumbering Parasite', 22669, 'lumbering-parasite-25', level=21),
    K.trash('lumbering_parasite_veteran', 'Lumbering Parasite (veteran)', 69018, 'lumbering-parasite-25-veteran', level=50),
    K.trash('lashing_horror', 'Lashing Horror', ids(36506), 'lashing-horror-25', level=21),
    # Scuttling Shredder: no kit. Its page lists Careful Coating and Repugnant Flow, but retail footage shows shredders with
    # no telegraph at all (a community tester's videos), so they only swing.
]
b.trash = [t for t in b.trash if t]

b.notes = [
    'Infestation is a shiphand (renamed expedition by the 2015 Reloaded patch). Matching maps 74 (normal), 81 (veteran), 117 (Prime); entered through the group finder, the Transport to Blue Sparrow doors of the Galeras (Exile) and Auroria (Dominion) quests, or !instance enter 1232.',
    'The retail spawn list does not survive; creatures stand on the client\'s anchors of the Blue Sparrow and the X-82 (objective anchors and the unreferenced rows between them). The positions are guesses.',
    'Not built: the corrupt vending machine boss (Creature2 36472, in no objective). The ship\'s lights going down (at the lockdown and after the supplies) are the black vignette FullScreenEffect 19 (designed): no table names the retail effect.',
]

if __name__ == '__main__':
    b.write()
