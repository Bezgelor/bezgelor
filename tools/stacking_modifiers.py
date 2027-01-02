#!/usr/bin/env python3
"""The property modifiers that grow with their aura's stacks
(`apps/bezgelor_data/priv/data/designed_stacking_modifiers.json`).

A stack group (Spell4StackGroup) says how often a spell can lie on a unit, not whether its amounts grow: no column of
Spell4Effects does. The tooltips do. Holy Roller's buff (Spell4 61352, row 149377) reads "Increases Support Power by
$(eff=149377.data02pctAdd) per stack"; its AMP reads "... Stacks $(spell=61352.sc) times".

The rule (derived; docs/design/designed-values.md, "Property modifiers grow with their stacks when the tooltip says
so"): a UnitPropertyModifier row (effectType 11) of a spell in a stack group that counts (cap above 1, type not 4 or
5) grows with the stacks when an en-US text

  * prints the row's amount (`eff=<row>.data02..`, `data03..` or `data04..`) and says "per stack" or "each stack" in the
    same sentence; or
  * prints the row's amount and then says "Stacks N times" (N the spell's `sc` token or a number), with no amount of
    another spell between; or
  * says "Stacks $(spell=<spell>.sc) times" while another text prints the row's amount (the AMPs that print the buff's
    own tooltip: Indomitable);

and so does a row of the same spell with the same amount, time and condition as such a row (one line of the tooltip for
the three schools of damage, or for Assault and Support Power). A row whose sentence names no stacks stays as it is,
also beside one that does (Overload's Threat, 199168).

A row marked `"held": true` in the file waits for a measurement (docs/design/designed-values.md, the same entry). The
server leaves it at one application's amount. The marks are set by hand; this tool carries them over.

    python3 -I tools/stacking_modifiers.py [--data DIR] [--out FILE] [--check]

`--data` holds the tables `tools/extract/extract_all.py` writes; it defaults to $BEZGELOR_DATA_DIR, else
$XDG_DATA_HOME/bezgelor/data. `--check` exits 1 when the committed file would change (2 without the tables). The file
holds ids only.
"""
import argparse
import collections
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data', 'designed_stacking_modifiers.json')
DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')
TABLES = ('Spell4Effects', 'Spell4Aura', 'Spell4StackGroup', 'texts')

PROPERTY_MODIFIER = 11
UNGROUPED_TYPES = (4, 5)
AMOUNT = re.compile(r'eff=(\d+)\.(?:data0?[234]|input)', re.I)
ROW_AMOUNT = re.compile(r'eff=(\d+)\.data0?[234]', re.I)
PER_STACK = re.compile(r'\b(?:per|each) stack\b|\)per stack\b', re.I)
STACKS_TIMES = re.compile(r'\bstacks?(?: up to)? (?:\$\(spell=(\d+)\.sc\)|\d+) times', re.I)
SENTENCE = re.compile(r'\.\s|\n')


def load(data, name):
    with open(os.path.join(data, name + '.json'), encoding='utf-8') as f:
        rows = next(iter(json.load(f).values()))
    return dict(rows) if name == 'texts' and isinstance(rows, list) else rows


def stacking_spells(auras, groups):
    counting = {g['ID'] for g in groups
                if g.get('stackCap', 0) > 1 and g.get('stackTypeEnum', 0) not in UNGROUPED_TYPES}
    return {a['ID'] for a in auras if a.get('spell4StackGroupId', 2) in counting}


def named(texts, spell_of):
    """`{row: text id}` of the rows a text says grow, and `{spell: text id}` of the spells one says stack, and the
    rows any text prints the amount of."""
    rows, spells, printed = {}, {}, set()
    for tid, text in sorted((int(k), v) for k, v in texts.items() if isinstance(v, str)):
        # (a line break is written as a backslash and an n, which would run into the word after it)
        text = text.replace('\\n', '\n')
        printed.update(int(m[1]) for m in ROW_AMOUNT.finditer(text))
        if 'stack' not in text.lower():
            continue
        for sentence in SENTENCE.split(text):
            if PER_STACK.search(sentence):
                for m in ROW_AMOUNT.finditer(sentence):
                    rows.setdefault(int(m[1]), tid)
        for m in STACKS_TIMES.finditer(text):
            if m[1]:
                spells.setdefault(int(m[1]), tid)
            before = [int(a[1]) for a in AMOUNT.finditer(text, 0, m.start())]
            last = spell_of.get(before[-1]) if before else None
            for a in reversed(before):
                if spell_of.get(a) != last:
                    break
                rows.setdefault(a, tid)
    return rows, spells, printed


def shape(row):
    return tuple(row.get(k, 0) for k in ('dataBits02', 'dataBits03', 'dataBits04', 'durationTime', 'flags',
                                         'targetFlags', 'prerequisiteIdTargetApply'))


def build(effects, auras, groups, texts):
    stacking = stacking_spells(auras, groups)
    rows, spells, printed = named(texts, {e['ID']: e.get('spellId', 0) for e in effects})
    by_spell = collections.defaultdict(list)
    for e in effects:
        if e.get('effectType') == PROPERTY_MODIFIER and e.get('spellId', 0) in stacking:
            by_spell[e['spellId']].append(e)
    found = {}
    for spell, mine in by_spell.items():
        told = {}
        for e in mine:
            text = rows.get(e['ID']) or (spells.get(spell) if e['ID'] in printed else None)
            if text:
                told[e['ID']] = text
        alike = {shape(e): told[e['ID']] for e in reversed(mine) if e['ID'] in told}
        for e in mine:
            text = told.get(e['ID']) or alike.get(shape(e))
            if text:
                found[e['ID']] = {'effect_id': e['ID'], 'spell4_id': spell, 'text_id': text}
    return [found[k] for k in sorted(found)]


def document(rows, marked=()):
    head = {
        'provenance': 'derived',
        'basis': 'en-US tooltips that name an amount per stack, joined to Spell4Effects, Spell4Aura and '
                 'Spell4StackGroup by tools/stacking_modifiers.py',
    }
    lines = ',\n'.join('  ' + json.dumps({**r, 'provenance': 'derived', **({'held': True} if r['effect_id'] in marked else {})})
                       for r in rows)
    return '{\n' + ''.join(' %s: %s,\n' % (json.dumps(k), json.dumps(v)) for k, v in head.items()) + \
        ' "modifiers": [\n' + lines + '\n ]\n}\n'


def held(path):
    """The rows the file at `path` marks as held."""
    if not os.path.exists(path):
        return set()
    with open(path, encoding='utf-8') as f:
        return {r['effect_id'] for r in json.load(f)['modifiers'] if r.get('held')}


def main():
    p = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    p.add_argument('--data', default=os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(DATA_HOME, 'data'))
    p.add_argument('--out', default=OUT)
    p.add_argument('--check', action='store_true')
    a = p.parse_args()
    try:
        tables = [load(a.data, t) for t in TABLES]
    except OSError as e:
        print('No client tables: %s' % e, file=sys.stderr)
        return 2
    rows = build(*tables)
    if not rows:
        print('No text names an amount per stack: are the texts en-US?', file=sys.stderr)
        return 2
    text = document(rows, held(a.out))
    if a.check:
        with open(a.out, encoding='utf-8') as f:
            same = f.read() == text
        print('%s: %d rows, %s' % (os.path.relpath(a.out, ROOT), len(rows), 'current' if same else 'STALE'))
        return 0 if same else 1
    with open(a.out, 'w', encoding='utf-8') as f:
        f.write(text)
    print('%d rows of %d spells' % (len(rows), len({r['spell4_id'] for r in rows})))
    return 0


if __name__ == '__main__':
    sys.exit(main())
