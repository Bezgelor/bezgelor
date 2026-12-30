#!/usr/bin/env python3
"""
Where the items that carry an imbuement drop: priv/data/loot/imbuements.json.

    python3 -I tools/loot/imbuement_drops.py --archive DIR [--data DIR] [--out FILE] [--check]
    python3 -I tools/loot/imbuement_drops.py --facts FILE [--data DIR] [--out FILE] [--check]

An imbuement (Item2Imbuement -> ItemImbuement) is a quest that comes with a worn item. The client gives these items no
source (Item2.itemSourceId 0), so the open-world gear pool (source 77, tools/loot/generate_loot_tables.py) left them out.
Jabbithole's archive, read through Datacube (https://datacube.nexus), recorded who dropped them.

--archive  the directory of the Datacube export with items.json.gz (free, not commercial; link the site)
--facts    without the export: jabbithole_drops.json of tools/ground_truth/build_facts.py, the drops of the archived
           Jabbithole creature pages. Adds to `world` the offered items the file does not have yet; nothing else changes
--data     the extracted client tables (BEZGELOR_DATA_DIR)

Only items with an imbuement the server offers are taken (`offered`): every objective a kill, or one of COLLECTING. Two kinds:

  * `world` (more than MAX_BOSSES creatures dropped it; bind on pickup): it joins the gear pool with its own quality and
    required level. The levels of its droppers lie where the pool looks: the median is the required level itself.
  * `bosses` (at most MAX_BOSSES creatures; bind on equip): the list of a rare or world boss. The archive's creature is
    found in Creature2 by its English name, one row only, whose description marks a rare or a world boss. `n` is how often
    the archive recorded the item from it: the weight within the list, not a chance per kill.

With --facts a dropper counts by its English name (a page is of a name, not of a Creature2 row), and an item binds on
pickup when its Item2.bindFlags has BIND_ON_PICKUP_FLAG, which every item `world` got from the export has.

An offered item without such a dropper is counted in `without_source` by quest, unless a quest rewards it
(quest_rewards.json) or a vendor sells it (vendor_stock.json); it is invented nowhere.
"""
import argparse
import collections
import glob
import gzip
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/loot/imbuements.json')
GEAR = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/loot/gear.json')
MAX_BOSSES = 3
BIND_ON_EQUIP, BIND_ON_PICKUP = 1, 2          # as the archive writes `binds_on`
BIND_ON_PICKUP_FLAG = 8                       # Item2.bindFlags
KILL_TYPES = {2, 8, 16}                       # QuestObjectiveType, as BezgelorWorld.Imbuements
# BezgelorWorld.Imbuements.collecting/0: offered though a step collects something.
COLLECTING = {9265, 9276, 9281, 9284, 9285, 9297, 9298, 9300, 9301, 9302, 9303, 9304, 9306, 9312, 9351, 9543, 9544}
BOSS = re.compile(r'\[(rare|wb)\]', re.I)
COMMENT = ('Where items with an imbuement drop (docs/design/designed-values.md, "Loot"). Written by '
           'tools/loot/imbuement_drops.py from the client tables and Jabbithole\'s archive, read through '
           'Datacube (https://datacube.nexus). world: joins the gear pool. bosses: Creature2 id -> its own list, '
           'n = how often the archive recorded the item from it (a weight, not a chance per kill). '
           'veteran (tools/loot/veteran_imbuements.py, from Jabbithole\'s archived pages): Creature2 id of a '
           'veteran instance -> the pieces of world above an ordinary creature\'s item level it was recorded with.')


def table(data, name):
    d = json.load(open(os.path.join(data, name), encoding='utf8'))
    rows = d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list))
    return {r.get('ID', r.get('id')): r for r in rows}


def imbuement_quests(data):
    """item id -> its imbuement quests, in order."""
    rows = table(data, 'ItemImbuement.json')
    out = {}
    for item, link in table(data, 'Item2Imbuement.json').items():
        row = rows.get(link.get('itemImbuementId'), {})
        quests = [row[k] for k in sorted(row) if k.startswith('quest2Id') and row[k]]
        if quests:
            out[item] = quests
    return out


def offered(data, quests):
    """The quests of `quests` the server offers."""
    rows, objectives = table(data, 'quests.json'), table(data, 'quest_objectives.json')

    def is_offered(q):
        if q in COLLECTING:
            return True
        steps = [v for k, v in rows.get(q, {}).items() if re.fullmatch(r'objective\d+', k) and v]
        return bool(steps) and all(objectives.get(o, {}).get('type') in KILL_TYPES for o in steps)
    return {q for q in quests if is_offered(q)}


def had_already(data):
    """The items a quest rewards or a vendor sells."""
    items = {r['objectId'] for r in table(data, 'quest_rewards.json').values() if r.get('quest2RewardTypeId') == 1}
    stock = open(os.path.join(ROOT, 'apps/bezgelor_data/priv/data/vendor_stock.json'), encoding='utf8').read()

    def walk(o):
        if isinstance(o, dict):
            if isinstance(o.get('item_id'), int):
                items.add(o['item_id'])
            for v in o.values():
                walk(v)
        elif isinstance(o, list):
            for v in o:
                walk(v)
    walk(json.loads(stock))
    return items


def boss_rows(data):
    """English name -> the Creature2 rows of a rare or a world boss."""
    texts = json.load(open(os.path.join(data, 'texts.json'), encoding='utf8'))['texts']
    out = collections.defaultdict(list)
    for path in sorted(glob.glob(os.path.join(data, 'creatures_part*.json'))):
        for cid, c in table(data, os.path.basename(path)).items():
            if BOSS.search(c.get('description') or ''):
                # (a name may carry its plural: "Soultaker{p:Soultaker}")
                name = re.sub(r'\{[^}]*\}', '', texts.get(str(c.get('localizedTextIdName')), '')).strip()
                out[name].append(cid)
    return out


def pool_row(item, i, prof):
    return {'id': item, 'q': i['quality_id'], 'pl': i['power_level'], 'rl': i['required_level'] or i['power_level'],
            'family': i['family_id'], 'category': i['category_id'], 'type': i['type_id'],
            'prof': prof.get(i['category_id'], 0), 'class': i['class_required'], 'faction': i['faction_required']}


def proficiencies():
    return {g['category']: g['prof'] for g in json.load(open(GEAR))['items']}


def in_order(world):
    return sorted(world, key=lambda g: (g['rl'], g['q'], g['id']))


def add_recorded(out, facts, data):
    """`out` with the offered items the archived creature pages name and it does not have."""
    ours, prof, quests = table(data, 'items.json'), proficiencies(), imbuement_quests(data)
    good = offered(data, {q for qs in quests.values() for q in qs})
    texts = json.load(open(os.path.join(data, 'texts.json'), encoding='utf8'))['texts']
    names = {cid: re.sub(r'\{[^}]*\}', '', texts.get(str(c.get('localizedTextIdName'))) or '').strip()
             for path in glob.glob(os.path.join(data, 'creatures_part*.json'))
             for cid, c in table(data, os.path.basename(path)).items()}
    droppers = collections.defaultdict(set)
    for cid, fact in json.load(open(facts, encoding='utf8'))['creatures'].items():
        for item, _count in fact['drops']['value']['items']:
            droppers[item].add(names.get(int(cid)) or cid)
    have = {g['id'] for g in out['world']} | {g['id'] for b in out['bosses'].values() for g in b['items']}
    new = [i for i in sorted(quests) if i not in have and i in ours and good & set(quests[i])
           and len(droppers[i]) > MAX_BOSSES and ours[i]['bind_flags'] & BIND_ON_PICKUP_FLAG]
    print('added: %s' % (', '.join('%d (%d droppers)' % (i, len(droppers[i])) for i in new) or 'none'))
    return dict(out, world=in_order(out['world'] + [pool_row(i, ours[i], prof) for i in new]))


def build(archive, data):
    items = json.load(gzip.open(os.path.join(archive, 'items.json.gz')))
    ours = table(data, 'items.json')
    prof = proficiencies()
    quests = imbuement_quests(data)
    good = offered(data, {q for qs in quests.values() for q in qs})
    names, had = boss_rows(data), had_already(data)
    world, bosses, missing, unmatched = [], collections.defaultdict(dict), collections.Counter(), collections.Counter()
    for item in sorted(quests):
        mine = [q for q in quests[item] if q in good]
        if not mine or item not in ours:
            continue
        seen, i = items.get(str(item)) or {}, ours[item]
        droppers = seen.get('drops') or []
        if not droppers:
            missing[mine[0]] += item not in had
            continue
        row = pool_row(item, i, prof)
        if seen.get('dropsN', len(droppers)) > MAX_BOSSES and seen.get('binds_on') == BIND_ON_PICKUP:
            world.append(row)
            continue
        placed = False
        for d in droppers:
            found = names.get(d['n'], [])
            if len(found) == 1:
                was = bosses[found[0]].setdefault(item, dict(row, n=0))
                was['n'] += d.get('c', 1)
                bosses[found[0]].setdefault('pages', set()).add(d['id'])
                placed = True
            else:
                unmatched[d['n']] += 1
        if not placed:
            missing[mine[0]] += item not in had
    out = {
        '_comment': COMMENT,
        'world': in_order(world),
        'bosses': {str(c): {'pages': sorted(l['pages']),
                            'items': sorted((v for k, v in l.items() if k != 'pages'), key=lambda g: (-g['n'], g['id']))}
                   for c, l in sorted(bosses.items())},
        'without_source': {str(q): n for q, n in sorted(missing.items()) if n},
    }
    return out, unmatched


def dump(out):
    """One item a line."""
    line = lambda r: json.dumps(r, separators=(',', ':'), ensure_ascii=False)
    s = '{\n "_comment": %s,\n "world": [\n  %s\n ],\n "bosses": {\n' % (json.dumps(out['_comment']), ',\n  '.join(map(line, out['world'])))
    s += ',\n'.join('  "%s": {"pages": %s, "items": [\n   %s\n  ]}' % (c, line(b['pages']), ',\n   '.join(map(line, b['items'])))
                    for c, b in out['bosses'].items())
    s += '\n },\n'
    if out.get('veteran'):
        s += ' "veteran": {\n%s\n },\n' % ',\n'.join('  "%s": %s' % (c, line(items)) for c, items in out['veteran'].items())
    return s + ' "without_source": %s\n}\n' % line(out['without_source'])


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument('--archive')
    src.add_argument('--facts')
    ap.add_argument('--data', default=os.environ.get('BEZGELOR_DATA_DIR', os.path.expanduser('~/.local/share/bezgelor/data')))
    ap.add_argument('--out', default=OUT)
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args(argv)
    if args.facts:
        out, unmatched = add_recorded(json.load(open(args.out, encoding='utf8')), args.facts, args.data), {}
    else:
        out, unmatched = build(args.archive, args.data)
    if os.path.exists(args.out):  # (tools/loot/veteran_imbuements.py writes this part)
        out['veteran'] = json.load(open(args.out, encoding='utf8')).get('veteran')
    text = dump(out)
    print('world %d, bosses %d with %d items, offered items without a source: %s'
          % (len(out['world']), len(out['bosses']), sum(len(b['items']) for b in out['bosses'].values()), out['without_source']))
    if args.archive:
        print('droppers not found as one rare or world boss:', dict(unmatched))
    if args.check:
        if not os.path.exists(args.out) or open(args.out, encoding='utf8').read() != text:
            print('%s is stale: run tools/loot/imbuement_drops.py' % os.path.relpath(args.out, ROOT), file=sys.stderr)
            return 1
        return 0
    open(args.out, 'w', encoding='utf8').write(text)
    return 0


if __name__ == '__main__':
    sys.exit(main())
