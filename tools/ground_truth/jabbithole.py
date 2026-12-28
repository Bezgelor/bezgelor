"""Parsers for archived Jabbithole pages (NPCs, quests). Facts only: names, numbers, ids; no page text kept.

Jabbithole URL ids: items end in the Item2 id, spells in the Spell4 id, quests in the Quest2 id; an NPC
slug ends in Jabbithole's zone id (see plan_scope.py), so an NPC is identified by (name, zone).
"""
import html
import re

TAG = re.compile(r'<[^>]+>')


def _text(s):
    return html.unescape(TAG.sub('', s)).replace('\xa0', ' ').strip()


def _num(s):
    s = s.replace(',', '').strip()
    return int(s) if re.fullmatch(r'\d+', s) else None


def _range(s):
    """'12 - 14' -> [12, 14]; '8' -> [8, 8]"""
    m = re.fullmatch(r'\s*([\d,]+)(?:\s*-\s*([\d,]+))?\s*', s or '')
    if not m:
        return None
    lo = int(m.group(1).replace(',', ''))
    hi = int(m.group(2).replace(',', '')) if m.group(2) else lo
    return [lo, hi]


def _tab(t, tab_id):
    i = t.find('id="%s"' % tab_id)
    if i < 0:
        return ''
    j = t.find('<div id="tab-', i + 10)
    return t[i:j if j > 0 else len(t)]


def _rows(seg):
    return re.findall(r'<tr>(.*?)</tr>', seg, re.S)


def _id_from_href(href):
    m = re.search(r'-(\d+)$', href)
    return int(m.group(1)) if m else None


def _price(cell):
    """'34s 83c' -> copper (1 silver = 100 copper, 1 gold = 100 silver, platinum 100 gold)."""
    s = _text(cell)
    total, seen = 0, False
    for n, unit in re.findall(r'(\d+)\s*([pgsc])', s):
        seen = True
        total += int(n) * {'c': 1, 's': 100, 'g': 10000, 'p': 1000000}[unit]
    return total if seen else None


# The currencies a vendor page names, by CurrencyType id
CURRENCIES = {'Renown': 2, 'Elder Gem': 3, 'Crafting Vouchers': 4, 'Prestige': 5, 'Glory': 7}


def _costs(cell):
    """A price in another currency or in items: 'Renown x 5,000' -> [{'currency': 2, 'amount': 5000}], an item link
    'x 1 + Glory x 625' -> [{'item': 39749, 'amount': 1}, {'currency': 7, 'amount': 625}]. None for a price in
    credits, and for one with a part we can't read (a page shows '19s 90c +' with nothing after the plus)."""
    if _price(re.sub(r'<a .*?</a>', '', cell, flags=re.S)) is not None:
        return None
    out = []
    for part in re.split(r'\s\+\s', cell):
        text = re.sub(r'\s+', ' ', _text(part)).strip()
        m = re.fullmatch(r'(.*?)\s*x ([\d,]+)', text)
        if not m:
            return None
        amount = int(m.group(2).replace(',', ''))
        link = re.search(r'<a class="q\d" href="/items/([^"]+)">', part)
        if link:
            out.append({'item': _id_from_href(link.group(1)), 'amount': amount})
        elif m.group(1) in CURRENCIES:
            out.append({'currency': CURRENCIES[m.group(1)], 'amount': amount})
        else:
            return None
    return out or None


def tab_labels(t):
    out = {}
    for tid, label in re.findall(r'<li><a href="#(tab-[a-z-]+)">(.*?)</a></li>', t, re.S):
        out[tid] = re.sub(r'\s+', ' ', _text(label))
    return out


def parse_npc(t):
    """Fact fields of one NPC page (None when the page has no creature block)."""
    m = re.search(r'<h1>(.*?)<span>', t, re.S)
    if not m:
        return None
    out = {'name': _text(m.group(1))}
    a = re.search(r'<aside class="side-info">(.*?)</aside>', t, re.S)
    if not a:
        return None
    side = a.group(1)
    zm = re.search(r'Found in:\s*<strong><a href="/zones/([^"]+)">(.*?)</a>', side, re.S)
    if zm:
        out['zone'] = _text(zm.group(2))
        out['zone_id'] = _id_from_href(zm.group(1))
    for key, label in (('level', 'Level'), ('rank', 'Rank'), ('eliteness', 'Eliteness'), ('health', 'Health'),
                       ('last_seen', 'Last seen in')):
        mm = re.search(label + r':\s*([^<]*)<br>', side)
        if mm:
            v = mm.group(1).strip()
            out[key] = _range(v) if key in ('level', 'health') else v
    # Reaction: one coloured letter per faction (E Exile, D Dominion); the class digit is the site's colour code
    # (2 on friendly vendors, 0 on hostile bosses; the site does not name the codes)
    reac = re.findall(r'<span class="disp(\d)">(.)</span>', side)
    if reac:
        out['reaction'] = {letter: int(code) for code, letter in reac}
    loc = re.search(r'class="location_small"[^>]*title="(-?\d+),(-?\d+)"', t, re.S)
    if loc:
        out['map_point'] = [int(loc.group(1)), int(loc.group(2))]
    labels = tab_labels(t)
    out['tabs'] = {k: v for k, v in labels.items() if not k.startswith('tab-common')}
    # drops: item id, name, recorded count / recorded total. The tab holds one table per "Show drops since" option
    # (Drop 5, Drop 4, launch: nested samples, newest first); we keep the largest sample.
    drops, since = [], None
    for tab in ('tab-vdrop', 'tab-odrop'):
        seg = _tab(t, tab)
        if not seg:
            continue
        opts = [_text(o) for o in re.findall(r'<option>(.*?)</option>', seg, re.S)]
        tables = re.findall(r'<table.*?</table>', seg, re.S)
        parsed = []
        for k, tb in enumerate(tables):
            rows = []
            for r in _rows(tb):
                im = re.search(r'<a class="q\d" href="/items/([^"]+)">(.*?)</a>', r, re.S)
                cm = re.search(r'\((\d+)/(\d+)\)', r)
                if im and cm:
                    rows.append({'item_id': _id_from_href(im.group(1)), 'name': _text(im.group(2)),
                                 'recorded': int(cm.group(1)), 'of': int(cm.group(2))})
            if rows:
                parsed.append((max(x['of'] for x in rows), opts[k] if len(opts) == len(tables) else None, rows))
        if parsed:
            best = max(parsed, key=lambda x: x[0])
            drops, since = best[2], best[1]
    out['drops'] = drops
    out['drops_since'] = since
    # vendor stock
    sells = []
    for r in _rows(_tab(t, 'tab-sell')):
        im = re.search(r'<a class="q\d" href="/items/([^"]+)">(.*?)</a>', r, re.S)
        if not im:
            continue
        cells = re.findall(r'<td[^>]*>(.*?)</td>', r, re.S)
        sells.append({'item_id': _id_from_href(im.group(1)), 'name': _text(im.group(2)),
                      'level': _num(_text(cells[4])) if len(cells) > 4 else None,
                      'price_copper': _price(cells[-1]) if cells else None,
                      'costs': _costs(cells[-1]) if cells else None})
    out['sells'] = sells
    # abilities (Spell4 ids)
    abis = []
    for r in _rows(_tab(t, 'tab-abi')):
        sm = re.search(r'<a href="/spells/([^"]+)">(.*?)</a>', r, re.S)
        if sm:
            abis.append({'spell_id': _id_from_href(sm.group(1)), 'name': _text(sm.group(2))})
    out['abilities'] = abis
    # quests the creature takes part in
    quests = {}
    for tid, label in labels.items():
        if tid in ('tab-oq', 'tab-sq', 'tab-eq', 'tab-q', 'tab-start', 'tab-end') or 'quests' in label.lower():
            ids = [_id_from_href(h) for h in re.findall(r'href="/quests/([^"]+)"', _tab(t, tid))]
            quests[tid] = sorted({i for i in ids if i})
    out['quests'] = quests
    return out


def parse_quest(t):
    """Quest page facts. The quest id is the slug suffix (Quest2 id); the chat link `<Q0e43>` is the same id in hex."""
    m = re.search(r'<h1>(.*?)<span>', t, re.S)
    a = re.search(r'<aside class="side-info">(.*?)</aside>', t, re.S)
    if not m or not a:
        return None
    side = a.group(1)
    out = {'title': _text(m.group(1))}
    ch = re.search(r'&lt;Q([0-9a-f]+)&gt;', side)
    if ch:
        out['quest_id'] = int(ch.group(1), 16)
    for key, label in (('level', 'Level'), ('min_level', 'Minimum level'), ('xp', 'XP reward'), ('difficulty', 'Difficulty')):
        mm = re.search(r'(?<![A-Za-z])' + label + r':\s*([\d,]+)\s*<br>', side)
        if mm:
            out[key] = _num(mm.group(1))
    for key, label in (('category', 'Category'), ('episode', 'Episode'), ('last_seen', 'Last seen in')):
        mm = re.search(label + r':\s*([^<]*)<br>', side)
        if mm:
            out[key] = mm.group(1).strip()

    def people(label):
        mm = re.search(label + r':\s*<ul>(.*?)</ul>', side, re.S)
        return sorted({h for h in re.findall(r'href="/npcs/([^"]+)"', mm.group(1))}) if mm else []

    out['started_by'] = people('Started by')
    out['completed_by'] = people('Completed by')
    rw = re.search(r'<h4 class="white">Rewards:</h4>(.*?)<div class="clear">', t, re.S)
    rewards = {'items': [], 'cash_copper': None, 'reputation': []}
    if rw:
        seg = rw.group(1)
        cm = re.search(r'Cash:\s*([^<]*)<', seg)
        if cm:
            rewards['cash_copper'] = _price(cm.group(1))
        for h, name, tail in re.findall(r'<a class="q\d" href="/items/([^"]+)">(.*?)</a>([^<]*)', seg, re.S):
            rewards['items'].append({'item_id': _id_from_href(h), 'name': _text(name), 'choice': 'choice' in tail})
        for fac, amt in re.findall(r'<a href="/factions/([^"]+)">.*?</a>:\s*([+-]?\d+)', seg, re.S):
            rewards['reputation'].append({'faction': fac, 'amount': int(amt)})
    out['rewards'] = rewards
    return out


def parse_item(t):
    """Item page facts: the 'Dropped by' table (tab-vdrop). Returns None when the page has no item block, else
    {'name', 'droppers': [{'name','npc_slug','zone','zone_slug','level','recorded','of'}], 'since'}.
    The tab holds one table per "Show drops since" option (nested samples, newest first); the largest sample is kept,
    as parse_npc does. A dropper's chance is a share of recorded drops, not a per-kill rate."""
    m = re.search(r'<h1[^>]*>(.*?)<span>', t, re.S)
    if not m:
        return None
    out = {'name': _text(m.group(1)), 'droppers': [], 'since': None}
    seg = _tab(t, 'tab-vdrop')
    if not seg:
        return out
    opts = [_text(o) for o in re.findall(r'<option>(.*?)</option>', seg, re.S)]
    tables = re.findall(r'<table.*?</table>', seg, re.S)
    parsed = []
    for k, tb in enumerate(tables):
        rows = []
        for r in _rows(tb):
            nm = re.search(r'<a href="/npcs/([^"]+)">(.*?)</a>', r, re.S)
            cm = re.search(r'\((\d+)/(\d+)\)', r)
            if not (nm and cm):
                continue
            zm = re.search(r'<a href="/zones/([^"]+)">(.*?)</a>', r, re.S)
            cells = re.findall(r'<td[^>]*>(.*?)</td>', r, re.S)
            lv = _range(_text(re.sub(r'<span.*?</span>', '', cells[1], flags=re.S))) if len(cells) > 1 else None
            rows.append({'name': _text(nm.group(2)), 'npc_slug': nm.group(1),
                         'zone': _text(zm.group(2)) if zm else None, 'zone_slug': zm.group(1) if zm else None,
                         'level': lv, 'recorded': int(cm.group(1)), 'of': int(cm.group(2))})
        if rows:
            parsed.append((max(x['of'] for x in rows), opts[k] if len(opts) == len(tables) else None, rows))
    if parsed:
        best = max(parsed, key=lambda x: x[0])
        out['droppers'], out['since'] = best[2], best[1]
    return out


def parse_item_contents(t):
    """A container item page's 'Contains' table (tab-ocontains): what opening it gave, as recorded by Jabbithole's
    users. Returns None when the page has no such tab, else [{'id', 'recorded', 'of'}] in page order: the Item2 id
    of each item and its share of every item recorded from the container (`recorded` of `of`), not a per-open
    chance. A set that gives all its items on each open shows each of them at about the same count."""
    seg = _tab(t, 'tab-ocontains')
    if not seg:
        return None
    out = []
    for r in _rows(seg):
        ids = [_id_from_href(h) for h in re.findall(r'<a [^>]*href="/items/([^"]+)"', r)]
        cm = re.search(r'\((\d+)/(\d+)\)', r)
        if not ids or ids[0] is None or not cm:
            continue
        out.append({'id': ids[0], 'recorded': int(cm.group(1)), 'of': int(cm.group(2))})
    return out
