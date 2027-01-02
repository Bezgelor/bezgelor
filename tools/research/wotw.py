#!/usr/bin/env python3
"""War of the Wilds, Level 1 and Level 2 (docs/research/2026-10-13-war-of-the-wilds.md).

Patches apps/bezgelor_data/priv/data/instances/war-of-the-wilds.json (the research pass is docs/dungeons/war-of-the-wilds.md) and writes the adventure's public
event definitions (public_event_dungeons.json: events 158, 165, 170, 171, 175, 176). Every value carries a label: derived (client tables), reference (an archived
public source, the URL in the basis) or guess.

    python3 -I tools/research/wotw.py

Needs the research cache (tools/research/q.py; RESEARCH_CACHE=...) for creature rows and spell metadata, and wotw_jh.py (the facts of the archived Jabbithole pages;
`wotw_jh_build.py` rebuilds it from the page cache).
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from wotw_common import *  # noqa: F401,F403,E402
from wotw_common import (DOC_PATH, DATA, canonicalise, N, V, A, off, ring, ids, cname, vet_of, AW, TTH, OC, JHE, UI, PATCH, ab, ph, JH, dist, lerp)  # noqa: E402
import wotw_events as WE  # noqa: E402
import wotw_bosses as WB  # noqa: E402
import wotw_kits as WK  # noqa: E402

START_BASIS = ('WorldLocation2 38048, the middle of the line 38046-38050 in the Coldburrow Cavern (derived rows: five places 3 to 5 m apart with one facing, as a party arrives; '
               'a contributed world database starts the group there): where the group arrives (guess). Not 20275, where the direction arrow of "Kill Rootbrutes" ends (QuestDirection 702)')
EXIT_BASIS = ('Creature2 36869 "Exit Simulation - Adventure - Exits Instance" (derived: the exit that every adventure shares): beside the way in and beside the Skeech base (guess)')


def static_spawn(sid, cid, name, pos, basis, faction=None, role='npc', **extra):
    s = {'id': sid, 'creature_id': ids(cid), 'name': name, 'position': pos, 'yaw': 0.0, 'provenance': 'guess', 'basis': basis, 'role': role, 'phase': 0}
    s.update(extra)
    if faction:
        s['faction1'] = faction
        s['faction2'] = faction
    return s


# -- the places ---------------------------------------------------------------------------------------------------------------------------------

PLACE_BASIS = ('Place: the archived Jabbithole pages of the Energy Node, the Moodie Totem and the Skeech Totem all show it (whole metres; reference); height: the floor of the '
               'adventure\'s own map there (derived). Its number in the order is ours. ')
STATE_BASIS = ('Whose it is at the start and whether it is guarded are ours: neutral (an Energy Node, Creature2 25429) for the first seven, held by the Moodies (Moodie Totem 26292) from the eighth ([OC]: the guardians at 4, 5 and 6 are left '
               'alone to keep neutral nodes for "Capture 3 Energy Nodes"); a Moodie Guardian and two minions stand at every one but the first [TTH] - ours')


def places():
    ts = []
    for i, (pos, why) in enumerate(WE.TOTEMS, start=1):
        ts.append({'index': i, 'position': pos, 'initial': 'moodie' if i >= 8 else 'neutral', 'guarded': i >= 2,
                   'provenance': 'guess',
                   'field_provenance': {'index': 'guess', 'position': 'derived' if i == 1 else 'reference', 'initial': 'guess', 'guarded': 'guess'},
                   'basis': 'Control point %d of 13 ([TTH]): %s. %s%s' % (i, why, '' if i == 1 else PLACE_BASIS, STATE_BASIS)})
    shrines = {}
    for key, sh in WB.SHRINES.items():
        p = A(sh['wl'])
        shrines[key] = {'boss': sh['creature'], 'shrine': sh['shrine'], 'line': sh['line'], 'position': p, 'wl': sh['wl'], 'provenance': 'guess',
                        'basis': ('%s: the Ancient Shrine anchor WorldLocation2 %d (derived: objective 569 / 575 names 37995; 37996 and 37997 are the other two in "Glaciax\'s Rise" '
                                  'and "Icefury Canyon"; [TTH]: the three bosses are in the north, the middle and the south). Which shrine gives which upgrade line is ours: the Frost Giant, the Crystal Guardian and the spider '
                                  'are the Battle, Magic and Hunt shrines (Creature2 26317 / 26319 / 26318) - the client\'s HUD shows the three lines (%s)' % (sh['zone'], sh['wl'], UI))}
    base = {
        'skeech': {'totem': SKEECH(), 'queen': off(SKEECH(), 9.0, -4.0, -0.55), 'huts': {'battle': off(SKEECH(), -9.0, 5.0, 1.65), 'hunt': off(SKEECH(), -12.0, 12.0, 1.4), 'magic': off(SKEECH(), -12.0, 19.0, 1.35)},
                   'spawn': off(SKEECH(), -23.0, 38.0, 3.3), 'commander': off(SKEECH(), 6.0, 10.0, -1.5), 'provenance': 'guess',
                   'basis': 'The Skeech base is QuestDirectionEntry 3694 in the Coldburrow Cavern (derived anchor, r8); the Queen beside the totem, the three huts (Warrior 26704, Hunter 26705, Shaman 26706; derived rows) and the commander who announces the strategy objectives (Breza or Rakaar, who stay after the intro) are placed round it, and the Skeech appear 44 m down the road from it (guess), all on the floor of the cavern (derived heights)'},
        'moodie': {'totem': WE.MOODIE_BASE, 'chieftain': off(WE.MOODIE_BASE, 0.0, 3.5, 3.0), 'spawn': off(WE.MOODIE_BASE, 14.0, 10.0), 'champions': off(WE.MOODIE_BASE, 18.0, 14.0, 1.1), 'provenance': 'derived',
                   'basis': 'The Giant Moodie Totem stands at WorldLocation2 19299 (derived: PublicEvent 158, objectives 408 and 1659, r10); the Chieftain stands on it ([AW], [TTH]); the Moodies spawn and the champions arrive near it (guess; [TTH])'},
    }
    roads = dict(json.load(open(os.path.join(HERE, 'wotw_routes.json'))), provenance='derived',
                 basis='The ways on foot between the places, over the floor of the adventure\'s own map (tools/research/wotw_routes.py, derived); which way an army takes where there are several is ours: the shortest that is not steep')
    return {'start': WE.START, 'skeech_base': base['skeech'], 'moodie_base': base['moodie'], 'totems': ts, 'shrines': shrines, 'route': WE.ROUTE, 'intro': WE.INTRO, 'roads': roads,
            'village_gate': WE.VILLAGE_GATE, 'provenance': 'guess',
            'basis': ('The way in is WorldLocation2 38048, the middle of a line of five in the Coldburrow Cavern (derived rows, their use is a guess); the intro\'s places are the objectives\' anchors (WL20285, 20336, 20341, 20344, derived) and the ends of their direction arrows (20262, 20275, QuestDirection 701 / 702, derived); the Skeech and Moodie '
                      'bases, the Totem and the shrines are derived anchors; the first control point is the intro\'s retake point, the other twelve are places of the retail totems (archived Jabbithole pages, reference; '
                      'heights from the map, derived); their order, and the route through them, is ours (#313)')}


def SKEECH():
    return A(48741)


# -- the army and the rules ---------------------------------------------------------------------------------------------------------------------

def army():
    return {
        'tick_ms': 2000, 'speed': 5.5, 'chase_speed': 7.5, 'rest_ms': 6000, 'engage_pad': 4.0,
        'difficulty_scale': {'normal': 1.0, 'veteran': 2.8},
        'dps': {'1': 330, '2': 420, '3': 560}, 'range': {'battle': 8.0, 'magic': 24.0, 'hunt': 26.0, 'basic': 9.0},
        'level_bonus': 0.06,
        'champion_dps': 640, 'champion_range': 20.0, 'guardian_dps': 380, 'queen_dps': 900, 'queen_range': 50.0, 'chieftain_dps': 700, 'chieftain_range': 60.0,
        'totem_range': 12.0, 'structure_hit': 1.0,
        'spawn_ms': 40000, 'spawn_per_node': 2, 'base_spawn_ms': 30000, 'base_spawn': 2,
        'cap': {'skeech': {'base': 8, 'per_node': 2, 'max': 34}, 'moodie': {'base': 8, 'per_node': 2, 'max': 28}},
        'guard': {'minions': 2, 'guardian': 1, 'respawn_ms': 90000, 'clear_range': 14.0},
        'recapture': {'ms': 12000, 'range': 14.0, 'safe_range': 16.0},
        'provenance': 'guess',
        'basis': ('Every number of the two armies is ours. The shape is the guides\': "each totem you get gives you more Skeech soldiers" ([AW]), "the big army of Skeech literally destroys the enemy ... and does most of the heavy '
                  'lifting" ([AW]), the Moodies spawn from their lair ([TTH]), a Skeech or Moodie squad fights the other side\'s units in range; the creature AI fights players, not creatures, so the exchange is scripted '
                  'and carried out as hurts every two seconds (Scripts.WarOfTheWilds.Army). Health is the archived pages\' (reference); damage per second by tier, ranges, speeds, the squad sizes and the caps are guesses. '
                  'Veteran units have 2.8 times the health (55,129 over 19,432, the archived basic minion) and hit 2.8 times as hard (guess: the same time to kill)')}


def control():
    return {
        'capture_ms': {'normal': 6000, 'veteran': 12000}, 'activate_range': 8.0,
        'points': {'capture': 40, 'hold_per_s': 0.1, 'shrine': 80, 'champion': 15, 'moodie_per_5': 1},
        'levels': 10, 'progress_per_level': 100,
        'dark_energy': {'0': 1.0, '1': 0.95, '2': 0.95, '3': 0.8, '4': 0.8, '5': 0.65, '6': 0.65, '7': 0.5, '8': 0.5, '9': 0.35, '10': 0.35},
        'promotion': {'start': 10, 'per_capture': 5, 'per_champion': 3, 'cost': {'2': 5, '3': 10}, 'hut_range': 24.0, 'cap_tier2': 6, 'cap_tier3': 4, 'cap_per_node': 1},
        'shrine': {'ms': 3000, 'recapture_ms': 12000, 'range': 14.0},
        'provenance': 'guess',
        'basis': ('Derived: the HUD (UI/AdventureNorthernWilds) shows an army level 0-9 with a progress bar and "Max Lvl" at 10, the Skeech and Moodie totem counts, the three shrine lines with an upgrade 0-2 for each side, and the '
                  'kill / death ratio; Dark Energy (Spell4 31711) is gated on seven prerequisites (29760-29766) whose coefficients are 1, 0.95, 0.8, 0.65, 0.5 and 0.35 for the levels 0, 1-2, 3-4, 5-6, 7-8, 9-10 (the leaves are '
                  'prerequisites 29728-29747: one pair per level); Building Skeech Totem 31568 is a 3 s cast and 3 s channel (veteran 54657: 9 s cast), Promote to a tier-2 unit costs 5 and to a tier-3 unit 10 (the '
                  'RavelSignal values -5 and -10 of Spell4 31725-31733). Guess: what raises the level (40 points a capture, 0.1 a second for every totem held, 80 for a shrine, 15 for a champion, one for five Moodies; '
                  '100 points a level), that the promotion points start at 10 and grow with captures, the caps, and the shrine timers')}


def champions():
    roster = {}
    for side, idx in (('dominion', 1), ('exile', 2)):
        roster[side] = [{'key': key, 'creature': c_dom if side == 'dominion' else c_exi, 'veteran': vet_of(c_dom if side == 'dominion' else c_exi), 'name': cname(c_dom if side == 'dominion' else c_exi), 'healer': key in WB.HEALERS,
                         'heal': {'medic': 0.07, 'slinger_heal': 0.05, 'esper_cc': 0.0}.get(key, 0.0)}
                        for key, c_dom, c_exi, *_ in WB.CHAMPIONS]
    return {
        'roster': roster, 'team': 5, 'always': 'warrior', 'min_healers': 2, 'respawn_ms': 60000, 'heal_ms': 4000, 'heal_range': 30.0, 'assist_speed': 16.0, 'level': 25,
        'rules': {'push_ms': 10000, 'capture_ms': 12000, 'spread': 6.0},
        'provenance': 'guess',
        'basis': ('Five champions of ten classes, always the Warrior (Flint or Panzera) and at least two that can heal, the rest varying from run to run ([AW]); Dominion-named for an Exile group and Exile-named for a Dominion '
                  'one (Faction2Relationship: NPC faction 170 is hostile to Exile players, 171 to Dominion players; derived). They roam as a group to the Skeech-held totem nearest their lair and capture it when no one contests it. '
                  'The respawn (60 s), the healing rate of the Medic (7 percent of the lowest ally\'s health every 4 s) and of the Healer Spellslinger (5), and the capture time are guesses; Request Assistance (Spell4 32069) is the '
                  'real one: a 5 s cast with a 45 s cooldown that sets a pad down and brings the others (here: they run to it, fast)')}


def strategy():
    return {
        'thresholds': {'normal': [10, 15], 'veteran': [5, 10]}, 'fallback_ms': 600_000,
        'first_only': ['nodes3', 'shrine'], 'timers_ms': {'nodes5': 180000, 'champions4': 240000, 'moodies20': 240000, 'shrine': 255000, 'survive': 120000, 'targeted': 105000, 'nodes3': 300000},
        'pool': ['nodes5', 'champions4', 'moodies20', 'shrine', 'survive', 'targeted', 'nodes3'], 'max': 2,
        'provenance': 'guess',
        'basis': ('Seven objectives with failure times (derived: PublicEventObjective 566-571, 2219 / 572-577, 2220: 180, 240, 240, 255, 120, 105, 300 s). [AW]: they come when the group has captured 5 and 10 totems (10 and 15 on normal); '
                  '[OC]: 10 minutes after the start and 10 after the previous one, never repeating, "Capture 3 Energy Nodes" and "Capture the Ancient Shrine" only as the first; the 2014-06-17 notes ' + PATCH + ' shortened the timing, '
                  'made the champion and Moodie objectives need a tag instead of the killing blow and "Don\'t Die" succeed when the Giant Totem falls. Built: the count of captures (10 and 15 captures on normal, 5 and 10 on veteran, '
                  'cumulative), or ten minutes from the last one, whichever comes first (guess: the two sources cannot both be the final rule)')}


def medals():
    return {
        'carriers': {'bronze': 5228, 'silver': 5229, 'gold': 5230}, 'kills_over_deaths': 5, 'totems': 13, 'silver_optionals': 1, 'gold_optionals': 2,
        'provenance': 'reference',
        'basis': ('Bronze: complete the adventure; silver: 5 more champion kills than your team\'s deaths (a death costs one kill), all 13 totems held and 1 optional objective done; gold: the same and 2 optionals ([OC], 2014-06-16 and '
                  'the 17th\'s notes, corroborated by several posters). [AW] words it otherwise (bronze: 5 more player kills than the enemy and more totems than the enemy; silver one optional, gold two); the two agree on the optionals. '
                  'The three carriers are objectives 5228-5230 (derived: flags 0x2000205, no text), taken for bronze, silver and gold (guess)')}


def lua_events():
    return {'show': 64, 'hide': 65, 'progress': 66, 'level': 67, 'skeech_bases': 68, 'moodie_bases': 69, 'battle_shrine': 70, 'magic_shrine': 71, 'hunt_shrine': 72, 'kdr': 87,
            'provenance': 'derived',
            'basis': 'LuaEvent.tbl: NWADV_ShowUI 64, NWADV_HideUI 65, NWADV_UpdateProgress 66 (i), NWADV_UpdateLevel 67 (i), NWADV_SkeechBases 68 (i), NWADV_MoodieBases 69 (i), NWADV_MeleeShrine 70, NWADV_MagicShrine 71, NWADV_HunterShrine 72 (ii: player, enemy), NWADV_KillDeathRatio 87 (ii); the HUD is ' + UI}


def adventure():
    d = {
        'main_event': 158, 'assist_event': 165, 'assist_objective': 443, 'request_objective': 462, 'rookie_objective': 5185,
        'objectives': {'destroy': 408, 'skeech_health': 1658, 'moodie_health': 1659},
        'sides': {side: {'faction': sp['player_faction'], 'intro_event': sp['intro'], 'strategy_event': sp['strategy'], 'professor': sp['professor'], 'commander': sp['commander'],
                         'warrior': sp['warrior'], 'champions': sp['champions'], 'champion_faction': sp['champion_faction'], 'objectives': sp['objectives'], 'strategy': sp['strategy_obj'], 'commander_name': sp['name']}
                  for side, sp in WE.SIDES.items()},
        'places': places(), 'army': army(), 'control': control(), 'units': WK.unit_table(), 'champions': champions(), 'strategy': strategy(), 'medals': medals(), 'lua': lua_events(),
        'creatures': {'node': 25429, 'node_vet': 52464, 'skeech_totem': 26291, 'moodie_totem': 26292, 'giant_skeech': 25956, 'giant_moodie': 25952, 'queen': 25957, 'chieftain': 25958,
                      'huts': {'battle': 26704, 'hunt': 26705, 'magic': 26706}, 'pad_player': 26482, 'pad_ai': 26485, 'guard': {'skeech': 54646, 'moodie': 54647},
                      'rootbrute': 25961, 'yeti': 25960, 'shadowling': 46709},
        'spells': {'build': [31568, 54657, 32230, 55248], 'capture': [43691, 33822], 'promote_tier2': {'battle': 31725, 'magic': 31726, 'hunt': 31727},
                   'promote_tier3': {'battle': [31728, 31729], 'magic': [31730, 31731], 'hunt': [31732, 31733]}, 'shrine_picks': {'battle': [31785, 31786], 'magic': [31787, 31788], 'hunt': [31789, 31790]},
                   'request_assist': 31967, 'assist_ally': 31962, 'hero_point': 32061, 'ai_request_assist': 32069, 'explosion': 62931, 'guardian_aura': {'skeech': 54646, 'moodie': 54647},
                   'shrine_bars': {'battle': 31783, 'magic': 31782, 'hunt': 31784}, 'activate': 1817},
        'timeout_ms': 5_400_000,
        'sides_provenance': 'derived',
        'sides_basis': ('Creature2 ids and objective ids per side from the client: Professor Darven 26867 / Director Gigasta 27056, Commander Breza 26868 / Colonel Rakaar 27057, the intro warriors Panzara 26961 / '
                        'Flint 27102, events 170 / 171 and 175 / 176 with their objectives (PublicEventObjective), the champions\' factions 170 / 171 (Faction2Relationship: NPC 170 is hostile to Exile players, 171 to Dominion players)'),
        'creatures_provenance': 'derived',
        'creatures_basis': ('Creature2 rows: Energy Node 25429 / 52464 (TargetGroup 2727), Skeech Totem 26291, Moodie Totem 26292, Giant Skeech Totem 25956, Giant Moodie Totem 25952, Coldburrow Queen 25957, '
                            'Samu-Samu Chieftain 25958, the huts 26704-26706, the pads 26482 / 26485, the Guardian auras 54646 / 54647, Rootbrute Deathcap 25961, Yeti Snowstalker 25960, Wilds Shadowling 46709'),
        'spells_provenance': 'derived',
        'spells_basis': ('Spell4 rows: Building Skeech Totem 31568 / 54657 / 32230 / 55248, Capture Control Point 43691 / 33822, Promote to ... 31725-31733, Request Assistance 31967 (player) / 32069 (AI), '
                         'Assist Ally 31962, Capture Hero Point 32061, Giant Moodie Totem Explosion 62931, the shrine action bar auras 31782-31784 (ActionBarSet 247, 246, 248) and their buttons 31785-31790 (each takes its bar\'s aura off, SpellForceRemove, and sends RavelSignal 9402 Battle, 9403 Magic or 9404 Hunt with 1 or 2: the choice of the line\'s upgrade, no cost), the generic Activate 1817'),
        'events': {},
    }
    for side in WE.SIDES:
        sp = WE.SIDES[side]
        i = WE.intro(side)
        stages = sorted({u['stage'] for u in i['units']})
        d['events'][str(sp['intro'])] = {
            'name': 'The Short Straw (%s)' % side, 'side': side,
            'variants': [{'label': 'the intro', 'chain': i['chain'], 'phases': {str(s): WE.phase_of(sp['intro'], s) for s in stages}}], 'deadline_ms': {},
            'provenance': 'guess', 'basis': 'Chain: the intro\'s objectives in the order of their texts (guess: out of the cave with the professor before the control point beyond); units and credit: tools/research/wotw_events.py'}
    d['provenance'] = 'guess'
    d['basis'] = ('The tables give the events with their objectives (counts, failure times, texts), the creatures and their spells, and the HUD addon the shape of the state (army level, totem counts, shrine upgrades, '
                  'kill / death ratio); the guides give the route, the champions, the bosses and the medals. Where the control points are, how big an army is and how the sides fight, nobody published: those are ours and labelled.')
    return d


# -- the document -------------------------------------------------------------------------------------------------------------------------------

def main():
    doc = json.load(open(DOC_PATH))
    doc['level']['normal_creature_level'] = 25
    doc['level']['veteran_creature_level'] = 50
    doc['generated_by'] = 'tools/research/wotw.py (Level 2, docs/research/2026-10-13-war-of-the-wilds.md)'
    bosses = WB.all_bosses()
    shrine_bosses = [b for b in bosses if b['role'] == 'boss' or b['id'] in ('giant_totem', 'giant_skeech_totem')]
    champions = [b for b in bosses if b['role'] == 'champion']
    doc['encounters'] = shrine_bosses
    doc['units'] = champions
    doc['trash'] = WK.all_kits()
    pl = adventure()['places']
    spawns = []
    spawns += WE.intro_spawns('exile') + WE.intro_spawns('dominion')
    sk, mo = pl['skeech_base'], pl['moodie_base']
    spawns += [
        static_spawn('wotw-giant-moodie', 25952, 'Giant Moodie Totem', mo['totem'], 'The Giant Moodie Totem at WorldLocation2 19299 (derived: objective 408 / 1659); Creature2 25952 (derived)', faction=891, role='boss'),
        static_spawn('wotw-chieftain', 25958, 'Samu-Samu Chieftain', mo['chieftain'], 'The Moodie shaman who stands on the Giant Totem ([AW], [TTH]); Creature2 25958 (derived); the place is ours (guess)', faction=891, role='boss'),
        static_spawn('wotw-giant-skeech', 25956, 'Giant Skeech Totem', sk['totem'], 'The Skeech totem (Skeech Totem Health, objective 1658); Creature2 25956 (derived); at QuestDirectionEntry 3694 (derived anchor)', faction=890, role='npc'),
        static_spawn('wotw-queen', 25957, 'Coldburrow Queen', sk['queen'], 'The Skeech Queen beside the Giant Skeech Totem (Creature2 25957, Giant Frost Ball 31710 and Dark Energy 70999; derived); the place is ours (guess)', faction=219, role='npc'),
    ]
    for line, cid in (('battle', 26704), ('hunt', 26705), ('magic', 26706)):
        spawns.append(static_spawn('wotw-hut-%s' % line, cid, cname(cid), sk['huts'][line], 'The %s hut (Creature2 %d, activate Spell4 1817, 2 s, derived): the player promotes a basic Skeech minion to the %s line here (designed); the place is ours (guess)' % (line, cid, line), faction=219, role='npc'))
    for key, sh in pl['shrines'].items():
        b = WB.SHRINES[key]
        spawns.append(static_spawn('wotw-boss-%s' % key, b['creature'], cname(b['creature']), sh['position'], 'The shrine boss at the Ancient Shrine anchor %d (derived); Creature2 %d (derived)' % (sh['wl'], b['creature']), faction=897, role='boss'))
        for j, p in enumerate(ring(sh["position"], 9.0, 4, 31)):
            cid = 25960 if j % 2 == 0 else 25961
            spawns.append(static_spawn('wotw-guard-%s-%d' % (key, j), cid, cname(cid), p, 'A neutral guard of the %s shrine (the zone\'s Yeti Snowstalkers and Rootbrutes, Creature2 25960 / 25961, derived: Jabbithole lists them in "War of the Wilds"); two of each round the boss is ours (guess)' % key, faction=892, role='trash'))
    spawns.append(static_spawn('wotw-exit-start', 36869, 'Exit Simulation', off(WE.START, -6.0, 4.0), EXIT_BASIS, faction=219, role='portal', entity_type=14, display_info=22237))
    spawns.append(static_spawn('wotw-exit-base', 36869, 'Exit Simulation', off(sk['totem'], 14.0, -10.0), EXIT_BASIS, faction=219, role='portal', entity_type=14, display_info=22237))
    doc['spawns'] = spawns
    doc['adventure'] = adventure()
    doc['entrances'] = [e for e in doc['entrances'] if e.get('kind') not in ('start', 'exit_portal')] + [
        {'kind': 'start', 'position': WE.START, 'yaw': -64.6, 'world_location_id': 38048, 'world_id': 1393, 'provenance': 'guess',
         'basis': START_BASIS}] + [
        {'kind': 'exit_portal', 'label': 'Exit Simulation (%s)' % where, 'world_id': 1393, 'creature_id': 36869, 'position': pos, 'yaw': 0.0, 'provenance': 'guess', 'basis': EXIT_BASIS}
        for where, pos in (('the way in', off(WE.START, -6.0, 4.0)), ('the Skeech base', off(sk['totem'], 14.0, -10.0)))]
    doc['medals'] = {'event_id': 158, 'carriers': [5228, 5229, 5230], 'provenance': 'reference', 'timer_minutes': None, 'basis': medals()['basis']}
    doc['expected_completion_minutes'] = 30
    doc['expected_completion_basis'] = '"At least 20 minutes for silver and 30 for gold" ([OC], after the 2014-06-17 notes the objectives came sooner)'
    doc['expected_completion_provenance'] = 'reference'
    for src in (AW, TTH, OC, JHE):
        if src not in doc['sources']:
            doc['sources'].append(src)
    notes = [n for n in doc.get('notes', []) if not n.startswith('Level 2')]
    notes.append('Level 2 (docs/research/2026-10-13-war-of-the-wilds.md): the map script, the bosses, champions, kits and events: tools/research/wotw.py')
    doc['notes'] = notes
    doc['public_event_ids'] = sorted(set(doc.get('public_event_ids', [])))
    json.dump(canonicalise(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    n = WE.write_definitions()
    print('patched war-of-the-wilds.json: %d spawns, %d encounters, %d champions, %d kits; wrote %d event definitions' % (len(spawns), len(shrine_bosses), len(champions), len(doc['trash']), n))


if __name__ == '__main__':
    main()
