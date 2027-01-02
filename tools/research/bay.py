#!/usr/bin/env python3
"""The Bay of Betrayal, Level 1 and Level 2 (docs/research/2026-10-13-bay-of-betrayal.md).

Patches apps/bezgelor_data/priv/data/instances/bay-of-betrayal.json (the research pass is docs/dungeons/bay-of-betrayal.md) and writes the adventure's public
event definitions (public_event_dungeons.json: events 672-676, 695). Every value carries a label: derived (client tables), reference (an archived public source,
the URL in the basis) or guess.

    python3 -I tools/research/bay.py

Needs the research cache (tools/research/q.py; RESEARCH_CACHE=...) for creature rows and spell metadata, and bay_jh.py (the facts of the archived Jabbithole
pages; `bay_jh_build.py` rebuilds it from the page cache).
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from bay_common import *  # noqa: F401,F403,E402
from bay_common import (DOC_PATH, DATA, N, V, A, off, ring, lerp, ids, cname, DD, QT, JHE, JHZ, AWA, row)  # noqa: E402
import bay_events as BE  # noqa: E402
import bay_bosses as BB  # noqa: E402
import bay_kits as BK  # noqa: E402
import bay_places  # noqa: E402

BATTERY_RESTORE = 'tools/research/bay.py'

# -- the pieces of the adventure block --------------------------------------------------------------------------------------------------------------


def sample(a, b, step):
    """Points every `step` units along a segment (the pulse points of a hazard corridor)."""
    d = BE.dist(a, b)
    n = max(int(d // step), 1)
    return [lerp(a, b, (i + 0.5) / n) for i in range(n)]


def technopathy():
    return {
        'spell': 76094, 'drain': 76096, 'expend': 76099, 'hazard': 245, 'max': 100, 'pulse': 10, 'full_ms': 20000, 'decay_per_s': 2, 'drain_range': 15.0, 'expend_range': 45.0, 'after_drain': 76100, 'after_expend': 76105, 'aura': 79388, 'obey_pulses': 3, 'stack_ms': 5000, 'tell_ms': 5000,
        'units': technopathy_units(), 'units_basis': "The units of the client's TargetGroups 12167 (drained) and 12168 (controlled); none of them has an activate spell but the teleporter's panel, whose own one is for the way to Sigma", 'units_provenance': 'derived',
        'provenance': 'derived', 'basis': ('Technopathy (Spell4 76094, range 45) casts through its Proxy rows Draining Energies (76096: a 5 s channel of ten pulses, range 15) on a unit of TargetGroup 12167 and Communing (76099: the same, range 45) on one of 12168. '
                  'Each pulse moves Hazard 245 "Logic Charge" (a meter of 100) by 10 up or down (HazardModify, effect 87); Drain Energies (76190) starts anew with each and takes 2 a second after 20 s. At 100 "Overcharged" (76100) and at 0 "Exhausted" (76105) stun for 2 s; Logic Aura (79388) is the visual. The canimids obey under more than two Charged Particles (76205, one a pulse; Creature2 68206 / 68207, prerequisite 36115): the third pulse.'),
        'chosen_provenance': 'guess', 'chosen_basis': 'The button stands on the event tracker beside "Survive the Trials" (4358) for the whole run; that every other unit obeys at the third pulse too, the 5 s in which pulses count as one row and the 5 s between two lines to a player are ours. A thumper or a pillar is held for as long as what it was given would have lasted in the meter ([QT], as the walkthrough has the second person re-control a thumper)'}


# the creatures "augmented with Eldan technology" that Technopathy can control: the ones Communing's TargetGroup 12168 names (derived)
AUGMENTED = [68325, 68326, 68337, 67747, 67750, 67751, 68471, 68473, 67945, 67752]


def technopathy_units():
    """What Technopathy is for: the sources it drains and the units it controls. None has an activate spell but the teleporter's panel."""
    drain = 'Draining Energies (Spell4 76096) and Charge Target (79088 pylon, 79089 battery): a 5 s channel within 15 m fills the player ([DD], [QT]); '
    src = {'67481': {'kind': 'source', 'name': 'Eldan Pylon', 'spell': 79088, 'basis': drain + 'the pylon is Creature2 67481 "Eldan Pylon - Charger"'},
           '67482': {'kind': 'source', 'name': 'Eldan Battery', 'spell': 79089, 'basis': drain + 'the battery is Creature2 67482 "Eldan Battery - Charger"'},
           '68600': {'kind': 'room_battery', 'name': 'Overcharged Battery', 'spell': 79089, 'basis': drain + 'the room\'s battery is Creature2 68600 (Setpiece 2); [QT] two drainers because it regains slowly'},
           '68997': {'kind': 'siphon_battery', 'name': 'Overcharged Battery', 'spell': 79089, 'basis': drain + 'Calidor\'s four batteries are Creature2 68997; [QT] "drain them for the phase when he drains them to heal himself"'}}
    use = {
        '67602': {'kind': 'bomb', 'name': 'Unstable Node', 'spell': 76218, 'expend': 79092, 'delay_ms': 3000, 'radius': 10.0, 'creature_pct': 100.0, 'boss_pct': 4.0, 'player_pct': 100.0,
                  'basis': 'Unstable Explosion (Spell4 76218: 3 s cast, circle r10, knockdown) and [QT] "they will one-shot anybody, including a tank (unless a defensive cooldown is running); the most effective way to kill mobs"; the numbers are ours'},
        '67599': {'kind': 'sentry', 'name': 'Inactive Construct', 'aura': 76253, 'expend': 79090, 'duration_ms': 25000, 'tick_ms': 1500, 'range': 14.0, 'pct': 5.0, 'boss_pct': 0.4,
                  'basis': 'Activated Construct (Spell4 76253: a faction change) and [QT] "a folded-up robot that will activate and patrol, aggroing mobs and smashing them; the second most effective way to kill mobs"; stationary here, the numbers ours'},
        '67601': {'kind': 'beacon', 'name': 'Fauna Subjugator', 'spell': 76227, 'expend': 79091, 'radius': 40.0, 'hold_ms': 12000,
                  'basis': 'Homing Beacon (Spell4 76227: a circle r40) and [QT] "the tether will aggro mobs once it is activated so you can run away and leave them there": the mobs in the circle stand still for 12 s (ours)'},
        '67603': {'kind': 'analyzer', 'name': 'Vulnerability Analyzer', 'aura': 77704, 'expend': 79093, 'radius': 10.0, 'duration_ms': 20000, 'tick_ms': 3000,
                  'basis': 'Exposed Weakness (Spell4 76225 / 77704: a circle r10, Vulnerability and UnitPropertyModifier 100 for 3.5 s every 3 s) and [QT] "a circle that provides an elongated Moment of Opportunity"; the 20 s are ours'},
        '68565': {'kind': 'thumper', 'name': 'Malfunctioning Thumper', 'expend': 79096, 'basis': 'Thumping (Spell4 77745 / 77746) and Cease Thumping (77766: a 2 s cast); [QT] the thumper hallway'},
        '68615': {'kind': 'pillar', 'name': 'Security Plate', 'expend': 79095, 'basis': 'Defense Plate (Spell4 77814 / 77809 / 77820 / 77839 / 78213: a 30 m square that damages, "bad" and "remove" rows); [QT] "have someone control the middle pillar"'},
        '67933': {'kind': 'pack', 'name': 'Battery Pack', 'basis': 'Battery Pack (Creature2 67933) dropped by Security Sentinels: objective 4433 / 4440'},
        '67937': {'kind': 'teleporter', 'name': 'Teleporter Control Panel', 'expend': 79097, 'basis': 'Objective 4440; Expend Target (Teleporter Control Panel) 79097 (derived)'},
        '68206': {'kind': 'canimid', 'name': 'Varmintron', 'expend': 79099}, '68207': {'kind': 'canimid', 'name': 'Gopherzoid', 'expend': 79099},
    }
    out = dict(src)
    out.update(use)
    for cid in AUGMENTED:
        out[str(cid)] = {'kind': 'augmented', 'name': cname(cid), 'expend': 79098, 'max_ms': 30000, 'tick_ms': 1500, 'range': 12.0, 'pct': 4.0, 'boss_pct': 0.4,
                         'basis': ('Technopathy "uses ... can enforce your own will on creatures that\'ve been augmented with Eldan technology" ([DD]); Communing on a creature is a FactionSet (Spell4 79242 / 79433 "Vignette Technopathy"; Expend Target (Augmented Creature) 79098; '
                                   'Clear Head 79487 / 78324 end it); [QT] "while you can use the Charge to mind-control the adds in the room, we found that burning them down yielded better results": the creature takes the group\'s side for as long as the charge lasts '
                                   '(at most 30 s) and hurts what is hostile within 12 m every 1.5 s (a share of its health: ours)')}
    for v in out.values():
        v.setdefault('provenance', 'guess')
    return out


def interactables():
    """The units the client offers a use of (Creature2 `spell4IdActivate00`)."""
    out = {
        '68606': {'kind': 'grapple', 'name': 'Grapple Beam Receptacle', 'spell': 77804, 'basis': 'Grapple (Spell4 77804: 0.75 s cast, range 40, a forced move) and [QT] "tether balls at the top of the room that you use to jump to the first panel"'},
        '68625': {'kind': 'panel', 'key': 'A', 'name': 'Security Control Panel Alpha', 'spell': 77819}, '68626': {'kind': 'panel', 'key': 'B', 'name': 'Security Control Panel Beta', 'spell': 77819},
        '68628': {'kind': 'panel', 'key': 'C', 'name': 'Security Control Panel Gamma', 'spell': 77819},
        '67937': {'kind': 'teleporter', 'name': 'Teleporter Control Panel', 'spell': 77386,
                  'basis': 'Teleporter Activate (Spell4 77386). The client offers it while event 676 runs and 695 does not (prerequisite 36123), and with none of the objectives 4360, 4361 and 4638 active (36881)', 'provenance': 'derived'},
    }
    for v in out.values():
        v.setdefault('provenance', 'guess')
    return out


def corridors():
    """The hazards the interactables hold off: the thumper sets (Theta) and the red floors of the security room (the Elder Vault)."""
    out = []
    for key, thumpers, pts, label in BE.THUMPERS:
        a, b = thumpers
        c = [lerp(a, b, 0.5)]
        path = sample(thumpers[0], BE.A(49107) if key == 't1' else BE.A(49108), 12.0) + c
        out.append({'id': key, 'kind': 'thumpers', 'points': path, 'every_ms': 3200, 'warn': 78094, 'spell': 77722, 'warn_ms': 1000, 'gone_ms': 1800,
                    'control': {'creature': 68565, 'at': thumpers, 'need': 'all'}, 'provenance': 'guess',
                    'basis': ('The corridor behind %s hurts (Defense Grid: Spell4 78094 the warning, 77722 a 9 m x 25 m strip that damages) until every thumper of the set is controlled; the walkthrough: "one person controls the first thumper, a second person the second, a third re-controls '
                              'the first just before the first person\'s Charge dies"') % label}
        )
    pa, pb, pc = BE.A(49576), BE.A(49577), None
    panels = {'A': lerp(BE.VAULT_IN, BE.VAULT_MID, 0.30), 'B': lerp(BE.VAULT_IN, BE.VAULT_MID, 0.62), 'C': lerp(BE.VAULT_IN, BE.VAULT_MID, 0.92)}
    stretches = [('r1', BE.VAULT_IN, panels['A']), ('r2', panels['A'], panels['B']), ('r3', panels['B'], panels['C'])]
    for key, a, b in stretches:
        mid = lerp(a, b, 0.5)
        out.append({'id': key, 'kind': 'red_floor', 'points': sample(a, b, 14.0), 'every_ms': 3200, 'warn': 78094, 'spell': 77722, 'warn_ms': 1000, 'gone_ms': 1800,
                    'control': {'creature': 68615, 'at': [mid], 'need': 'all'}, 'provenance': 'guess',
                    'basis': ('A red floor of the security room: the Defense Plate squares (Spell4 77809 / 77820 / 77839) burn until the pillar between the panels is controlled; [QT] "figured out it was much the same as the thumper hallway"; '
                              'drawn as the Defense Grid strip (derived, 77722) every 3.2 s on the stretch\'s points (guess)')})
    return out


def rivals():
    return {
        'teams': BK.teams(), 'window_ms': 45000, 'race_ms': 240000, 'meet_ms': 38000, 'draw': 2,
        'posts': {'alpha': {'at': BE.OVERLOOK, 'basis': 'Seaspine Point (zone 4610, WorldLocation2 48641), the one anchor of the walkway above the hall\'s approach (derived); Team Alpha\'s place there is ours (guess)'},
                  'beta': {'at': BE.BALCONY, 'basis': 'The centre of the six anchors 48608-48613, 37.7 higher than the hall (derived); [QT] "run upstairs and kill the second team"'}},
        'objectives': {'window': 4629, 'kill_alpha': 4360, 'kill_beta': 4361, 'race': 4638},
        'tailoring': {'health': {'1': 1.0, '2': 1.15, '3': 1.3}, 'calidor_tier': {'1': '1', '2': '2', '3': '3'}},
        'provenance': 'guess',
        'basis': ('[QT]: after the first room "you have the opportunity to attack one of the two teams if you were fast enough ... burn down the healer"; after the second the same upstairs; "killing teams gets you more time to complete the Adventure, however, it makes the final boss stronger"; '
                  'the third hallway "is no longer a race against time" when both were beaten. [DD]: "based on the medals achieved here by your group previously, the acolytes racing against you will adjust their difficulty ... tougher to kill, and better at racing". '
                  'Derived: objectives 4629 (45 s), 4360 / 4361 ("Kill Your Competition"), 4638 ("Stop your Competitors", 240 s), the three tiers of Calidor\'s Fractured Symmetry. Guess: the twenty acolytes grouped in four teams of five (one tank, one healer, three damage) of which two are drawn; '
                  'the 45 s window opens when the room before it ends, a team nobody engaged in time moves on and is still racing; the 240 s race starts with the Trial of Endurance when a team is still racing; '
                  'the best earlier medal of the group raises the acolytes\' health by 30 (gold) or 15 (silver) percent, and Calidor\'s Fractured Symmetry to tier 3 (2)')}


def canimids():
    return {
        'battery': {'creature': 68600, 'at': BE.HALL_C, 'capacity': 2, 'regen_ms': 45000, 'flood_every_ms': 20000, 'flood_spells': [77785, 77810, 77811, 77812], 'flood_safe': 1, 'flood_gone_ms': 17000,
                    'provenance': 'guess',
                    'basis': '[QT]: "the battery will fill up three quadrants of the room, and you need to get into the fourth quadrant to stay safe. Once the battery has been drained, this will stop"; "the battery regenerates so slowly" (two drainers). '
                             'Derived: the Discharge rows (Spell4 77785, 77810-77812: a 90 degree pie of 50 m, 4 s cast, 16 s of damage every 0.5 s, one per quadrant). Guess: the battery holds two charges, regains one every 45 s, and floods three random quadrants every 20 s while it holds any'},
        'window_ms': 10000, 'ready_text': 'Varmintron and Gopherzoid can be controlled!', 'dig_ms': 5000,
        'provenance': 'guess',
        'basis': '[QT]: "DPS them down until you get the group warning that they\'re able to be controlled, and control them simultaneously to dig a hole to the next hallway": both at 12 percent, then both controlled inside the 10 s of Susceptible (Spell4 77378)'}


def waves():
    return {'delay_ms': 3500, 'objective': 4364, 'pack_objective': 4569, 'list': [[{'creature': c, 'count': n} for c, n in w] for w in BE.WAVES], 'at': BE.DEN, 'radius': 8.0,
            'provenance': 'guess', 'basis': 'Objective 4364 "Defeat waves of augmented Malverine in the cave" has a count of 3 (derived); a wave is the Setpiece 1 creatures (Augmented Darkclaw Alpha / Beta / Runt, Swiftfang Beta: derived rows); sizes ours'}


def gauntlet():
    return {'every_ms': 9000, 'first_ms': 4000, 'cap': 7, 'sentinels': 2, 'stalkers': 1, 'sentinel': 67932, 'stalker': 67945, 'pack_creature': 67933, 'pack_value': 20, 'spots': BE.SENTINELS, 'listen_ms': 18000,
            'provenance': 'guess',
            'basis': '[QT] "Fourth room - the Trial of Endurance ... essentially a gauntlet; burn down the mobs ASAP because more come out constantly"; objective 4433 "Kill Security Sentinels to get them to drop batteries" and 4440 "Charge the Teleporter Control Panel" (count 100: derived). '
                     'Guess: two Sentinels and a Stalker every 9 s while fewer than seven stand, and the charge of one Battery Pack fills a fifth of the panel'}


def sigma():
    return {'arrival': BE.SIGMA_IN, 'boss_at': BE.BOSS_AT, 'confront_ms': 38000, 'tier_default': 1, 'phase': BE.phase_of(677, 0), 'provenance': 'derived',
            'basis': 'Security Hub Sigma: WorldLocation2 48408 (the top, zone 4641), 49578 / 49579 (QuestDirectionEntry 3821 / 3822, r6) and Calidor\'s place 48409 (3823)'}


def medals():
    return {'event': 673, 'carriers': {'bronze': 5243, 'silver': 5244, 'gold': 5245}, 'provenance': 'guess',
            'basis': ('Three unnamed initial Script objectives of the adventure\'s event, 5243-5245 (derived: flags 0x2000205, no text, count 1) taken for the bronze, silver and gold medal; the rules are ours: bronze for completing the adventure, silver if at least one rival team was killed '
                      'and the group never wiped, gold if both were killed and the group never wiped. The Deep Dive says only that the gear is "on par with the lower-end Veteran Dungeon rewards, though gold medalist players can earn very high-end gadgets" ([DD])'),
            'rewards': {'bronze': 79610, 'silver': 79609, 'gold': 79608}, 'rewards_basis': 'Orbiter toys "Bronze Cargo Ship / Silver Warblimp / Gold Avenger" (Spell4 79610 / 79609 / 79608, "Levian Bay PCP - Toys"): the medals\' vanity rewards? (guess: the rows are named for the three metals; nothing says they are the medal rewards)'}


def hostile_ids():
    """Every creature a script may hurt: the bosses, the rivals and the trash (derived: their rows)."""
    out = set()
    for e in BB.all_bosses() + BK.rival_kits() + BK.all_kits():
        out.update(v for v in e['creature_id'].values() if isinstance(v, int))
    out.update([69994])
    return sorted(out)


def boss_ids():
    return sorted({BB.CALIDOR, 68206, 68207} | {c[1] for c in BK.ROSTER})


def adventure():
    d = {
        'world': 3176, 'main_event': 673, 'intro_event': 672, 'trial_events': {'will': 674, 'cunning': 675, 'endurance': 676, 'charging': 695},
        'watch': {'canimids': {'event': 675, 'objective': 4366}, 'breach': {'event': 676, 'objective': 4435}, 'teleporter': {'event': 676, 'objective': 4369},
                  'charge': {'event': 695, 'objective': 4440}, 'race': {'event': 673, 'objective': 4638}, 'confront': {'event': 673, 'objective': 4652},
                  'meet': {'event': 673, 'objective': 4689}},
        'watch_provenance': 'derived', 'watch_basis': 'PublicEventObjective rows (derived): the objectives the map script reacts to or drives, by the name it uses',
        'objectives_provenance': 'derived', 'objectives_basis': 'PublicEventObjective rows of event 673 (derived): the trials, the confrontation and the kill, the meeting and the rookie challenge',
        'objectives': {'survive': 4358, 'will': 4713, 'cunning': 4714, 'endurance': 4715, 'confront': 4652, 'meet': 4689, 'kill': 4359, 'rookie': 5188},
        'events': BE.chain_events(),
        'places': {'arrive': BE.ARRIVE, 'herald': BE.HERALD_AT, 'evocator': BE.EVOCATOR_AT, 'den': BE.DEN, 'overlook': BE.OVERLOOK, 'hall_entry': BE.HALL_ENTRY, 'hall_c': BE.HALL_C, 'balcony': BE.BALCONY, 'tunnel': BE.TUNNEL,
                   'theta_in': BE.THETA_IN, 'theta_out': BE.A(BE.BREACH_WL), 'race': BE.A(BE.SIGMA_RACE_WL), 'confront': BE.A(BE.SIGMA_CONFRONT_WL), 'vault_in': BE.VAULT_IN, 'vault_mid': BE.VAULT_MID, 'panel': BE.PANEL, 'teleport_pad': BE.TELEPORT_PAD, 'sigma_in': BE.SIGMA_IN, 'boss': BE.BOSS_AT,
                   'panels': {'A': BE.lerp(BE.VAULT_IN, BE.VAULT_MID, 0.30), 'B': BE.lerp(BE.VAULT_IN, BE.VAULT_MID, 0.62), 'C': BE.lerp(BE.VAULT_IN, BE.VAULT_MID, 0.92)},
                   'provenance': 'derived',
                   'basis': ('WorldLocation2 anchors of the client (derived), read in order through the QuestDirection rows 2376-2381 of the adventure\'s objectives: the shore and the forest (49003-49005, 49582, 49583), the den (48410), the overlook (48641), the hall (49324-49335, '
                             '49584), the canimid tunnel (48411), Theta (48412, 49574, 49575, 48413), the vault (49576, 49577, 49580, 48619, 48420), Security Hub Sigma (48408, 49578, 49579, 48409). What stands where between them is ours (guess)')},
        'teleports': {'tunnel': BE.THETA_IN, 'breach': BE.VAULT_IN, 'panel': BE.SIGMA_IN, 'provenance': 'guess',
                      'basis': 'The tunnel\'s activation is Spell4 76680 (Teleport to WorldLocation2 48412, derived); the pads of Theta and the Elder Vault (Creature2 67904-67906) and the Teleporter Control Panel (77386) are the other two: their targets are the next stage\'s first anchor (guess)'},
        'volumes_provenance': 'derived',
        'volumes_basis': 'The WorldLocation2 anchors the objectives and quest directions name: the cave (49582, objective 4362), the hall (49584, 4365), the tunnel (48411, 4368), the breach (49575, direction 2379), the race (49578, 4367) and the confrontation (49579, 4652)',
        'volumes': {'cave': BE.CAVE_WL, 'hall': BE.HALL_ENTRY_WL, 'tunnel': BE.TUNNEL_WL, 'breach': BE.BREACH_WL, 'race': BE.SIGMA_RACE_WL, 'confront': BE.SIGMA_CONFRONT_WL},
        'waves': waves(), 'technopathy': technopathy(), 'interactables': interactables(), 'corridors': corridors(), 'rivals': rivals(), 'canimids': canimids(), 'gauntlet': gauntlet(), 'sigma': sigma(), 'medals': medals(),
        'exit': {'provenance': 'guess', 'basis': 'Creature2 36869 "Exit Simulation - Adventure - Exits Instance" (derived: the exit every adventure shares), beside Calidor\'s arena (guess)', 'creature_id': 36869, 'entity_type': 14, 'display_info': 22237, 'faction': 219, 'at': off(BB.ARENA_C, 0.0, 8.0)},
        'hazard': {'creature': 56572, 'faction': 691, 'level': 50, 'provenance': 'derived',
                   'basis': 'Creature2 56572 "Suppression Field", the invisible unit the other dungeons put where a telegraph must stand; faction 691 is hostile to players (derived)'},
        'hostile': hostile_ids(), 'bosses': boss_ids(),
        'provenance': 'guess',
        'basis': ('The tables give the events with their objectives, the creatures with their spells, and the way through the map as anchors; the walkthrough [QT] gives the order of the rooms and every mechanic in prose; the Deep Dive [DD] the premise and the tailored difficulty. '
                  'Where each pack stands, the sizes of the waves, the length of the windows between rooms and the numbers of every use of Technopathy are ours and labelled.'),
    }
    return d


# -- the document -----------------------------------------------------------------------------------------------------------------------------------

def main():
    doc = json.load(open(DOC_PATH))
    doc['level']['normal_creature_level'] = 50
    doc['level']['veteran_creature_level'] = 50
    doc['difficulties'] = {'veteran': {'matching_game_map_id': 86, 'creature_tier': 3, 'note': 'only a "Veteran:" queue exists in the client (derived, MatchingGameMap 86)', 'provenance': 'derived'},
                           'normal': {'note': 'there is no normal queue: the same content and tuning at both difficulties (designed)', 'provenance': 'guess'}}
    doc['generated_by'] = 'tools/research/bay.py (Level 2, docs/research/2026-10-13-bay-of-betrayal.md)'
    bosses = BB.all_bosses()
    rivals = BK.rival_kits()
    doc['encounters'] = bosses
    doc['units'] = rivals
    doc['trash'] = BK.all_kits()
    spawns = BE.static_spawns() + BE.sigma_spawns()
    for eid, builder in BE.EVENT_BUILDERS.items():
        spawns += BE.spawn_records(eid, builder())
    doc['spawns'] = spawns
    doc['adventure'] = adventure()
    doc['entrances'] = [e for e in doc['entrances'] if e.get('kind') not in ('start', 'exit_portal')] + [
        {'kind': 'start', 'position': BE.ARRIVE, 'yaw': -95.6, 'world_location_id': 49003, 'world_id': 3176, 'provenance': 'guess',
         'basis': 'WorldLocation2 49003 (derived: zone Levian Bay, beside the anchors of Herald Anku\'mar and his attackers, 49004 and 49005): where the group arrives (guess). The way in from the open world is the "Simulation Entrance" (Creature2 67597, InstancePortal 169, level 50) in Star-Comm Basin; no capture of it exists (#309)'},
        {'kind': 'exit_portal', 'label': 'Exit Simulation (the way in)', 'world_id': 3176, 'creature_id': 36869, 'position': off(BE.ARRIVE, -4.0, 5.0), 'yaw': 0.0, 'provenance': 'guess',
         'basis': 'Creature2 36869 "Exit Simulation - Adventure - Exits Instance" (derived: the exit every adventure shares), beside the arrival (guess)'}]
    doc['medals'] = {'event_id': 673, 'carriers': [5243, 5244, 5245], 'provenance': 'guess', 'timer_minutes': None, 'basis': medals()['basis']}
    doc['expected_completion_minutes'] = 25
    doc['expected_completion_basis'] = 'InstancePortal 169 "Simulation Entrance": expectedCompletionTime 25 (derived); [QT]: "you can fail in as little as fifteen to twenty minutes if people aren\'t communicating"'
    doc['expected_completion_provenance'] = 'derived'
    for src in (DD, QT, JHE, JHZ, AWA):
        if src not in doc['sources']:
            doc['sources'].append(src)
    doc['group_size'] = {'max': 5, 'basis': 'Adventures were five-player group content; Jabbithole files the entry quest as "[GROUP 5+]" ([JH] zone page)', 'provenance': 'reference'}
    doc['public_event_ids'] = sorted(set(doc.get('public_event_ids', [])))
    notes = [n for n in doc.get('notes', []) if not n.startswith('Level 2')] if doc.get('notes') else []
    notes.append('Level 2 (docs/research/2026-10-13-bay-of-betrayal.md): the map script, the events, Technopathy, the rival teams, the bosses and kits: tools/research/bay.py')
    doc['notes'] = notes
    # the places of units, the rivals' post, the vault's arrival and the Holo-Crypts, from retail sightings and the client's map
    json.dump(bay_places.patch(doc), open(DOC_PATH, 'w'), indent=1, ensure_ascii=False)
    n = BE.write_definitions()
    print('patched bay-of-betrayal.json: %d spawns, %d encounters, %d rivals, %d kits; wrote %d event definitions' % (len(spawns), len(bosses), len(rivals), len(doc['trash']), n))


if __name__ == '__main__':
    main()
