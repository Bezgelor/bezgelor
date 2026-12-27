#!/usr/bin/env python3
"""How each housing decor can be had on this server, and why the rest cannot (HousingDecorInfo, 3,248 rows).

A decor is had in two ways: bought in the house itself (the client's decor vendor, a HousingDecorInfo row), or as
an item that goes to the crate (Item2 `housingDecorInfoId`). This tool follows every way the server hands an item
over and gives each decor one of five groups:

  * `had`      - at least one source works today. `sources` names them all;
  * `missing`  - no source works, and a source is known (a price the client gives a vendor, a bag or an account
                 item that holds it, a list another source records): `evidence` names it;
  * `unknown`  - no source works and none is known;
  * `waiting`  - its source is known and written down, and the content that hands it out is not played here yet
                 (`WAITS`): it moves to `had` by itself on the day the code gives that bag;
  * `withheld` - it must not be given: `reason` says why (see `withheld/2`).

What counts as a source that works:

  * `house_vendor`  - the client's decor vendor lists a row whose `flags` lack 0x1 and whose unlock prerequisite is not
                      4294967295 (never). A row's own prerequisite (an achievement, a tale, a live event) is named, not
                      judged. A roof, an entryway or a door (HousingDecorType 1 to 3) is a Remodel choice of the same list;
  * `vendor`        - an NPC vendor's list (entity_vendors, vendor_stock, designed_vendor_stock), if the vendor stands
                      somewhere (a spawn, a live event's or a home plug's unit);
  * `store`         - an offer of the in-game store holds an AccountItem with the item;
  * `craft`         - a schematic that can be learned (with its tier, from an achievement, from a spell, or found as the
                      variant of one that can) makes it;
  * `quest`, `path`, `track`, `daily` - Quest2Reward, PathReward, RewardTrackRewards, DailyLoginReward;
  * `chest`         - decor_chests.json, decor_finds.json: a chest that holds it and that can itself be had;
  * `world`, `boss`, `event`, `challenge`, `match` - decor_finds.json: the open world's creatures, a boss, the end chest
                      of an adventure, dungeon or raid, a challenge, a battleground or arena;
  * `account`       - an account item the server gives every account (the Boom-Box, once a day);
  * `reputation`    - decor_vendors.json: a reputation vendor, at a standing with its zone;
  * `holiday`       - decor_vendors.json: a holiday's vendor, while the holiday is on.

plug_sources.py follows the same ways for the FABkits of the home's plugs and the items that unlock remodel options.

An item whose Item2 `flags` have 0x4000 is retired (the client shows it as a Malfunctioning Item) and is no source.

    python3 -I tools/housing/decor_sources.py                    the count, by group and by kind of source
    python3 -I tools/housing/decor_sources.py --list missing     one line a decor (id, items, name, why)
    python3 -I tools/housing/decor_sources.py --decor 1234       everything known of one decor
    python3 -I tools/housing/decor_sources.py --json FILE        the whole result, ids only
    python3 -I tools/housing/decor_sources.py --check            exit 1 when a decor has neither a source nor a reason,
                                                                 or when COUNTS is not the count

The client tables come from BEZGELOR_DATA_DIR (tools/extract), our data from priv/data.
"""
import argparse
import collections
import glob
import json
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PRIV = ROOT / 'apps/bezgelor_data/priv/data'
WORLD_LIB = ROOT / 'apps/bezgelor_world/lib'
EXTRACTED = Path(os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(
    os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor', 'data'))

GROUPS = ('had', 'missing', 'unknown', 'waiting', 'withheld')
# The count today (`--check`). A change that gives or takes decor changes it here; `waiting` counts as had, so that an
# expedition that starts to give its bag changes nothing.
COUNTS = {'had': 2976, 'missing': 0, 'unknown': 0, 'withheld': 272}
HIDDEN = 0x1           # HousingDecorInfo.flags: not in the client's decor vendor
RETIRED = 0x4000       # Item2.flags: the client shows a Malfunctioning Item
NEVER = 0xFFFFFFFF     # a prerequisite no player meets
CURRENCIES = {1: 'credits', 2: 'renown', 3: 'elder gems', 5: 'prestige', 6: 'shade silver', 7: 'glory', 9: 'cold cash'}
# The client's Item2 blocks of decor made for one theme (first item, last item), told by their names and neighbours. The
# holidays the server runs, those it has no units, goods or dates for, and the Arcterra decor of the 2016 updates.
# (49084 and 49715, in the blocks of Shade's Eve 2014, are the FABkits of its two plugs; the second costs its money.)
HOLIDAYS = {'shades_eve': ((49037, 49045), (49084, 49084), (49115, 49117), (49290, 49292), (49715, 49715),
                           (83698, 83710)),
            'winterfest': ((50455, 50455), (85247, 85247), (92056, 92058), (92094, 92099))}
PARTIES = {'parties': ((73707, 73714), (83696, 83696), (86062, 86062), (86135, 86138), (86219, 86219), (86241, 86242),
                       (86640, 86654), (90022, 90022), (90470, 90470), (92514, 92525), (92801, 92818))}
# (83763, 85820 and 85867 are FABkits, 86389 to 86391 and 86459 unlock skies and music, named for Arcterra as well. The
# FABkit of the Arcterra trader's own plug, 85780, is not listed: she cannot sell it, as she stands on that plug.)
ARCTERRA = {'arcterra': ((83763, 83763), (84951, 85093), (85572, 85720), (85820, 85820), (85867, 85867),
                         (86389, 86391), (86459, 86459), (92160, 92160))}
# The bags an expedition's end gives by its medal (BezgelorWorld.Loot.DecorFinds), and the reward bags of the housing
# expeditions, each given once its expedition is played (BezgelorWorld.Housing.Expeditions names the bag).
EXPEDITION_SUPPLIES = (55396, 55397, 55398)
BOOM_BOX = 44359       # the account item every account is given once a day (BezgelorWorld.Rewards.BoomBox)
WAITS = {31476, 31477, 31478, 31444, 44951, 44952, 49430}
# Files that name vendors or creatures without placing one.
NO_SPAWNS = {'npc_vendors.json', 'vendor_stock.json', 'designed_vendor_stock.json', 'creature_abilities.json',
             'creature_respawns.json', 'guess_index.json', 'entity_vendors.json', 'decor_finds.json',
             'decor_vendors.json'}


def rows(name, base=EXTRACTED):
    """The rows of a table's JSON, whatever key holds them."""
    with open(Path(base) / (name + '.json'), encoding='utf8') as f:
        document = json.load(f)
    if isinstance(document, list):
        return document
    return next(v for v in document.values() if isinstance(v, (list, dict)))


def clean(text):
    return re.sub(r'\{[a-z]:[^}]*\}', '', text or '').strip()


class Data:
    """Every table the sources are read from, once. `planned=False` leaves out decor_finds.json and decor_vendors.json
    (what decor_plan.py starts from)."""

    def __init__(self, planned=True):
        self.texts = rows('texts')
        self.decor = {d['ID']: d for d in rows('HousingDecorInfo')}
        self.items = {i['id']: i for i in rows('items')}
        self.decor_of = {r['ID']: r['housingDecorInfoId'] for r in rows('Item2HousingDecor') if r['ID'] in self.items}
        self.items_of = collections.defaultdict(list)
        for item, decor in sorted(self.decor_of.items()):
            self.items_of[decor].append(item)
        self.account = {a['ID']: a for a in rows('AccountItem')}
        self.prices = {r['ID']: r for r in rows('Item2VendorPrice')}
        self.chests = {c['item_id']: c for c in json.loads((PRIV / 'decor_chests.json').read_text(encoding='utf8'))['chests']}
        self.standing = standing_creatures()
        self.given_bags = given_bags()
        self.finds, self.decor_vendors = {}, {'vendors': []}
        if planned:
            self.finds = json.loads((PRIV / 'decor_finds.json').read_text(encoding='utf8'))
            self.decor_vendors = json.loads((PRIV / 'decor_vendors.json').read_text(encoding='utf8'))

    def text(self, text_id):
        return clean(self.texts.get(str(text_id or 0), ''))

    def item_name(self, item):
        return self.text(self.items[item]['name_text_id']) if item in self.items else ''

    def decor_name(self, decor):
        return self.text(self.decor[decor]['localizedTextIdName'])

    def live(self, item):
        return item in self.items and not self.items[item]['flags'] & RETIRED

    def live_items(self, decor):
        return [i for i in self.items_of[decor] if self.live(i)]


def standing_creatures():
    """The Creature2 ids something places: a spawn file, an instance, a live event, a home's plug, a script."""
    found = set()
    for path in glob.glob(str(PRIV / '**/*.json'), recursive=True):
        if os.path.basename(path) in NO_SPAWNS:
            continue
        with open(path, encoding='utf8') as f:
            found |= {int(x) for x in re.findall(r'"creature_id": ?(\d+)', f.read())}
    for path in glob.glob(str(WORLD_LIB / 'bezgelor_world/housing/*.ex')):
        with open(path, encoding='utf8') as f:
            found |= {int(x.replace('_', '')) for x in re.findall(r'\b\d{2}_?\d{3}\b', f.read())}
    return found


def given_bags():
    """The housing expeditions' reward bags that the code hands out."""
    path = WORLD_LIB / 'bezgelor_world/housing/expeditions.ex'
    text = path.read_text(encoding='utf8') if path.exists() else ''
    return {bag for bag in WAITS if re.search(r'\b%d_?%03d\b' % divmod(bag, 1000), text)}


def block_of(item, blocks):
    """The name of the block an item is in, or None."""
    return next((name for name, spans in blocks.items() if any(a <= item <= b for a, b in spans)), None)


# -- the ways an item is handed over ------------------------------------------------------------

def vendor_goods(data):
    """item -> [(creature, provenance)] over the vendors that stand somewhere, and the same for those that do not."""
    lists = collections.defaultdict(dict)
    for record in rows('vendor_stock', PRIV):
        for item in record['items']:
            lists[record['creature_id']][item['item_id']] = record.get('provenance', '')
    for record in json.loads((PRIV / 'designed_vendor_stock.json').read_text(encoding='utf8'))['additions']:
        for item in record['item_ids']:
            lists[record['creature_id']][item] = record.get('provenance', '')
    stands, absent = collections.defaultdict(list), collections.defaultdict(list)
    for creature, goods in lists.items():
        for item, provenance in goods.items():
            (stands if creature in data.standing else absent)[item].append((creature, provenance))
    return stands, absent


def store_goods(data):
    """item -> the names of the store offers that hold it."""
    catalog = json.loads((PRIV / 'store_catalog.json').read_text(encoding='utf8'))
    out = collections.defaultdict(list)
    for group in catalog['groups']:
        for offer in group['offers']:
            for account_item, _count in offer['items']:
                item = data.account.get(account_item, {}).get('item2Id')
                if item:
                    out[item].append(offer['name'] or group['name'])
    return out


def crafted(data):
    """item -> how its schematic is learned."""
    schematics = {r['ID']: r for r in rows('TradeskillSchematic2')}
    achievements = {a.get('ID', a.get('id')) for a in rows('achievements')}
    taught = {r['tradeSkillSchematicId0%d' % k] for r in rows('TradeskillAchievementReward') for k in range(8)
              if r['achievementId'] in achievements}

    def learned(row, seen=()):
        if row['flags'] & 0x1:
            return 'with its tier'
        if row['ID'] in taught:
            return 'an achievement'
        if row['taughtBySpell']:
            return 'a recipe'
        parent = schematics.get(row['tradeskillSchematic2IdParent'])
        if parent and row['ID'] not in seen and learned(parent, seen + (row['ID'],)):
            return 'a variant'
        return None

    out = {}
    for row in schematics.values():
        how = learned(row)
        if how:
            for key in ('item2IdOutput', 'item2IdOutputCrit'):
                if row.get(key):
                    out.setdefault(row[key], how)
    return out


def handed(data):
    """item -> [(kind, detail)] of the rewards tables."""
    out = collections.defaultdict(list)
    quests = {q.get('ID', q.get('id')) for q in rows('quests')}
    for r in rows('quest_rewards'):
        if r['quest2RewardTypeId'] == 1 and r['quest2Id'] in quests:
            out[r['objectId']].append(('quest', r['quest2Id']))
    for r in rows('path_rewards'):
        if r['item2Id']:
            out[r['item2Id']].append(('path', r['objectId']))
    for r in rows('RewardTrackRewards'):
        for k in range(3):
            kind, item = r['rewardTrackRewardTypeEnum0%d' % k], r['rewardChoiceId0%d' % k]
            # (1: an account item, as the Cosmic Rewards give)
            item = data.account.get(item, {}).get('item2Id') if kind == 1 else item
            if kind in (0, 1) and item:
                out[item].append(('track', r['rewardTrackId']))
    for r in rows('DailyLoginReward'):
        item = data.account.get(r['rewardObjectValue'], {}).get('item2Id')
        if r['dailyLoginRewardTypeEnum'] == 0 and item:
            out[item].append(('daily', r['loginDay']))
    return out


def found(data):
    """item -> [(kind, detail)] of decor_finds.json, and of decor_vendors.json."""
    out, finds = collections.defaultdict(list), data.finds
    for item, _n in finds.get('world', {}).get('items', []):
        out[item].append(('world', 'the open world'))
    for boss in finds.get('bosses', []):
        for item, _n in boss['items']:
            out[item].append(('boss', boss['name']))
    for event in finds.get('events', []):
        for item, _n in event['items']:
            out[item].append(('event', event['public_event_ids'][0]))
    for challenge in finds.get('challenges', []):
        for item in challenge['items']:
            out[item].append(('challenge', challenge['challenge_id']))
    for item in finds.get('home_challenges', {}).get('items', []):
        out[item].append(('challenge', 'any of a housing plug'))
    for item, _n in finds.get('matches', {}).get('items', []):
        out[item].append(('match', 'a battleground or an arena'))
    kits = finds.get('kits', {})
    for item, _n in kits.get('world', {}).get('items', []):
        out[item].append(('world', 'the open world'))
    for creature in kits.get('creatures', []):
        for item, _n in creature['items']:
            out[item].append(('boss', creature['name']))
    for item, _n in kits.get('matches', {}).get('items', []):
        out[item].append(('match', 'a battleground or an arena'))
    if finds:
        out[BOOM_BOX].append(('account', 'once a day'))
    for vendor in data.decor_vendors['vendors']:
        kind = 'holiday' if vendor.get('event') else 'reputation' if vendor['provenance'] == 'reference' else 'vendor'
        if vendor['creature_id'] in data.standing:
            for good in vendor['goods']:
                out[good['item_id']].append((kind, vendor['creature_id']))
    return out


def sources(data):
    """(item -> {kind: [detail]} that works today, item -> {kind: [detail]} that would, were it reachable)."""
    works = collections.defaultdict(lambda: collections.defaultdict(list))
    blocked = collections.defaultdict(lambda: collections.defaultdict(list))
    stands, absent = vendor_goods(data)
    for item, vendors in stands.items():
        works[item]['vendor'] += [c for c, _ in vendors]
    for item, vendors in absent.items():
        blocked[item]['vendor_not_placed'] += [c for c, _ in vendors]
    for item, offers in store_goods(data).items():
        works[item]['store'] += offers
    for item, how in crafted(data).items():
        works[item]['craft'].append(how)
    for item, ways in handed(data).items():
        for kind, detail in ways:
            works[item][kind].append(detail)
    for item, ways in found(data).items():
        for kind, detail in ways:
            works[item][kind].append(detail)
    # A chest's contents count when the chest itself can be had (no chest holds another, so once is enough).
    contents = {chest: [c['item_id'] for c in entry.get('contents', [])] for chest, entry in data.chests.items()}
    contents.update({c['item_id']: [item for item, _n in c['items']] for c in data.finds.get('chests', [])})
    for chest, items in contents.items():
        reached = chest in works or chest in data.given_bags or (data.finds and chest in EXPEDITION_SUPPLIES)
        kind = 'chest' if reached else 'waits_for' if chest in WAITS else 'chest_not_given'
        for item in items:
            (works if reached else blocked)[item][kind].append(chest)
    return works, blocked


# -- the groups ---------------------------------------------------------------------------------

def withheld(data, decor):
    """Why a decor must not be given, or None: read from the client's rows, one rule each."""
    row, name = data.decor[decor], data.decor_name(decor)
    if not row['flags'] & HIDDEN:
        return 'never unlocked' if row['prerequisiteIdUnlock'] == NEVER and not data.live_items(decor) else None
    if not name:
        return 'no name'
    if re.match(r'PRP_|Placeholder|PH[ _]|\[TEST\]', name):
        return 'a placeholder or a test row'
    if not data.items_of[decor]:
        return 'hidden and never made an item'
    if not data.live_items(decor):
        return 'hidden and only retired items'
    if all(block_of(i, PARTIES) for i in data.live_items(decor)):
        return 'the decor of a party or a holiday the server does not hold'
    if all(re.search(r'\(placeholder\)', data.text(data.items[i]['tooltip_text_id']), re.I) for i in data.live_items(decor)):
        return 'its item is a placeholder'
    return None


def client_evidence(data, decor, blocked):
    """What the client's own tables say of how it was had."""
    found = []
    for item in data.live_items(decor):
        price = data.prices.get(item)
        if price and price['currencyTypeId0'] and price['currencyAmount0']:
            found.append('price: %d %s' % (price['currencyAmount0'],
                                           CURRENCIES.get(price['currencyTypeId0'], price['currencyTypeId0'])))
        for kind, details in blocked[item].items():
            found.append('%s: %s' % (kind, ', '.join(str(d) for d in sorted(set(details))[:6])))
    for account in data.account.values():
        if account['item2Id'] in data.live_items(decor):
            found.append('account item %d' % account['ID'])
    return found


def audit(data):
    """decor -> {'group', 'sources', 'evidence', 'reason'}."""
    works, blocked = sources(data)
    out = {}
    for decor, row in sorted(data.decor.items()):
        had = collections.defaultdict(list)
        if not row['flags'] & HIDDEN and row['prerequisiteIdUnlock'] != NEVER:
            had['house_vendor'].append(row['prerequisiteIdUnlock'])
        for item in data.live_items(decor):
            for kind, details in works.get(item, {}).items():
                had[kind] += details
        evidence = client_evidence(data, decor, blocked)
        reason = withheld(data, decor)
        if not had and not reason and any('waits_for' in blocked.get(i, {}) for i in data.live_items(decor)):
            group, reason = 'waiting', 'in the reward bag of a housing expedition that is not played yet'
        else:
            group = 'had' if had else 'withheld' if reason else 'missing' if evidence else 'unknown'
        out[decor] = {'group': group, 'sources': {k: sorted(set(v), key=str) for k, v in had.items()},
                      'evidence': evidence, 'reason': None if had else reason}
    return out


def counts(result):
    by_group = collections.Counter(r['group'] for r in result.values())
    kinds = collections.Counter(k for r in result.values() for k in r['sources'])
    only = collections.Counter(next(iter(r['sources'])) for r in result.values() if len(r['sources']) == 1)
    reasons = collections.Counter(r['reason'] for r in result.values() if r['group'] in ('waiting', 'withheld'))
    return by_group, kinds, only, reasons


def problems(by_group):
    """What is wrong with a count, one line each: a decor with neither a source nor a reason, or another count than
    COUNTS."""
    found = ['%d decor are %s: give each a source or a reason' % (by_group[g], g) for g in ('missing', 'unknown') if by_group[g]]
    now = {'had': by_group['had'] + by_group['waiting'], **{g: by_group[g] for g in ('missing', 'unknown', 'withheld')}}
    if now != COUNTS:
        found.append('the count is %s and COUNTS says %s' % (now, COUNTS))
    return found


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--list', choices=GROUPS)
    ap.add_argument('--decor', type=int)
    ap.add_argument('--json')
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    data = Data()
    result = audit(data)

    if args.decor:
        print(data.decor_name(args.decor), data.decor[args.decor])
        print('items', [(i, 'live' if data.live(i) else 'retired') for i in data.items_of[args.decor]])
        print(json.dumps(result[args.decor], indent=1))
        return 0
    if args.list:
        for decor, r in result.items():
            if r['group'] == args.list:
                why = r['reason'] or '; '.join(r['evidence']) or ', '.join(sorted(r['sources']))
                print('%d\t%s\t%s\t%s' % (decor, ','.join(map(str, data.live_items(decor))), data.decor_name(decor), why))
        return 0
    if args.json:
        with open(args.json, 'w', encoding='utf8') as f:
            json.dump({str(k): v for k, v in result.items()}, f, indent=0)
        return 0

    by_group, kinds, only, reasons = counts(result)
    print('%d decor' % len(result))
    for group in GROUPS:
        print('  %-9s %5d' % (group, by_group[group]))
    print('by source (a decor may have several; the second number has that one alone)')
    for kind, n in kinds.most_common():
        print('  %-13s %5d %5d' % (kind, n, only[kind]))
    print('waiting and withheld')
    for reason, n in reasons.most_common():
        print('  %-40s %5d' % (reason, n))
    if args.check:
        for line in problems(by_group):
            print('check: ' + line)
        return 1 if problems(by_group) else 0
    return 0


if __name__ == '__main__':
    sys.exit(main())
