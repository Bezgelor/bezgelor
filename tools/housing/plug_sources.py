#!/usr/bin/env python3
"""How each plug of a home and each remodel option can be had on this server, and why the rest cannot.

The sibling of decor_sources.py, which follows the ways the server hands an item over (`sources`). This tool says what a
plug or an option asks for, from the client's tables, and looks each item up there:

  * a plug's price (HousingContributionInfo of its HousingPlugItem row) may ask for an item, its FABkit;
  * its prerequisites (`prerequisiteId00` to `02`, `prerequisiteIdUnlock`) may ask for the achievement that using an
    unlock item completes (Achievement type 80, its checklist names the item), or for the FABkit in the bags (type 14);
  * a remodel option (HousingWallpaperInfo: exterior wall, sky, music, ground, interior wall, floor) may ask for the same
    in its `prerequisiteIdUnlock`, for a live event (type 117) or for Cosmic Reward Points (type 270).

Each plug a player can choose (HousingPlugItem without flag 0x2, on a plot or as the house), each upgrade of those (the chain
of `housingPlugItemIdNextUpgrade`) and each option gets one of the groups of decor_sources.py: `had` with its sources,
`missing` with the items nothing hands out, or `withheld` with a reason. What asks for no item is had by paying (`open`).

A level, a faction and an achievement that is earned by playing are named in the plug's own tooltip and are no gap. A source
that only the units of another plug give (`PLUG_VENDORS`) counts once that plug can be had without it.

    python3 -I tools/housing/plug_sources.py                       the count, by group and by kind of source
    python3 -I tools/housing/plug_sources.py --list missing        one line for each (what, id, name, why)
    python3 -I tools/housing/plug_sources.py --list one_side       the plugs only one faction can have, and which
    python3 -I tools/housing/plug_sources.py --plug 550            everything known of one plug (--option 224: of one option)
    python3 -I tools/housing/plug_sources.py --check               exit 1 when one has neither a source nor a reason, or
                                                                   when COUNTS is not the count
"""
import argparse
import collections
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import decor_sources as ds  # noqa: E402

# The count today (`--check`): a change that gives or takes one changes it here.
COUNTS = {
    'plug': {'had': 149, 'missing': 0, 'withheld': 0},
    'upgrade': {'had': 17, 'missing': 0, 'withheld': 0},
    'option': {'had': 265, 'missing': 0, 'withheld': 15},
}
# The plugs only one faction can have (`one_side`): the client gives these two their faction, in the plug's own row.
ONE_SIDE = {314: 'Dominion', 392: 'Exile'}

INTERNAL = 0x2                          # HousingPlugItem.flags: an upgrade or a default, not offered
PLOTS, HOUSES = (1, 2), (43, 44)        # HousingPlugItem.housingPlotTypeId of a home's plots and of the houses
FABKIT = 164                            # Item2Type "Improvement"
ITEM_CONTRIBUTION = 2                   # HousingContributionInfo.housingContributionTypeId: paid with an item
CONSUMED = 80                           # Achievement type: "You consumed ..."
LEVELS, FACTION, ACHIEVEMENT, OTHER = (1, 177), 250, 7, 11      # Prerequisite types
IN_BAGS, LIVE_EVENT, COSMIC_POINTS = 14, 117, 270
EQUAL, LESS = 1, 5                      # Prerequisite comparisons
SIDES = {171: 'Exile', 170: 'Dominion', 167: 'Exile', 166: 'Dominion'}      # Creature2.factionId; BaseFaction values
# The vendors that stand on a home's plug and nowhere else: creature -> HousingPlugItem.
PLUG_VENDORS = {72975: 550}
# The HousingWallpaperInfo flags of a choice in the client's lists (exterior wall, interior wall, floor and the other
# interior parts, sky, music, ground); a row with none of them, or with the four interior ones at once, is in no list.
SHOWN, TEST_ROW = 0x3FF, 0x1D
# Held back by a decision of the project (docs/design/designed-values.md, "The Sky Remodel (85125) is not sold").
HELD_BACK = {85125: 'held back: its sky is to be seen on a plot first'}


def field(row, name):
    """`name`0 to `name`2 (or 00 to 02) of a Prerequisite row, the empty ones as 0."""
    return [row.get('%s%d' % (name, k)) or 0 for k in range(3)]


class Housing:
    """The plugs, the options and what they ask for."""

    def __init__(self, data):
        self.data = data
        self.plugs = {p['ID']: p for p in ds.rows('HousingPlugItem')}
        self.options = {w['ID']: w for w in ds.rows('HousingWallpaperInfo')}
        self.prices = {c['ID']: c for c in ds.rows('HousingContributionInfo')}
        self.prerequisites = {p['ID']: p for p in ds.rows('prerequisites')}
        self.achievements = {a['ID']: a['achievementTypeId'] for a in ds.rows('achievements')}
        self.consumed = collections.defaultdict(list)
        for row in ds.rows('achievement_checklists'):
            self.consumed[row['achievementId']].append(row['objectId'])
        self.events = {i for e in ds.rows('designed_live_events', ds.PRIV) for i in e['public_event_ids']}

    def public(self):
        """The plugs a player can choose for a home."""
        return [p for p in self.plugs.values()
                if not p['flags'] & INTERNAL and p['housingPlotTypeId'] in PLOTS + HOUSES]

    def upgrades(self):
        """The plugs those are upgraded to."""
        found = {}
        for plug in self.public():
            while plug['housingPlugItemIdNextUpgrade']:
                plug = self.plugs[plug['housingPlugItemIdNextUpgrade']]
                found[plug['ID']] = plug
        return list(found.values())

    def kits(self, plug):
        """[[item, ...]]: the items a plug's price asks for, any of each list."""
        prices = [self.prices.get(plug['housingContributionInfoId0%d' % k]) for k in range(5)]
        lists = [[c['item2IdTier0%d' % t] for t in range(5) if c['item2IdTier0%d' % t]]
                 for c in prices if c and c['housingContributionTypeId'] == ITEM_CONTRIBUTION]
        return [items for items in lists if items]

    def asks(self, prerequisite):
        """What a Prerequisite row asks of a player: [(what, value)], `item` for an unlock item or a FABkit in the bags,
        `event`, `side`, `never`; what is earned by playing (a level, points, an achievement) asks for nothing here."""
        if prerequisite == ds.NEVER:
            return [('never', prerequisite)]
        row, found = self.prerequisites.get(prerequisite), []
        if not row:
            return found
        for kind, comparison, thing, value in zip(field(row, 'prerequisiteTypeId'), field(row, 'prerequisiteComparisonId'),
                                                  field(row, 'objectId'), field(row, 'value')):
            if kind == OTHER:
                found += self.asks(thing)
            elif kind == ACHIEVEMENT and self.achievements.get(thing) == CONSUMED:
                found += [('item', i) for i in self.consumed[thing]]
            elif kind == IN_BAGS and comparison == EQUAL:
                found.append(('item', value))
            elif kind == LIVE_EVENT:
                found.append(('event', thing))
            elif kind == FACTION:
                found.append(('side', SIDES[value]))
            elif kind in LEVELS and comparison == LESS and value <= 1:
                found.append(('never', prerequisite))
        return found

    def needs(self, plug):
        """(the items a plug asks for: [[any of these]], the rest it asks)."""
        asked = [a for k in ('prerequisiteId00', 'prerequisiteId01', 'prerequisiteId02', 'prerequisiteIdUnlock')
                 for a in self.asks(plug[k] or 0)]
        lists = self.kits(plug)
        lists += [[i] for what, i in asked if what == 'item' and [i] not in lists]
        return lists, [a for a in asked if a[0] != 'item']


def home_kits(housing):
    """The FABkits of a home's plugs and of their upgrades."""
    return {i for plug in housing.public() + housing.upgrades() for items in housing.kits(plug) for i in items
            if housing.data.items.get(i, {}).get('type_id') == FABKIT}


def unlock_items(housing):
    """item -> 'plug' or 'option': the items whose use unlocks one."""
    found = {}
    for plug in housing.public():
        kits = {i for items in housing.kits(plug) for i in items}
        found.update({i: 'plug' for items in housing.needs(plug)[0] for i in items if i not in kits})
    for option in housing.options.values():
        found.update({i: 'option' for what, i in housing.asks(option['prerequisiteIdUnlock'] or 0) if what == 'item'})
    return found


def shown(option):
    """Is a HousingWallpaperInfo row in one of the client's lists?"""
    return bool(option['flags'] & SHOWN) and option['flags'] != TEST_ROW


def creature_sides():
    """creature -> 'Exile' or 'Dominion' for the vendors that serve one faction only."""
    return {r['ID']: SIDES[r['factionId']] for part in range(1, 5) for r in ds.rows('creatures_part%d' % part)
            if r['factionId'] in (170, 171)}


def audit(housing, works):
    """('plug' | 'upgrade' | 'option', id) -> {'group', 'sources', 'missing', 'reason', 'sides'}."""
    data, sides, out = housing.data, creature_sides(), {}
    plugs = [('plug', p) for p in housing.public()] + [('upgrade', p) for p in housing.upgrades()]
    had = set()

    def reached(item):
        """The ways an item is handed over, without the vendors of a plug that cannot be had yet."""
        ways = {}
        for kind, details in works.get(item, {}).items() if data.live(item) else ():
            details = [d for d in details if PLUG_VENDORS.get(d) is None or PLUG_VENDORS[d] in had]
            if details:
                ways[kind] = details
        return ways

    def who(items):
        """The factions that can have one of `items`."""
        found = set()
        for item in items:
            for kind, details in reached(item).items():
                for d in details:
                    found |= {sides[d]} if kind in ('vendor', 'reputation') and d in sides else {'Exile', 'Dominion'}
        return found

    def result(lists, asked, item_reason):
        missing = [i for items in lists if not any(reached(i) for i in items) for i in items]
        kinds = sorted({k for items in lists for i in items for k in reached(i)})
        reason = next(('never unlocked: its prerequisite %d is met by nobody' % a for w, a in asked if w == 'never'), None)
        unknown = [e for w, e in asked if w == 'event' and e not in housing.events]
        reason = reason or ('asks for a live event the server does not have' if unknown else None)
        reason = reason or next((item_reason(i) for i in missing if item_reason(i)), None)
        if any(w == 'event' for w, _ in asked):
            kinds.append('holiday')
        group = 'withheld' if reason else 'missing' if missing else 'had'
        both = {a for w, a in asked if w == 'side'} or {'Exile', 'Dominion'}
        for items in lists:
            both &= who(items)
        return {'group': group, 'sources': kinds or ['open'], 'missing': missing, 'reason': reason,
                'sides': sorted(both) if group == 'had' else []}

    def item_reason(item):
        if item in HELD_BACK:
            return HELD_BACK[item]
        if ds.block_of(item, ds.PARTIES):
            return 'of a party or a holiday the server does not hold'
        return None

    # (a plug whose units sell the FABkit of another: again until nothing changes)
    while True:
        out = {(what, p['ID']): result(*housing.needs(p), item_reason) for what, p in plugs}
        now = {plug for (what, plug), r in out.items() if what == 'plug' and r['group'] == 'had'}
        if now == had:
            break
        had = now
    for option in housing.options.values():
        asked = housing.asks(option['prerequisiteIdUnlock'] or 0)
        r = result([[i] for w, i in asked if w == 'item'], [a for a in asked if a[0] != 'item'], item_reason)
        if not shown(option):
            r.update(group='withheld', reason='in none of the client\'s lists', sources=[], sides=[])
        out[('option', option['ID'])] = r
    return out


def name(housing, what, row_id):
    row = housing.options[row_id] if what == 'option' else housing.plugs[row_id]
    return housing.data.text(row['localizedTextId'] if what == 'option' else row['localizedTextIdName'])


def one_side(result):
    """plug -> the one faction that can have it."""
    return {i: r['sides'][0] for (what, i), r in result.items() if what == 'plug' and len(r['sides']) == 1}


def problems(result):
    """What is wrong with a count, one line each."""
    now = {what: {g: sum(r['group'] == g for (w, _), r in result.items() if w == what) for g in COUNTS[what]}
           for what in COUNTS}
    found = ['%s %d is missing: %s' % (what, i, r['missing']) for (what, i), r in sorted(result.items())
             if r['group'] == 'missing']
    found += ['the count of %s is %s and COUNTS says %s' % (what, now[what], COUNTS[what])
              for what in COUNTS if now[what] != COUNTS[what]]
    if one_side(result) != ONE_SIDE:
        found.append('one faction only: %s, and ONE_SIDE says %s' % (one_side(result), ONE_SIDE))
    return found


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--list', choices=('had', 'missing', 'withheld', 'one_side'))
    ap.add_argument('--plug', type=int)
    ap.add_argument('--option', type=int)
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    data = ds.Data()
    housing = Housing(data)
    works, blocked = ds.sources(data)
    result = audit(housing, works)

    if args.plug or args.option:
        what, row_id = ('option', args.option) if args.option else ('plug', args.plug)
        r = result.get((what, row_id)) or result.get(('upgrade', row_id)) or {'group': 'not offered'}
        row = housing.options[row_id] if args.option else housing.plugs[row_id]
        lists = [[i] for w, i in housing.asks(row['prerequisiteIdUnlock'] or 0) if w == 'item'] if args.option \
            else housing.needs(row)[0]
        print(name(housing, what, row_id), json.dumps(r))
        for item in [i for items in lists for i in items]:
            print(' ', item, data.item_name(item), 'live' if data.live(item) else 'retired', dict(works.get(item, {})),
                  dict(blocked.get(item, {})))
        return 0
    if args.list:
        only = one_side(result)
        for (what, i), r in sorted(result.items()):
            if r['group'] == args.list or (args.list == 'one_side' and what == 'plug' and i in only):
                why = r['reason'] or (r['sides'][0] if args.list == 'one_side' else None) or \
                    ', '.join(map(str, r['missing'])) or ', '.join(r['sources'])
                print('%s\t%d\t%s\t%s' % (what, i, name(housing, what, i), why))
        return 0

    for what in COUNTS:
        rows = [r for (w, _), r in result.items() if w == what]
        kinds = collections.Counter(k for r in rows if r['group'] == 'had' for k in r['sources'])
        print('%-8s %4d  %s' % (what, len(rows), dict(collections.Counter(r['group'] for r in rows))))
        print('          by source: %s' % ', '.join('%s %d' % k for k in kinds.most_common()))
        for reason, n in collections.Counter(r['reason'] for r in rows if r['reason']).most_common():
            print('          withheld: %s (%d)' % (reason, n))
    if args.check:
        found = problems(result)
        for line in found:
            print('check: ' + line)
        return 1 if found else 0
    return 0


if __name__ == '__main__':
    sys.exit(main())
