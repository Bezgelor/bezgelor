META = {
    'name': "Stormtalon's Lair",
    'kind': 'dungeon',
    'level': {'normal_creature_level': 20, 'queue_min': 20, 'portal_level_range': [17, 20], 'veteran_creature_level': 50, 'prime_queue_level': 50},
    'difficulties': {
        'normal': {'creature_tier': 1, 'matching_game_map_id': 10},
        'veteran': {'creature_tier': 5, 'note': 'veteran rows are the tier-5 Creature2 rows; the client in this build only queues them as Prime'},
        'prime': {'matching_game_map_ids': [15, 123], 'note': 'no Prime creature rows; veteran rows scaled by World.primeLevelMax=15 (derived, World 382)'},
    },
    'expected_completion_minutes': 35,
    'timer_bonus_minutes': 40,
}

ENTRANCES = [
    {'label': 'instance start (players appear here)', 'wl': 17697, 'source': 'guess',
     'basis': 'WorldLocation2 17697 and 1275 share one position (15.8, 8.9, -5.3) at the south end of the map, the pattern NF uses for two-team map_entrance rows; nothing else references them. The progression runs north from here.'},
    {'label': 'open-world entrance portal in Galeras (world 51)', 'position': [5597.289, -997.7077, -1787.267], 'yaw': -33.3, 'source': 'derived',
     'basis': 'NF world DB retail capture, nf-worlddb/repo/Alizar/Galeras.sql line 26870: creature 23700 (InstancePortal 13 "Enter Stormtalon\'s Lair"), world 51 area 937, rotation -0.5809 rad.'},
]

ANCHOR_USE = {
    17697: 'instance start (guess)', 1275: 'instance start, second team (guess)', 1286: 'start area, unknown',
    12785: 'quest location link "Stormtalon\'s Lair" (Quest2 5497 receiver)',
    38051: 'intro: Thundercall High Priest vignette (guess)', 38056: 'intro: High Priest on the ledge (guess)',
    38053: 'intro: zealot rush spawn (guess)', 38054: 'intro: zealot rush spawn (guess)', 38055: 'intro: zealot rush spawn (guess)',
    12657: 'intro: zealot rush centre (guess)', 20524: 'objective 539 Survive the Thundercall Pell Zealots',
    12733: 'objective 312 Blade-Wind the Invoker',
    28625: 'Thundercall Channeler ring (guess: faces the boss)', 28626: 'Thundercall Channeler ring (guess)', 28627: 'Thundercall Channeler ring (guess)', 28628: 'Thundercall Channeler ring (guess)',
    12819: 'east approach to Blade-Wind, unknown (guess: sentinel posts)', 12820: 'east approach to Blade-Wind, unknown', 12821: 'east approach to Blade-Wind, unknown',
    17904: 'objective 555 Thundercall Data Altar', 48039: 'datacube Power Conduit (guess)',
    17911: 'objective 464 prisoner cages area (r80)', 12681: 'prisoner cage (guess)', 12682: 'prisoner cage (guess)', 12683: 'prisoner cage (guess)', 48768: 'prisoner cage (guess)', 48772: 'prisoner cage (guess)',
    48770: 'prisoner (guess, pairs with cage 12682)', 48771: 'prisoner (guess, pairs with cage 12681)', 12957: 'prisoner area, unknown',
    20747: 'objective 559 launch pads area (r80)', 25667: 'objective 828 Overseer Drift-Catcher', 24441: "Drift-Catcher's Treasure (guess)",
    20740: 'objective 558/4867 Improvement Construction Platform (Holo-Crypt)', 20741: 'Holo-Crypt (guess)',
    28443: 'Aethros pull-in teleport target (Spell4 45341)', 29164: 'Aethros pull-in teleport target', 29165: 'Aethros pull-in teleport target', 29166: 'Aethros pull-in teleport target', 29167: 'Aethros pull-in teleport target',
    12734: 'objective 313 Aethros', 48040: 'datacube Elemental Stabilization (guess)',
    45700: 'Aethros arena east exit (guess: door 36078)', 45701: 'Aethros arena south-east, unknown',
    12736: 'objective 314/540 Stormtalon arena (r25)', 27478: 'Stormtalon arena volume (r25)', 12730: 'Stormtalon perch (guess)', 12729: 'Thundercall High Priest, summoning (guess)',
    28732: 'Stormtalon arena centre, unknown', 48041: 'datacube Divine Incubation (guess)', 51099: 'arena approach, unknown',
    17903: 'objective 556 Arcanist Breeze-Binder', 25668: 'Breeze-Binder area, unknown',
    50168: 'exit portal after Stormtalon (guess)', 50145: 'beyond the arena, unknown',
    13127: 'deep below the Aethros arena (y -86): fall volume or respawn (guess)', 28430: 'far south (z -143), unknown',
}

DOORS = [
    {'creature': 35180, 'opens_on_objective': 312, 'wl': 12820, 'offset': [12, 0, 0], 'source': 'guess',
     'basis': 'Creature2 35180 "e312 - Stone wall - Blade-Wind Door"; tied to objective 312 by its eNNN tag. Placement guessed on the east approach (WL12819-12821 line up north-south there).'},
    {'creature': 40735, 'opens_on_objective': None, 'wl': 28443, 'offset': [-6, 0, 0], 'source': 'guess',
     'basis': 'Creature2 40735 "e313 - Stone Wall Entrance - Aethros Door": closes the arena entrance during the fight. Placed just west of the pull-in teleport target WL28443, which is where players are pulled back to.'},
    {'creature': 36078, 'opens_on_objective': 313, 'wl': 45700, 'source': 'guess',
     'basis': 'Creature2 36078 "e313 - Stone Wall - Aethros Door" opens when objective 313 completes; placed at the east edge of the arena (WL45700), the side that faces Stormtalon.'},
    {'creature': 36079, 'opens_on_objective': 314, 'wl': 50168, 'offset': [-6, 0, -6], 'source': 'guess',
     'basis': 'Creature2 36079 "e314 - Stone Wall - Stormtalon Door"; guessed between the arena and the exit portal.'},
]

SPAWNS = [
    # bosses
    {'id': 'stl-invoker', 'label': 'Blade-Wind the Invoker (boss 1)', 'creature': {'normal': 17160, 'veteran': 33405}, 'wl': 12733, 'encounter': 'blade_wind', 'role': 'boss', 'source': 'guess',
     'basis': 'At the objective 312 anchor WorldLocation2 12733 (derived); that the boss stands on the anchor is a guess.'},
    {'id': 'stl-channeler-1', 'label': 'Thundercall Channeler', 'creature': {'normal': 17173, 'veteran': 34702}, 'wl': 28625, 'encounter': 'blade_wind', 'role': 'add', 'source': 'guess',
     'basis': 'Four WorldLocation2 rows (28625-28628) ring the boss at 16-20 units, each facing it; Spell4 26613/63331 show channelers holding his Sonic Barrier.'},
    {'id': 'stl-channeler-2', 'label': 'Thundercall Channeler', 'creature': {'normal': 17173, 'veteran': 34702}, 'wl': 28626, 'encounter': 'blade_wind', 'role': 'add', 'source': 'guess', 'basis': 'See stl-channeler-1.'},
    {'id': 'stl-channeler-3', 'label': 'Thundercall Channeler', 'creature': {'normal': 17173, 'veteran': 34702}, 'wl': 28627, 'encounter': 'blade_wind', 'role': 'add', 'source': 'guess', 'basis': 'See stl-channeler-1.'},
    {'id': 'stl-channeler-4', 'label': 'Thundercall Channeler', 'creature': {'normal': 17173, 'veteran': 34702}, 'wl': 28628, 'encounter': 'blade_wind', 'role': 'add', 'source': 'guess', 'basis': 'See stl-channeler-1.'},
    {'id': 'stl-aethros', 'label': 'Aethros (boss 2)', 'creature': {'normal': 17166, 'veteran': 32703}, 'wl': 12734, 'encounter': 'aethros', 'role': 'boss', 'source': 'guess',
     'basis': 'At the objective 313 anchor WorldLocation2 12734 (derived).'},
    {'id': 'stl-aethros-pull-unit', 'label': 'Aethros Invisible Pull Unit', 'creature': 46689, 'wl': 12734, 'offset': [0, 0, 0], 'encounter': 'aethros', 'role': 'helper', 'source': 'guess',
     'basis': 'Creature2 46689 casts Spell4 45341 (teleport to WorldLocation2 28443); placed with the boss.'},
    {'id': 'stl-aethros-noncombat', 'label': 'Aethros (non-combat stand-in)', 'creature': {'normal': 32937, 'veteran': 34034}, 'wl': 12734, 'encounter': 'aethros', 'role': 'helper', 'source': 'guess',
     'basis': 'Creature2 32937/34034 "Invisible Unit for Aethros Non-Combat": present before the pull; same anchor as the boss.'},
    {'id': 'stl-stormtalon', 'label': 'Stormtalon (final boss)', 'creature': {'normal': 17163, 'veteran': 33406}, 'wl': 12730, 'encounter': 'stormtalon', 'role': 'boss', 'source': 'guess',
     'basis': 'WorldLocation2 12730 sits 8 units above the arena volume WL12736 (r25, objective 314); a summoned flyer arriving on a perch fits. Guess.'},
    {'id': 'stl-stormtalon-facility', 'label': 'Invis Unit for Facility (Stormtalon)', 'creature': 36707, 'wl': 12736, 'encounter': 'stormtalon', 'role': 'helper', 'source': 'guess',
     'basis': 'Creature2 36707 "e314 - Invis Unit for Facility - Boss"; arena centre.'},
    {'id': 'stl-high-priest-summon', 'label': 'Thundercall High Priest (summoning ritual, flavour)', 'creature': {'normal': 17196, 'veteran': 34706}, 'wl': 12729, 'encounter': 'stormtalon', 'role': 'flavour', 'source': 'guess',
     'basis': 'Creature2 17196 "e540 - Thundercall High-Priest - Flavor" belongs to objective 540 (enter the arena volume). WL12729 is the unassigned anchor at the arena edge.'},
    {'id': 'stl-incubator', 'label': "Stormtalon's Thunder-Incubator", 'creature': 17209, 'wl': 28732, 'encounter': 'stormtalon', 'role': 'flavour', 'source': 'guess',
     'basis': 'Creature2 17209 "e540 - Stormtalon\'s Thunder-Incubator"; placed at the unassigned arena anchor WL28732.'},
    # minibosses
    {'id': 'stl-breeze-binder', 'label': 'Arcanist Breeze-Binder (optional miniboss)', 'creature': {'normal': 24474, 'veteran': 34711}, 'wl': 17903, 'encounter': 'breeze_binder', 'role': 'miniboss', 'source': 'guess',
     'basis': 'At the objective 556 anchor WorldLocation2 17903 (derived).'},
    {'id': 'stl-drift-catcher', 'label': 'Overseer Drift-Catcher (optional miniboss)', 'creature': {'normal': 33361, 'veteran': 33362}, 'wl': 25667, 'encounter': 'drift_catcher', 'role': 'miniboss', 'source': 'guess',
     'basis': 'At the objective 828 anchor WorldLocation2 25667 (derived).'},
    {'id': 'stl-drift-catcher-treasure', 'label': "Drift-Catcher's Treasure", 'creature': 33364, 'wl': 24441, 'role': 'object', 'source': 'guess',
     'basis': 'Creature2 33364 "e829 - Drift-Catcher\'s Treasure"; WL24441 is the only unassigned anchor near the miniboss.'},
    # objective objects
    {'id': 'stl-data-altar', 'label': 'Thundercall Data Altar', 'creature': 24314, 'wl': 17904, 'role': 'object', 'source': 'derived',
     'basis': 'Objective 555 (ActivateTargetGroupChecklist, TG2978 -> Creature2 24314) anchored at WorldLocation2 17904.'},
    {'id': 'stl-construction-platform', 'label': 'Improvement Construction Platform', 'creature': 27244, 'wl': 20740, 'role': 'object', 'source': 'derived',
     'basis': 'Objectives 558 and 4867 anchored at WorldLocation2 20740; Creature2 27244 "e558 - Improvement Construction Platform".'},
    {'id': 'stl-cage-1', 'label': 'Thundercall Cage (prisoner)', 'creature': 17191, 'wl': 12681, 'role': 'object', 'source': 'guess',
     'basis': 'Objective 464 needs 5 cages (TG1661 -> 17191) inside WL17911 r80; eight unassigned anchors sit in that circle, two pairs coincide (cage + prisoner).'},
    {'id': 'stl-cage-2', 'label': 'Thundercall Cage (prisoner)', 'creature': 17191, 'wl': 12682, 'role': 'object', 'source': 'guess', 'basis': 'See stl-cage-1.'},
    {'id': 'stl-cage-3', 'label': 'Thundercall Cage (prisoner)', 'creature': 17191, 'wl': 12683, 'role': 'object', 'source': 'guess', 'basis': 'See stl-cage-1.'},
    {'id': 'stl-cage-4', 'label': 'Thundercall Cage (prisoner)', 'creature': 17191, 'wl': 48768, 'role': 'object', 'source': 'guess', 'basis': 'See stl-cage-1.'},
    {'id': 'stl-cage-5', 'label': 'Thundercall Cage (prisoner)', 'creature': 17191, 'wl': 48772, 'role': 'object', 'source': 'guess', 'basis': 'See stl-cage-1.'},
    {'id': 'stl-prisoner-1', 'label': 'Thundercall Sacrificial Prisoner', 'creature': 17046, 'wl': 12681, 'role': 'flavour', 'source': 'guess', 'basis': 'One prisoner per cage (Creature2 17046 "e464 - ... Prisoner").'},
    {'id': 'stl-prisoner-2', 'label': 'Thundercall Sacrificial Prisoner', 'creature': 17046, 'wl': 12682, 'role': 'flavour', 'source': 'guess', 'basis': 'See stl-prisoner-1.'},
    {'id': 'stl-prisoner-3', 'label': 'Thundercall Sacrificial Prisoner', 'creature': 17046, 'wl': 12683, 'role': 'flavour', 'source': 'guess', 'basis': 'See stl-prisoner-1.'},
    {'id': 'stl-prisoner-4', 'label': 'Thundercall Sacrificial Prisoner', 'creature': 17046, 'wl': 48768, 'role': 'flavour', 'source': 'guess', 'basis': 'See stl-prisoner-1.'},
    {'id': 'stl-prisoner-5', 'label': 'Thundercall Sacrificial Prisoner', 'creature': 17046, 'wl': 48772, 'role': 'flavour', 'source': 'guess', 'basis': 'See stl-prisoner-1.'},
    {'id': 'stl-launch-pad-1', 'label': 'Launch Pad', 'creature': 31587, 'wl': 20747, 'offset': [-20, 0, 0], 'role': 'object', 'source': 'guess',
     'basis': 'Objective 559 needs 2 Launch Pads (TG3679 -> 31587) inside WL20747 r80; exact spots unknown.'},
    {'id': 'stl-launch-pad-2', 'label': 'Launch Pad', 'creature': 31587, 'wl': 20747, 'offset': [20, 0, 0], 'role': 'object', 'source': 'guess', 'basis': 'See stl-launch-pad-1.'},
    {'id': 'stl-datacube-1', 'label': 'DATACUBE: Power Conduit', 'creature': 37704, 'wl': 48039, 'role': 'object', 'source': 'guess',
     'basis': 'Three consecutive unassigned anchors (48039-48041) sit one per boss area; the three datacubes are named for the conduit, Aethros and the incubator.'},
    {'id': 'stl-datacube-2', 'label': 'DATACUBE: Elemental Stabilization', 'creature': 37705, 'wl': 48040, 'role': 'object', 'source': 'guess', 'basis': 'See stl-datacube-1.'},
    {'id': 'stl-datacube-3', 'label': 'DATACUBE: Divine Incubation', 'creature': 37706, 'wl': 48041, 'role': 'object', 'source': 'guess', 'basis': 'See stl-datacube-1.'},
    {'id': 'stl-exit-portal', 'label': "Leave Stormtalon's Lair (portal)", 'creature': 40770, 'wl': 50168, 'role': 'portal', 'source': 'guess',
     'basis': 'Creature2 40770 (InstancePortal 41, type 3); WL50168 is the unassigned anchor just past the arena.'},
    # intro
    {'id': 'stl-intro-high-priest', 'label': 'Thundercall High Priest (intro vignette)', 'creature': 24315, 'wl': 38056, 'role': 'flavour', 'source': 'guess',
     'basis': 'Creature2 24315 "e539 - Thundercall High-Priest - Flavor" belongs to the intro objective 539; WL38056 is the highest point (y 17) of the intro anchor cluster. Spell4 72198 "[STL] Intro Vignette - Teleport" despawns him.'},
    {'id': 'stl-intro-candidate', 'label': 'Sacrificial Candidate (intro flavour)', 'creature': 47441, 'wl': 38051, 'role': 'flavour', 'source': 'guess',
     'basis': 'Creature2 47441 "e540 - Sacrificial Candidate"; placed at the remaining intro anchor.'},
]

# trash packs: compositions from Creature2 roles and the objective counts; placements are guesses along the route
PACKS = [
    {'id': 'stl-intro-zealots', 'label': 'Thundercall Pell Zealots (intro rush, objective 539 counts 12)', 'wl': 12657, 'radius': 8,
     'members': [(17153, 34689, 6), (17154, 34690, 6)], 'source': 'guess',
     'basis': 'Objective 539 "Survive the rush of Thundercall Pell Zealots" counts 12 kills; Acolytes (17153) and Disciples (17154) are the only rank-1 (fodder) Pell and use faction 587 like a separate wave group.'},
]

SL = 'https://wildstaronline-archive.fandom.com/wiki/Stormtalon%27s_Lair'
BW = 'https://wildstaronline-archive.fandom.com/wiki/Blade_Wind_the_Invoker'
AE = 'https://wildstaronline-archive.fandom.com/wiki/Aethros'
ST = 'https://wildstaronline-archive.fandom.com/wiki/Stormtalon'
DU = 'https://web.archive.org/web/2015/http://dulfy.net/2014/07/07/wildstar-veteran-stormtalons-lair-dungeon-guide/'
RL = 'https://wildstar.fandom.com/wiki/Patch_09/29/2015'
JH = 'https://web.archive.org/web/2016/http://www.jabbithole.com/public-events/the-birth-of-a-corrupted-god-145'
GS = 'https://www.gameskinny.com/tips/wildstar-dungeon-guide-stormtalons-lair/'

PACKS += [
    {'id': 'stl-pre-invoker-sentinels', 'label': 'Thundercall Sentinel + Shaman pair (front of the Invoker chamber)', 'wl': 12820, 'offset': [25, 0, 0], 'radius': 3,
     'members': [(36758, 37140, 1), (34697, 37145, 1)], 'source': 'guess',
     'basis': 'Sentinel and Shaman are always paired (reference ' + SL + '); the front of the Invoker chamber must be cleared first (reference ' + SL + '). Position: 25 units east of the east-approach anchors.'},
    {'id': 'stl-pre-invoker-stormwatcher', 'label': 'Thundercall Storm-Watcher + 2 Thunderbeak Fleshrippers', 'wl': 12733, 'offset': [55, 0, -30], 'radius': 4,
     'members': [(36862, 37144, 1), (36861, 37143, 2)], 'source': 'guess',
     'basis': 'A Storm-Watcher cluster stood before the Invoker until Reloaded replaced it with a patrolling Storm-Weaver (reference ' + RL + '). Position is a guess on the approach.'},
    {'id': 'stl-ledge-tempest', 'label': 'Skyborn Tempest (holocrypt ledge, launch pads)', 'wl': 20747, 'radius': 0,
     'members': [(36859, 37142, 1)], 'source': 'guess',
     'basis': 'A Tempest and a Pell + Vulcarrion cluster were on the holocrypt ledge before Reloaded (reference ' + RL + '); the ledge is reached by a bouncy pad (reference ' + SL + ') and the launch pads objective is anchored at WL20747.'},
    {'id': 'stl-prisoner-tempests', 'label': 'Skyborn Tempests in the prisoner room', 'wl': 17911, 'offset': [25, 0, 0], 'radius': 12,
     'members': [(36859, 37142, 2)], 'source': 'guess',
     'basis': 'Aethros follows "the room where the prisoners and the first Skyborn Tempests are found" (reference ' + SL + ').'},
    {'id': 'stl-caged-stormweaver', 'label': 'Thundercall Storm-Weaver (caged, before Aethros; removed in Reloaded)', 'wl': 28443, 'offset': [-15, 0, 0], 'radius': 0,
     'members': [(36796, 37141, 1)], 'source': 'guess',
     'basis': 'A caged Storm-Weaver stood before Aethros until Reloaded (reference ' + RL + '); placed outside the arena entrance (WL28443 is the pull-in target at the entrance).'},
    {'id': 'stl-ramp-sentinels', 'label': 'Thundercall Sentinel + Shaman pair (ramp to Stormtalon)', 'wl': 45700, 'offset': [20, 10, 20], 'radius': 3,
     'members': [(36758, 37140, 1), (34697, 37145, 1)], 'source': 'guess',
     'basis': 'Stormtalon is reached by a large circular ramp after Aethros (reference ' + SL + '); trash composition is a guess.'},
]

ENCOUNTERS = [
    {'id': 'blade_wind', 'name': 'Blade-Wind the Invoker', 'objective_id': 312, 'creature': {'normal': 17160, 'veteran': 33405},
     'spell_patterns': [r'e312'],
     'interrupt_armor': {'normal': 2, 'veteran': 2, 'source': 'reference', 'basis': BW},
     'enrage': {'source': 'reference', 'basis': 'no enrage timer documented (' + BW + ', ' + DU + ')'},
     'phases': [
         {'phase': 1, 'from_pct': 100, 'to_pct': 60, 'rotation': ['Arcane Bolt (38818) auto-attack', 'Veteran: Lightning Strike (38751) on a random player', 'Thunder Cross (38786 N / 63231 V), interruptible (MoO)'],
          'notes': '4 Thundercall Channelers are invulnerable and channel into him (Sonic Barrier 26613 on them).', 'source': 'reference', 'basis': BW + ' ; timings are guesses'},
         {'phase': 2, 'from_pct': 60, 'to_pct': None, 'trigger': 'health <= 60% (reference ' + BW + '; 55% per ' + DU + ', 50% per ' + GS + ')',
          'rotation': ['Veteran: Static Discharge (26633) disarm', 'Sonic Barrier (36601, 5.5 s cast) makes him invulnerable', 'Normal: Static Field and Lightning Strike; Veteran guide: two Strikes then one Cross'],
          'notes': 'Normal: Channelers become attackable after transfer. Lightning Strike adds damage and Vulnerability (63171). Only Veteran needs the hit to remove 26613 (Spell4Effects 158985). Each death spawns Static Wisps (36598); ring counts are estimates.', 'source': 'reference', 'basis': BW + ' ; ' + DU},
         {'phase': 3, 'trigger': 'all 4 Channelers dead', 'rotation': ['Veteran: Static Discharge (26633) disarm, threat reset', 'Lightning Strike', 'Electrostatic Pulse (39074) replaces Thunder Cross; veteran casts it 3 times in a row'],
          'source': 'reference', 'basis': BW + ' ; ' + DU},
     ],
     'adds': [{'creature_id': {'normal': 17173, 'veteran': 34702}, 'name': 'Thundercall Channeler', 'count': 4}, {'creature_id': {'normal': 36598, 'veteran': 67379}, 'name': 'Static Wisp', 'count': 9}],
     'implementation': 'Creature script on 17160: health trigger at 60% -> cast 36601, set channelers attackable; on each channeler death spawn the next wisp ring; when 4 channelers are dead -> phase 3. Lightning Strike targets a player; if a channeler is inside the 5 m circle when 39935/63331 fire, the strike makes it vulnerable. Leaving his range resets (reference ' + BW + ').'},
    {'id': 'aethros', 'name': 'Aethros', 'objective_id': 313, 'creature': {'normal': 17166, 'veteran': 32703},
     'spell_patterns': [r'e313'],
     'interrupt_armor': {'normal': 'infinite except during Tempest (2)', 'veteran': 'infinite except during Tempest (3)', 'source': 'reference', 'basis': AE + ' ; ' + DU},
     'enrage': {'source': 'reference', 'basis': 'Tempest risks a wipe if the 30 s (normal, Spell4 39682) / 15 s (veteran, Spell4 63114) cast completes (' + AE + ')'},
     'phases': [
         {'phase': 1, 'from_pct': 100, 'to_pct': 75, 'rotation': ['Swing/Swipe autos (70404/70405)', 'Torrent (36028 -> 36042, 6.5 m circle under every player)'], 'source': 'reference', 'basis': AE},
         {'phase': 'gusts', 'trigger': 'Normal: near 75% and 35% (7Fbvt6f3QpJBAxkR fight 10); older guides give 25% for wave two', 'rotation': ['Air Shift (26621, 2 s): he vanishes', '3 Gusts of Aethros (17316 N / 34707 V); veteran Gusts cast Static Shock (63141) and drop Static Field pools (63142, summons 56577)'],
          'source': 'reference', 'basis': AE + ' (3 gusts; 4 per ' + GS + ')'},
         {'phase': 'tempest', 'trigger': 'all Gusts dead', 'rotation': ['Pull to Location (45341): everyone teleported to WorldLocation2 28443 at the entrance', 'Tempest (39682 N 30 s / 63114 V 15 s) channel, interruptible (IA 2 N / 3 V, no regen)', 'Aethros Twisters (31592) sweep the side walls (Twister 39649)', 'Thunderbolt (Gauntlet) 39662 bolts walk out along set paths', 'interrupt -> Moment of Opportunity (39683, Vulnerability 5 s), then Torrent'],
          'source': 'reference', 'basis': AE + ' ; ' + DU},
         {'phase': 'final', 'trigger': 'second Tempest interrupted', 'rotation': ['phase 1 kit plus Thunderbolt (39730); tornadoes keep sweeping until he dies; he teleports around (Air Shift - Teleport Random 70570)'], 'source': 'reference', 'basis': AE + ' ; ' + DU},
     ],
     'adds': [{'creature_id': {'normal': 17316, 'veteran': 34707}, 'name': 'Gust of Aethros', 'count': 3}, {'creature_id': {'normal': 31592, 'veteran': 34712}, 'name': 'Aethros Twister', 'count': 'guess: 2-4, one lane per side wall'}],
     'implementation': 'Creature script on 17166: thresholds 75% and 35% -> cast 26621, hide (or swap to the non-combat unit 32937), spawn 3 gusts; on last gust death -> cast 45341 (pull) then start the Tempest channel at the back of the room; Twisters patrol the side walls during Tempest and after the second one. Challenges 2381/2487 (Swift Sweeper, gusts dead within 15 s) and 844 (nobody caught by a tornado) are script objectives.'},
    {'id': 'stormtalon', 'name': 'Stormtalon', 'objective_id': 314, 'creature': {'normal': 17163, 'veteran': 33406},
     'spell_patterns': [r'e314'],
     'interrupt_armor': {'normal': 'infinite except Static Wave: Spell4 40016 sets it to 3 for 16 s', 'veteran': 'Spell4 40016 sets 5 for 16 s', 'source': 'derived',
                         'basis': 'Spell4 40016 "Sets Interrupt Armor to 3 for 16 seconds" (UnitPropertyModifier InterruptArmorThreshold 3.0 normal / 5.0 veteran). Guides say 2 IA (3 interrupts) normal and 4 IA (5 interrupts) veteran (' + ST + ', ' + GS + ', ' + DU + '); the client value matches the number of interrupts needed (guess).'},
     'enrage': {'source': 'reference', 'basis': 'Static Charge stacks are permanent on veteran: a soft enrage (' + ST + '); +5% damage per stack after Reloaded (' + RL + '), Spell4 63127 DmgDealtPhys +0.05 (derived).'},
     'phases': [
         {'phase': 'intro', 'trigger': 'a player enters the arena volume (objective 540, WorldLocation2 12736 r25)', 'rotation': ['he drops from an egg on the ceiling'], 'source': 'reference', 'basis': ST},
         {'phase': 1, 'from_pct': 100, 'to_pct': 55, 'rotation': ['Swipe/Chomp (39579/39580, 23 m cones with snare; veteran adds Electric Charge 70501, +10% damage taken)', 'Lightning Strike (39596 via 40647; veteran target selector 63157)', 'Static Charge (39613 N instant / 63127 V 2 s cast) stacks; at 5 stacks Lightning Storm (39825 -> 39826 pools) which removes the stacks (SpellForceRemove 39613)'],
          'source': 'reference', 'basis': ST + ' ; ' + DU},
         {'phase': 'static_wave', 'trigger': 'Normal: timed until Eye (KxFvVqThg61zN8n7 fight 13); ~87% and ~61% on veteran (' + DU + ')', 'rotation': ['walks to the centre', 'Thunder Call (39633): knockback, stun (77340) and knockdown (77339)', 'Interrupt Armor (40016)', 'Static Wave (39681): 10 s channel, a ring closing from 63-70 m to 0-70 m in 1 s steps', 'not interrupted -> PBAE explosion (40014, 70 m)', 'interrupted -> stunned for the rest of the channel (MoO)'],
          'source': 'reference', 'basis': ST + ' ; ' + DU + ' ; ring sizes derived from TelegraphDamage 2285-2567'},
         {'phase': 'eye_of_the_storm', 'trigger': 'Normal: near 55% then about every 30 s (KxFvVqThg61zN8n7 fight 13); older guide: 50% (' + ST + '); 55%, 30%, 5% on veteran (' + DU + ')', 'rotation': ['Thunder Call', 'Lightning Rod (39793): one player is snared for 15 s; Lightning Rod proxy (39796) is a 15 s ring 14-100 m around them, so everyone outside 14 m of that player takes damage', 'Thunder Call 2 (39891): a lightning strike on the target every second from 6 s to 13 s, i.e. the storm chases them', 'veteran: the target is disoriented (63801)'],
          'source': 'reference', 'basis': ST + ' (mechanic) ; the mapping of Eye of the Storm to the Lightning Rod spells is a guess from their shapes and durations'},
     ],
     'adds': [],
     'implementation': 'Creature script on 17163: on aggro start the Static Charge cycle (5 stacks -> Lightning Storm); Normal: finish any committed Wave before starting Eye, then resume attacks between Eyes. A Wave needs an interrupt after the armor is depleted. The arena volume (WorldLocation2 12736, r25) completes objective 540 and starts the summoning.'},
    {'id': 'breeze_binder', 'name': 'Arcanist Breeze-Binder (optional, random)', 'objective_id': 556, 'creature': {'normal': 24474, 'veteran': 34711},
     'spell_patterns': [r'Breeze-Binder', r'Gust Convergence', r'Manifest Cyclone', r'Miniboss - 2HL Staff'],
     'interrupt_armor': {'normal': 2, 'veteran': 2, 'source': 'reference', 'basis': SL + ' ; Reloaded set normal to 1 (' + RL + ')'},
     'phases': [{'phase': 1, 'rotation': ['Slice/Slash autos (74649/74650)', 'Manifest Cyclone (63477 N / 63493 V) on 2 players, 2 IA', 'Gust Convergence (39979): stun + 3 Skyborn Gusts (36854), 20 s cooldown after Reloaded'], 'source': 'reference', 'basis': SL + ' ; ' + RL}],
     'notes': 'Only one of the two minibosses spawns per run (reference ' + SL + '). Killing him gives the encryption key for the Data Altar (objective 555).',
     'implementation': 'Random choice between objectives 556 and 828 at instance creation; spawn the other miniboss slot as a regular mob.'},
    {'id': 'drift_catcher', 'name': 'Overseer Drift-Catcher (optional, random)', 'objective_id': 828, 'creature': {'normal': 33361, 'veteran': 33362},
     'spell_patterns': [r'Drift-Catcher', r'Electro', r'Storm Shield'],
     'interrupt_armor': {'normal': '2 (3 per ' + SL + ')', 'veteran': 2, 'source': 'reference', 'basis': DU + ' ; Reloaded set normal to 1 (' + RL + ')'},
     'phases': [{'phase': 1, 'rotation': ['Arcane Bolt (74651)', 'Electro Storm (39966 -> 39969 rectangles, knockback via Electro Pulse 39967); veteran Storm Shield absorb (63627) must break before he can be interrupted', 'Static Paroxysm'], 'source': 'reference', 'basis': SL + ' ; ' + DU}],
     'notes': 'Patrols a large circle on the ledge reached by the bouncy pad (reference ' + SL + ').'},
]

SOURCES = [SL, BW, AE, ST, DU, RL, JH, GS, 'https://wildstaronline-archive.fandom.com/wiki/Stormtalon%27s_Lair_(cave)', 'https://wildstar.fandom.com/wiki/Patch_03/08/2017']
