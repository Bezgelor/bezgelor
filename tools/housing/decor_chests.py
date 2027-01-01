#!/usr/bin/env python3
"""What the housing decor chests give when opened (`apps/bezgelor_data/priv/data/decor_chests.json`).

A decor chest is an Item2Type 451 item (Housing Decor Loot Chest). The file also lists the loot bags (Item2Type
449) whose archived page records decor and dyes, the Expedition Supplies, and Elby's Decor Bag, which open the same
way as a grab bag.
The client holds no table of what one contains, so each chest listed here takes its contents from the best
source there is:

  * `reference` - the archived Jabbithole item page's "Contains" table (what its users recorded opening it).
    A set (`open: all`) gives every one of its items on each open: its items are the rows recorded at least half
    as often as the most recorded row; the few rows below that are other loot recorded in the same sessions
    (a healing shot, a crafting pattern). A grab bag (`open: one`) gives one item per open, weighted by how
    often each was recorded; only the rows its tooltip allows are kept (decor or a FABkit).
  * `derived` - a rule over the client tables, said in the entry's `basis`.
  * `guess` - no source lists the contents: what the tooltip says, filled from the closest chest with a source
    or from the client's decor rows the tooltip points at, with the reasoning in the `basis`.

Every item kept is a live Item2 row: a retired one (Item2 `flags` 0x4000) is never given. Every item goes to
the bags, decor too (the player sends it to the crate from there), an AccountItem to the account inventory
(`BezgelorWorld.Crafting.LootBags`; docs/design/designed-values.md, "Decor chests"). A chest with no source is
listed under `refused` with the reason, and stays shut in the game (none is today).

The file carries ids only, no client or page text (a chest's `name_text_id` names it).

    python3 -I tools/housing/decor_chests.py [--fetch] [--out FILE] [--check]

The archived pages are read from the ground-truth cache (`tools/ground_truth/README.md`, outside the
repository); `--fetch` gets the missing ones from the Internet Archive first, politely. `--check` exits 1 when
the committed file would change, and only notes a skip when a page is not cached.
"""
import argparse
import json
import os
import sys

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / 'tools' / 'ground_truth'))
import gt_common as g  # noqa: E402
import jabbithole as jh  # noqa: E402

DATA = ROOT / 'apps' / 'bezgelor_data' / 'priv' / 'data'
OUT = DATA / 'decor_chests.json'
EXTRACTED = Path(os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(g.DATA_HOME, 'data'))

RETIRED = 0x4000
FABKIT_TYPE = 164
CHEST_TYPE = 451

# The chests with an archived Jabbithole item page that has a "Contains" table: (Item2 id, page slug, how it opens).
REFERENCE = [
    (38317, 'feretory-of-fascinating-furnishings-38317', 'one'),
    (41983, 'quaint-furniture-set-41983', 'all'),
    (41984, 'adventurers-furniture-set-41984', 'all'),
]

# The Train Sets: each tooltip names how many train pieces it holds (3, 2 and 2), and the client lists seven train
# decor items just before the three chests, in the chests' order: the plain set's three, then the Dominion's two
# (named Dominion), then the Exile's two (named Exile).
TRAINS = {89005: [88998, 88999, 89000], 89006: [89001, 89002], 89007: [89003, 89004]}
TRAINS_BASIS = ('the tooltip names how many train pieces it holds; the train decor items just before the three '
                'Train Sets (88998-89004) are the plain set\'s three, then two Dominion and two Exile pieces, '
                'in the chests\' order')

# Elby's Decor Bag (Item2Type 449), the reward of "Snowbound Survivors" (quest 10484) at the Arcterra Refugee Camp: its
# tooltip says it holds some random decor from that camp. The client lists six decor items just before it (85938 between
# them is a consumable).
ELBY = {85942: [85935, 85936, 85937, 85939, 85940, 85941]}
ELBY_BASIS = ('the tooltip names random decor from the Arcterra Refugee Camp; the six decor items just before the bag '
              '(85935-85941: a sandwich, two floor mats, three snowpalms) are models the camp\'s plug world draws, but '
              'for the rolled mat; one item per open, each as likely, is our number')

# The Shardspire Canyon FABKit Unlock (Account): its tooltip says it unlocks the Shardspire Canyon FABKit in the
# account inventory, and one AccountItem row holds that FABkit.
ACCOUNT = {86684: 31373}

# Loot bags (Item2Type 449) that give decor and dyes, with an archived Jabbithole item page that has a "Contains"
# table: the Expedition Supplies, which Jabbithole saw under their earlier name, Shiphand Supplies. Each opens as
# a grab bag (one item per open, weighted by its recorded count; how many items one opening gave is not recorded,
# one is our number). Their live decor, FABkits and dyes are kept: the runes and AMPs they also gave are retired.
SUPPLIES = [
    (55396, 'basic-shiphand-supplies-55396'),
    (55397, 'improved-shiphand-supplies-55397'),
    (55398, 'premier-shiphand-supplies-55398'),
]
# A later Item2 row of each, with the same name, quality, power level and empty tooltip: its namesake's list.
SUPPLIES_AGAIN = {92630: 55396, 92631: 55397, 92632: 55398}
LOOT_BAG_TYPE = 449
DYE_TYPE = 332

# The chests no source lists (their archived item pages have no Contains table, or there is no page): guesses.
#
# Grab bags drawn from the Feretory of Fascinating Furnishings' recorded list, the one decor grab bag with a
# list: (chest, different items per open, landscape decor only, basis).
FERETORY = 38317
GRAB_GUESSES = [
    (84809, 1, False, 'its tooltip is the Feretory of Fascinating Furnishings\' (a piece of decor or a FABKit), '
                      'so it draws one item from the Feretory\'s recorded list, with the same weights'),
    (83616, 3, False, 'its tooltip promises a few items for the house: three different items drawn from the Feretory '
                      'of Fascinating Furnishings\' recorded list (the one decor grab bag with a list), with its '
                      'weights; three is our number'),
    (41985, 5, True, 'the Quaint and Adventurer\'s Furniture Sets have the same tooltip and give five decor items '
                     'each; this gives five different outdoor items drawn from the landscape decor (trees, bushes, '
                     'grasses, fencing and the other HousingDecorType landscape types) of the Feretory of '
                     'Fascinating Furnishings\' recorded list, with its weights'),
]
LANDSCAPE = 'EXT - LANDSCAPE'

# The Spring bags: their tooltips name a tea set, fencing and spring flora, or spring decor. Item2 holds one
# block of spring decor (86655-86681): a tea set (86655-86658), garden flowers and flower pots (86659-86670),
# flowering vines and arbors (86671-86676), a white picket fence (86677-86681).
SPRING_TEA = list(range(86655, 86671))
SPRING_FENCE = list(range(86671, 86682))
SPRING_BASIS = ('the tooltip names %s; Item2 holds one block of spring decor (86655-86681): a tea set, garden '
                'flowers and flower pots, flowering vines and arbors, a white picket fence. Which flora goes in '
                'which bag is ours: the ground flora with the tea set, the climbing flora with the fence')
SPRING = [
    (86898, SPRING_TEA, SPRING_BASIS % 'a tea set and spring flora'),
    (86899, SPRING_FENCE, SPRING_BASIS % 'fencing and spring flora'),
    (86905, SPRING_TEA + SPRING_FENCE, SPRING_BASIS % 'a set of spring decor (here the whole block)'),
]

# The chests with no source and no guess: why each stays shut.
REFUSED = {}


def load(name, key):
    with open(EXTRACTED / name, encoding='utf8') as f:
        return json.load(f)[key]


def tables():
    items = {r['id']: r for r in json.load(open(EXTRACTED / 'items.json', encoding='utf8'))['items']}
    decor = {r['ID']: r['housingDecorInfoId'] for r in load('Item2HousingDecor.json', 'item2housingdecor')
             if r.get('housingDecorInfoId')}
    account = load('AccountItem.json', 'accountitem')
    return items, decor, account


def landscape_decor(decor):
    """The Item2 ids whose decor is of a landscape type (HousingDecorType named EXT - LANDSCAPE)."""
    types = {r['ID'] for r in load('HousingDecorType.json', 'housingdecortype') if LANDSCAPE in r.get('luaString', '')}
    info = {r['ID']: r['housingDecorTypeId'] for r in load('HousingDecorInfo.json', 'housingdecorinfo')}
    return {item_id for item_id, decor_id in decor.items() if info.get(decor_id) in types}


def live(items, item_id):
    row = items.get(item_id)
    return row is not None and not row.get('flags', 0) & RETIRED


def allowed(items, decor, item_id, dyes=False):
    """A grab bag's item: live decor or a live FABkit (the Feretory's tooltip: decor or a FABKit), and with
    `dyes` a live dye too (the Expedition Supplies)."""
    kinds = (FABKIT_TYPE, DYE_TYPE) if dyes else (FABKIT_TYPE,)
    return live(items, item_id) and (item_id in decor or items[item_id].get('type_id') in kinds)


def set_contents(rows, items, decor, chest_id):
    """The items a set gives on each open: the rows recorded at least half as often as the most recorded one."""
    rows = [r for r in rows if r['id'] != chest_id]
    top = max(r['recorded'] for r in rows)
    kept = [r for r in rows if 2 * r['recorded'] >= top]
    for r in kept:
        if not (live(items, r['id']) and r['id'] in decor):
            raise SystemExit('set %d: item %d is not live decor' % (chest_id, r['id']))
    return [{'item_id': r['id'], 'count': 1} for r in sorted(kept, key=lambda r: r['id'])], top


def bag_contents(rows, items, decor, chest_id, dyes=False):
    """One item per open, weighted by its recorded count; only live decor and FABkits (and dyes with `dyes`)."""
    kept = [r for r in rows if r['id'] != chest_id and allowed(items, decor, r['id'], dyes)]
    return [{'item_id': r['id'], 'weight': r['recorded']} for r in sorted(kept, key=lambda r: r['id'])]


def page(slug):
    """The latest cached snapshot of an item page: (timestamp, html) or None."""
    d = os.path.join(g.CACHE, 'jabbithole', 'items')
    best = None
    if os.path.isdir(d):
        for f in os.listdir(d):
            if f.startswith(slug + '@') and f.endswith('.html'):
                ts = f[len(slug) + 1:-5]
                if best is None or ts > best[0]:
                    best = (ts, os.path.join(d, f))
    if best is None:
        return None
    with open(best[1], encoding='utf-8', errors='replace') as f:
        return best[0], f.read()


def fetch(slugs):
    """Fetch the latest archived snapshot of each missing page into the cache (one request at a time)."""
    polite = g.Polite(interval=2.0)
    for slug in slugs:
        if page(slug):
            continue
        original = 'www.jabbithole.com/items/' + slug
        status, body, _ = polite.get(g.WAYBACK + '/cdx/search/cdx?url=' + original +
                                     '&output=json&filter=statuscode:200&fl=timestamp,original')
        rows = json.loads(body or b'[]')[1:] if status == 200 and body else []
        if not rows:
            print('no archived snapshot of %s' % slug)
            continue
        ts, orig = rows[-1]
        status, html, _ = polite.get(g.snap_url(ts, orig))
        if status == 200:
            with open(g.cache_path('jabbithole', 'items', '%s@%s.html' % (slug, ts)), 'wb') as f:
                f.write(html)
            print('fetched %s@%s' % (slug, ts))


def build():
    """The document, or None when a reference page is not cached."""
    items, decor, account = tables()
    chests = []

    for chest_id, slug, how in REFERENCE:
        cached = page(slug)
        if cached is None:
            return None
        ts, html = cached
        rows = jh.parse_item_contents(html)
        if not rows:
            raise SystemExit('%s@%s has no Contains table' % (slug, ts))
        of = rows[0]['of']
        source = 'archived Jabbithole item page %s, snapshot %s' % (slug, ts)
        if how == 'all':
            contents, opens = set_contents(rows, items, decor, chest_id)
            basis = ('%s: %d items recorded, each of the %d set items in about %d of them (one per open); '
                     'the %d rows recorded less than half as often are other loot'
                     % (source, of, len(contents), opens, len(rows) - len(contents) - (1 if any(r['id'] == chest_id for r in rows) else 0)))
        else:
            contents = bag_contents(rows, items, decor, chest_id)
            basis = ('%s: one item per open, weighted by its recorded count; the page lists the %d most recorded '
                     'items (%d of %d records); the tooltip names decor or a FABKit, so the %d decor and FABkit '
                     'rows are kept' % (source, len(rows), sum(r['recorded'] for r in rows), of, len(contents)))
        chests.append({'item_id': chest_id, 'open': how, 'contents': contents,
                       'provenance': 'reference', 'basis': basis})

    for bag_id, slug in SUPPLIES:
        cached = page(slug)
        if cached is None:
            return None
        ts, html = cached
        rows = jh.parse_item_contents(html)
        if not rows:
            raise SystemExit('%s@%s has no Contains table' % (slug, ts))
        contents = bag_contents(rows, items, decor, bag_id, dyes=True)
        dyes = sum(1 for c in contents if items[c['item_id']].get('type_id') == DYE_TYPE)
        basis = ('archived Jabbithole item page %s, snapshot %s: one item per open, weighted by its recorded count; '
                 'the page lists the %d most recorded items (%d of %d records); the %d live decor and dye rows are '
                 'kept (%d decor, %d dyes), the retired runes and AMPs left out; how many items one opening gave is '
                 'not recorded, one is our number'
                 % (slug, ts, len(rows), sum(r['recorded'] for r in rows), rows[0]['of'], len(contents),
                    len(contents) - dyes, dyes))
        chests.append({'item_id': bag_id, 'open': 'one', 'contents': contents,
                       'provenance': 'reference', 'basis': basis})

    for bag_id, namesake in SUPPLIES_AGAIN.items():
        same = next(c for c in chests if c['item_id'] == namesake)
        a, b = items[bag_id], items[namesake]
        if any(a.get(k) != b.get(k) for k in ('type_id', 'quality_id', 'power_level', 'tooltip_text_id')):
            raise SystemExit('loot bag %d does not match %d' % (bag_id, namesake))
        chests.append({'item_id': bag_id, 'open': 'one', 'contents': same['contents'], 'provenance': 'derived',
                       'basis': 'a later Item2 row of %d (the same name, quality, power level and empty tooltip): '
                                'its recorded list' % namesake})

    for chest_id, pieces in TRAINS.items():
        for item_id in pieces:
            if not (live(items, item_id) and item_id in decor):
                raise SystemExit('train piece %d is not live decor' % item_id)
        chests.append({'item_id': chest_id, 'open': 'all',
                       'contents': [{'item_id': i, 'count': 1} for i in pieces],
                       'provenance': 'derived', 'basis': TRAINS_BASIS})

    for bag_id, pieces in ELBY.items():
        for item_id in pieces:
            if not (live(items, item_id) and item_id in decor):
                raise SystemExit('camp decor %d is not live decor' % item_id)
        chests.append({'item_id': bag_id, 'open': 'one',
                       'contents': [{'item_id': i, 'weight': 1} for i in pieces],
                       'provenance': 'derived', 'basis': ELBY_BASIS})

    for chest_id, item_id in ACCOUNT.items():
        rows = [r['ID'] for r in account if r.get('item2Id') == item_id]
        if len(rows) != 1 or items.get(item_id, {}).get('type_id') != FABKIT_TYPE:
            raise SystemExit('chest %d: expected one AccountItem row holding FABkit %d, found %s' % (chest_id, item_id, rows))
        chests.append({'item_id': chest_id, 'open': 'all', 'contents': [], 'account_items': rows,
                       'provenance': 'derived',
                       'basis': 'the tooltip unlocks the FABkit %d in the account inventory; AccountItem %d is the one '
                                'row that holds it' % (item_id, rows[0])})

    feretory = next(c['contents'] for c in chests if c['item_id'] == FERETORY)
    outdoor = landscape_decor(decor)
    for chest_id, picks, landscape, basis in GRAB_GUESSES:
        contents = [c for c in feretory if not landscape or c['item_id'] in outdoor]
        if len(contents) < picks:
            raise SystemExit('chest %d: %d items to draw %d from' % (chest_id, len(contents), picks))
        chest = {'item_id': chest_id, 'open': 'one', 'contents': contents, 'provenance': 'guess', 'basis': basis}
        if picks > 1:
            chest['picks'] = picks
        chests.append(chest)

    for chest_id, pieces, basis in SPRING:
        for item_id in pieces:
            if not (live(items, item_id) and item_id in decor):
                raise SystemExit('spring decor %d is not live decor' % item_id)
        chests.append({'item_id': chest_id, 'open': 'all',
                       'contents': [{'item_id': i, 'count': 1} for i in pieces],
                       'provenance': 'guess', 'basis': basis})

    supplies = {i for i, _ in SUPPLIES} | set(SUPPLIES_AGAIN) | set(ELBY)
    for chest_id in list(REFUSED) + [c['item_id'] for c in chests]:
        want = LOOT_BAG_TYPE if chest_id in supplies else CHEST_TYPE
        if items.get(chest_id, {}).get('type_id') != want:
            raise SystemExit('item %d is not of Item2Type %d' % (chest_id, want))
    listed = {c['item_id'] for c in chests} | set(REFUSED)
    missing = sorted(i for i, r in items.items() if r.get('type_id') == CHEST_TYPE and i not in listed)
    if missing:
        raise SystemExit('decor chests neither listed nor refused: %s' % missing)

    # The chest's name as a text id, so a reader (the provenance page) can name it without client text here.
    chests = [dict({'item_id': c['item_id'], 'name_text_id': items[c['item_id']]['name_text_id']}, **c)
              for c in chests]

    return {
        '_comment': ('What each housing decor chest (Item2Type 451), the Expedition Supplies and Elby\'s Decor Bag '
                     '(loot bags of decor and dyes) give: generated by tools/housing/decor_chests.py. '
                     '`open` all gives every item, one gives `picks` (1 when absent) different items, each by '
                     'its weight; the items go to the bags, '
                     '`account_items` to the account inventory. Ids only.'),
        'chests': sorted(chests, key=lambda c: c['item_id']),
        'refused': [{'item_id': i, 'reason': r} for i, r in sorted(REFUSED.items())],
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', default=str(OUT))
    ap.add_argument('--check', action='store_true', help='exit 1 when the committed file would change')
    ap.add_argument('--fetch', action='store_true', help='fetch the missing archived pages first')
    args = ap.parse_args()

    if args.fetch:
        fetch([slug for _, slug, _ in REFERENCE] + [slug for _, slug in SUPPLIES])

    doc = build()
    if doc is None:
        print('archived pages not cached (run with --fetch): %s not checked' % args.out)
        return 0 if args.check else 1

    body = json.dumps(doc, indent=1) + '\n'
    print('%d decor chests open (%d reference, %d derived, %d guess), %d stay shut'
          % (len(doc['chests']), sum(c['provenance'] == 'reference' for c in doc['chests']),
             sum(c['provenance'] == 'derived' for c in doc['chests']),
             sum(c['provenance'] == 'guess' for c in doc['chests']), len(doc['refused'])))

    if args.check:
        current = Path(args.out).read_text(encoding='utf8') if Path(args.out).exists() else None
        if current != body:
            print('%s is stale: re-run tools/housing/decor_chests.py' % args.out)
            return 1
        return 0

    Path(args.out).write_text(body, encoding='utf8')
    return 0


if __name__ == '__main__':
    sys.exit(main())
