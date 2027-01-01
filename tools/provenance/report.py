#!/usr/bin/env python3
"""Write docs/community/wildstar-delta.md: how Bezgelor differs from retail WildStar.

    python -I tools/provenance/report.py            # (re)write the document
    python -I tools/provenance/report.py --check    # exit 1 when the committed copy is stale

Reads, with the same rules as BezgelorData.Provenance (apps/bezgelor_data):
  * apps/bezgelor_data/priv/provenance.json and the data files it classifies
    (every record with a `provenance` field; see docs/design/provenance.md);
  * docs/design/designed-values.md (behaviour and numbers chosen in code).
The output has no timestamps: the same inputs give the same bytes.
"""
import collections
import json
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
REGISTRY = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'provenance.json')
DESIGNED = os.path.join(ROOT, 'docs', 'design', 'designed-values.md')
OUT = os.path.join(ROOT, 'docs', 'community', 'wildstar-delta.md')

CLASSES = ('reference', 'derived', 'guess')
# The game areas, in the order of the page: what a player meets first comes first.
THEMES = [
    'Combat and classes', 'Quests, paths and progression', 'New player experience', 'Open world and spawns',
    'Instances and bosses', 'PvP', 'Economy and items', 'Crafting', 'Housing', 'Social', 'Server and tooling',
]
THEME_ALIAS = {'Quests and paths': 'Quests, paths and progression', 'Quests': 'Quests, paths and progression',
               'Economy': 'Economy and items'}

# designed-values.md area heading (prefix) -> theme
DESIGNED_THEME = [
    ('Combat', 'Combat and classes'), ('Movement', 'Combat and classes'), ('Spells', 'Combat and classes'), ('Death', 'Combat and classes'),
    ('Classes', 'Combat and classes'), ('Abilities', 'Combat and classes'), ('Encounter simulator', 'Instances and bosses'),
    ('Experience', 'Quests, paths and progression'), ('Quests', 'Quests, paths and progression'),
    ('Paths', 'Quests, paths and progression'), ('Challenges', 'Quests, paths and progression'),
    ('Achievements', 'Quests, paths and progression'), ('Lore', 'Quests, paths and progression'),
    ('Loot', 'Economy and items'), ('Inventory', 'Economy and items'), ('Bank', 'Economy and items'),
    ('Economy', 'Economy and items'), ('Trade', 'Economy and items'), ('Marketplace', 'Economy and items'),
    ('Storefront', 'Economy and items'), ('Account layer', 'Economy and items'), ('Mail', 'Social'),
    ('Designed spawns', 'Open world and spawns'), ('Travel', 'Open world and spawns'), ('Mounts', 'Open world and spawns'),
    ('Public events', 'Open world and spawns'),
    ('Combat Training Room', 'Instances and bosses'), ('Instances', 'Instances and bosses'),
    ('Instanced maps', 'Instances and bosses'), ('Zone scripting', 'Instances and bosses'),
    ('Matching', 'Instances and bosses'), ('Ruins of Kel Voreth', 'Instances and bosses'),
    ('New player experience', 'New player experience'),
    ('Battlegrounds', 'PvP'), ('Duels', 'PvP'),
    ('Housing', 'Housing'), ('Tradeskills', 'Crafting'),
    ('Groups', 'Social'), ('Chat', 'Social'), ('Social', 'Social'), ('Guilds', 'Social'),
]


def theme_of_designed(area):
    for prefix, theme in sorted(DESIGNED_THEME, key=lambda p: -len(p[0])):
        if area.startswith(prefix):
            return theme
    return 'Server and tooling'


def nonempty(v):
    return isinstance(v, str) and v.strip() != ''


# -- data files ----------------------------------------------------------------------

# The client's text, for a record that carries an id or a text id instead of a name: the data
# files committed to the repository name a thing by its id (`name_text_id`, a creature id), and
# BezgelorData.Names resolves it at load. Read lazily: the report needs the extracted tables.
_TEXTS = None
_CREATURES = None


def client_texts():
    global _TEXTS
    if _TEXTS is None:
        _TEXTS = json.load(open(os.path.join(DATA, 'texts.json')))['texts']
    return _TEXTS


def creature_text_ids():
    global _CREATURES
    if _CREATURES is None:
        _CREATURES = {c['id']: c.get('name_text_id') for c in
                      json.load(open(os.path.join(DATA, 'creatures.json')))['creatures']}
    return _CREATURES


def ref_text(ref):
    """A stored name reference as text, as `BezgelorData.Names.resolve/1` reads it: a text id, its
    text-id or own-text note, and our own name when the client has no text for the thing."""
    name = client_texts().get(str(ref.get('text_id'))) or ref.get('name')
    if not isinstance(name, str) or not name:
        return None
    note = client_texts().get(str(ref.get('note_text_id'))) or ref.get('note')
    return name + (' (%s)' % note if note else '')


def own_name(m):
    for k in ('name', 'ability', 'id', 'text', 'title'):
        v = m.get(k)
        if isinstance(v, (str, int)) and not isinstance(v, bool):
            return str(v)
        if isinstance(v, dict):
            name = ref_text(v)
            if name:
                return name
    # A record that names a thing by its text id: the client's text, as the server resolves it.
    if isinstance(m.get('name_text_id'), int) and m['name_text_id']:
        name = client_texts().get(str(m['name_text_id']))
        if name:
            return name
    return None


def creature_name(m):
    """The name of the creature a record places, from its `creature_id` (a designed spawn names its
    creature only by that id); an inherited name still wins, so this is the walk's last resort."""
    cid = m.get('creature_id')
    if isinstance(cid, int) and not isinstance(cid, bool):
        tid = creature_text_ids().get(cid)
        return client_texts().get(str(tid)) if tid else None
    return None


def citation(m):
    s = m.get('source')
    return s if isinstance(s, str) and s not in CLASSES else None


def walk(o, path, name, basis, out):
    if isinstance(o, dict):
        name = own_name(o) or name or creature_name(o)
        for b in (o.get('basis'), citation(o)):
            if nonempty(b):
                basis = b
                break
        if 'provenance' in o:
            out.append((join(path), name, o, basis))
        for k, v in o.items():
            walk(v, path + [k], name, basis, out)
    elif isinstance(o, list):
        for i, v in enumerate(o):
            walk(v, path + ['[%d]' % i], name, basis, out)


def join(path):
    s = ''
    for p in path:
        if p.startswith('['):
            s += p
        else:
            s = p if not s else s + '.' + p
    return s


def data_records(reg):
    recs = []
    names = {}
    files = []
    for root, _, fs in os.walk(DATA):
        for fn in fs:
            if fn.endswith('.json'):
                files.append(os.path.relpath(os.path.join(root, fn), DATA))
    files.sort()
    record_files = sorted(list(reg['records']) + [f for f in files if f.startswith('instances/')])
    for f in record_files:
        with open(os.path.join(DATA, f)) as fh:
            doc = json.load(fh)
        if f in reg['records']:
            area = reg['records'][f]['area']
        else:
            area = reg['instance_areas'].get(doc.get('kind'), reg['instance_default_area'])
        names[f] = doc.get('name') if isinstance(doc, dict) else None
        found = []
        walk(doc, [], None, None, found)
        for path, name, rec, basis in found:
            recs.append(dict(file=f, area=area, path=path, name=name, provenance=rec['provenance'], basis=basis))
    for f, c in sorted(reg['files'].items()):
        recs.append(dict(file=f, area=c['area'], path='(whole file)', name=None, provenance=c['provenance'], basis=c['basis']))
    return recs, names


def split_area(area):
    theme, _, sub = area.partition(': ')
    return THEME_ALIAS.get(theme, theme), (sub or theme)


# -- designed-values.md ---------------------------------------------------------------

def parse_designed():
    area = None
    entries = []
    cur = None
    for ln in open(DESIGNED).read().split('\n'):
        if ln.startswith('## '):
            if cur:
                entries.append(cur)
            cur = None
            area = ln[3:].strip()
            continue
        if ln.startswith('### '):
            continue
        if ln.startswith('- ') and area and area != 'How to change a value':
            if cur:
                entries.append(cur)
            cur = {'area': area, 'text': ln[2:]}
        elif cur is not None and ln.startswith('  '):
            cur['text'] += ' ' + ln.strip()
        elif cur is not None:
            entries.append(cur)
            cur = None
    if cur:
        entries.append(cur)
    for e in entries:
        t = e['text']
        m = re.findall(r'Status:\s*(.*?)\.?\s*$', t)
        if m:
            st = m[-1]
        else:
            parts = t.split(' — ')
            st = parts[-1] if len(parts) >= 4 else ''
        e['status'] = st
        low = st.lower()
        if 'guess' in low or 'basis unknown' in low or 'to tune' in low:
            e['kind'] = 'guess'
        elif low.startswith('nf deviation') or 'nf deviation' in low:
            e['kind'] = 'nf deviation'
        elif low.startswith(('derived', 'reference', 'client', 'from the client')):
            e['kind'] = 'derived'
        else:
            e['kind'] = 'designed'
        e['title'] = entry_title(t)
    return entries


def entry_title(t):
    m = re.match(r'\*\*(.+?)\*\*', t) or re.match(r'`(.+?)`', t)
    s = m.group(1) if m else t
    s = re.sub(r'\s+', ' ', s).strip().rstrip(':')
    return s if len(s) <= 160 else s[:157] + '...'


# -- output ---------------------------------------------------------------------------
#
# Layout of the page (h1 to h4 get anchors on GitHub and on the site, so nothing deeper is used):
#   h1  title, then a short summary and the contents list
#   h2  What is different on purpose; How to read the rest; How to read this page; Where we stand, by area; one section per game area
#   h3  one per kind of data in an area (adventures, vendors, ...), and "<Area>: chosen in code"
#   h4  one per instance or data file that has guesses to list
# Every list of like items is a table. Records of one file that share a basis are merged into one row.
# The tables of guesses are preceded by the comment GUESS_MARK: BezgelorWorld.BugReport.Triage reads
# the rows after it as the guesses a player report can be checked against.

GUESS_MARK = '<!-- guesses -->'
BASIS_CLIP = 240       # characters of a basis shown in a table; the full text is in the data file
STATUS_CLIP = 120
MAX_NAMES = 4          # names listed in a merged row before "and N more"
MAX_INDEX_PARTS = 6    # index ranges listed in a merged row before "N records"

# a line under each area's heading, and a shorter one in the contents list
THEME_INTRO = {
    'Combat and classes': (
        'How fights, spells, abilities and classes behave. The client gives us the spell, ability and creature '
        'tables; the numbers that shape a fight (swing timers, scaling, thresholds, what a death costs) are mostly '
        'ours.',
        'spells, abilities, damage, death'),
    'Quests, paths and progression': (
        'Quest rules and rewards come from the client tables. Path missions (Soldier holdouts, Scientist scans, '
        'Explorer vistas, Settler builds) and a few quest areas are placed by us where the client names a goal but '
        'not a place.',
        'quests, path missions, experience, achievements'),
    'New player experience': (
        'The tutorial and the first minutes of a character. The tutorial map and its scripting come from the client; '
        'the order of the steps and the pacing are partly ours.',
        'the tutorial and first steps'),
    'Open world and spawns': (
        'Where creatures stand, how they patrol, which public events run in the open world, where teleporters lead '
        'and how we travel. The client has the creature rows; it does not say where most of them stood. Where the '
        'NexusForever world database has a capture we use it; the rest is placed by rules or by hand.',
        'creature spawns, public events, teleporters, travel, mounts'),
    'Instances and bosses': (
        'Adventures, dungeons, expeditions, raids, world bosses and the smaller instanced maps. The client holds the '
        'creatures, spells and most of the quest text; it does not hold the room layouts, trash packs, boss '
        'timelines or kill-time targets, so those are the largest block of guesses on this page. How they are '
        'tested and tuned, with results, is in [instance-testing.md](instance-testing.md).',
        'adventures, dungeons, expeditions, raids, world bosses'),
    'PvP': (
        'Battlegrounds, warplots, arenas and duels. Public event rows and some plug lists come from the client; '
        'objective timers and scoring are partly ours.',
        'battlegrounds, warplots, arenas, duels'),
    'Housing': (
        'Housing plots and plugs are read from the client tables; what the decor does and how plots are priced is '
        'in the choices made in code.',
        'plots, plugs, decor'),
    'Crafting': (
        'Tradeskills, gathering and crafting. Recipes and schematics come from the client; the rates, timers and '
        'yields are ours.',
        'tradeskills, gathering, crafting'),
    'Economy and items': (
        'What drops, what vendors sell, what things cost. The archived retail vendor pages settle the stock of the '
        'vendors that have one; for every other vendor, and for drop pools, the client has no table, so we '
        'generate them by rule.',
        'loot, vendors, prices, trade, marketplace'),
    'Social': (
        'Chat, groups, guilds, friends, mail. The protocol is the client\'s; limits, timers and moderation rules '
        'are ours.',
        'chat, groups, guilds, mail'),
    'Server and tooling': (
        'Everything that is about running the server rather than the game: sessions, security, logging, the admin '
        'portal, player reports.',
        'sessions, security, portal, reports'),
}

# a line under each kind of data (h3), by the sub-area name in provenance.json
SUB_INTRO = {
    'Adventures': 'Five-player instances, nearly all from the Dominion and Exile story arcs.',
    'Dungeons': 'Five-player instances at level 15 and above.',
    'Expeditions': 'The older group instances, with their rooms and event chains.',
    'Micro instances': 'Small instanced maps, each a single room or event.',
    'Raids': 'Twenty- and forty-player instances.',
    'Talking heads': 'The communicator messages that play at fixed moments.',
    'World bosses': 'Bosses that stand in the open world for a group to fight.',
    'Creature abilities': 'The spells unscripted creatures cast besides their auto-attack: the archived Jabbithole lists merged with spells seen cast in captured traffic.',
    'Creature spawns': 'Where open-world creatures stand and walk: NexusForever imports and hand-written placeholders, each labelled as a whole file.',
    'Eldan Teleporters': 'The teleporters of the Eldan ruins and the Exo-Lab doors.',
    'Taxi vehicles': 'The vehicle a flight-path taxi seats the player in.',
    'Public events': 'Open-world public events the server runs.',
    'Quest spawns': 'Creatures we placed for quest objectives the client names but does not locate.',
    'Retail facts (ground truth)': 'Facts harvested from archived retail sources; see [ground-truth-reconciliation.md](ground-truth-reconciliation.md).',
    'Path missions': 'Soldier holdouts, Scientist scans and Soldier missions.',
    'Area objectives': 'Quest objectives whose area we placed.',
    'Starter item drops': 'The creature that drops the item which starts a quest with no giver.',
    'Battlegrounds': 'Public events of the battlegrounds.',
    'Warplots and arenas': 'The plug lists of warplots.',
    'Loot': 'Drop pools.',
    'Vendors': 'Vendor types, prices and stock.',
    'New player experience': 'The tutorial map and its steps.',
    'Housing': 'Housing sockets, plugs and props.',
    'Server and tooling': 'Generated indexes used by the tools.',
}


def md_escape(s):
    """Make client text safe in a table cell, outside code spans.

    Names and bases come from client strings such as `[M][TELEGRAPH](at) Humanoid ...`; left as they
    are, Markdown reads `[TELEGRAPH](at)` as a link and drops the brackets. `<name>` would read as a tag
    and `*` as emphasis. Code spans (between backticks) show a backslash literally, so they are only
    given the escape a table needs for a pipe.
    """
    parts = re.split(r'(`[^`\n]*`)', s)
    out = []
    for p in parts:
        if p.startswith('`') and p.endswith('`') and len(p) > 1:
            out.append(p.replace('|', '\\|'))
        else:
            out.append(p.replace('\\', '\\\\').replace('[', '\\[').replace(']', '\\]').replace('*', '\\*')
                       .replace('<', '&lt;').replace('|', '\\|'))
    return ''.join(out)


def clip(s, n=BASIS_CLIP):
    """Collapse whitespace; cut at a word (and at a sentence end when one is near) to at most n characters."""
    s = re.sub(r'\s+', ' ', s or '').strip()
    if len(s) <= n:
        return s
    cut = s[:n - 3]
    end = max(cut.rfind('. '), cut.rfind('; '))
    if end > n * 0.6:
        return cut[:end + 1]
    return cut[:cut.rfind(' ')].rstrip(' ,;:(') + '...' if ' ' in cut else cut + '...'


def cell(s, n=None):
    s = re.sub(r'\s+', ' ', s or '').strip()
    return md_escape(clip(s, n) if n else s)


def clean_name(s):
    """Client names carry plural markup such as `Battery{p:Batteries}`; show the singular."""
    return re.sub(r'\{[a-z]:[^}]*\}', '', re.sub(r'\s+', ' ', s or '')).strip()


def heading_slug(text):
    """The anchor GitHub and the site (BezgelorPortalWeb.CommunityDocs.Markdown) make from a heading."""
    t = re.sub(r'[^\w\- ]', '', text.lower())
    return t.replace(' ', '-')


def n_(k, one, many=None):
    return '%s %s' % (format(k, ','), one if k == 1 else (many or one + 's'))


def counts_of(recs):
    c = collections.Counter(r['provenance'] for r in recs)
    return [c[k] for k in CLASSES]


def share(n, total):
    return '%.1f%%' % (100.0 * n / total) if total else '0%'


def fmt(n):
    return format(n, ',')


# -- grouping of records into table rows ---------------------------------------------------

def split_path(path):
    """`spawns[7]` -> ('spawns', 7, '[%d]'); `holdouts.33` -> ('holdouts', 33, '.%d'); otherwise (path, None, '')."""
    m = re.match(r'^(.*)\[(\d+)\]$', path)
    if m:
        return m.group(1), int(m.group(2)), '[%d]'
    m = re.match(r'^(.*)\.(\d+)$', path)
    if m:
        return m.group(1), int(m.group(2)), '.%d'
    return path, None, ''


def kind_of(path):
    """The collection a record belongs to: `spawns[7]` and `spawns[9].abilities[2]` both -> `spawns`."""
    if path == '(whole file)':
        return path
    return re.split(r'[\[.]', path, maxsplit=1)[0]


def where(parent, style, idxs):
    if style == '':
        return '`%s`' % parent
    idxs = sorted(set(idxs))
    runs = []
    for i in idxs:
        if runs and i == runs[-1][1] + 1:
            runs[-1][1] = i
        else:
            runs.append([i, i])
    parts = [str(a) if a == b else '%d–%d' % (a, b) for a, b in runs]
    if len(parts) > MAX_INDEX_PARTS:
        return '`%s` (%d records, numbers %d to %d)' % (parent + style.replace('%d', '*'), len(idxs), idxs[0], idxs[-1])
    if style == '[%d]':
        body = '`%s[%s]`' % (parent, ', '.join(parts))
    else:
        body = '`%s.%s`' % (parent, ', '.join(parts))
    return body + (' (%d)' % len(idxs) if len(idxs) > 1 else '')


def merge_rows(recs):
    """Merge records of one file that share parent path and basis: [(where, names, basis)] in file order."""
    groups = collections.OrderedDict()
    for r in recs:
        parent, idx, style = split_path(r['path'])
        key = (parent, style, r['basis'] or '')
        g = groups.setdefault(key, {'idx': [], 'names': [], 'n': 0})
        g['n'] += 1
        if idx is not None:
            g['idx'].append(idx)
        nm = clean_name(r['name'] or '')
        nm = nm if len(nm) <= 70 else nm[:67].rstrip() + '...'
        if nm and nm not in g['names']:
            g['names'].append(nm)
    rows = []
    for (parent, style, basis), g in groups.items():
        w = where(parent, style, g['idx']) if g['idx'] else '`%s`' % parent
        names = g['names']
        shown = ', '.join(names[:MAX_NAMES])
        if len(names) > MAX_NAMES:
            shown += ' and %d more' % (len(names) - MAX_NAMES)
        rows.append((w, shown, basis))
    return rows


def table(header, rows, align=None):
    align = align or ['l'] * len(header)
    sep = {'l': '---', 'r': '---:', 'c': ':---:'}
    out = ['| ' + ' | '.join(header) + ' |', '|' + '|'.join(sep[a] for a in align) + '|']
    for r in rows:
        out.append('| ' + ' | '.join(r) + ' |')
    return out


# What is different on purpose: the short table at the top of the page. Written by hand, so check a row when the module
# named beside it changes, and raise DIFFERENT_AS_OF when the whole table was checked again.
# "Not known" in the second column means that no source we have tells how the original did it.
DIFFERENT_AS_OF = 'release 1.2.12 (29 December 2026)'
DIFFERENT = [
    # BezgelorProtocol.Handler.CharacterListHandler (max_level), BezgelorProtocol.CreationStart (the token)
    ('Starts at character creation',
     'The start at level 3 and the start at level 50 opened once a character of the account had reached that level',
     'Both are open from the first character. A start at level 50 still costs a Character Boost Token'),
    # BezgelorData.AddedCreations and the DRED add-on; release 1.2.12
    ('Race and class pairs', 'No Chua Stalkers and no Draken Engineers',
     'With the DRED add-on you can create both. Without it, nothing changes'),
    # BezgelorWorld.Storefront.Mode
    ('Store', 'Sold for real money and for OmniBits',
     'Nothing is sold for real money. You pay with OmniBits, which you earn by playing'),
    # BezgelorWorld.Account.OmniBits (retail/0, designed/0); release 1.2.0; patch 1.7.8 for the original
    ('OmniBits from kills', 'One weekly limit of 100,000 for everyone since the last patch (September 2018)',
     'At most one drop a minute, usually of 3 OmniBits, and 360 a week. None at level 50'),
    # BezgelorWorld.Death.values(:gentle); patch notes of 29 September 2015 for the original
    ('Dying', 'After Wake Here, a wait of 1 hour before you could use it again, or 30 minutes with Signature',
     'A wait of 2 minutes ([the numbers](../players/dying.md#the-numbers))'),
    # Group.Core.invite/4, Matching.Rules.single_faction?/1, Guild.Types.faction_locked?/1, Social.Whisper;
    # releases 1.1.3 and 1.2.4
    ('Exiles and Dominion together',
     'From patch 1.6.2 (November 2016) in veteran dungeons, raids, circles, neighbors, and friends, but not in adventures '
     '([announcement](https://www.mmobomb.com/news/new-cross-faction-features-arriving-wildstar-november-9/))',
     'In groups everywhere, in everything the group finder offers except PvP, and in guilds and whispers. PvP teams, '
     'war parties, and communities stay with one faction'),
    # Group.ZoneHooks (@credit_range, quest_credited/3)
    ('Kills in a group', 'Not known',
     'Everyone in the group who is alive and within 100 m gets the full experience and the quest credit. In an instance '
     'the quest credit reaches the whole group, near or far'),
    # Matching.Rules.min_team_size/2 and fill_timeout_ms/0; Pvp.Rules.min_per_side/0 and fill_timeout_ms/0
    ('Group finder with few players', 'Not known',
     'After 45 seconds an expedition starts with one player, and an adventure with two. After 3 minutes a battleground '
     'starts with five on each side. Dungeons wait for a full group'),
    # Loot.Config item_level_caps, Loot.Place; release 1.2.11
    ('Gear at level 50', 'Bosses had lists of their own, up to item level 70 in adventures and 80 in dungeons',
     'Most bosses draw from one common pool, up to the same item levels. Ordinary creatures, expeditions, and most world '
     'bosses give up to 54. World bosses give no legendary gear. Raids and Prime levels have no limit'),
    # Progress.Reputation (@kill_amount, @kill_cap, @gain_cap), Progress.KillZones; release 1.2.10
    ('Reputation from kills', 'In the Nemesis Regions marked on the world map',
     'In the whole zone, 5 for each kill, until 4,000. Some areas, such as the capitals, give none'),
    # Housing.DecorVendor, designed-values.md "Housing decor sources"; release 1.2.11
    ('Housing decor and plugs', 'About 400 pieces of decor came only from paid packs or promotions',
     'Decor, plugs, and remodel options with no recorded source are sold for renown, most of them by Vendor Deckard at your home. The prices are ours'),
    # BezgelorWorld.Loot.Settings
    ('Loot amounts', 'Set by the live servers',
     'The administrator of a server can raise or lower how much money, gear, junk, and materials drop. The default is 1'),
    # Crafting.LootBags (@rolled_bags), designed-values.md "Tradeskills, gathering and crafting"; release 1.2.13
    ('Bags with unknown contents',
     'The Fruit Basket, the Prestigious Bag of Signs, and the Prestigious Bag of Fragments. What was in them is not known',
     'The contents are our own guess. Fruit Basket: 3 to 5 crafting materials and a Superb Runecrafting Bag. Signs: 24 to '
     '30 signs, Fusion among them. Fragments: 10 to 12 Pure Rune Fragments'),
    # REMOVED_ITEMS in tools/vendor_inventory_generator.py; release 1.2.13
    ('Two bags off sale', 'Vendors sold the Bag of Infinite Frustration and the Corrupted Primal Pattern',
     'No vendor sells them for now, because we do not know what was in them and they cannot be opened yet'),
    # public_event_definitions.json, public_event_open_world.json (events 699 to 704); release 1.2.13
    ('The six wards of the Lightspire', 'How long they rested between two attacks is not known',
     'A ward rests for 30 minutes after a run, won or not, and for 5 minutes when nobody did anything in it'),
    # KillExperience (@designed_weights), designed-values.md "The Bug Bomb and the Dreadwatcher"; release 1.2.13
    ('The Dreadwatcher in The Defile', 'The last boss of a large event, the Siege of the Lightspire',
     'The event does not run yet. The Dreadwatcher stands there without it, returns every hour, and gives about a tenth '
     'of the experience and guild influence of a world boss'),
    # docs/design/player-commands.md, docs/design/field-kit.md
    ('Commands', 'No commands of this kind',
     '`/c` commands, and an optional add-on, to [report a problem](../players/reporting-bugs.md) or to '
     '[ask why something happens](../players/asking-why.md)'),
]


# -- the document ----------------------------------------------------------------------------

class Doc:
    """Collects lines and headings; anchors are resolved on a second pass over the same structure."""

    def __init__(self, anchors):
        self.L = []
        self.heads = []          # (level, text, key) in document order
        self.anchors = anchors   # key -> '#slug' (empty on the first pass)

    def w(self, line=''):
        self.L.append(line)

    def lines(self, lines):
        self.L.extend(lines)

    def h(self, level, text, key):
        self.heads.append((level, text, key))
        self.w('#' * level + ' ' + text)
        self.w()

    def link(self, text, key):
        return '[%s](%s)' % (text, self.anchors.get(key, '#'))


def anchors_of(heads):
    seen = {}
    out = {}
    for _, text, key in heads:
        base = heading_slug(text)
        n = seen.get(base, 0)
        out[key] = '#' + (base if n == 0 else '%s-%d' % (base, n))
        seen[base] = n + 1
    return out


def theme_of_designed_entries(dv):
    d = collections.defaultdict(lambda: collections.defaultdict(list))
    for e in dv:
        d[theme_of_designed(e['area'])][e['area']].append(e)
    return d


def unit_label(f, names):
    """The name inside the file when it has one, else the file's own name in words."""
    name = clean_name(names.get(f) or '')
    if name:
        return name
    stem = os.path.splitext(os.path.basename(f))[0].replace('_', ' ').replace('-', ' ')
    return stem[:1].upper() + stem[1:]


def build(anchors, reg, recs, names, dv):
    D = Doc(anchors)
    w = D.w
    total = counts_of(recs)
    n_rec = sum(total)
    by_theme = collections.defaultdict(lambda: collections.defaultdict(list))
    for r in recs:
        theme, sub = split_area(r['area'])
        if theme not in THEMES:
            raise SystemExit('provenance.json area %r is not under any of the themes in tools/provenance/report.py' % r['area'])
        by_theme[theme][sub].append(r)
    dv_theme = theme_of_designed_entries(dv)
    dv_guess = sum(1 for e in dv if e['kind'] == 'guess')

    w('# Bezgelor and WildStar: where we differ')
    w()
    w('<!-- Generated by tools/provenance/report.py from the data files and docs/design/designed-values.md; do not edit by hand. -->')
    w('<!-- provenance-counts: reference=%d derived=%d guess=%d -->' % tuple(total))
    w()
    w('Bezgelor is a WildStar server built from what the game client and earlier community work left behind. '
      'The client gives us tables, models, text and rules; it does not give us what the live servers knew: '
      'where most creatures stood, how every boss fought, what each vendor sold, what dropped from what. '
      'Where that is missing we fill the gap, and this page says where and how sure we are. '
      'It is for players who want to know what to expect, for contributors who want to improve a gap, '
      'and for testers who want to check the weakest parts first.')
    w()
    D.h(2, 'What is different on purpose', 'purpose')
    w('These are choices, not gaps. The table was last checked against %s.' % DIFFERENT_AS_OF)
    w()
    D.lines(table(['What', 'In the original', 'In Bezgelor'], DIFFERENT))
    w()
    D.h(2, 'How to read the rest', 'rest')
    w('Everything below is about gaps: places where the evidence ran out. It is written by a program from the game data and '
      'is very long, so use the contents to go to the area you care about. Each piece of data is labeled **reference**, '
      '**derived**, or **guess**, and the counts come first. If you only want to know how far a part of the game is, read '
      'the [fidelity map](fidelity-map.md) instead.')
    w()
    w('Of the **%s** pieces of generated data on this page, **%s** (%s) come straight from retail sources, '
      '**%s** (%s) are worked out from retail data by a rule of ours, and **%s** (%s) are our best guess.' % (
          fmt(n_rec), fmt(total[0]), share(total[0], n_rec), fmt(total[1]), share(total[1], n_rec),
          fmt(total[2]), share(total[2], n_rec)))
    w()
    w('| How sure we are | What it means | Records | Share |')
    w('|---|---|---:|---:|')
    w('| **reference** | Taken from a retail source: a client table row, the NexusForever world database, or a cited record | %s | %s |' % (fmt(total[0]), share(total[0], n_rec)))
    w('| **derived** | Worked out from client data by a rule we wrote | %s | %s |' % (fmt(total[1]), share(total[1], n_rec)))
    w('| **guess** | Nothing retail says; extrapolated or designed, with the reasoning given | %s | %s |' % (fmt(total[2]), share(total[2], n_rec)))
    w()
    w('Besides the data, %s behaviours and numbers are chosen in code (a swing timer, a respawn delay, a price formula); '
      '%s of them are guesses or still to be tuned.' % (fmt(len(dv)), fmt(dv_guess)))
    w()

    # -- contents
    w('## Contents')
    w()
    w('* %s' % D.link('What is different on purpose', 'purpose'))
    w('* %s' % D.link('How to read the rest', 'rest'))
    w('* %s' % D.link('How to read this page', 'how'))
    w('* %s' % D.link('Where we stand, by area', 'stand'))
    for theme in THEMES:
        subs = by_theme.get(theme, {})
        dvs = dv_theme.get(theme, {})
        if not subs and not dvs:
            continue
        w('* %s: %s' % (D.link(theme, 'theme:' + theme), THEME_INTRO[theme][1]))
        for sub in sorted(subs):
            if sub != theme:
                w('  * %s' % D.link(sub, 'sub:%s:%s' % (theme, sub)))
        if dvs:
            w('  * %s' % D.link('Chosen in code', 'dv:' + theme))
    w()

    # -- how to read
    D.h(2, 'How to read this page', 'how')
    w('Every piece of generated data carries one of the three labels above and a short note on its basis. '
      'Some examples of each:')
    w()
    w('| Label | Examples |')
    w('|---|---|')
    w('| **reference** | A client table row used as it is; a creature position from the NexusForever world database (built from retail captures); a vendor list from an archived retail page; a boss ability from an official patch note |')
    w('| **derived** | A spawn placed on a quest marker the client tables hold; a boss ability list read from the spell tables that name it; a position from a WorldLocation2 row. The inputs are retail; the combination is ours |')
    w('| **guess** | A boss ability cadence nobody published; a pack placed around a quest giver; a vendor stock list; a drop rate. The reasoning is in the basis, and it is open to correction |')
    w()
    w('How the sections work:')
    w()
    w('* Each game area below has a short introduction, a table with one row per data file or instance '
      '(how many records, how sure we are, what is mostly guessed), and under it the guesses themselves, '
      'one table per instance or file. Records of one file that share a basis are merged into one row; '
      'the count and the record numbers are in the first column.')
    w('* A file labelled as a whole (a pool, an import) counts as one record.')
    w('* A basis longer than %d characters is shortened in the table; the whole text is in the data file '
      'named at the head of the table.' % BASIS_CLIP)
    w('* "Chosen in code" lists behaviour and numbers fixed in code rather than data, from '
      '[designed-values.md](../design/designed-values.md). Only the entries marked guess, basis unknown or '
      'to tune are listed here, with the counts of the rest.')
    w('* Raw client-table extracts are reference by definition and are not counted. The convention is in '
      '[provenance.md](../design/provenance.md).')
    w('* How our data compares with the facts harvested from archived retail sources is in '
      '[ground-truth-reconciliation.md](ground-truth-reconciliation.md).')
    w()
    w('If you have retail knowledge that settles a guess, please say so: a screenshot, a video timestamp or '
      'a patch note is enough to turn a guess into a reference.')
    w()
    w('This page is updated automatically from the game data; see [how](../design/provenance.md).')
    w()

    # -- by area
    D.h(2, 'Where we stand, by area', 'stand')
    w('The weakest areas are the ones with the most guesses. The last column counts the choices made in code '
      'that are guesses or to tune, out of all the choices recorded for the area.')
    w()
    rows = []
    for theme in THEMES:
        subs = by_theme.get(theme, {})
        c = counts_of([r for rs in subs.values() for r in rs])
        es = [e for ee in dv_theme.get(theme, {}).values() for e in ee]
        if not subs and not es:
            continue
        rows.append([D.link(theme, 'theme:' + theme), fmt(c[0]), fmt(c[1]), fmt(c[2]),
                     share(c[2], sum(c)) if sum(c) else '-',
                     '%s / %s' % (fmt(sum(1 for e in es if e['kind'] == 'guess')), fmt(len(es)))])
    rows.append(['**All**', fmt(total[0]), fmt(total[1]), fmt(total[2]), share(total[2], n_rec),
                 '%s / %s' % (fmt(dv_guess), fmt(len(dv)))])
    D.lines(table(['Area', 'Reference', 'Derived', 'Guess', 'Guessed', 'Chosen in code (guess / all)'], rows,
                  ['l', 'r', 'r', 'r', 'r', 'r']))
    w()

    # -- areas
    for theme in THEMES:
        subs = by_theme.get(theme, {})
        dvs = dv_theme.get(theme, {})
        if not subs and not dvs:
            continue
        D.h(2, theme, 'theme:' + theme)
        w(THEME_INTRO[theme][0] + ('' if subs else ' This area has no generated data files; what is listed here is chosen in code.'))
        w()
        for sub in sorted(subs):
            render_sub(D, theme, sub, subs[sub], names)
        if dvs:
            render_chosen(D, theme, dvs)
    return D, '\n'.join(D.L).rstrip('\n') + '\n'


def render_sub(D, theme, sub, rs, names):
    w = D.w
    c = counts_of(rs)
    files = collections.OrderedDict()
    for r in rs:
        files.setdefault(r['file'], []).append(r)

    units = []
    for f, frs in files.items():
        guesses = [r for r in frs if r['provenance'] == 'guess']
        units.append(dict(file=f, label=unit_label(f, names), recs=frs, counts=counts_of(frs), guesses=guesses,
                          detail=[r for r in guesses if r['path'] != '(whole file)'],
                          whole=[r for r in frs if r['path'] == '(whole file)']))
    units.sort(key=lambda u: (-u['counts'][2], u['label'].lower(), u['file']))
    many = len(units) > 1
    own_heading = many and any(u['detail'] for u in units)  # a heading per unit with guesses

    # a kind of data named like its area (the tutorial in "New player experience") has no heading of its own,
    # unless its units need the level below
    if sub != theme or own_heading:
        D.h(3, sub if sub != theme else '%s: the data' % theme, 'sub:%s:%s' % (theme, sub))
    w((SUB_INTRO.get(sub, '') + ' ').lstrip() + '%s in %s: reference %s, derived %s, guess %s.' % (
        n_(sum(c), 'record'), n_(len(files), 'file'), fmt(c[0]), fmt(c[1]), fmt(c[2])))
    w()

    if many:
        rows = []
        for u in units:
            if u['whole'] and not u['detail']:
                note = cell(u['whole'][0]['basis'] or 'no basis recorded', 200)
            elif u['detail']:
                kinds = collections.Counter(kind_of(r['path']) for r in u['detail'])
                note = 'mostly ' + ', '.join('%s %s' % (md_escape(k), fmt(v)) for k, v in kinds.most_common(3))
            else:
                note = 'no guesses'
            label = md_escape(u['label'])
            if u['detail'] and own_heading:
                label = D.link(label, 'unit:' + u['file'])
            rows.append([label, '`%s`' % u['file'], fmt(sum(u['counts'])), fmt(u['counts'][0]), fmt(u['counts'][1]),
                         fmt(u['counts'][2]), note])
        D.lines(table(['Name', 'Data file', 'Records', 'Reference', 'Derived', 'Guess', 'Basis, or what is guessed'], rows,
                      ['l', 'l', 'r', 'r', 'r', 'r', 'l']))
        w()
    else:
        u = units[0]
        if u['whole']:
            for r in u['whole']:
                w('`%s` (%s): %s' % (u['file'], r['provenance'], cell(r['basis'] or 'no basis recorded', 400)))
                w()

    for u in units:
        if not u['detail']:
            continue
        if own_heading:
            D.h(4, md_escape(u['label']), 'unit:' + u['file'])
            w('`%s`: reference %s, derived %s, guess %s.' % (u['file'], fmt(u['counts'][0]), fmt(u['counts'][1]), fmt(u['counts'][2])))
            w()
        else:
            w('The guesses, from `%s`:' % u['file'])
            w()
        w(GUESS_MARK)
        rows = [[w_, cell(nm) or '-', cell(b or 'no basis recorded', BASIS_CLIP)] for w_, nm, b in merge_rows(u['detail'])]
        D.lines(table(['Where', 'What', 'Basis'], rows))
        w()


def render_chosen(D, theme, dvs):
    w = D.w
    es = [e for ee in dvs.values() for e in ee]
    kinds = collections.Counter(e['kind'] for e in es)
    D.h(3, '%s: chosen in code' % theme, 'dv:' + theme)
    w('%s in the [designed-values register](../design/designed-values.md): %s guess or to tune, %s designed with a stated '
      'basis, %s from NexusForever, %s taken from the client.' % (
          n_(len(es), 'entry', 'entries'), fmt(kinds['guess']), fmt(kinds['designed']),
          n_(kinds['nf deviation'], 'deviation'), fmt(kinds['derived'])))
    w()
    rows = []
    for area in sorted(dvs):
        k = collections.Counter(e['kind'] for e in dvs[area])
        rows.append([cell(area), fmt(len(dvs[area])), fmt(k['guess']), fmt(k['designed']), fmt(k['nf deviation']), fmt(k['derived'])])
    D.lines(table(['Register area', 'Entries', 'Guess or to tune', 'Designed', 'NF deviation', 'From the client'], rows,
                  ['l', 'r', 'r', 'r', 'r', 'r']))
    w()
    gs = [(a, e) for a in sorted(dvs) for e in dvs[a] if e['kind'] == 'guess']
    if gs:
        w('The guesses and the values still to tune:')
        w()
        w(GUESS_MARK)
        D.lines(table(['Register area', 'Entry', 'Status'],
                      [[cell(a), cell(e['title']), cell(e['status'], STATUS_CLIP)] for a, e in gs]))
        w()


def render():
    reg = json.load(open(REGISTRY))
    recs, names = data_records(reg)
    dv = parse_designed()
    d1, _ = build({}, reg, recs, names, dv)
    anchors = anchors_of(d1.heads)
    d2, text = build(anchors, reg, recs, names, dv)
    assert d1.heads == d2.heads
    return text


def guess_index():
    """tools/provenance/guess_index.py: the compact copy of the same labels that `!guess` reads."""
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import guess_index as gi
    return gi


def main():
    text = render()
    if '--check' in sys.argv:
        cur = open(OUT).read() if os.path.exists(OUT) else ''
        if cur != text:
            print('docs/community/wildstar-delta.md is stale: run python -I tools/provenance/report.py')
            sys.exit(1)
        if guess_index().stale():
            print('apps/bezgelor_data/priv/data/guess_index.json is stale: run python -I tools/provenance/report.py')
            sys.exit(1)
        return
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, 'w') as f:
        f.write(text)
    print('wrote', os.path.relpath(OUT, ROOT))
    guess_index().write()


if __name__ == '__main__':
    main()
