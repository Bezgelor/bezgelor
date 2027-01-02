"""Boss and trash kits of the shiphands from the archived Jabbithole ability lists (tools/research/shiphand_jh.py).

An archived NPC page lists the creature's abilities with their Spell4 ids (reference: the page is the retail game's own record). The
client tables then give each spell's cast time, cooldown, telegraphs and effects (derived). What no source has is the order and the
timing of the casts, so the rotation is ours (guess):

    * auto-attacks (`[AUTO-ATTACK]`) are the creature's swings, not rotation spells;
    * proxies (`[PROXY]`, "(dmg)", "(dot)") run from the spell that proxies them;
    * the other spells are cast in the order the page lists them, the first at 5 s and the next 4.5 s later, each repeating every
      max(cooldown, 4.5 s x count + 6 s), so a boss casts about one special every 4.5 s;
    * a spell with a positional AoE (a ground target, "GTAE") is cast by an invisible unit placed on a random player; a circle
      telegraph on the caster ("PBAE") is cast on the boss itself; the rest face the boss's target.
"""
from shiphand_common import *  # noqa: F401,F403
from shiphand_common import ab, ph, hazard, tuning, DAMAGE_SCALE_NORMAL, encounter, row, tx, T, N, V, cname, spell_row, spell_cd, spell_cast, spell_desc, spell_name
import shiphand_jh as J

JHP = 'http://web.archive.org/web/%s/http://www.jabbithole.com/npcs/%s'
STEP = 4500
FIRST = 5000


def jh_cite(slug):
    h = J.JH.get(slug)
    if not h:
        return ''
    hp = ('%d' % h[0]) if h[0] == h[1] else '%d-%d' % (h[0], h[1])
    return '%s (health %s, %s %s, last seen in %s, snapshot %s)' % (JHP % (h[6], slug), hp, h[2], h[3], h[5].replace('Drop ', 'Drop '), h[6])


def jh_health(slug):
    h = J.JH.get(slug)
    return h[1] if h and h[1] else None


def health_pair(slug, slug_vet=None):
    """(normal, veteran) health from the archived pages. A page pools the rows of one name in its zone: when the normal page's high end is the veteran
    page's value, the page pooled the veteran row too and the normal row is the low end."""
    h = J.JH.get(slug)
    hv = J.JH.get(slug_vet) if slug_vet else None
    n = h[1] if h and h[1] else None
    if h and hv and h[0] and h[0] != h[1] and h[1] == hv[1]:
        n = h[0]
    return n, (hv[1] if hv and hv[1] else None)


def spell_class(sid):
    """(kind, info) for a Spell4 id: kind is 'auto', 'proxy', 'special' or 'missing'."""
    s = spell_row(sid)
    if not s:
        return 'missing', {}
    d = s.get('description') or ''
    b = row('Spell4Base', s['spell4BaseIdBaseSpell'])
    info = {'name': spell_name(sid), 'desc': d, 'cast': s['castTime'], 'cd': s['spellCoolDown'], 'range': s['targetMaxRange'],
            'ground': bool(b and b['creature2IdPositionalAoe']) or 'GTAE' in d, 'telegraph_ms': 0, 'shapes': []}
    for t in T['Spell4Telegraph']:
        if t['spell4Id'] == sid:
            td = row('TelegraphDamage', t['telegraphDamageId'])
            if td:
                info['telegraph_ms'] = max(info['telegraph_ms'], td['telegraphTimeEndMs'])
                info['shapes'].append(td['damageShapeEnum'])
    if '[AUTO-ATTACK]' in d.upper() or 'AUTO-ATTACK' in d.upper():
        return 'auto', info
    if d.startswith('[PROXY]') or '(dmg)' in d or '(dot)' in d or '(proxy)' in d.lower() or 'Damage Proxy' in d:
        return 'proxy', info
    return 'special', info


def rotation(slug, label_basis, phases=None, skip=(), extra_first=0, level=None, only=None, first=None, step=None, floor=6000, scale=True, add=()):
    """The ability entries of a creature's rotation from its archived page. Returns (abilities, notes).

    `add` names (name, Spell4 id) the page does not list but the creature casts: a page lists the spells whose hits it saw, so for
    a spell that hits only through a proxy it lists the proxy (e.g. Repugnant Flow 57311), and the spell the creature casts is the
    root of that proxy chain in the client tables."""
    abil = list(J.ABIL.get(slug, [])) + list(add)
    specials = []
    seen = set()
    for name, sid in abil:
        if sid in seen or sid in skip or (only and sid not in only):
            continue
        seen.add(sid)
        kind, info = spell_class(sid)
        if kind == 'special':
            specials.append((name, sid, info))
    n = len(specials)
    out = []
    first = FIRST if first is None else first
    step = STEP if step is None else step
    for i, (name, sid, info) in enumerate(specials):
        every = max(info['cd'], step * n + floor)
        every = min(every, 40000)
        if info['ground']:
            target = 'random_player'
            hz = hazard(linger=info['cast'] + max(info['telegraph_ms'], 1500) + 800, level=level, scale=scale)
        else:
            hz = None
            circle_only = info['shapes'] and all(x in (0, 6) for x in info['shapes']) and 'PBAE' in info['desc']
            target = 'self' if circle_only else 'target'
        basis = ('Spell4 %d "%s" (%s): cast %.1f s, cooldown %.0f s%s (derived); listed on the archived page of %s (reference); '
                 'the order and the timing are ours (guess)' % (
                     sid, name, info['desc'][:70], info['cast'] / 1000, info['cd'] / 1000,
                     (', ground-targeted: an invisible caster on the player' if info['ground'] else ''), slug))
        out.append(ab(name, sid, first + step * i + extra_first, every, target, 'guess',
                      basis, phases=phases, jitter=1500, hazard=hz))
    return out


def boss(eid, name, objective, creature, slug, slug_vet=None, level=None, phases=None, notes=None, role='boss', abilities=None, extra=None,
         leash=70.0, scale=None, label_extra='', phases_basis='one phase: the archived page lists abilities, not health thresholds', yells=None, auto=True,
         skip=(), only=None, tune=True, record_basis=None, hp_normal=None, add=()):
    """A boss's encounter block from its archived page(s)."""
    abil = abilities if abilities is not None else rotation(slug, '', skip=skip, only=only, level=level, scale=scale if scale is not None else True, add=add)
    cite = jh_cite(slug)
    if slug_vet and slug_vet in J.JH:
        cite += '; ' + jh_cite(slug_vet)
    hp, hpv = health_pair(slug, slug_vet)
    if hp_normal:
        hp = hp_normal
    if scale == 1.0:
        scale_basis = 'the damage scale is 1.0, the retail formula unscaled (the dungeons\' 0.08 was a bot-simulator stopgap, GitHub #169)'
    else:
        scale_basis = 'the damage scale is %s (designed, designed-values.md)' % scale
    basis = ('%s. Abilities: the archived page lists them (reference), the client tables give each spell\'s numbers (derived); the rotation is ours (guess, '
             'tools/research/shiphand_kits.py). Health is the page\'s (reference); %s%s' % (cite, scale_basis, label_extra))
    enc_extra = {}
    if yells:
        enc_extra.update(yells)
    if extra:
        enc_extra.update(extra)
    return encounter(eid, name, objective, creature, abil, phases or [ph(1, 100, 'derived', phases_basis)], 'guess', basis,
                     role=role, notes=notes, enc_extra=enc_extra, tune=tuning(hp, hpv, scale if scale is not None else DAMAGE_SCALE_NORMAL) if (tune and hp) else None,
                     leash=leash, auto_attack=auto,
                     record_basis=record_basis or 'Creature2 %s %s; archived page %s' % (creature if isinstance(creature, int) else creature[N], cname(creature if isinstance(creature, int) else creature[N]), slug))


def trash(eid, name, creature, slug, level=None, first=3000, step=3500, floor=4000, notes=None, add=(), add_basis='', phases=None):
    """A trash creature's kit from its archived page (a `trash` entry of the instance document: the same encounter runner, no phases of its own).

    Returns None when the page lists no spell of a rotation (swings only)."""
    abil = rotation(slug, '', level=level, first=first, step=step, floor=floor, add=add)
    if not abil:
        return None
    cite = jh_cite(slug)
    basis = ('%s. Abilities: the archived page lists them (reference), the client tables give each spell\'s numbers (derived); the rotation is ours (guess, tools/research/shiphand_kits.py: first cast at %d s, one special every %.1f s)'
             % (cite, first // 1000, step / 1000)) + add_basis
    cid = creature
    one = cid if isinstance(cid, int) else cid.get(N) or cid[V]
    return encounter(eid, name, None, cid, abil, phases or [ph(1, 100, 'derived', 'one phase: trash')], 'guess', basis, role='trash', notes=notes,
                     leash=40.0, auto_attack=True,
                     record_basis='Creature2 %s %s; archived page %s' % (one, cname(one), slug))
