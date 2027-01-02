"""Trash kits and the rival acolytes of the Bay of Betrayal (Level 2).

Trash: the creatures' kits are the archived Jabbithole ability lists (reference) where a page survives, the shared "(at) <family>" spell rows of the
client otherwise (derived: the creature rows are described "... - Stage 1 / Setpiece 1 - Levian Bay Adventure" and the spells of their family are
described "[TELEGRAPH](at) Ravenok ..."); which family a creature without a page belongs to is our reading of its name (guess). Cadences are ours (guess).

The rival acolytes are twenty Group Prime creatures ("Tribute - Levian Bay Adventure") that play a player class. Their spells are the "(at) <Class>" rows
of the client (derived); the archived pages list the abilities of nine of them (reference). Which of a class's spells the others use is the class's
basic set (guess). Four teams of five (a tank, a healer, three damage dealers) are our grouping of the roster by role (guess); two are drawn for a run.
"""
from bay_common import *  # noqa: F401,F403
from bay_common import ab, ph, nv, N, V, ids, JH, JHP, cname, row, tx  # noqa: E402,F401
from crimelords_kits import kit, kit_abilities, spell_meta  # noqa: E402
import crimelords_jh as _cj  # noqa: E402

# -- synthetic ability lists ------------------------------------------------------------------------------------------------------------------

# Families that have no archived page: the spells of their "(at) <family>" rows (derived), which creature uses them is our reading (guess).
FAMILY = {
    'bay-malverine': [('Swipe', 78343), ('Claw', 78344), ('Wild Thrashing', 78345), ('Savage Shred', 78346), ('Rolling Thunder', 78347)],
    'bay-malverine-alpha': [('Swipe', 78343), ('Claw', 78344), ('Wild Thrashing', 78345), ('Savage Shred', 78346), ('Rolling Thunder', 78347), ('Augmented Howl', 79131)],
    'bay-malverine-runt': [('Swipe', 78343), ('Claw', 78344)],
    'bay-star-comm-shaman': [('Arcane Bolt', 79198), ('Kinetic Beams', 79199), ('Logic Bombs', 79200), ('Lattice', 79202), ('Mind Crush', 79203)],
    'bay-elder-sentry': [('Swipe', 79204), ('Swing', 79205), ('Homing Missile Salvo', 79210)],
    'bay-elder-augmentor': [('Swipe', 79204), ('Swing', 79205), ('Acrobatic Dash', 79207)],
    'bay-mottled-fur-alpha': [('Tear', 79180), ('Gnash', 79181), ('Gnashing Jaws', 79182), ('Piercing Howl', 79183)],
    'bay-wildclaw-ravager': [('Swipe', 79240), ('Claw', 79241)],
}
_cj.ABIL.update(FAMILY)

# The auto-attacks of a class (derived: "[AA] <name> - Levian Bay Adventure" rows 79450-79462)
CLASS_AA = {'warrior': [(('Slash', 79451)), ('Slash', 79452)], 'stalker': [('Slice', 79453), ('Slice', 79454)], 'slinger': [('Blast', 79455), ('Blast', 79456)],
            'esper': [('Strike', 79457)], 'medic': [('Jolt', 79462)], 'engineer': [('Shot', 79450)], 'prodigy': [('Strike', 79457)]}

# The castable set of a class: the base rows of "(at) <Class> - ..." (derived). (name, Spell4 id of the cast)
CLASS_KIT = {
    'warrior': [('Relentless Strikes', 76461), ('Rampage', 76469), ('Kick', 76484), ('Tremor', 76485)],
    'stalker': [('Impale', 77966), ('Stagger', 77971), ('Decimate', 76517), ('Shred', 77933)],
    'slinger': [('Ignite', 76684), ('Wild Barrage', 76692), ('Flash Freeze', 76556), ('Dual Fire', 76538)],
    'engineer': [('Electrocute', 76647), ('Bio Shell', 76651), ('Obstruct Vision', 76654), ('Ricochet', 76443)],
    'medic': [('Fissure', 78000), ('Collider', 78005), ('Atomize', 78006), ('Dual Shock', 76623)],
    'esper': [('Mind Burst', 78064), ('Restraint', 78048), ('No Remorse', 78041), ('Telekinetic Strike', 76606)],
    'prodigy': [],
}
HEAL_KIT = {'slinger': ('Healing Torrent', 76546), 'esper': ('Soothe', 76602), 'medic': ('Shield Surge', 76626), 'prodigy': ('Shield Surge', 76626)}
HEALS = ('Healing Torrent', 'Soothe', 'Shield Surge')

# key -> (creature, class, role, team, page slug if a page survives, extra abilities beyond the class set, drop)
ROSTER = [
    # team 1
    ('zekoza', 67577, 'stalker', 'tank', 1, 'zekoza-307-veteran', [], ()),
    ('shan', 67580, 'esper', 'healer', 1, 'shan-barkheart-307-veteran', [], ()),
    ('kovrin', 67586, 'medic', 'dps', 1, 'kovrin-ulovic-307-veteran', [], ()),
    ('mogar', 67584, 'engineer', 'dps', 1, 'mogar-351-veteran', [], ()),
    ('hevruk', 67592, 'warrior', 'dps', 1, None, [], ()),
    # team 2
    ('barek', 67574, 'warrior', 'tank', 2, 'barek-the-brick-307-veteran', [('Grapple', 79641), ('Consuming Rage', 78142)], ()),
    ('lia', 67579, 'slinger', 'healer', 2, 'lia-zalkadec-307-veteran', [], ()),
    ('lonia', 67587, 'esper', 'dps', 2, 'lonia-stemthorn-307-veteran', [], ()),
    ('novox', 67588, 'engineer', 'dps', 2, None, [], ()),
    ('jeck', 67593, 'stalker', 'dps', 2, 'jeck-darkthistle-307-veteran', [], ()),
    # team 3
    ('vaerin', 67576, 'warrior', 'tank', 3, None, [('Grapple', 79641)], ()),
    ('needles', 67578, 'prodigy', 'healer', 3, None, [], ()),
    ('vekza', 67585, 'slinger', 'dps', 3, 'vekza-351-veteran', [], ()),
    ('zolga', 67591, 'stalker', 'dps', 3, None, [], ()),
    ('durazen', 67589, 'warrior', 'dps', 3, None, [], ()),
    # team 4
    ('dorgo', 67575, 'engineer', 'tank', 4, None, [], ()),
    ('daxen', 67581, 'medic', 'healer', 4, None, [], ()),
    ('virna', 67590, 'slinger', 'dps', 4, None, [], ()),
    ('calex', 67583, 'prodigy', 'dps', 4, None, [('Dark Technopathy', 78240), ('Energy Release', 78241)], ()),
    ('tziti', 67582, 'prodigy', 'dps', 4, None, [('Psychotic Infusion', 78255)], ()),
]
SPIRIT_OF_CALEX = 69136

RIVAL_BASIS = ('Creature2 %d "%s" (derived: "%s - Levian Bay Adventure", Group Prime, level 50, faction 1355); the %s (derived: the "(at) %s" rows of Spell4)%s. '
               'Cadences are ours (guess); the role (%s) is the creature description\'s')


def rival_slug(key):
    return 'bay-rival-' + key


def rival_abilities(key, cid, klass, role, page, extra):
    """The (name, spell) list of a rival: its archived page's names matched to the class's cast rows, or the class's basic set, plus its extras and its auto-attacks."""
    kitl = list(CLASS_KIT[klass])
    listed = None
    if page and page in _cj.ABIL:
        listed = {name for name, _sid in _cj.ABIL[page]}
        chosen = [(n, s) for n, s in kitl if n in listed]
        # the page's names that the class set has no cast row for are kept with the page's own id
        have = {n for n, _ in chosen}
        for name, sid in _cj.ABIL[page]:
            if name not in have and name not in {a[0] for a in CLASS_AA.get(klass, [])} and name not in ('Unarmed Attack',) and sid not in {s for _, s in chosen}:
                m = spell_meta(sid)
                if 'AA' in m['desc'] or 'AUTO' in m['desc'].upper():
                    continue
                if any(x in m['desc'] for x in ('(damage)', '(dmg)', 'proxy', 'Proxy', 'PROXY')):
                    continue
                chosen.append((name, sid))
                have.add(name)
        kitl = chosen if chosen else kitl[:2]
    else:
        kitl = kitl[:3]
    if role == 'healer' and HEAL_KIT.get(klass):
        kitl = [HEAL_KIT[klass]] + kitl[:2]
    kitl = kitl + [e for e in extra if e[0] not in {n for n, _ in kitl}]
    return CLASS_AA[klass] + kitl


def rival_kits():
    """Every rival as a `units` block with its Script.Encounter kit."""
    out = []
    for key, cid, klass, role, team, page, extra, drop in ROSTER:
        slug = rival_slug(key)
        _cj.ABIL[slug] = rival_abilities(key, cid, klass, role, page, extra)
        hp = None
        if page and page in JH and JH[page][1]:
            hp = {N: {'health': JH[page][1], 'damage_scale': 1.0}, V: {'health': JH[page][1]}}
        note = RIVAL_BASIS % (cid, cname(cid), tx(row('Creature2', cid)['description']) if False else row('Creature2', cid)['description'].replace('[NORMAL]', '').strip(),
                              ('abilities: archived Jabbithole %s (reference), matched to the class rows' % page) if page else 'abilities: the class\'s basic set (guess: no page of this acolyte survives)',
                              klass.capitalize() if klass != 'slinger' else 'Spellslinger', '' if hp is None else '; health: archived page ' + page + ' (reference)', role)
        k = kit('bay-rival-' + key, cname(cid), ids(cid), slug, None, note=note, leash=60.0, hp=hp, first=4000, every=14000, role='rival', events=True)
        for a in k['script']['encounter']['abilities']:
            if a['name'] in HEALS:
                a['target'] = 'self'
        k['team'] = team
        k['klass'] = klass
        k['rival_role'] = role
        k['script']['label'] = 'derived (the class rows) / reference (the archived page, where one survives) / guess (which spells, cadence)'
        out.append(k)
    return out


def teams():
    t = {}
    for key, cid, klass, role, team, page, extra, drop in ROSTER:
        t.setdefault(str(team), []).append({'key': key, 'creature': cid, 'class': klass, 'role': role})
    return t


# -- trash --------------------------------------------------------------------------------------------------------------------------------------

def _hp(slug):
    h = JH.get(slug)
    if not h or not h[1]:
        return None
    return {N: {'health': h[1], 'damage_scale': 1.0}, V: {'health': h[1]}}


# The original game's health of the creatures that borrowed another page's until 1.2.13. place_health.json has the one value that
# lowers the place again.
ORIGINAL_HEALTH = {
    68325: 227020,  # reference: archived Jabbithole augmented-darkclaw-alpha-349-veteran (the client's creature formula gives the same)
    67696: 205630, 67751: 153230, 68473: 151430, 69994: 5000,  # derived: the client's creature formula
    67754: 217832, 67755: 235737,  # derived: the formula (312,236, 337,902) by the Elder Sentinel's page to its formula (266,435 of 381,901)
}


def _original(cid):
    h = ORIGINAL_HEALTH.get(cid)
    return h and {N: {'health': h, 'damage_scale': 1.0}, V: {'health': h}}


def trash_kit(tid, cid, slug, note, role='trash', **kw):
    hp = _original(cid) or _hp(slug)
    k = kit(tid, cname(cid), ids(cid), slug, None, note=note, hp=hp, role=role, **kw)
    return k


def all_kits():
    out = []
    # Stage 1: the hallway from the shore to the cave (JH zone "Bay of Betrayal")
    out.append(trash_kit('bay-hill-runner', 67694, 'hill-runner-307', 'Creature2 67694 "Hill Runner - Stage 1" (Group Superior); ability list: archived Jabbithole hill-runner-307 (reference; the veteran page was not archived)', role='miniboss', leash=45.0))
    out.append(trash_kit('bay-rockside-growler', 67698, 'rockside-growler-307-veteran', 'Creature2 67698 "Rockside Growler - Stage 1" (Group Superior); ability list: archived Jabbithole rockside-growler-307-veteran (reference)', role='miniboss', leash=45.0))
    out.append(trash_kit('bay-mottled-fur-beta', 67697, 'mottled-fur-beta-307-veteran', 'Creature2 67697 "Mottled Fur Beta - Stage 1"; ability list: archived Jabbithole mottled-fur-beta-307-veteran (reference)', leash=45.0))
    out.append(trash_kit('bay-mottled-fur-alpha', 67696, 'bay-mottled-fur-alpha', 'Creature2 67696 "Mottled Fur Alpha - Stage 1" (the tank of the Dagun family); no page of its own: the Dagun rows 79180-79183 as its beta (guess)', leash=45.0))
    out.append(trash_kit('bay-seaside-tunneler', 67691, 'seaside-tunneler-307-veteran', 'Creature2 67691 "Seaside Tunneler - Stage 1"; ability list: archived Jabbithole seaside-tunneler-307-veteran (reference)', leash=45.0, drop=(56494,)))
    out.append(trash_kit('bay-seaside-crusher', 67692, 'seaside-crusher-307-veteran', 'Creature2 67692 "Seaside Crusher - Stage 1"; ability list: archived Jabbithole seaside-crusher-307-veteran (reference)', leash=45.0, drop=(56494,)))
    out.append(trash_kit('bay-augmented-rockpaw', 67752, 'augmented-rockpaw-307-veteran', 'Creature2 67752 "Augmented Rockpaw - Stage 1"; ability list: archived Jabbithole augmented-rockpaw-307-veteran (reference)', leash=45.0))
    # Setpiece 1: the augmented Malverine of the Trial of Will (the Darkclaws)
    out.append(trash_kit('bay-darkclaw-alpha', 68325, 'bay-malverine-alpha', 'Creature2 68325 "Augmented Darkclaw Alpha - Setpiece 1" (Group Superior); the Malverine rows 78343-78347 and Augmented Howl 79131 (derived: "[at] Levian Bay - Malverine - ..."); no page survives, the kit is the family\'s (guess)', role='miniboss', leash=60.0,
                         everies={'Rolling Thunder': 45000}))
    out.append(trash_kit('bay-darkclaw-beta', 68326, 'bay-malverine', 'Creature2 68326 "Augmented Darkclaw Beta - Setpiece 1" (Grunt); the Malverine rows 78343-78347 (derived); no page survives (guess)', leash=60.0, drop=('Rolling Thunder',)))
    out.append(trash_kit('bay-darkclaw-runt', 68337, 'bay-malverine-runt', 'Creature2 68337 "Augmented Darkclaw Runt - Setpiece 1" (Minion); the Malverine auto-attacks 78343-78344 (derived)', leash=60.0))
    out.append(trash_kit('bay-swiftfang-beta', 67700, 'bay-malverine-runt', 'Creature2 67700 "Augmented Swiftfang Beta - Setpiece 1" (Fodder); the Malverine auto-attacks (guess)', leash=60.0))
    out.append(trash_kit('bay-darkclaw-vignette', 69994, 'bay-malverine-alpha', 'Creature2 69994 "Augmented Darkclaw - Vignette 1" (Superior): the attackers of Herald Anku\'mar in the intro; the Malverine kit (guess)', role='miniboss', leash=60.0, everies={'Rolling Thunder': 45000}))
    # Stage 2: the way to the canimids
    out.append(trash_kit('bay-fogtalon-flayer', 67748, 'fogtalon-flayer-307-veteran', 'Creature2 67748 "Fogtalon Flayer - Stage 2"; ability list: archived Jabbithole fogtalon-flayer-307-veteran (reference)', leash=45.0))
    out.append(trash_kit('bay-fogtalon-thresher', 67749, 'fogtalon-thresher-307-veteran', 'Creature2 67749 "Fogtalon Thresher - Stage 2"; ability list: archived Jabbithole fogtalon-thresher-307-veteran (reference)', leash=45.0))
    out.append(trash_kit('bay-augmented-deathcap', 67750, 'augmented-deathcap-307-veteran', 'Creature2 67750 "Augmented Deathcap - Stage 2"; ability list: archived Jabbithole augmented-deathcap-307-veteran (reference)', leash=45.0))
    out.append(trash_kit('bay-augmented-rootflayer', 67751, 'augmented-deathcap-307-veteran', 'Creature2 67751 "Augmented Rootflayer - Stage 2": the same Rootbrute family as the Deathcap (rows 79185-79189); the Deathcap\'s list (guess)', leash=45.0))
    out.append(trash_kit('bay-wildclaw-ravager', 67747, 'bay-wildclaw-ravager', 'Creature2 67747 "Augmented Wildclaw Ravager - Stage 2": no page and no spells of its own survive; the Malverine fluff attacks 79240-79241 stand in (guess)', leash=45.0))
    # Stage 3: the thumper hallway and the vault's approach
    out.append(trash_kit('bay-elder-sentinel', 67756, 'elder-sentinel-350-veteran', 'Creature2 67756 "Elder Sentinel - Stage 3" (Challenger); ability list: archived Jabbithole elder-sentinel-350-veteran (reference)', leash=50.0, drop=(46809,)))
    out.append(trash_kit('bay-elder-sentry', 67754, 'bay-elder-sentry', 'Creature2 67754 "Elder Sentry - Stage 3" (Minion): the Eldan Protector family\'s ranged rows (79204, 79205, 79210; derived); which it uses is our reading (guess)', leash=50.0))
    out.append(trash_kit('bay-elder-augmentor', 67755, 'bay-elder-augmentor', 'Creature2 67755 "Elder Augmentor - Stage 3" (Grunt): the Eldan Protector family\'s melee rows (79204, 79205, 79207; derived) (guess)', leash=50.0))
    out.append(trash_kit('bay-star-comm-brawler', 68471, 'augmented-star-comm-brawler-350-veteran', 'Creature2 68471 "Augmented Star-Comm Brawler - Stage 3"; ability list: archived Jabbithole augmented-star-comm-brawler-350-veteran (reference)', leash=50.0))
    out.append(trash_kit('bay-star-comm-shaman', 68473, 'bay-star-comm-shaman', 'Creature2 68473 "Augmented Star-Comm Shaman - Stage 3" (Challenger): the guide says "the Shamans do some wicked crazy telegraphs" ([QT]); no page survives, the staff-caster family rows 79198-79203 (derived) are the kit (guess)', leash=50.0))
    # Setpiece 3: the gauntlet; its Security Sentinels drop the Battery Packs
    drop = [{'spawn': 67933, 'count': 1, 'radius': 1.5, 'tag': 'packs', 'attack': False}]
    k = trash_kit('bay-security-sentinel', 67932, 'security-sentinel-351-veteran', 'Creature2 67932 "Security Sentinel - Setpiece 3" (Challenger); ability list: archived Jabbithole security-sentinel-351-veteran (reference). Its death leaves a Battery Pack (Creature2 67933; objective 4433 "Kill Security Sentinels to get them to drop batteries")', leash=60.0, on_death=drop, drop=(46809,))
    out.append(k)
    out.append(trash_kit('bay-augmented-stalker', 67945, 'bay-wildclaw-ravager', 'Creature2 67945 "Augmented Stalker - Setpiece 3" (Minion): no page survives; the fluff attacks (guess)', leash=60.0))
    return out
