"""The bosses of the Siege of Tempest Refuge (Level 2): abilities, phases and tuning.

Every division of the siege ends with a boss, and the bosses of the two sides share their kits ([ML], reference: "Bosses share kits across
factions"). Source of each kit: the Abilities tab of its archived Jabbithole page (Spell4 ids; reference), the spells' own casts, telegraphs and
cooldowns (derived), the mechanics the guides name (docs/dungeons/siege-of-tempest-refuge.md, [ML]); cadences and thresholds are ours (guess).
Health: the archived pages (reference), the Dominion page for the Exile counterpart that has no page of its own (the two rows carry the same
figure where both pages exist: the Warbots 422,570, the Berserkers 422,570, the Tanks 271,050).

The guides' figures (264k for Vizrek and Berog, 153k for Aria and Peale, ...) are earlier than the pages' Drop 5 figures; the pages are used and
the difference is written in the basis.
"""
from siege_common import *  # noqa: F401,F403
from siege_common import ab, ph, nv, N, V, ids, JH, JHP, ML, GS  # noqa: E402,F401
from crimelords_common import health, tuning, hazard, signal_map, encounter_block, jh_basis  # noqa: E402
from crimelords_bosses import boss as _boss, hz  # noqa: E402,F401
from crimelords_kits import kit_abilities, kit  # noqa: E402,F401
from siege_kits import ATTACK_FACTION  # noqa: E402

# (key, name, exile boss, dominion boss, exile page, dominion page, exile objective, dominion objective, notes)
PAIRS = [
    ('warbot', 'Warbot', 21544, 22244, 'exile-warbot-23', 'advanced-warbot-23', 163, 155),
    ('esper', 'Esper', 21545, 22166, 'esper-alderblade-23', 'esper-moko-23', 164, 156),
    ('elementalist', 'Elementalist', 21546, 22167, 'elementalist-blazewood-23', 'elementalist-vermilius-23', 165, 157),
    ('tank', 'Tank', 21547, 22199, 'fcon-defense-tank-23', 'legion-assault-tank-23', 166, 158),
    ('berserker', 'Berserker', 21549, 22168, 'sergeant-berog-23', 'corporal-vizrek-23', 167, 176),
    ('stalker', 'Stalker', 21550, 22169, 'agent-blackwatch-23', 'agent-razios-23', 178, 159),
    ('engineer', 'Engineer', 21551, 22170, 'dynamite-dax-23', 'chief-engineer-vortec-23', 168, 160),
    ('spellslinger', 'Spellslinger', 21552, 22171, 'sharpshooter-sparks-23', 'marksman-decimus-23', 169, 177),
    ('sonic', 'Sonic', 21557, 22176, 'evoker-peale-23', 'siren-aria-23', 171, 162),
]
# the A-team: four lieutenants fought together (Group Superior); Exile Commandos / Dominion Jaeger Guard
ATEAM = [
    ('medic', 'Medic', 21553, 22172, 'medic-springwell-23', 'physician-astius-23'),
    ('brute', 'Brute', 21554, 22173, 'trooper-bashok-23', 'bruiser-shuni-23'),
    ('frost', 'Frost', 21555, 22174, 'elementalist-frostleaf-23', 'bloodshaman-vakaza-23'),
    ('reaper', 'Reaper', 21556, 22175, 'reaper-ludov-23', 'saboteur-arminex-23'),
]
ATEAM_OBJECTIVE = {'exile': 170, 'dominion': 161}
IN_MEMORIAM = 52873  # "Enraged In Memoriam - ATeam": AssaultRating x1.25 (derived)

LBLS = {'esper': 'Esper Boss', 'elementalist': 'Elementalist Boss'}


def boss(*a, **kw):
    kw.setdefault('leash', 90.0)
    return _boss(*a, **kw)


def _hp(slug_n, slug_v, partner_n, partner_v):
    """(normal, veteran, label). A page that pools two rows (a low and a high health: the Exile bosses' pages hold both their levels) is not used; the
    counterpart's pages are, where they have one figure each (the two rows carry the same figure where both pages are single: the Warbots 422,570, the Berserkers 422,570)."""
    def single(s):
        h = JH.get(s) if s else None
        return h[1] if h and h[1] and h[0] == h[1] else None

    def high(s):
        h = JH.get(s) if s else None
        return h[1] if h and h[1] else None

    own_n = single(slug_n)
    pn = single(partner_n)
    # a veteran page that pools the normal and the veteran row: its high end is the veteran row's
    own_v = single(slug_v) or high(slug_v)
    pv = single(partner_v) or high(partner_v)
    n = own_n or pn
    v = own_v or pv
    note = []
    if not own_n:
        note.append('normal from the counterpart %s' % partner_n)
    if not own_v:
        note.append('veteran from the counterpart %s' % partner_v if pv else 'no single veteran figure')
    lab = 'reference (archived Jabbithole %s%s)' % (slug_n if own_n else partner_n, '; ' + '; '.join(note) if note else '')
    if n is None:
        n = JH[slug_n][1]
        lab += ' (the high end of a page that pools two rows)'
    if v is None:
        v = int(n * 1.9)
        lab += ' / guess (veteran: 1.9 times normal, the ratio of the bosses whose both pages exist)'
    return n, v, lab


def _basis_pages(slug_n, slug_v, partner_n, partner_v):
    cites = []
    for s in (slug_n, slug_v, partner_n, partner_v):
        if s and s in JH and JH[s][1] and s not in cites:
            cites.append(s)
    return '; '.join(jh_basis(c) for c in cites[:2])


def _make(key, name, cid, slug_n, partner_n, partner_v, objective, side, *, abilities=None, rotation=None, phases=None, extra=None, mech='', armor=1,
          drop=(), aa=None, targets=None, first=6000, every=16000, notes='', everies=None, while_casting=(), prefer=None):
    slug_v = slug_n + '-veteran' if (slug_n + '-veteran') in JH else None
    n, v, lab = _hp(slug_n, slug_v, partner_n, partner_v)
    ex = dict(extra or {})
    e = boss('sg-%s-%s' % (side, key), '%s (%s)' % (cname(cid), name), ids(cid), slug_n if slug_n in JH else partner_n, slug_v, objective=objective, abilities=abilities,
             rotation=rotation, phases=phases, extra=ex, armor=armor, drop=drop, aa_override=aa, targets=targets, first=first, every=every, notes=notes,
             mech_basis=mech + ' The guides\' figures differ from the pages\' (Drop 5: ' + ML + ': 264,000 for the Berserkers, 153,000 for the Sonic bosses, 250,000 / 212,000 / 243,000 / 243,000 for the others).',
             hp=(n, v, lab), everies=everies, while_casting=while_casting, prefer=prefer, boss_key='sg-%s-%s' % (side, key))
    # the shared page may be the counterpart's: the citation is the page that holds the figure
    return e


def _clean(name):
    return name


def _adds(cid, count, tag, level_n=30, level_v=50, side='exile'):
    return {'spawn': cid, 'count': count, 'radius': 6.0, 'tag': tag, 'attack': True, 'level': nv(level_n, level_v), 'faction': ATTACK_FACTION[side]}


def bosses_for(side):
    """The bosses a side's attackers bring. `side` is the attacking side: 'dominion' (the Exile defend, events 57-66) or 'exile' (events 67-76)."""
    out = []
    ex = side == 'exile'
    for key, name, c_ex, c_do, pg_ex, pg_do, o_ex, o_do in PAIRS:
        cid = c_ex if ex else c_do
        objective = o_ex if ex else o_do
        slug = pg_ex if ex else pg_do
        partner = pg_do if ex else pg_ex
        pv = partner + '-veteran' if (partner + '-veteran') in JH else None
        out.append(BUILDERS[key](cid, slug, partner, pv, objective, side))
    return out


# -- one builder per boss kit -----------------------------------------------------------------------------------------------------------

THROWN = {
    38589: 'thrown by its missile 38589, which shows the circle for 1.5 s (derived: its Proxy row casts 38625)',
    38726: 'thrown by 38726, which shows the circle for the 1.5 s before the first hit (derived: its Proxy row casts 38727)',
    38572: 'thrown by 38572, which shows the circle (derived: its Proxy row casts 38573)',
}


def b_warbot(cid, slug, partner, pv, objective, side):
    # Thrown by the spell that shows the circle; its Proxy row casts the one that hurts.
    ex, by = (38573, 38572) if side == 'dominion' else (38727, 38726)
    exterminate = ab('Exterminate', by, 5000, 20000, 'random_player',
                     '%s; derived (Spell4 %d "Warbot (%s) - Exterminate - Telegraph 2": 5.75 s cast, range 50, circle r3.5 on the target; the veteran rows 69203) / reference ([ML]: a tracking laser that an interrupt stops) / guess (cadence)' % (THROWN[by], ex, side.capitalize()),
                     'A laser tracks a player for six seconds and then burns: interrupt the Warbot (interrupt armor 2) or keep moving', hazard=hz(6000), jitter=2000)
    swarm = ab('Missile Swarm', 38589, 11000, 24000, 'random_player',
               THROWN[38589] + '; derived (Spell4 38625 / 69210 "Warbot - Missile Swarm - AE Proxy": range 100, circle r4) / reference (the archived page lists it) / guess (cadence)',
               'Missiles on a player', hazard=hz(3700), jitter=2000)
    bombs = ab('Bomb Threat', 52989, 14000, 22000, 'target',
               'derived (Spell4 52989 "Bomb Threat - Warbot Boss - Galeras Adventure Veteran": 1 s cast, 10 s cooldown, lays three mines through 52991-52993 whose 5 s channel ends in 52995: a 2 m circle and a Land Mine, Creature2 21736) / guess (cadence)',
               'Veteran only: three bombs are set on the ground and each leaves a Land Mine', difficulty='veteran', jitter=2000)
    return _make('warbot', 'Warbot Boss', cid, slug, partner, pv, objective, side, abilities=[exterminate, swarm, bombs], rotation=['Repulse Field', "Rock 'Em Sock 'Em"], drop=('Bomb Threat', 'Exterminate', 'Missile Swarm'),
                 armor=2, first=7000, every=15000, prefer={"Rock 'Em Sock 'Em": 38749},
                 notes='The Warbot that always comes through the middle lane ([ML], [GS]): Exterminate (a tracking laser that can be interrupted), Repulse Field, Missile Swarm, Rock \'Em Sock \'Em and a melee swipe; veteran: Bomb Threat mines.',
                 mech='Repulse Field a push (Spell4 38738: 1.2 s cast, 2.5 s channel, circle r15); Rock \'Em Sock \'Em a 3.3 s cast cone of 180 degrees and a circle ahead of it (38749, 38757); Smash and Swipe are its melee (65779, 65780).',
                 aa=[53364, 53336, 65779, 65780])


def b_esper(cid, slug, partner, pv, objective, side):
    clone = 22289 if side == 'dominion' else 22288
    face = ab('Face in the Crowd', 29317, 9000, 28000, 'self',
              'derived (Spell4 29317 "Face in the Crowd (Base)": 1 s cast; 29322 / 29324 summon Creature2 22289 (Dominion) / 22288 (Exile), the projections; 44447 a position switch) / reference ([ML]: clones) / guess (that the next one replaces the last, the cadence; the position switch is not built)',
              'The Esper hides behind a projection of herself: one at a time, the next cast\'s in place of the last; kill the real one',
              actions=[{'despawn': 'clones'}, _adds(clone, 1, 'clones', side=side)], jitter=2000)
    quake = ab('Shadow Quake', 44486, 14000, 26000, 'random_player',
               'derived (Spell4 44486 "Shadow Quake (Base)": 1.1 s cast -> 44488 finds a player -> 44489 telegraph circle r5 -> 44490 damage and Disorient 8 s) / guess (cadence; the find-player step is the random player)',
               'A circle on a player that disorients everyone in it for 8 s', hazard=hz(2500), jitter=2000)
    return _make('esper', 'Esper Boss', cid, slug, partner, pv, objective, side, abilities=[face, quake], rotation=['Unstable Vision'], armor=1, first=6000, every=16000,
                 notes='Moko / Alderblade: projections of herself (Face in the Crowd), Shadow Darts, Shadow Quake ([ML]: clones, darts, quake).',
                 mech='Shadow Darts is the cone auto-attack (53366, 53338); Unstable Vision a veteran 1 s cast circle with Blind 3 s (52776).',
                 extra={'on_reset': [{'despawn': 'clones'}], 'on_death': [{'despawn': 'clones'}]})


def b_elementalist(cid, slug, partner, pv, objective, side):
    shield = ab('Flame Shield', 29288, 16000, 30000, 'self',
                'derived (Spell4 29288 "Flame Shield - Elementalist Boss": 1 s cast, 8 s channel, 11 s cooldown, circle r5, MoveSpeed 0.7; the damage proxy 29294) / reference ([ML]: fire aura while chasing) / guess (cadence)',
                'A ring of fire around him for 8 s: melee step out', jitter=2000)
    ball = ab('Living Fireball', 29286, 7000, 18000, 'random_player',
              'derived (Spell4 29286 "Living Fireball": 2 s cast, circle r7 on the target, proxy 29287; the veteran row 52891 adds a circle of 60 m) / reference ([ML]: fire bomb on a player) / guess (cadence)',
              'A fire bomb on a player', hazard=hz(2600), jitter=2000)
    vball = ab('Living Fireball (veteran)', 52891, 7000, 18000, 'random_player',
               'derived (Spell4 52891 "Living Fireball - VETERAN": 2 s cast, circle r60 and circle r7) / guess (cadence)', 'Veteran: the fireball reaches the whole arena (a 60 m circle) with the 7 m centre', difficulty='veteran', hazard=hz(2600), jitter=2000)
    return _make('elementalist', 'Elementalist Boss', cid, slug, partner, pv, objective, side, abilities=[shield, ball, vball], rotation=[], armor=0, first=6000, every=16000,
                 notes='Vermilius / Blazewood: a fire bomb on a player and a fire aura ([ML]); 250,000 health, no shield, interrupt armor 2 in the guide (the Spell4 casts give no armor: built as 0).',
                 mech='Arcane Bolt is the auto-attack (53368, 53340); Strike 65783 / 65784 his melee.')


def b_tank(cid, slug, partner, pv, objective, side):
    probes = ab('Assault Probes', 52810, 14000, 26000, 'self',
                'derived (Spell4 52809 "Assault Probe Search" cd 12 s -> 52810 "Assault Probe Release"; the probes are Creature2 51717 (Exile) / 51718 (Dominion), their Assault Probe Detonation 52811: 2 s cast, circle r4, Blind 4 s) / guess (two probes per release)',
                'Veteran only: probes chase the group and detonate (blinding)', difficulty='veteran', actions=[_adds(51718 if side == 'dominion' else 51717, 2, 'probes', level_n=50, side=side)], jitter=2000)
    return _make('tank', 'Tank Boss', cid, slug, partner, pv, objective, side, abilities=[probes], armor=0, first=6000, every=15000, drop=('Energy Bolt',), aa=[35171],
                 notes='The tank that crushes the middle lane ([ML]): Missile Swarm, Pulse Burst, Shock Field; veteran: Assault Probes.',
                 mech='Missile Swarm is six missiles on players (Spell4 69167 -> 35670-35675; 2.7 s cast); Pulse Burst a 2.5 s cast circle of 20 m that knocks down; Shock Field two 30 m lanes with a damage over time (derived: 63435, 66074); Energy Bolt 35171 the cannon.',
                 extra={'on_reset': [{'despawn': 'probes'}], 'on_death': [{'despawn': 'probes'}]})


def b_berserker(cid, slug, partner, pv, objective, side):
    return _make('berserker', 'Berserker Boss', cid, slug, partner, pv, objective, side, armor=1, first=6000, every=16000, drop=('Skull Splitter',),
                 notes='Vizrek / Berog: Ground Fissure (a large cross), Skull Splitter (a leap to a small telegraph) ([ML]); veteran: The Big One.',
                 mech='Ground Fissure 44513 is a 2 s cast of squares forming a cross; Skull Splitter 66016 a 2.5 s cast circle at a player (the leap), 66019 the veteran row; The Big One 52830 (veteran) an 8 s cast and a 30 m pull with a slow (derived).',
                 targets={'Skull Splitter': 'random_player', 'The Big One': 'self'}, aa=[53371, 53343, 53370, 53342])


def b_stalker(cid, slug, partner, pv, objective, side):
    blink = ab('Shadow Blink', 44531, 7000, 18000, 'random_player',
               'derived (Spell4 44531 "Shadow Blink (Base)": 2 s cast -> 44532 teleport to the target, physical damage, Snare 8 s; 44534 Taunt 8 s) / reference ([ML]: Shadow Blink) / guess (cadence)',
               'He blinks to a player, hits and snares them (and taunts)', jitter=2000)
    mine = ab('Shadow Mine', 44541, 12000, 26000, 'random_player',
              'derived (Spell4 44541 "Shadow Mine": 4 s cast, Tether 8 s; the mine is Creature2 45589, its Shadow Blast 44544 a 6 s cast circle r8) / reference ([ML]: Shadow Mines (tether)) / guess (cadence)',
              'A Shadow Mine tethers to a player and blasts a few seconds later', actions=[{'spawn': 45589, 'count': 1, 'radius': 6.0, 'tag': 'mines', 'attack': False, 'level': nv(30, 50), 'faction': ATTACK_FACTION[side]}], jitter=2000)
    cage = ab('Shadow Cage', 52915, 17000, 30000, 'random_player',
              'derived (Creature2 51744 Shadow Cage / 51748 Shadow Trap "Galeras Adventure Veteran", Spell4 52915 "Envelop": 0.75 s cast, circle r2, Stun 8 s; 52914 Remove Shadow Trap) / guess (that traps are laid on players; cadence)',
              'Veteran only: shadow traps on the ground that stun whoever steps on them', difficulty='veteran',
              actions=[{'spawn': 51748, 'count': 2, 'radius': 8.0, 'tag': 'traps', 'attack': False, 'level': 50, 'faction': ATTACK_FACTION[side]}], jitter=2000)
    return _make('stalker', 'Stalker Boss', cid, slug, partner, pv, objective, side, abilities=[blink, mine, cage], rotation=[], armor=1, first=6000, every=16000,
                 notes='Razios / Blackwatch: Shadow Blink, Shadow Mines (tether) ([ML]); veteran: shadow traps.',
                 mech='Slice and Dice are the auto-attacks (53372, 53373 normal; 53344, 53345 veteran).', aa=[53372, 53373, 53344, 53345],
                 extra={'on_reset': [{'despawn': 'mines'}, {'despawn': 'traps'}], 'on_death': [{'despawn': 'mines'}, {'despawn': 'traps'}]})


def b_engineer(cid, slug, partner, pv, objective, side):
    turret = 30718 if side == 'exile' else 30711
    bots = (22402, 22403)
    build = ab('Construct Turret', 34369, 8000, 25000, 'self',
               'derived (Spell4 34369 "Construct Turret - Minion - Engineer": cooldown 25 s, summons Creature2 30711 (Dominion) / 30718 (Exile) Engineer\'s Turret) / guess (that the Engineer boss builds them; the cadence) / guess (never more than two of a kind stand at once and a call beyond that does not come: chosen for this server. The spell\'s own time for the turret, 5 s, is not used: the bots\' rows say 5 s too, and their archived page gives Sparks 411,291 health on veteran, more than a group takes down in 5 s)',
               'He builds an Engineer\'s Turret', actions=[{'spawn': turret, 'count': 1, 'radius': 8.0, 'tag': 'turrets', 'attack': True, 'level': nv(30, 50), 'faction': ATTACK_FACTION[side]}], jitter=1500, at_most=2)
    over = ab('Overcharge', 66295, 14000, 24000, 'self',
              'derived (Spell4 52778 / 66295 "Overcharge (Base) - Engineer Boss": 1.5 s cast (2 s), 24 s cooldown; 52779 / 52793 "Overcharged (Exile / Dominion Turret)": AssaultRating 8) / guess (the overcharge is not applied to the turrets: #296)',
              'He overcharges his turrets (the damage boost is not built: only the cast)', jitter=1500)
    uplink = ab('Uplink Sparks', 29421, 17000, 30000, 'self',
                'derived (Spell4 29421 "Uplink Lynix - Summon Bot Spell": 3 s cast, summons Creature2 22402 Sparks, a DPS bot) / guess (that the Engineer boss uses it; the cadence) / guess (never more than two of a kind stand at once and a call beyond that does not come: chosen for this server. The spell\'s own time for the bot, 5 s, is not used: the archived page gives Sparks 411,291 health on veteran, more than a group takes down in 5 s)',
                'A bot is summoned', actions=[{'spawn': bots[0], 'count': 1, 'radius': 6.0, 'tag': 'bots', 'attack': True, 'level': nv(30, 50), 'faction': ATTACK_FACTION[side]}], jitter=2000, at_most=2)
    uplink2 = ab('Uplink Hack', 29430, 26000, 30000, 'self',
                 'derived (Spell4 29430 "Uplink Uniks - Summon Bot Spell": 3 s cast, summons Creature2 22403 Hack, a tank bot) / guess (as above) / guess (never more than two of a kind stand at once and a call beyond that does not come: chosen for this server. The spell\'s own time for the bot, 5 s, is not used: the archived page gives Sparks 411,291 health on veteran, more than a group takes down in 5 s)',
                 'A second bot is summoned', actions=[{'spawn': bots[1], 'count': 1, 'radius': 6.0, 'tag': 'bots', 'attack': True, 'level': nv(30, 50), 'faction': ATTACK_FACTION[side]}], jitter=2000, at_most=2)
    return _make('engineer', 'Engineer Boss', cid, slug, partner, pv, objective, side, abilities=[build, over, uplink, uplink2], rotation=[], armor=1, first=6000, every=16000,
                 notes='Vortec / Dax: the guide documents nothing ([ML]: "not documented"); the Engineer Boss rows give wrench strikes, turrets, Overcharge and the Uplink bots.',
                 mech='Wrench Strike is the auto-attack (53374, 53375 normal; 53346, 53347 veteran).', aa=[53374, 53375, 53346, 53347],
                 extra={'on_reset': [{'despawn': 'turrets'}, {'despawn': 'bots'}], 'on_death': [{'despawn': 'turrets'}, {'despawn': 'bots'}]})


def b_spellslinger(cid, slug, partner, pv, objective, side):
    return _make('spellslinger', 'Spellslinger Boss', cid, slug, partner, pv, objective, side, armor=1, first=6000, every=16000, drop=('Sky Blasted', 'Energy Pulse'),
                 notes='Decimus / Sparks: a field in front of him, a blink stun, circles ([ML]); Sky Blast, Ride the Lightning (a multi-phase run along a lane).',
                 mech='Sky Blast 44435 is two squares ahead of him (1 s cast); Ride the Lightning 44461 a multi-phase circle and a 22 m lane (derived). Energy Pulse and Sky Blasted are damage over time they put on (38441, 79262).',
                 aa=[53376, 53348, 53349, 53377], targets={'Sky Blast': 'target'})


def b_sonic(cid, slug, partner, pv, objective, side):
    tun = 51731 if side == 'dominion' else 51719
    tunnel = ab('Sound Tunnel', 52847, 10000, 24000, 'self',
                'derived (Spell4 52847 "Sound Tunnel (Base)": 10 s channel, a 4 m x 2 m square; 52850 "Proxy" damage tech 2 and a pull; the Sonic Tunnellers are Creature2 51719 (Exile) / 51731 (Dominion)) / guess (that the tunnellers come with it)',
                'Veteran only: Sonic Tunnellers dig and sound tunnels', difficulty='veteran',
                actions=[{'spawn': tun, 'count': 2, 'radius': 8.0, 'tag': 'tunnellers', 'attack': True, 'level': 50, 'faction': ATTACK_FACTION[side]}], jitter=2000)
    blast = ab('Sound Blast', 52851, 18000, 28000, 'random_player',
               'derived (Spell4 52851 "Sound Blast (Base)": 2 s cast, 10 s channel, circle r4 -> 52871 damage tech 4, a push and despawn) / guess (cadence)',
               'Veteran only: a Sound Blast on a player', difficulty='veteran', hazard=hz(12200), jitter=2000)
    return _make('sonic', 'Sonic Boss', cid, slug, partner, pv, objective, side, abilities=[tunnel, blast], armor=1, first=6000, every=16000,
                 notes='Aria / Peale: Sonic Scream (a frontal cone), Deadly Acoustics (rings around him) ([ML]); veteran: Sound Tunnel, Sound Blast, the Signal Repeater.',
                 mech='Sonic Scream is a 3 s channel cone of 15 m, 30 degrees that knocks down; Deadly Acoustics a 1.75 s cast and 8 s channel of concentric rings (circle r2, then rings 3-5, 6-8, 9-11, 12-14, circle r14: stand in a gap) (derived: Spell4 29428, 29548, 44081). Zap and Jolt are the auto-attacks (53358, 53359, 53385, 53386).',
                 aa=[53358, 53385, 53386, 53359], targets={'Sonic Scream': 'target', 'Deadly Acoustics': 'self'},
                 extra={'on_reset': [{'despawn': 'tunnellers'}], 'on_death': [{'despawn': 'tunnellers'}]})


BUILDERS = {'warbot': b_warbot, 'esper': b_esper, 'elementalist': b_elementalist, 'tank': b_tank, 'berserker': b_berserker, 'stalker': b_stalker, 'engineer': b_engineer,
            'spellslinger': b_spellslinger, 'sonic': b_sonic}


# -- the A-team (Jaeger Guard / FCON Commandos) ----------------------------------------------------------------------------------------------------

def ateam_for(side):
    ex = side == 'exile'
    out = []
    objective = ATEAM_OBJECTIVE[side]
    for key, name, c_ex, c_do, pg_ex, pg_do in ATEAM:
        cid = c_ex if ex else c_do
        slug = pg_ex if ex else pg_do
        partner = pg_do if ex else pg_ex
        pv = partner + '-veteran' if (partner + '-veteran') in JH else None
        slug_v = slug + '-veteran' if (slug + '-veteran') in JH else None
        n, v, lab = _hp(slug, slug_v, partner, pv)
        extra_abilities = []
        mech = 'The four A-team members are fought together ([ML]: a commando group mimicking player classes: a medic, a tank, a mage, a melee); when one falls the others rage (Enraged In Memoriam 52873: damage x1.25, derived).'
        if key == 'medic':
            extra_abilities.append(ab('Tossing out the Heals', 29377, 7000, 18000, 'self',
                                      'derived (Spell4 29377 "ATeam Boss 1 - Tossing out the Heals": summons Creature2 22314 Combat Med Kit; the kit\'s Medpack Heal 29423 heals and despawns) / guess (cadence)',
                                      'The medic throws out medpacks that heal their team: kill or avoid them',
                                      actions=[{'spawn': 22314, 'count': 1, 'radius': 8.0, 'tag': 'kits', 'attack': False, 'level': 30, 'faction': 219}], jitter=2000))
        e = boss('sg-%s-ateam-%s' % (side, key), '%s (%s)' % (cname(cid), name), ids(cid), slug, slug_v, objective=objective, abilities=extra_abilities or None, armor=0,
                 first=7000, every=16000, notes='A member of the %s (reference: archived Jabbithole %s).' % ('FCON Commandos' if ex else 'Jaeger Guard', slug),
                 mech_basis=mech, hp=(n, v, lab), role='miniboss', boss_key='sg-%s-ateam-%s' % (side, key), drop=(),
                 extra={'on_reset': [{'despawn': 'kits'}], 'on_death': [{'despawn': 'kits'}]} if key == 'medic' else None)
        # Ice Storm strikes 1 to 6 s after its cast began, and the client draws its circle for those 6 s: its unit goes 0.5 s later
        for a in e['script']['encounter']['abilities']:
            if a['spell4_id'] == 44449:
                a['hazard']['linger_ms'] = 6500
        out.append(e)
    return out


def projections(side):
    """The projection of the Esper boss (Face in the Crowd), with her health (a tenth of it and three at a time until 1.2.13: guesses)."""
    cid = 22289 if side == 'dominion' else 22288
    boss_hp = JH['esper-moko-23'][1]
    boss_hpv = JH['esper-moko-23-veteran'][1]
    hp = {N: {'health': boss_hp}, V: {'health': boss_hpv}}
    k = kit('sg-%d' % cid, 'Esper %s (Projection)' % ('Moko' if side == 'dominion' else 'Alderblade'), ids(cid), 'esper-moko-23', 'esper-moko-23-veteran',
            note='Creature2 %d (Group Prime row, "Projection"); the kit is the boss\'s Shadow Darts auto-attack; the health is hers (reference: both are Group Prime rows with the same creature formula, which gives the boss\'s archived page\'s number)' % cid,
            drop=('Shadow Quake', 'Unstable Vision'), hp=hp)
    return k
