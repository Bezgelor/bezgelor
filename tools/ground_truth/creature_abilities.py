#!/usr/bin/env python3
"""Build apps/bezgelor_data/priv/data/creature_abilities.json: which Spell4 ids each Creature2 casts in a fight
besides its auto-attack, merged from two sources (ids only: no names, no page text).

* jabbithole: the ability lists of the archived Jabbithole creature pages (`ground_truth/jabbithole_creatures.json`,
  built by tools/ground_truth/build_facts.py; read from the data directory). Jabbithole's contributors collected
  them from the retail game; with thanks.
* ours: spells creatures were seen casting in combat in retail packet captures by quanticascience (pull request
  #429: at least 5 casts by at least 2 units, at least 3 s apart, without the auto-attack), `--captured FILE` as
  that pull request's `creature_combat_abilities.json`: `{"creature_combat_abilities": {"<creature2>":
  [[spell4, gap_ms, self], ...]}}`. Only the ids are used. Without `--captured` the captured spells of the
  existing output are kept.

Captured spells win: where a creature has any, `abilities` is exactly those (`source` "ours", or "both" when a
page lists the creature too; `jabbithole_only` then names the page's spells that are not cast). The page list is
used only for a creature with no capture (`source` "jabbithole"). Records with `source` "designed" (hand-written
overrides) are kept as they are.

Left out of both sources: Spell4 ids missing from the client's table, and creatures that are summoned pets (the
Creature2 of a SummonPet effect: a player's pet casts its owner's tier of a spell, so captures pool many players).
The world leaves out more when it loads a list (auto-attacks, passives, proxied spells, hits with no warning).

Client tables (spells.json, Spell4Effects.json) are read from --data-dir (default BEZGELOR_DATA_DIR, else
$XDG_DATA_HOME/bezgelor/data, else priv/data).

    python3 -I tools/ground_truth/creature_abilities.py [--captured FILE] [--report FILE] [--check]
"""
import argparse
import json
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
PRIV = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
OUT = os.path.join(PRIV, 'creature_abilities.json')
DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')

NOT_ABILITY = re.compile(r'auto.?attack|\bpassive\b', re.I)  # as Zone.CreatureAbilityRotation @not_ability
EFFECT_PROXY = 26
EFFECT_SUMMON_PET = 98

SCHEMA = 'bezgelor.creature_abilities.v3'
BASIS = ('The client tables do not say which spells a creature casts (Creature2Action has no cast action). Two sources, '
         'by Creature2 id and Spell4 id: spells seen cast in combat in retail packet captures by quanticascience (pull '
         'request #429; the captures themselves are not published and we have not checked them against our own), which '
         'win wherever a creature has any; and, for the creatures with no capture, the archived Jabbithole creature '
         'pages (collected from the retail game by Jabbithole\'s contributors, with thanks).')
HOW_TO_READ = ('Keys of `creatures` are Creature2 ids. `abilities`: the Spell4 ids the creature may cast besides its '
               'auto-attack (the world leaves out auto-attacks, passives, spells with no effects, spells another listed '
               'spell proxies and hits that give no warning; BezgelorData.CreatureAbilities, '
               'BezgelorWorld.Zone.CreatureAbilityRotation). `source`: jabbithole (no capture; an archived page lists '
               'them), ours (captured; no page lists the creature), both (captured; a page lists the creature too, and '
               '`jabbithole_only` names the page spells that are not cast), or designed (a hand-written override: an '
               'empty list turns abilities off). `unwarned`: those of `abilities` a recording shows it cast although they '
               'hit as their telegraph appears; the world casts them. `opens`: the one of `abilities` recordings show it '
               'cast first in a fight. Rebuilt by tools/ground_truth/creature_abilities.py.')
CREDIT = ('quanticascience: the captured spells, from retail packet captures (pull request #429). Jabbithole '
          '(jabbithole.com), a community WildStar database (2014-2017), as archived by the Internet Archive: the '
          'creature ability lists its contributors collected from the retail game. With thanks to quanticascience, '
          'to Jabbithole and to everyone who contributed to it.')
CAPTURE_BASIS = ('Seen cast in combat in retail packet captures by quanticascience (#429: at least 5 casts by at least '
                 '2 units); not checked against captures of our own.')


def data_dir(arg):
    for d in (arg, os.environ.get('BEZGELOR_DATA_DIR'), os.path.join(DATA_HOME, 'data')):
        if d and os.path.exists(os.path.join(d, 'spells.json')):
            return d
    return PRIV


def resolve(ddir, name):
    for d in (ddir, PRIV):
        p = os.path.join(d, name)
        if os.path.exists(p):
            return p
    return None


def load(path):
    with open(path, encoding='utf8') as f:
        return json.load(f)


def client(ddir):
    spells = {s['id']: s for s in load(resolve(ddir, 'spells.json'))['spells']}
    effects = {}
    for e in load(resolve(ddir, 'Spell4Effects.json'))['spell4effects']:
        effects.setdefault(e.get('spellId', 0), []).append(e)
    pets = {e.get('dataBits00') for es in effects.values() for e in es if e.get('effectType') == EFFECT_SUMMON_PET}
    pets.discard(None)
    pets.discard(0)
    return spells, effects, pets


def jabbithole(path):
    out = {}
    for cid, rec in load(path)['creatures'].items():
        ids = [a.get('spell4_id') for a in ((rec.get('abilities') or {}).get('value') or [])]
        ids = sorted({i for i in ids if isinstance(i, int) and i > 0})
        if ids:
            out[int(cid)] = ids
    return out


def captured(path):
    out = {}
    for cid, rows in load(path)['creature_combat_abilities'].items():
        ids = sorted({r[0] for r in rows if isinstance(r, list) and r and isinstance(r[0], int) and r[0] > 0})
        if ids:
            out[int(cid)] = ids
    return out


def ours_from_existing(doc):
    return {int(cid): list(rec['abilities']) for cid, rec in (doc or {}).get('creatures', {}).items()
            if rec.get('source') in ('ours', 'both')}


def castable(ids, spells, effects):
    """The ids the world would cast (Zone.CreatureAbilityRotation.for_creature, without the creature's own swings)."""
    known = [i for i in ids if i in spells]
    proxied_spells, proxied_bases = set(), set()
    for i in known:
        for e in effects.get(i, []):
            if e.get('effectType') == EFFECT_PROXY and e.get('dataBits00'):
                (proxied_bases if e.get('dataBits08') == 1 else proxied_spells).add(e['dataBits00'])
    return {i for i in known
            if not NOT_ABILITY.search(spells[i].get('description') or '')
            and effects.get(i)
            and i not in proxied_spells
            and spells[i].get('base_spell_id') not in proxied_bases}


def build(jab, ours, designed, spells, effects, pets):
    stats = {'unknown spell ids dropped': 0, 'pet creatures dropped': 0}

    def clean(src):
        out = {}
        for cid, ids in src.items():
            if cid in pets:
                stats['pet creatures dropped'] += 1
                continue
            known = [i for i in ids if i in spells]
            stats['unknown spell ids dropped'] += len(ids) - len(known)
            if known:
                out[cid] = known
        return out

    jab, ours = clean(jab), clean(ours)
    creatures = {}
    for cid in sorted(set(jab) | set(ours)):
        if cid in designed:
            continue
        j, o = jab.get(cid), ours.get(cid)
        if o:
            rec = {'abilities': o, 'source': 'both' if j else 'ours', 'provenance': 'reference',
                   'basis': CAPTURE_BASIS}
            if j and set(j) - set(o):
                rec['jabbithole_only'] = sorted(set(j) - set(o))
        else:
            rec = {'abilities': j, 'source': 'jabbithole', 'provenance': 'reference'}
        creatures[str(cid)] = rec
    for cid, rec in designed.items():
        creatures[str(cid)] = rec
    creatures = dict(sorted(creatures.items(), key=lambda kv: int(kv[0])))
    return creatures, stats


def counts(creatures, spells, effects):
    by_source = {}
    casting = 0
    for rec in creatures.values():
        by_source[rec['source']] = by_source.get(rec['source'], 0) + 1
        casting += bool(castable(rec['abilities'], spells, effects))
    return {'creatures': len(creatures), 'by_source': dict(sorted(by_source.items())),
            'with a castable ability (before the warning rule)': casting}


def render(doc):
    """One record per line: small diffs, readable file."""
    head = {k: v for k, v in doc.items() if k != 'creatures'}
    lines = ['{']
    for k, v in head.items():
        lines.append('  %s: %s,' % (json.dumps(k), json.dumps(v, ensure_ascii=False)))
    items = list(doc['creatures'].items())
    lines.append('  "creatures": {')
    for n, (cid, rec) in enumerate(items):
        comma = ',' if n < len(items) - 1 else ''
        lines.append('    %s: %s%s' % (json.dumps(cid), json.dumps(rec, ensure_ascii=False), comma))
    lines.append('  }')
    lines.append('}')
    return '\n'.join(lines) + '\n'


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--data-dir')
    ap.add_argument('--jabbithole', help='default: <data dir or priv/data>/ground_truth/jabbithole_creatures.json')
    ap.add_argument('--captured', help='the capture-derived list; default: keep the existing file\'s captured spells')
    ap.add_argument('--out', default=OUT)
    ap.add_argument('--report', help='write the counts as JSON here')
    ap.add_argument('--check', action='store_true', help='fail if --out is not what this run would write')
    args = ap.parse_args()

    ddir = data_dir(args.data_dir)
    jpath = args.jabbithole or resolve(ddir, os.path.join('ground_truth', 'jabbithole_creatures.json'))
    if not jpath or not os.path.exists(jpath):
        sys.exit('no ground_truth/jabbithole_creatures.json (the archived pages are not distributed): nothing to rebuild')
    existing = load(args.out) if os.path.exists(args.out) else None
    designed = {int(k): v for k, v in (existing or {}).get('creatures', {}).items() if v.get('source') == 'designed'}
    ours = captured(args.captured) if args.captured else ours_from_existing(existing)

    spells, effects, pets = client(ddir)
    creatures, stats = build(jabbithole(jpath), ours, designed, spells, effects, pets)
    doc = {
        'schema': SCHEMA,
        'generated_by': 'tools/ground_truth/creature_abilities.py',
        'provenance': 'reference',
        'basis': BASIS,
        'how_to_read': HOW_TO_READ,
        'credit': CREDIT,
        'creatures': creatures,
    }
    text = render(doc)
    summary = dict(counts(creatures, spells, effects), **stats)
    if args.report:
        with open(args.report, 'w', encoding='utf8') as f:
            json.dump({'counts': summary}, f, indent=1)
            f.write('\n')
    if args.check:
        current = open(args.out, encoding='utf8').read() if os.path.exists(args.out) else ''
        if current != text:
            sys.exit('%s is stale: run tools/ground_truth/creature_abilities.py' % os.path.relpath(args.out, ROOT))
        print('creature_abilities.json is current')
        return
    with open(args.out, 'w', encoding='utf8') as f:
        f.write(text)
    print(json.dumps(summary, indent=1))


if __name__ == '__main__':
    main()
