#!/usr/bin/env python3
"""Turn the cached archive pages into the fact store, apps/bezgelor_data/priv/data/ground_truth/*.json.

    python3 -I tools/ground_truth/build_facts.py            # (re)write the fact files
    python3 -I tools/ground_truth/build_facts.py --check    # exit 1 if the committed files would change

Facts only: a level, a health range, an ability list, a stock list, with the page URL and snapshot time, the
game version the source records, and provenance "reference". No page text. Reproducible: the same cache gives the
same bytes. Run `harvest.py fetch` first (pages are cached outside the repository).
"""
import argparse
import collections
import datetime
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gt_common as g  # noqa: E402
import guide_facts  # noqa: E402
import harvest  # noqa: E402
import inst  # noqa: E402
import jabbithole as jh  # noqa: E402
import plan_scope  # noqa: E402
import scope  # noqa: E402

SOURCE_NAME = 'Jabbithole, crowd-sourced WildStar database (2014-2017), as archived by the Internet Archive Wayback Machine'


def iso(ts):
    return datetime.datetime.strptime(ts, '%Y%m%d%H%M%S').strftime('%Y-%m-%dT%H:%M:%SZ')


def wb_url(ts, kind, slug):
    return 'https://web.archive.org/web/%s/http://www.jabbithole.com/%s/%s' % (ts, kind, slug)


def fact(value, page):
    """One fact, with its citation. `page` = {'url','snapshot','game_version'}."""
    return {'value': value, 'source': page['url'], 'snapshot': page['snapshot'], 'game_version': page['game_version'],
            'provenance': 'reference'}


def load_pages(kind):
    """slug -> parsed page dict (with 'page': citation) for every cached page's latest snapshot."""
    out = {}
    d = os.path.join(g.CACHE, 'jabbithole', kind)
    if not os.path.isdir(d):
        return out
    latest = {}
    for f in os.listdir(d):
        if not f.endswith('.html') or '@' not in f:
            continue
        slug, ts = f[:-5].rsplit('@', 1)
        if slug not in latest or ts > latest[slug]:
            latest[slug] = ts
    for slug, ts in sorted(latest.items()):
        t = open(os.path.join(d, '%s@%s.html' % (slug, ts)), encoding='utf8', errors='replace').read()
        p = {'npcs': jh.parse_npc, 'quests': jh.parse_quest, 'items': jh.parse_item}[kind](t)
        if not p:
            continue
        p['slug'] = slug
        gv = p.get('last_seen') or 'unknown'
        p['page'] = {'url': wb_url(ts, kind, slug), 'snapshot': iso(ts),
                     'game_version': 'Jabbithole last seen in: %s' % gv}
        out[slug] = p
    return out


# ---------------------------------------------------------------------------------------------
# matching our creature rows to archived NPC pages
# ---------------------------------------------------------------------------------------------

def norm_zone(s):
    return re.sub(r'[^a-z0-9]+', '', (s or '').lower())


# Jabbithole zone names (normalised) of instances whose map zones carry other names than ours.
INSTANCE_ALIASES = {
    'datascape': ['theoculus', 'hallsoftheinfinitemind', 'upperinfinitegeneratorcore', 'lowerinfinitegeneratorcore',
                  'earthenbiomes', 'obsidianwastes', 'glacialfortress', 'quantumvortex', 'contemplationsonperspective',
                  'limboinfomatrix', 'corruptedassemblycorridor', 'volatilitylattice', 'elementalvortex',
                  'thedatamatrix', 'omnicore1', 'datascapelogicgate', 'datascapesynapticscore'],
    'genetic-archives': ['geneticarchives'],
    'ruins-of-kel-voreth': ['kelvoreth'],
    'hycrest-insurrection': ['hycrest'],
    'protogames-academy': ['protogames'],
    'ultimate-protogames': ['ultimateprotogames'],
    'bay-of-betrayal': ['nursery'],
    'initialization-core-y83': ['initializationcorey'],
    'stormtalons-lair': ['stormtalon'],
    'outpost-m-13': ['outpostm13', 'asteroidm13', 'shiphandoutpostm13'],
    'redmoon-terror': ['redmoon'],
}


def instance_zone_names():
    """instance slug -> set of normalised zone/instance names (the instance's own zone_ids, its name, aliases)."""
    ours = scope.Ours()
    res = {}
    d = os.path.join(g.DATA, 'instances')
    for f in g.instance_files():
        data = json.load(open(os.path.join(d, f)))
        slug = data.get('slug') or f[:-5]
        names = {norm_zone(data.get('name'))} | set(INSTANCE_ALIASES.get(slug, []))
        zids = data.get('zone_ids')
        for zid in (zids if isinstance(zids, list) else [zids] if zids else []):
            z = ours.zones.get(zid)
            if z:
                names.add(norm_zone(ours.text(z['name_text_id'])))
        res[slug] = {n for n in names if n}
    return res


def zone_matches_instance(zone, names):
    z = norm_zone(zone)
    return any(z == n or (len(n) > 6 and (z.startswith(n) or n.startswith(z))) for n in names)


# Jabbithole's "Eliteness" and the group size of a Creature2Difficulty row (rank = (id - 1) % 6, group = (id - 1) // 6)
ELITENESS_GROUP = {'Solo': 'solo', 'Group': 'group', 'Small raid': 'raid20', 'Large raid': 'raid40'}
GROUPS = ['solo', 'group', 'raid20', 'raid40']


def mode_ok(page, creature):
    """False when the page says a group size that differs from the creature row's (a 20-player row against a 40-player page)."""
    want = ELITENESS_GROUP.get(page.get('eliteness'))
    d = creature.get('difficulty_id') or 0
    return want is None or d < 1 or GROUPS[(d - 1) // 6] == want


def match_creatures(npc_pages, ours, sc):
    """creature_id -> (page, how). Only unambiguous matches."""
    by_stem = collections.defaultdict(list)
    for slug, p in npc_pages.items():
        by_stem[plan_scope.split_slug(slug)[0]].append(p)
    inst_creatures = scope.instance_creatures()
    inst_names = instance_zone_names()
    ifacts = inst.instance_facts()
    sp = ours.spawns()
    res, stats = {}, collections.Counter()
    for cid, why in sorted(sc.items()):
        name = ours.creature_name(cid)
        cands = by_stem.get(g.slugify(name or ''), [])
        if not cands:
            stats['no_page'] += 1
            continue
        picks, how = [], None
        if why['zones']:
            zset = {norm_zone(z) for z in why['zones']}
            picks = [p for p in cands if norm_zone(p.get('zone')) in zset]
            how = 'name+zone'
        if not picks and why['instances']:
            znames = set()
            for s in why['instances']:
                znames |= inst_names.get(s, set())
            picks = [p for p in cands if zone_matches_instance(p.get('zone'), znames)]
            how = 'name+instance'
        if not picks and why['instances']:
            # a name alone is weak evidence: keep only pages whose level range holds a level we place the creature at
            lv_any = set(sp.get(cid, {}).get('levels', {})) | set(inst.mode_levels(ifacts, cid))
            picks = [p for p in cands if not p.get('level') or any(p['level'][0] <= x <= p['level'][1] for x in lv_any)]
            how = 'name-only'
        if len(picks) > 1:
            # level plausibility: our level for the creature (sniffed spawn level) must lie in the page range
            lv = set(sp.get(cid, {}).get('levels', {}))
            fit = [p for p in picks if p.get('level') and (not lv or any(p['level'][0] <= x <= p['level'][1] for x in lv))]
            if len(fit) >= 1:
                picks = fit
        if len(picks) > 1:
            # veteran flavour: a Creature2 row of tier 5+ in an instance matches the "-veteran" page, others the plain one
            c = ours.creatures.get(cid, {})
            vet = c.get('tier_id', 0) >= 5 and bool(why['instances'])
            sel = [p for p in picks if bool(plan_scope.split_slug(p['slug'])[2] == 'veteran') == vet]
            if len(sel) >= 1:
                picks = sel
        if len(picks) > 1 and len({(tuple(p.get('level') or ()), tuple(p.get('health') or ())) for p in picks}) == 1:
            picks = sorted(picks, key=lambda p: p['slug'])[:1]  # several pages of the same creature that agree
            how += ' (pages agree)'
        picks = [p for p in picks if mode_ok(p, ours.creatures.get(cid, {}))]
        if len(picks) == 1:
            res[cid] = (picks[0], how)
            stats[how] += 1
        elif len(picks) > 1:
            stats['ambiguous'] += 1
        else:
            stats['no_match'] += 1
    return res, stats


# ---------------------------------------------------------------------------------------------
# item pages: the "Dropped by" table of a quest starter item, mapped to Creature2 ids
# ---------------------------------------------------------------------------------------------

GUILD_TAG = re.compile(r'\s*<[^>]*>\s*$')  # "Crimson Supply Operator <Crimson Legion>": the tag is not part of the name


def dropper_name(name):
    return GUILD_TAG.sub('', name or '').strip()


def match_droppers(item_pages, ours):
    """(npc_slug, zone) -> ([creature ids], how) for every dropper named on the item pages. Conservative, three steps:

    1. `match_creatures` (name plus zone or instance, then level plausibility), run from the creature side over every
       Creature2 row of that name, so a family of rows that share a name and a zone all match their one page;
    2. no zone match (Jabbithole zones such as a dungeon wing are not our zones): the SPAWNED rows of the name whose
       sniffed level lies in the page's level range, when there are at most MAX_LEVEL_MATCHES of them;
    3. no row of the name is spawned anywhere: the name alone, when exactly one Creature2 row carries it.
    Anything else is left out (ambiguous)."""
    MAX_LEVEL_MATCHES = 3
    by_name = collections.defaultdict(list)
    for cid in ours.creatures:
        n = ours.creature_name(cid)
        if n:
            by_name[g.slugify(n)].append(cid)
    inst_c = scope.instance_creatures()
    sp = ours.spawns()
    wanted = {}
    for ip in item_pages.values():
        for d in ip['droppers']:
            stem = g.slugify(dropper_name(d['name']))
            key = (d['npc_slug'], d['zone'])
            wanted[key] = (stem, d)
    # step 1, one page per (name, zone) so that the stem is the dropper's name
    sc = {}
    for cid in {c for stem, _ in wanted.values() for c in by_name.get(stem, [])}:
        zones = sorted(sp[cid]['zones']) if cid in sp else []
        insts = sorted({s for s, _ in inst_c.get(cid, [])})
        if zones or insts:
            sc[cid] = {'zones': zones, 'instances': insts}
    res = {}
    for key, (stem, d) in sorted(wanted.items(), key=lambda kv: kv[0]):
        cand = by_name.get(stem, [])
        page = {'slug': stem + '-0', 'zone': d['zone'], 'level': d['level']}
        hit = {}
        m, _ = match_creatures({stem + '-0': page}, ours, {c: sc[c] for c in cand if c in sc})
        for cid, (_p, how) in m.items():
            hit[cid] = how
        how_all = None
        if hit:
            how_all = sorted(set(hit.values()))[0] if len(set(hit.values())) == 1 else '+'.join(sorted(set(hit.values())))
        elif d['level']:
            fit = [c for c in cand if c in sp and any(d['level'][0] <= lv <= d['level'][1] for lv in sp[c]['levels'])]
            if 0 < len(fit) <= MAX_LEVEL_MATCHES:
                hit = {c: 'name+level' for c in fit}
                how_all = 'name+level'
        if not hit and cand and not any(c in sp or c in inst_c for c in cand) and len(cand) == 1:
            hit = {cand[0]: 'name-unique'}
            how_all = 'name-unique'
        if hit:
            res[key] = (sorted(hit), how_all)
    return res


def build_item_drop_file(ours):
    """item id -> the item page's dropper table with Creature2 ids; only items whose page lists at least one dropper."""
    pages = load_pages('items')
    best = {}
    for slug, p in pages.items():
        iid = plan_scope.split_slug(slug)[1]
        if iid not in ours.items or not p['droppers']:
            continue
        # an index may hold an odd duplicate slug of the same id ("...-18667-xvvow"): keep the plain one
        if iid not in best or (len(slug), slug) < (len(best[iid]['slug']), best[iid]['slug']):
            best[iid] = p
    matches = match_droppers({p['slug']: p for p in best.values()}, ours)
    items = {}
    for iid, p in sorted(best.items()):
        rows = []
        for d in p['droppers']:
            cids, how = matches.get((d['npc_slug'], d['zone']), ([], None))
            row = {'npc_slug': d['npc_slug'], 'zone': d['zone'], 'level': d['level'],
                   'recorded': d['recorded'], 'of': d['of'], 'creature_ids': cids}
            if how:
                row['match'] = how
            rows.append(row)
        items[str(iid)] = {'page': p['slug'],
                           'droppers': fact({'since': p['since'], 'rows': rows}, p['page'])}
    return items, len(pages)


def build_creature_files(ours):
    sc = scope.scope_creatures(ours)
    npc_pages = load_pages('npcs')
    matches, stats = match_creatures(npc_pages, ours, sc)
    creatures, drops, vendors = {}, {}, {}
    for cid, (p, how) in sorted(matches.items()):
        pg = p['page']
        rec = {'name': ours.creature_name(cid),
               'match': {'how': how, 'page': p['slug'], 'jabbithole_zone': p.get('zone')}}
        for key in ('level', 'health', 'rank', 'eliteness'):
            if p.get(key) is not None:
                rec[key] = fact(p[key], pg)
        if p.get('reaction'):
            rec['reaction'] = fact(p['reaction'], pg)
        rec['abilities'] = fact([{'spell4_id': a['spell_id'], 'name': a['name']} for a in p['abilities']], pg)
        creatures[str(cid)] = rec
        if p['drops']:
            ofs = {d['of'] for d in p['drops']}
            if len(ofs) == 1:
                value = {'of': ofs.pop(), 'items': [[d['item_id'], d['recorded']] for d in p['drops']]}
            else:
                value = {'of': None, 'items': [[d['item_id'], d['recorded'], d['of']] for d in p['drops']]}
            value['since'] = p.get('drops_since')
            drops[str(cid)] = {'name': rec['name'], 'drops': fact(value, pg)}
        if p['sells']:
            vendors[str(cid)] = vendor_fact(cid, p, how, ours)
    # merchants outside the scope above (capitals, Grimvault, ...): vendor stock only, no creature facts
    vsc = {c: w for c, w in scope.vendor_scope(ours).items() if c not in sc}
    vmatches, vstats = match_creatures(npc_pages, ours, vsc)
    for cid, (p, how) in sorted(vmatches.items()):
        if p['sells']:
            vendors[str(cid)] = vendor_fact(cid, p, how, ours)
    stats.update({'vendor ' + k: v for k, v in vstats.items()})
    return creatures, drops, vendors, stats, len(npc_pages)


def vendor_fact(cid, p, how, ours):
    """One vendor's stock list: [item id, price in copper] per row, in the order the page lists them; a row priced in
    another currency or in items is [item id, null, costs] (`jabbithole._costs`)."""
    return {'name': ours.creature_name(cid),
            'match': {'how': how, 'page': p['slug'], 'jabbithole_zone': p.get('zone')},
            'stock': fact([[s['item_id'], s['price_copper']] + ([s['costs']] if s['costs'] else [])
                           for s in p['sells']], p['page'])}


def build_guide_file(ours):
    ifacts = inst.instance_facts()

    def lookup(slug, name, veteran):
        ids = [cid for cid, e in ifacts.items() if slug in e['instances'] and name in e['names']]
        vet = [c for c in ids if ours.creatures.get(c, {}).get('tier_id', 0) >= 5]
        return sorted(vet if veteran and vet else ids)

    return guide_facts.build(lookup)


def build_quest_file(ours):
    pages = load_pages('quests')
    quests = {}
    # key: Quest2 id from the page (chat link), only quests that exist in our table
    for slug, p in sorted(pages.items()):
        qid = p.get('quest_id') or plan_scope.split_slug(slug)[1]
        if qid not in ours.quests:
            continue
        pg = p['page']
        rec = {'title': p['title']}
        for key in ('level', 'min_level', 'xp', 'category', 'episode'):
            if p.get(key) is not None:
                rec[key] = fact(p[key], pg)
        rec['started_by'] = fact(p['started_by'], pg)
        rec['completed_by'] = fact(p['completed_by'], pg)
        rec['rewards'] = fact(p['rewards'], pg)
        quests[str(qid)] = rec
    return quests, len(pages)


HEADER = {
    'schema': 'bezgelor.ground_truth.v1',
    'source': SOURCE_NAME,
    'generated_by': 'tools/ground_truth/build_facts.py',
    'provenance': 'reference',
    'how_to_read': ('Each fact has `value`, `source` (the archived page: Wayback URL, which contains the snapshot '
                    'timestamp), `snapshot` (ISO time), `game_version` (what Jabbithole records as the last game '
                    'version the data was seen in: "Drop 4", "Drop 5", "live") and `provenance`. A Jabbithole NPC page '
                    'is per (name, zone) and pools every level variant: a level or health range spans the variants. '
                    'Drop rows are [item id, recorded count] with `of`, the total recorded, once per page (the largest of the nested samples the page offers; `since` names it, usually \"launch\", i.e. all game versions): shares of the drops players recorded, NOT per-kill rates. Vendor rows are [item id, price in copper], or [item id, null, costs] for a price in another '
                    'currency or in items.'),
}


def write(path, obj):
    """JSON with one record per line (the big maps `creatures` and `quests`), everything else indented."""
    big = [k for k in ('creatures', 'quests', 'items') if isinstance(obj.get(k), dict)]
    if not big:
        return path, json.dumps(obj, indent=1, sort_keys=True, ensure_ascii=False) + '\n'
    key = big[0]
    out = ['{']
    for k in sorted(k for k in obj if k != key):
        out.append(' %s: %s,' % (json.dumps(k), json.dumps(obj[k], sort_keys=True, ensure_ascii=False)))
    out.append(' %s: {' % json.dumps(key))
    ids = sorted(obj[key], key=int)
    for i, rid in enumerate(ids):
        out.append('  %s: %s%s' % (json.dumps(rid), json.dumps(obj[key][rid], sort_keys=True, ensure_ascii=False, separators=(',', ':')),
                                   ',' if i < len(ids) - 1 else ''))
    out.append(' }')
    out.append('}')
    return path, '\n'.join(out) + '\n'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--check', action='store_true')
    a = ap.parse_args()
    if a.check and not os.path.isdir(os.path.join(g.CACHE, 'jabbithole', 'npcs')):
        print('no page cache at %s: nothing to rebuild the facts from, so nothing to check' % g.CACHE)
        return 0
    ours = scope.Ours()
    creatures, drops, vendors, stats, npages = build_creature_files(ours)
    quests, qpages = build_quest_file(ours)
    item_drops, ipages = build_item_drop_file(ours)
    guides, dropped = build_guide_file(ours)
    for d in dropped:
        print('guide fact dropped (anchor not found on the cached page): %s' % (d,))
    files = {
        'jabbithole_creatures.json': dict(HEADER, kind='creatures', keyed_by='Creature2 id', creatures=creatures),
        'jabbithole_drops.json': dict(HEADER, kind='drops', keyed_by='Creature2 id', creatures=drops),
        'jabbithole_vendors.json': dict(HEADER, kind='vendor stock', keyed_by='Creature2 id', creatures=vendors),
        'jabbithole_item_drops.json': dict(HEADER, kind='item droppers', keyed_by='Item2 id', items=item_drops,
                                           item_note=('The "Dropped by" table of a Jabbithole item page (quest starter items): per dropper the NPC '
                                                      'name, its page slug, the Jabbithole zone, the recorded share of drops and the Creature2 ids '
                                                      'it maps to (`match`: how; none when ambiguous). Fetched only for items that start a quest.')),
        'jabbithole_quests.json': dict(HEADER, kind='quests', keyed_by='Quest2 id', quests=quests),
        'guide_facts.json': {
            'schema': 'bezgelor.ground_truth.v1', 'generated_by': 'tools/ground_truth/build_facts.py',
            'provenance': 'reference', 'kind': 'guides and patch notes',
            'how_to_read': ('Numbers read from Dulfy\'s WildStar guides and patch notes (July 2014, archived by the Internet Archive). '
                            'Each fact carries `source` (Wayback URL with the snapshot time), `snapshot`, `game_version`, `provenance`. '
                            'Boss numbers are for level-50 veteran mode and are rounded as the guide rounds them. '
                            'Facts are kept only when the cited page contains the stated number (tools/ground_truth/guide_facts.py).'),
            'facts': guides},
    }
    extra = os.path.join(g.CACHE, 'extra_facts')  # Dulfy and patch notes (build_guides.py writes these into the same dir)
    out = [write(os.path.join(g.FACTS, n), o) for n, o in files.items()]
    for path, s in out:
        if a.check:
            cur = open(path, encoding='utf8').read() if os.path.exists(path) else ''
            if cur != s:
                print('stale: %s' % os.path.relpath(path, g.ROOT))
                return 1
        else:
            os.makedirs(g.FACTS, exist_ok=True)
            open(path, 'w', encoding='utf8').write(s)
    print('pages parsed: %d npcs, %d quests, %d items' % (npages, qpages, ipages))
    print('creature matches: %s' % dict(stats))
    print('guide facts: %d' % len(guides))
    print('facts: %d creatures, %d with drops, %d vendors with stock, %d quests, %d items with droppers' % (len(creatures), len(drops), len(vendors), len(quests), len(item_drops)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
