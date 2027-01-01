#!/usr/bin/env python3
"""
Generate vendor stock: what each NPC vendor sells.

The script writes `vendor_stock.json` (committed). The client has no stock table (the server sends the stock
when a window opens), so each vendor's record comes from the best source there is, in this order:

  1. retail captures (a sniff of the vendor window): NexusForever's world database holds exactly one vendor,
     Supply Officer Mazzu, in `entity_vendors.json`; its record is `derived`;
  2. archived Jabbithole vendor pages (2014-2017, game versions Drop 4 to live), which Jabbithole's contributors
     collected from the retail game, with thanks. A vendor with a page gets exactly that list, provenance
     `reference`, each item with the price the page showed (`retail_price_copper`). A good of
     `PAGE_PRICED` carries the page's price in another currency as `retail_costs`
     (`[{"currency": 2, "amount": 500}]`, CurrencyType ids): the client's own row names none, and the server
     sells it for that (`BezgelorWorld.Vendor`);
  3. Jabbithole's database (its users' copy, "data reloaded"), which holds the same lists for the vendors
     with no archived page: `tools/ground_truth/jabbithole_dump_vendors.py` matches its vendors to ours by
     name and world, and a vendor it matches gets that list, provenance `reference`, prices in credits as
     recorded (`retail_price_copper`). For the vendors that also have a page it agrees with the page. A vendor
     neither its world nor a unique name matches, but whose name's Jabbithole vendors all sold the same items
     (the Settler improvements' vendors, put up by the server beside a depot), gets that list (match `stock`):
     provenance `derived` where two or more vendors of the name agree, `guess` where the database knows only one
     vendor of the name, because then nothing says that ours sold the same;
  4. the same vendor elsewhere: the housing copies of the capitals' renown vendors (`SAME_VENDOR`) have no list
     of their own in any source, and take the list of the vendor they copy, provenance `derived`;
  5. inference: a list chosen from the vendor's type and item families (the rules below), provenance
     `guess`. The list is filtered before it is written: client rows whose name starts with
     "Deprecated", "DEPRECATED", "zz", "TEST" or "[PH]", or that have no usable buy price
     (no client price and a calculated value of 0), are dropped, because nothing sold them at retail
     and the client cannot buy them. The remaining list is still a guess, not what retail sold.

The `reference` records are rebuilt from the harvested page facts (tools/ground_truth/,
`ground_truth/jabbithole_vendors.json`) where that file is present. A checkout without it keeps the
`reference` records already in `vendor_stock.json`, so it can still regenerate the other layers. The same holds
for the database's records (`ground_truth/jabbithole_database_vendors.json`, not committed either).

Item prices come from the client: `client_price` is the item's own Item2 price (Item2VendorPrice) where the
client names a currency for it, so no client price is copied into this file; then the vendor's `retail_costs`;
every other price is computed by the server from the item's value (BezgelorWorld.Vendor.buy_price/1,
GameFormula 1078).

The item's value is computed here too, for the guessed lists only, with the same GameFormula 1078 curve
in single precision that `BezgelorWorld.Vendor.calculated_amount/1` uses; ``--selftest`` checks the two
agree on a few shipped item rows.

Run `python3 -I tools/vendor_inventory_generator.py`; `--check` exits 1 when the file would change;
`--selftest` checks the value formula and the name filter against sample rows.
"""

import json
import math
import os
import re
import struct
import sys
from collections import defaultdict

# Paths
DATA_DIR = os.path.join(os.path.dirname(__file__), '..', 'apps', 'bezgelor_data', 'priv', 'data')


def extracted_table(name):
    """An extracted client table: the extracted directory when it holds the file, else priv/data (as
    BezgelorData.DataDir.resolve/1). The extracted directory is BEZGELOR_DATA_DIR, else
    $XDG_DATA_HOME/bezgelor/data (~/.local/share/bezgelor/data), as BezgelorData.DataDir.extracted/0."""
    extracted = os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(
        os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor', 'data')
    if os.path.isfile(os.path.join(extracted, name)):
        return os.path.join(extracted, name)
    return os.path.join(DATA_DIR, name)


ITEMS_FILE = extracted_table('items.json')
VENDORS_FILE = os.path.join(DATA_DIR, 'npc_vendors.json')
STOCK_FILE = os.path.join(DATA_DIR, 'vendor_stock.json')
ENTITY_VENDORS_FILE = os.path.join(DATA_DIR, 'entity_vendors.json')
FACTS_FILE = os.path.join(DATA_DIR, 'ground_truth', 'jabbithole_vendors.json')
DATABASE_FILE = os.path.join(DATA_DIR, 'ground_truth', 'jabbithole_database_vendors.json')
DATABASE_BASIS = "Jabbithole's database"
PRICES_FILE = extracted_table('Item2VendorPrice.json')
TEXTS_FILE = extracted_table('texts.json')
FAMILIES_FILE = extracted_table('Item2Family.json')
CATEGORIES_FILE = extracted_table('Item2Category.json')
TYPES_FILE = extracted_table('Item2Type.json')
FORMULAS_FILE = extracted_table('GameFormula.json')

# WildStar item family IDs (from item database)
FAMILY_ARMOR = 1
FAMILY_WEAPON = 2
FAMILY_BAG = 3
FAMILY_HOUSING = 4
FAMILY_CONSUMABLE = 5
FAMILY_MISC = 6
FAMILY_SCHEMATIC = 7
FAMILY_CRAFTING = 8
FAMILY_CURRENCY = 9
FAMILY_MOUNT = 10
FAMILY_PET = 11
FAMILY_COSTUME = 12
FAMILY_TOY = 13
FAMILY_AMP = 14
FAMILY_ABILITY = 15
FAMILY_RUNE = 16
FAMILY_DYE = 17
FAMILY_TOOL = 18

# Item category mappings (approximate - would need full client data for exact mappings)
# These are educated guesses based on typical MMO item categorization
CATEGORY_MAPPING = {
    # Armor categories by slot
    'head': [1, 2],
    'shoulder': [3, 4],
    'chest': [5, 6],
    'hands': [7, 8],
    'legs': [9, 10],
    'feet': [11, 12],
    'shield': [13],
    # Weapon categories
    'sword': [20, 21],
    'axe': [22, 23],
    'mace': [24, 25],
    'pistol': [30],
    'rifle': [31],
    'launcher': [32],
    'psyblade': [35],
    'resonator': [36],
    'claws': [37],
}

# Vendor type to item filter rules
# Each rule specifies: family_ids, quality_min, quality_max, required_level_max
VENDOR_TYPE_RULES = {
    # General goods - consumables, misc items
    'general_goods': {
        'families': [FAMILY_CONSUMABLE, FAMILY_MISC, FAMILY_BAG],
        'quality_range': (0, 2),  # Common to rare
        'level_range': (0, 50),
        'max_items': 50,
    },
    # Armor vendors
    'armor': {
        'families': [FAMILY_ARMOR],
        'quality_range': (1, 2),
        'level_range': (0, 50),
        'max_items': 100,
    },
    'light_medium_armor': {
        'families': [FAMILY_ARMOR],
        'quality_range': (1, 2),
        'level_range': (0, 50),
        'max_items': 80,
    },
    'heavy_armor': {
        'families': [FAMILY_ARMOR],
        'quality_range': (1, 2),
        'level_range': (0, 50),
        'max_items': 80,
    },
    'arcane_armor': {
        'families': [FAMILY_ARMOR],
        'quality_range': (1, 2),
        'level_range': (0, 50),
        'max_items': 80,
    },
    'tech_armor': {
        'families': [FAMILY_ARMOR],
        'quality_range': (1, 2),
        'level_range': (0, 50),
        'max_items': 80,
    },
    # Weapon vendors
    'weapons': {
        'families': [FAMILY_WEAPON],
        'quality_range': (1, 2),
        'level_range': (0, 50),
        'max_items': 100,
    },
    'melee_weapons': {
        'families': [FAMILY_WEAPON],
        'quality_range': (1, 2),
        'level_range': (0, 50),
        'max_items': 60,
    },
    'ranged_weapons': {
        'families': [FAMILY_WEAPON],
        'quality_range': (1, 2),
        'level_range': (0, 50),
        'max_items': 60,
    },
    'arcane_weapons': {
        'families': [FAMILY_WEAPON],
        'quality_range': (1, 2),
        'level_range': (0, 50),
        'max_items': 60,
    },
    # Shields
    'shields': {
        'families': [FAMILY_ARMOR],  # Shields are often in armor family
        'quality_range': (1, 2),
        'level_range': (0, 50),
        'max_items': 30,
    },
    # Consumables vendors
    'consumables': {
        'families': [FAMILY_CONSUMABLE],
        'quality_range': (0, 2),
        'level_range': (0, 50),
        'max_items': 80,
    },
    'potions': {
        'families': [FAMILY_CONSUMABLE],
        'quality_range': (0, 2),
        'level_range': (0, 50),
        'max_items': 40,
    },
    # Tradeskill vendors
    'tradeskill_goods': {
        'families': [FAMILY_CRAFTING, FAMILY_SCHEMATIC, FAMILY_TOOL],
        'quality_range': (0, 2),
        'level_range': (0, 50),
        'max_items': 100,
    },
    'cooking_materials': {
        'families': [FAMILY_CRAFTING],
        'quality_range': (0, 1),
        'level_range': (0, 50),
        'max_items': 50,
    },
    # Mount vendors
    'mounts': {
        'families': [FAMILY_MOUNT],
        'quality_range': (1, 4),
        'level_range': (0, 50),
        'max_items': 30,
    },
    'rented_mounts': {
        'families': [FAMILY_MOUNT],
        'quality_range': (0, 2),
        'level_range': (0, 50),
        'max_items': 20,
    },
    # Companion pets
    'companion_pets': {
        'families': [FAMILY_PET],
        'quality_range': (1, 3),
        'level_range': (0, 50),
        'max_items': 30,
    },
    # Costumes
    'costumes': {
        'families': [FAMILY_COSTUME],
        'quality_range': (1, 3),
        'level_range': (0, 50),
        'max_items': 50,
    },
    # AMPs
    'amps': {
        'families': [FAMILY_AMP],
        'quality_range': (1, 3),
        'level_range': (0, 50),
        'max_items': 100,
    },
    'amp_imports': {
        'families': [FAMILY_AMP],
        'quality_range': (2, 4),
        'level_range': (0, 50),
        'max_items': 50,
    },
    # Dyes
    'dyes': {
        'families': [FAMILY_DYE],
        'quality_range': (0, 3),
        'level_range': (0, 50),
        'max_items': 100,
    },
    # Special vendors - empty or minimal inventories
    'banker': {'families': [], 'max_items': 0},
    'guild_bank': {'families': [], 'max_items': 0},
    'auctioneer': {'families': [], 'max_items': 0},
    'commodity_broker': {'families': [], 'max_items': 0},
    'credd_exchange': {'families': [], 'max_items': 0},
    # The Winterfest ColdCash vendor (72585): the 67 holiday goods it sells are a designed list
    # (`designed_vendor_stock.json`), so the generated list is empty.
    'cold_cash': {'families': [], 'max_items': 0},
    'ability_trainer': {'families': [FAMILY_ABILITY], 'quality_range': (0, 3), 'level_range': (0, 50), 'max_items': 50},
    'cooking_trainer': {'families': [FAMILY_SCHEMATIC], 'quality_range': (0, 2), 'level_range': (0, 50), 'max_items': 30},
    'farming_trainer': {'families': [FAMILY_SCHEMATIC, FAMILY_TOOL], 'quality_range': (0, 2), 'level_range': (0, 50), 'max_items': 30},
    'fishing_trainer': {'families': [FAMILY_SCHEMATIC, FAMILY_TOOL], 'quality_range': (0, 2), 'level_range': (0, 50), 'max_items': 30},
    'artisan_trainer': {'families': [FAMILY_SCHEMATIC], 'quality_range': (0, 2), 'level_range': (0, 50), 'max_items': 30},
}

# Default rule for unknown vendor types
DEFAULT_RULE = {
    'families': [FAMILY_MISC, FAMILY_CONSUMABLE],
    'quality_range': (0, 2),
    'level_range': (0, 50),
    'max_items': 30,
}


# A guessed item is dropped when its client row says it was never sold at retail, or the client has no
# price for it. Names come from the item's name text (texts.json, the same data the ground-truth tools use).
DEPRECATED_PREFIXES = ('Deprecated', 'DEPRECATED', 'zz', 'TEST', '[PH]')

# GameFormula 1078: the value curve the client applies to an item (ItemInfo.CalculateVendorAmount).
VALUE_FORMULA = 1078
# GameFormula 1026: the share of the value an item is worth to a vendor (datafloat0).
SELL_FORMULA = 1026


def load_json(filepath):
    """Load JSON file."""
    with open(filepath, 'r') as f:
        return json.load(f)


def clean_text(s):
    """Strip the client's {p:...} / {s:...} markup from a localized string (as tools/ground_truth/gt_common.py)."""
    if s is None:
        return None
    return re.sub(r'\{[a-z]:[^}]*\}', '', s).strip()


def f32(value):
    """Round a number to single precision, as the client computes in `float`."""
    return struct.unpack('f', struct.pack('f', value))[0]


def pow32(base, exponent):
    """`Vendor.pow/2`: a negative base with a fractional exponent is 0."""
    if base < 0 and exponent != int(exponent):
        return 0.0
    return math.pow(base, exponent)


class ItemValue:
    """The client's item value (`BezgelorWorld.Vendor.calculated_amount/1`, GameFormula 1078).

    It needs the family, category and type vendor multipliers, so the tables have to be loaded first.
    The curve is computed in single precision so our filter and the server agree on which row is 0.
    """

    def __init__(self, families, categories, types, formula):
        self.families = {r['ID']: r.get('vendorMultiplier') or 0.0 for r in families}
        self.categories = {r['ID']: r.get('vendorMultiplier') or 0.0 for r in categories}
        self.types = {r['ID']: r.get('vendorMultiplier') or 0.0 for r in types}
        self.formula = formula

    def multiplier(self, item):
        m = f32(f32(self.families.get(item.get('family_id'), 0.0) * self.categories.get(item.get('category_id'), 0.0)) *
                self.types.get(item.get('type_id'), 0.0))
        return m

    def amount_raw(self, item):
        """The curve before the client's minimum of 1: 0 when nothing gives the item a value."""
        f = self.formula
        v15 = (item.get('power_level') or 0) - f['datafloat0']
        v14 = math.exp(v15 * f['datafloat01'])
        curve = f32(f32(v14 * f['datafloat0']) + pow32(v15, f['datafloat03']) * f['datafloat02'])
        quality = item.get('quality_id') or 0
        factor = f32((1.0 if quality == 0 else float(quality)) * self.multiplier(item))
        return int(f32(curve * factor))

    def amount(self, item):
        return max(self.amount_raw(item), 1)


def item_name(item, texts):
    """An item's name from its name text, mark-up stripped."""
    return clean_text(texts.get(str(item.get('name_text_id')))) or ''


def vendor_name(vendor, texts):
    """A vendor's name from the text id `npc_vendors.json` keeps (it stores ids, not strings)."""
    return texts.get(str(vendor.get('name_text_id')), '')


def stack_row_left_out(item, values, stacks, sell_share):
    """True when a row sold in a stack, priced by the calculated value, is left out of a guessed list
    (`BezgelorWorld.Vendor`: the price is paid once for the item's purchase stack count; a unit is worth the
    value times the vendor share, at least 1)."""
    stack = (stacks or {}).get(item['id'], 1)
    if stack <= 1 or sell_share is None:
        return False
    amount = values.amount(item)
    return stack * max(int(f32(f32(amount) * f32(sell_share))), 1) > amount


def guess_item_ok(item, name, client_prices, values, stacks=None, sell_share=None):
    """A generated row is offered only if retail sold it and the client can price it: the name is not a
    placeholder and some buy price exists (a client buy price above zero, or a calculated value above zero).
    A row with no client price that is sold in stacks is checked against its stack (`stack_row_left_out`) and
    left out when it fails: nothing confirms that retail sold it at that price."""
    if name.startswith(DEPRECATED_PREFIXES):
        return False
    if any(amount > 0 for _, amount in client_prices.get(item['id'], [])):
        return True
    return values.amount_raw(item) > 0 and not stack_row_left_out(item, values, stacks, sell_share)


def filter_items(items, rule):
    """Filter items based on vendor rule."""
    if rule.get('max_items', 0) == 0:
        return []

    families = rule.get('families', [])
    quality_min, quality_max = rule.get('quality_range', (0, 5))
    level_min, level_max = rule.get('level_range', (0, 100))
    max_items = rule.get('max_items', 50)

    filtered = []
    for item in items:
        if families and item.get('family_id') not in families:
            continue
        if not (quality_min <= item.get('quality_id', 0) <= quality_max):
            continue
        if not (level_min <= item.get('required_level', 0) <= level_max):
            continue
        # Skip items with special bind flags (quest items, soulbound, etc.)
        bind_flags = item.get('bind_flags', 0)
        if bind_flags & 1:  # Bind on pickup
            continue
        filtered.append(item)

    # Sort by required level, then by quality
    filtered.sort(key=lambda x: (x.get('required_level', 0), x.get('quality_id', 0)))

    # Return up to max_items
    return filtered[:max_items]




# Appended to the basis of every guessed record: what the filter of the generated list removed.
GUESS_FILTER_NOTE = (
    ' The generated list was filtered: client rows named "Deprecated", "DEPRECATED", "zz", "TEST" or "[PH]", '
    'and rows with no client price and a calculated value of 0, were dropped as unsellable. Twelve goods with '
    'no client price that are sold in stacks were left out, because nothing confirms that retail sold them '
    'at these vendors.')


GUESS_BASIS = (
    'No client table holds a vendor\'s stock (the server sends the window when it opens), and no archived page '
    'was used: the list is chosen by the vendor_type and its item families (rules in '
    'tools/vendor_inventory_generator.py) and is not what retail sold.')


def guess_basis():
    return GUESS_BASIS + GUESS_FILTER_NOTE


# Copies of a vendor that has a list, by creature id: the renown vendors of the housing arrival platform, 68423 Sergeant
# Syrrus (Exile) and 68424 Agent Tetch (Dominion), are Creature2 rows with the name, display, outfit and vendor
# affiliation (404) of Thayd's 51882 and Illium's 40534.
SAME_VENDOR = {68423: 51882, 68424: 40534}


def same_vendor_basis(source, count):
    """The basis of a record that takes the list of the vendor it copies (`source`, that vendor's record)."""
    return ('The stock of the same vendor in the capital (creature %d, vendor record %d, %s): the %d items it lists, in its '
            'order. This creature has the same name, display, outfit and vendor affiliation; no source lists its own '
            'stock, and that retail sold the same goods here is our reading.'
            % (source['creature_id'], source['vendor_id'], source['provenance'], count))


def copy_same_vendors(stock):
    """Give each `SAME_VENDOR` record that is only guessed the known list of the vendor it copies."""
    by_creature = {r['creature_id']: r for r in stock}
    for creature_id, source_id in SAME_VENDOR.items():
        record, source = by_creature.get(creature_id), by_creature.get(source_id)
        if record and source and record['provenance'] == 'guess' and source['provenance'] != 'guess':
            record['provenance'] = 'derived'
            record['basis'] = same_vendor_basis(source, len(source['items']))
            record['items'] = [dict(item) for item in source['items']]


def entity_vendor_basis(vendor_name, count):
    """The basis of a record whose stock is NexusForever's captured vendor row (no page, no URL)."""
    return ('The stock of %s from the NexusForever world database capture (entity_vendor rows, imported by '
            'tools/spawn_importer/nf_vendor_import.py): the %d items it lists, in its order. A capture of the '
            'retail server table, not an archived page.' % (vendor_name, count))


# The goods sold for the price their vendor's page shows in another currency (`retail_costs`): the dye crates, Duffel
# Bag of Distinguished Dyes, Case of Coordinated Colors, Trunk of Tarnished Tints and Pouch of Pristine Pigments.
# Their client rows (Item2VendorPrice) name no currency; the rows of their later copies (73717-73722) do.
PAGE_PRICED = frozenset({37097, 37106, 37107, 37108})

# The raid armor vendors whose archived pages show each piece costing one imprint: Merchant Joka (Thayd) and
# Merchant Zaraak (Illium).
IMPRINT_VENDORS = (70002, 70004)

# The imprint items of the raid armor: one block of six for each raid and armor weight (Genetic Archives item level
# 100: 60399-60416; Datascape 120: 60417-60434).
IMPRINTS = range(60399, 60435)

# Imprint item id -> Glory (CurrencyType 7), for imprints these vendors also sell; empty: no imprint is on the shelf.
IMPRINT_GLORY = {}


def retail_record(fact_rec, items_by_id):
    """The items of a vendor with an archived page, in the order the page lists them (an item listed twice once),
    and the facts about them. Items our Item2 table does not have are dropped and counted."""
    stock = fact_rec['stock']
    items, seen, unknown = [], set(), 0
    for item_id, price, *costs in stock['value']:
        if item_id in seen:
            continue
        seen.add(item_id)
        if item_id not in items_by_id:
            unknown += 1
            continue
        entry = {'item_id': item_id, 'quantity': -1, 'price_multiplier': 1.0}
        if price is not None:
            entry['retail_price_copper'] = price
        if costs and item_id in PAGE_PRICED:
            # One key order, whether the page was read now or comes from the committed file.
            entry['retail_costs'] = [{key: cost[key] for key in ('currency', 'item', 'amount') if key in cost}
                                     for cost in costs[0]]
        items.append(entry)
    return items, unknown


# Items no vendor sells: item id -> why (our choice, or a retail change later than the archived pages). A page or a
# guessed list holds them, so the records are cut here, after they are built, and each record that lost one says so in
# its basis. A character that already has such an item keeps it (nothing here touches a character).
GENESIS_KEY = ('Genesis Key %d is not sold: the patch notes of 30 March 2016 took it off the Elder Gem vendors, and quests '
               'give the key since then (83765, 83766). The client marks this item as deprecated (Item2 flag 0x4000). '
               'The page is older than that change; no vendor page from after it was found.')
NO_CONTENTS = ('%s %d is not sold for now: what it holds is not known, so it cannot be opened yet. Our choice until it has '
               'contents; the archived page lists it.')
REMOVED_ITEMS = {
    13954: 'Last Resort: Stalker 13954 is left out: nothing confirms that retail sold it at this vendor.',
    19183: 'Hoverboard (Flux) 19183 is not sold: the client names no price for it, so the server priced it at '
           'about 20s 98c, the same mount as Hoverboard (Flux) 49468 (both activate spell 53790, which the '
           'client sells for 10g). Our choice (issue #1432); the archived pages list both at 23g 21s 36c.',
    42006: NO_CONTENTS % ('Bag of Infinite Frustration', 42006),
    42222: GENESIS_KEY % 42222,
    42223: GENESIS_KEY % 42223,
    47806: NO_CONTENTS % ('Corrupted Primal Pattern', 47806),
}


# Which place in its block of six an imprint of each armor slot takes: chest, legs, head, shoulder, feet, hands -> head,
# shoulder, chest, legs, hands, feet.
_IMPRINT_PLACE_BY_SLOT = [2, 3, 0, 1, 5, 4]


def imprint_for(item):
    """The imprint item a raid armor piece costs, from its Item2 row, or None when the row is not such a piece."""
    raid = {120: 18, 100: 0}.get(item.get('power_level'))
    category = item.get('category_id')
    if raid is None or category not in (1, 2, 3):
        return None
    slot = item.get('type_id', 0) - (1, 8, 15)[category - 1]
    if slot not in range(6):
        return None
    return 60399 + raid + 6 * (category - 1) + _IMPRINT_PLACE_BY_SLOT[slot]


def price_in_imprints(record, items_by_id):
    """Set the imprint price of the raid armor pieces of `IMPRINT_VENDORS`, once in the basis; other records pass."""
    if record.get('creature_id') not in IMPRINT_VENDORS:
        return record
    note = ('Each piece costs one imprint of its slot, armor weight and raid, as the page shows. '
            'The page also lists the 36 imprints; they are left off here (designed).')
    if note not in record.get('basis', ''):
        record['basis'] = '%s %s' % (record['basis'], note)
    items = []
    for entry in record.get('items', []):
        item_id = entry['item_id']
        if item_id in IMPRINTS:
            if item_id in IMPRINT_GLORY:
                entry['retail_costs'] = [{'currency': 7, 'amount': IMPRINT_GLORY[item_id]}]
                items.append(entry)
            continue
        imprint = imprint_for(items_by_id.get(item_id, {}))
        if imprint is not None:
            entry['retail_costs'] = [{'item': imprint, 'amount': 1}]
        items.append(entry)
    record['items'] = items
    return record


def apply_removals(record):
    """Drop `REMOVED_ITEMS` from a stock record and, when one was there, say so once in its basis."""
    gone = [e['item_id'] for e in record.get('items', []) if e['item_id'] in REMOVED_ITEMS]
    if not gone:
        return record
    record['items'] = [e for e in record['items'] if e['item_id'] not in REMOVED_ITEMS]
    for item_id in gone:
        note = REMOVED_ITEMS[item_id]
        if note not in record['basis']:
            record['basis'] = '%s %s' % (record['basis'], note)
    return record


# Reputation vendors keep the goods they have; the recorded lists stay in the file for later. A vendor of these types
# has the list of its type and, of the list Jabbithole's database recorded for it, the goods below. The whole recorded
# list is in the record under `recorded`, which nothing serves.
REPUTATION_TYPES = ('reputation', 'deradune_rep')
ADDED_GOODS = {
    12048, 28551, 36572,
    14840, 14841, 14881, 14882, 14963, 14976, 49146, 49147, 49152, 49153, 49154, 49155,
    14428, 14461, 18563, 18566, 18605, 18606,
}


def keep_recorded_list(recorded, own_items):
    """(provenance, basis, items, record) of a reputation vendor: `own_items` (the list of its type) and the
    `ADDED_GOODS` of the recorded list; `recorded` is the database's (provenance, basis, items), kept whole in `record`."""
    provenance, basis, items = recorded
    own = {e['item_id'] for e in own_items}
    added = [e for e in items if e['item_id'] in ADDED_GOODS and e['item_id'] not in own]
    note = (' Added: %d of the %d goods Jabbithole\'s database recorded here. The recorded list stays in the file for '
            'later.' % (len(added), len(items)))
    return ('guess', guess_basis() + note, own_items + added,
            {'provenance': provenance, 'basis': basis, 'items': items})


def archived_basis(fact_rec, count):
    stock = fact_rec['stock']
    return ('Archived Jabbithole vendor page "%s" (%s, snapshot %s, %s): the %d items it lists, in its order, '
            'with the prices it showed. %s' % (
                fact_rec['match']['page'], fact_rec['match'].get('jabbithole_zone') or 'zone not named',
                stock['snapshot'][:10], stock['game_version'], count, stock['source']))


def archived_from_facts(vendors, facts, items_by_id):
    """creature id -> (basis, items) for the vendors with an archived page, and the count of unknown items."""
    out, dropped = {}, 0
    for vendor in vendors:
        fact_rec = facts.get(str(vendor['creature_id']))
        if fact_rec and fact_rec.get('stock', {}).get('value'):
            items, unknown = retail_record(fact_rec, items_by_id)
            dropped += unknown
            out[vendor['creature_id']] = (archived_basis(fact_rec, len(items)), items)
    return out, dropped


def archived_from_stock(document):
    """The same, read back from the archived pages' `reference` records of a committed vendor_stock.json.
    Keyed by creature, not by `vendor_id`: a vendor added to npc_vendors.json shifts the ids after it."""
    return {r['creature_id']: (r['basis'], r['items'])
            for r in document.get('vendor_stock', [])
            if r['provenance'] == 'reference' and not r['basis'].startswith(DATABASE_BASIS)}


def one_vendor_of_the_name(rec):
    """Whether a list matched by stock rests on a single vendor: no second one of the name agrees with it."""
    return rec['match'] == 'stock' and rec.get('vendors', 0) < 2


def database_basis(rec, count):
    if one_vendor_of_the_name(rec):
        # Neither the name nor the slug (which spells it) is written: a basis holds no client text.
        return ('%s (its users\' copy, "data reloaded"): the list of the one vendor of the same name (Jabbithole '
                'creature %d, world %s): the %d items it lists, in its order, with the prices it recorded in credits. '
                'Neither the world nor a unique name says that vendor is ours, and no second one agrees with it, so that '
                'ours sold the same is a guess. Collected from the retail game by Jabbithole\'s contributors.' % (
                    DATABASE_BASIS, rec['jabbithole_id'],
                    rec['world'] if rec['world'] is not None else 'not named', count))
    if rec['match'] == 'stock':
        return ('%s (its users\' copy, "data reloaded"): the list every Jabbithole vendor named "%s" sold (%d vendors, '
                'the same items at each, matched by stock: neither its world nor a unique name picked one), here as vendor %d, %s, '
                'world %s: the %d items it lists, in its order, with the prices it recorded in credits. Collected from '
                'the retail game by Jabbithole\'s contributors.' % (
                    DATABASE_BASIS, rec['name'], rec.get('vendors', 0), rec['jabbithole_id'], rec['jabbithole_slug'],
                    rec['world'] if rec['world'] is not None else 'not named', count))
    return ('%s (its users\' copy, "data reloaded"): vendor "%s" (Jabbithole creature %d, %s, world %s, matched '
            'by %s): the %d items it lists, in its order, with the prices it recorded in credits. Collected from the '
            'retail game by Jabbithole\'s contributors.' % (
                DATABASE_BASIS, rec['name'], rec['jabbithole_id'], rec['jabbithole_slug'],
                rec['world'] if rec['world'] is not None else 'not named', rec['match'], count))


def database_provenance(rec):
    """`reference` for the vendor's own list; for one matched by stock (its name's list, not its own) `derived`, or
    `guess` where only one vendor has the name."""
    if one_vendor_of_the_name(rec):
        return 'guess'
    return 'derived' if rec['match'] == 'stock' else 'reference'


def database_from_dump(vendors, records, items_by_id):
    """creature id -> (provenance, basis, items) for the vendors Jabbithole's database matched, and the count of
    unknown items."""
    out, dropped = {}, 0
    for vendor in vendors:
        rec = records.get(str(vendor['creature_id']))
        if not rec or not rec['items']:
            continue
        items, unknown = retail_record({'stock': {'value': rec['items']}}, items_by_id)
        dropped += unknown
        if items:
            out[vendor['creature_id']] = (database_provenance(rec), database_basis(rec, len(items)), items)
    return out, dropped


def database_from_stock(document):
    """The same, read back from the database's records of a committed vendor_stock.json (by creature): `reference`,
    or `derived` or `guess` where the list was matched by stock. The basis tells such a guess from the lists the rules
    choose, which are made anew. A reputation vendor's is under `recorded` (`keep_recorded_list`)."""
    recorded = ((r['creature_id'], r.get('recorded', r)) for r in document.get('vendor_stock', []))
    return {creature: (r['provenance'], r['basis'], r['items']) for creature, r in recorded
            if r['basis'].startswith(DATABASE_BASIS)}


def explicit_client_prices(rows):
    """item id -> [[currency type id, amount], ...] for the items whose Item2 row names a buy currency."""
    out = {}
    for r in rows:
        pairs = [[r['currencyTypeId%d' % k], r['currencyAmount%d' % k]] for k in (0, 1) if r['currencyTypeId%d' % k]]
        if pairs:
            out[r['ID']] = pairs
    return out


def filter_guess_items(items, texts, client_prices, values, stacks=None, sell_share=None):
    """The generated rows a guessed vendor may offer: name and a usable price both pass (see guess_item_ok)."""
    return [i for i in items
            if guess_item_ok(i, item_name(i, texts), client_prices, values, stacks, sell_share)]


def plain_entry(item_id):
    return {'item_id': item_id, 'quantity': -1, 'price_multiplier': 1.0}


def build_stock(items, vendors, entity_vendors, archived, price_rows, texts, families, categories, types,
                formula, database=None, sell_share=None):
    """Every vendor's record: NexusForever's captured row (`derived`), else its archived page (`reference`),
    else its list in Jabbithole's database (`reference`, or `derived` where every vendor of its name sold one
    list, or `guess` where only one vendor has the name), else the list of the vendor it copies (`derived`),
    else the list the rules choose (`guess`). `archived` maps a creature id to that list's (basis, items),
    `database` to its (provenance, basis, items).
    """
    database = database or {}
    items_by_id = {i['id']: i for i in items}
    client_prices = explicit_client_prices(price_rows)
    values = ItemValue(families, categories, types, formula)
    stacks = {r['ID']: r.get('buyFromVendorStackCount') or 1 for r in price_rows}
    entity_by_creature = {e['ID']: e for e in entity_vendors}

    items_by_family = defaultdict(list)
    for item in items:
        items_by_family[item.get('family_id', 0)].append(item)

    def of_its_type(vendor):
        """The list the rules choose for a vendor of this type."""
        rule = VENDOR_TYPE_RULES.get(vendor['vendor_type'], DEFAULT_RULE)
        candidate_items = []
        for family_id in rule.get('families', []):
            candidate_items.extend(items_by_family.get(family_id, []))
        return [plain_entry(item['id']) for item in
                filter_guess_items(filter_items(candidate_items, rule), texts, client_prices, values,
                                   stacks, sell_share)]

    stock = []
    for vendor in vendors:
        record = {'vendor_id': vendor['id'], 'creature_id': vendor['creature_id'],
                  'vendor_type': vendor['vendor_type']}
        # The vendor's name is the client's text: resolve it from the text id the vendor record
        # keeps (npc_vendors.json stores ids, not strings), as build_inventories does.
        name = vendor_name(vendor, texts)
        if name:
            record['name'] = name

        entity = entity_by_creature.get(vendor['creature_id'])
        if entity:
            offered = [plain_entry(entry['item_id']) for entry in entity['items'] if entry['item_id'] in items_by_id]
            record['provenance'] = 'derived'
            record['basis'] = entity_vendor_basis(name or 'creature %d' % vendor['creature_id'],
                                                  len(entity['items']))
        elif vendor['creature_id'] in archived:
            record['provenance'] = 'reference'
            record['basis'], record['items'] = archived[vendor['creature_id']]
            stock.append(price_in_imprints(apply_removals(record), items_by_id))
            continue
        elif vendor['creature_id'] in database:
            recorded = database[vendor['creature_id']]
            if vendor['vendor_type'] in REPUTATION_TYPES:
                record['provenance'], record['basis'], record['items'], record['recorded'] = \
                    keep_recorded_list(recorded, of_its_type(vendor))
            else:
                record['provenance'], record['basis'], record['items'] = recorded
            stock.append(apply_removals(record))
            continue
        else:
            record['provenance'] = 'guess'
            record['basis'] = guess_basis()
            offered = of_its_type(vendor)

        record['items'] = offered
        stock.append(apply_removals(record))

    copy_same_vendors(stock)

    by_prov = defaultdict(int)
    for record in stock:
        by_prov[record['provenance']] += 1
        # Only an archived record cites a page.
        assert (record['provenance'] == 'reference' and not record['basis'].startswith(DATABASE_BASIS)) \
            or 'http' not in json.dumps(record), record['vendor_id']

    return {
        'vendor_stock': stock,
        'metadata': {
            'total_vendors': len(vendors),
            'total_items': len(items),
            'generated_by': 'tools/vendor_inventory_generator.py',
            'vendors_by_provenance': dict(sorted(by_prov.items())),
            'source_ranking': [
                'client tables (items, Item2VendorPrice, item and vendor name texts)',
                'NexusForever world database vendor rows (entity_vendors.json, one captured vendor)',
                'archived Jabbithole vendor pages, 2014-2017, collected from the retail game by its contributors, '
                'with thanks (reference)',
                "Jabbithole's database, its users' copy, for the vendors with no archived page (reference), and for a "
                "vendor it did not see whose name's vendors all sold one list (derived, or guess where the name has only "
                "one vendor)",
                "the same vendor in the capital, for its housing copy (derived)",
                'inference from vendor type (guess)',
            ],
        },
    }


def main():
    check = '--check' in sys.argv[1:]
    selftest = '--selftest' in sys.argv[1:]
    items = load_json(ITEMS_FILE).get('items', [])
    vendors = load_json(VENDORS_FILE).get('npc_vendors', [])
    entity_vendors = load_json(ENTITY_VENDORS_FILE).get('entity_vendors', [])
    price_rows = load_json(PRICES_FILE).get('item2vendorprice', [])
    texts = load_json(TEXTS_FILE).get('texts', {})
    families = load_json(FAMILIES_FILE).get('item2family', [])
    categories = load_json(CATEGORIES_FILE).get('item2category', [])
    types = load_json(TYPES_FILE).get('item2type', [])
    formulas = {r['ID']: r for r in load_json(FORMULAS_FILE).get('gameformula', [])}
    formula = formulas[VALUE_FORMULA]

    if selftest:
        return selftest_filter(items, texts, price_rows, families, categories, types, formula,
                               formulas[SELL_FORMULA]['datafloat0'])

    # The harvested page facts where this checkout has them, else the records already committed.
    if os.path.exists(FACTS_FILE):
        facts = load_json(FACTS_FILE).get('creatures', {})
        archived, dropped = archived_from_facts(vendors, facts, {i['id']: i for i in items})
        print('Retail items our Item2 table does not have (dropped): %d' % dropped)
    else:
        archived = archived_from_stock(load_json(STOCK_FILE))
    if os.path.exists(DATABASE_FILE):
        records = load_json(DATABASE_FILE).get('creatures', {})
        database, dropped = database_from_dump(vendors, records, {i['id']: i for i in items})
        print("Jabbithole database items our Item2 table does not have (dropped): %d" % dropped)
    else:
        database = database_from_stock(load_json(STOCK_FILE))
    stock_output = build_stock(
        items, vendors, entity_vendors, archived, price_rows, texts, families, categories, types, formula,
        database, formulas[SELL_FORMULA]['datafloat0'])

    stock_text = json.dumps(stock_output, indent=2)

    if check:
        if (open(STOCK_FILE).read() if os.path.exists(STOCK_FILE) else '') != stock_text:
            print('stale: apps/bezgelor_data/priv/data/vendor_stock.json (run tools/vendor_inventory_generator.py)')
            return 1
        print('vendor stock is up to date')
        return 0

    with open(STOCK_FILE, 'w') as f:
        f.write(stock_text)
    stock = stock_output['vendor_stock']
    print('Wrote %d stock records to %s' % (len(stock), STOCK_FILE))
    print('Stock by provenance: %s' % stock_output['metadata']['vendors_by_provenance'])
    print('%d/%d vendors have stock items' % (sum(1 for inv in stock if inv['items']), len(stock)))
    return 0


def selftest_filter(items, texts, price_rows, families, categories, types, formula, sell_share=None):
    """Check the value formula and the name filter without touching the generated file (`--selftest`)."""
    values = ItemValue(families, categories, types, formula)
    client_prices = explicit_client_prices(price_rows)
    by_id = {i['id']: i for i in items}

    # The value curve: GameFormula 1078 is f32(7.5 x powerLevel^2) for a quality-1 item, x quality x multipliers.
    sample = by_id[1]
    expected = int(f32(f32(f32(7.5 * (sample['power_level'] ** 2)) * sample['quality_id']) *
                       values.multiplier(sample)))
    assert values.amount(sample) == max(expected, 1), 'value curve differs for item 1'

    # The name filter: a placeholder row is dropped even when the client would price it.
    good = next(i for i in items if any(a > 0 for _, a in client_prices.get(i['id'], [])))
    for bad in ('Deprecated Wildstar Item', 'DEPRECATED Sword', '[PH] Sword', 'zz test', 'TEST item'):
        assert not guess_item_ok(good, bad, client_prices, values), bad
    assert guess_item_ok(good, 'A Real Item', client_prices, values)

    # A row with no client price and no multiplier (raw value 0) is dropped; one with a client price survives.
    unpriced = next(i for i in items
                    if not any(a > 0 for _, a in client_prices.get(i['id'], [])) and values.amount_raw(i) == 0)
    assert not guess_item_ok(unpriced, 'A Real Item', client_prices, values)
    priced = next(i for i in items if any(a > 0 for _, a in client_prices.get(i['id'], [])))
    assert guess_item_ok(priced, 'A Real Item', client_prices, values)

    # A row sold in a stack is checked against its stack and left out (item 4083: 20 units).
    stacks = {r['ID']: r.get('buyFromVendorStackCount') or 1 for r in price_rows}
    if sell_share is not None:
        row = by_id[4083]
        assert not guess_item_ok(row, 'A Real Item', client_prices, values, stacks, sell_share)
        assert guess_item_ok(row, 'A Real Item', client_prices, values)
        assert not stack_row_left_out(by_id[1], values, stacks, sell_share)

    # The generated file holds no dropped name at all.
    inventory = load_json(STOCK_FILE)['vendor_stock']
    for inv in inventory:
        if inv['provenance'] != 'guess':
            continue
        for entry in inv['items']:
            assert not item_name(by_id[entry['item_id']], texts).startswith(DEPRECATED_PREFIXES), \
                'vendor %s still offers %s' % (inv['vendor_id'], entry['item_id'])

    print('vendor generator self-test is clean')
    return 0


if __name__ == '__main__':
    sys.exit(main())
