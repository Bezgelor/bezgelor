#!/usr/bin/env python3
"""Build apps/bezgelor_data/priv/data/creature_ability_kits.json: abilities for the hostile creatures of the open world
that no capture and no archived page of the levelling zones lists (`creature_abilities.json`, creature_abilities.py).
Ids only.

Two kinds of record, by `source`:

* page (provenance `reference`): the ability list of the creature's archived Jabbithole page, matched by name and zone as
  build_facts.py does it, for the zones outside its scope. With thanks to Jabbithole's contributors. The pages were only
  gathered for a few zones (scope.py SCOPE_ZONES). For a creature the kits give nothing, the public copy of the same
  archive is asked too (`--archive`, `datacube` names its record): see `archive_lists`.
* kit (provenance `derived`): the client's own names for its creature spells say who they are for:
  "[TELEGRAPH](ct) Humanoid 2H Sword (Base - DPS) - Triple Threat", "(ct) Girrok (Rockpaw) - ...": a body or weapon and a
  variant or role. No table says which creature casts which, but the creatures whose casts are known do: a creature gets
  the spells of such a kit that others of its race, weapon and role are known to cast. The rule, for one creature:

  1. The known creatures of the same race (Creature2 unitRaceId), weapon in hand (ItemDisplay item2TypeId) and role
     (Creature2ArcheType: bruiser and tank, melee, ranged, healer), of another name than its own. When they give nothing
     and the creature is a humanoid with a weapon: those of every humanoid race with that weapon and role.
  2. Of their spells, those named "[TELEGRAPH](ct) body (variant) - ..." that at least two names cast, and at least 30%
     of the names; not a boss's; not one for a weapon when the creature has none in hand.
  3. One of those casters is of the creature's rank (Creature2Difficulty) or a lower one, and at most five levels
     above it.
  4. Not a spell that hits one who stays where it hits hardest for more than 15 of an ordinary creature's swings within a
     second or 20 in all, whoever casts it; nor one whose crowd control lasts until it can be cast again, nor one the world holds back because its
     telegraph gives 250 ms or less to step out (Zone.CreatureAbilityRotation).
  5. The two that most names cast. `like` names two of the casters of each, captured ones first.

Of both kinds a creature does not get a spell that takes too much of the health of a player of its level (measured by
creature_damage.py where the spell hits hardest): one hit more than 25 %, or a whole cast more than 50 %; 40 % and
80 % for a creature of rank Prime or above; nor a cast that takes
more than 40 % and leaves less than a second to get out of its telegraph; nor, whatever its rank, one that takes more
than 80 % from a player who runs straight away at its first hit. A creature of level 6 or lower also loses its
heaviest ability, and then the next, while the first 12 s of a fight with it take more than 80 % from a new player who
stands still in nothing but the starting gear.

Two at once: the creatures of this list take turns on a player and on those beside them (`CreatureAbilityRotation.crossed?/5`),
so their casts do not fall together. Those of `creature_abilities.json` do not wait. A creature that usually has one of them
within 12 m (our choice: as far as it notices a player, Zone.CreatureCombat) loses a cast that with one of the other's
takes the whole health of a player who stays, or runs straight away at the first hit. `held_back` names all of those, and why; nothing takes
their place, the creature swings instead.

  `--score` checks the rule on the creatures with captured casts, each time without the creatures of the same name.

A creature of a kit whose role is none of these (townsfolk, guards, vehicles, objects) gets nothing, nor does one that is
friendly to both factions, one an instance file scripts, a summoned pet, or a group boss ("[BAM]" or "Group Boss" in the
client's own description), which this rule was not made for. A list of the archive's copy is the creature's own, so a group
boss of the open world can have one; but it is only for ranks below Prime, and the limits are those of an ordinary creature.

Reads the client's tables from --client-db (default $WILDSTAR_DB, else $XDG_DATA_HOME/bezgelor/client-data/DB), the texts
and the spells from the extracted data (--data-dir, as creature_abilities.py) and the pages from the ground-truth cache. Without the cache the existing `page` records are kept,
and without --archive (the folder with Datacube's creatures.json.gz, https://datacube.nexus) those with a `datacube`.

    python3 -I tools/ground_truth/creature_ability_kits.py [--client-db DIR] [--data-dir DIR] [--archive DIR] [--score] [--check]
"""
import argparse
import collections
import functools
import gzip
import json
import math
import os
import random
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(os.path.dirname(HERE), 'tbl_extractor')]

import creature_abilities as known_lists  # noqa: E402
import creature_damage  # noqa: E402
import gt_common as g  # noqa: E402

OUT = os.path.join(g.DATA, 'creature_ability_kits.json')
SPAWN_FILES = ('creature_spawns.json', 'creature_spawns_jabbithole.json')

# Creature2ArcheType by the role icon the client draws for it.
ROLES = {1: 'tank', 2: 'tank', 12: 'tank', 20: 'tank', 21: 'tank', 3: 'melee', 10: 'melee', 11: 'melee',
         13: 'ranged', 14: 'ranged', 15: 'ranged', 4: 'healer', 5: 'healer', 6: 'healer', 7: 'healer', 8: 'healer',
         9: 'healer'}
PLAYER_FACTIONS = (166, 167)
HOSTILE = 2  # Faction2Relationship factionLevel: up to neutral, a creature can be fought
# "[TELEGRAPH](ct) Humanoid 2H Sword (Base - DPS) - Triple Threat - Prog - Tier 1": body, variant
KIT = re.compile(r'^\[TELEGRAPH\]\s*\(ct\)\s*(?P<body>[^()]+?)\s*\((?P<variant>[^)]*)\)\s*-', re.I)
BOSS = re.compile(r'\bboss\b', re.I)
# A boss made for a group, by its Creature2 description; from rank 7 (Creature2Difficulty) on these words mean one too.
GROUP_BOSS = re.compile(r'\[BAM\]|Group Boss', re.I)
GROUP_RANK, GROUP_RANK_BOSS = 7, re.compile(r'\bboss\b|\[SUPERRARE\]|\bleviathan\b', re.I)
UNARMED = 'Humanoid Unarmed'
# A part of an ability that another spell sets off: the archive lists what hit a player, not always the cast itself.
PART = re.compile(r'\[PROXY\]|\bDoT\b', re.I)

# The sources of creature_abilities.json that are evidence of a cast (not `designed`).
RECORDED = ('ours', 'both', 'jabbithole')
NAMES_AT_LEAST, SHARE_AT_LEAST, SPELLS_AT_MOST, LEVELS_ABOVE = 2, 0.3, 2, 5
SWING = 1.1  # the power of a creature's auto-attack up to rank Prime (1.6 above: prerequisites 30526 and 30527)
SWINGS_AT_MOST, IN_A_SECOND = 20, 15
PRIME = 6  # Creature2Difficulty: up to 5 (Superior) an ordinary creature, 7 and above a group's
# (one hit, one whole cast) as shares of a player's health (docs/design/designed-values.md, Combat: creatures).
ORDINARY = (0.25, 0.50)
STRONG = (0.40, 0.80)
# A cast that takes more than MOST_UNHURRIED has to leave a player LEAST_TIME_MS once they have seen its telegraph.
MOST_UNHURRIED, LEAST_TIME_MS, SEEN_AFTER_MS = 0.40, 1000, 200
MOST_PLAYER_LEVEL = 50
# Up to this level a creature's first seconds may take this share from a new player in starting gear.
BEGINNER_LEVEL, FIRST_MS, MOST_AT_FIRST = 6, 12_000, 0.80
# Zone.CreatureAbilityRotation: when an ability first comes up (alone sooner, but not up to BEGINNER_LEVEL), the most a cooldown varies, the gap between two, how long
# a Prime waits; Zone.CreatureCombat: from one swing to the next.
FIRST_USE_MS, JITTER_MS, GAP_MS, PRIME_WAIT_MS, SWING_MS = (4_000, 8_000), 3_000, 5_000, 6_000, 2_500
ALONE_FIRST_USE_MS = (2_000, 4_000)
ROLLS = 200
# As near as Zone.CreatureCombat @notice_range, at which a creature notices a player, two count as met together; `usually`:
# at this share of the places it stands at.
NOTICE_RANGE, USUALLY = 12.0, 0.25
SOME_CASTER = 0.5  # half the hit radius of a creature that has no model (1), for what a spell does whoever casts it
# CreatureAbilityRotation @min_cooldown_ms, and @long_cooldown_ms: up to BEGINNER_LEVEL, of a group's creature and in an instance.
MIN_COOLDOWN_MS, LONG_COOLDOWN_MS = 8_000, 10_000

BASIS = ('page: the ability list of the creature\'s archived Jabbithole page, or of its record in the public copy of that '
         'archive. kit: the client names its creature spells '
         'after the body or weapon and the role they are for; a creature gets the spells of such a kit that at least two '
         'other creatures of its race, weapon and role are known to cast (captured, or on an archived page). Which of '
         'them this creature cast in retail is not known.')
HOW_TO_READ = ('Keys of `creatures` are Creature2 ids, `abilities` Spell4 ids, `like` two creatures known to cast each of '
               'them (`creature_abilities.json`), `datacube` the record of the public copy (https://datacube.nexus) '
               'a page list is from. `held_back`: the spells the rule or the page gives a creature that take '
               'too much of a player\'s health, and how much; the world does not read it. A creature that file lists '
               'is not here; BezgelorData.CreatureAbilities reads both, that file first. Rebuilt by '
               'tools/ground_truth/creature_ability_kits.py.')
CREDIT = ('quanticascience: the captured casts (pull request #429). Jabbithole (jabbithole.com), a community WildStar '
          'database (2014-2017), as archived by the Internet Archive. With thanks to them and to everyone who contributed.')


def load_table(db, name):
    from tbl_extractor import TblExtractor
    return TblExtractor(os.path.join(db, name + '.tbl')).extract()


def client(ddir):
    """The spells by id, their effects, and the creatures a SummonPet effect calls, with the columns this tool reads."""
    def rows(name, columns):
        return creature_damage.read(known_lists.resolve(ddir, name), columns)

    spells = {s['id']: s for s in rows('spells.json', creature_damage.SPELL_COLUMNS)['spells']}
    effects = grouped(rows('Spell4Effects.json', creature_damage.EFFECT_COLUMNS)['spell4effects'], 'spellId')
    pets = {e.get('dataBits00') for es in effects.values() for e in es
            if e.get('effectType') == known_lists.EFFECT_SUMMON_PET}
    return spells, effects, pets - {None, 0}


def render(doc):
    """One record per line: small diffs, readable file."""
    sections = ('held_back', 'creatures')
    parts = ['  %s: %s' % (json.dumps(k), json.dumps(v, ensure_ascii=False)) for k, v in doc.items() if k not in sections]
    for section in sections:
        records = ['    %s: %s' % (json.dumps(cid), json.dumps(rec, ensure_ascii=False)) for cid, rec in doc[section].items()]
        parts.append('  %s: {\n%s\n  }' % (json.dumps(section), ',\n'.join(records)))
    return '{\n%s\n}\n' % ',\n'.join(parts)


def grouped(rows, key):
    out = collections.defaultdict(list)
    for r in rows:
        out[r[key]].append(r)
    return out


class Spells(creature_damage.Model):
    """What a cast takes from a player who stays where it takes the most, and which spells a creature may have."""

    def __init__(self, find, spells, effects, creatures, cooldowns):
        super().__init__(find, spells, effects, creatures)
        self.cooldowns = cooldowns

    def kit(self, spell):
        """(body, variant) of a creature-template spell, or None."""
        m = KIT.match(self.spells[spell]['description'])
        return (m['body'], m['variant']) if m and not BOSS.search(self.spells[spell]['description']) else None

    def mixed(self, ids):
        """Are these abilities of more than one kind of body? Then a list of the archive holds several creatures."""
        bodies = {re.sub(r'\s+Boss$', '', m['body'], flags=re.I) for s in ids if (m := KIT.match(self.spells[s]['description']))}
        return len({'Humanoid' if b.startswith('Humanoid') else b for b in bodies}) > 1

    def castable(self, ids):
        """The ids the world casts of its own accord (CreatureAbilityRotation.listed/2)."""
        return frozenset(known_lists.castable(ids, self.spells, self.effects))

    def swings(self, spell):
        """(within a second, in all): the most a cast hits one place for, in swings of a creature up to rank Prime. Every
        stat a row counts weighs the same: a creature's primary stats are each a quarter of its ratings, as its two powers
        are; its Grit is less."""
        most = total = 0
        for place in self.places(spell, SOME_CASTER, PRIME):
            here = []
            for at, e in place:
                power = sum(v for k, v in self.parameters(e) if k in creature_damage.STAT_PARAMETERS) / SWING
                if not self.parameters(e):
                    power = creature_damage.PARAMETERLESS_FACTOR
                here += [(at + k * (e.get('tickTime') or 0), power) for k in range(self.ticks(e))]
            total = max(total, sum(p for _, p in here))
            most = max([most] + [sum(p for t, p in here if at <= t < at + 1000) for at, _ in here])
        return most, total

    def bearable(self, spell):
        most, total = self.swings(spell)
        return most <= IN_A_SECOND and total <= SWINGS_AT_MOST and not self.endless_control(spell)

    def players(self, level):
        return super().players(min(level, MOST_PLAYER_LEVEL))

    def own_levels(self, cid):
        low = self.creatures[cid]['minLevel'] or 1
        return range(low, max(self.creatures[cid]['maxLevel'] or 0, low) + 1)

    def takes(self, cid, spell):
        """((one hit, level), (whole cast, level)): the most it takes, as shares of the health, at the creature's levels."""
        hits, casts = [], []
        for level in self.own_levels(cid):
            for player in self.players(level):
                cast = self.taken(cid, level, spell, player)
                hits.append((cast['hit'], -level))
                casts.append((cast['all'], -level))
        return tuple((share, -level) for share, level in (max(hits), max(casts)))

    def held(self, cid, spell):
        """Why a creature does not get the spell, or None."""
        strong = self.creatures[cid]['creature2DifficultyId'] >= PRIME
        most_hit, most_cast = STRONG if strong else ORDINARY
        (hit, hit_level), (whole, whole_level) = self.takes(cid, spell)
        if hit > most_hit:
            return 'one hit takes %d %% of the health at level %d' % (math.ceil(100 * hit), hit_level)
        why = 'a whole cast takes %d %% of the health at level %d' % (math.ceil(100 * whole), whole_level)
        if whole > most_cast:
            return why
        warning = self.warning(spell)
        left = None if warning is None else warning - SEEN_AFTER_MS
        if whole > MOST_UNHURRIED and left is not None and left < LEAST_TIME_MS:
            return '%s and leaves %.1f s to get out' % (why, max(left, 0) / 1000)
        if run := self.runner(cid, spell, STRONG[1]):
            return 'a cast takes %d %% of the health at level %d from a player who runs along with it' % (math.ceil(100 * run[0]), run[1])
        return None

    def runner(self, cid, spell, most):
        """(share, level) of a cast that takes more than `most` from a player who runs straight away at its first hit, or None."""
        if max(self.whole(cid, level, spell) for level in self.own_levels(cid)) <= most:
            return None
        share, level = max((self.running(cid, level, spell), -level) for level in self.own_levels(cid))
        return (share, -level) if share > most else None

    def at_worst(self, cid, level, spell):
        """The most a cast takes from a player who stays or runs straight away at its first hit."""
        return max([self.running(cid, level, spell)] + [self.taken(cid, level, spell, p)['all'] for p in self.players(level)])

    def beside(self, cid, spell, others):
        """Why a creature loses a spell that one of its neighbours' may fall together with, or None. `others`: creature -> its
        spells. Both are measured at the level they share, or at the nearest two."""
        most = None
        for other, theirs in others.items():
            pairs = [(abs(a - b), a, b) for a in self.own_levels(cid) for b in self.own_levels(other)]
            for _, level, its in [p for p in pairs if p[0] == min(pairs)[0]]:
                for s in theirs:
                    if self.whole(cid, level, spell) + self.whole(other, its, s) < 1:
                        continue
                    alone = self.at_worst(other, its, s)
                    if alone >= 1:
                        continue  # nothing this creature does changes that
                    share = self.at_worst(cid, level, spell) + alone
                    most = max(most or (share, -level, -other), (share, -level, -other))
        if most is None or most[0] < 1:
            return None
        return ('a cast and one of creature %d beside it take %d %% of the health at level %d from a player who gets out of neither'
                % (-most[2], math.floor(100 * most[0]), -most[1]))

    def stand(self, spell):
        """The ms its caster stands for a cast (Spell.CastMethod.stand_ms/1)."""
        s = self.spells[spell]
        method = (self.bases.get(s['base_spell_id']) or {}).get('castMethod') or 0
        cast = s.get('cast_time') or 0
        if method in (creature_damage.CHANNELED, creature_damage.CHANNELED_FIELD) and s.get('channel_pulse_time'):
            cast = s.get('channel_max_time') or 0
        return max([cast] + [e.get('durationTime') or 0 for e in self.effects[spell]
                             if e['effectType'] == creature_damage.NPC_DELAY])

    def cast_hits(self, cid, level, spell, player):
        """[(ms, share of the player's health)] of a cast, every tick of its own."""
        return [(at + k * (e.get('tickTime') or 0), share)
                for at, e, share in self.taken(cid, level, spell, player)['rows'] for k in range(self.ticks(e))]

    def first_seconds(self, cid, level, abilities, player, first_use=FIRST_USE_MS):
        """(on average, at worst): the share of the player's health the first FIRST_MS with this creature alone take when
        the player stands in everything. The world's rotation (Zone.CreatureAbilityRotation), ROLLS times with the same
        dice every run."""
        swing = (self.auto_attacks.get(self.creatures[cid]['creature2ModelInfoId']) or {}).get('spell4Id')
        swing = self.cast_hits(cid, level, swing, player) if swing in self.spells else []
        hits = {s: self.cast_hits(cid, level, s, player) for s in abilities}
        wait = PRIME_WAIT_MS if self.creatures[cid]['creature2DifficultyId'] % PRIME == 0 else 0
        dice, takes = random.Random(FIRST_MS), []
        for _ in range(ROLLS):
            now, last, whole = dice.randrange(1000), None, 0.0
            ready = {s: wait + dice.randint(*first_use) for s in abilities}
            while now < FIRST_MS:
                up = [s for s in abilities if ready[s] <= now] if last is None or now - last >= GAP_MS else []
                spell = min(up, key=ready.get, default=None)
                whole += sum(share for at, share in (hits[spell] if spell else swing) if now + at < FIRST_MS)
                if spell:
                    last = now
                    ready[spell] = now + max(LONG_COOLDOWN_MS, self.cooldowns.get(spell) or 0) + dice.randint(0, JITTER_MS)
                now += max(SWING_MS, self.stand(spell) if spell else 0)
            takes.append(whole)
        return sum(takes) / ROLLS, max(takes)

    def too_much_at_first(self, cid, abilities, first_use=FIRST_USE_MS):
        """{spell: why} of the abilities a creature loses for the sake of a new player (BEGINNER_LEVEL)."""
        out, abilities = {}, list(abilities)
        low = self.creatures[cid]['minLevel'] or 1
        levels = range(low, min(max(self.creatures[cid]['maxLevel'] or 0, low), BEGINNER_LEVEL) + 1)
        while abilities and levels:
            whole, _, level, player = max((self.first_seconds(cid, level, abilities, player, first_use)[0], -level, level, i)
                                          for level in levels for i, player in enumerate(self.new_players(level)))
            if whole <= MOST_AT_FIRST:
                break
            player = self.new_players(level)[player]
            heaviest = max(abilities, key=lambda s: (sum(share for _, share in self.cast_hits(cid, level, s, player)), s))
            abilities.remove(heaviest)
            out[heaviest] = ('the first %d s take %d %% of the health at level %d in starting gear'
                             % (FIRST_MS // 1000, math.ceil(100 * whole), level))
        return out

    def endless_control(self, spell):
        """Does its crowd control last until it can be cast again?"""
        longest = max((e.get('durationTime') or 0 for _, e, _, _ in self.executions(spell)
                       if e['effectType'] == creature_damage.CC_STATE_SET
                       and (e.get('targetFlags') or 0) & creature_damage.HITS_OTHERS), default=0)
        return longest >= max(MIN_COOLDOWN_MS, self.cooldowns.get(spell) or 0)


def weapon(display):
    """The kind of weapon in a creature's hand: the client's item type, whose type 51 holds swords, hammers and
    one-handed blades alike (told apart by the model's name). None without one."""
    if not display:
        return None
    kind, name = display['item2TypeId'], display['description']
    if kind in (51, 52):
        return 'hammer' if re.search('hammer|mace', name, re.I) else 'blade' if re.search('1h', name, re.I) else 'sword'
    return {348: 'claws', 48: 'claws'}.get(kind, kind)


class Kits:
    """The rule of the module's description. `creatures`: id -> dict(name, race, weapon, role, rank, level); `known`:
    id -> the spells known of a creature; `captured`: the ids of `known` whose casts were captured; `held`: id -> the
    spells a creature does not get."""

    def __init__(self, creatures, known, captured, spells, held=None):
        self.creatures, self.known, self.captured, self.spells = creatures, known, captured, spells
        self.held = held or {}
        self.usable = {s for s in {x for v in known.values() for x in v}
                       if spells.kit(s) and spells.bearable(s) and not spells.unwarned(s)}
        self.humanoids = {creatures[c]['race'] for c, v in known.items()
                          if any(s in self.usable and self.body(s).startswith('Humanoid') for s in v)}
        self.by_race, self.by_weapon = collections.defaultdict(list), collections.defaultdict(list)
        for cid in sorted(known):
            c = creatures[cid]
            self.by_race[(c['race'], c['weapon'], c['role'])].append(cid)
            if c['race'] in self.humanoids and c['weapon']:
                self.by_weapon[(c['weapon'], c['role'])].append(cid)

    def body(self, spell):
        return self.spells.kit(spell)[0]

    def abilities(self, cid):
        """{spell: two of the creatures known to cast it, of different names, captured ones first}"""
        c = self.creatures[cid]
        if not c['role']:
            return {}
        held = self.held.get(cid, ())
        picks = self.pick(c, self.by_race.get((c['race'], c['weapon'], c['role']), []), False, held)
        if not picks and c['race'] in self.humanoids and c['weapon']:
            picks = self.pick(c, self.by_weapon.get((c['weapon'], c['role']), []), True, held)
        return dict(sorted(picks))

    def pick(self, c, ids, humanoid, held=()):
        ids = [i for i in ids if self.creatures[i]['name'] != c['name']]
        names = {self.creatures[i]['name'] for i in ids}
        casters = collections.defaultdict(list)
        for i in ids:
            for s in self.known[i] & self.usable:
                casters[s].append(i)
        out = []
        for s, by in casters.items():
            body = self.body(s)
            cast = {self.creatures[i]['name'] for i in by}
            if (s in held or len(cast) < max(NAMES_AT_LEAST, SHARE_AT_LEAST * len(names))
                    or (humanoid and not body.startswith('Humanoid'))
                    or (not c['weapon'] and body.startswith('Humanoid') and body != UNARMED)
                    or not any(self.creatures[i]['rank'] <= c['rank'] and
                               self.creatures[i]['level'] <= c['level'] + LEVELS_ABOVE for i in by)):
                continue
            out.append((-len(cast), -len(set(by) & self.captured), s))
        return [(s, self.examples(casters[s])) for _, _, s in sorted(out)[:SPELLS_AT_MOST]]

    def examples(self, ids):
        first = {}
        for i in sorted(ids, key=lambda i: (i not in self.captured, i)):
            first.setdefault(self.creatures[i]['name'], i)
        return list(first.values())[:NAMES_AT_LEAST]


def score(kits):
    """How the rule does on the creatures with captured casts."""
    checked = right = picked = some = 0
    for cid in kits.captured:
        ids = kits.abilities(cid)
        if ids:
            hit = len(set(ids) & kits.known[cid])
            checked, right, picked, some = checked + 1, right + hit, picked + len(ids), some + (hit > 0)
    return {'creatures checked': checked, 'spells picked': picked, 'of them captured': right,
            'creatures with a captured one': some}


def fightable(db, players=None):
    """Can players of a faction fight a creature of `faction`: the closest relationship up its and theirs parents."""
    parents = {f['ID']: f['faction2IdParent'] for f in load_table(db, 'Faction2')}
    levels = {}
    for r in load_table(db, 'Faction2Relationship'):
        levels[(r['factionId0'], r['factionId1'])] = levels[(r['factionId1'], r['factionId0'])] = r['factionLevel']

    def line(f):
        out = []
        while f and f not in out:
            out.append(f)
            f = parents.get(f, 0)
        return out

    def level(a, b):
        found = [(i + j, levels[(x, y)]) for i, x in enumerate(line(a)) for j, y in enumerate(line(b)) if (x, y) in levels]
        return min(found, key=lambda t: t[0])[1] if found else None

    return lambda faction: any(level(faction, p) is not None and level(faction, p) <= HOSTILE for p in players or PLAYER_FACTIONS)


def open_world_creatures(db):
    """Creature2 ids that stand as units (entity type 0) in a world that is no instance (World type 0)."""
    worlds = {w['ID'] for w in load_table(db, 'World') if w['type'] == 0}
    return {s['creature_id'] for name in SPAWN_FILES for z in g.jload(name)['zone_spawns'] if z['world_id'] in worlds
            for s in z['creature_spawns'] if s.get('entity_type', 0) == 0}


def spawned_units(rows):
    """(world, creature, place, faction) of every unit of the spawn data that has a rank."""
    return [(z['world_id'], s['creature_id'], tuple(s['position']), s.get('faction1') or rows[s['creature_id']]['factionId'])
            for name in SPAWN_FILES for z in g.jload(name)['zone_spawns'] for s in z['creature_spawns']
            if s.get('entity_type', 0) == 0 and (rows.get(s['creature_id']) or {}).get('creature2DifficultyId')]


def neighbours(units, ours, theirs, foes):
    """creature of `ours` -> those of `theirs` that usually stand within NOTICE_RANGE of it, foes of the same players.
    `foes(faction)`: the player factions that can fight it."""
    cells, places, met = collections.defaultdict(list), collections.Counter(), collections.Counter()
    for world, cid, at, faction in units:
        if cid in theirs:
            cells[world, int(at[0] // NOTICE_RANGE), int(at[2] // NOTICE_RANGE)].append((cid, at, faction))
    for world, cid, at, faction in units:
        if cid not in ours:
            continue
        places[cid] += 1
        x, z = int(at[0] // NOTICE_RANGE), int(at[2] // NOTICE_RANGE)
        met.update({(cid, other) for i in (-1, 0, 1) for k in (-1, 0, 1) for other, there, theirs_ in cells.get((world, x + i, z + k), ())
                    if math.dist(at, there) <= NOTICE_RANGE and foes(faction) & foes(theirs_)})
    out = collections.defaultdict(list)
    for (cid, other), n in sorted(met.items()):
        if n >= USUALLY * places[cid]:
            out[cid].append(other)
    return out


def scripted_creatures():
    import scope
    return set(scope.instance_creatures())


def page_lists():
    """creature id -> the ids its archived page lists, for every zone; None without the page cache."""
    if not os.path.isdir(os.path.join(g.CACHE, 'jabbithole', 'npcs')):
        return None
    import build_facts
    import scope
    scope.ALL_ZONES = True
    ours = scope.Ours()
    matched, _ = build_facts.match_creatures(build_facts.load_pages('npcs'), ours, scope.scope_creatures(ours))
    return {cid: sorted({a['spell_id'] for a in page['abilities'] if a['spell_id']})
            for cid, (page, how) in matched.items() if how.startswith('name+zone')}


def spell4_ids(pages, records):
    """The archive's own spell ids -> Spell4 ids. A page names Spell4 ids, its record in the public copy the archive's own: where
    both have one ability of a name, they are the same. An id two pages disagree about is left out."""
    def key(name, zone):
        return g.norm_name(name), g.norm_name(zone)

    def once(pairs):
        by_name = grouped([{'name': g.norm_name(n), 'id': i} for n, i in set(pairs)], 'name')
        return {n: ids[0]['id'] for n, ids in by_name.items() if len(ids) == 1}

    by_key = collections.defaultdict(list)
    for r in records:
        by_key[key(r['n'], r['zone'].get('n'))].append(r)
    found = collections.defaultdict(set)
    for p in pages:
        same = by_key.get(key(p.get('name'), p.get('zone')), ())
        if len(same) == 1:
            page = once((a['name'], a['spell_id']) for a in p['abilities'])
            for name, own in once((s['n'], s['id']) for s in same[0].get('spells') or ()).items():
                if name in page:
                    found[own].add(page[name])
    return {own: min(ids) for own, ids in found.items() if len(ids) == 1}


def alike(matched, creatures):
    """creature -> record, without the records that creatures of several races or weapons share: those do not say whose an
    ability is."""
    kinds = collections.defaultdict(set)
    for cid, record in matched.items():
        kinds[record].add((creatures[cid]['race'], creatures[cid]['weapon']))
    return {cid: record for cid, record in matched.items() if len(kinds[record]) == 1}


def archive_lists(folder, creatures):
    """creature id -> (record id, Spell4 ids) of the public copy of the archive, matched by name, zone and level; None without
    it or without the pages that say which Spell4 an ability is."""
    if not folder or not os.path.isdir(os.path.join(g.CACHE, 'jabbithole', 'npcs')):
        return None
    import build_facts
    import scope
    with gzip.open(os.path.join(folder, 'creatures.json.gz')) as f:
        records = [r for r in json.load(f).values() if r.get('spells')]
    ids = spell4_ids(build_facts.load_pages('npcs').values(), records)
    pages = {}
    for r in records:
        slug = '%s-%s%s' % (g.slugify(r['n']), r['id'], '-veteran' if r.get('is_veteran') == '1' else '')
        level = [int(r['level_min']), int(r['level_max'])] if r.get('level_min') and r.get('level_max') else None
        pages[slug] = {'slug': slug, 'zone': r['zone'].get('n'), 'level': level, 'health': None, 'record': r['id'],
                       'spells': sorted({ids[s['id']] for s in r['spells'] if s['id'] in ids})}
    scope.ALL_ZONES = True
    ours = scope.Ours()
    found, _ = build_facts.match_creatures(pages, ours, scope.scope_creatures(ours))
    matched = {cid: p for cid, (p, how) in found.items() if how == 'name+zone' and cid in creatures}
    record_of = alike({cid: p['record'] for cid, p in matched.items()}, creatures)
    return {cid: (int(record_of[cid]), p['spells']) for cid, p in matched.items() if cid in record_of
            and p['level'] and p['level'][0] <= creatures[cid]['top'] and creatures[cid]['level'] <= p['level'][1]}


def tables(db, data_dir):
    """(the `Kits` of the client tables and creature_abilities.json, that file's records, the summoned pets)"""
    rows = {c['ID']: c for c in load_table(db, 'Creature2')}
    ddir = known_lists.data_dir(data_dir)
    client_spells, effects, pets = client(ddir)
    spells = Spells(creature_damage.finder(ddir, known_lists.PRIV), client_spells, effects, rows,
                    {s['ID']: s['spellCoolDown'] for s in load_table(db, 'Spell4')})
    displays = {d['ID']: d for d in load_table(db, 'ItemDisplay')}
    texts = g.jload('texts.json')['texts']
    creatures = {i: {'name': (g.clean_text(texts.get(str(c['localizedTextIdName']))) or '').strip().lower(),
                     'race': c['unitRaceId'], 'weapon': weapon(displays.get(c['itemIdDisplayItemRight'])),
                     'role': ROLES.get(c['creature2ArcheTypeId']), 'rank': c['creature2DifficultyId'],
                     'level': c['minLevel'], 'top': max(c['minLevel'], c['maxLevel'])} for i, c in rows.items()}

    first = g.jload('creature_abilities.json')
    listed = {int(i): r for i, r in first['creatures'].items()}
    held = {int(i): {int(s) for s in spells_} for i, spells_ in first.get('held_back', {}).items()}
    known = {i: spells.castable(known_lists.recorded(r)) for i, r in listed.items() if r['source'] in RECORDED and i in rows}
    known = {i: s for i, s in known.items() if s}
    kits = Kits(creatures, known, {i for i in known if listed[i]['source'] in ('ours', 'both')}, spells, held)
    return kits, listed, pets


def group_boss(row):
    words = row['description'] or ''
    return bool(GROUP_BOSS.search(words) or
                row['creature2DifficultyId'] >= GROUP_RANK and GROUP_RANK_BOSS.search(words))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--client-db', default=os.environ.get('WILDSTAR_DB') or os.path.join(g.DATA_HOME, 'client-data', 'DB'))
    ap.add_argument('--data-dir')
    ap.add_argument('--archive', metavar='DIR', help="the folder with Datacube's creatures.json.gz")
    ap.add_argument('--out', default=OUT)
    ap.add_argument('--score', action='store_true', help='check the rule on the captured creatures; write nothing')
    ap.add_argument('--check', action='store_true', help='fail if --out is not what this run would write')
    args = ap.parse_args()
    db = args.client_db
    if not os.path.isdir(db):
        sys.exit('no client tables at %s (--client-db)' % db)

    kits, listed, pets = tables(db, args.data_dir)
    spells, rows, held = kits.spells, kits.spells.creatures, kits.held
    if args.score:
        print(json.dumps(score(kits), indent=1))
        return

    fights = fightable(db)
    hostile = sorted(i for i in open_world_creatures(db) - scripted_creatures() - pets - set(listed)
                     if i in rows and rows[i]['creature2DifficultyId'] and fights(rows[i]['factionId']))
    wanted = [i for i in hostile if not group_boss(rows[i]) or rows[i]['creature2DifficultyId'] < PRIME]
    existing = json.load(open(args.out, encoding='utf8')) if os.path.exists(args.out) else {'creatures': {}}
    pages = page_lists()
    if pages is None:
        pages = {int(i): r['abilities'] + list(map(int, existing.get('held_back', {}).get(i, ())))
                 for i, r in existing['creatures'].items() if r['source'] == 'page' and 'datacube' not in r}
    archive = archive_lists(args.archive, kits.creatures)
    if archive is None:
        archive = {int(i): (r['datacube'], r['abilities'] + list(map(int, existing.get('held_back', {}).get(i, ()))))
                   for i, r in existing['creatures'].items() if 'datacube' in r}
    casts = {i: [s for s in sorted(spells.castable(r['abilities'])) if not spells.unwarned(s) or s in r.get('unwarned', ())]
             for i, r in listed.items() if i in rows}
    by_faction = {p: fightable(db, (p,)) for p in PLAYER_FACTIONS}
    foes = functools.lru_cache(None)(lambda faction: frozenset(p for p, can in by_faction.items() if can(faction)))
    beside = neighbours(spawned_units(rows), set(wanted), {i for i, s in casts.items() if s}, foes)
    records, held_back = {}, {}

    def limited(i, ids):
        """(the ids creature i keeps, {id: why} of the others)"""
        out = {s: why for s in ids if (why := spells.held(i, s))}
        near = {other: casts[other] for other in beside.get(i, ())}
        out.update({s: why for s in ids if s not in out and (why := spells.beside(i, s, near))})
        out.update(spells.too_much_at_first(i, [s for s in ids if s not in out]))
        return [s for s in ids if s not in out], out

    for i in wanted:
        boss = group_boss(rows[i])
        page = [] if boss else sorted(s for s in spells.castable(pages.get(i, []))
                                      if spells.bearable(s) and s not in held.get(i, ()))
        kit = {} if page or boss else kits.abilities(i)
        ids, out = limited(i, page or list(kit))
        if ids and page:
            records[str(i)] = {'abilities': ids, 'source': 'page', 'provenance': 'reference'}
        elif ids:
            records[str(i)] = {'abilities': ids, 'source': 'kit', 'provenance': 'derived',
                               'like': sorted({c for s in ids for c in kit[s]})}
        elif i in archive and rows[i]['creature2DifficultyId'] < PRIME:
            record, listed_there = archive[i]
            cast = spells.castable(listed_there)
            seen = [] if spells.mixed(cast) else sorted(
                s for s in cast if spells.bearable(s) and not spells.unwarned(s) and s not in held.get(i, ()) and s not in out
                and not PART.search(spells.spells[s]['description']))
            ids, more = limited(i, seen)
            if ids:
                out.update(more)
                records[str(i)] = {'abilities': ids, 'source': 'page', 'provenance': 'reference', 'datacube': record}
        if out:
            held_back[str(i)] = {str(s): why for s, why in sorted(out.items())}

    doc = {'schema': 'bezgelor.creature_ability_kits.v1', 'generated_by': 'tools/ground_truth/creature_ability_kits.py',
           'provenance': 'derived', 'basis': BASIS, 'how_to_read': HOW_TO_READ, 'credit': CREDIT, 'held_back': held_back,
           'creatures': records}
    text = render(doc)
    if args.check:
        if not os.path.exists(args.out) or open(args.out, encoding='utf8').read() != text:
            sys.exit('%s is stale: run tools/ground_truth/creature_ability_kits.py' % os.path.relpath(args.out, g.ROOT))
        print('creature_ability_kits.json is current')
        return
    with open(args.out, 'w', encoding='utf8') as f:
        f.write(text)
    print(len(hostile), 'hostile creatures without a list;', dict(collections.Counter(r['source'] for r in records.values())),
          sum(map(len, held_back.values())), 'spells held back from', len(held_back))


if __name__ == '__main__':
    main()
