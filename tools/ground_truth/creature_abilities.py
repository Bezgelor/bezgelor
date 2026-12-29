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

Captured spells win: where a creature has any, `abilities` is those (`source` "ours", or "both" when a
page lists the creature too) and at most MOST_FROM_PAGE more of its page (`from_page`, below); `jabbithole_only` names
the page's spells that are not cast. The whole page list is used only for a creature with no capture (`source`
"jabbithole"). Records with `source` "designed" (hand-written overrides) are kept as they are.

A placed group boss ("[BAM]" or "Group Boss" in the client's own description) with none of these gets a list by rule
(`source` "derived"): the client names most creature spells by kit ("Osun Male 2H Hammer (Base - Tank) - Bludgeon"),
and creatures with a known list share kits when they share a body. So it gets the kit spells at least half of the
recorded creatures of the same body (model), race, held weapon and role (archetype) cast. Tested on the group bosses
with a recorded list, three of four spells the rule picks are right. Held back, and listed with the reason in
`held_back`: a spell of which one hit takes more than 40 % of the health of a player of the creature's level in quest
gear, or a whole cast more than 80 %, both at the place where they take the most (`creature_damage.py`), or as much
from a player who runs straight away at the first hit, and with a wave that moves outward; a whole cast of more
than 40 % whose telegraph leaves less than 1 s to get out (0.2 s are for seeing it); a hit that gives no warning; and
the longest hold of a boss whose abilities together take a player's control away for more than 3 s (its abilities come
up every 10 s).

Cast although something of it lands within 0.25 s of its telegraph (`unwarned`; the world holds such a spell back
otherwise): a spell captured of the creature itself, and one of a page's list that was captured of another creature
(then the record's provenance is derived). Most are a series of hits of which only the first, a small one, comes that early.
Still held (`why_still_held`): a spell with more than half its damage that early, or with none; one whose crowd control
lasts until it can be cast again; one that takes too much of the health where it hits hardest: from a page more than
MOST_BY_PAGE with a whole cast, else for a creature up to rank Superior more than MOST_ORDINARY with one hit or a whole cast,
from rank Prime on more than MOST_PER_HIT or MOST_PER_CAST; and those of STILL_HELD.

Left out of both sources: Spell4 ids missing from the client's table, and creatures that are summoned pets (the
Creature2 of a SummonPet effect: a player's pet casts its owner's tier of a spell, so captures pool many players).
The world leaves out more when it loads a list (auto-attacks, passives, proxied spells, hits with no warning).

A recording shows what a creature cast at least five times, not all it can do. So a captured creature that stands in the open
world, that no instance file scripts and that is no group boss also casts abilities that only its page names (`from_page`,
provenance derived: creatures that share a name share a page): those with a telegraph the client draws, that a recorded creature
of its race and weapon casts, or of whose kit ("Yeti (Base - Tank)") such a creature, itself included, casts another. One tier of each; two at
most, those that most recorded creatures like it cast first. None of a page with an ability of a body that no recorded
creature of the race and weapon has: it mixes several creatures. The limits are those of creature_ability_kits.py: `held`
(one hit, a whole cast, a runner), `bearable`, no hit without a warning, `beside` (a creature that usually stands within 12 m,
or another of its own kind), and `too_much_at_first`, with the recorded abilities and the first use of a creature that
fights alone; and all that take control away last MOST_CONTROL_MS together at most.

Client tables (spells.json, Spell4Effects.json, ... `creature_damage.py`) are read from --data-dir (default BEZGELOR_DATA_DIR, else
$XDG_DATA_HOME/bezgelor/data, else priv/data), the client's own tables for `from_page` from --client-db.

    python3 -I tools/ground_truth/creature_abilities.py [--captured FILE] [--report FILE] [--check]
"""
import argparse
import json
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import creature_damage  # noqa: E402

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
PRIV = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
OUT = os.path.join(PRIV, 'creature_abilities.json')
DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')

NOT_ABILITY = re.compile(r'auto.?attack|\bpassive\b', re.I)  # as Zone.CreatureAbilityRotation @not_ability
EFFECT_PROXY = 26
EFFECT_SUMMON_PET = 98

GROUP_BOSS = re.compile(r'\[BAM\]|Group Boss', re.I)  # Creature2 description
KIT_SPELL = re.compile(r'^\[(?:TELEGRAPH|SPELL)\]\(ct\)(?:\(tut\))?\s')  # Spell4 description
SPAWNS = ('creature_spawns.json', 'creature_spawns_jabbithole.json', 'designed_spawns.json')
# Designed limits for a derived ability (docs/design/designed-values.md, Combat: creatures).
MOST_PER_HIT = 0.40
MOST_PER_CAST = 0.80
MOST_CONTROL_MS = 3000
# A cast that takes more than MOST_UNHURRIED has to leave a player LEAST_TIME_MS once they have seen its telegraph.
MOST_UNHURRIED = 0.40
LEAST_TIME_MS = 1000
SEEN_AFTER_MS = 200
# Designed too, for a spell cast although something of it gives no warning (`why_still_held`). MOST_ORDINARY, PRIME and
# MIN_COOLDOWN_MS as in creature_ability_kits.py.
MOST_BY_PAGE = 0.25
MOST_ORDINARY = (0.25, 0.50)
PRIME = 6
MIN_COOLDOWN_MS = 8_000
MOST_EARLY = 0.5
EARLY_MS = 250
# The least time from one cast to the next, in ms, for an ability that the general pace of the world would let come up too
# soon: {creature: {spell: ms}}. By hand, the median gap in the recordings (#429). Written as `pauses` of the record.
# Bloodtail's Spirit of Mist deflects nearly every hit for 10 s.
PAUSES = {51042: {82282: 26_653}}
# Spells the rule gives that a creature does not get, by hand: {creature: {spell: why}}.
LEFT_OUT = {61751: {49350: 'six of them attack at once in public event 532; a player with two of them who stands in it '
                           'lasts 15 s in place of 29 s'},
            62042: {65456: 'it stays on whoever it catches: 68 % of the health over 11.5 s, wherever they go'},
            # Ranked below Prime: one hit takes more than MOST_ORDINARY allows.
            61598: {52080: 'one hit takes 27 % of the health at level 7'},
            62026: {35978: 'one hit takes 26 % of the health at level 17'}}
# Spells with no warning that stay held back, by hand: a new player in starting gear who stands still loses more than 80 % of
# the health in the first 12 s of a fight with one of these creatures of level 6 or 7 (creature_ability_kits.py `first_seconds`;
# 130 % with the Needlebrook Brute 30325, which casts the Icemaw Frostclaw's two spells and has only a page).
STILL_HELD = {51083: {72728}, 16632: {53034}, 30325: {53034}}

# "[TELEGRAPH](ct) Yeti (Base - Tank) - Ice Breath": the body and the variant a creature spell is named after.
PAGE_MARK = re.compile(r'^\[TELEGRAPH\]\s*\(ct\)(?:\(tut\))?\s*(?P<body>[^()]+?)\s*\((?P<variant>[^)]*)\)\s*-', re.I)
MOST_FROM_PAGE = 2  # as SPELLS_AT_MOST in creature_ability_kits.py

SCHEMA = 'bezgelor.creature_abilities.v3'
BASIS = ('The client tables do not say which spells a creature casts (Creature2Action has no cast action). Two sources, '
         'by Creature2 id and Spell4 id: spells seen cast in combat in retail packet captures by quanticascience (pull '
         'request #429; the captures themselves are not published and we have not checked them against our own), which '
         'win wherever a creature has any; and, for the creatures with no capture and for at most two abilities of the '
         'others (`from_page`), the archived Jabbithole creature pages (collected from the retail game by Jabbithole\'s '
         'contributors, with thanks). Records with `source` derived are ours: a rule gives a placed group boss that no source lists the spells recorded creatures like it cast.')
HOW_TO_READ = ('Keys of `creatures` are Creature2 ids. `abilities`: the Spell4 ids the creature may cast besides its '
               'auto-attack (the world leaves out auto-attacks, passives, spells with no effects, spells another listed '
               'spell proxies and hits that give no warning; BezgelorData.CreatureAbilities, '
               'BezgelorWorld.Zone.CreatureAbilityRotation). `source`: jabbithole (no capture; an archived page lists '
               'them), ours (captured; no page lists the creature), both (captured; a page lists the creature too, and '
               '`from_page` names those of `abilities` that only the page lists, by a rule of ours, and `jabbithole_only` the page '
               'spells that are not cast), derived (by rule, from the recorded '
               'creatures of the same body, race, weapon and role that `basis` names), or designed (a hand-written '
               'override: an empty list turns abilities off). `unwarned`: those of `abilities` a recording shows it, or for a '
               'page\'s list another creature, cast although something of them lands as their telegraph appears; the world '
               'casts them. `opens`: the one of `abilities` '
               'recordings show it cast first in a fight. `held_back`: the spells the rule gives a boss that it does '
               'not cast, and why; the world does not read it. Rebuilt by tools/ground_truth/creature_abilities.py.')
CREDIT = ('quanticascience: the captured spells, from retail packet captures (pull request #429). Jabbithole '
          '(jabbithole.com), a community WildStar database (2014-2017), as archived by the Internet Archive: the '
          'creature ability lists its contributors collected from the retail game. With thanks to quanticascience, '
          'to Jabbithole and to everyone who contributed to it.')
CAPTURE_BASIS = ('Seen cast in combat in retail packet captures by quanticascience (#429: at least 5 casts by at least '
                 '2 units); not checked against captures of our own.')
PAUSE_BASIS = ('`pauses`, in ms: the median gap between two casts of %s in the recording; the world does not cast it again '
               'sooner.')
UNWARNED_BASIS = 'The recording shows it cast %s, although something of it lands as the telegraph appears.'
BY_PAGE_BASIS = ('Its archived page lists %s, of which something lands as the telegraph appears; the recording that shows it '
                 'cast is of another creature (%s, #429): that this one casts it too is derived.')

FROM_PAGE_BASIS = ('%s: not in the recordings of it, but on its archived Jabbithole page, and recordings show others of its '
                   'race and weapon cast it or spells of its kit (%s); that this creature casts it is derived.')
OWN_KIT_BASIS = ('%s: not in the recordings of it, but on its archived Jabbithole page, and recordings show it cast other '
                 'spells of the same kit; that this creature casts it is derived.')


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
    spells = {s['id']: s for s in creature_damage.read(resolve(ddir, 'spells.json'),
                                                       creature_damage.SPELL_COLUMNS | {'cooldown'})['spells']}
    effects = {}
    for e in creature_damage.read(resolve(ddir, 'Spell4Effects.json'),
                                  creature_damage.EFFECT_COLUMNS)['spell4effects']:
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


def recorded(rec):
    """A record's `abilities` without those only its page names."""
    return [i for i in rec['abilities'] if i not in rec.get('from_page', ())]


def ours_from_existing(doc):
    return {int(cid): recorded(rec) for cid, rec in (doc or {}).get('creatures', {}).items()
            if rec.get('source') in ('ours', 'both')}


def world(spells, effects, ddir):
    """(what a cast does (`creature_damage.Model`), the Creature2 rows)."""
    find = creature_damage.finder(ddir, PRIV)
    rows = {}
    for part in range(1, 5):
        table = creature_damage.read(find('creatures_part%d.json' % part), creature_damage.CREATURE_COLUMNS)
        rows.update({r['ID']: r for r in table['creature2']})
    return creature_damage.Model(find, spells, effects, rows), rows


def cast_unwarned(creatures, spells, effects, model, rows):
    """Names in `unwarned` what recordings show cast although something of it lands as its telegraph appears."""
    captured_of = {}
    for cid, rec in creatures.items():
        if rec['source'] in ('ours', 'both'):
            for i in rec['abilities']:
                captured_of.setdefault(i, []).append(cid)
    for cid, rec in creatures.items():
        cid, own = int(cid), rec['source'] in ('ours', 'both')
        if cid not in rows or rec['source'] == 'designed':
            continue
        ids = sorted(i for i in castable(rec['abilities'], spells, effects)
                     if i in captured_of and model.unwarned(i) and not why_still_held(model, cid, i, rows[cid], own))
        if ids and own:
            rec['unwarned'] = ids
            rec['basis'] = '%s %s' % (rec['basis'], UNWARNED_BASIS % ', '.join(map(str, ids)))
        elif ids:
            rec['unwarned'] = ids
            rec['provenance'] = 'derived'
            rec['basis'] = BY_PAGE_BASIS % (', '.join(map(str, ids)), ', '.join(captured_of[i][0] for i in ids))


def levels(row):
    low = row.get('minLevel') or row.get('maxLevel') or 1
    return range(low, max(row.get('maxLevel') or 0, low) + 1)


def why_still_held(model, cid, sid, row, own):
    """Why a creature does not cast a spell of which something lands as its telegraph appears, or None. `own`: a recording
    shows the creature itself cast it."""
    if sid in STILL_HELD.get(cid, ()):
        return 'by hand'
    hits = {}
    for at, e, since, _ in model.executions(sid, rank=model.rank(cid)):
        if e['effectType'] in creature_damage.DAMAGES and (e.get('targetFlags') or 0) & creature_damage.HITS_OTHERS:
            share = max(model.hit(cid, levels(row)[0], e, player) for player in model.players(levels(row)[0])) * model.ticks(e)
            early = since is not None and since <= EARLY_MS
            hits[early] = hits.get(early, 0) + share
    if not sum(hits.values()) or hits.get(True, 0) > MOST_EARLY * sum(hits.values()):
        return 'no damage, or most of it with no warning'
    control = max((e.get('durationTime') or 0 for _, e, _, _ in model.executions(sid)
                   if e['effectType'] == creature_damage.CC_STATE_SET
                   and (e.get('targetFlags') or 0) & creature_damage.HITS_OTHERS), default=0)
    if control >= max(MIN_COOLDOWN_MS, model.spells[sid].get('cooldown') or 0):
        return 'its crowd control lasts until it can be cast again'
    casts = [model.cast(cid, level, sid) for level in levels(row)]
    hit, whole = (max(c[k] for c in casts) for k in ('hit', 'all'))
    most = MOST_ORDINARY if row['creature2DifficultyId'] < PRIME else (MOST_PER_HIT, MOST_PER_CAST)
    if not own:
        most = (most[0], MOST_BY_PAGE)
    return 'it takes too much of the health' if hit > most[0] or whole > most[1] else None


def by_rule(creatures, spells, effects, ddir, model, rows):
    """The derived records of the placed group bosses with no list, and what they are held back from."""
    find = creature_damage.finder(ddir, PRIV)
    weapons = {r['ID']: r['type'] for r in load(find('ModelEvents.json'))['itemweapons']}

    def key(cid):
        r = rows[cid]
        return (r.get('creature2ModelInfoId') or 0, r.get('unitRaceId') or 0,
                weapons.get(r.get('itemIdDisplayItemRight'), 0), r.get('creature2ArcheTypeId') or 0)

    peers = {}
    for cid, rec in creatures.items():
        cid = int(cid)
        kit = [i for i in castable(rec['abilities'], spells, effects) if KIT_SPELL.match(spells[i]['description'])]
        if rec['source'] != 'designed' and cid in rows and kit:
            peers.setdefault(key(cid), {})[cid] = kit

    placed = set()
    for name in SPAWNS:
        with open(os.path.join(PRIV, name), encoding='utf8') as f:
            placed |= {int(m[1]) for m in re.finditer(r'"creature_id":\s*(\d+)', f.read())}

    derived, held = {}, {}
    for cid in sorted(placed & set(rows)):
        if str(cid) in creatures or not key(cid)[0] or not GROUP_BOSS.search(rows[cid].get('description') or ''):
            continue
        like = peers.get(key(cid), {})
        votes = {}
        for kit in like.values():
            for i in kit:
                votes[i] = votes.get(i, 0) + 1
        picked = sorted(i for i, n in votes.items() if 2 * n >= len(like))
        if not picked:
            continue
        keep, out = safe(model, cid, picked, rows[cid])
        if keep:
            names = ', '.join(map(str, sorted(like)[:4])) + (' and %d more' % (len(like) - 4) if len(like) > 4 else '')
            derived[str(cid)] = {
                'abilities': keep, 'source': 'derived', 'provenance': 'derived',
                'basis': 'No source lists it. By rule: cast by at least half of the recorded creatures of the same body, '
                         'race, weapon and role (%s).' % names}
        if out:
            held[str(cid)] = {str(i): out[i] for i in sorted(out)}
    return derived, held


def safe(model, cid, picked, row):
    """(the spells of `picked` the creature may cast, {spell: why not}), at the level that takes the most."""
    keep, out = {}, {}
    for i in picked:
        casts = [dict(model.cast(cid, level, i), level=level) for level in levels(row)]
        hit, whole = max(casts, key=lambda c: c['hit']), max(casts, key=lambda c: c['all'])
        if i in LEFT_OUT.get(cid, {}):
            out[i] = LEFT_OUT[cid][i]
        elif model.unwarned(i):
            out[i] = 'a hit gives no warning'
        elif hit['hit'] > MOST_PER_HIT:
            out[i] = 'one hit takes %d %% of the health at level %d' % (math.ceil(100 * hit['hit']), hit['level'])
        elif whole['all'] > MOST_PER_CAST:
            out[i] = 'a whole cast takes %d %% of the health at level %d' % (math.ceil(100 * whole['all']), whole['level'])
        elif whole['all'] > MOST_UNHURRIED and (left := time_left(model, i)) is not None and left < LEAST_TIME_MS:
            out[i] = 'a whole cast takes %d %% of the health at level %d and leaves %.1f s to get out' % (
                math.ceil(100 * whole['all']), whole['level'], max(left, 0) / 1000)
        elif why := too_much_running(model, cid, levels(row), i):
            out[i] = why
        else:
            keep[i] = casts[0]['cc']
    while sum(keep.values()) > MOST_CONTROL_MS:
        longest = max(keep, key=lambda i: (keep[i], i))
        out[longest] = 'takes control away for %.1f s, every 10 s' % (keep.pop(longest) / 1000)
    return sorted(keep), out


def too_much_running(model, cid, levels, sid):
    """Why a creature may not cast a spell because of a player who runs straight away at its first hit, or None."""
    for kind, takes, most in (('one hit', model.running_hit, MOST_PER_HIT), ('a cast', model.running, MOST_PER_CAST)):
        if max(model.whole(cid, level, sid) for level in levels) > most:  # quick, and never less than a runner takes
            share, level = max((takes(cid, level, sid), level) for level in levels)
            if share > most:
                return '%s takes %d %% of the health at level %d from a player who runs along with it' % (
                    kind, math.ceil(100 * share), level)
    return None


def time_left(model, sid):
    """The ms a player has to leave a spell's telegraph before the first hit, or None without a telegraph."""
    warning = model.warning(sid)
    return None if warning is None else warning - SEEN_AFTER_MS


def from_pages(creatures, spells, effects, ddir, db):
    """Adds to the lists of captured creatures the abilities with a telegraph that only their page names (the module's
    description has the rule), named in `from_page`; the rest stays in `jabbithole_only`. {creature: {spell: why not}}"""
    import creature_ability_kits as kits  # it imports this module

    rows = {r['ID']: r for r in kits.load_table(db, 'Creature2')}
    cooldowns = {i: s.get('cooldown') or 0 for i, s in spells.items()}
    model = kits.Spells(creature_damage.finder(ddir, PRIV), spells, effects, rows, cooldowns)
    held_items = {d['ID']: kits.weapon(d) for d in kits.load_table(db, 'ItemDisplay')}
    looks = {i: (r['unitRaceId'], held_items.get(r['itemIdDisplayItemRight'])) for i, r in rows.items()}

    def kit(spell):
        m = PAGE_MARK.match(spells[spell]['description'])
        return (m['body'], m['variant']) if m and not kits.BOSS.search(spells[spell]['description']) else None

    def drawn(spell):
        shapes = [model.telegraph_damage.get(t.get('telegraphDamageId')) for t in model.telegraphs.get(spell, [])]
        return any(s and not (s.get('telegraphDamageFlags') or 0) & creature_damage.HIDDEN for s in shapes)

    def base(spell):
        return spells[spell].get('base_spell_id')

    # What recordings show creatures of a race with a weapon cast: spells, and kits (body, variant).
    casters, cast_kits = {}, {}
    for cid, rec in creatures.items():
        if rec['source'] in ('ours', 'both') and int(cid) in rows:
            for i in rec['abilities']:
                if kit(i):
                    casters.setdefault((looks[int(cid)], i), []).append(int(cid))
                    cast_kits.setdefault((looks[int(cid)], kit(i)), []).append(int(cid))
    bodies = {}
    for look, (body, _) in cast_kits:
        bodies.setdefault(look, set()).add(body)

    asked = {int(cid) for cid, rec in creatures.items() if rec['source'] == 'both' and rec.get('jabbithole_only')}
    asked &= kits.open_world_creatures(db) - kits.scripted_creatures()
    asked = sorted(i for i in asked if i in rows and not kits.group_boss(rows[i]))
    casts = {int(cid): [i for i in castable(rec['abilities'], spells, effects)
                        if not model.unwarned(i) or i in rec.get('unwarned', ())]
             for cid, rec in creatures.items() if int(cid) in rows}
    units = kits.spawned_units(rows)
    beside = kits.neighbours(units, set(asked), {i for i, s in casts.items() if s} | set(asked), lambda faction: {0})
    left_out = {}
    for cid in asked:
        rec, look, out = creatures[str(cid)], looks[cid], {}
        ids = castable(rec['abilities'] + rec['jabbithole_only'], spells, effects)
        marks = [i for i in rec['jabbithole_only'] if i in ids and drawn(i) and model.warning(i) is not None]
        foreign = sorted({kit(i)[0] for i in marks if kit(i)} - bodies.get(look, set()))
        known = {base(i) for i in rec['abilities']}
        picked = []
        for i in sorted(marks, key=lambda i: (spells[i].get('tier_index') or 0, i)):
            like = (look, i) in casters
            if foreign:
                out[i] = 'its page mixes creatures: %s' % ', '.join(foreign)
            elif re.search(r'- Death\b', spells[i]['description']):
                out[i] = 'cast as it dies'
            elif base(i) in known:
                out[i] = 'another tier of one it has'
            elif not like and (look, kit(i)) not in cast_kits:
                out[i] = 'no recorded creature of its race and weapon casts it or its kit'
            elif model.unwarned(i):
                out[i] = 'a hit gives no warning'
            elif not model.bearable(i):
                out[i] = 'too many swings in one cast, or crowd control without an end'
            elif why := model.held(cid, i):
                out[i] = why
            elif why := model.beside(cid, i, {c: casts[c] for c in beside.get(cid, ())} | {cid: casts[cid] + picked + [i]}):
                out[i] = why
            else:
                picked.append(i)
                known.add(base(i))
        picked.sort(key=lambda i: (-len(casters.get((look, i), ())), i))
        for i in picked[MOST_FROM_PAGE:]:
            out[i] = 'it gets at most %d' % MOST_FROM_PAGE
        picked = picked[:MOST_FROM_PAGE]
        control = {i: max(model.cast(cid, level, i)['cc'] for level in model.own_levels(cid)) for i in casts[cid] + picked}
        while picked and sum(control[i] for i in casts[cid] + picked) > MOST_CONTROL_MS and any(control[i] for i in picked):
            longest = max(picked, key=lambda i: (control[i], i))
            picked.remove(longest)
            out[longest] = 'takes control away for %.1f s, every 10 s' % (control[longest] / 1000)
        while picked and (why := model.too_much_at_first(cid, casts[cid] + picked, kits.ALONE_FIRST_USE_MS)):
            heaviest = next((i for i in why if i in picked), picked[-1])
            picked.remove(heaviest)
            out[heaviest] = why.get(heaviest) or next(iter(why.values()))
        if picked:
            like, own_kit = {}, []  # the first other creature that shows it; none: its own recording does
            for i in sorted(picked):
                others = casters.get((look, i)) or [c for c in cast_kits[look, kit(i)] if c != cid]
                if others:
                    like[i] = others[0]
                else:
                    own_kit.append(i)
            rec['abilities'] = sorted(rec['abilities'] + picked)
            rec['from_page'] = sorted(picked)
            rec['provenance'] = 'derived'
            if like:
                rec['basis'] += ' ' + FROM_PAGE_BASIS % (', '.join(map(str, like)), ', '.join(map(str, sorted(set(like.values())))))
            if own_kit:
                rec['basis'] += ' ' + OWN_KIT_BASIS % ', '.join(map(str, own_kit))
            rec['jabbithole_only'] = [i for i in rec['jabbithole_only'] if i not in picked]
            if not rec['jabbithole_only']:
                del rec['jabbithole_only']
            casts[cid] = sorted(casts[cid] + picked)
        if out:
            left_out[cid] = out
    return left_out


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
            if pauses := {str(i): ms for i, ms in PAUSES.get(cid, {}).items() if i in o}:
                rec['pauses'] = pauses
                rec['basis'] += ' ' + PAUSE_BASIS % ', '.join(pauses)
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
    sections = ('held_back', 'creatures')
    head = {k: v for k, v in doc.items() if k not in sections}
    lines = ['{']
    for k, v in head.items():
        lines.append('  %s: %s,' % (json.dumps(k), json.dumps(v, ensure_ascii=False)))
    for section in sections:
        items = list(doc[section].items())
        lines.append('  %s: {' % json.dumps(section))
        for n, (cid, rec) in enumerate(items):
            comma = ',' if n < len(items) - 1 else ''
            lines.append('    %s: %s%s' % (json.dumps(cid), json.dumps(rec, ensure_ascii=False), comma))
        lines.append('  }' + (',' if section != sections[-1] else ''))
    lines.append('}')
    return '\n'.join(lines) + '\n'


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--data-dir')
    ap.add_argument('--client-db', default=os.environ.get('WILDSTAR_DB') or os.path.join(DATA_HOME, 'client-data', 'DB'),
                    help='the client\'s tables (which worlds are open, what a creature holds)')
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
    model, rows = world(spells, effects, ddir)
    cast_unwarned(creatures, spells, effects, model, rows)
    derived, held = by_rule(creatures, spells, effects, ddir, model, rows)
    left_out = from_pages(creatures, spells, effects, ddir, args.client_db)
    creatures = dict(sorted((creatures | derived).items(), key=lambda kv: int(kv[0])))
    doc = {
        'schema': SCHEMA,
        'generated_by': 'tools/ground_truth/creature_abilities.py',
        'provenance': 'reference',
        'basis': BASIS,
        'how_to_read': HOW_TO_READ,
        'credit': CREDIT,
        'held_back': held,
        'creatures': creatures,
    }
    text = render(doc)
    summary = dict(counts(creatures, spells, effects), **stats)
    if args.report:
        with open(args.report, 'w', encoding='utf8') as f:
            json.dump({'counts': summary, 'not from the page': left_out}, f, indent=1)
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
