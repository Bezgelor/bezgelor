#!/usr/bin/env python3
"""Where the housing decor, the FABkits and the remodel options that nothing handed out come from: writes two data files
the server reads.

  * `decor_finds.json`: what the world gives. Reference and derived, from the loot Jabbithole's contributors recorded in
    the retail game (its database, as Datacube publishes it, https://datacube.nexus):
      - `world`:      the decor that fell from creatures all over the open world;
      - `bosses`:     the decor of a named boss, by the Creature2 ids of the instance it stands in;
      - `events`:     the decor of an adventure's, a dungeon's or a raid's end chest, by the public event that ends it;
      - `challenges`: what the first tier of a housing plug's challenge gave;
      - `matches`:    the decor of the bags a battleground or an arena gave;
      - `chests`:     what a bag holds (the housing expeditions' reward bags, the Techno-Phage Cache, the Boom-Box);
      - `kits`:       the FABkits of a home's plugs, in lists of their own so that the decor's rates stay as they are: of
                      the open world (`world`), of the creatures that had one of their own (`creatures`) and of the bags
                      of a battleground or an arena (`matches`).
    A creature's `ratio` is its recorded decor (or FABkits) for each recorded piece of gear.
  * `decor_vendors.json`: what vendors sell:
      - `reference`: the decor and the FABkits on the recorded lists of the reputation vendors that nothing else gives,
                     with the reputation each asks for. The rest of those lists stays in vendor_stock.json, unserved, as it
                     was;
      - `guess`:     (a good with `account_item`: the client has it as that account item too, the sign of the store or a
                     promotion) our general rule for the decor, the FABkits and the items that unlock a plug or a remodel option
                     no source tells of: Vendor Deckard on every home's arrival platform and, for what is Arcterra's,
                     Far-Trader Nanami, for renown by quality; the holidays' goods at their own vendors while the
                     holiday is on. What plug_sources.py names as held back or of a party is not sold.

    python3 -I tools/housing/decor_plan.py            write both files
    python3 -I tools/housing/decor_plan.py --check    exit 1 when a file is stale

It reads the client tables (BEZGELOR_DATA_DIR) and the database dumps `items` and `creatures` and `challenges`
(`https://api.datacube.nexus/v1/dump`, gzip JSON) in DATACUBE_DIR (default: <data>/re/ground-truth-cache/datacube).
Neither is part of the repository; the two files hold ids, counts, names and our own numbers only.
"""
import argparse
import collections
import glob
import gzip
import json
import os
import statistics
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import decor_sources as ds  # noqa: E402
import plug_sources as ps  # noqa: E402

FINDS = ds.PRIV / 'decor_finds.json'
VENDORS = ds.PRIV / 'decor_vendors.json'
DATACUBE = Path(os.environ.get('DATACUBE_DIR') or os.path.join(
    os.environ.get('GT_CACHE') or os.path.join(
        os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor', 're', 'ground-truth-cache'),
    'datacube'))

SOURCE = ('Jabbithole\'s database, collected from the retail game by its contributors, as Datacube publishes it '
          '(https://datacube.nexus)')

OPEN_WORLD = 0                  # World.type
GEAR_FAMILIES = (1, 2)          # Item2Family: armour, weapon
DYE_COLLECTIONS = (349, 450)    # Item2Type
PVP_BAG = 447                   # Item2Type "PvP Loot Chest"
WORLD_CREATURES = 10            # a decor that this many creatures dropped is a world drop, not one boss's
OWN_RECORDS = 2                 # a creature's own decor was recorded at least this often
WORLD_AVERAGE = 10              # a FABkit that its creatures dropped more often than this each is theirs, not the world's
SAMPLE = 20                     # pieces of gear recorded before a ratio is believed
HOME_ZONE = 1630                # Challenge.worldZoneId: the challenges of the housing plugs
RENOWN, SHADE_SILVER, COLD_CASH = 2, 6, 9

# The end of an instance's run: the unseen unit its chest's loot was recorded for (Jabbithole creature ids), and the public
# events that end the run here. The ids of the units: the "Invisible Loot Unit" rows of the instance's world.
EVENT_CHESTS = {
    1149: ([419], 'the end chest of the Hycrest Insurrection'),
    1181: ([53], 'the end chest of the Malgrave Trail'),
    1233: ([173, 174], 'the end chest of the Siege of Tempest Refuge'),
    1323: ([146], 'the end chest of the Crimelords of Whitevale'),
    1393: ([158], 'the end chest of the War of the Wilds'),
    1437: ([179], 'the end chest of Riot in the Void'),
    382: ([145], 'the end chest of Stormtalon\'s Lair'),
    1336: ([161], 'the end chest of the Ruins of Kel Voreth'),
    1333: ([157], 'a chest of the Datascape'),
    3040: ([595], 'the end chest of the Initialization Core Y-83'),
}
HOME_WORLD = 1229               # the housing sky plots: the chest of a plot, which no page ties to a plug

# Bags whose recorded contents are given on opening, one item each time.
CHESTS = {
    31476: 'a housing expedition\'s reward bag', 31477: 'a housing expedition\'s reward bag',
    31478: 'a housing expedition\'s reward bag', 31444: 'a housing expedition\'s reward bag',
    44951: 'a housing expedition\'s reward bag', 44952: 'a housing expedition\'s reward bag',
    49430: 'a housing expedition\'s reward bag', 74238: 'a reward of the quest 9961',
    ds.BOOM_BOX: 'the Boom-Box, from which alone its four Elite plugs can be had, as their tooltips say',
}
# (a bag's list has stray records of what else the opener picked up: a content has at least this many)
CHEST_RECORDS = 10

# Trophies named after a boss that no record has: (item, boss as the client names it, the instance's world).
TROPHIES = [(84950, 'Mordechai Redmoon', 3032), (85098, 'Prime Evolutionary Operant', 3040),
            (85099, 'Avatus', 1333), (85100, 'Dreadphage Ohmna', 1462)]

# The faction a reputation vendor stands for (Faction2), by zone: the Exiles' and the Dominion's.
ZONES = {'Galeras and Auroria': (261, 916), 'Wilderrun': (907, 920), 'Farside': (904, 917), 'Malgrave': (909, 922),
         'Grimvault': (913, 925), 'the Defile': (1341, 1342), 'Star-Comm Basin': (1290, 1290),
         'the Grove': (1323, 1323), 'Deradune': (609, 609)}
SIDES = {171: 0, 170: 1}        # Creature2.factionId: Exile, Dominion

DECKARD, NANAMI = 26949, 72975
SHADES_EVE, WINTERFEST = (68080, 68081), (72585,)
# Our own prices by quality: the median of what the client itself asks for a decor of that quality in the same currency.
# For renown the median is over the house's own list (HousingDecorInfo), for the holidays' money over the vendor prices.
PRICES = {RENOWN: {1: 1000, 2: 1000, 3: 1250, 4: 5000, 5: 25000, 6: 25000},
          SHADE_SILVER: {2: 10, 3: 10, 4: 10, 5: 50}, COLD_CASH: {2: 10, 3: 10, 4: 25, 5: 50}}
MEDIAN = 'the median the client asks for a decor of this quality in this currency; that these cost the same is ours'
# (the client prices one Shade's Eve FABkit, 49715)
KIT_PRICE = {SHADE_SILVER: 100}
KIT_BASIS = 'the price the client gives the other FABkit of the holiday (49715); that this one costs the same is ours'
# The headings of the goods that are no decor, in the client's own words (LocalizedText ids).
KITS_HEADING, REMODEL_HEADING = 755533, 134720


def load(name):
    with gzip.open(DATACUBE / (name + '.json.gz'), 'rt', encoding='utf8') as f:
        return json.load(f)


class Record:
    """The dumps, by the client's ids."""

    def __init__(self, data):
        self.data = data
        self.items = {int(k): v for k, v in load('items').items()}
        self.creatures = {int(k): v for k, v in load('creatures').items()}
        self.challenges = {c['game_id']: c for c in load('challenges').values() if c.get('game_id')}
        self.world_type = {w['ID']: w['type'] for w in ds.rows('World')}
        self.housing = ps.Housing(data)
        self.kits = {i for i in ps.home_kits(self.housing) if data.live(i)}

    def decor(self, item):
        return self.data.live(item) and self.data.decor_of.get(item) in self.data.decor

    def dye(self, item):
        return self.data.live(item) and self.data.items[item]['type_id'] in DYE_COLLECTIONS

    def kit(self, item):
        return item in self.kits

    def drops(self, creature, wanted=None):
        """(decor item -> count, pieces of gear recorded) of one creature; `wanted` counts other items than decor."""
        decor, gear = collections.Counter(), 0
        for drop in creature.get('drops') or []:
            if (wanted or self.decor)(drop['id']):
                decor[drop['id']] += drop['c']
            elif self.data.items.get(drop['id'], {}).get('family_id') in GEAR_FAMILIES:
                gear += drop['c']
        return decor, gear

    def contents(self, bag):
        """item -> count of a bag's recorded contents (an item names its bags in full, a bag only its first items)."""
        found = collections.Counter()
        for item, row in self.items.items():
            for holder in row.get('containedIn') or []:
                if holder['id'] == bag:
                    found[item] += holder['c']
        for content in self.items.get(bag, {}).get('contains') or []:
            found[content['id']] = max(found[content['id']], content['c'])
        return found


def weighted(counter):
    return [[item, n] for item, n in sorted(counter.items())]


def instance_creatures():
    """world -> the Creature2 ids its instance file places."""
    found = collections.defaultdict(set)

    def walk(node):
        if isinstance(node, dict):
            # (one id, or one for each difficulty)
            ids = node.get('creature_id')
            yield from (i for i in (ids.values() if isinstance(ids, dict) else [ids]) if isinstance(i, int))
            node = list(node.values())
        if isinstance(node, list):
            for value in node:
                yield from walk(value)

    for path in glob.glob(str(ds.PRIV / 'instances/*.json')):
        document = json.loads(Path(path).read_text(encoding='utf8'))
        world = document.get('world_id')
        if world:
            found[world] |= set(walk(document))
    return found


# -- what the world gives ---------------------------------------------------------------------------

def world_drops(record):
    creatures, count, outdoors, gear = collections.Counter(), collections.Counter(), collections.Counter(), 0
    for creature in record.creatures.values():
        if creature.get('is_zone_loot_provider'):
            continue
        decor, pieces = record.drops(creature)
        creatures.update(decor.keys())
        count.update(decor)
        if record.world_type.get(creature.get('worldid')) == OPEN_WORLD:
            outdoors.update(decor)
            gear += pieces
    pool = {item: count[item] for item, n in creatures.items() if n >= WORLD_CREATURES}
    total = sum(n for item, n in outdoors.items() if item in pool)
    return pool, {'ratio': round(total / gear, 4), 'provenance': 'reference',
                  'basis': '%s: %d decor for %d pieces of gear from the creatures of the open world; the decor that %d or '
                           'more creatures dropped, by how often' % (SOURCE, total, gear, WORLD_CREATURES),
                  'items': weighted(pool)}


def standing_names(data):
    """(world -> the creatures that stand in its instance, None for all others; creature -> its name)."""
    placed, names = instance_creatures(), {}
    placed[None] = data.standing - set().union(*placed.values())
    for part in range(1, 5):
        for row in ds.rows('creatures_part%d' % part):
            names[row['ID']] = data.text(row['localizedTextIdName'])
    return placed, names


def boss_drops(record, pool):
    data, out, seen = record.data, [], {}
    placed, names = standing_names(data)
    found = collections.defaultdict(lambda: [collections.Counter(), 0])
    for creature in record.creatures.values():
        world = creature.get('worldid')
        if creature.get('is_zone_loot_provider'):
            continue
        # (a creature of the open world is found by its name among all that stand outside the instances)
        world = None if record.world_type.get(world) == OPEN_WORLD else world
        decor, gear = record.drops(creature)
        own = collections.Counter({i: n for i, n in decor.items() if i not in pool and n >= OWN_RECORDS})
        if own:
            found[(world, creature['n'])][0].update(own)
            found[(world, creature['n'])][1] += gear
    median = statistics.median(sum(c.values()) / g for c, g in found.values() if g >= SAMPLE)
    for item, name, world in TROPHIES:
        counter, gear = found.get((world, name), (collections.Counter(), 0))
        if gear:
            counter[item] += max(counter.values())
        else:
            found[(world, name)] = [collections.Counter({item: 1}), 0]
        seen[(world, name)] = item
    absent = []
    for (world, name), (counter, gear) in sorted(found.items(), key=lambda f: (f[0][0] or 0, f[0][1])):
        ids = sorted(i for i in placed.get(world, ()) if names.get(i) == name)
        if not ids:
            absent.append((world, name, dict(counter)))
            continue
        ratio = min(sum(counter.values()) / gear, 1.0) if gear >= SAMPLE else median
        entry = {'creature_ids': ids, 'name': name, 'ratio': round(ratio, 4), 'provenance': 'reference',
                 'basis': '%s: this creature\'s drops' % SOURCE, 'items': weighted(counter)}
        if gear < SAMPLE:
            entry['basis'] += '; too few records for a ratio of its own: the median of the others\''
        if (world, name) in seen:
            entry['provenance'] = 'derived'
            entry['basis'] += ('; item %d is named after it and no source tells who dropped it: that it falls here, as often '
                               'as the boss\'s other trophy where it has one, is ours' % seen[(world, name)])
        out.append(entry)
    return out, absent


def kit_drops(record):
    """The FABkits' lists: (of the open world, of the creatures that had one of their own)."""
    creatures, count, outdoors, gear = collections.Counter(), collections.Counter(), collections.Counter(), 0
    found = collections.defaultdict(lambda: [collections.Counter(), 0])
    for creature in record.creatures.values():
        if creature.get('is_zone_loot_provider'):
            continue
        kits, pieces = record.drops(creature, record.kit)
        creatures.update(kits.keys())
        count.update(kits)
        outside = record.world_type.get(creature.get('worldid')) == OPEN_WORLD
        if outside:
            outdoors.update(kits)
            gear += pieces
        if kits:
            entry = found[(None if outside else creature.get('worldid'), creature['n'])]
            entry[0].update(kits)
            entry[1] += pieces
    pool = {i: count[i] for i, n in creatures.items() if n >= WORLD_CREATURES and count[i] <= WORLD_AVERAGE * n}
    total = sum(n for item, n in outdoors.items() if item in pool)
    world = {'ratio': round(total / gear, 4), 'provenance': 'reference',
             'basis': '%s: %d FABkits for %d pieces of gear from the creatures of the open world; the FABkits that %d or more '
                      'creatures dropped, at most %d each on average, by how often' % (
                          SOURCE, total, gear, WORLD_CREATURES, WORLD_AVERAGE),
             'items': weighted(pool)}
    own = {key: [collections.Counter({i: n for i, n in kits.items() if i not in pool and n >= OWN_RECORDS}), pieces]
           for key, (kits, pieces) in found.items()}
    own = {key: entry for key, entry in own.items() if entry[0]}
    median = statistics.median(sum(kits.values()) / pieces for kits, pieces in own.values() if pieces >= SAMPLE)
    placed, names = standing_names(record.data)
    out = []
    for (world_id, name), (kits, pieces) in sorted(own.items(), key=lambda f: (f[0][0] or 0, f[0][1])):
        ids = sorted(i for i in placed.get(world_id, ()) if names.get(i) == name)
        if not ids:
            continue
        ratio, basis = min(sum(kits.values()) / pieces, 1.0) if pieces else 0, '%s: this creature\'s FABkits' % SOURCE
        if pieces < SAMPLE:
            ratio, basis = median, basis + '; too few records for a ratio of its own: the median of the others\''
        out.append({'creature_ids': ids, 'name': name, 'ratio': round(ratio, 4), 'provenance': 'reference', 'basis': basis,
                    'items': weighted(kits)})
    return world, out


def event_drops(record):
    found = collections.defaultdict(lambda: [collections.Counter(), 0])
    for creature in record.creatures.values():
        if creature.get('is_zone_loot_provider') and creature['n'].startswith('Invisible Loot Unit'):
            decor, gear = record.drops(creature)
            found[creature.get('worldid')][0].update(decor)
            found[creature.get('worldid')][1] += gear
    out, run = [], set()
    for path in glob.glob(str(ds.PRIV / 'public_event_*.json')):
        run |= {e.get('id') for e in json.loads(Path(path).read_text(encoding='utf8')).get('events', []) if isinstance(e, dict)}
    for world, (events, what) in sorted(EVENT_CHESTS.items()):
        counter, gear = found[world]
        # (an adventure the server does not play yet has no chest)
        if not run.issuperset(events):
            continue
        out.append({'public_event_ids': events, 'ratio': round(min(sum(counter.values()) / gear, 1.0), 4),
                    'provenance': 'reference', 'basis': '%s: %s' % (SOURCE, what), 'items': weighted(counter)})
    return out, found[HOME_WORLD][0]


def challenge_rewards(record, home):
    data, out = record.data, []
    housing = sorted(i for i in home)
    ours = {c['ID'] for c in ds.rows('challenges') if c['worldZoneId'] == HOME_ZONE}
    for challenge, row in sorted(record.challenges.items()):
        if challenge not in ours:
            continue
        rewards = [r for r in row.get('rewards') or [] if r.get('t') == 'items']
        if not any(record.decor(r['id']) for r in rewards):
            continue
        items = sorted({r['id'] for r in rewards if record.decor(r['id']) or record.dye(r['id'])})
        tier = min(r.get('tier') or 1 for r in rewards if r['id'] in items)
        out.append({'challenge_id': challenge, 'tier': tier, 'items': items, 'provenance': 'reference',
                    'basis': '%s: the challenge\'s tier %d rewards' % (SOURCE, tier)})
    return out, {'items': housing, 'provenance': 'derived',
                 'basis': '%s has these from the chest of a home plot and names no plug: that any challenge of a housing '
                          'plug may give one is ours' % SOURCE}


def pvp_bags(record, wanted):
    """item -> how often it was recorded in a PvP reward bag."""
    counter = collections.Counter()
    for item, row in record.items.items():
        if wanted(item):
            for bag in row.get('containedIn') or []:
                if record.data.items.get(bag['id'], {}).get('type_id') == PVP_BAG:
                    counter[item] += bag['c']
    return counter


def kit_matches(record, decor):
    """The FABkits of those bags, as often as they were recorded beside the decor of `decor` (match_rewards)."""
    counter = pvp_bags(record, record.kit)
    share = sum(counter.values()) / sum(n for _, n in decor['items'])
    return {'chance': round(decor['chance'] * share, 4), 'provenance': 'guess', 'items': weighted(counter),
            'basis': '%s: the FABkits of the PvP reward bags; the chance is that of the bags\' decor, a guess, times the '
                     'recorded FABkits for each recorded decor' % SOURCE}


def match_rewards(record):
    counter = pvp_bags(record, record.decor)
    return {'chance': 0.25, 'provenance': 'guess', 'items': weighted(counter),
            'basis': '%s: the decor of the PvP reward bags, whose tooltip says they are PvP rewards; the bags\' other '
                     'contents are left out, and the chance for a finished match is a guess' % SOURCE}


def chests(record):
    out = []
    for bag, what in sorted(CHESTS.items()):
        contents = {i: n for i, n in record.contents(bag).items()
                    if n >= CHEST_RECORDS and (record.decor(i) or record.dye(i) or record.kit(i))}
        kits = any(record.kit(i) for i in contents)
        out.append({'item_id': bag, 'provenance': 'reference', 'items': weighted(contents),
                    'basis': '%s: the recorded contents of %s, their live decor and %s; one item for each opening is our '
                             'number' % (SOURCE, what, 'FABkits' if kits else 'dye collections')})
    return out


# -- what vendors sell ------------------------------------------------------------------------------

def requirements():
    """(factions, amount) -> the Prerequisite row that asks for that reputation with one of them."""
    table = {p['ID']: p for p in ds.rows('prerequisites')}

    def single(p):
        if p['prerequisiteTypeId0'] == 5 and p['prerequisiteComparisonId0'] == 4 and not p['prerequisiteTypeId1'] \
                and not p['prerequisiteTypeId2']:
            return p['objectId0'], p['value0']
        return None

    found = {}
    for p in table.values():
        if single(p):
            found.setdefault((frozenset([single(p)[0]]), single(p)[1]), p['ID'])
        # (flags 1: any of its conditions; type 11: another row. Star-Comm Basin's rows have the reputation third.)
        if p['flags'] & 1 and p['prerequisiteTypeId0'] == p['prerequisiteTypeId1'] == 11:
            pair = [single(table[p[k]]) for k in ('objectId0', 'objectId1') if p[k] in table]
            if p['prerequisiteTypeId2'] == 5:
                found.setdefault((frozenset([p['objectId2']]), p['value2']), p['ID'])
            elif len(pair) == 2 and all(pair) and pair[0][1] == pair[1][1]:
                found.setdefault((frozenset([pair[0][0], pair[1][0]]), pair[0][1]), p['ID'])
    return found


def reputation_vendors(record, wanted, kits):
    data, asked, out = record.data, requirements(), []
    names = {f['ID']: data.text(f['localizedTextIdName']) for f in ds.rows('Faction2')}
    zone_of = {names[f]: pair for pair in ZONES.values() for f in pair}
    factions = {}
    for part in range(1, 5):
        for row in ds.rows('creatures_part%d' % part):
            factions[row['ID']] = row['factionId']
    for vendor in ds.rows('vendor_stock', ds.PRIV):
        if not vendor.get('recorded') or vendor['creature_id'] not in data.standing:
            continue
        have, goods = {i['item_id'] for i in vendor['items']}, []
        for good in vendor['recorded']['items']:
            item = good['item_id']
            if item in have or not (item in kits or data.decor_of.get(item) in wanted and record.decor(item)):
                continue
            asks = {q['n']: q['rep'] for q in record.items.get(item, {}).get('factionRewards') or []}
            if item in kits and not set(asks) <= set(zone_of):
                raise SystemExit('item %d asks for a reputation ZONES does not name: %s' % (item, asks))
            asks = {name: amount for name, amount in asks.items() if name in zone_of}
            entry = {'item_id': item}
            if asks:
                name, amount = max(asks.items(), key=lambda a: a[1])
                pair, side = zone_of[name], SIDES.get(factions[vendor['creature_id']])
                standing = frozenset(pair) if side is None else frozenset([pair[side]])
                entry['prerequisite_id'] = asked[(standing, amount)]
            goods.append(entry)
        if goods:
            out.append({'creature_id': vendor['creature_id'], 'name': vendor['name'], 'provenance': 'reference',
                        'basis': 'The decor and the FABkits on this vendor\'s recorded list (vendor_stock.json, `recorded`) '
                                 'that nothing else gives, and the reputation each asks for (%s); the price is the '
                                 'client\'s' % SOURCE,
                        'goods': goods})
    return out


def themed(data, decor_ids, others):
    """Goods under the client's own decor categories (HousingDecorType), and those of `others` ({item: heading}) under
    theirs, in the order of the names."""
    types = {t['ID']: t['localizedTextId'] for t in ds.rows('HousingDecorType')}
    first = {}
    for text_id in sorted(types.values()):
        first.setdefault(data.text(text_id), text_id)
    goods = []
    for decor in decor_ids:
        name = data.text(types.get(data.decor[decor]['housingDecorTypeId'], 0))
        goods.append((name, data.decor_name(decor), {'item_id': min(data.live_items(decor)), 'group': first.get(name, 0)}))
    for item, heading in others.items():
        goods.append((data.text(heading), data.item_name(item), {'item_id': item, 'group': heading}))
    return [g for _, _, g in sorted(goods, key=lambda g: g[:2])]


def our_vendors(data, left, others):
    """Our own vendors: the decor of `left`, and `others` ({item: heading}), the FABkits and the unlock items."""
    by_event = {None: [], 'shades_eve': [], 'winterfest': []}
    arcterra = []
    theme = {i: ds.block_of(i, ds.HOLIDAYS) or ds.block_of(i, ds.ARCTERRA) for i in others}
    for decor in left:
        item = min(data.live_items(decor))
        if ds.block_of(item, ds.HOLIDAYS):
            by_event[ds.block_of(item, ds.HOLIDAYS)].append(decor)
        elif ds.block_of(item, ds.ARCTERRA):
            arcterra.append(decor)
        else:
            by_event[None].append(decor)
    rule = ('Our general rule for the decor, the FABkits and the items that unlock a plug or a remodel option no source '
            'tells of: sold for renown, by quality. ')
    out = [
        {'creature_id': DECKARD, 'name': 'Vendor Deckard', 'name_text_id': 234302, 'new': True, 'provenance': 'guess',
         'basis': rule + 'The client describes this creature as the housing decorations vendor and nothing places it; that '
                         'it stands on every home\'s arrival platform with these goods is ours',
         'goods': themed(data, by_event[None], {i: h for i, h in others.items() if theme[i] is None})},
        {'creature_id': NANAMI, 'name': 'Far-Trader Nanami', 'provenance': 'guess',
         'basis': rule + 'What is Arcterra\'s at the Arcterra trader of a home\'s plug is ours; that plug\'s own FABkit is '
                         'Vendor Deckard\'s',
         'goods': themed(data, arcterra, {i: h for i, h in others.items() if theme[i] == 'arcterra'})},
    ]
    for event, creatures in (('shades_eve', SHADES_EVE), ('winterfest', WINTERFEST)):
        for creature in creatures:
            out.append({'creature_id': creature, 'name': {68080: 'Peddler Cal', 68081: 'Trader Lucina'}.get(
                            creature, 'Holiday Merchandise Salesbot'),
                        'event': event, 'provenance': 'guess',
                        'basis': 'The holiday\'s decor and FABkits no source tells of, at the holiday\'s own vendor while it '
                                 'is on: ours',
                        'goods': [{'item_id': min(data.live_items(d))} for d in by_event[event]] +
                                 [{'item_id': i} for i in sorted(others) if theme[i] == event]})
    return out


def marked(data, vendors):
    """`account_item` on a good whose item the client also has as an account item (AccountItem): the one sign in its
    tables that the store or a promotion gave it. What else retail gave that way, they do not tell."""
    accounts = {}
    for row in data.account.values():
        if row['item2Id']:
            accounts[row['item2Id']] = min(row['ID'], accounts.get(row['item2Id'], row['ID']))
    for vendor in vendors:
        for good in vendor['goods']:
            if good['item_id'] in accounts:
                good['account_item'] = accounts[good['item_id']]
    return vendors


def prices(data, vendors):
    """Our price of each good of our own vendors that the client gives none."""
    currency = {None: RENOWN, 'shades_eve': SHADE_SILVER, 'winterfest': COLD_CASH}
    groups = collections.defaultdict(set)
    for vendor in vendors:
        if vendor['provenance'] != 'guess':
            continue
        for good in vendor['goods']:
            row = data.prices.get(good['item_id'], {})
            if any(row.get('currencyTypeId%d' % k) and row.get('currencyAmount%d' % k) for k in (0, 1)):
                continue
            kind, item = currency[vendor.get('event')], data.items[good['item_id']]
            if kind in KIT_PRICE and item['type_id'] == ps.FABKIT:
                groups[(kind, KIT_PRICE[kind], KIT_BASIS)].add(good['item_id'])
            else:
                groups[(kind, PRICES[kind][item['quality_id']], MEDIAN)].add(good['item_id'])
    return [{'currency_type_id': kind, 'amount': amount, 'provenance': 'guess', 'basis': basis,
             'item_ids': sorted(items)} for (kind, amount, basis), items in sorted(groups.items())]


# -- the files --------------------------------------------------------------------------------------

def build():
    data = ds.Data(planned=False)
    record = Record(data)
    pool, world = world_drops(record)
    bosses, absent = boss_drops(record, pool)
    events, home = event_drops(record)
    challenges, home_chest = challenge_rewards(record, home)
    finds = {'world': world, 'bosses': bosses, 'events': events, 'challenges': challenges, 'home_challenges': home_chest,
             'matches': match_rewards(record), 'chests': chests(record)}

    def without_source():
        # (what only the Boom-Box holds stays for sale: how often a player gets a box is our own number)
        return [d for d, r in ds.audit(data).items()
                if r['group'] in ('missing', 'unknown') or r['sources'] == {'chest': [ds.BOOM_BOX]}]

    def others_without_source():
        """{item: heading} of the FABkits and the unlock items nothing gives and nothing holds back."""
        works, _ = ds.sources(data)
        items = {**{i: 'plug' for i in record.kits}, **ps.unlock_items(record.housing)}
        return {i: REMODEL_HEADING if what == 'option' else KITS_HEADING for i, what in items.items()
                if data.live(i) and i not in works and i not in ps.HELD_BACK and not ds.block_of(i, ds.PARTIES)}

    data.finds = finds
    # (a FABkit on a reputation vendor's list was had there first, whatever bag held one too)
    recorded = reputation_vendors(record, set(without_source()), set(others_without_source()))
    data.decor_vendors = {'vendors': recorded, 'prices': []}
    kits_world, kits_own = kit_drops(record)
    finds['kits'] = {'world': kits_world, 'creatures': kits_own, 'matches': kit_matches(record, finds['matches'])}
    # What nothing gives after all that is left to our rule.
    left = without_source()
    ours = marked(data, our_vendors(data, left, others_without_source()))
    vendors = {'vendors': ours + recorded, 'prices': prices(data, ours)}
    return finds, vendors, absent


def render(what, document):
    head = {'_comment': '%s Written by tools/housing/decor_plan.py; docs/design/designed-values.md, "Housing decor '
                        'sources" and "Housing plug and remodel sources". Ids, recorded counts, names and our own numbers '
                        'only.' % what}
    lines = ['{', ' %s,' % json.dumps(head)[1:-1]]
    parts = []
    for key, value in document.items():
        if isinstance(value, list):
            parts.append(' "%s": [\n%s\n ]' % (key, ',\n'.join('  ' + json.dumps(v) for v in value)))
        else:
            parts.append(' "%s": %s' % (key, json.dumps(value)))
    return '\n'.join(lines) + '\n' + ',\n'.join(parts) + '\n}\n'


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    finds, vendors, absent = build()
    texts = {FINDS: render('The housing decor and the FABkits the world gives.', finds),
             VENDORS: render('The housing decor, FABkits and unlock items vendors sell.', vendors)}
    if args.check:
        stale = [p.name for p, text in texts.items() if not p.exists() or p.read_text(encoding='utf8') != text]
        if stale:
            print('stale: %s' % ', '.join(stale))
        return 1 if stale else 0
    for path, text in texts.items():
        path.write_text(text, encoding='utf8')
    print({k: len(v.get('items', v) if isinstance(v, dict) else v) for k, v in finds.items()})
    print({k: len(v['items'] if isinstance(v, dict) else v) for k, v in finds['kits'].items()})
    print([(v['name'], len(v['goods'])) for v in vendors['vendors']])
    print([(p['currency_type_id'], p['amount'], len(p['item_ids'])) for p in vendors['prices']])
    print('recorded for creatures no instance of ours places: %s' % absent)
    return 0


if __name__ == '__main__':
    sys.exit(main())
