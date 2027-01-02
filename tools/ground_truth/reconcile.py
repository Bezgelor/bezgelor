#!/usr/bin/env python3
"""Compare our data with the ground-truth fact store, area by area.

    python3 -I tools/ground_truth/reconcile.py            # write docs/community/ground-truth-reconciliation.{md,json}
    python3 -I tools/ground_truth/reconcile.py --check    # exit 1 if the committed files are stale

Reads apps/bezgelor_data/priv/data/ground_truth/*.json (the facts) and our data files. Every comparison is
classified:

  confirmed     our value agrees with the source
  contradicted  both exist and disagree (both values are shown)
  filled        we have no value, the source has one
  no source     the source says nothing about it

No timestamps: the same inputs give the same bytes.
"""
import argparse
import collections
import json
import os
import re
import statistics
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gt_common as g  # noqa: E402
import inst  # noqa: E402
import scope  # noqa: E402

sys.path.insert(1, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import quest_collect_drops  # noqa: E402

OUT_MD = os.path.join(g.ROOT, 'docs', 'community', 'ground-truth-reconciliation.md')
OUT_JSON = os.path.join(g.ROOT, 'docs', 'community', 'ground-truth-reconciliation.json')
STATUSES = ('confirmed', 'contradicted', 'filled', 'no source')
HEALTH_TOL = 0.015  # relative: archive values are the same integers a sniff would show; allow rounding
CORE_STATUSES = {'confirmed', 'contradicted', 'filled'}


def f32(value):
    """Round a number to single precision, as the client computes in `float`."""
    return struct.unpack('f', struct.pack('f', value))[0]


def facts(name):
    p = os.path.join(g.FACTS, name)
    return json.load(open(p, encoding='utf8')) if os.path.exists(p) else {}


def drop_rows(rec):
    """[{'item_id', 'recorded', 'of'}] from a drops fact ({'of', 'items': [[id, n] | [id, n, of]]})."""
    v = rec['drops']['value']
    return [{'item_id': r[0], 'recorded': r[1], 'of': r[2] if len(r) > 2 else v['of']} for r in v['items']]


def stock_rows(rec):
    return [{'item_id': r[0], 'price_copper': r[1]} for r in rec['stock']['value']]


def norm(s):
    return ''.join(ch for ch in (s or '').lower() if ch.isalnum())


class Ctx:
    def __init__(self):
        self.ours = scope.Ours()
        self.sc = scope.scope_creatures(self.ours)
        self.inst = inst.instance_facts()
        self.fc = facts('jabbithole_creatures.json').get('creatures', {})
        self.fd = facts('jabbithole_drops.json').get('creatures', {})
        self.fv = facts('jabbithole_vendors.json').get('creatures', {})
        self.fq = facts('jabbithole_quests.json').get('quests', {})
        self.guide = facts('guide_facts.json').get('facts', [])
        self.q2diff = {r['ID']: r for r in g.jload('Quest2Difficulty.json')['quest2difficulty']}
        self.xppl = {r['ID']: r for r in g.jload('XpPerLevel.json')['xpperlevel']}
        self.cash_exp = next(r['datafloat0'] for r in g.jload('GameFormula.json')['gameformula'] if r['ID'] == 530)
        sp = {s['id']: s for s in g.jload('spells.json')['spells']}
        base = {b['ID']: b for b in g.jload('Spell4Base.json')['spell4base']}
        self.spell_name = lambda i: (lambda s: self.ours.text(base[s['base_spell_id']]['localizedTextIdName'])
                                     if s and s['base_spell_id'] in base else None)(sp.get(i))
        self.vendors = {v['creature_id']: v for v in g.jload('vendor_stock.json')['vendor_stock']}
        self.npc_vendors = {v['creature_id']: v for v in g.jload('npc_vendors.json')['npc_vendors']}
        self.full = {}
        for i in range(1, 5):
            for c in g.jload('creatures_part%d.json' % i)['creature2']:
                self.full[c['ID']] = c

    # --- our level for a creature --------------------------------------------------------------
    def our_levels(self, cid):
        """(levels, where, rule): the sniffed spawn levels (all must lie in the source's range), else the levels the
        built instances place the creature at (any one in the range is enough: normal, veteran, ...)."""
        sp = self.ours.spawns().get(cid)
        if sp and sp['levels']:
            return sorted(sp['levels']), 'spawn sniff (NexusForever world database)', 'all'
        lv = inst.mode_levels(self.inst, cid)
        if lv:
            return lv, 'instance data (%s)' % ', '.join(sorted(self.inst[cid]['instances'])), 'any'
        return [], None, 'all'


def classify_level(ours_levels, jh, rule):
    lo, hi = jh
    if not ours_levels:
        return 'filled'
    inside = [lo <= x <= hi for x in ours_levels]
    return 'confirmed' if (all(inside) if rule == 'all' else any(inside)) else 'contradicted'



def health_check(ctx, cid, jh_level, jh_health):
    """Compare the formula (CreatureLevel x archetype x difficulty x tier) with the source at the source's levels.

    A page at one level whose health is a range pools several rows of that name (modes, tiers): the formula is
    confirmed when it falls inside the range (within the tolerance). A page with a level range is compared at both ends."""
    if jh_level[0] == jh_level[1]:
        lvl = jh_level[0]
        mine = ctx.ours.max_health(cid, lvl)
        if mine is None:
            return 'no source', []
        lo, hi = jh_health
        near = lo if mine <= lo else hi if mine >= hi else mine
        d = {'level': lvl, 'ours': mine, 'retail': near, 'ratio': round(mine / near, 4) if near else None}
        if lo != hi:
            d['retail_range'] = [lo, hi]
        ok = bool(near) and lo * (1 - HEALTH_TOL) <= mine <= hi * (1 + HEALTH_TOL)
        return ('confirmed' if ok else 'contradicted'), [d]
    pairs = [(jh_level[0], jh_health[0]), (jh_level[1], jh_health[1])]
    res, ok = [], True
    for lvl, hp in pairs:
        mine = ctx.ours.max_health(cid, lvl)
        if mine is None:
            return 'no source', []
        ratio = mine / hp if hp else None
        res.append({'level': lvl, 'ours': mine, 'retail': hp, 'ratio': round(ratio, 4) if ratio else None})
        if not hp or abs(mine - hp) / hp > HEALTH_TOL:
            ok = False
    return ('confirmed' if ok else 'contradicted'), res


def reconcile_creatures(ctx):
    rows = []
    for cid in sorted(ctx.sc):
        name = ctx.ours.creature_name(cid)
        why = ctx.sc[cid]
        rec = ctx.fc.get(str(cid))
        row = {'creature_id': cid, 'name': name, 'zones': why['zones'], 'instances': why['instances']}
        if not rec:
            row.update(level='no source', health='no source', abilities='no source')
            rows.append(row)
            continue
        row['source'] = rec['level']['source'] if 'level' in rec else None
        row['match'] = rec['match']['how']
        levels, where, rule = ctx.our_levels(cid)
        row['our_levels'] = levels
        row['level_basis'] = where
        if 'level' in rec:
            jl = rec['level']['value']
            row['retail_level'] = jl
            row['level'] = classify_level(levels, jl, rule)
            if row['level'] == 'contradicted':
                for gf in ctx.guide:
                    if gf.get('kind') == 'dungeon_level' and gf['instance'] in why['instances'] and gf['value'] in levels:
                        row['level'] = 'confirmed'
                        row['level_note'] = ('the archived page (%s) predates the %s patch, which made %s a level %s dungeon'
                                             % (rec['level']['game_version'].replace('Jabbithole last seen in: ', ''), gf['game_version'], gf['subject'], gf['value']))
        else:
            row['level'] = 'no source'
        if 'health' in rec and 'level' in rec:
            row['retail_health'] = rec['health']['value']
            row['health_version'] = (rec['health'].get('game_version') or '').replace('Jabbithole last seen in: ', '')
            st, detail = health_check(ctx, cid, rec['level']['value'], rec['health']['value'])
            row['health'] = st
            row['health_detail'] = detail
            sniff = ctx.ours.spawns().get(cid, {}).get('healths')
            if sniff:
                row['sniffed_health'] = sorted(sniff)[:3]
                row['sniff_pairs'] = sorted(ctx.ours.spawns()[cid]['pairs'])[:6]
        else:
            row['health'] = 'no source'
        # abilities: names from the built instance's encounter data (we have no per-creature ability list elsewhere)
        jh_names = sorted({a['name'] for a in rec['abilities']['value']}) if 'abilities' in rec else []
        ours_ab = ctx.inst.get(cid, {}).get('abilities', {})
        if not jh_names:
            row['abilities'] = 'no source'
        elif not ours_ab:
            row['abilities'] = 'filled'
            row['retail_abilities'] = jh_names
        else:
            have = {norm(n) for n in ours_ab}
            missing = [n for n in jh_names if norm(n) not in have]
            row['retail_abilities'] = jh_names
            row['abilities'] = 'contradicted' if missing else 'confirmed'
            if missing:
                row['abilities_not_in_ours'] = missing
        rows.append(row)
    return rows


def reconcile_capture_health(ctx):
    """Formula health against the retail captures (NexusForever world database: Health and Level stats of the
    spawn packets), for every scope creature that has them. An independent retail source."""
    rows = []
    for cid in sorted(ctx.sc):
        pairs = ctx.ours.spawns().get(cid, {}).get('pairs')
        row = {'creature_id': cid, 'name': ctx.ours.creature_name(cid)}
        if not pairs:
            row['status'] = 'no source'
            rows.append(row)
            continue
        (lvl, hp), n = sorted(pairs.items(), key=lambda kv: (-kv[1], kv[0]))[0]
        mine = ctx.ours.max_health(cid, lvl)
        row.update(level=lvl, retail=hp, ours=mine, spawns=n, zones=ctx.sc[cid]['zones'], instances=ctx.sc[cid]['instances'])
        if mine is None:
            row['status'] = 'no source'
        else:
            row['ratio'] = round(mine / hp, 4)
            row['status'] = 'confirmed' if abs(mine - hp) / hp <= HEALTH_TOL else 'contradicted'
            before = ctx.ours.table_max_health(cid, lvl)
            row['ratio_before'] = round(before / hp, 4) if before else None
            # several captured healths at this level: the lower ones are creatures captured hurt
            hps = sorted(h for (l, h) in pairs if l == lvl)
            if len(hps) > 1:
                row['captured_healths'] = hps
                if row['status'] == 'contradicted' and any(abs(mine - h) / h <= HEALTH_TOL for h in hps):
                    row['status'] = 'confirmed'
                    row['note'] = 'the most frequent capture is a hurt creature; another capture at this level is full health'
        rows.append(row)
    return rows


def pct_numbers(text):
    return sorted({int(x) for x in re.findall(r'(\d+)\s*%', text)})


def reconcile_guides(ctx):
    """Dulfy's boss numbers against our encounter data."""
    gf = facts('guide_facts.json').get('facts', [])
    enc = inst.encounters_by_creature()
    rows = []
    for f in gf:
        if 'topic' in f:
            rows.append({'topic': f['topic'], 'value': f['value'], 'status': 'filled', 'source': f['source'],
                         'note': 'no rule of this kind in our data'})
            continue
        row = {'subject': f['subject'], 'instance': f['instance'], 'kind': f['kind'], 'retail': f['value'],
               'unit': f['unit'], 'source': f['source'], 'creature_ids': f['creature_ids']}
        encs = [e for cid in f['creature_ids'] for (slug, e) in enc.get(cid, []) if slug == f['instance']]
        e = encs[0] if encs else None
        kind = f['kind']
        status, ours = 'filled', None
        if kind == 'health' and f['creature_ids']:
            cid = f['creature_ids'][0]
            levels, _, _ = ctx.our_levels(cid)
            if levels:
                ours = ctx.ours.max_health(cid, levels[-1])
                status = 'confirmed' if ours and abs(ours - f['value']) / f['value'] <= 0.08 else 'contradicted'
        elif kind == 'interrupt_armor' and e and isinstance(e.get('interrupt_armor'), dict):
            ia = e['interrupt_armor']
            ours = ia.get('veteran', ia.get('normal'))
            if ours is not None:
                # some entries are prose ("4 on Volcanic Strike"): any number in it counts
                nums = [ours] if isinstance(ours, int) else [int(x) for x in re.findall(r'(?<![A-Za-z0-9])\d+', str(ours))]
                status = 'confirmed' if f['value'] in nums else 'contradicted'
        elif kind in ('phase_boundary_pct', 'phase_boundaries_pct', 'ability_at_pct') and e:
            want = f['value'] if isinstance(f['value'], list) else [f['value']]
            if kind == 'ability_at_pct':
                ab = f['kind'].split(':', 1)[1]
                texts = [r for ph in e.get('phases', []) for r in ph.get('rotation', []) if ab.lower() in r.lower()]
                texts += [str(ph.get('trigger', '')) for ph in e.get('phases', []) if ab.lower() in json.dumps(ph).lower()]
                have = pct_numbers(' '.join(texts))
            else:
                have = set()
                for ph in e.get('phases', []):
                    for k in ('from_pct', 'to_pct'):
                        if isinstance(ph.get(k), (int, float)):
                            have.add(int(ph[k]))
                    have |= set(pct_numbers(str(ph.get('trigger', ''))))
                have = sorted(have)
            ours = have
            if have:
                status = 'confirmed' if all(w in have for w in want) else 'contradicted'
        elif kind == 'dungeon_level':
            data = json.load(open(os.path.join(g.DATA, 'instances', f['instance'] + '.json')))
            ours = (data.get('level') or {}).get('normal_creature_level')
            if ours is not None:
                status = 'confirmed' if ours == f['value'] else 'contradicted'
        elif kind.startswith('cast_ms:') and e:
            ab = kind.split(':', 1)[1]
            casts = sorted({a['cast_ms'] for a in e.get('abilities', []) if a.get('name') == ab and a.get('cast_ms')})
            ours = casts
            if casts:
                status = 'confirmed' if f['value'] in casts else 'contradicted'
        row['ours'] = ours
        row['status'] = status
        rows.append(row)
    return rows


def fact_checks(ctx):
    """Do the facts' keys exist in the client tables? (a check on the harvest and the id conventions, not on our data)"""
    sp = {x['id']: x for x in g.jload('spells.json')['spells']}
    base = {b['ID']: b for b in g.jload('Spell4Base.json')['spell4base']}
    ab = ab_exist = ab_name = 0
    for rec in ctx.fc.values():
        for a in rec.get('abilities', {}).get('value', []):
            ab += 1
            x = sp.get(a['spell4_id'])
            if x:
                ab_exist += 1
                b = base.get(x['base_spell_id'])
                if b and (ctx.ours.text(b['localizedTextIdName']) or '').strip() == a['name'].strip():
                    ab_name += 1
    items = set()
    for rec in ctx.fd.values():
        items |= {r['item_id'] for r in drop_rows(rec)}
    for rec in ctx.fv.values():
        items |= {r['item_id'] for r in stock_rows(rec)}
    for rec in ctx.fq.values():
        items |= {i['item_id'] for i in rec['rewards']['value']['items']}
    return {'ability rows': ab, 'ability spell ids that exist in Spell4': ab_exist, 'ability names equal to the Spell4Base name': ab_name,
            'distinct item ids in drops, stock and rewards': len(items),
            'of those, ids that exist in Item2': sum(1 for i in items if i in ctx.ours.items)}


def reconcile_vendors(ctx):
    """Vendors of the scope (levelling zones, built instances) and every merchant that stands in the world we spawn
    (scope.vendor_scope: capitals, Grimvault, ...), against the archived vendor pages. `confirmed`: every retail
    item is in our stock; `exact`: and nothing else is (the stock was built from the page)."""
    rows = []
    vscope = scope.vendor_scope(ctx.ours)
    for cid, v in sorted(ctx.vendors.items()):
        if cid not in ctx.sc and cid not in vscope:
            continue
        name = ctx.ours.creature_name(cid)
        rec = ctx.fv.get(str(cid))
        row = {'creature_id': cid, 'name': name, 'ours_count': len(v['items']), 'ours_provenance': v.get('provenance')}
        if not rec:
            row['status'] = 'no source'
            rows.append(row)
            continue
        stock = stock_rows(rec)
        theirs = {s['item_id'] for s in stock}
        mine = {i['item_id'] for i in v['items']}
        row.update(status='confirmed' if theirs <= mine else 'contradicted', retail_count=len(theirs),
                   overlap=len(theirs & mine), exact=theirs == mine, source=rec['stock']['source'],
                   retail_sample=[ctx.ours.item_name(i) for i in sorted(theirs)[:4]])
        # unknown ids: retail items our Item2 table does not have
        row['retail_not_in_item2'] = len([i for i in theirs if i not in ctx.ours.items])
        rows.append(row)
    # vendors in the scope with a source but no entry of ours
    for cid, rec in sorted(ctx.fv.items()):
        c = int(cid)
        if c not in ctx.vendors and (c in ctx.sc or c in vscope):
            rows.append({'creature_id': c, 'name': ctx.ours.creature_name(c), 'ours_count': 0, 'status': 'filled',
                         'retail_count': len(rec['stock']['value']), 'source': rec['stock']['source']})
    return rows


RETIRED = 0x4000  # Item2 flags: the client's Item:IsDeprecated(), BezgelorWorld.Marketplace.Rules.retired_item?/1
COLLECT_ITEM = 4
HUMANOID = 'humanoid'


def loot_tables(ctx):
    """The tables BezgelorWorld.Loot.Roller rolls from, and what BezgelorWorld.Zone.PlayerQuests adds to a kill."""
    if '_loot' not in ctx.__dict__:
        d = os.path.join(g.DATA, 'loot')
        ctx._loot = {n: json.load(open(os.path.join(d, n + '.json'), encoding='utf8'))
                     for n in ('families', 'materials', 'gear', 'path')}
        ctx._gear_ids = {i['id'] for i in ctx._loot['gear']['items']}
        ctx._signs = {i['id'] for i in ctx._loot['materials']['signs']}
        ctx._own = own_drops()
        ctx._settler = settler_drops(ctx._loot['path']['items'])
        # An old crafting material and the one that took its place with the crafting change.
        ctx._successor = {r['item2Id']: r['item2IdStatRevolution']
                          for r in g.jload('TradeskillMaterial.json')['tradeskillmaterial'] if r['item2IdStatRevolution']}
    return ctx._loot


def settler_drops(path_items):
    """creature id -> the Settler resources it drops (`loot/path.json`)."""
    out = collections.defaultdict(set)
    for item_id, row in path_items.items():
        for cid in row['sources']:
            out[cid].add(int(item_id))
    return out


def own_drops():
    """creature id -> item ids that creature drops whatever its family and tier: the item of a CollectItem objective from
    a member of its TargetGroup, and the three files of quest drops."""
    out = collections.defaultdict(set)
    objectives = {r['ID']: r for r in g.jload('quest_objectives.json')['questobjective']}
    groups = {r['ID']: r for r in g.jload('TargetGroup.json')['targetgroup']}
    for o in objectives.values():
        if o.get('type') == COLLECT_ITEM and o.get('data'):
            for cid in quest_collect_drops.group_members(groups, o.get('targetGroupIdRewardPane', 0)):
                out[cid].add(o['data'])
    for name in ('designed_collect_drops.json', 'quest_starter_drops.json', 'designed_item_drops.json'):
        for row in g.jload(name)['drops']:
            for cid in row.get('creature_ids') or [row['creature_id']]:
                out[cid].add(row['item_id'])
    return out


def loot_family(L, creature):
    """(family key, body) of a creature, as BezgelorWorld.Loot.Profile: a ranked creature that names no model counts as a
    humanoid."""
    key = L['families']['models'].get(str(creature.get('model_info_id')))
    if not key and not creature.get('model_info_id') and loot_tier(creature.get('difficulty_id')):
        key = HUMANOID
    if key == HUMANOID:
        return key, HUMANOID
    return key, L['families']['families'].get(key, {}).get('body')


def our_pool(ctx, cid):
    """(item ids, family): what a kill of the creature can give, at any level. The family's junk, or its body's where it
    has none; the body's materials; the family's meat; a sign; its Settler resources: all of it only from a creature with a
    family and a tier (`Loot.Profile.lootable?/1`). And its quest items. Gear is level-based and counted apart."""
    L = loot_tables(ctx)
    creature = ctx.ours.creatures.get(cid, {})
    fam_key, body = loot_family(L, creature)
    pool = set(ctx._own.get(cid, ()))
    if fam_key and loot_tier(creature.get('difficulty_id')):
        junk = [] if fam_key == HUMANOID else L['families']['families'].get(fam_key, {}).get('junk', [])
        pool |= {i['id'] for i in junk or L['families']['generic_junk'].get(body, [])}
        for kind in L['materials']['body_materials'].get(body, []):
            pool |= {i['id'] for i in L['materials']['tiers'].get(kind, [])}
        pool |= {i['id'] for i in L['materials']['family_meat'].get(fam_key, [])}
        pool |= ctx._signs | ctx._settler.get(cid, set())
    return pool, fam_key


def live_item(ctx, item_id):
    """The item today's game has for a recorded one: itself, the material that took its place, or None for an item that is
    retired and has no successor."""
    if not (ctx.ours.items.get(item_id) or {}).get('flags', 0) & RETIRED:
        return item_id
    new = ctx._successor.get(item_id)
    return new if new and not (ctx.ours.items.get(new) or {}).get('flags', 0) & RETIRED else None


def live_drops(ctx, rec):
    """({item id: recorded}, retired item ids) of a creature's page, in today's items (`live_item`)."""
    live, retired = collections.Counter(), []
    for d in drop_rows(rec):
        item_id = live_item(ctx, d['item_id'])
        if item_id is None:
            retired.append(d['item_id'])
        else:
            live[item_id] += d['recorded']
    return live, retired


def reconcile_drops(ctx):
    loot_tables(ctx)
    rows = []
    for cid in sorted(ctx.sc):
        rec = ctx.fd.get(str(cid))
        row = {'creature_id': cid, 'name': ctx.ours.creature_name(cid)}
        live, retired = live_drops(ctx, rec) if rec else ({}, [])
        if not live:
            row['status'] = 'no source'
            rows.append(row)
            continue
        pool, fam = our_pool(ctx, cid)
        total = sum(live.values()) or 1
        in_pool = [i for i in live if i in pool]
        in_gear = [i for i in live if i in ctx._gear_ids and i not in pool]
        other = [i for i in live if i not in pool and i not in ctx._gear_ids]

        def share(ids):
            return round(sum(live[i] for i in ids) / total, 3)

        row.update(source=rec['drops']['source'], family=fam, retail_items=len(live), retired=len(retired),
                   in_pool=len(in_pool), in_gear_pool=len(in_gear), outside=len(other),
                   share_in_pool=share(in_pool), share_in_gear=share(in_gear), share_outside=share(other))
        if not pool:
            row['status'] = 'filled'
        else:
            row['status'] = 'confirmed' if not other else 'contradicted'
        rows.append(row)
    return rows


RANKS = ['fodder', 'minion', 'grunt', 'challenger', 'superior', 'prime']
GROUPS = ['solo', 'group', 'raid20', 'raid40']


def loot_tier(difficulty_id):
    """BezgelorWorld.Loot.Profile.tier/2: Creature2Difficulty id -> rank tier."""
    if not difficulty_id:
        return None
    rank, group = RANKS[(difficulty_id - 1) % 6], GROUPS[(difficulty_id - 1) // 6]
    if group == 'solo':
        return {'fodder': 'minor', 'minion': 'minor', 'grunt': 'standard', 'challenger': 'standard',
                'superior': 'elite', 'prime': 'prime'}[rank]
    if group == 'group':
        return 'group_boss' if rank == 'prime' else 'group_elite' if rank == 'superior' else 'group_trash'
    return 'raid_boss' if rank == 'prime' else 'raid_trash'


def our_tier_rates():
    """tier -> expected items per kill by class, read from the source of BezgelorWorld.Loot.Config (designed values)."""
    src = open(os.path.join(g.ROOT, 'apps', 'bezgelor_world', 'lib', 'bezgelor_world', 'loot', 'config.ex'), encoding='utf8').read()
    out = {}
    for m in re.finditer(r'^    (\w+): %\{\n(.*?)\n    \}', src, re.S | re.M):
        name, body = m.group(1), m.group(2)

        def num(key, default=0.0):
            mm = re.search(r'\b' + key + r': ([0-9.]+)', body)
            return float(mm.group(1)) if mm else default

        gear = sum(float(x) for x in re.findall(r'\{\d, ([0-9.]+)\}', re.search(r'gear: \[(.*?)\]', body).group(1))) if re.search(r'gear: \[(.*?)\]', body) else 0.0
        rolls = max(num('gear_rolls', 1.0), 1.0) if gear else 0.0
        out[name] = {'junk': num('junk') * (1 + num('junk_max', 1.0)) / 2, 'material': num('material') * (1 + num('material_max', 1.0)) / 2,
                     'sign': num('sign'), 'gear': gear * rolls + num('gear_guaranteed')}
    return {k: v for k, v in out.items() if 'junk' in v and k in ('minor', 'standard', 'elite', 'prime', 'group_trash', 'group_elite', 'group_boss', 'raid_trash', 'raid_boss')}


def drop_composition(ctx):
    """Retail share of recorded drops by item class, per loot tier, beside the share our tier rates imply."""
    L = loot_tables(ctx)
    junk = {i['id'] for f in L['families']['families'].values() for i in f['junk']}
    junk |= {i['id'] for v in L['families']['generic_junk'].values() for i in v}
    mats = {i['id'] for v in L['materials']['tiers'].values() for i in v}
    mats |= {i['id'] for v in L['materials']['family_meat'].values() for i in v}
    acc = collections.defaultdict(lambda: collections.Counter())
    n = collections.Counter()
    for cid, rec in ctx.fd.items():
        c = ctx.ours.creatures.get(int(cid), {})
        tier = loot_tier(c.get('difficulty_id'))
        if not tier:
            continue
        n[tier] += 1
        for i, recorded in live_drops(ctx, rec)[0].items():
            cls = ('junk' if i in junk else 'material' if i in mats else 'sign' if i in ctx._signs
                   else 'gear' if i in ctx._gear_ids else 'other')
            acc[tier][cls] += recorded
    rates = our_tier_rates()
    rows = []
    for tier in ('minor', 'standard', 'elite', 'prime', 'group_trash', 'group_elite', 'group_boss', 'raid_trash', 'raid_boss'):
        tot = sum(acc[tier].values())
        if not tot:
            continue
        r = rates.get(tier, {})
        rt = sum(r.values()) or 1.0
        rows.append({'tier': tier, 'creatures': n[tier], 'recorded_drops': tot,
                     'retail': {k: round(acc[tier][k] / tot, 3) for k in ('junk', 'material', 'sign', 'gear', 'other')},
                     'ours': {k: round(r.get(k, 0.0) / rt, 3) for k in ('junk', 'material', 'sign', 'gear')}})
    return rows


def our_quest_rewards(ctx, qid):
    return sorted({r['objectId'] for r in ctx.rewards.get(qid, []) if r['quest2RewardTypeId'] == 1})


def reconcile_quests(ctx):
    ctx.rewards = collections.defaultdict(list)
    for r in g.jload('quest_rewards.json')['quest2reward']:
        ctx.rewards[r['quest2Id']].append(r)
    givers, receivers = collections.defaultdict(set), collections.defaultdict(set)
    for cid, c in ctx.full.items():
        for k, v in c.items():
            if v and k.startswith('questIdGiven'):
                givers[v].add(cid)
            if v and k.startswith('questIdReceive'):
                receivers[v].add(cid)
    rows = []
    for qid, zn in sorted(scope.scope_quests(ctx.ours).items()):
        q = ctx.ours.quests[qid]
        rec = ctx.fq.get(str(qid))
        row = {'quest_id': qid, 'title': ctx.ours.text(q['localizedTextIdTitle']), 'zone': zn}
        if not rec:
            row.update(level='no source', min_level='no source', giver='no source', rewards='no source', xp='no source', credits='no source')
            rows.append(row)
            continue
        row['source'] = rec['rewards']['source']
        if 'level' in rec:
            row['level'] = 'confirmed' if rec['level']['value'] == q['conLevel'] else 'contradicted'
            row['ours_level'], row['retail_level'] = q['conLevel'], rec['level']['value']
        else:
            row['level'] = 'no source'
        if 'min_level' in rec:
            row['min_level'] = 'confirmed' if rec['min_level']['value'] == q['preq_level'] else 'contradicted'
            row['ours_min_level'], row['retail_min_level'] = q['preq_level'], rec['min_level']['value']
        else:
            row['min_level'] = 'no source'
        # experience and credits: the formulas of BezgelorWorld.Quest.Info (NexusForever GetRewardExperience / GetRewardMoney)
        diff = ctx.q2diff.get(q.get('quest2DifficultyId'))
        xppl = ctx.xppl.get(q['conLevel'])
        if q['reward_xpOverride']:
            ours_xp = q['reward_xpOverride']
        else:
            ours_xp = int(diff['xpMultiplier'] * xppl['baseQuestXpPerLevel']) if diff and xppl else None
        if q['reward_cashOverride']:
            ours_cash = q['reward_cashOverride']
        else:
            # to the nearest credit, in single precision, as the server pays it
            ours_cash = int(f32(f32(q['conLevel'] ** f32(ctx.cash_exp)) * f32(diff['cashRewardMultiplier'])) + 0.5) if diff else None
        for key, ours_v, retail_v in (('xp', ours_xp, rec['xp']['value'] if 'xp' in rec else None),
                                      ('credits', ours_cash, rec['rewards']['value']['cash_copper'])):
            if retail_v is None or ours_v is None:
                row[key] = 'no source'
            else:
                row[key] = 'confirmed' if abs(ours_v - retail_v) <= max(1, 0.01 * retail_v) else 'contradicted'
                row['ours_' + key], row['retail_' + key] = ours_v, retail_v
        # giver: names of the retail givers (slug stems) vs names of our creatures that give the quest
        retail_g = {s.rsplit('-', 1)[0] for s in rec['started_by']['value']}
        ours_g = {g.slugify(ctx.ours.creature_name(c) or '') for c in givers.get(qid, [])}
        if not retail_g:
            row['giver'] = 'no source'
        elif not ours_g:
            row['giver'] = 'filled'
            row['retail_givers'] = sorted(retail_g)
        else:
            row['giver'] = 'confirmed' if retail_g & ours_g else 'contradicted'
            row['retail_givers'], row['our_givers'] = sorted(retail_g), sorted(ours_g)
        # rewards: item ids
        r_items = {i['item_id'] for i in rec['rewards']['value']['items']}
        o_items = set(our_quest_rewards(ctx, qid))
        if not r_items and not o_items:
            row['rewards'] = 'no source'
        elif not o_items:
            row['rewards'] = 'filled'
        elif not r_items:
            row['rewards'] = 'no source'
        else:
            # the archive is older than our client build: items we add on top (Reloaded rewards) do not contradict it,
            # an archived reward we lack does
            row['rewards'] = 'confirmed' if r_items <= o_items else 'contradicted'
            if r_items < o_items:
                row['rewards_note'] = '%d reward items on top of the archived list' % len(o_items - r_items)
            row['retail_reward_items'], row['our_reward_items'] = sorted(r_items), sorted(o_items)
        rows.append(row)
    return rows


# ---------------------------------------------------------------------------------------------
# output
# ---------------------------------------------------------------------------------------------

def tally(rows, key):
    c = collections.Counter(r[key] for r in rows)
    return {s: c.get(s, 0) for s in STATUSES}


def table(header, rows):
    out = ['| ' + ' | '.join(header) + ' |', '|' + '|'.join('---' if i == 0 else '---:' for i in range(len(header))) + '|']
    out += ['| ' + ' | '.join(str(x).replace('|', '/') for x in r) + ' |' for r in rows]
    return '\n'.join(out)


def build(ctx):
    cre = reconcile_creatures(ctx)
    ven = reconcile_vendors(ctx)
    drp = reconcile_drops(ctx)
    qst = reconcile_quests(ctx)
    cap = reconcile_capture_health(ctx)
    gui = reconcile_guides(ctx)
    comp = drop_composition(ctx)
    checks = fact_checks(ctx)
    inst_rows = [r for r in cre if r['instances']]
    boss_ids = inst.boss_ids(ctx.inst) & set(ctx.sc)
    summary = {
        'creature level': tally(cre, 'level'), 'creature health': tally(cre, 'health'),
        'creature abilities': tally(cre, 'abilities'),
        'creature health vs retail capture': tally(cap, 'status'),
        'guide numbers (Dulfy, patch notes)': tally(gui, 'status'),
        'instance creature level': tally(inst_rows, 'level'), 'instance creature health': tally(inst_rows, 'health'),
        'instance creature abilities': tally(inst_rows, 'abilities'),
        'vendor stock': tally([{'s': r['status']} for r in ven], 's'),
        'drop pools': tally([{'s': r['status']} for r in drp], 's'),
        'quest level': tally(qst, 'level'), 'quest minimum level': tally(qst, 'min_level'),
        'quest giver': tally(qst, 'giver'), 'quest reward items': tally(qst, 'rewards'),
        'quest experience': tally(qst, 'xp'), 'quest credits': tally(qst, 'credits'),
    }
    covered_items = set()
    for rec in ctx.fv.values():
        covered_items |= {s['item_id'] for s in stock_rows(rec)}
    for rec in ctx.fd.values():
        covered_items |= {d['item_id'] for d in drop_rows(rec)}
    for rec in ctx.fq.values():
        covered_items |= {i['item_id'] for i in rec['rewards']['value']['items']}
    touched = set()
    for cid, v in ctx.vendors.items():
        if cid in ctx.sc:
            touched |= {i['item_id'] for i in v['items']}
    for cid in ctx.sc:
        touched |= our_pool(ctx, cid)[0]
    for qid in scope.scope_quests(ctx.ours):
        touched |= set(our_quest_rewards(ctx, qid))
    scope_vendors = [r for r in ven]
    coverage = {
        'creatures in scope': len(ctx.sc),
        'creatures with a fact': sum(1 for r in cre if r['level'] != 'no source' or r['abilities'] != 'no source'),
        'creatures in scope with no name in our texts (cannot be matched)': sum(1 for c in ctx.sc if not ctx.ours.creature_name(c)),
        'built-instance bosses and minibosses': len(boss_ids),
        'of those, with a fact': sum(1 for r in cre if r['creature_id'] in boss_ids and (r['level'] != 'no source' or r['abilities'] != 'no source')),
        'built-instance creatures in scope': len(inst_rows),
        'built-instance creatures with a fact': sum(1 for r in inst_rows if r['level'] != 'no source' or r['abilities'] != 'no source'),
        'vendors in scope, or merchants standing in the world we spawn (vendor_stock.json)': len(scope_vendors),
        'vendors with retail stock': sum(1 for r in scope_vendors if r['status'] != 'no source'),
        'vendors whose stock is exactly the retail list': sum(1 for r in scope_vendors if r.get('exact')),
        'vendors in vendor_stock.json: reference / guess': '%d / %d' % (sum(1 for v in ctx.vendors.values() if v.get('provenance') == 'reference'), sum(1 for v in ctx.vendors.values() if v.get('provenance') == 'guess')),
        'all vendors in vendor_stock.json': len(ctx.vendors),
        'items our data touches in scope': len(touched),
        'of those, items with a retail fact': len(touched & covered_items),
        'items with a retail fact (any)': len(covered_items),
        'quests in scope': len(qst),
        'quests with a fact': sum(1 for r in qst if r['level'] != 'no source'),
    }
    # health: how far is the formula from retail, at the source's own levels
    ratios = [d['ratio'] for r in cre for d in r.get('health_detail', []) if d.get('ratio')]
    bylevel = collections.defaultdict(list)
    for r in cre:
        for d in r.get('health_detail', []):
            if d.get('ratio'):
                bylevel[(d['level'] - 1) // 10 * 10 + 1].append(d['ratio'])
    health_stats = {
        'comparisons': len(ratios),
        'median_ratio': round(statistics.median(ratios), 4) if ratios else None,
        'within_tolerance': sum(1 for x in ratios if abs(x - 1) <= HEALTH_TOL),
        'by_level_band': {'%d-%d' % (k, k + 9): {'n': len(v), 'median_ratio': round(statistics.median(v), 3)}
                          for k, v in sorted(bylevel.items())},
    }
    # the same, against the retail captures (all scope creatures with a captured Health and Level)
    cap_by = collections.defaultdict(list)
    for r in cap:
        if r.get('ratio'):
            cap_by[(r['level'] - 1) // 10 * 10 + 1].append(r)
    cap_rows = [x for v in cap_by.values() for x in v]
    capture_stats = {
        'comparisons': len(cap_rows),
        'median_ratio': round(statistics.median(r['ratio'] for r in cap_rows), 4) if cap_rows else None,
        'confirmed': sum(1 for r in cap_rows if r['status'] == 'confirmed'),
        'median_ratio_before': round(statistics.median(r['ratio_before'] for r in cap_rows if r.get('ratio_before')), 4) if cap_rows else None,
        'confirmed_before': sum(1 for r in cap_rows if r.get('ratio_before') and abs(r['ratio_before'] - 1) <= HEALTH_TOL),
        'by_level_band': {'%d-%d' % (k, k + 9): {
            'n': len(v),
            'median_ratio': round(statistics.median(r['ratio'] for r in v), 3),
            'confirmed': sum(1 for r in v if r['status'] == 'confirmed'),
            'median_ratio_before': round(statistics.median(r['ratio_before'] for r in v if r.get('ratio_before')), 3),
            'within_tolerance_before': sum(1 for r in v if r.get('ratio_before') and abs(r['ratio_before'] - 1) <= HEALTH_TOL)}
            for k, v in sorted(cap_by.items())},
    }
    # the archive's health by the game version it records (the era of the source)
    era = collections.defaultdict(lambda: collections.Counter())
    for r in cre:
        if r.get('health') in ('confirmed', 'contradicted'):
            v = (ctx.fc[str(r['creature_id'])]['health'].get('game_version') or '').replace('Jabbithole last seen in: ', '')
            era[('built instance' if r['instances'] else 'open world', v)][r['health']] += 1
    health_stats['by_era'] = [{'where': w, 'game_version': v, 'confirmed': c['confirmed'], 'contradicted': c['contradicted']}
                              for (w, v), c in sorted(era.items())]
    # do the two retail sources agree? (captured health equals the archive's health at the same level)
    agree = disagree = 0
    for r in cre:
        for d in r.get('health_detail', []):
            for lv, hp in (r.get('sniff_pairs') or []):
                if lv == d['level']:
                    if hp == d['retail']:
                        agree += 1
                    else:
                        disagree += 1
    capture_stats['two_sources_agree'] = agree
    capture_stats['two_sources_disagree'] = disagree
    coverage['creatures with a retail capture (Health and Level)'] = sum(1 for r in cap if r['status'] != 'no source')
    # the rows with nothing to say are counted (summary, coverage) but not listed
    cre = [r for r in cre if not (r['level'] == 'no source' and r['health'] == 'no source' and r['abilities'] == 'no source')]
    cap = [r for r in cap if r['status'] != 'no source']
    drp = [r for r in drp if r['status'] != 'no source']
    qst = [r for r in qst if any(r.get(k) not in (None, 'no source') for k in ('level', 'min_level', 'giver', 'rewards', 'xp', 'credits'))]
    return {'summary': summary, 'coverage': coverage, 'health_stats': health_stats, 'capture_stats': capture_stats,
            'tolerance': HEALTH_TOL, 'creatures': cre, 'capture_health': cap, 'fact_checks': checks, 'drop_composition': comp, 'guides': gui, 'vendors': ven, 'drops': drp, 'quests': qst}


def md(data):
    s, c, h = data['summary'], data['coverage'], data['health_stats']
    L = ['# Ground truth: how our data compares with the surviving retail sources', '',
         '<!-- Generated by tools/ground_truth/reconcile.py from apps/bezgelor_data/priv/data/ground_truth/ and our data files; do not edit by hand. -->', '',
         'This page compares what Bezgelor holds with the facts harvested from archived retail sources (Jabbithole pages, Dulfy\'s guides and patch notes, all kept by the Internet Archive, and the retail spawn captures of the NexusForever world database; see [ground-truth.md](ground-truth.md) for the sources and how far each can be trusted). '
         'Thank you to everyone who recorded this data while the game was live. Each comparison is **confirmed** (we agree with the source), **contradicted** (both values exist and differ), **filled** (we had nothing, the source has a value) or **no source** (the source says nothing). '
         'The fact store is `apps/bezgelor_data/priv/data/ground_truth/`; the machine-readable result is [ground-truth-reconciliation.json](ground-truth-reconciliation.json). '
         'Updated automatically from the data; see [how](../../tools/ground_truth/README.md).', '',
         '## Coverage', '', table(['What', 'Count'], [(k, '{:,}'.format(v) if isinstance(v, int) else v) for k, v in c.items()]), '',
         'Scope of this pass: every creature spawned in Northern Wilds, Algoroc, Celestion, Everstar Grove, Crimson Isle, Levian Bay and Whitevale, '
         'every creature of a built instance, the vendors among them, and the quests of those zones. '
         '"Items our data touches" are the items in the stock of those vendors, the junk, material and meat pools of those creatures, and the reward items of those quests. '
         'Pages not yet fetched count as **no source**; the harvest is resumable (`tools/ground_truth/harvest.py`).', '',
         'The ids in the facts are the client\'s: %s.' % '; '.join('%s: %s' % (k, '{:,}'.format(v)) for k, v in data['fact_checks'].items()), '',
         '## Summary by area', '',
         table(['Area', 'confirmed', 'contradicted', 'filled', 'no source'],
               [(k, v['confirmed'], v['contradicted'], v['filled'], v['no source']) for k, v in s.items()]), '']
    L += ['## How to read the creature rows', '',
          '* **Level**: our level is the Level stat of the retail spawn capture (NexusForever world database) where there is one, otherwise the built instance\'s level. '
          'A Jabbithole creature page pools every level variant of a (name, zone) pair, so the source gives a range and "confirmed" means our level lies inside it.',
          '* **Health**: the server computes max health as BaseHealth\' + 14 x Stamina\', where each is the creature\'s Creature2OverrideProperties value or CreatureLevel x archetype x difficulty x tier '
          '(`BezgelorWorld.CreatureProperties`; [semantic registry](semantic-registry.md), "Creature max health"). We evaluate that formula at the source\'s own levels and compare with the source\'s health (tolerance %.1f%%). '
          'For a page with a level range the two ends are compared.' % (data['tolerance'] * 100),
          '* **Abilities**: compared by name with the ability lists of our encounter data (only built instances have one). For every other creature the source fills a list we do not have.',
          '* **Versions (eras)**: Bezgelor targets the final live game (after Reloaded and free-to-play), the build of our client. '
          'A Jabbithole page records the last game version it was seen in (open beta, launch, Drop 3, 4 or 5, "live"); for the pages used here the newest is Drop 5, which is before WildStar: Reloaded (Drop 6, 2015-09-29), which re-levelled dungeons and changed some creature health (for example Kel Voreth, now level 25, normal-mode trash health lowered by 10-15%). '
          'Dulfy\'s guides are from July 2014 (launch era). The NexusForever retail captures are from the final era: their zones hold free-to-play NPCs (the Protostar Store Consultant in every starting zone, the zone envoys) and Thayd an Arcterra Emissary. '
          'Where an older source agrees with the final era, our value is checked by both; where it disagrees, Bezgelor keeps the final build\'s value and the row is a version difference; where a dated patch note settles it the row says so.',
          '* **Drops**: the source\'s percentages are shares of recorded drops, never per-kill rates. We compare membership (is each retail item one a kill of that creature can give here: junk, body materials, meat, signs, Settler resources, quest items; gear is a level-based pool? A retired item, `Item2` flag 0x4000, counts as the material that took its place, and is left out when nothing did) and, per loot tier, the relative weights of the item classes.',
          '']
    cs = data['capture_stats']
    if cs['comparisons']:
        L += ['## Health: the formula against the retail captures (final era)', '',
              'The NexusForever world database holds, for each captured spawn, the Health and Level the retail server sent; the captures are from the final live era (see Versions above). '
              'For the %s scope creatures that have both, the server\'s formula gives the captured health (within %.1f%%) for **%s**; median ratio ours/retail %.3f. '
              'Before the correction of 2026-10-12 (the table default alone: no Stamina term, no Creature2OverrideProperties) it was %s, median %.3f. '
              'Where Jabbithole also has a page for the same creature, the captured health equals the archive\'s health at the same level in %d of %d comparisons, so the two sources corroborate each other.' % (
                  '{:,}'.format(cs['comparisons']), data['tolerance'] * 100, '{:,}'.format(cs['confirmed']), cs['median_ratio'],
                  '{:,}'.format(cs['confirmed_before']), cs['median_ratio_before'], cs['two_sources_agree'],
                  cs['two_sources_agree'] + cs['two_sources_disagree']), '',
              table(['Level band', 'creatures', 'median ours/retail', 'within %.1f%%' % (data['tolerance'] * 100), 'before: median', 'before: within'],
                    [(k, v['n'], v['median_ratio'], v['confirmed'], v['median_ratio_before'], v['within_tolerance_before'])
                     for k, v in cs['by_level_band'].items()]), '',
              'The server gives a creature `CreatureProperties.max_health(creature, level)` and does not read the captured Health: the formula reproduces it, '
              'and the captures it does not reproduce are mostly creatures captured hurt (several healths for one creature and level, the largest equal to the formula) '
              'or scripted below full health. How the formula was found: [semantic registry](semantic-registry.md), "Creature max health"; '
              '[#229](https://github.com/Bezgelor/bezgelor/issues/229).', '']
    if h['comparisons']:
        L += ['## Health: the formula against the archive (Jabbithole)', '',
              '%d comparisons at the source\'s own levels; median ratio ours/retail %.3f; %d within %.1f%%.' % (
                  h['comparisons'], h['median_ratio'], h['within_tolerance'], data['tolerance'] * 100), '',
              table(['Level band', 'comparisons', 'median ours/retail'],
                    [(k, v['n'], v['median_ratio']) for k, v in h['by_level_band'].items()]), '',
              'By the game version each page records (its era):', '',
              table(['Where', 'Jabbithole version', 'confirmed', 'contradicted'],
                    [(r['where'], r['game_version'], r['confirmed'], r['contradicted']) for r in h['by_era']]), '',
              'Open-world pages (Drop 5) agree with the formula, as the final-era captures do. Most built-instance pages that differ are level-50 veteran creatures '
              'whose Drop 5 health is 10-20% below the final build\'s: the final client\'s Creature2OverrideProperties rows were raised after Drop 5 '
              '(Blade-Wind\'s veteran page says 1,000,014, the Drop 5 override of 1,000,000 plus 14 x a Stamina override of 1; the final build has 1,150,000), '
              'and level-50 trash comes out 1.2 times the Drop 5 figure. Those are an older era, and Bezgelor keeps the final build\'s value. '
              'Others pool several Creature2 rows of one name (a page cannot say which row its figure belongs to).', '']

    def listing(title, rows, key, fields, limit=25, only=None):
        sel = [r for r in rows if r.get(key) == 'contradicted' and (only is None or only(r))]
        out = ['### %s' % title, '', '%d contradicted.' % len(sel), '']
        if sel:
            out += [table(fields[0], [fields[1](r) for r in sel[:limit]]), '']
            if len(sel) > limit:
                out += ['... %d more in the JSON.' % (len(sel) - limit), '']
        return out

    L += ['## Built-instance bosses and creatures', '',
          'Tracked in [#230](https://github.com/Bezgelor/bezgelor/issues/230) (health) and [#231](https://github.com/Bezgelor/bezgelor/issues/231) (encounter numbers and ability lists).', '']
    inst_rows = [r for r in data['creatures'] if r['instances']]
    L += listing('Health contradicted', inst_rows, 'health',
                 (['Creature', 'Instance', 'Level (retail)', 'Ours at that level', 'Retail health', 'Era (Jabbithole version)'],
                  lambda r: ('%s (%d)' % (r['name'], r['creature_id']), ', '.join(r['instances']),
                             '-'.join(str(x) for x in r['retail_level']),
                             ' / '.join('{:,}'.format(d['ours']) for d in r['health_detail']),
                             ' / '.join('{:,}'.format(d['retail']) for d in r['health_detail']),
                             r.get('health_version', ''))), limit=60)
    L += listing('Level contradicted', inst_rows, 'level',
                 (['Creature', 'Instance', 'Ours', 'Retail'],
                  lambda r: ('%s (%d)' % (r['name'], r['creature_id']), ', '.join(r['instances']),
                             r['our_levels'], '-'.join(str(x) for x in r['retail_level']))), limit=60)
    L += listing('Abilities in the source that our encounter data lacks', inst_rows, 'abilities',
                 (['Creature', 'Instance', 'Retail abilities not in ours'],
                  lambda r: ('%s (%d)' % (r['name'], r['creature_id']), ', '.join(r['instances']),
                             ', '.join(r.get('abilities_not_in_ours', [])))), limit=60)
    L += ['### Boss numbers from Dulfy\'s veteran guides and the July 2014 patch notes', '',
          'Dulfy\'s numbers are for level-50 veteran mode, rounded as the guide rounds them (health within 8% counts as agreeing). '
          '"filled" means we hold no comparable value (trash interrupt armor, add health, loot rules, world-boss figures). '
          'The guides are of July 2014 (launch era): a veteran health they give below ours is the older era, since the final build\'s Creature2OverrideProperties rows are higher (see the archive section above); Bezgelor keeps the final build\'s value.', '']
    gr = [r for r in data['guides'] if r['status'] in ('confirmed', 'contradicted')]
    L += [table(['Subject', 'Fact', 'Dulfy / patch note', 'Ours', 'Result'],
                [(r['subject'], r['kind'], r['retail'], r['ours'], r['status']) for r in gr]), '']
    gf = [r for r in data['guides'] if r['status'] == 'filled']
    L += ['%d further facts have no counterpart in our data (listed in the JSON): %s.' % (
        len(gf), ', '.join(sorted({(r.get('subject') or r.get('topic')) for r in gf})[:12]) + ('...' if len(gf) > 12 else '')), '']
    L += ['## Open-world creatures', '']
    ow = [r for r in data['creatures'] if not r['instances']]
    L += listing('Level contradicted', ow, 'level',
                 (['Creature', 'Zone', 'Ours (sniffed)', 'Retail'],
                  lambda r: ('%s (%d)' % (r['name'], r['creature_id']), ', '.join(r['zones']), r['our_levels'],
                             '-'.join(str(x) for x in r['retail_level']))), limit=20)
    L += listing('Health contradicted', ow, 'health',
                 (['Creature', 'Zone', 'Level (retail)', 'Ours at that level', 'Retail health'],
                  lambda r: ('%s (%d)' % (r['name'], r['creature_id']), ', '.join(r['zones']),
                             '-'.join(str(x) for x in r['retail_level']),
                             ' / '.join('{:,}'.format(d['ours']) for d in r['health_detail']),
                             ' / '.join('{:,}'.format(d['retail']) for d in r['health_detail']))), limit=20)
    L += ['## Vendors', '']
    ven = data['vendors']
    sel = [r for r in ven if r['status'] == 'contradicted']
    with_page = [r for r in ven if r['status'] != 'no source']
    L += ['%d vendors (the scope, and every merchant that stands in the world we spawn) have a retail stock list; **%d** of them differ from ours, **%d** of them are exactly the retail list.' % (
        len(with_page), len(sel), sum(1 for r in with_page if r.get('exact'))), '']
    if sel:
        L += [table(['Vendor', 'Our items', 'Retail items', 'In both', 'Retail examples'],
                    [('%s (%d)' % (r['name'], r['creature_id']), r['ours_count'], r['retail_count'], r['overlap'],
                      ', '.join(x for x in r['retail_sample'] if x)) for r in sel[:30]]), '']
        if len(sel) > 30:
            L += ['... %d more in the JSON.' % (len(sel) - 30), '']
    L += ['A vendor with an archived page gets exactly that list (`vendor_stock.json`, provenance `reference`, built by `tools/vendor_inventory_generator.py` from `jabbithole_vendors.json`). '
          'Every other vendor keeps the list generated from its type, provenance `guess`, filtered of the client rows retail never sold and the rows it cannot price; the server offers that filtered list '
          '([#213](https://github.com/Bezgelor/bezgelor/issues/213)). '
          '"confirmed" here measures the generator\'s output against the page it was built from, so a vendor with a page is expected to read confirmed; the open question is the vendors with no page and the era of the pages (2014-2017).', '',
          '## Drops', '']
    dr = [r for r in data['drops'] if r['status'] != 'no source']
    if dr:
        tot = sum(r['retail_items'] for r in dr)
        L += ['%d creatures have a retail drop list (%s items in all, and %s that the game has since retired, which are left out). For those, the share of recorded drops our pools can produce: %.0f%% (junk, materials, meat, signs, Settler resources, quest items), a further %.0f%% are gear a level-based pool covers, %.0f%% are items no pool of ours produces (junk of other families, rune focuses and fragments, power cores, meat and fish, boss gear, and so on).' % (
            len(dr), '{:,}'.format(tot), '{:,}'.format(sum(r['retired'] for r in dr)),
            100 * statistics.mean(r['share_in_pool'] for r in dr), 100 * statistics.mean(r['share_in_gear'] for r in dr),
            100 * statistics.mean(r['share_outside'] for r in dr)), '']
    if data['drop_composition']:
        L += ['### Relative weights: what the recorded drops were made of', '',
              'Per loot tier (Creature2Difficulty rank and group size, as `BezgelorWorld.Loot.Profile` maps them), the share of recorded drops that were junk, survivalist material or meat, runecrafting signs, gear, or something else '
              '(quest, path and tradeskill items, consumables, schematics). "Ours" is the share the tier\'s configured rates imply (expected items per kill by class, normalised; the rates are designed values). '
              'Both columns are shares of items, so they say nothing about how many items a kill yields.', '',
              table(['Tier', 'creatures', 'recorded drops', 'junk (retail / ours)', 'material', 'sign', 'gear', 'other (retail)'],
                    [(r['tier'], r['creatures'], r['recorded_drops'],
                      '%.0f%% / %.0f%%' % (100 * r['retail']['junk'], 100 * r['ours']['junk']),
                      '%.0f%% / %.0f%%' % (100 * r['retail']['material'], 100 * r['ours']['material']),
                      '%.0f%% / %.0f%%' % (100 * r['retail']['sign'], 100 * r['ours']['sign']),
                      '%.0f%% / %.0f%%' % (100 * r['retail']['gear'], 100 * r['ours']['gear']),
                      '%.0f%%' % (100 * r['retail']['other'])) for r in data['drop_composition']]), '']
    L += ['## Quests', '']
    q = [r for r in data['quests'] if r['level'] != 'no source']
    L += ['%d quests have a retail page. Level, minimum level, giver, experience and credits are compared with the formulas of `BezgelorWorld.Quest.Info`; reward items are compared as sets. '
          'The archived reward lists predate Reloaded, whose patch notes say quest rewards were adjusted so that their item levels more closely represent the challenge level of their quests: '
          'items we add on top of an archived list are not counted as a disagreement, and an archived reward we lack is often that version difference.' % len(q), '']
    for fld, title in (('level', 'Level'), ('min_level', 'Minimum level'), ('giver', 'Giver'), ('rewards', 'Reward items'), ('xp', 'Experience'), ('credits', 'Credits')):
        sel = [r for r in q if r.get(fld) == 'contradicted']
        L += ['### %s contradicted: %d' % (title, len(sel)), '']
        if sel:
            if fld == 'level':
                rows = [(r['title'], r['quest_id'], r['ours_level'], r['retail_level']) for r in sel[:15]]
                L += [table(['Quest', 'Quest2', 'Ours (conLevel)', 'Retail'], rows), '']
            elif fld == 'min_level':
                rows = [(r['title'], r['quest_id'], r['ours_min_level'], r['retail_min_level']) for r in sel[:15]]
                L += [table(['Quest', 'Quest2', 'Ours (preq_level)', 'Retail'], rows), '']
            elif fld == 'giver':
                rows = [(r['title'], r['quest_id'], ', '.join(r['our_givers']), ', '.join(r['retail_givers'])) for r in sel[:15]]
                L += [table(['Quest', 'Quest2', 'Ours', 'Retail'], rows), '']
            elif fld in ('xp', 'credits'):
                rows = [(r['title'], r['quest_id'], r['ours_' + fld], r['retail_' + fld]) for r in sel[:15]]
                L += [table(['Quest', 'Quest2', 'Ours (formula)', 'Retail'], rows), '']
            else:
                rows = [(r['title'], r['quest_id'], len(r['our_reward_items']), len(r['retail_reward_items']),
                         len(set(r['our_reward_items']) & set(r['retail_reward_items']))) for r in sel[:15]]
                L += [table(['Quest', 'Quest2', 'Our reward items', 'Retail', 'In both'], rows), '']
    L += ['## Proposed follow-ups (not done in this pass)', '',
          '1. **Health** ([#229](https://github.com/Bezgelor/bezgelor/issues/229), [#230](https://github.com/Bezgelor/bezgelor/issues/230)): done for the formula (BaseHealth\' + 14 x Stamina\', with Creature2OverrideProperties; the server and these tools use it). Left: the built-instance rows above that differ are older-era pages or pages that pool several rows; the other override properties (interrupt armor, move speed) are [#240](https://github.com/Bezgelor/bezgelor/issues/240).',
          '2. **Vendor stock** ([#213](https://github.com/Bezgelor/bezgelor/issues/213)): done for every vendor with an archived page (see Vendors above). Left: the vendors no page matched (a name the archive lacks, or two pages for one name that cannot be told apart).',
          '3. **Abilities**: give open-world creatures the ability lists of `jabbithole_creatures.json` (Spell4 ids, checked against our Spell4 table in the coverage section; [#232](https://github.com/Bezgelor/bezgelor/issues/232)).',
          '4. **Loot pools**: add the retail items (junk of other families, rune focuses and fragments, power cores, boss gear) to the pools of the creatures that drop them, keeping our rates, which stay designed values. The shares in `jabbithole_drops.json` give the relative frequency of items within one creature only ([#233](https://github.com/Bezgelor/bezgelor/issues/233)).',
          '5. **Quests** ([#239](https://github.com/Bezgelor/bezgelor/issues/239)): the level, minimum level, giver, experience and credit checks above are a regression test for the quest formulas; look at the reward lists that differ, and extend the harvest to the quests no page matched by title.',
          '6. **Re-run**: `harvest.py fetch` is resumable; after more pages arrive, `build_facts.py`, `apply_facts.py` and `reconcile.py` refresh everything.', '']
    return '\n'.join(L).rstrip() + '\n'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--check', action='store_true')
    a = ap.parse_args()
    data = build(Ctx())
    new_md = md(data)
    new_json = json.dumps(data, indent=0, sort_keys=True, ensure_ascii=False, separators=(',', ':')) + '\n'
    if a.check:
        for path, new in ((OUT_MD, new_md), (OUT_JSON, new_json)):
            cur = open(path, encoding='utf8').read() if os.path.exists(path) else ''
            if cur != new:
                print('stale: %s (run: python3 -I tools/ground_truth/reconcile.py)' % os.path.relpath(path, g.ROOT))
                return 1
        print('ground-truth reconciliation is up to date')
        return 0
    open(OUT_MD, 'w', encoding='utf8').write(new_md)
    open(OUT_JSON, 'w', encoding='utf8').write(new_json)
    for k, v in data['summary'].items():
        print('%-28s %s' % (k, v))
    print('coverage:', json.dumps(data['coverage']))
    return 0


if __name__ == '__main__':
    sys.exit(main())
