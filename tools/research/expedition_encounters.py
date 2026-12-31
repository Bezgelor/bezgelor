#!/usr/bin/env python3
"""Encounter scripts of the two expeditions' bosses (Evil from the Ether, Outpost M-13).

The scripts are data (BezgelorWorld.Script.EncounterSpec): phases at health
thresholds, abilities with timers, text, hazards, leash. Every value carries
a label:

  derived    from the client tables (the table and row are in the basis)
  reference  from a public guide or footage (the URL is in the basis)
  guess      our extrapolation (the reasoning is in the basis)

What the client tables do and do not hold, found while writing this
(docs/research/2026-10-11-matching.md, "Boss encounters"): Creature2 has no
link to its spells (the server side AI scripts are not in the client), so a
boss's abilities are the Spell4 rows whose developer description names the
encounter ("W3404 PE781 ... Katja Zarkhov", "[Efte] w3404 - Security Guard
...") and, where there is none, the old creature kit of the creature's race and
archetype ("[Brawler] Skug Queen ...", "[Juggernaut] Grund ..."), which is a
guess about which kit a boss used. Cooldowns, cast times, damage multipliers
and telegraphs are the spell's own (derived). The order of the abilities, the
first cast and the health thresholds are not in any table (guess).

    python3 tools/research/expedition_encounters.py        # patches evil-from-the-ether.json and outpost-m-13.json
    python3 tools/research/expedition_encounters.py m13    # only outpost-m-13.json

expedition_definitions.py imports ENCOUNTERS_M13 for outpost-m-13.json.
"""
import json
import os as _os
import sys as _sys
_sys.path.insert(0, _os.path.join(_os.path.dirname(_os.path.abspath(__file__)), '..', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)
import os

ROOT = os.path.join(os.path.dirname(__file__), '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')


def ability(name, spell, first_ms, every_ms, target, phases=None, jitter_ms=0, hazard=None, label=None, basis=None,
            stand_ms=None):
    a = {'name': name, 'spell4_id': spell, 'first_ms': first_ms, 'every_ms': every_ms, 'jitter_ms': jitter_ms,
         'target': target}
    if phases:
        a['phases'] = phases
    if hazard:
        a['hazard'] = hazard
    if stand_ms:
        a['stand_ms'] = stand_ms
    a['label'] = label
    a['basis'] = basis
    return a


# ---------------------------------------------------------------------------------------
# Evil from the Ether (world 3404, level 23)
# ---------------------------------------------------------------------------------------

KONDOVICH = {
    'id': 'kondovich',
    'name': 'Security Chief Kondovich',
    'objective_id': 4939,
    'creature_id': {'normal': 71287, 'veteran': 71288},
    'role': 'boss',
    'source': 'derived',
    'basis': 'Creature2 71287 \'Security Chief Kondovich - w3404 - D5\' (difficulty 5 = boss tier), veteran 71288; objective 4939 "Kill the Ravenous Security Chief Kondovich, who\'s blocking your way"',
    'abilities': [
        {'name': 'Security Sweep', 'spell4_id': 87229, 'label': 'derived (spell) / guess (that he casts it)',
         'basis': 'Spell4 87229 "[Efte] w3404 - Security Guard - Whirlwind - Base": cooldown 10 s, proxies 87230 (9 s whirlwind, 500 ms damage ticks, 10 m circle telegraph T2435 on the caster) and 87232 (slide, 15 m circle); 87231 knocks back; 88376 "Moment of Opportunity" is its interrupt window. The spell is named for a Security Guard; the only Security creature in the map is Kondovich (the Security Chief), so the attribution is a guess'},
    ],
    'script': {
        'label': 'derived (ability, texts) / guess (cadence, leash)',
        # How the sweep strikes (a field, its knockback, its end): scripts/evil_from_the_ether/kondovich.ex
        'module': 'EvilFromTheEther.Kondovich',
        'basis': 'The client tables hold one ability for the Security Chief (the Security Sweep whirlwind) and the Ravenous Mordesh texts (Creature2ActionText 1099). A second phase or further abilities would be invented, so there is one phase. The pull and leash follow the room (a corridor, "blocking your way")',
        'encounter': {
            'leash_range': 60.0,
            'auto_attack': True,
            'on_aggro': [{'yell': [706591, 706592, 706593, 706599]}],
            'on_death': [{'yell': [706594, 706595, 706596, 706598]}],
            'phases': [
                {'id': 1, 'health_below': 100, 'label': 'derived',
                 'basis': 'one phase: the tables have no health thresholds for Kondovich'},
            ],
            'abilities': [
                ability('Security Sweep', 87229, 9000, 20000, 'self', jitter_ms=1500, stand_ms=9000,
                        label='derived (spell, telegraph) / guess (first cast, repeat)',
                        basis='Spell4 87229 cooldown 10000 ms plus the 9000 ms whirlwind of 87230 = a whirlwind every 19 s at best, rounded to 20 s; the first at 9 s after the pull (the length of one whirlwind) is a guess. Cast on himself: the telegraph circle[10] is placed on the caster'),
            ],
            'text_basis': 'Creature2ActionText 1099 "Ravenous Mordesh" (derived): the table says 40% chance per line; the boss always speaks (designed, designed-values.md)',
        },
    },
}

CREW_CHIEF = {
    'id': 'crew_chief',
    'name': 'Insane Crew Chief',
    'creature_id': {'normal': 71467, 'veteran': 71472},
    'role': 'miniboss',
    'source': 'derived',
    'basis': 'Creature2 71467 \'Zarkhov Crew Chief - w3404 pe781 - D5 Engineer(Normal)\' (difficulty 5, the only boss-tier creature of the power plant phase 9), veteran 71472',
    'abilities': [],
    'script': {
        'label': 'derived (texts) / guess (leash)',
        'basis': 'No Spell4 row names the Zarkhov crew and no kit exists for Mordesh engineers in the tables, so the Crew Chief has no ability of its own: it fights with the default creature AI (auto attacks, chase, leash). The script gives it the lines of its Creature2ActionText 1103 and the encounter events (pull, defeat, reset)',
        'encounter': {
            'leash_range': 50.0,
            'auto_attack': True,
            'on_aggro': [{'yell': [719005, 719006, 719007, 719013]}],
            'on_death': [{'yell': [719030, 719031, 719033, 719037]}],
            'phases': [
                {'id': 1, 'health_below': 100, 'label': 'derived',
                 'basis': 'one phase: no thresholds in the tables'},
            ],
            'abilities': [],
            'text_basis': 'Creature2ActionText 1103 (derived), shared by the Zarkhov Medic, Engineer and Crew Chief',
        },
    },
}

KATJA = {
    'id': 'katja',
    'name': 'Katja Zarkhov',
    'objective_id': 4925,
    'creature_id': {'normal': 71037, 'veteran': 71039},
    'role': 'boss',
    'source': 'derived',
    'basis': 'Creature2 71037 \'Katja Zarkhov - W3404 PE781 - PO4925 - Final Boss\'; PublicEventObjective 4925 "Defeat Katja Zarkhov on the Shade\'s Bridge"; veteran 71039',
    'abilities': [
        {'name': 'Turned Ravenous', 'spell4_id': 81706, 'label': 'derived',
         'basis': 'Spell4 81706 "W3404 PE781 - PO4925 - Katja Zarkhov - Turned Ravenous": a 1 s channel, Scale x1.4, Disguise as Creature2 71249 "Ravenous Transform Disguise"; its tooltip text 690850 reads "Katja Zarkhov has turned ravenous, becoming vicious and stronger."'},
        {'name': 'Ravenous Burst', 'spell4_id': 82855, 'label': 'derived',
         'basis': 'Spell4 82855 "Ravenous Burst - Boss Katja Zarkhov Knockback/Disable": 0.5 s cast, circle telegraph T15482 radius 15, ForcedMove (knockback), Knockdown (cc8) 5 s and cc12 5.5 s'},
        {'name': 'Etheric Burst', 'spell4_id': 81986, 'label': 'derived',
         'basis': 'Spell4 81986 "Etheric Burst - Exploding Portal Hazard - Normal" (82773 Veteran): 2.5 s cast, circle telegraph T15351 (1 m) on the portal, Damage, then the portal despawns. It is the "exploding etheric portals" of the medal objective 4942 "Don\'t get hit"'},
    ],
    'script': {
        'label': 'derived (abilities, transformation) / guess (thresholds, cadence)',
        'basis': 'Two phases because the tables have a transformation (Spell4 81706 "Turned Ravenous", Creature2 71249 and the text "has turned ravenous, becoming vicious and stronger"); where it happens is a guess: half health. The exploding portals are the medal hazard; the retail portals came from the ceiling portals of the bridge (Creature2 71881 x9, phase 18) and exploded on the players\' feet, so each burst is a portal spawned on a random player',
        'encounter': {
            'leash_range': 80.0,
            'auto_attack': True,
            'phases': [
                {'id': 1, 'health_below': 100, 'label': 'derived',
                 'basis': 'Katja human: before the transformation'},
                {'id': 2, 'health_below': 50, 'label': 'guess',
                 'basis': 'Turned Ravenous (derived spell, derived text); the health at which she turns is not in any table. Half is the usual midpoint',
                 'on_enter': [
                     {'yell': 690850},
                     {'cast': 81706, 'target': 'self'},
                 ]},
            ],
            'abilities': [
                ability('Etheric Burst', 81986, 8000, 14000, 'random_player', phases=[1], jitter_ms=2000,
                        hazard={'creature': 71132, 'linger_ms': 3300, 'level': 23, 'faction': 218},
                        label='derived (spell, telegraph, cast time) / guess (first cast, repeat, portal creature)',
                        basis='Spell4 81986 cast 2500 ms. The portal creature is Creature2 71132 "Etheric Portal/Void Portal - Small" (the table lists a positional AoE helper creature 4064 instead); cadence 14 s in phase 1 is a guess'),
                ability('Etheric Burst', 81986, 5000, 9000, 'random_player', phases=[2], jitter_ms=1500,
                        hazard={'creature': 71132, 'linger_ms': 3300, 'level': 23, 'faction': 218},
                        label='derived (spell) / guess (cadence)',
                        basis='faster in the ravenous phase ("vicious and stronger"): a guess'),
                ability('Ravenous Burst', 82855, 6000, 25000, 'self', phases=[2], jitter_ms=3000,
                        label='derived (spell, telegraph, knockdown) / guess (first cast, repeat)',
                        basis='Spell4 82855 has no cooldown; 25 s in the ravenous phase is a guess. Cast on herself: the circle[15] is placed on the caster'),
            ],
        },
    },
}

ENCOUNTERS_EFTE = [KONDOVICH, CREW_CHIEF, KATJA]

# ---------------------------------------------------------------------------------------
# Outpost M-13 (world 1319, level 14)
# ---------------------------------------------------------------------------------------

JH = 'Jabbithole retail combat captures (casts seen on the creature)'
RORGH_DC = 'https://datacube.nexus/#/creatures/4416'
QUEEN_DC = 'https://datacube.nexus/#/creatures/20204'
RORGH_VIDEO = 'https://youtu.be/Apu-KKkyl9w?t=164'

RORGH = {
    'id': 'rorgh',
    'name': '"Ransacker" Rorgh',
    'objective_id': 254,
    'creature_id': {'normal': 23455},
    'role': 'boss',
    'source': 'derived',
    'basis': 'Creature2 23455 \'"Ransacker" Rorgh - Boss - 2H Sword - W1319\' (difficulty 5, race 119 Grund, archetype 11), objective 254',
    'abilities': [
        {'name': 'Double Strike', 'spell4_id': 49350, 'label': 'reference',
         'basis': '%s: %s. Spell4 49350: instant, cooldown 7 s, damage x2.166 and a bleed (via 43759, x0.209 per 2 s for 6 s), three 60 degree ring telegraphs ahead. Retail footage %s' % (JH, RORGH_DC, RORGH_VIDEO)},
        {'name': 'Onslaught', 'spell4_id': 35727, 'label': 'reference',
         'basis': '%s: %s. Spell4 35727: 2.4 s cast, 180 degree 6 m telegraph, four hits x0.574/0.634/0.694/1.026' % (JH, RORGH_DC)},
        {'name': 'Hack and Slash', 'spell4_id': 34131, 'label': 'reference',
         'basis': '%s: %s. Spell4 34131: 2.6 s cast, telegraph shape 7 [1, 10, 8], hits x0.68 and x1.1' % (JH, RORGH_DC)},
        {'name': 'Overpower', 'spell4_id': 49410, 'label': 'reference',
         'basis': '%s: %s. Spell4 49410: 1.1 s cast, range 15, damage x1.969, no telegraph' % (JH, RORGH_DC)},
        {'name': 'Slice', 'spell4_id': 32867, 'label': 'reference',
         'basis': '%s: %s. Spell4 32867: instant melee swing, x0.55 and x0.8' % (JH, RORGH_DC)},
        {'name': 'Slash', 'spell4_id': 32868, 'label': 'reference',
         'basis': '%s: %s. Spell4 32868: instant melee swing, x0.55 and x0.8' % (JH, RORGH_DC)},
    ],
    'script': {
        'label': 'reference (spells) / derived (texts) / guess (order, cadence)',
        'basis': 'No Spell4 row names Rorgh, but the retail captures do: %s lists Hack and Slash, Slice, Bleed (from Double Strike), Onslaught, Overpower, Slash and Double Strike on him (the same kit as the level 14 "Augmented Bladesman", same health and assault power). Retail footage (%s) and screenshots show Onslaught (red half circle, "I aim to break ye in two!") and Double Strike as his opener. His stats match the captures (4813 health, 1135 shield, assault power 288). The tables agree: the four abilities are the "Humanoid 2H Sword (Base - DPS)" kit and Slice/Slash its "Humanoid Shared 2H Sword - Auto-Attack" rows, the weapon of his Creature2 row ("Boss - 2H Sword"). Texts are his Creature2ActionText 44 (derived). The captures give no health thresholds: one phase. The Spell4 "W1319 - Encounter Scaling Buff" 34359 is not applied: what it was applied to is not in the tables' % (RORGH_DC, RORGH_VIDEO),
        'encounter': {
            'leash_range': 50.0,
            'auto_attack': [32867, 32868],
            'on_aggro': [{'yell': [253288, 253289, 253290, 253291]}],
            'on_death': [{'yell': [253292, 253293, 253294, 253295]}],
            'phases': [
                {'id': 1, 'health_below': 100, 'label': 'guess',
                 'basis': 'the captures show no phase change; all abilities from the pull'},
            ],
            'abilities': [
                ability('Double Strike', 49350, 2000, 12000, 'target', jitter_ms=1000,
                        label='reference (spell, opener) / guess (cadence)',
                        basis='a retail screenshot shows it as his first cast; cooldown 7 s (Spell4 49350), 12 s keeps room for the casts'),
                ability('Onslaught', 35727, 6000, 16000, 'target', jitter_ms=2000,
                        label='reference (spell) / guess (cadence)', basis='Spell4 35727 has no cooldown; 16 s is a guess'),
                ability('Hack and Slash', 34131, 11000, 16000, 'target', jitter_ms=2000,
                        label='reference (spell) / guess (cadence)', basis='Spell4 34131 has no cooldown; 16 s is a guess'),
                ability('Overpower', 49410, 15000, 20000, 'target', jitter_ms=2000,
                        label='reference (spell) / guess (cadence)', basis='Spell4 49410 has no cooldown; 20 s is a guess'),
            ],
            'text_basis': 'Creature2ActionText 44 (derived): 100% chance per line in the table, so he always speaks',
        },
    },
}

HIVE_QUEEN = {
    'id': 'hive_queen',
    'name': 'Hive Queen',
    'objective_id': 257,
    'creature_id': {'normal': 23513, 'veteran': 69078},
    'role': 'boss',
    'source': 'derived',
    'basis': 'Creature2 23513 \'Hive Queen - Standard - W1319 Shiphand\' (difficulty 5, race 203 = the Skug Queen model, archetype 31), objective 257; the veteran row 69078',
    'abilities': [
        {'name': 'Creeping Poison', 'spell4_id': 53868, 'label': 'reference',
         'basis': '%s: %s. Spell4 53868: instant, range 30, damage over time x0.209 per 2 s for 10 s' % (JH, QUEEN_DC)},
        {'name': 'Sticky Spit', 'spell4_id': 53425, 'label': 'reference',
         'basis': '%s: %s. Spell4 53425: 2.7 s cast, rectangle telegraph shape 7 [5, 20, 18.5], damage x3.465' % (JH, QUEEN_DC)},
        {'name': 'Royal Offense', 'spell4_id': 53424, 'label': 'reference',
         'basis': '%s: %s and https://datacube.nexus/#/creatures/4440 (Datacube spell 6922). Spell4 53424 "Skug Queen (Base - DPS) - Royal Offense": 4.4 s cast, a 90 degree cone telegraph 3 to 15 m (TelegraphDamage 7534, shape 4 [3, 15, 90]), damage x1.208 and x2.678 and the Creeping Poison damage over time (53868)' % (JH, QUEEN_DC)},
    ],
    'script': {
        'label': 'reference (spells) / guess (cadence)',
        'basis': 'No Spell4 row names the Hive Queen, but the retail captures do: %s and https://datacube.nexus/#/creatures/4440 list Creeping Poison, Sticky Spit and Royal Offense on her (level 14, 10489 health). Sticky Spit and Royal Offense are "Skug Queen (Base - DPS)" rows, her model. She calls no adds (retail, a community tester), so there is one phase' % QUEEN_DC,
        'encounter': {
            'leash_range': 60.0,
            'auto_attack': True,
            'tuning': {'normal': {'health': 10489}},
            'tuning_basis': 'reference: the retail captures (%s) saw her at level 14 with 10489 health; the creature formula gives 15528. The veteran row has no capture' % QUEEN_DC,
            'phases': [
                {'id': 1, 'health_below': 100, 'label': 'guess', 'basis': 'Creeping Poison, Sticky Spit and Royal Offense from the pull; no adds (retail, a community tester)'},
            ],
            'abilities': [
                ability('Creeping Poison', 53868, 4000, 14000, 'random_player', jitter_ms=2000,
                        label='reference (spell) / guess (cadence, target)',
                        basis='Spell4 53868 reaches 30 m; a 10 s poison every 14 s, on any player, is a guess'),
                ability('Sticky Spit', 53425, 9000, 15000, 'target', jitter_ms=2000,
                        label='reference (spell) / guess (cadence)', basis='Spell4 53425 has no cooldown; 15 s is a guess'),
                ability('Royal Offense', 53424, 14000, 20000, 'target', jitter_ms=2000,
                        label='reference (spell) / guess (cadence)',
                        basis='Spell4 53424 has no cooldown (4.4 s cast, a cone in front of her); every 20 s, at her target, is a guess'),
            ],
        },
    },
}

ENCOUNTERS_M13 = [RORGH, HIVE_QUEEN]


def _sources():
    """The instance schema wants `source` (derived/reference/guess) on each listed ability;
    the longer `label` stays on the script's own abilities."""
    for e in ENCOUNTERS_EFTE + ENCOUNTERS_M13:
        for a in e['abilities']:
            label = a.pop('label')
            a['source'] = label if label in ('derived', 'reference') else 'guess'


_sources()


def patch_efte():
    path = os.path.join(DATA, 'instances', 'evil-from-the-ether.json')
    doc = json.load(open(path))
    doc['encounters'] = ENCOUNTERS_EFTE
    notes = [n for n in doc.get('notes', []) if not n.startswith('Encounter scripts')]
    notes.append('Encounter scripts (script blocks of the encounters): tools/research/expedition_encounters.py, docs/research/2026-10-11-matching.md "Boss encounters".')
    doc['notes'] = notes
    json.dump(canonicalise(doc), open(path, 'w'), indent=1, ensure_ascii=False)
    print('patched evil-from-the-ether.json: %d encounters' % len(doc['encounters']))


def patch_m13():
    """Outpost M-13's encounters in place (expedition_definitions.py writes the whole
    document but needs the client tables; this swaps only the encounters)."""
    path = os.path.join(DATA, 'instances', 'outpost-m-13.json')
    doc = json.load(open(path))
    doc['encounters'] = ENCOUNTERS_M13
    json.dump(canonicalise(doc), open(path, 'w'), indent=1, ensure_ascii=False)
    print('patched outpost-m-13.json: %d encounters' % len(doc['encounters']))


if __name__ == '__main__':
    import sys
    if sys.argv[1:] == ['m13']:
        patch_m13()
    else:
        patch_efte()
        patch_m13()
