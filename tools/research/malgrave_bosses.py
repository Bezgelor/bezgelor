"""The bosses of the Malgrave Trail (Level 2): abilities, phases and tuning.

Source of each boss's kit: the Abilities tab of its archived Jabbithole page (Spell4 ids; reference), the spells' own casts, telegraphs and
cooldowns (derived), the mechanics the research notes name (docs/dungeons/malgrave-trail.md, [WOA]); cadences and thresholds are ours
(guess). Health: the archived pages (reference). The adventure's creatures have one Creature2 row for both difficulties (the level differs:
45 and 50), so the veteran difference is the tuning (health), the level of what they throw or call, and the abilities, phases and values written
for veteran, not other rows.
"""
from malgrave_common import *  # noqa: F401,F403
from malgrave_common import ab, ph, nv, N, V, ids, JH, JHP  # noqa: E402,F401
from crimelords_common import health, tuning, hazard, signal_map, encounter_block, jh_basis  # noqa: E402
from crimelords_bosses import boss as _boss, hz  # noqa: E402,F401
from crimelords_kits import kit_abilities, lingers  # noqa: E402,F401

WOA_ = 'https://wildstaronline-archive.fandom.com/wiki/Malgrave_Trail'


def boss(*a, **kw):
    kw.setdefault('leash', 90.0)
    return _boss(*a, **kw)


def gurk_and_murk():
    """The Blacksun Bash Brothers at Uboshwa. Each brother's kit is the page's (Clobber, Smash, Sweeping Strike, Directed Rage) plus the spells named for the fight."""
    out = []
    for key, name, cid, other, slug, grund in (('gurk', 'Gurk (the Blacksun Bash Brothers)', 20828, 'murk', 'gurk-24', True), ('murk', 'Murk (the Blacksun Bash Brothers)', 20814, 'gurk', 'murk-24', False)):
        special = []
        if grund:
            special.append(ab('Grund Smash', 39558, 14000, 26000, 'target', 'derived (Spell4 39558 "Murk & Gurk - Malgrave Adventures": 3 s cast, a 3 m x 25 m lane, proxy 39559 the shockwave and knockdown 2 s) / guess (that Gurk casts it; cadence)',
                              'A lane down the boss\'s facing (a unit that casts at the target\'s place is not needed: the lane starts at the caster)', jitter=2000))
        else:
            special.append(ab('Reckless Charge', 39352, 14000, 26000, 'random_player', 'derived (Spell4 39352 "Murk & Gurk - Malgrave Adventures": 3 s cast, a 3 m circle at the target, proxy 39420: forced move and knockdown 2 s) / guess (that Murk casts it; cadence)',
                              'Murk charges the marked place: a unit on the player casts the telegraph', hazard=hz(lingers(39352)), jitter=2000))
        e = boss(key, name, ids(cid), slug, slug + '-veteran', objective=None, role='boss',
                 notes='One of the two Blacksun Bash Brothers, the final bosses of the Malgrave Trail (reference: archived Jabbithole Gurk / Murk, Group Prime, 1,137,139 / 1,663,332; ' + WOA_ + ': "no special skills other than telegraphs").',
                 abilities=special, drop=(), first=7000, every=18000, aa_override=[65952, 65953], armor=2, boss_key=key,
                 targets={'Directed Rage': 'random_player'},
                 mech_basis=('Clobber and Smash are the two-handed hammer auto-attacks; Sweeping Strike a 3 s cast cone of 120 degrees; Directed Rage a 3.5 s cast of three small circles at a player (derived: Spell4 65952, 65953, 28657, 77170). '
                             'When one brother dies the other mourns (Mourning, a 1.1 s channel) and is Confused with Rage: vulnerable for 10 s (derived: Spell4 39529, 39382; the map script casts them).'),
                 )
        out.append(e)
    return out


def elemental_horror():
    minor = {'spawn': 20585, 'count': 3, 'radius': 6.0, 'tag': 'minor', 'attack': True, 'level': nv(45, 50), 'faction': 586, 'experience': 3}
    phases = [ph(1, 100, 'derived', 'Opening'),
              ph(2, 50, 'guess',
                 'Elemental Split ([WOA]: four taunt-immune copies whose damage carries over): three Minor Horrors join it. The copies share no health here (the carrying over is not built, #278-like leftover)',
                 on_enter=[{'cast': 28558, 'target': 'self'}, minor])]
    return boss('elemental_horror', 'Elemental Horror (Seaview Plateau)', ids(20584), 'elemental-horror-24', 'elemental-horror-24-veteran', objective=None,
                notes='Summoned by a Pell on Seaview Plateau (reference: archived Jabbithole Elemental Horror, Group Prime, 464,517 / up to 616,528): Muck Rake, Elemental Strike, Splattering Slime; Crazy Spinning Attack chases a player (not built).',
                phases=phases, first=8000, every=20000, armor=2, aa_override=[28543, 28547], drop=('Elemental Strike',), targets={'Splattering Slime': 'random_player'},
                mech_basis=('Muck Rake a 3.25 s cast cone and lane; Splattering Slime a 5 s cast circle of 10 m at a player (derived: Spell4 66392, 66384); Elemental Strike the auto-attack (28543, 28547).'),
                extra={'on_reset': [{'despawn': 'minor'}], 'on_death': [{'despawn': 'minor'}]})


def dreglord():
    phases = [ph(1, 100, 'derived', 'Opening'), ph(2, 50, 'guess', 'Below half he lobs mortars faster (guess: Mortar is his signature)')]
    faster = [ab('Mortar (below half)', 66100, 3000, 9000, 'random_player', 'derived (Spell4 66100) / guess (a second Mortar rotation in the second phase)', 'Below half he lobs mortars faster',
                 hazard=hz(6400), phases=[2], jitter=1500)]   # (its last bomb hits at 5.9 s)
    return boss('dreglord', 'Blisterbone Dreglord (Blisterbone Staging Grounds)', ids(19818), 'blisterbone-dreglord-24', 'blisterbone-dreglord-24-veteran', objective=181, abilities=faster,
                notes='The heart of the Blisterbone threat (reference: archived Jabbithole Blisterbone Dreglord, Group Superior, 521,809 / 764,752): Mortar, Longshot, Shell Storm, Plasma Shot, Burning Flames, Bleed.',
                phases=phases, first=7000, every=15000, armor=1, drop=('Bleed', 'Burning Flames'), aa_override=[65717],
                targets={'Mortar': 'random_player', 'Longshot': 'target', 'Shell Storm': 'self'},
                mech_basis='Mortar a 2 s cast circle at a player; Longshot a 1 s cast lane; Shell Storm a 1 s cast cone of 40 degrees (derived: Spell4 66100, 66104, 66112); Burning Flames and Bleed are the damage over time they put on (derived, 69164, 69165).')


def obmar():
    phases = [ph(1, 100, 'derived', 'Opening'), ph(2, 50, 'guess', 'Below half he pounds the ground faster (guess)')]
    faster = [ab('Ground Pound (below half)', 65976, 4000, 11000, 'self', 'derived (Spell4 65976) / guess (a second Ground Pound rotation in the second phase)', 'Below half he pounds the ground faster', phases=[2], jitter=1500)]
    return boss('obmar', "Ob'mar (Bonebreaker Village)", ids(19665), 'obmar-24', 'obmar-24-veteran', objective=824, abilities=faster,
                notes="The Dregg boss besieging Bonebreaker Village (reference: archived Jabbithole Ob'mar, Group Prime, 1,137,139 - 1,336,090 / 1,415,579 - 1,663,332: the page pools two rows, the high ends are used): Swipe, Pulverize, Ground Pound, Intimidating Bellow.",
                phases=phases, first=8000, every=18000, armor=2, drop=(), aa_override=[66128, 66129],
                targets={'Pulverize': 'random_player', 'Ground Pound': 'self', 'Intimidating Bellow': 'self'},
                mech_basis='Swipe is a 95 degree cleave; Pulverize a 15 m circle at a player; Ground Pound a 2 s cast, 2.5 s channel circle of 11 m ahead of him; Intimidating Bellow a 6.5 m circle and a cone (derived: Spell4 66128, 66129, 66145, 65976, 65972; his model is a Gorganoth boss row).')


def stormmother():
    adds = {'spawn': 19524, 'count': 1, 'radius': 6.0, 'tag': 'stormcallers', 'attack': True, 'level': nv(45, 50), 'faction': 854, 'experience': 2}
    phases = [ph(1, 100, 'derived', 'Opening'), ph(2, 60, 'guess', 'Stormcallers answer her (the outpost\'s Murgh come to the Stormmother; thresholds ours)', on_enter=[adds]),
              ph(3, 30, 'guess', 'Another Stormcaller', on_enter=[adds])]
    return boss('stormmother', 'Skywing Stormmother (Skywing Outpost)', ids(34427), 'skywing-stormmother-24', 'skywing-stormmother-24-veteran', objective=800,
                notes='Group champion of Skywing Outpost (reference: archived Jabbithole Skywing Stormmother, Group Challenger, 352,010 / 515,898): Arcane Bolt, Microburst, Gust, Lightning Zap, Bad Weather.',
                phases=phases, first=6000, every=15000, armor=1, drop=(), aa_override=[65995],
                targets={'Microburst': 'random_player', 'Lightning Zap': 'target', 'Bad Weather': 'random_player', 'Gust': 'self'},
                mech_basis='Microburst two circles at a player (2.5 s); Lightning Zap three parallel lanes (3 s); Bad Weather a circle and two lanes (3.4 s); Gust a short push (derived: Spell4 66369, 66368, 66366, 66370).',
                extra={'on_reset': [{'despawn': 'stormcallers'}], 'on_death': [{'despawn': 'stormcallers'}]})


def eviscerator():
    return boss('eviscerator', 'Sunfeather Eviscerator (Sunfeather Nesting Grounds)', ids(35468), 'sunfeather-eviscerator-24', 'sunfeather-eviscerator-24-veteran', objective=None,
                notes='The nests\' guardian (reference: archived Jabbithole Sunfeather Eviscerator, Group Superior, 531,161 / 661,240): Headbutt, Tear, Tooth and Nail, Gastrolith, Swipe.',
                role='miniboss', first=7000, every=16000, armor=1, drop=(), event_signal=False, aa_override=[65812, 65813],
                mech_basis='A tank\'s kit of five attacks (the page lists no telegraph in the row names; the spells carry their own).')


def all_bosses():
    return gurk_and_murk() + [elemental_horror(), dreglord(), obmar(), stormmother(), eviscerator()]
