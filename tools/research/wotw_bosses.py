"""The bosses of War of the Wilds (Level 2): the three shrine bosses, the Samu-Samu Chieftain, the Giant Moodie Totem, the Coldburrow Queen and the enemy champions.

Source of each kit: the Abilities tab of its archived Jabbithole page (Spell4 ids; reference), the spells' own casts, telegraphs and cooldowns (derived), the
mechanics the guides name ([AW], [TTH], docs/dungeons/war-of-the-wilds.md); cadences and thresholds are ours (guess). Health: the archived pages (reference).
The champions are the AI team that plays the Moodies' side: ten classes, each in an Exile-named and a Dominion-named version ([AW]).
"""
from wotw_common import *  # noqa: F401,F403
from wotw_common import ab, ph, nv, N, V, ids, JH, JHP, AW, TTH, OC, row, tx  # noqa: E402,F401
from crimelords_common import health, tuning, hazard, signal_map, encounter_block, jh_basis  # noqa: E402
from crimelords_bosses import boss as _boss, hz  # noqa: E402,F401
from crimelords_kits import kit_abilities, spell_meta  # noqa: E402

HOSTILE_SHRINE = 897   # the shrine bosses' faction (hostile to players, friendly to nobody: Faction2Relationship)
LBL = 'derived (Spell4 casts, telegraphs, effects) / reference (the boss uses it: archived Jabbithole page) / guess (first cast, repeat)'


def boss(*a, **kw):
    kw.setdefault('leash', 70.0)
    return _boss(*a, **kw)


# -- the three shrine bosses ---------------------------------------------------------------------------------------------------------------

SHRINES = {
    # key: (boss creature, normal page, shrine creature of the capture, line of the upgrade, name of the zone)
    'hoarfrost': dict(creature=25967, slug='lord-hoarfrost-32', shrine=26317, line='battle', zone='the middle shrine (zone 595)', wl=37995),
    'corrupter': dict(creature=25970, slug='the-frozen-corrupter-32', shrine=26318, line='hunt', zone='Icefury Canyon (zone 4356), the north', wl=37997),
    'glaciax': dict(creature=25968, slug='glaciax-32', shrine=26319, line='magic', zone="Glaciax's Rise (zone 4357), the south", wl=37996),
}


def b_hoarfrost():
    abilities = [
        ab('Rock Throw', 69192, 6000, 14000, 'random_player',
           'derived (Spell4 69192 "Witch Giant - Rock Throw - Proxy": range 50) / reference ([AW]: he puts a telegraph on a player\'s last place and throws a rock; the archived page lists it) / guess (cadence)',
           'A rock thrown at a player', hazard=hz(2400), jitter=1500),
        ab('Unearthing Smash', 66137, 11000, 24000, 'target',
           'derived (Spell4 66137 "Witch Giant - Unearthing Smash - Tier 4 [M]": 2 s cast, 3 s channel, circle r7 in front, Knockdown 1.5 s; the six rocks 38494-38499) / reference ([AW]: a frontal smash and six telegraphs on a hexagon round him) / guess (cadence)',
           'Frontal smash that knocks up; the six rocks on the hexagon are not built (#316)', jitter=2000),
        ab('Devastation', 66135, 16000, 30000, 'self',
           'derived (Spell4 66135 "Witch Giant - Devastation - Tier 3": 2 s cast, circle r17, knockback 38440) / reference ([AW]: a big knockback ring that must be interrupted; unanswered, he gets a snaring telegraph for 5 s)',
           'The cast to interrupt (interrupt armor 1)', jitter=2000),
    ]
    return boss('hoarfrost', 'Lord Hoarfrost (neutral shrine boss, the middle)', ids(25967), 'lord-hoarfrost-32', 'lord-hoarfrost-32-veteran', objective=None,
                abilities=abilities, rotation=[], armor=1, first=6000, every=16000, aa_override=[65937, 65938], event_signal=False, role='boss',
                notes='Frost giant at the middle shrine ([AW], [TTH]): Rock Throw, Unearthing Smash, Devastation (interrupt it). Killing him opens the shrine of Battle (the melee line of the Skeech upgrades).',
                mech_basis=('The shrine bosses have no phases and rotate three abilities, one of which must always be interrupted ([AW]). Devastation unanswered is built as the cast landing; '
                            'the 5 s snaring telegraph that follows him is not (#316).'),
                module='WarOfTheWilds.Boss')


def b_corrupter():
    abilities = [
        ab('Ravage', 66180, 6000, 14000, 'target',
           'derived (Spell4 66180 "NWADV Ravager - Ravage": 3.6 s cast, 3 s channel, two circles r5 in front of him, Knockdown 3 s) / reference ([AW]: he smashes the zone in front of him with two big telegraphs; only the tank stands in front) / guess (cadence)',
           'A double smash in front of him', jitter=1500),
        ab('Strain Overgrowth', 62882, 12000, 24000, 'all_players',
           'derived (Spell4 62882 "NWADV - Strain Overgrowth - Single Target": 2 s cast, circle r2 -> 62883 damage -> 62884 Stun 4 s) / reference ([AW]: a telegraph on every member of the group that follows them until the cast is done, then roots stun whoever steps on them for 5 s)',
           'A circle on every player that bursts after 2 s and stuns (the follow is not built)', hazard=hz(2600), jitter=1500),
        ab('Call of Darkness', 45390, 18000, 36000, 'self',
           'derived (Spell4 45390 "Strain Ravager - Call of Darkness - Base n": 7 s cast, 7 s channel; ten summon effects of Wilds Shadowling, Creature2 46709) / reference ([AW]: summons adds, must be interrupted, the longer it is left the more adds)',
           'The cast to interrupt (interrupt armor 1): adds arrive while it runs (the module spawns two when it starts and six more when it completes)', jitter=2000),
    ]
    return boss('corrupter', 'The Frozen Corrupter (neutral shrine boss, the north)', ids(25970), 'the-frozen-corrupter-32', 'the-frozen-corrupter-32-veteran', objective=None,
                abilities=abilities, rotation=[], armor=1, first=6000, every=16000, aa_override=[66181, 66182], event_signal=False, role='boss',
                notes='The spider ravager at Icefury Canyon ([AW], [TTH]): a double smash, Strain Overgrowth on everyone, Call of Darkness (interrupt it). Killing it opens the Ancient Shrine (the hunter line).',
                mech_basis='Three abilities in rotation, one of which must be interrupted ([AW]).',
                module='WarOfTheWilds.Boss', extra={'on_reset': [{'despawn': 'adds'}], 'on_death': [{'despawn': 'adds'}]})


def b_glaciax():
    abilities = [
        ab('Ground Slam', 66096, 6000, 14000, 'target',
           'derived (Spell4 66096 "Gronyx - Ground Slam - Telegraph 1": 2 s cast, a 50 degree cone of 8 m in front) / reference ([AW]: a frontal telegraph) / guess (cadence)',
           'A frontal slam', jitter=1500),
        ab('Heavy Rain', 66167, 11000, 22000, 'random_player',
           'derived (Spell4 66167 "Gronyx - 2x Scale - Heavy Rain - Melee Progressive": 1 s cast, two circles r8 that grow) / reference ([AW]: he leaps onto a player\'s place, the telegraph grows twice, two knockbacks) / guess (cadence)',
           'A leap onto a player: two growing rings', hazard=hz(2600), jitter=2000),
        ab('Maelstrom', 66133, 16000, 32000, 'self',
           'derived (Spell4 66133 "Gronyx - Maelstrom - Tier 3 - Base n [M]": 4.3 s cast, circles r6 and r4) / reference ([AW]: a huge AoE centred on the tank\'s last place; interrupt it at all costs). Built centred on him (the telegraph is placed where the caster stands)',
           'The cast to interrupt (interrupt armor 1)', jitter=2000),
    ]
    return boss('glaciax', 'Glaciax (neutral shrine boss, the south)', ids(25968), 'glaciax-32', 'glaciax-32-veteran', objective=None,
                abilities=abilities, rotation=[], armor=1, first=6000, every=16000, aa_override=[65769, 65770], event_signal=False, role='boss',
                notes="The crystal guardian at Glaciax's Rise ([AW], [TTH]): Ground Slam, Heavy Rain, Maelstrom (interrupt it). Killing him opens the shrine of Magic (the caster line).",
                mech_basis='Three abilities in rotation, one of which must be interrupted ([AW]).',
                module='WarOfTheWilds.Boss')


# -- the Moodies' base ------------------------------------------------------------------------------------------------------------------------

def b_chieftain():
    abilities = [ab('Dark Energy', 31711, 3000, 8000, 'random_player',
                    'derived (Spell4 31711 "Dark Energy - NWADV - Moodie Shaman [O]": 3 s cast, range 100, magic damage whose coefficient steps down with the Skeech army\'s level: 1 at level 0, 0.95 at 1-2, 0.8 at 3-4, 0.65 at 5-6, 0.5 at 7-8, 0.35 at 9-10: the effects\' prerequisites 29760-29766) / reference ([AW], [TTH]: the Moodie shaman on the Giant Totem one-shots you; each totem you hold lowers its damage) / guess (cadence)',
                    'The shaman atop the totem blasts a player from afar; the map script scales his damage with the army level', jitter=1000)]
    return boss('chieftain', 'Samu-Samu Chieftain (the Moodie shaman on the Giant Totem)', ids(25958), 'samu-samu-chieftain-32', 'samu-samu-chieftain-32-veteran', objective=None,
                abilities=abilities, rotation=[], armor=0, first=4000, every=8000, aa_override=False, event_signal=False, role='boss', stationary=True,
                notes='The shaman who stands on the Giant Moodie Totem ([AW], [TTH]): Dark Energy, weaker with every totem the group holds.',
                mech_basis='A stationary caster: players cannot rush the Totem until the army has grown ([AW]).')


def b_giant_totem():
    """The Giant Moodie Totem: no abilities; its health is the 'Moodie Totem Health' bar."""
    n, v, lab = health('giant-moodie-totem-32', 'giant-moodie-totem-32-veteran')
    t = tuning(n, v)
    t[N].pop('damage_scale', None)
    enc = {'tuning': t, 'leash_range': 90.0, 'auto_attack': False, 'stationary': True, 'abilities': [], 'phases': [ph(1, 100, 'derived', 'one phase: the totem has no abilities')]}
    return encounter_block('giant_totem', 'Giant Moodie Totem', 408, ids(25952), 'The totem of the Moodies; destroying it wins the adventure (objective 408, a 100-point bar; the health is the "Moodie Totem Health" bar 1659) ([AW], [TTH]).',
                           [], enc['phases'], {k: v for k, v in enc.items() if k not in ('abilities', 'phases')}, LBL,
                           'Health: ' + jh_basis('giant-moodie-totem-32', 'giant-moodie-totem-32-veteran') + ' (the veteran page pools two rows: 270,492 and 825,002; the high end is the Totem\'s)')


def b_skeech_totem():
    n, v, lab = health('giant-skeech-totem-32', 'giant-skeech-totem-32-veteran')
    t = tuning(n, v)
    t[N].pop('damage_scale', None)
    enc = {'tuning': t, 'leash_range': 90.0, 'auto_attack': False, 'stationary': True}
    return encounter_block('giant_skeech_totem', 'Giant Skeech Totem', 1658, ids(25956), 'The Skeech totem the Moodies are trying to destroy ("Skeech Totem Health", objective 1658); losing it loses the adventure ([AW]).',
                           [], [ph(1, 100, 'derived', 'one phase: the totem has no abilities')], enc, LBL,
                           'Health: ' + jh_basis('giant-skeech-totem-32', 'giant-skeech-totem-32-veteran'))


# -- the champions ----------------------------------------------------------------------------------------------------------------------------

# class key -> (Dominion-named creature, Exile-named creature, Dominion slug, Exile slug, role text)
CHAMPIONS = [
    ('warrior', 25710, 25733, 'panzera-32', 'flint-32', 'Tank Warrior: Whirlwind (static, avoid or interrupt), Leap onto a group member, Grapple (the Plasma Whip pulls someone back) ([AW])'),
    ('medic', 25704, 25720, 'healos-32', 'doctor-mendwell-32', 'Healer Medic: heals the champions, Paddle Shock, Damage Probe ([AW]: at least two of the five can heal)'),
    ('esper_cc', 25706, 25722, 'empirius-32', 'syke-32', 'CC Esper: Telekinetic Strike (hard hit with a snare), a targeted Telekinetic Storm, Delusional turns you into a Jabbit for 4 s ([AW])'),
    ('esper_pet', 25708, 25731, 'sarabella-32', 'masterson-32', 'DPS Esper: Shadow Decoy, Blade Dance (moving AoE round her), Spectral Frenzy (frontal) ([AW])'),
    ('engineer_bot', 25707, 25729, 'lectro-32', 'mekka-32', 'Bot Engineer: Shock Pulse (a linear telegraph that hurts), bots ([AW])'),
    ('engineer_pyro', 25709, 25732, 'ignacio-32', 'ardent-32', 'Pyro Engineer: Incendiary Grenade (fast: avoid), Pulse Blast (frontal), Cannon Blast (frontal flamethrower) ([AW])'),
    ('slinger_dps', 25705, 25721, 'sagittaurus-32', 'greenshoots-32', 'DPS Spellslinger: Gate (teleports forward and stuns), Frozen Bolt (slows), Burn, Mobile Fire, Wild Barrage ([AW])'),
    ('slinger_heal', 25703, 25719, 'zappo-32', 'adora-32', 'Healer Spellslinger: Dual Fire and heals ([AW] lists the pair without abilities)'),
    ('stalker_zerk', 25711, 25734, 'krule-32', 'raizar-32', 'Berserker Stalker: Pounce, Whiplash, Vortex Sweep, Frenzy (the page lists them; not in the guide)'),
    ('stalker_ganker', 25714, 25735, 'umbra-32', 'shadovin-32', 'Ganker Stalker: decoys and stuns ([AW]: should be focused when no healer is around)'),
]
# the two Stalker pairs and the Esper pairs have a decoy / clone creature of their own (veteran rows)
DECOYS = {25714: 52607, 25735: 52608, 25708: 52615, 25731: 52616}
REQUEST_ASSISTANCE = 32069   # "Request Assistance - AI Version - NWADV - Teamfight": 5 s cast, cooldown 45 s (derived)
HEALERS = ('medic', 'esper_cc', 'slinger_heal')

CHAMPION_DROP = {
    'warrior': dict(drop=(), prefer={'Whirlwind': 45276, 'Plasma Whip': 31401}),
    'medic': dict(drop=(), prefer={}),
    'esper_cc': dict(drop=('Telekinetic Storm',), prefer={}),
    'esper_pet': dict(drop=('Haunt',), prefer={}),
    'engineer_bot': dict(drop=(), prefer={}),
    'engineer_pyro': dict(drop=('Trail of Cinders', 'Incendiary Grenade'), prefer={}),
    'slinger_dps': dict(drop=('Ignite', 'Combustion'), prefer={'Assassinate': 43788}),
    'slinger_heal': dict(drop=(), prefer={}),
    'stalker_zerk': dict(drop=('Wounded',), prefer={}),
    'stalker_ganker': dict(drop=(), prefer={}),
}
EXTRA = {
    'esper_cc': lambda cid: [ab('Telekinetic Storm', 45156, 14000, 26000, 'random_player',
                               'derived (Spell4 45156-45160 "CC Esper - Telekinetic Storm - Proxy 1-5": 7 s channel, circle r8 on a player) / reference ([AW]: a targeted area attack, avoid it) / guess (cadence)',
                               'A targeted area attack on a player', hazard=hz(7400), jitter=2000)],
    'esper_pet': lambda cid: [ab('Summon Clone', 43870, 9000, 30000, 'self',
                                'derived (Spell4 43870 "DPS Esper - Summon Clone": 2 s cast, cooldown 30 s; the clone is Creature2 44269 (Dominion) / 44280 (Exile) "Phantasmal Clone", its Blade Dance 43869) / reference ([AW]: she summons a Shadow Decoy that does not last long) / guess (cadence) / guess (never more than two stand at once and a call beyond that does not come: chosen for this server, as for the Siege of Tempest Refuge\'s Engineer bosses)',
                                'A shadow decoy that fights for her for a short while', jitter=2000,
                                actions=[{'spawn': 44269 if cid == 25708 else 44280, 'count': 1, 'radius': 4.0, 'tag': 'clones', 'attack': True, 'level': nv(25, 50), 'experience': nv(None, False), 'faction': 170 if cid == 25708 else 171}], at_most=2),
                         ab('Haunt', 45209, 12000, 24000, 'random_player',
                                'derived (Spell4 45209 "DPS Esper - Haunt - Field Proxy": 7 s channel, circle r8 on a player) / guess (cadence, that she uses it)', 'A haunting field on a player', hazard=hz(7400), jitter=2000)],
    'engineer_bot': lambda cid: [ab('Summon Mech Pet', 31573, 8000, 40000, 'self',
                                    'derived (Spell4 31573 "Engineer - Summon Mech Pet - Northern Wilds ADV": 1 s cast; the mech is Creature2 25887 (Dominion) / 25890 (Exile) "Maim Bot R4", archived page maimbot-r4-32) / reference ([AW]: he summons bots, their mechanics can be disregarded) / guess (cadence) / guess (never more than two stand at once and a call beyond that does not come: chosen for this server, as for the Siege of Tempest Refuge\'s Engineer bosses)',
                                    'A Maim Bot R4 comes to help (at most two at a time)', jitter=2000,
                                    actions=[{'spawn': 25887 if cid == 25707 else 25890, 'count': 1, 'radius': 5.0, 'tag': 'bots', 'attack': True, 'level': nv(25, 50), 'experience': nv(None, False), 'faction': 170 if cid == 25707 else 171}], at_most=2)],
    'engineer_pyro': lambda cid: [ab('Incendiary Grenade', 31405, 6000, 14000, 'random_player',
                                    'derived (Spell4 31405 "Pyromaniac - Incendiary Grenade Base": 1 s cast, circle r5 on a player, a field that burns) / reference ([AW]: a targeted area grenade with a fast cast: avoid it, do not try to interrupt) / guess (cadence; the field lasts 5 s here, the spell says 60)',
                                    'A grenade on a player', hazard=hz(5000), jitter=1500)],
    'slinger_dps': lambda cid: [ab('Gate', 31519, 9000, 20000, 'random_player',
                                  'derived (Spell4 31519 "DPS Spellslinger - Gate - Northern Wilds ADV") / reference ([AW]: Gate teleports him forward and stuns whoever is in front) / guess (cadence)', 'A teleport to a player that stuns', jitter=2000)],
    'stalker_ganker': lambda cid: ([ab('Decoy', None, 10000, 30000, 'self', 'derived (Creature2 %d "%s": the veteran decoy, Quick Slash only) / reference ([AW]: she tends to decoy and stun a lot) / guess (cadence; two decoys)' % (DECOYS[cid], cname(DECOYS[cid])),
                                      'Two decoys that hit for little', difficulty='veteran',
                                      actions=[{'spawn': DECOYS[cid], 'count': 2, 'radius': 5.0, 'tag': 'decoys', 'attack': True, 'level': 50, 'experience': False, 'faction': 170 if cid == 25714 else 171}], jitter=2000)]),
}


def _aa_split(slug):
    """(auto-attack Spell4 ids, their names) of an archived ability list: the spells whose own description says AA (derived)."""
    from crimelords_jh import ABIL
    aa, names = [], set()
    for name, sid in ABIL.get(slug, []):
        d = spell_meta(sid)['desc']
        if sid and ('[AA]' in d or ' - AA - ' in d):
            aa.append(sid)
            names.add(name)
    return aa, names


# an Exile-named champion whose veteran page was not archived uses its Dominion counterpart's (the kits and the rows' stats are shared: same class)
VET_COUNTERPART = {'adora-32': 'zappo-32-veteran', 'raizar-32': 'krule-32-veteran'}


def champion(key, side, cid, slug, vet_slug, text):
    """One champion: the archived ability list (hand-picked per class), Request Assistance (the AI version: a 5 s cast, interrupt it) and, where it exists, the decoy."""
    spec = CHAMPION_DROP[key]
    extra = EXTRA.get(key, lambda c: [])(cid)
    abilities = list(extra)
    assist = ab('Request Assistance', REQUEST_ASSISTANCE, 20000, 45000, 'self',
                'derived (Spell4 32069 "Request Assistance - AI Version - NWADV - Teamfight": 5 s cast, cooldown 45 s, summons the AI Portable Teleporter Pad Creature2 26485) / reference ([AW]: when the champions are not together one of them requests assistance: interrupt it, it puts a teleporter down and the others come to him) / guess (that a champion uses it only away from the others: built as every 45 s)',
                'Interrupt it: the pad it sets down brings the other champions to him (the map script teleports them when the cast completes)', jitter=3000)
    abilities.append(assist)
    aa, aa_names = _aa_split(slug)
    vet_page = vet_slug if vet_slug in JH else VET_COUNTERPART.get(slug)
    hp_n, hp_v = JH[slug][1], JH[vet_page][1]
    hp_note = ('reference (archived Jabbithole %s %s; veteran %s %s%s)' % (slug, hp_n, vet_page, hp_v, '' if vet_page == vet_slug else ', the counterpart\'s page: this champion\'s own veteran page was not archived'))
    e = boss('champion-%s-%s' % (side, key), '%s (%s champion)' % (cname(cid), key.replace('_', ' ')), ids(cid), slug, vet_slug if vet_slug in JH else None, objective=None,
             abilities=abilities, rotation=None, armor=2, first=5000, every=14000, drop=tuple(spec['drop']) + tuple(aa_names) + ('Unarmed Attack',), prefer=spec['prefer'], event_signal=False,
             role='champion', hp=(hp_n, hp_v, hp_note), leash=60.0, notes=text, aa_override=aa or True,
             mech_basis=('One of the ten champions of the Moodies\' team ([AW]: five of them in a run, Flint or Panzera always, at least two healers). Every champion can be interrupted but has interrupt armor '
                         '([AW]: "they have IA so coordination is key"): built as 2 (guess). Casts, telegraphs and cooldowns are the spells\' own; the cadences are ours. Health: ' + hp_note + '.'),
             module='WarOfTheWilds.Champion',
             extra={'on_reset': [{'despawn': t} for t in ('bots', 'clones', 'decoys')], 'on_death': [{'despawn': t} for t in ('bots', 'clones', 'decoys')]})
    return e


def champions():
    out = []
    for key, c_dom, c_exi, s_dom, s_exi, text in CHAMPIONS:
        out.append(champion(key, 'dominion', c_dom, s_dom, s_dom + '-veteran', text))
        out.append(champion(key, 'exile', c_exi, s_exi, s_exi + '-veteran', text))
    return out


def all_bosses():
    return [b_hoarfrost(), b_corrupter(), b_glaciax(), b_chieftain(), b_giant_totem(), b_skeech_totem()] + champions()
