"""The bosses of the Crimelords of Whitevale adventure (Level 2): abilities, phases and tuning.

Source of each boss's kit: the Abilities tab of its archived Jabbithole page (Spell4 ids; reference), the spells' own casts, telegraphs and
cooldowns (derived), the mechanics the research notes name (docs/dungeons/crimelords-of-whitevale.md, [WOA]); cadences and thresholds are
ours (guess). Health: the archived pages (reference).
"""
from crimelords_common import *  # noqa: F401,F403
from crimelords_common import ab, ph, nv, N, V, health, tuning, hazard, signal_map, encounter_block, ids, jh_basis, DAMAGE_SCALE_NORMAL, WOA, JH, JHP  # noqa: E402,F401
from crimelords_kits import kit_abilities, spell_meta  # noqa: E402

LBL = 'derived (Spell4 casts, telegraphs, effects) / reference (the boss uses it: archived Jabbithole page) / guess (first cast, repeat)'
TUNE_BASIS = ('health: archived Jabbithole pages (reference); damage scale 1.0 on both difficulties, the retail formula '
              'unscaled (the dungeons\' former 0.08 on normal was a bot-simulator stopgap, GitHub #169 / #230)')


def _hp(slug_n, slug_v=None):
    n, v, lab = health(slug_n, slug_v)
    return tuning(n, v), lab


def boss(eid, name, creature, slug_n, slug_v, objective=None, rotation=None, notes='', phases=None, extra=None, module=None, role='boss',
         armor=None, abilities=None, drop=(), prefer=None, first=6000, every=16000, ranged=False, mech_basis='', hp=None, aa_override=None,
         leash=90.0, stationary=False, event_signal=True, boss_key=None, targets=None, everies=None, while_casting=()):
    """A boss from its archived ability list; `abilities` extra/replacement list entries are added as given."""
    aa, rot = kit_abilities(slug_n, slug_v, drop=drop, prefer=prefer, first=first, every=every, targets=targets, everies=everies, while_casting=while_casting)
    if rotation is not None:
        rot = [a for a in rot if a['name'] in rotation]
    if abilities:
        rot = rot + abilities
    t, lab = _hp(slug_n, slug_v)
    if hp:
        t = tuning(*hp[:2])
        lab = hp[2]
    enc = {'tuning': t, 'leash_range': leash, 'auto_attack': aa_override if aa_override is not None else (aa or True)}
    if armor is not None:
        enc['interrupt_armor'] = armor
    if stationary:
        enc['stationary'] = True
    key = boss_key or eid
    if event_signal:
        enc['on_aggro'] = [signal_map('boss_engaged', key)]
        enc['on_reset'] = [signal_map('boss_reset', key)] + (extra or {}).pop('on_reset', [])
        enc['on_death'] = [signal_map('boss_down', key)] + (extra or {}).pop('on_death', [])
    enc.update(extra or {})
    phs = phases or [ph(1, 100, 'derived', 'one phase: no thresholds are documented for this fight')]
    basis = ('Ability list: ' + (JHP % (JH[slug_n][6], slug_n)) + ' (reference); casts, telegraphs, cooldowns and interrupt windows are the spells\' own (derived). '
             + mech_basis + ' ' + TUNE_BASIS + '. Health: ' + jh_basis(slug_n, slug_v))
    return encounter_block(eid, name, objective, creature, notes, rot, phs, enc, LBL, basis, module=module, role=role)


def hz(linger=3200, **kw):
    return hazard(linger=linger, **kw)


# -- the intro: Goonbot -------------------------------------------------------------------------------------------------

def goonbot():
    return boss(
        'goonbot', 'Goonbot (No Place Like Home)', ids(23843), 'goonbot-35', 'goonbot-35-veteran', objective=274,
        notes='Intro boss at the Geargrinder headquarters (reference: archived Jabbithole Goonbot, Crimelords of Whitevale, Group Superior): Electric Shotgun (his auto-attack), Bustin\' Kneecaps, Electrostatic Field and Burst.',
        mech_basis=('Electrostatic Field is a damage field around him that bursts a few seconds later (Burst: a subdue on normal, a stun on veteran): the group steps out of the circle '
                    '(derived, Spell4 31059 -> 31060; the spells\' telegraphs are circles of 8 m).'),
        first=7000, every=18000, role='miniboss', drop=('Electrostatic Burst',), targets={'Electrostatic Field': 'self'})


# -- the Redmoon line -----------------------------------------------------------------------------------------------------

def onghr():
    adds = {'spawn': 23839, 'count': 2, 'radius': 6.0, 'tag': 'crew', 'attack': True, 'level': nv(40, 50), 'faction': 390}
    abilities = [
        ab('Mine', 41716, 18000, 30000, 'random_player', 'derived (Spell4 41716 Detonate: 10 s cast, 5 m circle, technology damage) / reference ("tether mines", [WOA]) / guess (cadence)',
           'A Redmoon Tether Bomb (Creature2 39839) is put at a player and detonates 10 s later; The Ol\' Bomb and Chain (Spell4 41709, 11 s) holds the player within 5 m of it (its CCStateAdditionalData row 97 names the bomb) until the bomb is destroyed',
           hazard=hz(10800, creature=39839), phases=[1, 2], jitter=2000),
        ab('Boarding Party', None, 25000, 45000, 'self', 'reference (veteran add waves, [WOA]) / derived (Creature2 23839 Redmoon Pirate) / guess (two pirates every 45 s)',
           'Veteran only: the crew of the Void\'s Fury comes in pairs', phases=[1, 2], difficulty='veteran', actions=[adds]),
        ab('Ion Blaster', 54589, 20000, 34000, 'random_player', 'derived (Spell4 54589: 4 s cast, 6 s channel; description "Void\'s Fury - Whitevale Adventure Veteran") / guess (cadence, second phase)',
           'Veteran only (the spell is a Veteran row of the Void\'s Fury)', phases=[2], difficulty='veteran', hazard=hz(10500), jitter=2000),
    ]
    phases = [ph(1, 100, 'guess', 'Opening'), ph(2, 50, 'guess', 'Second half: mines and (veteran) the Ion Blaster; the thresholds are ours')]
    return boss('onghr', 'Captain Onghr (I, Captain)', ids(23832), 'captain-onghr-198', 'captain-onghr-198-veteran', objective=1371,
                notes='Third Redmoon vengeance event, aboard the Void\'s Fury: Crush, Man the Harpoons (reference: archived Jabbithole Captain Onghr); tracking cleave, run-home stun, tether mines, veteran add waves ([WOA]).',
                abilities=abilities, phases=phases, drop=('Crush',),
                aa_override=[31019, 31020],
                mech_basis='Crush is his 180 degree cleave (auto-attack); Man the Harpoons pulls everyone within 60 m and stuns for 3 s (derived, Spell4 30964).',
                first=10000, every=20000, armor=1, boss_key='onghr')


def barugh():
    wave = {'spawn': 23839, 'count': nv(3, 4), 'radius': 7.0, 'tag': 'troopers', 'attack': True, 'level': nv(40, 50), 'faction': 656, 'experience': nv(9, 12)}
    phases = [ph(1, 100, 'derived', 'Opening'),
              ph(2, 75, 'guess', 'First trooper wave ("waves of troopers", [WOA]); the thresholds are ours', on_enter=[{'yell': 'Cap\'n Barugh: "To arms, ye scurvy dogs!"'}, wave]),
              ph(3, 50, 'guess', 'Second wave', on_enter=[wave]),
              ph(4, 25, 'guess', 'Third wave and the fire spreads', on_enter=[wave])]
    abilities = [ab('Troopers', None, 0, 0, 'self', 'guess', 'placeholder', phases=[99])][:0]
    return boss('barugh', "Cap'n Barugh (Loose Ends: Redmoon)", ids(40311), 'capn-barugh-35', 'capn-barugh-35-veteran', objective=1484,
                notes="Redmoon finale at the clubhouse (reference: archived Jabbithole Cap'n Barugh, Group Superior, 257,920 / 422,760): Slice, Slash, Flame Sheath, Wildfire, Burning; trooper waves, a slow stunnable cross telegraph, the Blazing Sword chase; veteran chasing laser ([WOA]).",
                phases=phases, armor=1, drop=('Burning',), first=9000, every=24000,
                mech_basis=('Flame Sheath is a 6 s channel around him that ignites everything it hits (Flaming Laceration stacks); Wildfire is the slow cross of squares (4.2 s cast) with a stun and '
                            'the Burning damage over time (derived: Spell4 42069, 42079, 32475). The trooper waves at 75, 50 and 25% are ours; the Blazing Sword chase and the veteran laser are not built.'),
                extra={'on_reset': [{'despawn': 'troopers'}], 'on_death': [{'despawn': 'troopers'}]})


# -- the Darkspur line ------------------------------------------------------------------------------------------------------

def tragg():
    phases = [ph(1, 100, 'derived', 'Opening'), ph(2, 50, 'guess', 'Below half he throws grenades faster (guess: the Lightning Grenade is his signature)')]
    abilities = [ab('Lightning Grenade', 30947, 9000, 18000, 'random_player', 'derived (Spell4 30947: 1.5 s cast -> Stuck Lightning Grenade 30952: 5 m circle, snare 8 s, Lightning Dispersion 30956 damage over time) / reference (archived page) / guess (cadence)',
                    'A grenade sticks to a player; the others spread out from it', phases=[1], jitter=2000),
                 ab('Lightning Grenade', 30947, 6000, 10000, 'random_player', 'derived (Spell4 30947, as above) / guess (twice as often below half)', 'Second phase', phases=[2], jitter=1500)]
    return boss('tragg', 'Tragg (The Meatlocker)', ids(23801), 'tragg-197', None, objective=1489,
                notes='Darkspur finale of the vengeance line, in the Meatlocker (reference: archived Jabbithole Tragg, The Meatlocker, Group Superior, 266,270): Quick Shot, Lightning Dispersion, Flame Blast; with his four lieutenants (Creature2 45227-45230).',
                abilities=abilities, rotation=['Flame Blast'], phases=phases, armor=1, first=12000, every=22000, drop=('Lightning Dispersion',),
                hp=(266270, int(266270 * 1.9), 'reference (normal: archived Jabbithole tragg-197, Drop 4, 2015-04-17) / guess (veteran: 1.9 times, the ratio of the bosses whose veteran pages exist; no veteran page of Tragg survives)'),
                mech_basis='Flame Blast is a 5 s channel cone (15 m, 30 degrees) that can be interrupted (derived, Spell4 30959).')


def krogg(key, name, normal, vet, slug_n, slug_v, objective, moves, set_name):
    """One of the four Krogg lieutenants. `moves`: the abilities to keep ({name: (first, every)}) and the extras."""
    hp_n, hp_v, lab = health(slug_n, slug_v)
    aa, rot = kit_abilities(slug_n, slug_v, first=5000, every=16000)
    keep = []
    for a in rot:
        if a['name'] in moves:
            f, e = moves[a['name']]
            a['first_ms'], a['every_ms'] = f, e
            keep.append(a)
    enc = {'tuning': tuning(hp_n, hp_v), 'leash_range': 90.0, 'auto_attack': aa or True, 'on_aggro': [signal_map('boss_engaged', key)],
           'on_reset': [signal_map('boss_reset', key)], 'on_death': [signal_map('boss_down', key)]}
    basis = ('Ability list: ' + (JHP % (JH[slug_n][6], slug_n)) + ' (reference); casts and telegraphs are the spells\' own (derived); the two veteran-only abilities are the aura procs of '
             'Fiery Offense / Sapping Attacks / Explosive Blows / Vital Strikes (Spell4 54301-54330, derived) listed on the veteran page. ' + TUNE_BASIS + '. Health: ' + jh_basis(slug_n, slug_v))
    return encounter_block(key, name, objective, {N: normal, V: vet} if vet else {N: normal}, '%s lieutenant of the Krogg gang (%s).' % (name, set_name),
                           keep, [ph(1, 100, 'derived', 'one phase: no thresholds are documented')], enc, LBL, basis, role='miniboss')


def krogg_set(suffix, ids_, objectives, slug_suffix, set_name):
    """Bragg, Zorgg, Vincenzok and Grazati (event 289 or event 290's guards)."""
    b, z, v, g = ids_
    return [
        krogg('bragg' + suffix, '"Scars" Bragg', b[0], b[1], 'scars-bragg-' + slug_suffix, 'scars-bragg-%s-veteran' % slug_suffix, objectives[0],
              {'Double Strike': (8000, 20000), 'Hack and Slash': (14000, 22000), 'Onslaught': (11000, 20000), 'Overpower': (20000, 30000), 'Explosive Blow': (16000, 26000)}, set_name),
        krogg('zorgg' + suffix, '"Bigtime" Zorgg', z[0], z[1], 'bigtime-zorgg-' + slug_suffix, 'bigtime-zorgg-%s-veteran' % slug_suffix, objectives[1],
              {'Shell Storm': (8000, 18000), 'Longshot': (14000, 22000), 'Mortar Barrage': (18000, 28000), 'Explosive Blow': (16000, 26000), 'Fiery Blast': (12000, 22000), 'Vital Bleed': (20000, 30000)}, set_name),
        krogg('vincenzok' + suffix, '"Double Tap" Vincenzok', v[0], v[1], 'double-tap-vincenzok-' + slug_suffix, 'double-tap-vincenzok-%s-veteran' % slug_suffix, objectives[2],
              {'Wild Barrage': (8000, 16000), 'Precision Blast': (13000, 20000), 'Vital Bleed': (20000, 30000)}, set_name),
        krogg('grazati' + suffix, '"Hot Stuff" Grazati', g[0], g[1], 'hot-stuff-grazati-' + slug_suffix, 'hot-stuff-grazati-%s-veteran' % slug_suffix, objectives[3],
              {'Erupting Fissure': (9000, 22000), 'Firestorm': (15000, 26000), 'Fiery Blast': (12000, 22000)}, set_name),
    ]


# -- the Protostar line --------------------------------------------------------------------------------------------------------

def contractors():
    out = []
    pairs = [('wric', '"Sureshot" Semi Wric', 39543, 'sureshot-semi-wric-35', 1343, {'Longshot': (8000, 16000), 'Dodge': None}),
             ('jensen', '"Quick Draw" Jensen', 39545, 'quick-draw-jensen-35', 1345, {}),
             ('alcina', 'Assassin Alcina', 39546, 'assassin-alcina-35', 1347, {})]
    for key, name, cid, slug, obj, _ in pairs:
        extra = []
        if key == 'wric':
            extra = [ab('Dodge', 41610, 7000, 14000, 'self', 'derived (Spell4 41610: a dash in a random direction) / guess (cadence)', 'PE295 Dash Random; the contractors dodge around the room')]
        if key == 'jensen':
            extra = [ab('Ricochet Shot', 45772, 8000, 13000, 'random_player', 'derived (Spell4 45772: 0.8 s cast, 1 m x 30 m line, bounces 45776) / reference (archived page) / guess (cadence)',
                        'PE295 Ricochet Shot', jitter=1500),
                     ab('Dodge', 41610, 7000, 14000, 'self', 'derived (Spell4 41610) / guess (cadence)', 'PE295 Dash Random')]
        if key == 'alcina':
            extra = [ab('Dodge', 41610, 7000, 14000, 'self', 'derived (Spell4 41610) / guess (cadence)', 'PE295 Dash Random')]
        e = boss(key, name, ids(cid), slug, slug + '-veteran', objective=obj, role='miniboss', abilities=extra, drop=('Ricochet Shot',) if key == 'jensen' else (),
                 notes='One of the three contractors of The Contractors (event 295; Group Superior).', first=7000, every=15000,
                 mech_basis='Boss of one of three rooms; the explosive barrels and the gates between rooms are not built.')
        out.append(e)
    return out


def overbot():
    adds = {'spawn': 40326, 'count': nv(2, 3), 'radius': 6.0, 'tag': 'specialists', 'attack': True, 'level': nv(40, 50), 'faction': 255}
    abilities = [ab('Delivery Specialists', None, 20000, 42000, 'self', 'reference (Creature2 40326 "Protostar Delivery Specialist - PE367 Protostar Final") / guess (cadence, count)',
                    'The Protostar send specialists to Overbot\'s aid', actions=[adds], jitter=2000),
                 ab('Lacerate', 54406, 13000, 17000, 'random_player', 'derived (Spell4 54406: 5.5 s cast, 2 m circle, knockdown 2 s)  / guess (cadence)',
                    'PE367 Protostar Final Lacerate: a unit on the player', hazard=hz(6300), jitter=2000)]
    phases = [ph(1, 100, 'derived', 'Opening'), ph(2, 50, 'guess', 'Second half: Power Surge arrives (the surge buffs his damage for 15 s)')]
    return boss('overbot', 'Overbot (Loose Ends: Protostar)', ids(23809), 'overbot-35', 'overbot-35-veteran', objective=1400,
                notes='Protostar finale (reference: archived Jabbithole Overbot, Group Prime, 471,010 / 1,013,314): Electric Shot, Punch, Bash, Short Circuit, Electrostatic Field and Burst, Overload.',
                abilities=abilities, phases=phases, armor=2, first=9000, every=24000, drop=('Electrostatic Burst', 'Punch', 'Bash'), targets={'Electrostatic Field': 'self'},
                aa_override=[65735],
                mech_basis=('Short Circuit is a 3 s cast and 3 s channel with a 15 m knockdown (a Moment of Opportunity window); Overload sends rings outwards and gives him a shield '
                            'before Power Surge (derived: Spell4 30971, 30992, 30995).'))


def haggar():
    return boss('haggar', 'Haggar the Hammer (Loose Ends: Darkspur)', ids(40406), 'haggar-the-hammer-35', 'haggar-the-hammer-35-veteran', objective=1414,
                notes='Darkspur finale (reference: archived Jabbithole Haggar the Hammer, Group Superior, 217,000 / 430,500): Clobber, Smash, Crushing Flurry, Crushing Rush.',
                armor=1, first=10000, every=22000, aa_override=[65952, 65953],
                mech_basis='Crushing Flurry is a 3.5 s cast and a 3.8 s channel in a 60 degree cone; Crushing Rush a 3.8 s channel down a 17 m lane (derived: Spell4 66259, 66262).')


# -- the Redmoon rescue ---------------------------------------------------------------------------------------------------------

def skarn():
    hound = {'spawn': 68153, 'count': 1, 'radius': 6.0, 'tag': 'hound', 'attack': True, 'level': 40, 'faction': 1168, 'experience': 2}
    abilities = [ab('Sicced', 77223, 0, 0, 'self', 'derived (Spell4 77223) / reference (K-9 Attack Hound, Creature2 68153, Group Minion) / guess (hound at 70 and 35%)', 'Bad Cop - Sicced', phases=[99])][:0]
    phases = [ph(1, 100, 'derived', 'Opening'),
              ph(2, 70, 'guess', 'Sicc the hound (the K-9 Attack Hound is part of the fight, Creature2 68153)', on_enter=[hound]),
              ph(3, 35, 'guess', 'The hound again', on_enter=[hound])]
    return boss('skarn', 'Bad Cop Skarn (Redmoon Rescue)', ids(68151), 'bad-cop-skarn-200', 'bad-cop-skarn-200-veteran', objective=None,
                notes='Jailer of the Holding Cells (event 292; reference: archived Jabbithole Bad Cop Skarn, Group Superior, 252,462 / 544,869): Electrocute, Flash Bang, Pulse Blast (normal).',
                phases=phases, first=8000, every=20000, armor=1, aa_override=True,
                prefer={'Pulse Blast': 77225}, targets={'Flash Bang': 'self', 'Pulse Blast': 'target'}, everies={'Flash Bang': 28000}, while_casting=('Electrocute', 'Pulse Blast'),
                mech_basis=('Pulse Blast is a 1.25 s cast fan of three cones; Flash Bang a 6 m circle that disorients and subdues (the spell row says a 60 s channel, which cannot be how it played: the other attacks '
                            'are cast while it runs); Electrocute a 3 s channel along two 4 m x 19 m lines (derived: Spell4 77224/77225, 77207, 77205).'),
                extra={'on_reset': [{'despawn': 'hound'}], 'on_death': [{'despawn': 'hound'}]})


# -- the alliances -------------------------------------------------------------------------------------------------------------

def kozrek():
    return boss('kozrek', 'Assassin Kozrek (Big Trouble in Little Mikros)', ids(39096), 'assassin-kozrek-35', 'assassin-kozrek-35-veteran', objective=1142,
                notes="Assassin of the Sons of Ravok's second job (event 301; reference: archived Jabbithole Assassin Kozrek, Group Superior, 208,500 / 423,000).",
                first=6000, every=15000, role='miniboss', aa_override=[65715, 65716],
                prefer={'Kozrek Slice': 41256},
                mech_basis=('Kozrek Leap (3 s cast, 7 m circle) then Rending Wave; Kozrek\'s Toxin stacks a damage over time and cuts healing by a quarter, cured at the Medical Station '
                            '(Creature2 39099, Spell4 41264 Receiving Antidote); he stealths (Spell4 41278). The antidote and the stealth are not built (derived, Spell4 41256-41281).'))


def thrashers():
    out = []
    out.append(boss('ma_thrasher', '"Ma" Thrasher (Blood Feud)', ids(39373), 'ma-thrasher-35', 'ma-thrasher-35-veteran', objective=1140,
                    notes='Matriarch of the Thrasher gang (event 299; reference: archived Jabbithole "Ma" Thrasher, Group Superior, 433,800). The page lists Jab and Punch only.',
                    role='miniboss', first=8000, every=20000,
                    mech_basis='Only two attacks are listed: she is a sponge of 433,800 health with a tank\'s two jabs (the page lists nothing else).'))
    out.append(boss('pa_thrasher', '"Pa" Thrasher (Training Day)', ids(39362), 'pa-thrasher-35', 'pa-thrasher-35-veteran', objective=1452,
                    notes='Patriarch of the Thrashers (event 302; reference: archived Jabbithole "Pa" Thrasher, Group Challenger, 135,840 / 284,252).',
                    role='miniboss', first=7000, every=15000, aa_override=[65715, 65716],
                    mech_basis='Slashing Strikes, Feet of Fury, Slicing Arcs, Wallop and Pounce (derived: Spell4 66353-66358, 43864/43865).'))
    for key, name, cid, objective, slug in (('drekaar', 'Deserter Drekaar', 39011, 1304, 'deserter-drekaar-35'), ('kolaza', 'Deserter Kolaza', 39012, 1307, 'deserter-kolaza-35'),
                                             ('zania', 'Deserter Zania', 39013, 1310, 'deserter-zania-35')):
        out.append(boss(key, name, ids(cid), slug, slug + '-veteran', objective=objective, role='miniboss', first=7000, every=15000,
                        notes='One of the three deserters of Death Before Dishonor (event 300; Group Challenger).',
                        aa_override=[65715, 65716] if key == 'drekaar' else ([65950, 65951] if key == 'kolaza' else [65717]),
                        mech_basis='Kit of the archived page.'))
    return out


def hackerbot():
    return boss('hackerbot', 'Protostar Hackerbot (Defend the Null Point!)', ids(24737), 'protostar-hackerbot-35', 'protostar-hackerbot-35-veteran', objective=332,
                notes='Event 151 objective 332 "Find and Kill the Protostar Hackerbot" (reference: archived Jabbithole Protostar Hackerbot, Group Challenger, 109,620 / 205,000).',
                role='miniboss', first=6000, every=14000, mech_basis='Retrieval Protocol, Controlled Spin, Swipe, Steel Spikes, Pound.')


def all_bosses():
    out = [goonbot(), onghr(), barugh(), tragg(), overbot(), haggar(), skarn(), kozrek()]
    out += contractors()
    out += thrashers()
    out.append(hackerbot())
    return out
