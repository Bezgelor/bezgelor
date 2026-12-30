#!/usr/bin/env python3
"""The plugs of a warplot battle: `apps/bezgelor_data/priv/data/warplot_battle_plugs.json`.

A warplot plug is a HousingPlugItem; what stands on its plot during a battle is not in that table. This tool joins the
client's own names and texts:

  * the **structure unit**, the unit whose health is the plug's: Creature2 "Warplot Plug - <family> Structure Unit -
    Base" and its variants 1 to 4, which follow the plugs of the family in their order (Basic, Reinforced, Secure,
    then Skilled and Expert, or Charged and Energized);
  * the **guards**: how many stand at a large plug and how many go out, from the two numbers in the plug's
    tooltip (text 511549 for the Warbot Factory), and which creatures they are, Red's
    and Blue's, from their Creature2 rows;
  * the **objectives** that ask the other team to destroy it: PublicEventObjective rows of the battle's sub events,
    two for a large or small plug (one for each side of the base), one for the others.

The file holds ids and numbers only, no client text. Run it again after a change here:

    python3 -I tools/warplots/battle_data.py [--client-db DIR] [--data DIR] [--check]

`--client-db` is the folder of the unpacked tables (`extract_all.py --keep-unpacked`), `--data` the extracted tables
with `texts.json`. `--check` exits 1 when the committed file would change.
"""
import argparse
import json
import os
import re
import sys

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / 'tools' / 'tbl_extractor'))
OUT = ROOT / 'apps' / 'bezgelor_data' / 'priv' / 'data' / 'warplot_battle_plugs.json'
DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')

# HousingPlotType: 47 travel, 49 large, 50 small, 51 super weapon, 53 boss summoner.
KINDS = {47: 'travel', 49: 'large', 50: 'small', 51: 'super', 53: 'boss'}

# family: (the plug's name before its colon, the structure unit's name in Creature2, Red's guards, Blue's guards,
# the objectives of Blue's plug, those of Red's). A family's first guard is the one a tooltip counts; the others
# take turns with it (the names of the rows pair them).
FAMILIES = {
    'warbot': ('Warbot Factory', 'Bot Factory: Warbot', [36416], [36474], (1507, 1509), (1508, 1510)),
    'aggressorbot': ('Aggressorbot Factory', 'Aggressorbot Factory', [37286], [37796], (1520, 1522), (1521, 1523)),
    'battlebot': ('Battlebot Factory', 'Battlebot Factory', [48428], [48429], (1788, 1790), (1789, 1791)),
    'rescue_squad': ('Rescue Squad Station', 'Rescue Squad Station', [52976], [53359], (2213, 2215), (2214, 2216)),
    'chompacabra': ('Chompacabra Creature Pen', 'Chompacabra Pen', [50341], [50342], (2184, 2186), (2185, 2187)),
    'pumera': ('Pumera Pen', 'Pumera Pen', [50343], [50344], (2180, 2182), (2181, 2183)),
    'frizlet': ('Frizlet Pen', 'Frizlet Pen', [50671], [50672], (2025, 2027), (2026, 2028)),
    'moodie': ('Moodie Pen', 'Moodie Pen', [50658, 50660], [50661, 50662], (2269, 2270), (2271, 2272)),
    'osun': ('Osun Encampment', 'Osun Encampment', [50673], [50674], (2254, 2255), (2256, 2257)),
    'swordmaiden': ('Swordmaiden Encampment', 'Swordmaiden Encampment', [51492], [51493], (2258, 2259), (2260, 2261)),
    'nuclear': ('Nuclear Plant', 'Nuclear Plant', [], [], (2013, 2015), (2014, 2016)),
    'gas': ('Gas Processing Plant', 'Gas Factory', [], [], (2017, 2019), (2018, 2020)),
    'furnace': ('Furnace', 'Furnace', [], [], (2021, 2023), (2022, 2024)),
    'silo': ('Silo', 'Silo', [], [], (1341, 1511), (1342, 1512)),
    'comm_tower': ('Communications Tower', 'Communications Tower', [53483, 53486], [53485, 53487], (1348, 1516), (1349, 1517)),
    'watchtower': ('Watchtower', 'Watchtower', [53422, 53418], [53444, 53443], (1350, 1518), (1351, 1519)),
    'bunker': ('Bunker', 'Bunker', [53502, 53500], [53503, 53501], (1792, 1794), (1793, 1795)),
    'refinery': ('Refinery', 'Refinery', [], [], (1810, 1812), (1811, 1813)),
    'research': ('Military Research Center', 'Military Research Center', [53526, 53523], [53527, 53524], (1621, 1623), (1622, 1624)),
    'orbital_laser': ('Orbital Laser', 'Orbital Laser', [], [], (1219,), (1220,)),
    'rocket_launcher': ('Multiple Rocket Launcher', 'Multiple Rocket Launcher', [], [], (2200,), (2201,)),
    'attack_ship': ('Attack Ship Center', 'Attack Ship', [], [], (2217,), (2218,)),
    'eldan_beacon': ('Eldan Beacon', 'Eldan Beacon', [], [], (2221,), (2222,)),
    'boss_summoner': ('Boss Summoner', 'Boss Summoner', [], [], (1981,), (1982,)),
    'teleport_center': ('Teleport Center', 'Teleport Center', [], [], (1315,), (1316,)),
    'respawn_terminal': ('Respawn Terminal', 'Respawn Terminal', [], [], (1331,), (1332,)),
    'deployment_station': ('Deployment Station', 'Deployment Station', [], [], (2122,), (2123,)),
    'intraplot_transport': ('Intraplot Transport Center', 'Interplot Transport', [], [], (1580,), (1581,)),
}

# The buff a small plug gives its team while it works, by tier: the Spell4 rows whose descriptions name the plug.
BUFFS = {
    'silo': [41480, 43974, 43975],
    'comm_tower': [41485, 44049, 44050],
    'watchtower': [41486, 44065, 44066],
    'bunker': [46793, 46794, 46795],
    'refinery': [46819, 46828, 46829],
}

# What does the damage of a super weapon where it strikes: the caster creature (Red, Blue), the spell it casts there
# by tier, and how long it stands. The ability's own spell only marks the ground and pays for it.
STRIKES = {
    'orbital_laser': {'casters': [61444, 61445], 'spells': [71086, 71087, 71088], 'ms': 8000},
    'rocket_launcher': {'casters': [61470, 61471], 'spells': [71117, 71118, 71119], 'ms': 12000},
    # (Its ability's own spell summons the ships, which fire while they stand.)
    'attack_ship': {'casters': [61584, 61585], 'spells': [71237, 71237, 71237], 'ms': 25000, 'every_ms': 1000},
    'eldan_beacon': {'casters': [52945, 52946], 'spells': [56435, 56439, 56440], 'ms': 20000},
}

# The boss of each token (HousingWarplotBossToken): Creature2 "Warplot Boss - <name> - Team 1" and "Team 2".
BOSSES = {
    1: (37795, 45741),   # Stormtalon
    2: (51730, 51740),   # Murderbot
    3: (51935, 51939),   # Kraggar the Earth-Render
    4: (51690, 51693),   # Mordechai Redmoon
    5: (52598, 52599),   # Metal Maw
    6: (53247, 53248),   # Spiritmother Selene
    7: (53825, 53826),   # Forgemaster Trogun
    8: (60057, 60058),   # Avatus
    9: (60269, 60271),   # Dreadphage Ohmna
    10: (67911, 67912),  # Jack Shade
}

BASIS = {
    'structures': 'derived: the names of the Creature2 rows; variant n is taken as the nth plug of the family after Basic',
    'guards': 'derived: the counts are the plug\'s own tooltip; which creature row is Red\'s and which Blue\'s is its '
              'faction (391, 392), and that the rows of a small plug take turns is a guess',
    'objectives': 'derived: the PublicEventObjective rows named after the plug, team 6 for Blue\'s plug and 7 for '
                  'Red\'s; that the first of two is the north side is a guess',
    'buffs': 'derived: the Spell4 rows named after the plug, one for each tier',
    'strikes': 'derived: the Creature2 rows and Spell4 rows named after the weapon; how long a caster stands, '
               'and that an attack ship fires once a second, are guesses',
    'bosses': 'derived: the Creature2 rows named "Warplot Boss", Team 1 of faction 391 and Team 2 of 392, by the token '
              'of that boss',
}


def tables(folder, *names):
    from tbl_extractor import TblExtractor
    return [TblExtractor(os.path.join(folder, n + '.tbl')).extract() for n in names]


def texts(folder):
    with open(os.path.join(folder, 'texts.json')) as f:
        rows = json.load(f)
    rows = rows.get('texts', rows)
    return {int(k): v for k, v in rows.items()} if isinstance(rows, dict) else {r['id']: r['text'] for r in rows}


def build(client_db, data):
    plugs, creatures, objectives = tables(client_db, 'HousingPlugItem', 'Creature2', 'PublicEventObjective')
    text = texts(data)
    creature = {c['ID']: c for c in creatures}
    objective = {o['ID']: o for o in objectives}
    units = {}
    for c in creatures:
        m = re.match(r'Warplot Plug - (?:Structure Unit - )?(.*?)(?: -)?(?: Structure Unit)?'
                     r'(?: - (Base|Var(?:iant)? (\d)))?\s*$', c['description'])
        if m and 'Structure Unit' in c['description']:
            units.setdefault(m.group(1).strip(), {})[int(m.group(3) or 0)] = c['ID']

    families = []
    seen = set()
    for key, (name, unit, red, blue, of_blue, of_red) in FAMILIES.items():
        rows = [p for p in plugs if p['housingPlotTypeId'] in KINDS
                and text.get(p['localizedTextIdName'], '').split(':')[0] == name]
        order = ['Basic', 'Reinforced', 'Secure', 'Skilled', 'Charged', 'Expert', 'Energized']
        rows.sort(key=lambda p: order.index(text[p['localizedTextIdName']].split(': ')[1]))
        if len(rows) != len(units[unit]):
            sys.exit('%s: %d plugs, %d structure units' % (name, len(rows), len(units[unit])))
        for want, ids in ((391, red), (392, blue)):
            for cid in ids:
                if creature[cid]['factionId'] != want:
                    sys.exit('%s: guard %d is of faction %d' % (name, cid, creature[cid]['factionId']))
        for team, ids in ((6, of_blue), (7, of_red)):
            for oid in ids:
                if objective[oid]['publicEventTeamId'] != team:
                    sys.exit('%s: objective %d is of team %d' % (name, oid, objective[oid]['publicEventTeamId']))
        family = {'family': key, 'kind': KINDS[rows[0]['housingPlotTypeId']], 'plugs': []}
        for n, p in enumerate(rows):
            tip = text.get(p.get('localizedTextIdTooltip') or 0, '')
            guards = re.search(r'creates (\d+) guards.*? and (\d+) mobile', tip)
            stationed = int(guards.group(1)) if guards else (len(red) if red else 0)
            family['plugs'].append({'plug': p['ID'], 'structure': units[unit][n], 'stationed': stationed,
                                    'mobile': int(guards.group(2)) if guards else 0})
            seen.add(p['ID'])
        if red:
            family['guards'] = {'red': red, 'blue': blue}
        family['events'] = {'red': objective[of_red[0]]['publicEventId'], 'blue': objective[of_blue[0]]['publicEventId']}
        family['objectives'] = {'red': list(of_red), 'blue': list(of_blue)}
        if key in BUFFS:
            family['buffs'] = BUFFS[key]
        if key in STRIKES:
            family['strike'] = STRIKES[key]
        families.append(family)
    for token, pair in BOSSES.items():
        for want, cid in zip((391, 392), pair):
            if creature[cid]['factionId'] != want or 'warplot boss' not in creature[cid]['description'].lower():
                sys.exit('boss %d of token %d is not a boss of faction %d' % (cid, token, want))
    left = [p['ID'] for p in plugs if p['housingPlotTypeId'] in KINDS and p['ID'] not in seen]
    if left:
        print('without a family: %s' % left, file=sys.stderr)
    return {
        '_comment': 'What each warplot plug puts on its plot in a battle (BezgelorData.Warplots). Generated: change '
                    'tools/warplots/battle_data.py, not this file.',
        'generated_by': 'tools/warplots/battle_data.py',
        'provenance': 'derived',
        'basis': BASIS,
        'families': families,
        'bosses': [{'token': token, 'red': red, 'blue': blue} for token, (red, blue) in BOSSES.items()],
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--client-db', default=os.path.join(os.environ.get('WILDSTAR_DATA') or
                                                        os.path.join(DATA_HOME, 'client-data'), 'DB'))
    ap.add_argument('--data', default=os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(DATA_HOME, 'data'))
    ap.add_argument('--out', default=str(OUT))
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    body = json.dumps(build(args.client_db, args.data), indent=1) + '\n'
    if args.check:
        same = os.path.exists(args.out) and open(args.out).read() == body
        print('up to date' if same else 'stale: run tools/warplots/battle_data.py')
        sys.exit(0 if same else 1)
    with open(args.out, 'w') as f:
        f.write(body)
    print('%d families, %d plugs -> %s' % (len(FAMILIES), body.count('"plug":'), args.out))


if __name__ == '__main__':
    main()
