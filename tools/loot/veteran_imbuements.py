#!/usr/bin/env python3
"""
Which veteran creatures are recorded with pieces above an ordinary creature's item level: `veteran` in
priv/data/loot/imbuements.json.

    python3 -I tools/loot/veteran_imbuements.py --pages DIR [--data DIR] [--check]

The pieces are those of `world` in the same file (tools/loot/imbuement_drops.py) above CAP; each carries an imbuement.
Jabbithole's archived page of a creature in a veteran instance names them among its drops. The creature is found by its
English name in the document of that instance (priv/data/instances), and only where the veteran run has a Creature2 row of
its own: the document names it for that difficulty, or the client's description of the row does ("Veteran"). A row both
difficulties share would give the piece in the normal run too. A page does not say which of several rows of one name it is
of, so each gets the pieces. A name the document does not have is left out and printed, and so is a lone Fodder or
Minion: its kills never give a purple piece, and all of these are purple (BezgelorWorld.Loot.Config, tier `minor`).

--pages  the archived npc pages (NAME-ZONE-veteran@TIME.html)
--data   the extracted client tables (BEZGELOR_DATA_DIR)
"""
import argparse
import collections
import glob
import html
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PRIV = os.path.join(ROOT, 'apps/bezgelor_data/priv/data')
OUT = os.path.join(PRIV, 'loot/imbuements.json')
MINOR = (1, 2)                                # Creature2Difficulty: a lone Fodder, a lone Minion
CAP = 54                                      # BezgelorWorld.Loot.Config item_level_caps, world
# The zone a page names -> the instance's document.
INSTANCES = {
    'Abandoned Space Mine': 'outpost-m-13',
    'Biomatics Chamber': 'fragment-zero',
    'Incubation Complex': 'fragment-zero',
    "Life-Overseer's Creche": 'fragment-zero',
    'Expedition: Salvage Rights': 'infestation',
    'Expedition: Space Madness': 'space-madness',
    'Galactic Observer': 'deep-space-exploration',
    'The Steel Serpent': 'deep-space-exploration',
    'Holding Cells': 'crimelords-of-whitevale',
    'Rage Factory': 'rage-logic',
    'Ruins of Kel Voreth': 'ruins-of-kel-voreth',
    'Sanctuary of the Swordmaiden': 'sanctuary-of-the-swordmaiden',
    'Skullcano Island': 'skullcano',
    'Skullcano: Golden Cave': 'skullcano',
    'Skullcano: Molten Cavern': 'skullcano',
    "Stormtalon's Lair": 'stormtalons-lair',
    'The Gauntlet': 'the-gauntlet',
}


def creatures(data):
    """Creature2 id -> its English name, its description and its Creature2Difficulty."""
    texts = json.load(open(os.path.join(data, 'texts.json'), encoding='utf8'))['texts']
    out = {}
    for path in glob.glob(os.path.join(data, 'creatures_part*.json')):
        d = json.load(open(path, encoding='utf8'))
        for c in d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list)):
            name = re.sub(r'\{[^}]*\}', '', texts.get(str(c['localizedTextIdName'])) or '')
            out[c['ID']] = re.sub(r'\s+', ' ', name).strip(), c.get('description') or '', c['creature2DifficultyId']
    return out


def veterans(document, rows):
    """English name -> the Creature2 ids only the veteran run of a document has."""
    veteran, other = collections.defaultdict(set), set()

    def add(i):
        if i in rows:
            veteran[rows[i][0]].add(i)

    def walk(o):
        if isinstance(o, dict):
            c = o.get('creature_id')
            if isinstance(c, dict):
                for difficulty, i in c.items():
                    if difficulty == 'veteran':
                        add(i)
                    else:
                        other.add(i)
            elif isinstance(c, int):
                if 'veteran' in rows.get(c, ('', '', 0))[1].lower():
                    add(c)
                else:
                    other.add(c)
            for v in o.values():
                walk(v)
        elif isinstance(o, list):
            for v in o:
                walk(v)
    walk(document)
    return {n: ids - other for n, ids in veteran.items() if ids - other}


def recorded(pages, wanted):
    """(zone, English name) -> the item ids of `wanted` its pages name."""
    out = collections.defaultdict(set)
    for path in sorted(glob.glob(os.path.join(pages, '*-veteran@*.html'))):
        page = open(path, encoding='utf8', errors='replace').read()
        items = {int(i) for i in re.findall(r'/items/[a-z0-9-]*?-(\d+)"', page)} & wanted
        if items:
            text = re.sub(r'\s+', ' ', html.unescape(re.sub(r'<[^>]+>', ' ', page)))
            zone = re.search(r'Found in: (.*?) Level: ', text)
            title = html.unescape(re.search(r'<title>(.*?)</title>', page, re.S)[1])
            out[zone[1] if zone else '?', title.split(' : ')[0].strip()] |= items
    return out


def build(pages, data, world):
    wanted = {i['id'] for i in world if i['pl'] > CAP}
    rows, known = creatures(data), {}
    out, missing, minor = collections.defaultdict(set), [], []
    for (zone, name), items in sorted(recorded(pages, wanted).items()):
        document = INSTANCES.get(zone)
        if document and document not in known:
            known[document] = veterans(json.load(open(os.path.join(PRIV, 'instances', document + '.json'), encoding='utf8')), rows)
        ids = known.get(document, {}).get(name)
        if not ids:
            missing.append('%s (%s)' % (name, zone))
            continue
        for i in ids:
            if rows[i][2] in MINOR:
                minor.append('%s (%d)' % (name, i))
            else:
                out[i] |= items
    return {str(i): sorted(out[i]) for i in sorted(out)}, missing, minor


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--pages', required=True)
    ap.add_argument('--data', default=os.environ.get('BEZGELOR_DATA_DIR', os.path.expanduser('~/.local/share/bezgelor/data')))
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args(argv)
    text = open(OUT, encoding='utf8').read()
    old = json.loads(text)
    out, missing, minor = build(args.pages, args.data, old['world'])
    print('%d veteran creatures with %d pieces' % (len(out), len({i for l in out.values() for i in l})))
    print('not in the instance\'s document, or shared with the normal run: %s' % ', '.join(missing))
    print('a lone Fodder or Minion: %s' % ', '.join(minor))
    if args.check:
        if old.get('veteran') != out:
            print('%s is stale: run tools/loot/veteran_imbuements.py' % os.path.relpath(OUT, ROOT), file=sys.stderr)
            return 1
        return 0
    from imbuement_drops import COMMENT, dump
    old.update(veteran=out, _comment=COMMENT)
    open(OUT, 'w', encoding='utf8').write(dump(old))
    return 0


if __name__ == '__main__':
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    sys.exit(main())
