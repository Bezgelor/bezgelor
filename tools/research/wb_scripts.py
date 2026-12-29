"""Level 2 `script` blocks of the world bosses (Wave E): Metal Maw, Metal Maw Prime, Scorchwing, Dreamspore, Gargantua,
Grendelus the Guardian, King Honeygrave, Mechathorn, King Plush, Zoetic, Tower-Engineer Renhakul and Sulak the Xenophage.

    python3 tools/research/wb_scripts.py [apps/bezgelor_data/priv/data/instances/world-bosses.json]

Adds (or replaces) `encounters[0].script` of those twelve bosses in the world boss data and keeps the rest of
the file as it is. `gen_wb.py` regenerates the derived data and keeps `script` blocks, so run this after it.

Labels as everywhere (docs/design/provenance.md): the spells, cast times, telegraphs, damage coefficients and
creature ids are **derived** from the client's tables (see `docs/world-bosses/<boss>.md` and
`docs/research/2026-10-13-world-bosses-level-2.md`); no guide gives a cadence, a phase threshold or a kill
time for any of them, so every cadence is a **guess**; the two things sources do say (the Reloaded patch
notes of 2015-09-29 on Metal Maw, the September 2014 patch notes on Scorchwing's phases) are **reference**.
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import instance_v2  # noqa: E402  (the one instance data format; canonicalises provenance + basis)

DEFAULT = os.path.join(HERE, '..', '..', 'apps', 'bezgelor_data', 'priv', 'data', 'instances', 'world-bosses.json')

# A hazard unit: a creature that stands where a player stood and casts a spell on itself there
# (Kraggar Cloud, an invisible Creature2 the Kraggar encounter already uses).
HAZARD_UNIT = 26762
TRIGGERED = 3_600_000  # first_ms of an ability a module triggers: it never fires by itself within a fight

PATCH_0929 = 'https://wildstar.fandom.com/wiki/Patch_09/29/2015'
PATCH_0911 = 'https://wildstar.fandom.com/wiki/Patch_09/11/2014'
DULFY_WB = 'http://dulfy.net/2014/07/24/wildstar-world-boss-raid-attunement-guide/ (archive 20140727195600)'
GAISCIOCH = 'https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html'
JH = 'archived Jabbithole (Wayback)'


def ab(name, spell, first, every=None, jitter=0, target='target', basis='', **extra):
    """An ability: spell derived from the Spell4 table, cadence a guess."""
    a = {'name': name, 'spell4_id': spell, 'first_ms': first, 'target': target, 'provenance': 'guess',
         'basis': (basis + '; ' if basis else '') + 'spell, cast time and telegraphs derived (Spell4 %d); the cadence is a guess '
                 '(no guide gives one)' % spell}
    if every is not None:
        a['every_ms'] = every
    if jitter:
        a['jitter_ms'] = jitter
    a.update(extra)
    return a


def triggered(name, spell, by, basis, target='target', **extra):
    """An ability another cast starts (the module asks for it): first_ms is an hour, no repeat."""
    a = ab(name, spell, TRIGGERED, None, 0, target, basis, **extra)
    a['triggered_by'] = by
    a['basis'] = a['basis'].replace('the cadence is a guess (no guide gives one)',
                                    'it is cast as part of %s (the order and the gaps are a guess)' % by)
    return a


def tuning(extra=''):
    return {'normal': {
        'damage_scale': 1.0, 'provenance': 'derived',
        'basis': ('Damage scale 1.0, the retail formula unscaled; the former 0.35 followed Kraggar\'s encounter-simulator tuning, a stopgap '
                  'for bots without shields, tiered abilities or defensive cooldowns (GitHub #169); the official 2015 post says world bosses '
                  'are balanced for 20 (#278). Health is the client formula\'s, untouched' + extra)}}


def lifecycle(slug, default=False, plates=None, countdown_ms=120000):
    """The lifecycle block read by the WorldBoss map script. `default`: the boss of its world that answers a signal that
    names no boss (the portal's trigger; several share Western, Eastern and Blighthaven's world). `plates`: a script
    objective the arrival waits on (Mechathorn)."""
    b = {'natural_respawn_hours': [24, 48], 'arrival_countdown_ms': countdown_ms, 'provenance': 'reference',
         'basis': 'reference (official post 2015-11-12: bosses return after a day or two; patch 12/09/2015: a two minute delay '
                  'before a world boss spawns) / derived (the countdown objective is %d ms)' % countdown_ms}
    if countdown_ms != 120000:
        b['basis'] += (' (Renhakul came in 2016, after the 12/09/2015 normalisation: his objective keeps its own five minutes)')
    if default:
        b['default_in_world'] = True
    if plates:
        b['plates'] = plates
    return b


def reset(slug):
    return [{'signal': 'map', 'name': 'boss_reset', 'data': {'boss': slug}}]


# -- Metal Maw ----------------------------------------------------------------------------------------------

def metal_maw():
    reloaded = ('reference: the Reloaded patch (%s) removed Afterburner and the breath attacks, made the laser field last longer, '
                'cast twice in a row and come more often, gave the leap an extra jumpable AE and made Foot Stomps target 5 players '
                'with a grenade that spawns an add' % PATCH_0929)
    return {
        'module': 'MetalMaw',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2.md): the kit is the Reloaded one (%s). The final-game '
                  'spells are the ones with the Reloaded ids (80137 and up) and the rows without Afterburner/Caustic Belch. '
                  'No guide gives a cadence, a phase or an enrage for him; the fight is one phase.' % PATCH_0929),
        'world_boss': lifecycle('metal-maw'),
        'encounter': {
            'creature_id': 24740, 'name': 'Metal Maw', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': [63334],
            'on_reset': reset('metal-maw'),
            'phases': [{'id': 1, 'health_below': 100, 'provenance': 'guess',
                        'basis': 'no phase or enrage is documented for Metal Maw; the Reloaded notes list only attacks'}],
            'abilities': [
                ab('Thrust Blitz', 40797, 25000, 45000, 5000, 'random_player',
                   'the leap with its extra jumpable AE (Shockwave 80142, its proxy): ' + reloaded),
                ab('Foot Stomp', 80143, 15000, 40000, 2000, 'target',
                   'right hand; ' + reloaded),
                triggered('Foot Stomp (left hand)', 80144, 'Foot Stomp', 'left hand, 2.6 s after the right (the right\'s cast is 2.0 s)'),
                triggered('Drone Missile', 80146, 'Foot Stomp',
                          '5 players get a grenade (tracking 5 m circle, 3 s) that spawns an add where it lands: ' + reloaded,
                          'random_other', hazard={'creature': HAZARD_UNIT, 'linger_ms': 3500, 'faction': 881},
                          burst={'count': 5, 'every_ms': 300}),
                ab('Plasma Beam', 41304, 30000, 55000, 5000, 'random_player',
                   'the laser field; the module draws a 12 s burning line and casts it twice in a row: ' + reloaded),
                ab('Release Drones', 63374, 45000, 75000, 0, 'self', 'two groups of three Defender Drones (56918), 10 s each'),
                ab('Reckless Bombardment', 40907, 70000, 100000, 0, 'self',
                   'he takes off, fires from both hands for 15 s and crashes (Proxies 40910 / 40991 / 41024)'),
                triggered('Reckless Bombardment (left hand)', 40911, 'Reckless Bombardment',
                          'a 3 m circle under a random player each second for the channel\'s 15 s (40910: channel 15000, pulse 1000)',
                          'random_player', hazard={'creature': HAZARD_UNIT, 'linger_ms': 1500, 'faction': 881},
                          burst={'count': 15, 'every_ms': 1000}),
                triggered('Reckless Bombardment (right hand)', 40992, 'Reckless Bombardment',
                          'the same from the right hand (40991: channel 15000, pulse 1000)',
                          'random_player', hazard={'creature': HAZARD_UNIT, 'linger_ms': 1500, 'faction': 881},
                          burst={'count': 15, 'every_ms': 1000}),
                triggered('Crash', 41024, 'Reckless Bombardment', 'he lands on a player: a 16 m circle and a 15 to 70 m ring (cast 3.0 s)',
                          'random_player'),
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), guessed cadences; leash 100 as for Kraggar (a group dodging fields and lines draws him far)',
        },
    }


# -- Metal Maw Prime ----------------------------------------------------------------------------------------

def metal_maw_prime():
    return {
        'module': 'MetalMawPrime',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2.md): his Spell4 kit (Whitevale - Metal Maw Prime, including the '
                  'post-Reloaded Genetic Transfiguration, Discombobulate and System Upgrade, ids 82983 to 83009). The public record says only '
                  'that he is untargetable when he flies up to fire lasers (%s); no guide gives a cadence or a phase.' % GAISCIOCH),
        'world_boss': lifecycle('metal-maw-prime'),
        'encounter': {
            'creature_id': 26190, 'name': 'Metal Maw Prime', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': [83009],
            'on_reset': reset('metal-maw-prime'),
            'phases': [
                {'id': 1, 'health_below': 100, 'provenance': 'guess', 'basis': 'no phase is documented'},
                {'id': 2, 'health_below': 60, 'on_enter': [{'cast': 83006, 'target': 'self'}], 'provenance': 'guess',
                 'basis': 'System Upgrade (Spell4 83006: Scale and +50% to property 142, cast 2.0 s) is cast as a phase change; where, and how often, is a guess'},
                {'id': 3, 'health_below': 30, 'on_enter': [{'cast': 83006, 'target': 'self'}], 'provenance': 'guess',
                 'basis': 'the second System Upgrade (guess, as above)'},
            ],
            'abilities': [
                ab('Thrust Blitz', 69615, 25000, 45000, 5000, 'random_player', 'a 12 m circle round him with a knockback, cast 3.5 s'),
                ab('Tri-Plasma Beam', 66458, 40000, 80000, 5000, 'random_player',
                   'three parallel lines for 30 s (Proxy 66459, Damage 4.0 x assault power a second); the module keeps them as a zone and turns them'),
                ab('Point Blank Plasma Beam', 66604, 18000, 40000, 3000, 'self',
                   'a 270 degree cone round him and a ring, knockdown, and a Destructo Drone (SummonCreature 58649, 3 s)'),
                ab('Genetic Transfiguration', 82983, 32000, 55000, 3000, 'random_player',
                   'a 70 m line (cast 4.0 s) whose hits are deconstructed, and he is reconstructed (82984 / 82985)'),
                ab('Discombobulate', 82997, 55000, 90000, 0, 'self', 'the pull (83002) and the damage (82998) when the 4.0 s cast has run'),
                ab('Deploy Repair Drones', 68529, 45000, 100000, 0, 'self', 'three Repair Drones (58695) for 120 s'),
                ab('Reckless Plasma Barrage', 66606, 75000, 120000, 0, 'self',
                   'he flies up, fires from both hands for 15 s and crashes (Proxies 66607 / 66609 / 66611); reference: untargetable '
                   'while he flies up to fire lasers (%s)' % GAISCIOCH),
                triggered('Reckless Plasma Barrage (left hand)', 66608, 'Reckless Plasma Barrage',
                          'a 4 m circle under a random player every 1.5 s for the channel\'s 15 s (66607: channel 15000, pulse 1500)',
                          'random_player', hazard={'creature': HAZARD_UNIT, 'linger_ms': 800, 'faction': 881},
                          burst={'count': 10, 'every_ms': 1500}),
                triggered('Reckless Plasma Barrage (right hand)', 66608, 'Reckless Plasma Barrage',
                          'the same from the right hand (66609); the right-hand missile row 66610 has no telegraph, so the left\'s circle is drawn',
                          'random_player', hazard={'creature': HAZARD_UNIT, 'linger_ms': 800, 'faction': 881},
                          burst={'count': 10, 'every_ms': 1500}),
                triggered('Astro Drop', 66611, 'Reckless Plasma Barrage', 'he lands on a player: a 16 m circle, 8.25 x assault power (cast 3.0 s)',
                          'random_player'),
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), guessed cadences and phases; leash 100 as for Kraggar',
        },
    }


# -- Scorchwing ---------------------------------------------------------------------------------------------

def scorchwing():
    return {
        'module': 'Scorchwing',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2.md). Reference: %s (added in Drop 1 with 12,500,000 health, '
                  'respawned about every 90 minutes then); %s (damageable "during the Molten Phase", no regeneration "during the Hatching '
                  'Phase"); the archived Jabbithole ability list (Wind Buffet, Wind Buffet (Flames), Peck, Tear, Flame and Ash, Flame Paths, '
                  'Flame Arcs, Fiery Crash). Derived: the spell chain Hatching (60 s) -> Fixated (120 s) -> Molten (60 s) -> Interrupt -> '
                  'Hatching. Guess: reading the chain as Fixated 120 s, then the egg (Hatching and Molten together) 60 s, repeating; the '
                  'first egg at 120 s; every cadence.' % (DULFY_WB, PATCH_0911)),
        'world_boss': lifecycle('scorchwing', default=True),
        'encounter': {
            'creature_id': 53918, 'name': 'Scorchwing', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': [76065, 76066],
            'on_reset': reset('scorchwing'),
            'phases': [{'id': 1, 'health_below': 100, 'provenance': 'guess',
                        'basis': 'her phases are the timed Fixated / egg cycle of the module, not health thresholds (none is documented)'}],
            'abilities': [
                ab('Flame and Ash', 69922, 8000, 18000, 2000, 'target',
                   'a 60 degree, 35 m cone (cast 1.5 s); the archived Jabbithole list has it (reference)'),
                ab('Flame Paths', 69980, 14000, 35000, 3000, 'random_player',
                   'a 50 m line (cast 2.5 s) that burns on for 20 s (Proxy 69993); the archived Jabbithole list has it (reference)'),
                ab('Fiery Crash', 69942, 24000, 50000, 0, 'random_player',
                   'a crash onto a player: circles of 5 m growing to 18 m (Proxy 69956); the archived Jabbithole list has it (reference)'),
                ab('Flame Arcs', 69880, 38000, 60000, 0, 'self',
                   '4 m arcs of fire under every player for 4 s (Proxy 69871 -> 69875); the archived Jabbithole list has it (reference)'),
                ab('Wind Buffet', 70073, 55000, 100000, 0, 'self',
                   'a 20 s cast, then a 4 s channel that pushes players out, and a ring of fire from 50 to 75 m for 20 s (Wind Buffet (Flames) '
                   '70067); the archived Jabbithole list has both (reference); the push is not built'),
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), guessed cadences; leash 100 as for Kraggar',
        },
    }


# -- Dreamspore ---------------------------------------------------------------------------------------------

def dreamspore():
    return {
        'module': 'Dreamspore',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2.md). Reference: %s renamed her from the Hoarding Stemdragon and '
                  'gave the encounter "a major update"; %s says to avoid the carrot-like hallucinations her spores cause. Derived: her '
                  'Spell4 rows (Ellevar - Dreamspore), the Spore Pod (57012) and Impossibly Large Vegetable (57055) creatures. Guess: the '
                  'cadences, the pods\' lifetime, what the hallucination does.' % (PATCH_0929, GAISCIOCH)),
        'world_boss': lifecycle('dreamspore', default=True),
        'encounter': {
            'creature_id': 30921, 'name': 'Dreamspore', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': [80063, 80064],
            'on_reset': reset('dreamspore'),
            'phases': [{'id': 1, 'health_below': 100, 'provenance': 'guess', 'basis': 'no phase or enrage is documented'}],
            'abilities': [
                ab('Pollinate', 80065, 10000, 24000, 3000, 'target', 'three cones one after the other (100 degrees, 40 m), a knockback each'),
                ab('Spore Pods', 63554, 20000, 45000, 3000, 'random_player',
                   'six pods fall round a player; a pod that is killed (or lives 20 s: a guess) releases spores, poisonous or medicinal'),
                ab('Pollen Cloud', 64815, 32000, 40000, 3000, 'random_player',
                   'an 8 m impact under a player and a 5 m cloud for 30 s whose Allergic Reaction (63816) is 10% more damage taken',
                   hazard={'creature': HAZARD_UNIT, 'linger_ms': 31000, 'faction': 239}, burst={'count': 2, 'every_ms': 3000}),
                ab('Psychotropic Spores', 63652, 40000, 60000, 5000, 'random_player',
                   'a 3 m circle on a player (63653, 3 s), 30 s of magic damage (63326) and a hallucination: the carrot'),
                ab('Net of Thorns', 63705, 28000, 55000, 0, 'self', 'twelve spokes in turn over 6.5 s, a 5 s root (cc 2) and damage'),
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), guessed cadences; leash 100 as for Kraggar',
        },
    }


# -- Gargantua ----------------------------------------------------------------------------------------------

JH_GARG = ('archived Jabbithole NPC page gargantua-155 (Drop 5, level 50, 9,659,957 health; abilities Tainted Soul, Waves of Corruption, '
           'Corporal Punishment, Swipe, Pound, Putrid Pugilance, Noxious Breath)')


def gargantua():
    return {
        'module': 'Gargantua',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2b.md). Reference: %s ("kill the centre of his bubble and dodge his slow '
                  'effect"); the Reloaded patch (%s) fixed the Lethargic debuff; %s lists a launch-era kit that the final tables replaced '
                  '(the final Spell4 rows are named Neutralize, Upheaval, Forlorn Rage, Languid Spores, Contaminated Containment, Blight, '
                  'Lethargic, Isolation, Euthanize). Derived: the spells, their cast times and telegraphs, the Containment Vein (71976, '
                  'Raid Prime) and the barriers. Guess: every cadence; what the Euthanize cast does when the Vein lives (the tables give it '
                  'a 27 s cast, a signal and a despawn, no damage); where the bubble is.' % (GAISCIOCH, PATCH_0929, JH_GARG)),
        'world_boss': lifecycle('gargantua'),
        'encounter': {
            'creature_id': 56829, 'name': 'Gargantua', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': [82914, 82915],
            'on_reset': reset('gargantua'),
            'phases': [{'id': 1, 'health_below': 100, 'provenance': 'guess', 'basis': 'no phase or enrage is documented for Gargantua'}],
            'abilities': [
                ab('Neutralize', 82967, 12000, 20000, 2000, 'target',
                   'a 270 degree, 6 m cone round him (cast 1.75 s), magic damage, and its Proxy Lethargic (82929: a snare and less damage dealt)'),
                ab('Upheaval', 82950, 25000, 35000, 3000, 'self',
                   'a 6 m circle and four rings (13-17, 23-27, 33-37, 43-47 m) out from him (cast 2.5 s); the jump that avoids the rings is #274'),
                ab('Forlorn Rage', 82939, 30000, 45000, 4000, 'random_player',
                   'a 6 m circle follows a player for 2 s (Isolation 82940), then an Isolation Barrier (71981) holds the area for 7.1 s '
                   '(82941) and a knockdown follows (82944)'),
                ab('Languid Spores', 82980, 20000, 50000, 3000, 'target',
                   'a 10 m wide, 45 m long line of spores (cast 3.0 s) that burns for 30 s (82917: magic damage every second); the module keeps it as a zone'),
                ab('Contaminated Containment', 82916, 45000, 120000, 0, 'self',
                   'the 30 s cast (circle 80) of the bubble: a Containment Vein (71976) comes out 30 m away inside a 23 m bubble that hurts '
                   'whoever stands in it every 2 s (82938) and slows them (Lethargic); the Vein casts Euthanize (82979, 27 s): kill it '
                   'first (%s)' % GAISCIOCH),
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), guessed cadences; leash 100 as for Kraggar',
        },
    }


# -- Grendelus the Guardian -----------------------------------------------------------------------------------

DULFY_AREA = ('%s: "some of his mechanics that drop AoEs in large areas"' % DULFY_WB)


def grendelus():
    return {
        'module': 'Grendelus',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2b.md). Reference: %s; %s ("interrupt his bomb immediately"); '
                  'archived Jabbithole (grendelus-the-guardian-5, Drop 5: level 11, 1,371,100 health; abilities Infuse Ground, Energy '
                  'Boulder, Swipe, Pound; the final tables drop the boulder). Derived: his Spell4 rows (Celestion - Grendelus), the Bomb '
                  '(57006), the Probes (56993) and the Empowered Eldan Tower (57042). Guess: every cadence, what the bomb does when it '
                  'is not stopped, where the tower stands, and reading "interrupt" as killing the bomb.' % (DULFY_AREA, GAISCIOCH)),
        'world_boss': lifecycle('grendelus'),
        'encounter': {
            'creature_id': 33734, 'name': 'Grendelus the Guardian', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': [64877, 64878],
            'on_reset': reset('grendelus'),
            'phases': [{'id': 1, 'health_below': 100, 'provenance': 'guess', 'basis': 'no phase or enrage is documented for Grendelus'}],
            'abilities': [
                ab('Infuse Ground', 63215, 8000, 22000, 2000, 'target',
                   'a 4 m circle under the tank that stays infused: 4 m, 1.0 x assault power a second (63220: its channel is 180 s)'),
                ab('Augmentation Bomb', 63364, 20000, 45000, 3000, 'random_player',
                   'a bomb (57006) is set down where a player stood; its Augmentation Explosion (63431) is a 15 s cast: stop it first (%s)' % GAISCIOCH),
                ab('Summon Probe', 63484, 30000, 60000, 0, 'self',
                   'four Grendelus Probes (56993) for 30 s, each lasering a player with Scorching Beam (63478: channel 30 s, 3 m)'),
                ab('Empower Tower', 63556, 50000, 90000, 5000, 'self',
                   'the Empowered Eldan Tower (57042) casts Energy Overload (63464): 5 s of warning, then 40 s of a circle and nine arcs of '
                   'tech damage every second'),
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), guessed cadences; leash 100 as for Kraggar',
        },
    }


# -- King Honeygrave ----------------------------------------------------------------------------------------

def king_honeygrave():
    return {
        'module': 'KingHoneygrave',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2b.md). Reference: %s ("he goes invulnerable to heal; kill the healing '
                  'hives during those phases"); %s (at launch he reset mid-fight); the Reloaded patch (%s): "will no longer leave his '
                  'encounter space"; archived Jabbithole (king-honeygrave-6, Drop 5: level 19, 2,544,921 health; abilities Sting, Stinger '
                  'Flurry, Needle, Honey Blast, Stinger Charge, Lingering Venom, Mending Swarm). Derived: the spells and the Buzzbing Hive '
                  '(29689 / 39458) and swarm creatures. Guess: the health thresholds of the heal phases (75, 50 and 25%%), the hives\' '
                  'healing rate, the cadences.' % (GAISCIOCH, DULFY_WB, PATCH_0929)),
        'world_boss': lifecycle('king-honeygrave'),
        'encounter': {
            'creature_id': 29688, 'name': 'King Honeygrave', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': [64835, 64836],
            'on_reset': reset('king-honeygrave'),
            'phases': [{'id': 1, 'health_below': 100, 'provenance': 'guess',
                        'basis': 'the heal phases are the module\'s (invulnerable at 75, 50 and 25% of his health, guess), not data phases'}],
            'abilities': [
                ab('Stinger Flurry', 64829, 10000, 22000, 2000, 'target',
                   'a 50 degree, 15 m cone of three stings, then a 6 m knockdown (2 s); listed in the archived Jabbithole kit (reference)'),
                ab('Honey Blast', 41430, 18000, 40000, 3000, 'random_player',
                   'a 6.3 s cast, then five honey missiles (6 s channel) whose pools snare (60% for 2 s) and hurt every second (42305); '
                   'listed in the archived Jabbithole kit (reference)'),
                ab('Stir the Swarm', 41521, 25000, 30000, 3000, 'self',
                   'a 3 s cast (circle 10), then Sting of the Swarm (41520) hurts the whole group with magic damage every 3 s for 9 s'),
                ab('Wandering Swarms', 65454, 35000, 60000, 5000, 'self',
                   'four Wandering Swarms (72182) for 15 s; each stings (Stingers 83186: 4 m, every 0.5 s) whoever is in reach'),
                ab('Encircling Swarm', 83335, 60000, 75000, 0, 'self',
                   'Storm of the Hivelord: an 8 s cast whose rings close in from the edge (80-100, 60-100, 40-100, 20-100 m, then all 100 m): '
                   'physical damage to everyone at the end'),
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), guessed cadences and thresholds; leash 100 as for Kraggar',
        },
    }


# -- Mechathorn ---------------------------------------------------------------------------------------------

def plate_positions(center, radius=25.0, n=6):
    """Where the six pressure plates stand: a ring round the boss's anchor (a guess: no capture of Farside survives)."""
    import math
    x, y, z = center
    return [[round(x + radius * math.cos(2 * math.pi * i / n), 2), y, round(z + radius * math.sin(2 * math.pi * i / n), 2)] for i in range(n)]


def mechathorn(center=(3755.64, -717.76, -5817.47)):
    plates = {
        'objective_id': 2654, 'radius': 2.5, 'positions': plate_positions(center), 'provenance': 'guess',
        'basis': ('PublicEventObjective 2654 (type 5, count 6, derived): "The defense system is deteriorating. Stand on all 6 pressure plates to '
                  'bypass"; its sibling 5015 reads "Place ... into the Data Cache or wait for the defense system to reactivate", so the plates '
                  'are the way to skip the wait. Guess: that reading, a ring of radius 25 m round the anchor (no capture of Farside exists), '
                  '2.5 m to count as standing on one.')}
    return {
        'module': 'Mechathorn',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2b.md). Reference: %s ("an Augmented stemdragon"); the Dulfy world boss '
                  'guide of 2014-07-24 lists the Defensive Protocol Unit as bugged, with the title The Defiant; the patch of 2014-09-11 stopped '
                  'it despawning one minute after it spawned; the Reloaded patch (%s) opened a new Eldan facility near the unit; archived '
                  'Jabbithole (defensive-protocol-unit-28, Drop 5: level 35, 4,749,947 health; abilities Lashing Jaw, Whipping Bite, '
                  'Reverse Polarity). Derived: his Spell4 rows (Farside - Mechathorn), the Field Generator (54017) and the Protocol SubUnit '
                  '(58574). Guess: every cadence, which field a generator makes, the probes\' behaviour, the plates.' % (GAISCIOCH, PATCH_0929)),
        'world_boss': lifecycle('mechathorn', plates=plates),
        'encounter': {
            'creature_id': 44195, 'name': 'Mechathorn', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': [82942, 82943],
            'on_reset': reset('mechathorn'),
            'phases': [{'id': 1, 'health_below': 100, 'provenance': 'guess', 'basis': 'no phase or enrage is documented for Mechathorn'}],
            'abilities': [
                ab('Seismic Disturbance', 82962, 20000, 50000, 4000, 'target',
                   'an 11.2 s cast of a 100 m line (Raid Ground AE), physical damage and a push'),
                ab('Asteroid Smash', 83112, 14000, 28000, 3000, 'random_player',
                   'three 8 m squares turned 120 degrees apart under a player (cast 3.3 s), knockdown 2 s; Asteroids (66443) is its Proxy',
                   hazard={'creature': HAZARD_UNIT, 'linger_ms': 4000, 'faction': 239}),
                ab('Deploy Field Generator', 65457, 24000, 45000, 4000, 'random_player',
                   'a 15 m impact (cast 1.0 s) and a Field Generator (54017); the module makes its field: Compression (68798) or Inversion (59225)'),
                ab('Reverse Polarity', 66733, 40000, 100000, 0, 'self',
                   'a 5 s cast of a 70 m pull and tech damage, then Singularity (66731): a 10 s cast over 100 m'),
                triggered('Singularity', 66731, 'Reverse Polarity', 'the 10 s raid-wide cast, 5.5 s after Reverse Polarity starts', 'self'),
                ab('Emergency Beacon', 66640, 55000, 90000, 0, 'self',
                   'a 16 s cast that calls Protocol SubUnits (58574); each runs at a player and explodes (Explosion 66645: 7 m, 3 s)'),
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), guessed cadences; leash 100 as for Kraggar',
        },
    }


# -- the last four: King Plush, Zoetic, Tower-Engineer Renhakul, Sulak the Xenophage ----------------------------
# (docs/research/2026-10-13-world-bosses-level-2c.md)

JH_ZOETIC = ('archived Jabbithole NPC page zoetic-26 (Drop 5, before Reloaded: level 40, 5,760,045 health; abilities Lightning Strike, '
             'Raging Storms, Flash Flood (six rows), Noxious Ground, Rusting Grasp, Swat, Pound, Shocking Explosion, Shocking Strike, '
             'Conductive Water) and primal-sacrifice-26 (12 stone Primal Sacrifices around the arena)')
PATCH_0504 = 'https://wildstar.fandom.com/wiki/Patch_05/04/2016'
PATCH_0607 = 'https://wildstar.fandom.com/wiki/Patch_06/07/2016'


def abd(name, spell, first, every, cooldown, target='target', basis='', **extra):
    """An ability whose repeat is the spell's own cooldown (Spell4.spellCoolDown, derived); the first cast is a guess."""
    a = ab(name, spell, first, every, 0, target, basis, **extra)
    a['provenance'] = 'derived'
    a['basis'] = (basis + '; ' if basis else '') + ('spell, cast time and telegraphs derived (Spell4 %d); the repeat is its cooldown of %d s '
                                                    '(Spell4.spellCoolDown, derived); the first cast is a guess' % (spell, cooldown // 1000))
    return a


def king_plush():
    return {
        'module': 'KingPlush',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2c.md). Reference: %s (a "deadly plushie-obsessed Murgh", the dust '
                  'devil in Galeras; he replaced Doomthorn); %s ("Jump before his air attack lands"). Derived: his Spell4 rows (Galeras - King '
                  'Plush), the cast chain Windbreak (16 s cast) -> Blocking (a 60 m, 300 degree cone for 15 s) -> Moment of Opportunity '
                  '(Vulnerable 7 s) -> A Foul Wind Blows (a cone behind him), Foul Weather (Lightning Base ticks every 5 s), King Crusher '
                  '(Ground Slam, 14 s cast), his yells (Creature2ActionText 1135). Guess: every cadence; reading King Crusher as the "air '
                  'attack".' % (PATCH_0929, GAISCIOCH)),
        'world_boss': lifecycle('king-plush', default=False),
        'encounter': {
            'creature_id': 71731, 'name': 'King Plush', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': [82445, 82446],
            'on_reset': reset('king-plush'),
            'phases': [{'id': 1, 'health_below': 100, 'provenance': 'guess', 'basis': 'no phase or enrage is documented for King Plush'}],
            'abilities': [
                ab('Whirlwind Uppercut', 82467, 10000, 20000, 2000, 'target',
                   'a 0.7 s cast, a 7 m circle round the target: damage, a knock up and a threat change (the tank buster)'),
                ab('Foul Weather', 82456, 15000, 40000, 3000, 'random_player',
                   'Lightning Base (82462) ticks every 5 s and a Target Selector (82461) proxies the Lightning GTAE (82456): a 7 m circle under a '
                   'player, 2.5 s of warning, magic damage and a push; three strikes five seconds apart (the burst is a guess)',
                   hazard={'creature': HAZARD_UNIT, 'linger_ms': 3000, 'faction': 225}, burst={'count': 3, 'every_ms': 5000}),
                ab('Windbreak', 82568, 30000, 75000, 4000, 'self',
                   'the Cast Base: a 16 s cast; when it ends the Blocking row (82453) blows a 60 m, 300 degree cone for 15 s (damage every 0.5 s, '
                   'so the 60 degrees behind him are out of it), then Moment of Opportunity (82488: Vulnerable for 7 s) and A Foul Wind Blows '
                   '(82475, a 50 m, 75 degree cone behind him, a damage-over-time and a disorient)'),
                ab('King Crusher', 82499, 50000, 90000, 5000, 'self',
                   'Ground Slam: a 14 s cast, damage and a push; read as the "air attack" the players jump (Gaiscioch); the jump is #274'),
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), guessed cadences; leash 100 as for Kraggar',
        },
    }


def zoetic():
    return {
        'module': 'Zoetic',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2c.md). Reference: %s; %s (the Reloaded patch: "Primal Sacrifices are no '
                  'longer required to spawn him. Encounter has been updated and he is now always level 50"); %s (the hardest world boss, often '
                  'skipped). The launch-era kit of Jabbithole (%s) is older: the final tables replaced it with the Reloaded rows (Overgrowth, '
                  'Flash Flood, Raging Storms, Thunderclap, Nature\'s Fury with Conduction and Rampant Growth, Tornado, Natural Might). '
                  'Derived: his Spell4 rows (Wilderrun - Zoetic), Mossy Guardian (59029), Tornado (59000), Flash Flood (50090). Guess: every '
                  'cadence, how Nature\'s Fury alternates, what the Mossy Guardians\' Natural Might is worth.'
                  % (DULFY_WB, PATCH_0929, GAISCIOCH, JH_ZOETIC)),
        'world_boss': lifecycle('zoetic', default=False),
        'encounter': {
            'creature_id': 43506, 'name': 'Zoetic', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': [69613],
            'on_reset': reset('zoetic'),
            'phases': [{'id': 1, 'health_below': 100, 'provenance': 'guess', 'basis': 'no phase or enrage is documented for Zoetic'}],
            'abilities': [
                ab('Flash Flood', 48128, 20000, 55000, 4000, 'self',
                   'a 3 s cast: a 12 m circle at the centre and a ring from 50 to 65 m push players between them, twelve wave cones (75 degrees, 12 m, '
                   '30 degrees apart) run for 10 s with a knockback and technology damage every 1.5 s, and Shock Wave (82567) follows'),
                ab('Raging Storms', 69713, 45000, 100000, 5000, 'self',
                   'a 3 s cast, then a 30 s channel over a 100 m circle (physical damage every second); the module sets a Tornado (59000) down '
                   'near a player every 5 s while it lasts'),
                ab('Thunderclap', 82518, 25000, 40000, 3000, 'self',
                   'a 3.5 s cast of magic damage (a Damage row with no telegraph: the whole group, applied by the module when the cast ends)'),
                ab('Conduction', 82551, 12000, 30000, 3000, 'random_player',
                   'Nature\'s Fury, first form: a 4 m circle under a player (4 s cast), damage, then a Conductive Basin (82700) for 10 s that '
                   'stuns (cc 0, 4 s) and burns every second'),
                ab('Rampant Growth', 82684, 27000, 30000, 3000, 'random_player',
                   'Nature\'s Fury, second form: three 5.5 x 15 m strips 120 degrees apart round a player (4 s cast), then Hungering Roots (82698) '
                   'for 10 s: magic damage every 2 s and Hungering Seeds (82697)'),
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), guessed cadences; leash 100 as for Kraggar',
        },
    }


def renhakul():
    icy_veins = triggered('Icy Veins', 81697, 'the machine cycle',
                          'an 8.5 s cast that heals him from an elemental ("The Tower-Engineer is healing by draining the life from an elemental!"); '
                          'the module asks for it every 30 s (the spell\'s cooldown, derived) while an elemental lives', 'self')
    return {
        'module': 'Renhakul',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2c.md). Reference: %s and %s (the "master architect of Shiverskull Tower", '
                  'a world boss force-spawned with Progenitor Access Particles, a "World Boss Cache" on his kill, 40 free particles in the Boss '
                  'Hunter event). Derived: his Spell4 rows ("(Zone Boss) Tower-Engineer - ...", 25 of them, whose tooltips and message rows tell '
                  'the machines, the elementals and the Power Crystal), their cooldowns (Icy Veins 30 s, Multiple Flash Freeze 45 s, Coalescing '
                  'Elemental 9 s), the localized texts "The Engineered Harmonic Stabilizer begins feeding power to the Tower-Engineer\'s machines!" '
                  'and "The Tower-Engineer is healing by draining the life from an elemental!". Guess: how the pieces fit (the machine cycle), '
                  'every first cast, the heal Icy Veins gives.' % (PATCH_0504, PATCH_0607)),
        'world_boss': lifecycle('tower-engineer-renhakul', default=False, countdown_ms=300000),
        'encounter': {
            'creature_id': 70445, 'name': 'Tower-Engineer Renhakul', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': True,
            'on_reset': reset('tower-engineer-renhakul'),
            'phases': [{'id': 1, 'health_below': 100, 'provenance': 'guess',
                        'basis': 'his machine cycle is the module\'s timed one, not a health threshold (none is documented)'}],
            'abilities': [
                ab('Icy Headwinds', 80234, 15000, 35000, 3000, 'target',
                   'three 8 x 30 m strips (0 and +-30 degrees) and a ring: magic damage, a push and Ice Encrusted (82210, 10 s: no footing); '
                   '3 s of warning'),
                abd('Multiple Flash Freeze', 82355, 25000, 45000, 45000, 'self',
                    'proxies Flash Freeze (80268): 7 m circles that freeze into Ice Sheets (80265, 60 s)'),
                icy_veins,
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), derived cooldowns where the spells have them, guessed first casts; leash 100 as for Kraggar',
        },
    }


def sulak():
    return {
        'module': 'Sulak',
        'provenance': 'guess',
        'basis': ('Level 2 (docs/research/2026-10-13-world-bosses-level-2c.md). Reference: none for the fight: Sulak is not in the official '
                  'list of November 2015, the Dulfy world boss guide of 2014-07-24 and the Reloaded patch notes do not name him, no archived '
                  'Jabbithole page survives, and the fact store has nothing. Derived: his Spell4 rows ("Sulak - Strain Mauler (BOSS - Tank)", '
                  'the final build\'s 84xxx ids), the Xenophage Burster (73216), Binder (73227) and Mutated Ship Captain (73249) creatures, the '
                  'text "The Mutated Ship Captain has emerged! All nearby Mutated Crew attacks inflict more damage!", the quest text "Looks '
                  'like that Sulak thing done came outa its cave again" and the Plague Prevention Team quest. Guess: every cadence, the '
                  'crew\'s numbers and when the captain comes.'),
        'world_boss': lifecycle('sulak', default=False),
        'encounter': {
            'creature_id': 44661, 'name': 'Sulak the Xenophage', 'leash_range': 100.0, 'despawn_on_reset': True,
            'auto_attack': [84073, 84074],
            'on_reset': reset('sulak'),
            'phases': [{'id': 1, 'health_below': 100, 'provenance': 'guess',
                        'basis': 'the Mutated Ship Captain comes at 50% of his health (module): the text says it "has emerged", no source says when'}],
            'abilities': [
                ab('Triple Leap Stomp', 84334, 15000, 40000, 3000, 'random_player',
                   'a 2.3 s cast: a 10 m circle under a player (knockdown, damage), then a Corrupting Wave (a 14 m, 60 degree cone) and three '
                   'Noxious Waves'),
                ab('Corruption Eruption', 84155, 25000, 50000, 3000, 'self',
                   'a 15 m circle under him (magic damage, 1.2 s delay) and a 40 m ring of 5 m blasts on players (technology damage)'),
                ab('Sustained Life Drain', 84164, 40000, 70000, 5000, 'random_player',
                   'a Transference channel of 12 s on a player (stun 2 s): what it takes heals him'),
                triggered('Corruption Eruption blasts', 84157, 'Corruption Eruption',
                          'the 40 m circle of the eruption (84156) proxies a 5 m blast of technology damage under every player; a hazard '
                          'unit stands on each player 1.5 s after the eruption', 'all_players',
                          hazard={'creature': HAZARD_UNIT, 'linger_ms': 2500, 'faction': 978}),
                ab('Call of the Mutated', 84172, 20000, 60000, 0, 'self',
                   'the nearby Mutated Crew change faction and aggro (Proxies 84184, 84173, 84190); the module brings the crew: Bursters and Binders'),
            ],
            'tuning': tuning(),
            'provenance': 'guess',
            'basis': 'derived kit (client tables), guessed cadences; leash 100 as for Kraggar',
        },
    }


# -- the others are added below ----------------------------------------------------------------------------

BLOCKS = {'metal-maw': metal_maw, 'metal-maw-prime': metal_maw_prime, 'scorchwing': scorchwing, 'dreamspore': dreamspore,
          'gargantua': gargantua, 'grendelus': grendelus, 'king-honeygrave': king_honeygrave, 'mechathorn': mechathorn,
          'king-plush': king_plush, 'zoetic': zoetic, 'tower-engineer-renhakul': renhakul, 'sulak': sulak}


# Helper creatures the fights use, which the generated `adds` lists (gen_wb.py) must hold.
ADDS = {'scorchwing': [59738, 59744, 59746, 59716, 54666, 63534], 'gargantua': [71976, 71978, 71981],
        'grendelus': [56982, 56993, 57006, 57042, 57144], 'king-honeygrave': [29689, 39458, 50313, 72182],
        'mechathorn': [44176, 44412, 54017, 58574, 72018],
        'tower-engineer-renhakul': [70582, 70584, 71814], 'sulak': [73216, 73227, 73249, 73380, 65461]}


def with_adds(enc, ids):
    """Add the creatures' rows (derived, like the rest of the generated data) to an encounter's `adds`."""
    import gen_common  # the client tables (tools/research/extract.py)
    have = {a['creature_id'] for a in enc.get('adds', [])}
    for cid in ids:
        if cid not in have:
            row = gen_common.creature_obj(cid)
            row['provenance'] = row.pop('label', 'derived')
            enc.setdefault('adds', []).append(row)


def main(path):
    with open(path) as f:
        data = json.load(f)
    for inst in data['instances']:
        # Kraggar's hand-written block: his wipe signal names him now that two bosses share his world.
        if inst['slug'] == 'kraggar':
            for sig in inst['encounters'][0]['script']['encounter'].get('on_reset', []):
                if sig.get('signal') == 'map':
                    sig.setdefault('data', {'boss': 'kraggar'})
            # Kraggar answers a signal that names no boss in the Eastern world he shares (Metal Maw Prime, Grendelus).
            inst['encounters'][0]['script'].setdefault('world_boss', {})['default_in_world'] = True
        make = BLOCKS.get(inst['slug'])
        if make:
            enc = inst['encounters'][0]
            enc['script'] = make()
            if inst['slug'] in ADDS:
                with_adds(enc, ADDS[inst['slug']])
            print('script block:', inst['slug'])
    instance_v2.write(path, data)
    import wb_scripts_events  # noqa: E402
    events = os.path.join(os.path.dirname(path), '..', 'public_event_definitions.json')
    wb_scripts_events.append_events(events, data, set(BLOCKS))


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else DEFAULT)
