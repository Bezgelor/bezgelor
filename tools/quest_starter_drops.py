#!/usr/bin/env python3
"""Which creature drops the item that starts a quest (`apps/bezgelor_data/priv/data/quest_starter_drops.json`).

Some quests have no quest giver: the player gets the quest from an item in the bags (Quest2
`preq_item`, whose Item2 `quest2IdActivation` is the quest; for a few quests only the item names the
quest, `linked_quests`). The item is a trophy from a named
creature ("You've recovered a Soul Stone from Gloomstone's pile of rubble"), and the client has no
table saying what drops it. This tool names the dropping creature for every such quest, all levels,
from the best source available:

  * `reference` (`NAMED_DROPPERS`) - an item listed there drops from the creature written there, with its basis, and no
    other source is asked: its item page maps only to an "Invisible Loot Unit", and the archive names the creature as well.
  * `attested` - an archived Jabbithole NPC page's drop list holds the item. The page is mapped to a
    Creature2 id by the ground-truth pass (`tools/ground_truth/build_facts.py`, its name+zone matcher);
    `ground_truth/jabbithole_drops.json` is that result, keyed by Creature2 id, and is read here.
    `basis` names the page (its slug and snapshot).
  * `reference` (item page) - no NPC page lists the item, but the archived Jabbithole ITEM page has a "Dropped by"
    table. `ground_truth/jabbithole_item_drops.json` holds those droppers, already mapped to Creature2 ids by
    the same conservative matcher (`build_facts.match_droppers`); `basis` names the item page (slug and
    snapshot). A dropper that has no spawn anywhere in our spawn data is still listed, but the summary counts
    those quests apart ("placed but no dropper spawns"): the item is named, yet still unobtainable.
  * `derived` - the quest's own text (`Quest2.localizedTextIdText`) names the creature with
    `$(creature=N)`, minus every creature that gives or receives any quest (`Creature2`
    `questIdGiven`/`questIdReceive`, or a description marking a quest giver or receiver): those are the people an item is taken to, not the thing it came from
    (6013's text names the Protostar Housing Specialist 3090, who receives the Exile deed quest 1177). Several ids are kept; the
    creature may have no spawn anywhere (that is a placement question, not this one).
  * `derived` (the unit's gate) - a unit's own prerequisite (Creature2 `prerequisiteIdAnimState`, `prerequisiteIdVisibility`
    or `prerequisiteIdActivateSpell00`-`03`, nested ones followed) asks that the quest is untaken and that the player does
    not hold the item: the unit hands the item out (the Alchemist's Notes 31162 of Warning Signs 6658, the Mask of Life
    39756 of 7987, "Quest Giver" in its description). Asked before the quest's text, after the archived pages.
  * none of these, or a quest only its item names and no page has a dropper for - the quest is listed under `unplaced` with the reason.

The file carries ids only: no client text (the data files name things by id; `BezgelorData.Names`
resolves a name). Every entry is a designed value (docs/design/designed-values.md, "Quest starter
drops"): the item always drops, once, while the quest is not taken (the sweep's kills are one-shot).

    python3 -I tools/quest_starter_drops.py [--out FILE] [--check]

`--check` exits 1 when the committed file would change.
"""
import argparse
import collections
import json
import re
import sys

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / 'apps' / 'bezgelor_data' / 'priv' / 'data'
OUT = DATA / 'quest_starter_drops.json'

# `$(creature=123)`, `$p(creature= 123)`, `$m(creature=123 )`: the client's text markup for a creature.
CREATURE = re.compile(r'\$[a-z]*\(creature=\s*(\d+)\s*\)')

# Journey (task) quests and event quests are started from items too, but a quest of any type with a
# starter item is in scope: the sweep meets them all.
GIVER_KEYS = ['questIdGiven%02d' % i for i in range(25)]
RECEIVER_KEYS = ['questIdReceive%02d' % i for i in range(25)]


def load(name):
    with open(DATA / name, encoding='utf8') as f:
        doc = json.load(f)
    return doc


def table(name, key):
    return load(name)[key]


def starter_quests(quests, activations):
    """(quest_id, item_id) for every quest whose `preq_item` names it in Item2 `quest2IdActivation`."""
    by_item = {row['ID']: row.get('quest2IdActivation', 0) for row in activations}
    return [(row['ID'], row['preq_item']) for row in quests
            if row.get('preq_item') and by_item.get(row['preq_item']) == row['ID']]


# Quest2 `type` 11: a task, which the client's zone map offers without a giver or an item.
TASK = 11


# Added to the basis of a quest only its item names: the page tells the creature, not how often it drops the item.
CERTAIN = (' (%d of the %d drops recorded there); that it drops at the first kill, for whoever can start the quest, is our '
           'choice (docs/design/designed-values.md)')


def linked_quests(quests, activations, givers):
    """(quest_id, item_id) for every quest that only its item names: Quest2 `preq_item` is empty, no creature gives the
    quest and the map does not offer it, but an Item2 has it as `quest2IdActivation` (Stonefist's Heart 12648 starts
    A Heart of Stone 4968). `BezgelorWorld.Quest.Info.starter_items/1` has the same rule."""
    alone = {row['ID'] for row in quests
             if not row.get('preq_item') and row.get('type') != TASK and not givers.get(row['ID'])}
    return [(row['quest2IdActivation'], row['ID']) for row in activations if row.get('quest2IdActivation') in alone]


def relations(creatures):
    """(givers, receivers): quest id -> set of Creature2 ids."""
    givers = collections.defaultdict(set)
    receivers = collections.defaultdict(set)
    for c in creatures:
        cid = c.get('ID')
        for key in GIVER_KEYS:
            qid = c.get(key, 0)
            if qid:
                givers[qid].add(cid)
        for key in RECEIVER_KEYS:
            qid = c.get(key, 0)
            if qid:
                receivers[qid].add(cid)
    return givers, receivers


def drop_pages(drops_facts):
    """item id -> [(creature_id, page slug, snapshot, recorded, of)] from `ground_truth/jabbithole_drops.json`: how many
    of the page's recorded drops were the item, and all the drops it recorded (a share of drops, not of kills)."""
    by_item = collections.defaultdict(list)
    for cid, rec in drops_facts.get('creatures', {}).items():
        source = rec['drops']['source']
        slug = source.rstrip('/').rsplit('/', 1)[-1]
        snapshot = rec['drops'].get('snapshot', '')
        of = rec['drops']['value']['of']
        for item_id, recorded in rec['drops']['value']['items']:
            by_item[item_id].append((int(cid), slug, snapshot, recorded, of))
    return by_item


def item_page_droppers(item_facts):
    """item id -> (item page slug, snapshot, [Creature2 ids, sorted]) from `ground_truth/jabbithole_item_drops.json`.
    Droppers the matcher could not map (no ids) are skipped; an item with none is absent."""
    out = {}
    for item_id, rec in item_facts.get('items', {}).items():
        ids = []
        for row in rec['droppers']['value']['rows']:
            for cid in row['creature_ids']:
                if cid not in ids:
                    ids.append(cid)
        if ids:
            out[int(item_id)] = (rec['page'], rec['droppers'].get('snapshot', ''), sorted(ids))
    return out


def spawned_creatures():
    """Every Creature2 id that stands somewhere in our spawn data: the sniffed spawns, the designed spawns and the
    creatures the instance definitions place."""
    ids = set()
    for zs in load('creature_spawns.json')['zone_spawns']:
        ids.update(sp['creature_id'] for sp in zs['creature_spawns'])
    ids.update(sp['creature_id'] for sp in load('designed_spawns.json')['spawns'])

    def walk(o):
        if isinstance(o, dict):
            for k, v in o.items():
                if k in ('creature_id', 'boss_creature_id') and isinstance(v, int):
                    ids.add(v)
                elif k == 'creature_ids' and isinstance(v, list):
                    ids.update(x for x in v if isinstance(x, int))
                else:
                    walk(v)
        elif isinstance(o, list):
            for v in o:
                walk(v)

    for path in sorted((DATA / 'instances').glob('*.json')):
        with open(path, encoding='utf8') as f:
            walk(json.load(f))
    return ids


GATE_KEYS = ['prerequisiteIdAnimState', 'prerequisiteIdVisibility'] + ['prerequisiteIdActivateSpell%02d' % i for i in range(4)]
# PrerequisiteType: QuestState, OtherPrerequisite, ItemOnCharacter; comparisons Equal and NotEqual.
QUEST_STATE, OTHER_PREREQUISITE, ITEM_ON_CHARACTER = 6, 11, 14
EQUAL, NOT_EQUAL = 1, 2


def gate_conditions(prerequisites, pid, depth=4):
    """The conditions of Prerequisite `pid` as {(type, comparison, object, value)}. A row whose conditions are alternatives
    (flags bit 0) asks for none of them by itself, and gives none."""
    row = prerequisites.get(pid)
    if not row or depth == 0 or row.get('flags', 0) & 1:
        return set()
    out = set()
    for i in range(3):
        kind = row.get('prerequisiteTypeId%d' % i, 0)
        comparison = row.get('prerequisiteComparisonId%d' % i, 0)
        obj, value = row.get('objectId%d' % i, 0), row.get('value%d' % i, 0)
        if kind == OTHER_PREREQUISITE and comparison == EQUAL:
            out |= gate_conditions(prerequisites, obj or value, depth - 1)
        elif kind:
            out.add((kind, comparison, obj, value))
    return out


def gated_givers(creatures, prerequisites, starters):
    """quest id -> [Creature2 ids] whose gate asks that the quest is untaken and its starter item is not held."""
    out = collections.defaultdict(list)
    for c in creatures:
        for key in GATE_KEYS:
            asks = gate_conditions(prerequisites, c.get(key, 0))
            for quest_id, item_id in starters:
                if (QUEST_STATE, EQUAL, quest_id, 0) in asks and (ITEM_ON_CHARACTER, NOT_EQUAL, 0, item_id) in asks:
                    if c['ID'] not in out[quest_id]:
                        out[quest_id].append(c['ID'])
    return {q: sorted(ids) for q, ids in out.items()}


# Starter quests left unplaced on purpose; the reason is added to the generator's `unplaced` text.
KNOWN_UNPLACED = {
    3895: 'probably cut content: the item (7099) has no dropper on any archived page and no creature in the quest text',
    6013: "the Dominion housing deed (Settle Nexus Deed); its archived item page lists no source and the quest "
          "text speaks of Protostar's housing offer, so it most likely arrived by mail",
    9760: "a Shade's Eve holiday gourd, which arrives by mail rather than from a creature",
    9761: "a Shade's Eve holiday gourd, which arrives by mail rather than from a creature",
}


# Items whose archived item page maps only to an "Invisible Loot Unit", which stands for the loot of another creature,
# where the archive names that creature as well: item -> ([Creature2 ids], basis). (61397, the dropper of the Eldan
# Leadership Talismans 41239 and 41240, stays: the archive names no other for them.)
NAMED_DROPPERS = {
    42284: ([52295], 'Datacube https://datacube.nexus/#/creatures/22134 (the Jabbithole archive), Elyona the Mad: 6,355 of '
                     'them from her; its item page heart-of-elyona-the-mad-42284 maps only to the Invisible Loot Unit 42806'),
}


QUEST_NPC_DESCRIPTION = re.compile(r'Quest (Giver|Receiver)')


def described_quest_npcs(creatures):
    """Creatures whose Creature2 description marks a quest giver or receiver. Many have no
    questIdGiven/questIdReceive link (3090, 'Q1177 - Quest Receiver - Protostar Housing Specialist');
    no archived page records one as a dropper."""
    return {c['ID'] for c in creatures if QUEST_NPC_DESCRIPTION.search(c.get('description') or '')}


def derived_creatures(text, quest_npcs):
    """The creatures the text names that give or receive no quest, in text order."""
    seen = []
    for m in CREATURE.finditer(text or ''):
        cid = int(m.group(1))
        if cid not in seen and cid not in quest_npcs:
            seen.append(cid)
    return seen


def build(texts=None, spawned=None):
    quests = table('quests.json', 'quest2')
    activations = table('Item2QuestActivation.json', 'item2questactivation')
    creatures = []
    for part in range(1, 5):
        creatures.extend(table('creatures_part%d.json' % part, 'creature2'))
    givers, receivers = relations(creatures)
    quest_npcs = set().union(*givers.values(), *receivers.values()) | described_quest_npcs(creatures)
    by_item = drop_pages(load('ground_truth/jabbithole_drops.json'))
    by_item_page = item_page_droppers(load('ground_truth/jabbithole_item_drops.json'))
    starters = sorted(starter_quests(quests, activations))
    linked = sorted(linked_quests(quests, activations, givers))
    prerequisites = {row['ID']: row for row in table('prerequisites.json', 'prerequisite')}
    gated = gated_givers(creatures, prerequisites, starters)
    if spawned is None:
        spawned = spawned_creatures()
    if texts is None:
        texts = table('texts.json', 'texts')

    entries, unplaced = [], []
    for quest_id, item_id in sorted(starters + linked):
        if item_id in NAMED_DROPPERS:
            creature_ids, basis = NAMED_DROPPERS[item_id]
            entries.append({'quest_id': quest_id, 'item_id': item_id, 'creature_ids': creature_ids,
                            'basis': basis, 'provenance': 'reference'})
            continue

        pages = by_item.get(item_id, [])
        if pages:
            creature_ids = sorted({cid for cid, *_page in pages})
            first = pages[0]
            basis = ('Jabbithole NPC page %s (snapshot %s) lists item %d among its drops'
                     % (first[1], first[2], item_id))
            if (quest_id, item_id) in linked:
                basis += CERTAIN % (first[3], first[4])
            entries.append({'quest_id': quest_id, 'item_id': item_id, 'creature_ids': creature_ids,
                            'basis': basis, 'provenance': 'reference'})
            continue

        if item_id in by_item_page:
            slug, snapshot, creature_ids = by_item_page[item_id]
            basis = ('Jabbithole item page %s (snapshot %s) lists %s in its Dropped-by table'
                     % (slug, snapshot, ', '.join('creature %d' % c for c in creature_ids)))
            entries.append({'quest_id': quest_id, 'item_id': item_id, 'creature_ids': creature_ids,
                            'basis': basis, 'provenance': 'reference'})
            continue

        if (quest_id, item_id) in linked:
            unplaced.append({'quest_id': quest_id, 'item_id': item_id,
                             'reason': 'only item %d names the quest (Quest2 has no preq_item), and no archived Jabbithole NPC '
                                       'page lists the item' % item_id})
            continue

        if quest_id in gated:
            ids = gated[quest_id]
            basis = ('the gate of %s asks that quest %d is untaken and item %d is not held: the unit hands the item out'
                     % (', '.join('creature %d' % i for i in ids), quest_id, item_id))
            entries.append({'quest_id': quest_id, 'item_id': item_id, 'creature_ids': ids,
                            'basis': basis, 'provenance': 'derived'})
            continue

        row = next(q for q in quests if q['ID'] == quest_id)
        text = texts.get(str(row.get('localizedTextIdText')))
        ids = derived_creatures(text, quest_npcs)
        if ids:
            basis = ('Quest2 %d localizedTextIdText %d names %s; creatures that give or receive a quest are excluded'
                     % (quest_id, row.get('localizedTextIdText', 0),
                        ', '.join('creature %d' % i for i in ids)))
            entries.append({'quest_id': quest_id, 'item_id': item_id, 'creature_ids': ids,
                            'basis': basis, 'provenance': 'derived'})
            continue

        if not text:
            reason = 'no Jabbithole NPC or item page lists item %d, and Quest2 has no text (localizedTextIdText %d)' % (
                item_id, row.get('localizedTextIdText', 0))
        else:
            reason = ('no Jabbithole NPC or item page lists item %d, and the quest text names no creature that '
                      'gives or receives no quest (its givers %s and receivers %s)'
                      % (item_id, sorted(givers[quest_id]) or 'none', sorted(receivers[quest_id]) or 'none'))
        if quest_id in KNOWN_UNPLACED:
            reason += '; ' + KNOWN_UNPLACED[quest_id]
        unplaced.append({'quest_id': quest_id, 'item_id': item_id, 'reason': reason})

    doc = {
        '_comment': ('The creature that drops the item starting a quest (Quest2 preq_item whose Item2 '
                     'quest2IdActivation is the quest, or an item that alone names it): generated by tools/quest_starter_drops.py, checked in so '
                     'each dropper can be reviewed and edited. Every entry is a designed value '
                     '(docs/design/designed-values.md, "Quest starter drops"): it drops once while the quest is not '
                     'taken, and `basis` says where the creature comes from (an archived Jabbithole NPC or item page, or the '
                     "quest's own text, or the gate of the unit that hands it out)."),
        'drops': entries,
        'unplaced': unplaced,
    }
    return doc, spawned


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', default=str(OUT))
    ap.add_argument('--check', action='store_true', help='exit 1 when the committed file would change')
    args = ap.parse_args()

    doc, spawned = build()
    body = json.dumps(doc, indent=1) + '\n'

    counts = collections.Counter(e['provenance'] for e in doc['drops'])
    print('%d quest starter drops (%d reference, %d derived), %d unplaced'
          % (len(doc['drops']), counts['reference'], counts['derived'], len(doc['unplaced'])))
    unspawned = [e for e in doc['drops'] if not spawned.intersection(e['creature_ids'])]
    print('%d placed but no dropper spawns (still unobtainable): quests %s'
          % (len(unspawned), sorted(e['quest_id'] for e in unspawned)))

    if args.check:
        current = Path(args.out).read_text(encoding='utf8') if Path(args.out).exists() else None
        if current != body:
            print('%s is stale: re-run tools/quest_starter_drops.py' % args.out)
            return 1
        return 0

    Path(args.out).write_text(body, encoding='utf8')
    return 0


if __name__ == '__main__':
    sys.exit(main())
