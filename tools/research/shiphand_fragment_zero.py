#!/usr/bin/env python3
"""They Came from Fragment Zero! (shiphand, world 3180, public event 680): Level 1 and Level 2 data.

    python3 -I tools/research/shiphand_fragment_zero.py

Writes apps/bezgelor_data/priv/data/instances/fragment-zero.json and the event's entry in public_event_expeditions.json
(docs/research/2026-10-13-shiphands.md). What the tables give: the 38 objectives of event 680 with texts, flags, counts, target groups and
WorldLocation2 anchors, the creatures (descriptions say `[SH6-CBC] Shiphand Six`, the three wings `Xenobyte`/`Gronyx`/`Pell`), 86 anchors of
the map. What the archived Jabbithole pages give: who is involved, their levels, health and the bosses' ability lists. What nobody has:
where each creature stood and the order of the three wings; both are ours and labelled.
"""
import re
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from shiphand_common import *  # noqa: F401,F403
from shiphand_common import Build, definition, wl, wl_yaw, facing, ring, off, lerp, ids, ab, ph, hazard, N, V, row, T, cname, VET_OVERRIDE, open_world_portals
import shiphand_kits as K  # noqa: E402

SOURCES = [
    'http://web.archive.org/web/20150317182016/http://www.jabbithole.com/public-events/they-came-from-fragment-zero-680 (event page: objectives and NPCs)',
    'https://web.archive.org/web/20250815110929/https://wildstaronline-archive.fandom.com/wiki/Shiphand_Missions (shiphands: 1 to 5 players, 15 to 45 minutes, scale with the group, repeatable)',
    'https://web.archive.org/web/20220817065823/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/2015-05-05 and https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded (patch notes)',
]

# veteran twins the descriptions do not pair
VET_OVERRIDE.update({67526: 69672, 67527: 69673, 67528: 69674, 67516: 69629, 67518: 69630, 67519: 69631, 67520: 69632, 67999: 69681, 68000: 69682,
                     68883: 69687, 67551: 69667, 67553: 69668, 68860: 69695, 68811: 0, 68812: 0})

EV = 680
b = Build('fragment-zero', 'They Came from Fragment Zero!', 3180, 'Map/ShiphandLevel6', EV,
          zones=sorted({r['worldZoneId'] for r in T['WorldLocation2'] if r['worldId'] == 3180 and r['worldZoneId']}),
          matching_maps=[72, 79, 115], level_n=6, level_v=50, entry_level=6,
          level_basis='derived: MatchingGameType 58 "Expeditions - 6+" (minimum level 6); the creatures are level 6 on the archived Jabbithole pages (Prototype Alpha, Life-Overseer, '
                      'Project "Matron": level 6) and the veteran rows level 50 (Creature2 tier 2)',
          entrance_wl=48725, entrance_basis='NF world DB Instance/Expedition/Fragment Zero.sql: map_entrance (mapId 3180, team 0, WorldLocation2 48725), on the surface beside the ship (the end objective 4642 is at 48683, 2.5 m away)',
          doc_basis='the 38 PublicEventObjective rows of event 680, WorldLocation2 of world 3180, Creature2, TargetGroup and the archived Jabbithole pages')
b.sources = SOURCES
b.entrances_extra.append({
    'kind': 'exit_portal', 'label': 'Transport from Fragment Zero (the ship)', 'world_id': 3180, 'creature_id': 69013, 'instance_portal_id': 185,
    'position': [9861.5, -760.24, -5809.5], 'yaw': 180.0, 'provenance': 'reference', 'spawned_by': 'script',
    'basis': 'reference: a retail run, https://www.youtube.com/watch?v=y4g3YVf3_Eo (0:45 to 1:03; also bHhX3veSBsM, 12:54 to 13:00): the ship hovers over the big rock south of the arrival from the start, and its ladder, which bears the exit icon, reaches the rock. The place is measured in four of its stills against the client\'s own props (within about 1 m) and set on the top of the rock (area prop 6768283), a gentle walk from the arrival. derived: Creature2 69013 "Transport from Fragment Zero" (entity type 14, activate spell 78154 with an effect of type 17, InstancePortal 185 of type 3 = exit, levels 6 to 50) is the client\'s own way out of this world, and its model is that ladder. The world\'s map script (Scripts.Shiphand.exit_ship/1, the `shiphand.exit` block) puts it up when the instance starts, so `spawned_by` marks it: the data holds the position for the script, not a standing spawn'})
b.portals = open_world_portals({68961, 69012, 69029, 69030}, 'the doors "Transport to Fragment Zero" of the capitals\' quests')

# -- places (anchors of the client; unreferenced ones are named by what is around them) -----------------------------------
# the hordes' sites: the six busiest places where Jabbithole saw Space Skeech on the surface (packs of 12 m, at least 30 m apart, 0.5 m lower)
HORDE_SITES = [[10006.0, -778.5, -6114.0], [9873.0, -781.5, -6067.0], [9800.0, -770.5, -6227.0], [9887.0, -782.5, -6174.0], [9817.0, -780.5, -6088.0], [9891.0, -782.5, -6132.0]]
# the veteran run's packs on the surface: places where Skeech were seen, at least 30 m from Captain Hugo's way (PATH below)
VETERAN_SURFACE_SITES = [[10006.0, -778.5, -6114.0], [9770.0, -777.5, -6087.0], [9906.0, -783.0, -6136.0], [9817.0, -780.5, -6088.0], [9980.0, -781.5, -6116.0], [9800.0, -770.5, -6227.0]]
# the veteran run's packs in the Biomatics Chamber: the middle of five groups of Space Skeech sightings (the places of phase 4), each level within 1 m
CHAMBER_SITES = [[10194.0, -807.5, -6114.0], [10284.0, -825.0, -6126.0], [10353.0, -825.5, -6127.0], [10243.0, -824.5, -6200.0], [10212.0, -825.5, -6257.0]]
SURFACE_PACKS = [49414, 48526, 48681, 49526, 49395, 48529]        # unreferenced anchors of zones 4619/4620 away from the start
CRATES = [48719, 49393, 49341, 49298, 48528, 49381, 48526, 48681, 49526, 49395]  # ten Cargo Crates (50722 is Lola's)
AMBUSH = [49404, 49405, 49413, 49298, 49393, 48719]
INCUBATION = [49339, 48722, 49300, 48720, 48721, 49352, 49353, 48714]
BIOMATICS = [49340, 49351, 49230, 49301, 49348, 49231, 49232, 49345, 49350, 49355, 49354, 49349, 49356, 49419, 49233]
CRECHE = [48672, 49342, 49302, 48664, 48530, 48531, 49458, 49459, 49465, 49467, 49468]

B_ = 'Objective %s "%s" (derived)'
SKEECH = [67516, 67518, 67519, 67520]


def pack(phase, anchor_id, kinds, radius, basis, prov='guess'):
    center = wl(anchor_id)
    pts = ring(center, radius, len(kinds))
    for cid, p in zip(kinds, pts):
        b.add(phase, cid, p, facing(p, center), basis=basis % anchor_id, prov=prov)


# Phase 0: the surface (from the start).
for i, a in enumerate(SURFACE_PACKS):
    kinds = [SKEECH[(i + k) % 4] for k in range(4)][:3 + (i % 2)]
    pack(0, a, kinds, 4.0, 'Objective 4416 "Eliminate the hordes of Skeech infesting the area" (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); '
         'a pack of Space Skeech at the unreferenced anchor %d (a client row near no objective) is a guess about what the row is for')
# the two lost recordings (objectives 4454 / 4455; creature 67967 "A Private Sanctum", 67968 "To-Do List"): Ohmna's in the Xenobyte wing, Lucent's in the Gronyx wing
b.add(0, 67967, wl(48714), 0.0, basis='Objective 4454 "Find Ohmna\'s hidden recording" (TargetGroup 12276 = Creature2 67967 "JRNL - ohmna\'s recording - fragment zero") (derived); in the Incubation Complex on an unreferenced anchor (48714): a guess')
b.add(0, 67968, wl(49233), 0.0, basis='Objective 4455 "Find Lucent\'s hidden recording" (TargetGroup 12279 = Creature2 67968 "JRNL - lucent\'s recording - fragment zero") (derived); in the Biomatics Chamber on an unreferenced anchor (49233): a guess')
b.add(0, 70043, [9477.11, -783.97, -6141.09], 0.0, basis='Creature2 70043 "DATACUBE: Alien Deterrent" ("Datacube - Fragment Zero - Xenobite Wing", Datacube 812, faction 219) (derived); the Datacube row gives no place (worldLocation2Id 0): the place was measured in game by a player who found it there in retail (a player\'s recollection of retail)')
b.add(0, 70044, [10440.0, -844.59, -6220.0], 0.0, basis='Creature2 70044 "DATACUBE: Nemesis Defense" (Datacube 813, "Laser Wing", faction 219) (derived); the place is the Jabbithole sighting (x, z; Datacube https://datacube.nexus/#/creatures/28201) and the height that of the floor nearby (measured in game at the third defence panel): a guess')
b.add(0, 69056, [10443.0, -841.8, -6173.0], 0.0, basis='Creature2 69056 "De-Hagification Progress Notes" (Datacube volume 407, faction 219) (derived); the place is the Jabbithole sighting (x, z; Datacube https://datacube.nexus/#/creatures/28042) and the height that of the floor nearby (Crewmate Syrus\' spot): a guess')
b.add(0, 69057, [9831.0, -765.9, -5822.0], 0.0, basis='Creature2 69057 "Travel Advisory - Ekose Shiphands Union" (Datacube volume 408, faction 219) (derived); the place is the Jabbithole sighting (x, z; Datacube https://datacube.nexus/#/creatures/28164) and the height that of the floor nearby (the surface spawns 30 m away): a guess')
# Freight Supervisor Lola, instance version: the giver of 10126 and the receiver of it and of the four "Lost in the Ring" quests,
# at their Quest2 receiver location.
b.add(0, 71762, wl(50722), facing(wl(50722), wl(48725)), name='Freight Supervisor Lola', prov='derived',
      basis='Creature2 71762 "Freight Supervisor Lola - Instance Version - Q10126" gives 10126 "Expedition: They Came from Fragment Zero!" '
            'and receives it and the four "Lost in the Ring" quests 9837, 9838, 9873, 9874 (derived); Quest2.WorldLocation2IdReceiver '
            'of all five is 50722, here beside the arrival (derived); facing the arrival (48725) is a guess')
# The airlocks' iris doors: each wing's layout (placed by the map as a PROp record) has two PRP_Door_IrisEldanMicro_000 props. The
# positions and yaws are the layout's props through the placement's rotation (the area and layout files, read as
# tools/research/npe/prop_bindings.py reads them). (wing, placement prop id, layout, [(layout prop id, position, yaw)]).
IRIS_DOORS = [
    ('Incubation Complex', 6247409, 'STR_NaturalCave_003 (dressing 6)', [
        (3742, [9696.38, -769.33, -6097.0], 84.3), (3799, [9665.15, -769.33, -6100.08], -95.7)]),
    ('Life-Overseer\'s Creche', 6247412, 'STR_NaturalCave_008 (dressing 7)', [
        (10773, [9827.51, -782.47, -6331.56], -167.4), (10797, [9834.37, -782.47, -6300.95], 12.6)]),
    ('Biomatics Chamber', 6247386, 'STR_NaturalCave_006 (dressing 11)', [
        (12269, [10102.53, -773.93, -6117.73], -90.0), (12293, [10132.88, -781.86, -6117.77], 90.0)]),
]
for wing, placement, layout, props in IRIS_DOORS:
    for uid, pos, yaw in props:
        s = b.add(0, 65769, pos, yaw, name='Iris Door', prov='derived', entity_type=4, display=24060, faction=219,
                  basis=('The airlock of the %s: the map places the layout %s as prop %d, and its prop %d is a '
                         'PRP_Door_IrisEldanMicro_000 (derived: the area and layout files). A unit on a layout prop has ActivePropId '
                         '(prop << 32) | placement, and Creature2 65769 "Iris Door - Explorer - Global - Eldan Door" (entity type 4, '
                         'display 24060) is the unit retail bound to such props: the capture binds six of them so in world 1061 '
                         '(derived). The client keeps the prop shut until a door unit says open; that these stand open from the '
                         'start is designed (no door locks a group in, as Scripts.Expedition opens its phase doors)') % (wing, layout, placement, uid))
        s['active_prop_id'] = (uid << 32) | placement
        s['open'] = True

# Phase 1: the friendly Skeech that leads the way (objective 4422).
b.add(1, 67991, wl(48709), facing(wl(48709), wl(49225)), basis='Objective 4422 "Follow the friendly Skeech and find out if it knows anything about the missing crew" (trigger volume at WorldLocation2 49225) (derived); '
      'Creature2 67991 "E-754 Escort" ("Space Skeech Friendly Escort", faction 219 neutral) (derived); it waits at the first objective\'s anchor 48709 (guess)')

# Phase 2: the Skeech ambush (objective 4425), eight of them around the ambush anchor.
amb = wl(49225)
for k, a in enumerate(AMBUSH + [49298, 49393]):
    p = wl(a) if k < 6 else ring(amb, 9.0, 2, 90.0)[k - 6]
    b.add(2, 67999 if k % 2 == 0 else 68000, p, facing(p, amb), basis='Objective 4425 "Survive the Skeech ambush" (Exterminate, at WorldLocation2 49225) (derived); Creature2 67999 "R-163 Ambusher" / 68000 "T-271 Trapper" '
          '("Opening Ambush": derived); the six unreferenced anchors 49404 49405 49413 49298 49393 48719 stand within 15 m of the ambush anchor (derived), eight ambushers on them is a guess')

# Phase 3: the Incubation Complex (the Xenobyte wing).
b.add(3, 67966, wl(48716), 0.0, basis='Objective 4424 "Search Crewmate Jo\'s corpse" (TargetGroup 12274 = Creature2 67966) at WorldLocation2 48716 (derived)')
# the eggs: 31 places measured in game by a player who walked the Incubation Complex after retail (Objective 4632 needs 30)
EGGS = [[9598.0, -782.5, -6079.0, 130.91], [9586.0, -783.5, -6097.0, 43.99], [9585.0, -782.5, -6080.0, 150.75], [9588.0, -782.5, -6080.0, 150.75], [9581.0, -782.5, -6079.0, -178.14], [9575.0, -783.5, -6080.0, 133.96], [9574.0, -783.5, -6082.0, 138.44], [9571.0, -783.5, -6083.0, 146.49], [9566.0, -783.5, -6085.0, 139.33], [9543.0, -788.5, -6096.0, 16.8], [9540.0, -788.5, -6095.0, 4.93], [9529.0, -788.5, -6096.0, -4.02], [9528.0, -788.5, -6099.0, 0.01], [9499.0, -788.5, -6073.0, 120.64], [9482.0, -788.5, -6084.0, 68.05], [9467.0, -788.5, -6081.0, 79.46], [9476.0, -788.5, -6092.0, 8.96], [9453.0, -788.5, -6105.0, 48.13], [9468.0, -787.5, -6109.0, -38.71], [9466.0, -788.5, -6107.0, -38.71], [9472.0, -787.5, -6103.0, -74.86], [9453.0, -788.5, -6121.0, 55.53], [9423.0, -787.5, -6100.0, 47.47], [9413.39, -787.84, -6099.55, 34.27], [9397.0, -787.5, -6095.0, 74.69], [9391.0, -787.5, -6077.0, 96.55], [9391.0, -787.5, -6073.0, 101.47], [9391.0, -787.5, -6084.0, 70.36], [9396.33, -787.77, -6094.41, 44.85], [9463.0, -787.5, -6152.0, 2.77], [9454.0, -787.5, -6151.0, 5.01]]
for k, (x, y, z, yaw) in enumerate(EGGS):
    # level 1: the eggs' Creature2 rows have minLevel = maxLevel = 1 (derived); at the shiphand's level 6 they had
    # ~680 health, retail about 70 (https://youtu.be/wUekYjjGdyI?t=197)
    b.add(3, 68811 if k % 2 == 0 else 68812, [x, y, z], yaw, level=1, basis='Objective 4632 "Smash Xenobite Eggs inside the Incubation Complex" (30, WorldLocation2 48521) (derived); Creature2 68811 Xenobite Egg Small / 68812 Large (faction 248, "Quest Object"); '
          '31 places measured in game by a player who walked the Incubation Complex after retail (a player\'s recollection of retail); 29 of them moved onto the egg place the Jabbithole archive saw nearest, within 5 m (its coordinates table: retail sightings, x, y, z in whole metres, the height cut toward zero, so 0.5 m lower here; Datacube https://datacube.nexus/#/creatures/28247 and 28351; at most 4.3 m away), the other 2 keep the measured place (no free sighting within 5 m) (derived); small or large alternating: guess')
for k, a in enumerate(INCUBATION[2:7]):
    pack(3, a, [67551, 67553, 67551][:2 + k % 2], 3.5, 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; a pair on the unreferenced anchor %d is a guess')
protos = [('alpha', 67526, 49360, 4423, 'Alpha'), ('beta', 67527, 48715, 4449, 'Beta'), ('delta', 67528, 49359, 4450, 'Delta')]
# Alpha's and Delta's anchors lie under the floor of the wing (its rooms are props, which the server has no height of): their
# height is the floor measured in game where they stand (2026-12-11), and the unit keeps it: sent with the client's default
# movement state the client would set it down on the terrain under the prop floor, invisible (issue #952).
PROTO_FLOOR = {67526: -788.2, 67528: -772.4}
for key, cid, a, obj, nm in protos:
    at = wl(a)
    floor = ''
    if cid in PROTO_FLOOR:
        at = [at[0], PROTO_FLOOR[cid], at[2]]
        floor = '; the height is the floor measured in game (the anchor lies %.2f m under it), and it is kept (the client would set the unit on the terrain under the room\'s props)' % (PROTO_FLOOR[cid] - wl(a)[1])
    s = b.add(3, cid, at, facing(wl(a), wl(48711)), basis='Objective %d "Defeat Prototype %s inside the Incubation Complex" at WorldLocation2 %d (derived); TargetGroup %d = Creature2 %d / %d (derived)%s' % (obj, nm, a, {4423: 12269, 4449: 12270, 4450: 12271}[obj], cid, ids(cid)['veteran'], floor),
              prov='derived', role='boss', encounter=key)
    if cid in PROTO_FLOOR:
        s['keep_height'] = True

# Phase 4: the Biomatics Chamber (the Gronyx wing).
b.add(4, 67931, wl(48726), 0.0, basis='Objective 4432 "Search Crewmate Syrus\' corpse" (TargetGroup 12264 = Creature2 67931) at WorldLocation2 48726 (derived)', prov='derived')
# The panels: objective 4635's QuestDirection 2346 points at exactly three places (and the wing's door 49230 from outside).
PANELS = [49354, 49355, 49356]
PANEL_MEASURED = {49354: [10245.36, -823.91, -6270.26], 49356: [10437.25, -839.6, -6220.31]}  # the anchor lies in the wall: measured in game in front of it (the height of the first is its anchor's: the panel reaches 1.38 m below its origin and the floor is at -825.39)
for a in PANELS:
    p = PANEL_MEASURED.get(a, wl(a))
    b.add(4, 68856, p, facing(wl(a), wl(48726)), basis='Objective 4635 "Deactivate all of the Facility Defense Control Panels inside the Biomatics Chamber" (3, TargetGroup 12461 = Creature2 68856) at WorldLocation2 48726 (derived); '
          'its QuestDirection 2346 points at exactly three places, WorldLocation2 49354, 49355 and 49356 (with 49230, the wing\'s door, outside the chamber) (derived); '
          'a panel on each of the three, facing the room\'s middle (48726), is our reading (guess)'
          + ('; this one stands where it was measured in game in front of the wall (the anchor 49356 lies in the wall)' if a in PANEL_MEASURED else ''))
matron = b.add(4, 69088, wl(48723), facing(wl(48723), wl(48732)), basis='Objective 4417 "Defeat Project "Matron" inside the Biomatics Chamber" at WorldLocation2 48723 (derived); TargetGroup 12255 = Creature2 69088 / 69664 (derived)', prov='derived', role='boss', encounter='matron')
for k, a in enumerate(BIOMATICS[:11]):
    kinds = [SKEECH[(k + j) % 4] for j in range(3)] + ([68883] if k % 3 == 0 else [])
    pack(4, a, kinds, 3.5, 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; a pack on the unreferenced anchor %d is a guess')
# The Cargo Crates on the surface: they appear with their objective when the first wing is done (phase 4), not from the start
# (a player's recollection of retail; shiphand block phase_activates).
for a in CRATES:
    b.add(4, 67965, wl(a), 0.0, basis='Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); a crate on the unreferenced anchor %d is a guess; '
          'that they appear with the objective when the first wing is done (phase 4) is a player\'s recollection of retail (guess)' % a)

# Spawn Matron only once her kill can count. Move her after assigning the room's spawn IDs so they stay stable.
MATRON_PHASE = 8
matron['phase'] = MATRON_PHASE
b.counts[4] -= 1
b.counts[MATRON_PHASE] = 1

# Phase 5: the Life-Overseer's Creche (the Pell wing).
b.add(5, 67522, wl(48663), facing(wl(48663), wl(48682)), basis='Objective 4444 "Defeat the Life-Overseer inside the Life-Overseer\'s Creche" at WorldLocation2 48663 (r5) (derived); TargetGroup 12266 = Creature2 67522 / 69635 (derived)', prov='derived', role='boss', encounter='life_overseer', faction=248)
b.add(5, 67961, wl(48674), 0.0, basis='Objective 4445 "Locate Captain Hugo inside the Life-Overseer\'s Creche" (TargetGroup 12267 = Creature2 67961) at WorldLocation2 48674 (derived)', prov='derived')
for k, a in enumerate(CRECHE[:8]):
    kinds = [67894, 67895, 67894][:2 + k % 2] if k % 3 != 2 else [68822, 68822]
    pack(5, a, kinds, 3.0, 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); a pack on the unreferenced anchor %d is a guess')

# Phase 6: Hugo, who has a way out (objective 4641); phase 7: the way back (objectives 4447, 4642).
b.add(6, 68886, wl(49299), facing(wl(49299), wl(48683)), basis='Objective 4641 "See if Captain Hugo has a way out of this mess!" (talk, TargetGroup 12471 = Creature2 68886) at WorldLocation2 49299 (derived)', prov='derived')
ship = wl(48683)
b.add(7, 68854, ship, facing(ship, wl(49299)), basis='Objective 4642 "Speak with Captain Hugo before leaving Fragment Zero" (talk, TargetGroup 12458 = Creature2 68854, completes the event) at WorldLocation2 48683 (derived).'
      ' It replaces 68886, the Hugo who is talked to at the Creche\'s door (4641): he sets off with the group when this phase begins (4447), so none is left standing at the door (derived: the client has one '
      'Creature2 for each part of Hugo\'s way, and hides 67961, the first, once he is found: visibility prerequisite 36463)', prov='derived')['replaces'] = 68886

# -- the event --------------------------------------------------------------------------------------------------------------
SEQ = [[4397], [4422], [4425], [4426], [4421], [4423, 4449, 4450, 4424], [4427], [4429], [4420], [4417, 4432], [4418], [4430], [4443], [4444], [4445], [4446], [4641], [4447], [4642]]
CREDIT = {
    4425: {'kill': [67999, 68000, 69681, 69682, 69696, 69697], 'amount': 1},
    # the hostile Skeech of the veteran run (TargetGroup 12567 names a race, not creatures): the hordes, the escort's packs, the ambush, Striker, Looter, Exploder
    4686: {'kill': [69629, 69630, 69631, 69632, 69622, 69623, 69624, 69625, 69681, 69682, 69696, 69697, 69687, 69767, 69794]},
    4632: {'kill': [68811, 68812, 69132, 69133]},
    4431: {'activate': [67965]},
    4448: {'activate': [67967, 67968]},
    4454: {'activate': [67967]}, 4455: {'activate': [67968]},
    4445: {'activate': [67961]},
    4641: {'interact': [68886]},
    4642: {'interact': [68854]},
}
PHASE_ON = [{'phase': 1, 'on': 'active:4422'}, {'phase': 2, 'on': 'active:4425'}, {'phase': 3, 'on': 'active:4426'}, {'phase': 4, 'on': 'active:4429'},
            {'phase': 5, 'on': 'active:4430'}, {'phase': 6, 'on': 'active:4641'}, {'phase': 7, 'on': 'active:4447'},
            {'phase': MATRON_PHASE, 'on': 'active:4417'}]
b.definition = definition(
    EV, 'They Came from Fragment Zero! (shiphand, world 3180)',
    'designed. The 38 objectives with their texts, flags, counts, target groups and WorldLocation2 areas are the client tables (derived); the order of the steps follows the quest direction ids, the zone ids '
    '(Incubation Complex 4625, Biomatics Chamber 4627-4631, Creche 4633-4635) and the objective texts ("continue the search", then "search for Captain Hugo": the last wing is the Creche) (guess); the order of '
    'the two optional wings is ours. The creature that completes each activation, talk or kill objective is read from the target groups (derived) or named in credit (guess). The gold medal needs every optional objective '
    'and the 30 minute timer 4690 (the veteran-only objectives 4584-4586, 4684 and 4693 are not built: the notes of the instance document). On veteran the timer runs beside 4686 "Kill Skeech" (250, TargetGroup 12567 = every creature of the race Skeech) in place of 4416 (20): '
    'the tracker of a retail veteran run shows it (https://www.youtube.com/watch?v=6F1Nx8l9xhU, 1:35 to 11:20) (reference)',
    SEQ, CREDIT, PHASE_ON,
    bonus=[4416, 4690], hold=[],
    enter=[4397, 4421, 4420, 4430, 4443, 4447],
    counts={4397: 1, 4421: 1, 4420: 1, 4443: 1, 4445: 1, 4641: 1, 4642: 1, 4425: 8, 4447: 1},
    extra={'veteran_bonus': [4686, 4690],
           'locations': {'4447': 48683},
           # 4421 "Search inside the Incubation Complex for $(creature=67966)" (Script): its WorldLocation2 48521 is a 1 m marker
           # in WorldZone 4625 "Incubation Complex", outside the airlock's outer door, which the group passes before 4426 (done at
           # 48711 inside the airlock, 28 m further in) opens it (derived). Being inside the zone does it as well (designed reading,
           # reports 1361, 1430, 1609, 1720).
           # 4420 "Search inside the Biomatics Chamber for $(creature=67931)" (Script) is the same: its WorldLocation2 48732 is a
           # 1 m marker in WorldZone 4629, the chamber's last room, at its door 72 m from Crewmate Syrus, and the server samples
           # the marker's 5 m once a second, so a group that walks or fights round it reaches Syrus with the search open and his
           # corpse (4432) shut (report 2301). Being in any room of the Biomatics Chamber (4622, the parent of 4626-4631) does it
           # as well; the step before (4429) is done in its airlock 4630, so it is done on entering (designed reading).
           # The Creche's two steps want every member of the group (ParticipantsInTriggerVolume, count 0): 4430 "Continue the search
           # for Captain Hugo" at 48713, 4443 "Search inside the Life-Overseer's Creche for Captain Hugo" at 48680, both 1 m markers.
           # The Life-Overseer stands from 4430 on; a group that was never together within 5 m of each marker could kill him and find
           # Hugo (4445) shut (report 2912 fits this). A member in any room of the Creche (4623, the parent of 4632-4635) is there for
           # both, so the steps are done once everybody is inside, whenever the last one comes (designed reading).
           # (4443 in `counts` above has no effect on that: a gather step without a count in the table asks for the members present.)
           # The two steps that follow the projections to a wing's airlock (4426, 4429) are 1 m markers inside that wing: a member
           # who ran past one is in the wing, and there. Otherwise the wing's own steps stay closed while the group is in it, and
           # what it does there counts for nothing.
           'enter_zones': {'4421': 4625, '4420': 4622, '4430': 4623, '4443': 4623, '4426': 4625, '4429': 4622},
           # The steps at the airlocks want the whole group (ParticipantsInTriggerVolume, count 0); it runs through one after the
           # other, so whoever has been there counts (designed).
           'by_turns': [4427, 4429, 4418],
           # The prototypes (4423, 4449, 4450) stand from the airlock on and open after 4421; one killed before then used to count
           # for nothing and never came back (reports 1720, 1859). Keep early credit for Project "Matron" (4417) as a fallback,
           # although her regular spawn now waits for the kill objective (report 2273). Designed.
           # The Life-Overseer (4444) is the same: he stands from the Creche's step (4430) on, 35 m past the 1 m marker 48680
           # of the search 4443 that opens his kill step; killed before the search was done, he never counted.
           # "Smash Xenobite Eggs" (4632) opens with the search 4421; the eggs stand from the airlock step on and do not come back.
           'early_kills': [4423, 4449, 4450, 4417, 4444, 4632]})

# -- the encounters ---------------------------------------------------------------------------------------------------------
# scale=1.0: retail damage on normal, like the other shiphands (the dungeons' former 0.08 was a bot-simulator stopgap, GitHub #169).
b.encounters = [
    K.boss('alpha', 'Prototype Alpha', 4423, ids(67526), 'prototype-alpha-278', 'prototype-alpha-278-veteran', level=6, scale=1.0,
           notes='One of the three Xenobyte prototypes of the Incubation Complex; any order (objectives 4423, 4449, 4450 are active together).'),
    K.boss('beta', 'Prototype Beta', 4449, ids(67527), 'prototype-beta-278', 'prototype-beta-278-veteran', level=6, scale=1.0,
           notes='One of the three Xenobyte prototypes; the same ability list as Alpha and Delta (the archived pages list the same five spells).'),
    K.boss('delta', 'Prototype Delta', 4450, ids(67528), 'prototype-delta-278', 'prototype-delta-278-veteran', level=6, scale=1.0,
           notes='One of the three Xenobyte prototypes; the same ability list as Alpha and Beta.'),
    K.boss('matron', 'Project "Matron"', 4417, ids(69088), 'project-matron-280', 'project-matron-280-veteran', level=6, scale=1.0,
           notes='The Biomatics Chamber boss (Skeech Queen 2H Staff kit): Arcane Bolt is her auto-attack; the rest are her rotation.'),
    K.boss('life_overseer', 'Life-Overseer', 4444, ids(67522), 'life-overseer-279', 'life-overseer-279-veteran', level=6, scale=1.0,
           notes='The Creche boss, a Pell scientist\'s remote body (Humanoid 2H Staff kit).'),
]
# -- Level 2: what else the mission does ---------------------------------------------------------------------------------------------
HORDE_KINDS = [ids(c) for c in SKEECH]
# a veteran pack leads with Brawlers and Fighters (the retail run's packs), one Shaman to a pack
VETERAN_PACK = [HORDE_KINDS[i] for i in (0, 1, 0, 2, 1, 0, 1, 3, 0, 1, 2, 0)]
VETERAN_WAVE_BASIS = ('Objective 4686 "Kill experimental Skeech on Fragment Zero" asks for 250 on veteran (derived). A retail veteran run (https://www.youtube.com/watch?v=6F1Nx8l9xhU, two players) stands at 8 % at 5:36, when the group '
                      'leaves the Incubation Complex, at 60 % at 9:00 and over 90 % at 11:20 in the Biomatics Chamber: about 36 kills a minute on the surface, in packs of ten to fifteen (reference). ')
# Captain Hugo's way: the Jabbithole archive saw him run it (91 retail sightings on the surface, 0.5 m lower here)
PATH = [49299, [9870.0, -783.5, -6168.0], [9869.0, -783.5, -6126.0], [9870.0, -782.5, -6084.0], [9893.0, -783.5, -6057.0], [9893.0, -783.5, -6023.0], [9878.0, -777.5, -5980.0], [9870.0, -766.5, -5922.0], [9864.0, -765.5, -5896.0], 48683]
b.extra['shiphand'] = {
    'join_auras': [77905, 78215],
    'phase_traps': {'2': [{'creature': 68969, 'spell': 76786, 'linger_ms': 6500, 'lift': 3.0}]},
    'phase_activates': {'4': [{'event': EV, 'objective': 4431}]},
    'objective_activates': [
        {'on': {'event': EV, 'objective': 4421, 'status': 'succeeded'}, 'activate': [{'event': EV, 'objective': 4448}, {'event': EV, 'objective': 4632}]},
        {'on': {'event': EV, 'objective': 4420, 'status': 'active'}, 'activate': [{'event': EV, 'objective': 4635}]}],
    'exit': {
        'creature': 69013, 'at': [9861.5, -760.24, -5809.5], 'yaw': 180.0, 'start': 'load',
        'ship': {'creature': 69362, 'at': [9863.1, -760.1, -5808.1], 'yaw': 132.5}, 'switch': 'fragment_zero_exit', 'provenance': 'reference',
        'basis': 'reference: https://www.youtube.com/watch?v=y4g3YVf3_Eo (0:45 to 1:03): the ship hovers beside the arrival from the start, with the ladder that is the way out (see the exit_portal entrance for the place and how it was measured). derived: Creature2 69013, the ladder (InstancePortal 185, type 3, an exit), and 69362, "Fragment Zero Arrival/Departure - Smuggler Fighter", the ship: display 22388, the model of the recording; the client\'s map has no ship. guess: how far the two are turned (the ship within about 5 degrees, the ladder about 15). Switch for the ladder: config :bezgelor_world, :fragment_zero_exit (FRAGMENT_ZERO_EXIT)'},
    'death_spawns': [{
        'creatures': [69132, 69133], 'spawn': {'normal': 69134, 'veteran': 69671}, 'aggro': True,
        'provenance': 'guess',
        'basis': ('Creature2 69132 / 69133 are "Xenobite Egg ... - Fragment Zero - Spawns Xenobite" and 69134 "W-671 Hatchling" is described "Deep Space Crawler - Xenobite Egg Smash" (veteran 69671) (derived): a smashed egg lets a hatchling out; '
                  'only those two eggs hatch (the plain Xenobite Eggs 68811 / 68812 of objective 4632 do not: a player in game, as in retail); that it comes out of the egg that was smashed, and attacks, is a guess')}],
    'waves': [{
        'id': 'hordes', 'creatures': HORDE_KINDS, 'sites': HORDE_SITES, 'pack': 3, 'cap': 12, 'radius': 4.0, 'every_ms': 25000, 'aggro': False,
        'start': 'load', 'stop': [{'event': EV, 'objective': 4416, 'status': 'succeeded'}, {'event': EV, 'objective': 4686, 'status': 'succeeded'}],
        'provenance': 'guess',
        'basis': ('Objective 4416 "Eliminate the hordes of Skeech infesting the area" asks for 20 (and 4584-4586 for 50, 100 and 200, 4686 for 250 experimental Skeech: derived): the surface keeps refilling while the hordes are the group\'s optional goal; '
                  'a pack of three on one of six surface sites every 25 s while fewer than twelve stand, until the objective is done, is a guess; the sites are the six busiest places where Jabbithole saw Space Skeech on the surface (the Jabbithole archive\'s coordinates table: retail sightings in whole metres, grouped into packs of 12 m, at least 30 m apart; a real sighting near each pack\'s middle, 0.5 m lower): the places derived, a pack refilling there a guess')},
        {'id': 'veteran_surface', 'difficulty': 'veteran', 'creatures': VETERAN_PACK, 'sites': VETERAN_SURFACE_SITES, 'pack': 12, 'cap': 48, 'radius': 4.0, 'every_ms': 8000, 'aggro': False,
         'start': {'event': EV, 'objective': 4429, 'status': 'active'},
         'stop': [{'event': EV, 'objective': 4686, 'status': 'succeeded'}, {'event': EV, 'objective': 4420, 'status': 'succeeded'}],
         'provenance': 'guess',
         'basis': VETERAN_WAVE_BASIS + "Twelve on one of six surface places every 8 s while fewer than 48 stand (so up to 59 at once), from the way out of the Incubation Complex until the group is in the Biomatics Chamber, is a guess that keeps up with that pace. The places are sightings of Skeech on the surface, the objective's own WorldLocation2 49485 among them, each at least 30 m from Captain Hugo's way, so that what is left standing does not notice the group he leads"},
        {'id': 'veteran_chamber', 'difficulty': 'veteran', 'creatures': VETERAN_PACK, 'sites': CHAMBER_SITES, 'pack': 10, 'cap': 20, 'radius': 4.0, 'every_ms': 20000, 'aggro': False,
         'start': {'event': EV, 'objective': 4420, 'status': 'active'}, 'stop': {'event': EV, 'objective': 4686, 'status': 'succeeded'},
         'provenance': 'guess',
         'basis': VETERAN_WAVE_BASIS + 'Ten on one of five places of the chamber every 20 s while fewer than twenty stand, until the objective is done, is a guess: the group can always finish the count'}],
    'escort': {
        'creature': ids(68860), 'faction': 466, 'path': PATH, 'near': 45.0, 'arrive': 6.0, 'tick_ms': 2000, 'speed': 7.0,
        'wait_for_waves': True, 'wave_wait_max_ms': 90000,
        'start': {'event': EV, 'objective': 4447, 'status': 'active'},
        'waves': {'2': [ids(69062), ids(69064)], '4': [ids(69063), ids(69065)], '6': [ids(69062), ids(69065)], '8': [ids(69064), ids(69063)]},
        'provenance': 'guess',
        'basis': ('Objective 4447 "Stay close to Captain Hugo in order to get back to the ship safely" (derived); Creature2 68860 "captain hugo - lvl 6 runner hugo" (faction 466, veteran 69695) and 69062-69065 "Fragment Zero - Escape Brawler / Fighter / Berserker / Shaman" '
                  '(derived): Hugo runs from the Creche\'s door (49299) to the ship (48683) along the way the Jabbithole archive saw him run (its coordinates table: 91 retail sightings of Captain Hugo on the surface, Datacube https://datacube.nexus/#/creatures/28459 and 28059, x, y, z in whole metres, 0.5 m lower here; eight points of it taken as the way: derived), waits when nobody is within 45 m, and the Escape Skeech meet him at every second point of the way; the waves are guesses. Waiting: at each point where a wave spawns, Hugo holds until every creature of that wave is dead, at most 90 s (wave_wait_max_ms), then walks on; '
                  'the wait is designed (docs/design/designed-values.md, Shiphands), not from retail'),
    },
    'provenance': 'guess',
    'basis': ('Fragment Zero\'s low gravity ("Fragment Zero\'s gravity is significantly lower than that of Nexus": Spell4 77905 tooltip, derived) and Space Helmet (78215) are put on every player who joins; the Skeech ambush "You have stumbled into a trap!" '
              'roots the group for 6 s (Spell4 76786, derived): a Creature2 68969 "Fragment Zero Bone Trap - Skeech Ambush" (derived) appears at each player when the ambush phase begins and casts it, '
              'as the retail video shows (https://youtu.be/bHhX3veSBsM?t=103); the optional objective 4431 "Collect Cargo Crates" and its ten crates come when the first wing is done '
              '(phase 4, active:4429), not from the start (a player\'s recollection of retail: guess); so do the other optional objectives of the wings: 4448 "Discover the two lost recordings" and 4632 "Smash Xenobite Eggs" once the group is inside the Incubation Complex (4421 succeeded), '
              '4635 "Deactivate Fragment Zero\'s automated defenses" once it is inside the Biomatics Chamber (when 4420 "Search for Crewmate Syrus" opens, beside it as in a retail screenshot) (a player\'s recollection of retail: guess); the rest of the block is described on each entry')}

# The objectives' rings: the client's "Objective Ring - Shiphand Level 6" units, each shown while one trigger-volume objective is
# active (its visibility prerequisite: Prerequisite type 118, Equal, value 1 = Active, on the objective). Each stands on its
# objective's WorldLocation2, raised by the part of the ring model below its origin (5.6 m at scale 1: the mesh of
# PRP_Quest_SymbolicItems_AOIRing_000, display 30327, as Protogames Academy's ring), as an entity type 10 unit.
RING_LIFT = 5.6
# Ground heights measured in game where the anchor lies under the ground (creature: y).
RING_FLOOR = {68006: -767.6, 68008: -780.75}


def objective_rings():
    objectives = {o['ID']: o for o in T['PublicEventObjective'] if o['publicEventId'] == EV}
    out = []
    for c in T['Creature2']:
        # (two of them are spelled "Shiphand_level6": 67976 and 67979, the Gronyx wing's)
        if not re.match(r'Objective Ring - Shiphand[ _]level ?6', c['description'] or '', re.I):
            continue
        p = row('Prerequisite', c['prerequisiteIdVisibility'])
        if not p or p['prerequisiteTypeId0'] != 118 or p['objectId0'] not in objectives or not objectives[p['objectId0']]['worldLocation2Id']:
            continue  # (68036 "Return to Surface" names objective 4428, which is no objective of the event)
        o = objectives[p['objectId0']]
        out.append({'creature': c['ID'], 'faction': c['factionId'], 'entity_type': 10, 'at': o['worldLocation2Id'],
                    'lift': round(RING_LIFT * c['modelScale'], 2),
                    'start': {'event': EV, 'objective': o['ID'], 'status': 'active'},
                    'stop': {'event': EV, 'objective': o['ID'], 'status': 'succeeded'},
                    'provenance': 'derived',
                    'basis': ('Creature2 %d "%s" (scale %s) has visibility prerequisite %d: shown while objective %d "%s" is active (derived: Prerequisite type 118, Equal, value 1 = Active); '
                              'it stands on the objective\'s WorldLocation2 %d (derived), raised %.2f m so the whole ring shows (5.6 m x its scale, as Protogames Academy\'s ring of the same model: guess)')
                    % (c['ID'], c['description'], c['modelScale'], c['prerequisiteIdVisibility'], o['ID'], objective_text(o['ID']), o['worldLocation2Id'], round(RING_LIFT * c['modelScale'], 2))})
    fixed = []
    for r in out:
        if r['creature'] in RING_FLOOR:
            items = list(r.items())
            k = [n for n, _ in items].index('lift') + 1
            r = dict(items[:k] + [('floor', RING_FLOOR[r['creature']])] + items[k:])
            r['basis'] += '; the ground under it is at %.2f, measured in game (the anchor lies lower)' % RING_FLOOR[r['creature']]
        fixed.append(r)
    return sorted(fixed, key=lambda r: r['start']['objective'])


b.extra['shiphand']['rings'] = objective_rings()

# The defence lasers (measured in game; see the basis). Kept in the order of the instance document's shiphand block.
BEAMS = {
 "creature": 69317,
 "spell": 78327,
 "repeat_ms": 250,
 "radius": 15.0,
 "speed": 2.25,
 "step": 5.0,
 "points": [
  [
   9793.0,
   -770.5,
   -6219.0
  ],
  [
   10000.0,
   -779.5,
   -6117.0
  ],
  [
   9884.0,
   -783.5,
   -6154.0
  ],
  [
   9883.0,
   -783.5,
   -6106.0
  ],
  [
   9924.0,
   -782.5,
   -6146.0
  ],
  [
   9862.0,
   -780.5,
   -6216.0
  ],
  [
   9949.0,
   -782.5,
   -6110.0
  ],
  [
   9971.0,
   -781.5,
   -6120.0
  ],
  [
   10253.0,
   -824.5,
   -6178.0
  ],
  [
   10413.0,
   -841.5,
   -6173.0
  ],
  [
   10294.0,
   -824.5,
   -6116.0
  ],
  [
   10214.0,
   -823.5,
   -6180.0
  ],
  [
   10219.0,
   -818.5,
   -6153.0
  ]
 ],
 "tracks": [
  [
   [
    9777.0,
    -767.5,
    -6210.0
   ],
   [
    9783.0,
    -768.5,
    -6212.0
   ],
   [
    9787.0,
    -769.5,
    -6215.0
   ],
   [
    9789.0,
    -769.5,
    -6224.0
   ],
   [
    9790.0,
    -769.5,
    -6217.0
   ],
   [
    9791.0,
    -769.5,
    -6217.0
   ],
   [
    9793.0,
    -770.5,
    -6219.0
   ],
   [
    9794.0,
    -770.5,
    -6219.0
   ],
   [
    9795.0,
    -770.5,
    -6219.0
   ],
   [
    9796.0,
    -770.5,
    -6226.0
   ],
   [
    9797.0,
    -770.5,
    -6220.0
   ],
   [
    9800.0,
    -770.5,
    -6227.0
   ],
   [
    9802.0,
    -771.5,
    -6221.0
   ]
  ],
  [
   [
    9989.0,
    -780.5,
    -6119.0
   ],
   [
    9991.0,
    -781.5,
    -6109.0
   ],
   [
    9994.0,
    -780.5,
    -6118.0
   ],
   [
    9995.0,
    -780.5,
    -6110.0
   ],
   [
    9996.0,
    -780.5,
    -6110.0
   ],
   [
    9998.0,
    -780.5,
    -6110.0
   ],
   [
    10000.0,
    -779.5,
    -6117.0
   ],
   [
    10003.0,
    -778.5,
    -6111.0
   ],
   [
    10005.0,
    -778.5,
    -6117.0
   ],
   [
    10007.0,
    -778.5,
    -6118.0
   ],
   [
    10008.0,
    -777.5,
    -6112.0
   ]
  ],
  [
   [
    9872.0,
    -783.5,
    -6145.0
   ],
   [
    9875.0,
    -782.5,
    -6148.0
   ],
   [
    9882.0,
    -783.5,
    -6153.0
   ],
   [
    9884.0,
    -783.5,
    -6154.0
   ],
   [
    9888.0,
    -783.5,
    -6156.0
   ],
   [
    9893.0,
    -783.5,
    -6157.0
   ],
   [
    9894.0,
    -782.5,
    -6157.0
   ],
   [
    9897.0,
    -782.5,
    -6158.0
   ]
  ],
  [
   [
    9876.0,
    -783.5,
    -6112.0
   ],
   [
    9876.0,
    -783.5,
    -6111.0
   ],
   [
    9883.0,
    -783.5,
    -6106.0
   ],
   [
    9884.0,
    -783.5,
    -6106.0
   ],
   [
    9891.0,
    -783.5,
    -6103.0
   ]
  ],
  [
   [
    9919.0,
    -781.5,
    -6152.0
   ],
   [
    9923.0,
    -782.5,
    -6147.0
   ],
   [
    9924.0,
    -782.5,
    -6146.0
   ],
   [
    9926.0,
    -782.5,
    -6140.0
   ],
   [
    9927.0,
    -783.5,
    -6136.0
   ]
  ],
  [
   [
    9862.0,
    -781.5,
    -6220.0
   ],
   [
    9862.0,
    -780.5,
    -6216.0
   ],
   [
    9864.0,
    -781.5,
    -6206.0
   ],
   [
    9866.0,
    -780.5,
    -6212.0
   ]
  ],
  [
   [
    9946.0,
    -783.5,
    -6111.0
   ],
   [
    9949.0,
    -782.5,
    -6110.0
   ],
   [
    9953.0,
    -782.5,
    -6110.0
   ],
   [
    9956.0,
    -782.5,
    -6117.0
   ]
  ],
  [
   [
    9968.0,
    -782.5,
    -6119.0
   ],
   [
    9971.0,
    -781.5,
    -6120.0
   ],
   [
    9975.0,
    -781.5,
    -6120.0
   ],
   [
    9978.0,
    -780.5,
    -6120.0
   ]
  ],
  [
   [
    10238.0,
    -824.5,
    -6183.0
   ],
   [
    10240.0,
    -824.5,
    -6183.0
   ],
   [
    10241.0,
    -824.5,
    -6192.0
   ],
   [
    10242.0,
    -824.5,
    -6192.0
   ],
   [
    10242.0,
    -824.5,
    -6185.0
   ],
   [
    10243.0,
    -824.5,
    -6195.0
   ],
   [
    10245.0,
    -824.5,
    -6196.0
   ],
   [
    10246.0,
    -824.5,
    -6196.0
   ],
   [
    10248.0,
    -824.5,
    -6197.0
   ],
   [
    10250.0,
    -824.5,
    -6179.0
   ],
   [
    10251.0,
    -824.5,
    -6177.0
   ],
   [
    10253.0,
    -824.5,
    -6196.0
   ],
   [
    10253.0,
    -824.5,
    -6178.0
   ],
   [
    10254.0,
    -824.5,
    -6195.0
   ],
   [
    10254.0,
    -824.5,
    -6194.0
   ],
   [
    10255.0,
    -824.5,
    -6192.0
   ],
   [
    10255.0,
    -824.5,
    -6186.0
   ],
   [
    10255.0,
    -824.5,
    -6184.0
   ],
   [
    10255.0,
    -824.5,
    -6179.0
   ],
   [
    10256.0,
    -824.5,
    -6173.0
   ],
   [
    10257.0,
    -824.5,
    -6177.0
   ],
   [
    10257.0,
    -824.5,
    -6168.0
   ],
   [
    10259.0,
    -824.5,
    -6176.0
   ],
   [
    10259.0,
    -824.5,
    -6168.0
   ],
   [
    10259.0,
    -823.5,
    -6155.0
   ],
   [
    10260.0,
    -824.5,
    -6166.0
   ],
   [
    10260.0,
    -824.5,
    -6165.0
   ],
   [
    10261.0,
    -824.5,
    -6172.0
   ],
   [
    10261.0,
    -823.5,
    -6162.0
   ],
   [
    10265.0,
    -823.5,
    -6159.0
   ],
   [
    10269.0,
    -823.5,
    -6151.0
   ]
  ],
  [
   [
    10400.0,
    -841.5,
    -6171.0
   ],
   [
    10400.0,
    -841.5,
    -6169.0
   ],
   [
    10400.0,
    -841.5,
    -6168.0
   ],
   [
    10400.0,
    -841.5,
    -6167.0
   ],
   [
    10401.0,
    -841.5,
    -6173.0
   ],
   [
    10402.0,
    -841.5,
    -6174.0
   ],
   [
    10402.0,
    -841.5,
    -6166.0
   ],
   [
    10403.0,
    -841.5,
    -6177.0
   ],
   [
    10406.0,
    -840.5,
    -6180.0
   ],
   [
    10408.0,
    -841.5,
    -6170.0
   ],
   [
    10411.0,
    -841.5,
    -6171.0
   ],
   [
    10412.0,
    -841.5,
    -6177.0
   ],
   [
    10412.0,
    -841.5,
    -6175.0
   ],
   [
    10413.0,
    -841.5,
    -6173.0
   ],
   [
    10414.0,
    -841.5,
    -6169.0
   ],
   [
    10416.0,
    -841.5,
    -6172.0
   ],
   [
    10417.0,
    -841.5,
    -6172.0
   ],
   [
    10417.0,
    -841.5,
    -6165.0
   ],
   [
    10419.0,
    -840.5,
    -6163.0
   ],
   [
    10421.0,
    -841.5,
    -6172.0
   ],
   [
    10422.0,
    -841.5,
    -6172.0
   ],
   [
    10424.0,
    -841.5,
    -6173.0
   ],
   [
    10428.0,
    -841.5,
    -6165.0
   ],
   [
    10430.0,
    -840.5,
    -6175.0
   ],
   [
    10430.0,
    -840.5,
    -6174.0
   ],
   [
    10430.0,
    -840.5,
    -6171.0
   ],
   [
    10430.0,
    -840.5,
    -6170.0
   ]
  ],
  [
   [
    10285.0,
    -824.5,
    -6129.0
   ],
   [
    10286.0,
    -824.5,
    -6129.0
   ],
   [
    10289.0,
    -825.5,
    -6129.0
   ],
   [
    10291.0,
    -825.5,
    -6128.0
   ],
   [
    10292.0,
    -824.5,
    -6125.0
   ],
   [
    10293.0,
    -824.5,
    -6125.0
   ],
   [
    10294.0,
    -824.5,
    -6123.0
   ],
   [
    10294.0,
    -824.5,
    -6118.0
   ],
   [
    10294.0,
    -824.5,
    -6117.0
   ],
   [
    10294.0,
    -824.5,
    -6116.0
   ],
   [
    10294.0,
    -824.5,
    -6115.0
   ],
   [
    10294.0,
    -824.5,
    -6114.0
   ],
   [
    10294.0,
    -824.5,
    -6113.0
   ],
   [
    10294.0,
    -824.5,
    -6112.0
   ],
   [
    10294.0,
    -824.5,
    -6110.0
   ],
   [
    10294.0,
    -824.5,
    -6107.0
   ],
   [
    10297.0,
    -824.5,
    -6102.0
   ],
   [
    10303.0,
    -824.5,
    -6099.0
   ],
   [
    10305.0,
    -824.5,
    -6099.0
   ]
  ],
  [
   [
    10207.0,
    -820.5,
    -6171.0
   ],
   [
    10211.0,
    -824.5,
    -6194.0
   ],
   [
    10211.0,
    -822.5,
    -6174.0
   ],
   [
    10211.0,
    -822.5,
    -6172.0
   ],
   [
    10211.0,
    -821.5,
    -6172.0
   ],
   [
    10212.0,
    -824.5,
    -6191.0
   ],
   [
    10212.0,
    -822.5,
    -6174.0
   ],
   [
    10213.0,
    -825.5,
    -6197.0
   ],
   [
    10213.0,
    -824.5,
    -6188.0
   ],
   [
    10213.0,
    -824.5,
    -6187.0
   ],
   [
    10213.0,
    -823.5,
    -6177.0
   ],
   [
    10214.0,
    -823.5,
    -6180.0
   ],
   [
    10214.0,
    -823.5,
    -6178.0
   ],
   [
    10214.0,
    -823.5,
    -6176.0
   ],
   [
    10214.0,
    -822.5,
    -6175.0
   ],
   [
    10216.0,
    -823.5,
    -6181.0
   ]
  ],
  [
   [
    10206.0,
    -816.5,
    -6159.0
   ],
   [
    10207.0,
    -816.5,
    -6157.0
   ],
   [
    10212.0,
    -818.5,
    -6161.0
   ],
   [
    10213.0,
    -816.5,
    -6151.0
   ],
   [
    10214.0,
    -818.5,
    -6158.0
   ],
   [
    10215.0,
    -818.5,
    -6159.0
   ],
   [
    10218.0,
    -817.5,
    -6148.0
   ],
   [
    10219.0,
    -818.5,
    -6153.0
   ],
   [
    10220.0,
    -818.5,
    -6155.0
   ],
   [
    10222.0,
    -818.5,
    -6145.0
   ],
   [
    10224.0,
    -818.5,
    -6149.0
   ],
   [
    10227.0,
    -819.5,
    -6148.0
   ],
   [
    10228.0,
    -819.5,
    -6150.0
   ],
   [
    10232.0,
    -819.5,
    -6146.0
   ]
  ]
 ],
 "sources": [
  {
   "creature": 68960,
   "at": [
    9948.08,
    -743.24,
    -6074.38
   ],
   "yaw": 88.8
  },
  {
   "creature": 68960,
   "at": [
    9781.65,
    -739.82,
    -6146.89
   ],
   "yaw": -163.57
  }
 ],
 "projector": {
  "creature": 32601,
  "height": 18.0
 },
 "start": {
  "event": 680,
  "objective": 4429,
  "status": "active"
 },
 "stop": {
  "event": 680,
  "objective": 4635,
  "status": "succeeded"
 },
 "provenance": "guess",
 "basis": "Fragment Zero's defence lasers (derived, client tables): the beam is Creature2 69317 \"Eldan Security Beam - Pather - Shiphand_level6 - KRW\" itself (model Destroyer_LaserAE_01_GRN, a green laser column down to the ground; like the retail Eldan beam pathers 32601/32602 of other maps); it holds Spell4 78327 \"Fragment Zero - Defense Lasers\" on itself (cast method Aura, endless), a 3 m circle (TelegraphDamage 14624) whose proxy gives 78328 \"Eldan Security Beam\" (2 % of the target's maximum health, Tech) every 250 ms to whoever stands in it. Creature2 68960 \"Eldan Security Beam Projector XL\" (and 68092, the small one) cast nothing: they only stand where the beams come from. In retail the beams are up on the surface once the first wing is done and in the Biomatics Chamber, and all go when the three Facility Defense Control Panels of objective 4635 are off; they wander, not straight, within about 30 m; Lola warns of them (a player's recollection and screenshots; retail video https://youtu.be/G-dOgSF8KkU?t=450). The two XL projectors' places on the ground are measured in game; the beams themselves follow the Jabbithole archive (its coordinates table: retail sightings of \"Eldan Security Beam\", Datacube https://datacube.nexus/#/creatures/28157 and 28207, x, y, z in whole metres, 0.5 m lower here): its 196 ground points on the surface and in the chamber fall into thirteen tracks (points within 9 m of each other, at least four points: eight on the surface, five in the chamber), one beam to a track, starting at the point nearest the track's middle and walking from one point of its track to another at least `step` m away (derived: the tracks; the one-beam-to-a-track and the walk: guess); the eleven points measured in game before are no longer used; the XL projectors' height (30 m up), the pace (2.25 m/s, seen in game; retail pathers elsewhere walk splines at 3 m/s), the random legs are guesses The laser itself is drawn by the client from a projector unit above each beam: in the open world every \"Eldan Security Beam\" is such a pair, an invisible Projector (e.g. Creature2 32601, level 6) whose Creature2ActionSet 1070 (Creature2Action 2446, state 2 -> VisualEffect 16099, Destoryer_Laser_01_YLW.m3) puts the laser on it, and a Pather on the ground (32602); Fragment Zero's tables have no projector of their own (69317 is only the ground model, 68960 and 68092 have no ActionSet or attached visual), so 32601 floats 18 m above each Fragment Zero beam and follows it (the projector and its height: guess)"
}
_sh = b.extra['shiphand']
b.extra['shiphand'] = {k: v for k, v in list(_sh.items())[:list(_sh).index('escort')]} | {'beams': BEAMS} | {k: v for k, v in list(_sh.items())[list(_sh).index('escort'):]}


def skeech_striker():
    """The K-486 "Striker" casts what its own page lists. Its pages are of level 6 alone; on the pages of the other Skeech that have both levels
    (Fighter, Berserker, Trapper) Right Hook is on the level 6 ones and Frenzy on the level 50 ones."""
    e = K.trash('skeech_striker', 'K-486 "Striker"', ids(68883), 'k-486-striker-277', level=6, add=[('Frenzy', 38918)],
                add_basis='. Right Hook is the level 6 attack of its page (reference); the veteran row 69687 has no archived page: Frenzy there, as on the '
                          'veteran pages of the F-628 Fighter, the Z-537 Berserker and the T-271 Trapper, which list no Right Hook (guess)')
    hook, frenzy = e['script']['encounter']['abilities']
    hook['difficulty'], frenzy['difficulty'] = N, V
    frenzy['first_ms'] = hook['first_ms']
    frenzy['basis'] = frenzy['basis'].replace('listed on the archived page of k-486-striker-277 (reference)',
                                              'listed on the veteran pages of the Fighter, the Berserker and the Trapper (reference), not on a page of the Striker (guess)')
    return e


def skeech_brawler(key, name, creature, page):
    """The Fighter, the Berserker and the Trapper: the pages of the level 6 creature list Right Hook and no Frenzy, those of the veteran one Frenzy and no
    Right Hook. Only the page of zone 277, which mixes both levels, has the two."""
    e = K.trash(key, name, ids(creature), page, level=6)
    e['script']['basis'] = e['script']['basis'].replace(
        'one special every 3.5 s)', 'one special every 3.5 s)%s' % (
            '. Right Hook is on the pages of the level 6 creature and Frenzy on those of the veteran one (reference); the page of zone 277 mixes both levels'))
    for a in e['script']['encounter']['abilities']:
        a.update(first_ms=3000, difficulty={55844: N, 38918: V}[a['spell4_id']])
    return e


def skeech_exploder():
    """The X-825 "Exploder", a creature of the veteran mission alone, with its own page's attacks: it blows itself up when it is nearly beaten."""
    e = K.trash('skeech_exploder', 'X-825 "Exploder"', {V: 69794}, 'x-825-exploder-277-veteran', level=50,
                phases=[ph(1, 100, 'derived', 'from the start'),
                        ph(2, 25, 'guess', 'Volatile Death takes the Exploder with it (its DespawnUnit row, 3 s), so it is its last act: at 25 % health (guess)')])
    for a in e['script']['encounter']['abilities']:
        a['phases'] = [1]
        if a['spell4_id'] == 79027:
            a.update(phases=[2], first_ms=0, every_ms=10000, jitter_ms=0)
            a['basis'] += '; at 25 % health, again after 10 s when it was interrupted (guess)'
    return e


b.trash = [
    K.trash('skeech_shaman', 'S-346 "Shaman"', ids(67520), 's-346-shaman-277', level=6),
    skeech_brawler('skeech_fighter', 'F-628 "Fighter"', 67518, 'f-628-fighter-277'),
    skeech_brawler('skeech_berserker', 'Z-537 "Berserker"', 67519, 'z-537-berserker-277'),
    skeech_striker(),
    skeech_exploder(),
    skeech_brawler('skeech_trapper', 'T-271 "Trapper"', 68000, 't-271-trapper-277'),
]

b.notes = [
    'Fragment Zero is a shiphand (the 2015 Reloaded patch renamed shiphands expeditions). The matching map ids are 72 (normal), 79 (veteran) and 115 (Prime); the instance is entered through the group finder, the Transport to Fragment Zero doors of Deradune, Algoroc, Ellevar and Celestion, or !instance enter 3180.',
    'The retail spawn list does not survive; creatures stand on the client\'s anchors (objective anchors and the unreferenced WorldLocation2 rows between them), grouped by wing as the creature descriptions name the wings (Xenobyte = Incubation Complex, Gronyx = Biomatics Chamber, Pell = Life-Overseer\'s Creche). The trash, the Cargo Crates and the journals stand on retail sightings from the Jabbithole archive (its coordinates table, x, y, z in whole metres); which sighting each takes is a guess, the other positions are guesses or were measured in game.',
    'Not built: the veteran-only objectives (Black Box 4693, 50/100/200 hordes 4584-4586, 100 crates 4684), the Pell cinematics, the forcefield doors (the iris doors of the airlocks stand open), the security beams of the Gronyx wing, Life-Overseer\'s Boon and the speed, regeneration, absorption and critical buffs (Spell4 79001-79008).',
]

# Places from the Jabbithole archive (its coordinates table: retail sightings with x, y, z in whole metres, the height cut toward zero):
# the trash packs, the Cargo Crates and the journals stand on sightings (tools: the sightings grouped into packs of 12 m, the busiest packs
# taken, one or two of a kind to a pack). Keyed by spawn id: (position, basis).
JABBITHOLE_PLACES = {
    'p0-1': ([9877, -782.5, -6069], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28422; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-10': ([9889, -783.5, -6110], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28422; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-12': ([9868, -783.5, -6168], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28422; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-15': ([9789, -770.5, -6129], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28422; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-21': ([9869, -782.5, -6111], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28422; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-7': ([9819, -780.5, -6089], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28422; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-13': ([9881, -783.5, -6155], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28469; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-16': ([9865, -783.5, -6170], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28469; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-18': ([9882, -783.5, -6084], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28469; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-2': ([9880, -781.5, -6062], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28469; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-4': ([9871, -781.5, -6069], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28469; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-14': ([9885, -782.5, -6173], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28421; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-17': ([9845, -779.5, -6259], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28421; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-19': ([9894, -782.5, -6133], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28421; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-3': ([9873, -782.5, -6066], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28421; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-5': ([10008, -777.5, -6114], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28421; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-8': ([9810, -781.5, -6087], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28421; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-11': ([10009, -777.5, -6117], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28426; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-20': ([9806, -770.5, -6227], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28426; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-6': ([9868, -781.5, -6068], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28426; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-9': ([9812, -781.5, -6084], 'Objective 4416 (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28426; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-15': ([10196, -808.5, -6115], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28463; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-17': ([10229, -819.5, -6147], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28463; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-20': ([10290, -825.5, -6119], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28463; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-28': ([10354, -826.5, -6129], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28463; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-31': ([10440, -844.5, -6203], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28463; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-33': ([10251, -824.5, -6196], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28463; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-42': ([10206, -825.5, -6259], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28463; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-6': ([10245, -824.5, -6201], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28463; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-10': ([10194, -807.5, -6120], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28454; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-18': ([10197, -808.5, -6105], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28454; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-21': ([10223, -820.5, -6157], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28454; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-23': ([10242, -825.5, -6201], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28454; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-32': ([10355, -825.5, -6113], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28454; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-34': ([10283, -825.5, -6134], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28454; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-36': ([10216, -825.5, -6256], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28454; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-7': ([10356, -834.5, -6146], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28454; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-11': ([10193, -807.5, -6123], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28456; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-13': ([10199, -808.5, -6111], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28456; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-22': ([10210, -816.5, -6153], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28456; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-24': ([10239, -825.5, -6201], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28456; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-26': ([10354, -825.5, -6126], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28456; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-35': ([10286, -825.5, -6123], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28456; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-37': ([10286, -816.5, -6171], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28456; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-40': ([10214, -825.5, -6253], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28456; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-8': ([10276, -824.5, -6131], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28456; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-12': ([10190, -807.5, -6116], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28462; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-14': ([10217, -818.5, -6157], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28462; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-16': ([10282, -825.5, -6125], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28462; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-25': ([10236, -825.5, -6206], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28462; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-27': ([10351, -826.5, -6129], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28462; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-30': ([10440, -844.5, -6206], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28462; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-38': ([10245, -824.5, -6196], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28462; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-41': ([10214, -825.5, -6259], 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28462; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-19': ([9877, -768.5, -6258], 'Creature2 68883 "K-486 Striker" (Space Skeech, faction 248) (derived); on the surface, where Jabbithole saw them (91 sightings, none in the Biomatics Chamber); that they come with the Gronyx wing (phase 4) is kept from before (guess); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28447; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-29': ([9824, -772.5, -6200], 'Creature2 68883 "K-486 Striker" (Space Skeech, faction 248) (derived); on the surface, where Jabbithole saw them (91 sightings, none in the Biomatics Chamber); that they come with the Gronyx wing (phase 4) is kept from before (guess); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28447; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-39': ([9797, -770.5, -6220], 'Creature2 68883 "K-486 Striker" (Space Skeech, faction 248) (derived); on the surface, where Jabbithole saw them (91 sightings, none in the Biomatics Chamber); that they come with the Gronyx wing (phase 4) is kept from before (guess); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28447; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p4-9': ([9783, -768.5, -6227], 'Creature2 68883 "K-486 Striker" (Space Skeech, faction 248) (derived); on the surface, where Jabbithole saw them (91 sightings, none in the Biomatics Chamber); that they come with the Gronyx wing (phase 4) is kept from before (guess); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28447; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-32': ([9587, -783.5, -6087], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28420; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-34': ([9584, -783.5, -6089], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28420; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-36': ([9499, -788.5, -6077], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28420; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-37': ([9498, -788.5, -6074], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28420; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-39': ([9485, -788.5, -6077], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28420; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-41': ([9481, -788.5, -6078], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28420; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-42': ([9460, -788.5, -6103], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28420; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-33': ([9589, -783.5, -6090], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28465; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-35': ([9576, -783.5, -6087], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28465; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-38': ([9502, -788.5, -6076], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28465; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-40': ([9472, -788.5, -6087], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28465; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p3-43': ([9463, -788.5, -6105], 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28465; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-10': ([9740, -817.5, -6439], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28450; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-12': ([9747, -817.5, -6446], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28450; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-13': ([9787, -817.5, -6426], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28450; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-17': ([9628, -816.5, -6417], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28450; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-19': ([9657, -817.5, -6403], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28450; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-21': ([9689, -817.5, -6413], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28450; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-3': ([9820, -785.5, -6347], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28450; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-5': ([9815, -791.5, -6360], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28450; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-7': ([9799, -809.5, -6397], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28450; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-11': ([9692, -817.5, -6414], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28432; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-14': ([9784, -817.5, -6434], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28432; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-18': ([9629, -816.5, -6420], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28432; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-20': ([9639, -816.5, -6409], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28432; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-4': ([9796, -809.5, -6395], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28432; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-6': ([9656, -816.5, -6400], 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28432; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-15': ([9855, -770.5, -6140], 'Creature2 68822 "Floatibolli" (derived); on the surface, where Jabbithole saw them (18 sightings, none in the Creche); that they come with the Pell wing (phase 5) is kept from before (guess); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/30571; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-16': ([9830, -768.5, -6116], 'Creature2 68822 "Floatibolli" (derived); on the surface, where Jabbithole saw them (18 sightings, none in the Creche); that they come with the Pell wing (phase 5) is kept from before (guess); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/30571; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-8': ([9902, -718.5, -6136], 'Creature2 68822 "Floatibolli" (derived); on the surface, where Jabbithole saw them (18 sightings, none in the Creche); that they come with the Pell wing (phase 5) is kept from before (guess); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/30571; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p5-9': ([9852, -771.5, -6122], 'Creature2 68822 "Floatibolli" (derived); on the surface, where Jabbithole saw them (18 sightings, none in the Creche); that they come with the Pell wing (phase 5) is kept from before (guess); the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/30571; the sightings grouped into packs (12 m) and the busiest packs taken, one or two of a kind to a pack: a guess'),
    'p0-22': ([9475, -770.5, -6036], 'Objective 4454 (TargetGroup 12276 = Creature2 67967 "JRNL - ohmna\'s recording - fragment zero") (derived); the place is its one retail sighting in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28191 (derived)'),
    'p0-datacube-2': ([10440, -844.5, -6220], 'Creature2 70044 "DATACUBE: Nemesis Defense" (Datacube 813, "Laser Wing", faction 219) (derived); the place is its one retail sighting in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28201 (derived)'),
    'p0-datacube-3': ([10443, -840.5, -6173], 'Creature2 69056 "De-Hagification Progress Notes" (Datacube volume 407, faction 219) (derived); the place is its one retail sighting in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28042 (derived)'),
    'p0-datacube-4': ([9831, -762.5, -5822], 'Creature2 69057 "Travel Advisory - Ekose Shiphands Union" (Datacube volume 408, faction 219) (derived); the place is its one retail sighting in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28164 (derived)'),
    'p0-23': ([9643, -812.5, -6549], 'Objective 4455 (TargetGroup 12279 = Creature2 67968 "JRNL - lucent\'s recording - fragment zero") (derived); the place is its one retail sighting in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28117 (derived)'),
    'p4-43': ([9826, -772.5, -6198], 'Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); the place is one of the 43 places Jabbithole saw a crate (60 sightings; retail put the ten on some of them), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28139: the ten most seen, a guess; that they appear with the objective when the first wing is done (phase 4) is a player\'s recollection of retail (guess)'),
    'p4-44': ([10049, -757.5, -6011], 'Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); the place is one of the 43 places Jabbithole saw a crate (60 sightings; retail put the ten on some of them), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28139: the ten most seen, a guess; that they appear with the objective when the first wing is done (phase 4) is a player\'s recollection of retail (guess)'),
    'p4-45': ([10005, -761.5, -5987], 'Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); the place is one of the 43 places Jabbithole saw a crate (60 sightings; retail put the ten on some of them), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28139: the ten most seen, a guess; that they appear with the objective when the first wing is done (phase 4) is a player\'s recollection of retail (guess)'),
    'p4-46': ([9845, -782.5, -6138], 'Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); the place is one of the 43 places Jabbithole saw a crate (60 sightings; retail put the ten on some of them), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28139: the ten most seen, a guess; that they appear with the objective when the first wing is done (phase 4) is a player\'s recollection of retail (guess)'),
    'p4-47': ([10073, -766.5, -6127], 'Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); the place is one of the 43 places Jabbithole saw a crate (60 sightings; retail put the ten on some of them), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28139: the ten most seen, a guess; that they appear with the objective when the first wing is done (phase 4) is a player\'s recollection of retail (guess)'),
    'p4-48': ([9863, -780.5, -6031], 'Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); the place is one of the 43 places Jabbithole saw a crate (60 sightings; retail put the ten on some of them), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28139: the ten most seen, a guess; that they appear with the objective when the first wing is done (phase 4) is a player\'s recollection of retail (guess)'),
    'p4-49': ([9955, -775.5, -6073], 'Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); the place is one of the 43 places Jabbithole saw a crate (60 sightings; retail put the ten on some of them), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28139: the ten most seen, a guess; that they appear with the objective when the first wing is done (phase 4) is a player\'s recollection of retail (guess)'),
    'p4-50': ([9942, -769.5, -6188], 'Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); the place is one of the 43 places Jabbithole saw a crate (60 sightings; retail put the ten on some of them), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28139: the ten most seen, a guess; that they appear with the objective when the first wing is done (phase 4) is a player\'s recollection of retail (guess)'),
    'p4-51': ([9874, -769.5, -6264], 'Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); the place is one of the 43 places Jabbithole saw a crate (60 sightings; retail put the ten on some of them), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28139: the ten most seen, a guess; that they appear with the objective when the first wing is done (phase 4) is a player\'s recollection of retail (guess)'),
    'p4-52': ([10030, -758.5, -6192], 'Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); the place is one of the 43 places Jabbithole saw a crate (60 sightings; retail put the ten on some of them), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28139: the ten most seen, a guess; that they appear with the objective when the first wing is done (phase 4) is a player\'s recollection of retail (guess)'),
}

# Creatures and objects retail had that the anchors left out, on Jabbithole sightings (the same archive): ambushers in the
# Incubation Complex, Skeech in the Creche, Crawlers and Creepers on the surface, the hatching eggs, the datacube 814 and the
# veteran-only X-825 Exploders and L-768 Looters (`"normal": None`: the client has no normal row).
JABBITHOLE_EXTRA = [
    {'id': 'p3-47', 'creature_id': {'normal': 67999, 'veteran': 69681}, 'name': 'R-163 "Ambusher"', 'position': [9510, -788.5, -6079], 'yaw': -69.44, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 67999 "R-163 Ambusher" / 68000 "T-271 Trapper" (Space Skeech, faction 248) (derived); Jabbithole saw them inside the Incubation Complex as well as at the surface ambush (217 and 203 sightings, packed at 9500 to 9560, -6080); the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28430; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p3-48', 'creature_id': {'normal': 67999, 'veteran': 69681}, 'name': 'R-163 "Ambusher"', 'position': [9525, -789.5, -6080], 'yaw': 108.43, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 67999 "R-163 Ambusher" / 68000 "T-271 Trapper" (Space Skeech, faction 248) (derived); Jabbithole saw them inside the Incubation Complex as well as at the surface ambush (217 and 203 sightings, packed at 9500 to 9560, -6080); the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28430; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p3-49', 'creature_id': {'normal': 67999, 'veteran': 69681}, 'name': 'R-163 "Ambusher"', 'position': [9538, -789.5, -6082], 'yaw': -74.05, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 67999 "R-163 Ambusher" / 68000 "T-271 Trapper" (Space Skeech, faction 248) (derived); Jabbithole saw them inside the Incubation Complex as well as at the surface ambush (217 and 203 sightings, packed at 9500 to 9560, -6080); the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28430; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p3-50', 'creature_id': {'normal': 67999, 'veteran': 69681}, 'name': 'R-163 "Ambusher"', 'position': [9557, -784.5, -6087], 'yaw': 81.01, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 67999 "R-163 Ambusher" / 68000 "T-271 Trapper" (Space Skeech, faction 248) (derived); Jabbithole saw them inside the Incubation Complex as well as at the surface ambush (217 and 203 sightings, packed at 9500 to 9560, -6080); the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28430; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p3-51', 'creature_id': {'normal': 68000, 'veteran': 69682}, 'name': 'T-271 "Trapper"', 'position': [9528, -789.5, -6081], 'yaw': 90.0, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 67999 "R-163 Ambusher" / 68000 "T-271 Trapper" (Space Skeech, faction 248) (derived); Jabbithole saw them inside the Incubation Complex as well as at the surface ambush (217 and 203 sightings, packed at 9500 to 9560, -6080); the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28439; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p3-52', 'creature_id': {'normal': 68000, 'veteran': 69682}, 'name': 'T-271 "Trapper"', 'position': [9513, -788.5, -6078], 'yaw': -85.91, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 67999 "R-163 Ambusher" / 68000 "T-271 Trapper" (Space Skeech, faction 248) (derived); Jabbithole saw them inside the Incubation Complex as well as at the surface ambush (217 and 203 sightings, packed at 9500 to 9560, -6080); the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28439; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p3-53', 'creature_id': {'normal': 68000, 'veteran': 69682}, 'name': 'T-271 "Trapper"', 'position': [9541, -789.5, -6081], 'yaw': -108.43, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 67999 "R-163 Ambusher" / 68000 "T-271 Trapper" (Space Skeech, faction 248) (derived); Jabbithole saw them inside the Incubation Complex as well as at the surface ambush (217 and 203 sightings, packed at 9500 to 9560, -6080); the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28439; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p3-54', 'creature_id': {'normal': 68000, 'veteran': 69682}, 'name': 'T-271 "Trapper"', 'position': [9496, -788.5, -6080], 'yaw': 5.55, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 67999 "R-163 Ambusher" / 68000 "T-271 Trapper" (Space Skeech, faction 248) (derived); Jabbithole saw them inside the Incubation Complex as well as at the surface ambush (217 and 203 sightings, packed at 9500 to 9560, -6080); the place is one of the retail sightings of this creature in Incubation Complex from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28439; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p5-22', 'creature_id': {'normal': 67516, 'veteran': 69629}, 'name': 'B-819 "Brawler"', 'position': [9643, -817.5, -6403], 'yaw': -128.66, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28203; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-23', 'creature_id': {'normal': 67516, 'veteran': 69629}, 'name': 'B-819 "Brawler"', 'position': [9633, -816.5, -6419], 'yaw': -15.26, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28203; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-24', 'creature_id': {'normal': 67516, 'veteran': 69629}, 'name': 'B-819 "Brawler"', 'position': [9703, -817.5, -6423], 'yaw': 143.13, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28203; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-25', 'creature_id': {'normal': 67516, 'veteran': 69629}, 'name': 'B-819 "Brawler"', 'position': [9800, -808.5, -6394], 'yaw': -153.43, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28203; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-26', 'creature_id': {'normal': 67518, 'veteran': 69630}, 'name': 'F-628 "Fighter"', 'position': [9706, -817.5, -6424], 'yaw': -123.69, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28461; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-27', 'creature_id': {'normal': 67518, 'veteran': 69630}, 'name': 'F-628 "Fighter"', 'position': [9813, -796.5, -6370], 'yaw': 11.31, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28461; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-28', 'creature_id': {'normal': 67518, 'veteran': 69630}, 'name': 'F-628 "Fighter"', 'position': [9647, -817.5, -6402], 'yaw': 180.0, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28461; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-29', 'creature_id': {'normal': 67518, 'veteran': 69630}, 'name': 'F-628 "Fighter"', 'position': [9799, -811.5, -6400], 'yaw': -9.46, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28461; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-30', 'creature_id': {'normal': 67519, 'veteran': 69631}, 'name': 'Z-537 "Berserker"', 'position': [9703, -816.5, -6426], 'yaw': 56.31, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28101; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-31', 'creature_id': {'normal': 67519, 'veteran': 69631}, 'name': 'Z-537 "Berserker"', 'position': [9692, -817.5, -6417], 'yaw': -39.81, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28101; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-32', 'creature_id': {'normal': 67519, 'veteran': 69631}, 'name': 'Z-537 "Berserker"', 'position': [9636, -816.5, -6407], 'yaw': 63.43, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28101; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-33', 'creature_id': {'normal': 67519, 'veteran': 69631}, 'name': 'Z-537 "Berserker"', 'position': [9802, -810.5, -6398], 'yaw': -74.05, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28101; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-34', 'creature_id': {'normal': 67520, 'veteran': 69632}, 'name': 'S-346 "Shaman"', 'position': [9640, -817.5, -6402], 'yaw': 158.96, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28017; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-35', 'creature_id': {'normal': 67520, 'veteran': 69632}, 'name': 'S-346 "Shaman"', 'position': [9706, -817.5, -6427], 'yaw': -36.87, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28017; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-36', 'creature_id': {'normal': 67520, 'veteran': 69632}, 'name': 'S-346 "Shaman"', 'position': [9660, -816.5, -6401], 'yaw': -98.13, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28017; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p5-37', 'creature_id': {'normal': 67520, 'veteran': 69632}, 'name': 'S-346 "Shaman"', 'position': [9795, -810.5, -6398], 'yaw': 74.05, 'phase': 5, 'provenance': 'guess', 'basis': "Space Skeech, Creature2 67516 / 67518 / 67519 / 67520 (faction 248) (derived); Jabbithole saw them in the Creche mixed with the Probes and Detectors (some 1,000 sightings); that they come with the Pell wing (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer's Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28017; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess", 'faction1': 248, 'faction2': 248},
    {'id': 'p0-31', 'creature_id': {'normal': 67551, 'veteran': 69667}, 'name': 'W-672 "Crawler"', 'position': [9789, -769.5, -6229], 'yaw': 123.69, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28147; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-32', 'creature_id': {'normal': 67551, 'veteran': 69667}, 'name': 'W-672 "Crawler"', 'position': [9771, -765.5, -6200], 'yaw': 180.0, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28147; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-33', 'creature_id': {'normal': 67551, 'veteran': 69667}, 'name': 'W-672 "Crawler"', 'position': [9768, -777.5, -6087], 'yaw': 90.0, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28147; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-34', 'creature_id': {'normal': 67551, 'veteran': 69667}, 'name': 'W-672 "Crawler"', 'position': [9983, -781.5, -6114], 'yaw': -144.46, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28147; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-35', 'creature_id': {'normal': 67551, 'veteran': 69667}, 'name': 'W-672 "Crawler"', 'position': [9871, -782.5, -6072], 'yaw': 6.71, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28147; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-36', 'creature_id': {'normal': 67551, 'veteran': 69667}, 'name': 'W-672 "Crawler"', 'position': [9814, -771.5, -6222], 'yaw': -122.01, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28147; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-37', 'creature_id': {'normal': 67553, 'veteran': 69668}, 'name': 'C-249 "Creeper"', 'position': [9868, -782.5, -6071], 'yaw': 61.19, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28707; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-38', 'creature_id': {'normal': 67553, 'veteran': 69668}, 'name': 'C-249 "Creeper"', 'position': [9771, -766.5, -6203], 'yaw': 0.0, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28707; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-39', 'creature_id': {'normal': 67553, 'veteran': 69668}, 'name': 'C-249 "Creeper"', 'position': [9771, -777.5, -6087], 'yaw': -90.0, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28707; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-40', 'creature_id': {'normal': 67553, 'veteran': 69668}, 'name': 'C-249 "Creeper"', 'position': [9792, -769.5, -6231], 'yaw': 69.44, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28707; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-41', 'creature_id': {'normal': 67553, 'veteran': 69668}, 'name': 'C-249 "Creeper"', 'position': [9986, -781.5, -6115], 'yaw': -71.57, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28707; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-42', 'creature_id': {'normal': 67553, 'veteran': 69668}, 'name': 'C-249 "Creeper"', 'position': [9803, -770.5, -6230], 'yaw': -75.96, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" (faction 248) (derived); Jabbithole saw them on the surface too (2,047 and 375 sightings, the busiest packs at the Incubation Complex\'s entrance and in the south-west); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28707; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-43', 'creature_id': {'normal': None, 'veteran': 69794}, 'name': 'X-825 "Exploder"', 'position': [9787, -780.5, -6089], 'yaw': 0.0, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 69794 "X-825 Exploder" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row (the normal counterpart is the K-486 Striker 68883, "Space Skeech Exploder"), and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28527; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-44', 'creature_id': {'normal': None, 'veteran': 69794}, 'name': 'X-825 "Exploder"', 'position': [9822, -773.5, -6208], 'yaw': 71.57, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 69794 "X-825 Exploder" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row (the normal counterpart is the K-486 Striker 68883, "Space Skeech Exploder"), and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28527; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-45', 'creature_id': {'normal': None, 'veteran': 69794}, 'name': 'X-825 "Exploder"', 'position': [9861, -781.5, -6220], 'yaw': 0.0, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 69794 "X-825 Exploder" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row (the normal counterpart is the K-486 Striker 68883, "Space Skeech Exploder"), and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28527; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-46', 'creature_id': {'normal': None, 'veteran': 69794}, 'name': 'X-825 "Exploder"', 'position': [9809, -772.5, -6209], 'yaw': 0.0, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 69794 "X-825 Exploder" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row (the normal counterpart is the K-486 Striker 68883, "Space Skeech Exploder"), and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28527; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p4-53', 'creature_id': {'normal': None, 'veteran': 69794}, 'name': 'X-825 "Exploder"', 'position': [10350, -825.5, -6102], 'yaw': 180.0, 'phase': 4, 'provenance': 'guess', 'basis': 'Creature2 69794 "X-825 Exploder" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row (the normal counterpart is the K-486 Striker 68883, "Space Skeech Exploder"), and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); that it comes with the Biomatics Chamber (phase 4) is a guess; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28083; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p4-54', 'creature_id': {'normal': None, 'veteran': 69794}, 'name': 'X-825 "Exploder"', 'position': [10219, -815.5, -6130], 'yaw': 0.0, 'phase': 4, 'provenance': 'guess', 'basis': 'Creature2 69794 "X-825 Exploder" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row (the normal counterpart is the K-486 Striker 68883, "Space Skeech Exploder"), and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); that it comes with the Biomatics Chamber (phase 4) is a guess; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28083; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p4-55', 'creature_id': {'normal': None, 'veteran': 69794}, 'name': 'X-825 "Exploder"', 'position': [10350, -825.5, -6111], 'yaw': 35.54, 'phase': 4, 'provenance': 'guess', 'basis': 'Creature2 69794 "X-825 Exploder" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row (the normal counterpart is the K-486 Striker 68883, "Space Skeech Exploder"), and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); that it comes with the Biomatics Chamber (phase 4) is a guess; the place is one of the retail sightings of this creature in Biomatics Chamber from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28083; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p5-38', 'creature_id': {'normal': None, 'veteran': 69794}, 'name': 'X-825 "Exploder"', 'position': [9793, -817.5, -6416], 'yaw': -149.04, 'phase': 5, 'provenance': 'guess', 'basis': 'Creature2 69794 "X-825 Exploder" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row (the normal counterpart is the K-486 Striker 68883, "Space Skeech Exploder"), and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); that it comes with the Life-Overseer\'s Creche (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28082; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p5-39', 'creature_id': {'normal': None, 'veteran': 69794}, 'name': 'X-825 "Exploder"', 'position': [9674, -817.5, -6408], 'yaw': 109.98, 'phase': 5, 'provenance': 'guess', 'basis': 'Creature2 69794 "X-825 Exploder" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row (the normal counterpart is the K-486 Striker 68883, "Space Skeech Exploder"), and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); that it comes with the Life-Overseer\'s Creche (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28082; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p5-40', 'creature_id': {'normal': None, 'veteran': 69794}, 'name': 'X-825 "Exploder"', 'position': [9685, -817.5, -6412], 'yaw': 119.74, 'phase': 5, 'provenance': 'guess', 'basis': 'Creature2 69794 "X-825 Exploder" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row (the normal counterpart is the K-486 Striker 68883, "Space Skeech Exploder"), and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); that it comes with the Life-Overseer\'s Creche (phase 5) is a guess; the place is one of the retail sightings of this creature in Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28082; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-47', 'creature_id': {'normal': None, 'veteran': 69767}, 'name': 'L-768 "Looter"', 'position': [9900, -782.5, -6129], 'yaw': -123.69, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 69767 "L-768 Looter" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row, and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/29623; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-48', 'creature_id': {'normal': None, 'veteran': 69767}, 'name': 'L-768 "Looter"', 'position': [9755, -765.5, -6179], 'yaw': 0.0, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 69767 "L-768 Looter" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row, and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/29623; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-49', 'creature_id': {'normal': None, 'veteran': 69767}, 'name': 'L-768 "Looter"', 'position': [9975, -781.5, -6120], 'yaw': 53.13, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 69767 "L-768 Looter" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row, and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/29623; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p0-50', 'creature_id': {'normal': None, 'veteran': 69767}, 'name': 'L-768 "Looter"', 'position': [9825, -773.5, -6207], 'yaw': -108.43, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 69767 "L-768 Looter" (Space Skeech, faction 248, level 50) (derived): the client has only this veteran row, and Jabbithole saw it only at level 50, so only the veteran document spawns it (derived); standing from the start (phase 0) is a guess; the place is one of the retail sightings of this creature in Expedition: Fragment Zero from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/29623; the sightings grouped into packs (12 m) and the busiest packs taken, one of a kind to a pack: a guess', 'faction1': 248, 'faction2': 248},
    {'id': 'p3-55', 'creature_id': 69133, 'name': 'Xenobite Egg Small', 'position': [9399.0, -787.5, -6080.0], 'yaw': -96.16, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 69132 / 69133 "Xenobite Egg Large / Small - Fragment Zero - Spawns Xenobite" (faction 248, level 1, no veteran row) (derived): the eggs a hatchling comes out of (death_spawns); the place is one of the egg places Jabbithole saw (Datacube https://datacube.nexus/#/creatures/28247 and 28351, both seen on each place, so small or large by chance) not taken by one of the 31 measured eggs of objective 4632 (none of them within 2.5 m), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here); that these are the hatching eggs is a guess (Jabbithole saw the W-671 Hatchlings, 194 sightings, in packs at the same places); small or large alternating: guess', 'faction1': 248, 'faction2': 248, 'level': 1},
    {'id': 'p3-56', 'creature_id': 69132, 'name': 'Xenobite Egg Large', 'position': [9426.0, -787.5, -6099.0], 'yaw': -83.49, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 69132 / 69133 "Xenobite Egg Large / Small - Fragment Zero - Spawns Xenobite" (faction 248, level 1, no veteran row) (derived): the eggs a hatchling comes out of (death_spawns); the place is one of the egg places Jabbithole saw (Datacube https://datacube.nexus/#/creatures/28247 and 28351, both seen on each place, so small or large by chance) not taken by one of the 31 measured eggs of objective 4632 (none of them within 2.5 m), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here); that these are the hatching eggs is a guess (Jabbithole saw the W-671 Hatchlings, 194 sightings, in packs at the same places); small or large alternating: guess', 'faction1': 248, 'faction2': 248, 'level': 1},
    {'id': 'p3-57', 'creature_id': 69133, 'name': 'Xenobite Egg Small', 'position': [9438.0, -785.5, -6071.0], 'yaw': -103.47, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 69132 / 69133 "Xenobite Egg Large / Small - Fragment Zero - Spawns Xenobite" (faction 248, level 1, no veteran row) (derived): the eggs a hatchling comes out of (death_spawns); the place is one of the egg places Jabbithole saw (Datacube https://datacube.nexus/#/creatures/28247 and 28351, both seen on each place, so small or large by chance) not taken by one of the 31 measured eggs of objective 4632 (none of them within 2.5 m), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here); that these are the hatching eggs is a guess (Jabbithole saw the W-671 Hatchlings, 194 sightings, in packs at the same places); small or large alternating: guess', 'faction1': 248, 'faction2': 248, 'level': 1},
    {'id': 'p3-58', 'creature_id': 69132, 'name': 'Xenobite Egg Large', 'position': [9458.0, -775.5, -6046.0], 'yaw': 0.0, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 69132 / 69133 "Xenobite Egg Large / Small - Fragment Zero - Spawns Xenobite" (faction 248, level 1, no veteran row) (derived): the eggs a hatchling comes out of (death_spawns); the place is one of the egg places Jabbithole saw (Datacube https://datacube.nexus/#/creatures/28247 and 28351, both seen on each place, so small or large by chance) not taken by one of the 31 measured eggs of objective 4632 (none of them within 2.5 m), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here); that these are the hatching eggs is a guess (Jabbithole saw the W-671 Hatchlings, 194 sightings, in packs at the same places); small or large alternating: guess', 'faction1': 248, 'faction2': 248, 'level': 1},
    {'id': 'p3-59', 'creature_id': 69133, 'name': 'Xenobite Egg Small', 'position': [9459.0, -787.5, -6151.0], 'yaw': 0.0, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 69132 / 69133 "Xenobite Egg Large / Small - Fragment Zero - Spawns Xenobite" (faction 248, level 1, no veteran row) (derived): the eggs a hatchling comes out of (death_spawns); the place is one of the egg places Jabbithole saw (Datacube https://datacube.nexus/#/creatures/28247 and 28351, both seen on each place, so small or large by chance) not taken by one of the 31 measured eggs of objective 4632 (none of them within 2.5 m), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here); that these are the hatching eggs is a guess (Jabbithole saw the W-671 Hatchlings, 194 sightings, in packs at the same places); small or large alternating: guess', 'faction1': 248, 'faction2': 248, 'level': 1},
    {'id': 'p3-60', 'creature_id': 69132, 'name': 'Xenobite Egg Large', 'position': [9471.0, -770.5, -6035.0], 'yaw': 71.57, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 69132 / 69133 "Xenobite Egg Large / Small - Fragment Zero - Spawns Xenobite" (faction 248, level 1, no veteran row) (derived): the eggs a hatchling comes out of (death_spawns); the place is one of the egg places Jabbithole saw (Datacube https://datacube.nexus/#/creatures/28247 and 28351, both seen on each place, so small or large by chance) not taken by one of the 31 measured eggs of objective 4632 (none of them within 2.5 m), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here); that these are the hatching eggs is a guess (Jabbithole saw the W-671 Hatchlings, 194 sightings, in packs at the same places); small or large alternating: guess', 'faction1': 248, 'faction2': 248, 'level': 1},
    {'id': 'p3-61', 'creature_id': 69133, 'name': 'Xenobite Egg Small', 'position': [9474.0, -770.5, -6034.0], 'yaw': -108.43, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 69132 / 69133 "Xenobite Egg Large / Small - Fragment Zero - Spawns Xenobite" (faction 248, level 1, no veteran row) (derived): the eggs a hatchling comes out of (death_spawns); the place is one of the egg places Jabbithole saw (Datacube https://datacube.nexus/#/creatures/28247 and 28351, both seen on each place, so small or large by chance) not taken by one of the 31 measured eggs of objective 4632 (none of them within 2.5 m), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here); that these are the hatching eggs is a guess (Jabbithole saw the W-671 Hatchlings, 194 sightings, in packs at the same places); small or large alternating: guess', 'faction1': 248, 'faction2': 248, 'level': 1},
    {'id': 'p3-62', 'creature_id': 69132, 'name': 'Xenobite Egg Large', 'position': [9477.0, -772.5, -6054.0], 'yaw': -43.62, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 69132 / 69133 "Xenobite Egg Large / Small - Fragment Zero - Spawns Xenobite" (faction 248, level 1, no veteran row) (derived): the eggs a hatchling comes out of (death_spawns); the place is one of the egg places Jabbithole saw (Datacube https://datacube.nexus/#/creatures/28247 and 28351, both seen on each place, so small or large by chance) not taken by one of the 31 measured eggs of objective 4632 (none of them within 2.5 m), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here); that these are the hatching eggs is a guess (Jabbithole saw the W-671 Hatchlings, 194 sightings, in packs at the same places); small or large alternating: guess', 'faction1': 248, 'faction2': 248, 'level': 1},
    {'id': 'p3-63', 'creature_id': 69133, 'name': 'Xenobite Egg Small', 'position': [9480.0, -771.5, -6051.0], 'yaw': -104.66, 'phase': 3, 'provenance': 'guess', 'basis': 'Creature2 69132 / 69133 "Xenobite Egg Large / Small - Fragment Zero - Spawns Xenobite" (faction 248, level 1, no veteran row) (derived): the eggs a hatchling comes out of (death_spawns); the place is one of the egg places Jabbithole saw (Datacube https://datacube.nexus/#/creatures/28247 and 28351, both seen on each place, so small or large by chance) not taken by one of the 31 measured eggs of objective 4632 (none of them within 2.5 m), from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here); that these are the hatching eggs is a guess (Jabbithole saw the W-671 Hatchlings, 194 sightings, in packs at the same places); small or large alternating: guess', 'faction1': 248, 'faction2': 248, 'level': 1},
    {'id': 'p0-51', 'creature_id': 70045, 'name': 'DATACUBE: Unpleasant Surprise', 'position': [9604, -812.5, -6483], 'yaw': 0.0, 'phase': 0, 'provenance': 'guess', 'basis': 'Creature2 70045 "DATACUBE: Unpleasant Surprise" (Datacube 814, faction 219) (derived); Jabbithole saw it as "DATACUBE: Enhanced Skeech", its name in an older client, linked to the same Datacube 814 (derived); the place is that one retail sighting in the Life-Overseer\'s Creche from the Jabbithole archive (its coordinates table: x, y, z of each sighting in whole metres, the height cut toward zero, so 0.5 m lower here), Datacube https://datacube.nexus/#/creatures/28163 (derived)', 'faction1': 219, 'faction2': 219}
]


def jabbithole_places():
    for s in b.spawns:
        if s['id'] in JABBITHOLE_PLACES:
            s['position'], s['basis'] = JABBITHOLE_PLACES[s['id']]
    for s in JABBITHOLE_EXTRA:
        b.spawns.append(dict(s))
        if not (isinstance(s['creature_id'], dict) and s['creature_id'].get('normal') is None):
            b.counts[s['phase']] = b.counts.get(s['phase'], 0) + 1


if __name__ == '__main__':
    jabbithole_places()
    b.write()
