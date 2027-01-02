"""Trash kits and the army's unit table of War of the Wilds (Level 2).

The Moodies' units, the neutral shrine guards, the champions' bots and decoys are kits built from the archived Jabbithole ability lists (reference) and
the client's spell rows (derived); the cadences are ours (guess). The Skeech units are friendly to players and have no kit: the map script moves them
and the exchange of blows between the two armies is scripted (the creature AI fights players, not creatures), so their numbers are the army table
below (`UNITS`), labelled guess where no page gives them.
"""
from wotw_common import *  # noqa: F401,F403
from wotw_common import ab, ph, nv, N, V, ids, JH, JHP, vet_of, cname, AW, TTH, OC  # noqa: E402,F401
from crimelords_kits import kit  # noqa: E402

# -- the army --------------------------------------------------------------------------------------------------------------------------------
# Health: the archived Jabbithole pages (reference). A page that pools several rows of one name takes the low end for fodder (the pooled higher rows are the
# stronger units that share the name); tier 3 on normal has no page (the Skeech reach tier 3 only at the shrines, and the veteran pages are what survives)
# and is the veteran figure scaled by the basic minion's normal / veteran ratio (guess).
SKEECH_BASIC = 25930
MOODIE_BASIC = 26046
RATIO = 19432 / 55129.0   # the basic minion, normal over veteran

# key -> (side, tier, line, normal creature row, page of the normal health, health normal, veteran page, veteran health, disguise spell of the tier)
UNITS = {
    'skeech_basic': dict(side='skeech', tier=1, line=None, creature=25930, vet=52468, page='coldburrow-minion-32', hp=(19432, 55129), disguise=None),
    'skeech_warrior': dict(side='skeech', tier=2, line='battle', creature=26107, page='coldburrow-warrior-32', hp=(27264, 77234), disguise=31670),
    'skeech_shaman': dict(side='skeech', tier=2, line='magic', creature=26108, page='coldburrow-shaman-32', hp=(17281, 55129), disguise=31672),
    'skeech_hunter': dict(side='skeech', tier=2, line='hunt', creature=26109, page='coldburrow-hunter-32', hp=(21768, 67312), disguise=31673),
    'skeech_tribeguard': dict(side='skeech', tier=3, line='battle', variant=1, creature=26107, page='coldburrow-tribeguard-32-veteran', hp=(None, 121480), disguise=31674),
    'skeech_berserker': dict(side='skeech', tier=3, line='battle', variant=2, creature=26107, page='coldburrow-berserker-32-veteran', hp=(None, 90985), disguise=31675),
    'skeech_frost_shaman': dict(side='skeech', tier=3, line='magic', variant=1, creature=26108, page='coldburrow-frost-shaman-32-veteran', hp=(None, 120480), disguise=31676),
    'skeech_blood_shaman': dict(side='skeech', tier=3, line='magic', variant=2, creature=26108, page='coldburrow-blood-shaman-32-veteran', hp=(None, 120480), disguise=31677),
    'skeech_packmaster': dict(side='skeech', tier=3, line='hunt', variant=1, creature=26109, page='coldburrow-packmaster-32-veteran', hp=(None, 90735), disguise=31678),
    'skeech_skug_herder': dict(side='skeech', tier=3, line='hunt', variant=2, creature=26109, page='coldburrow-skug-herder-32-veteran', hp=(None, 120730), disguise=31679),
    'moodie_basic': dict(side='moodie', tier=1, line=None, creature=26046, vet=52470, page='samu-samu-minion-32', hp=(19432, 55129), disguise=None),
    'moodie_warrior': dict(side='moodie', tier=2, line='battle', creature=26157, page='samu-samu-warrior-32-veteran', hp=(27264, 77234), disguise=31680),
    'moodie_shaman': dict(side='moodie', tier=2, line='magic', creature=26116, page='samu-samu-shaman-32', hp=(17281, 55129), disguise=31683),
    'moodie_hunter': dict(side='moodie', tier=2, line='hunt', creature=26117, page='samu-samu-hunter-32', hp=(21768, 67312), disguise=31684),
    'moodie_frost_shaman': dict(side='moodie', tier=3, line='magic', variant=1, creature=26118, page='samu-samu-frost-shaman-32-veteran', hp=(None, 120480), disguise=31687),
    'moodie_blood_shaman': dict(side='moodie', tier=3, line='magic', variant=2, creature=26120, page='samu-samu-blood-shaman-32-veteran', hp=(None, 120480), disguise=31688),
    'moodie_packmaster': dict(side='moodie', tier=3, line='hunt', variant=1, creature=26121, page='samu-samu-packmaster-32-veteran', hp=(None, 90735), disguise=31689),
    'moodie_tribeguard': dict(side='moodie', tier=3, line='battle', variant=1, creature=26157, page='samu-samu-tribeguard-32-veteran', hp=(None, 121480), disguise=31685),
    'skeech_guardian': dict(side='skeech', tier=2, line=None, creature=25930, vet=52468, page='coldburrow-guardian-32', hp=(41809, 144984), disguise=None, aura=54646),
    'moodie_guardian': dict(side='moodie', tier=2, line=None, creature=26046, vet=52470, page='samu-samu-guardian-32', hp=(41809, 130897), disguise=None, aura=54647),
}


def unit_table():
    """The army table for the map script: creature rows, health at both difficulties (reference / guess) and the tier's disguise."""
    out = {}
    for key, u in UNITS.items():
        n, v = u['hp']
        label = 'reference'
        if n is None:
            n = int(round(v * RATIO))
            label = 'reference (veteran page) / guess (normal: the veteran figure scaled by the basic minion\'s ratio %.3f)' % RATIO
        page = u['page']
        out[key] = {
            'side': u['side'], 'tier': u['tier'], 'line': u['line'], 'variant': u.get('variant'), 'creature': u['creature'], 'vet_creature': u.get('vet'),
            'health': {'normal': n, 'veteran': v}, 'disguise': u['disguise'], 'aura': u.get('aura'), 'page': page,
            'provenance': 'reference' if label == 'reference' else 'guess',
            'basis': ('Creature2 %d %s (derived); health: archived Jabbithole %s %s (%s)' % (u['creature'], cname(u['creature']), page, JHP % (JH[page][6], page) if page in JH else '', label)),
        }
    return out


# -- kits --------------------------------------------------------------------------------------------------------------------------------------

def hp_of(slug_n, slug_v=None):
    """Health at both difficulties from archived pages (the low end of a pooled page, the veteran page's when there is one)."""
    n = JH[slug_n][0] if slug_n in JH and JH[slug_n][0] else None
    v = JH[slug_v][0] if slug_v and slug_v in JH and JH[slug_v][0] else None
    if n is None and v is None:
        return None
    return {N: {'health': n or int(round(v * RATIO)), 'damage_scale': 1.0}, V: {'health': v or int(round(n / RATIO))}}


def trash_kit(tid, cid, slug_n, slug_v=None, note=None, **kw):
    hp = kw.pop('hp', None) or hp_of(slug_n, slug_v)
    k = kit(tid, cname(cid), ids(cid), slug_n, slug_v, hp=hp, note=note, **kw)
    return k


def all_kits():
    out = []
    # the Moodies' units (hostile to players; the army table gives their numbers for the exchange with the Skeech)
    pages = [('moodie_basic', 26046, 'samu-samu-minion-32', 'samu-samu-minion-32-veteran'), ('moodie_warrior', 26157, 'samu-samu-warrior-32-veteran', None),
             ('moodie_shaman', 26116, 'samu-samu-shaman-32', 'samu-samu-shaman-32-veteran'), ('moodie_hunter', 26117, 'samu-samu-hunter-32', 'samu-samu-hunter-32-veteran'),
             ('moodie_frost_shaman', 26118, 'samu-samu-frost-shaman-32', 'samu-samu-frost-shaman-32-veteran'), ('moodie_blood_shaman', 26120, 'samu-samu-blood-shaman-32', 'samu-samu-blood-shaman-32-veteran'),
             ('moodie_packmaster', 26121, 'samu-samu-packmaster-32', 'samu-samu-packmaster-32-veteran')]
    table = unit_table()
    for tid, cid, sn, sv in pages:
        h = table[tid]['health']
        k = trash_kit('wotw-' + tid.replace('_', '-'), cid, sn, sv, leash=45.0, hp={N: {'health': h['normal'], 'damage_scale': 1.0}, V: {'health': h['veteran']}},
                      note='Creature2 %d "%s" (%s); ability list: archived Jabbithole %s (reference); spells and telegraphs from the Spell4 rows (derived); first casts and repeats are ours (guess)' % (cid, cname(cid), tid, sn))
        # the Moodies' tier rows have no veteran creature rows (derived): the normal row serves both difficulties, the tuning gives the veteran health
        k['creature_id'] = {N: cid} if not vet_of(cid) else k['creature_id']
        out.append(k)
    # the control points' guards (the basic minion plus the Guardian aura 54646 / 54647)
    # the neutral shrine guards
    out.append(trash_kit('wotw-yeti', 25960, 'yeti-snowstalker-32', 'yeti-snowstalker-32-veteran', leash=45.0,
                         note='Creature2 25960 "Yeti Snowstalker - NWADV" / 52513 veteran; ability list: archived Jabbithole yeti-snowstalker-32 (reference)'))
    out.append(trash_kit('wotw-rootbrute', 25961, 'rootbrute-deathcap-32', 'rootbrute-deathcap-32-veteran', leash=45.0,
                         hp={N: {'health': 21570, 'damage_scale': 1.0}, V: {'health': JH['rootbrute-deathcap-32-veteran'][0]}},
                         note='Creature2 25961 "Rootbrute Deathcap - NWADV" / 52511 veteran; the intro\'s guards of the energy source (event 170 / 171 objective 509/543) and the shrines\' guards; ability list: archived Jabbithole rootbrute-deathcap-32-veteran (reference; the normal page was not archived: its health there is the client\'s creature formula, derived)'))
    out.append(trash_kit('wotw-shadowling', 46709, 'wilds-shadowling-32', 'wilds-shadowling-32-veteran', leash=60.0,
                         note='Creature2 46709 "Wilds Shadowling - Summon - Normal - NWADV": the adds of Call of Darkness; ability list: archived Jabbithole wilds-shadowling-32 (reference)'))
    # the champions' companions
    for tid, cid, slug in (('wotw-maimbot-dominion', 25887, 'maimbot-r4-32'), ('wotw-maimbot-exile', 25890, 'maimbot-r4-32'), ('wotw-clone-dominion', 44269, 'phantasmal-clone-32'),
                           ('wotw-clone-exile', 44280, 'phantasmal-clone-32')):
        k = trash_kit(tid, cid, slug, slug + '-veteran' if slug + '-veteran' in JH else None, leash=60.0,
                      note='Creature2 %d "%s"; ability list: archived Jabbithole %s (reference)' % (cid, cname(cid), slug))
        out.append(k)
    for tid, cid, slug in (('wotw-decoy-dominion', 52607, 'umbras-decoy-32-veteran'), ('wotw-decoy-exile', 52608, 'shadovins-decoy-32-veteran')):
        out.append(trash_kit(tid, cid, slug, None, leash=60.0, hp={N: {'health': JH[slug][1]}, V: {'health': JH[slug][1]}},
                             note='Creature2 %d "%s" (the veteran decoy, Quick Slash only); archived Jabbithole %s (reference)' % (cid, cname(cid), slug)))
    # the intro's warriors (Panzara / Flint, "Intro Version"): the champions' kit, hostile in the intro
    out.append(trash_kit('wotw-intro-panzera', 26961, 'panzera-32', 'panzera-32-veteran', leash=45.0, hp={N: {'health': 41912, 'damage_scale': 1.0}, V: {'health': 115855}},
                         note='Creature2 26961 "Panzara - Tank Warrior (Intro Version)": the Dominion Warrior of "The Short Straw" (event 170, objective 515); Panzera\'s kit (archived Jabbithole panzera-32, reference)'))
    out.append(trash_kit('wotw-intro-flint', 27102, 'flint-32', 'flint-32-veteran', leash=45.0, hp={N: {'health': 42944, 'damage_scale': 1.0}, V: {'health': 113265}},
                         note='Creature2 27102 "Flint - Tank-Warrior (Dominion Intro Version)": the Exile Warrior of "The Short Straw" (event 171, objective 550); Flint\'s kit (archived Jabbithole flint-32, reference)'))
    return out
