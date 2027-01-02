"""What a creature's spell takes from a player who stays where it takes the most, worked out from the client tables the way the
server does (tools/ground_truth/creature_ability_kits.py holds back an ability that takes too much).

Ports, each named where it is used: BezgelorWorld.CreatureProperties, Spell.DamageCalculator (`base_value/3`,
`mitigation/2`), Spell.CastMethod (`schedule/2`), Spell.TelegraphRows (`hit_areas/2`), BezgelorCore.Telegraph (`inside?/3`),
Spell.Unit (`hit_radius/1`), ItemProperties and EncounterSim.Kit (the player's quest gear).
apps/bezgelor_world/test/combat/creature_ability_kits_test.exs works the same numbers out with the server's own modules.

Not counted: variance (95 to 102 %), deflects, crits, glances and the player's shield; and what no creature that
creature_ability_kits.py asks about has: armor pierce, strikethrough and Vigor (their properties are 0), and parameters
that are shares of a shield or of missing health.
"""
import json
import math
import operator
import os
import struct
import sys

# SpellEffectType
FORCED_MOVE, TRANSFERENCE, CC_STATE_SET, DAMAGE, DISTANCE_DAMAGE, PROXY, DISTRIBUTED, NPC_DELAY = 0x03, 0x05, 0x04, 0x08, 0x0C, 0x1A, 0x21, 0x23
DAMAGES = (TRANSFERENCE, DAMAGE, DISTANCE_DAMAGE, DISTRIBUTED)
PRIMARY, IN_TELEGRAPH = 0x2, 0x4  # targetFlags: the primary target, the units in a telegraph
HITS_OTHERS = PRIMARY | IN_TELEGRAPH
HIDDEN = 0x40               # telegraphDamageFlags: never drawn, a hit area (Spell.TelegraphRows)
AT_TARGET = 0x2             # targetTypeFlags: placed where the target stands
CONES = (4, 8)              # damageShapeEnum
ALL_PHASES = 0xFFFFFFFF
UNTIL_REMOVED = 0x2         # Spell4Effects flags
ENDLESS = 0xFFFFFFFF        # Spell4 spellDuration
CHANNELED, CHANNELED_FIELD, MULTIPHASE = 1, 3, 8
# Prerequisite types and comparisons (Spell.Prerequisite)
UNIT_RANK, UNDER_SPELL, NOT_EQUAL = 179, 15, 2
COMPARE = {1: operator.eq, 2: operator.ne, 3: operator.gt, 4: operator.ge, 5: operator.lt, 6: operator.le}
MIN_WARNING_MS = 250        # CreatureAbilityRotation @min_warning_ms
# Spell.Caster: rows this close to a spell's first land with it (@same_moment_ms), and so do all rows of the spells its
# @lands_with_the_first names, each with its reason there.
SAME_MOMENT_MS = 50
LANDS_WITH_THE_FIRST = (75924, 46801, 46802, 86857, 52952, 39998)
PARAMETERLESS_FACTOR = 1.5  # DamageCalculator @parameterless_factor
HEALTH_PER_STAMINA = 14     # CreatureProperties

HEALTH, ASSAULT, SUPPORT, STAMINA, ARMOR = 7, 35, 36, 40, 42
STATS = {1: 0, 2: 1, 3: 2, 4: 3, 5: 4, 11: 40}  # SpellEffectParameterType -> property
STAT_PARAMETERS = (1, 2, 3, 4, 5, 11, 12, 13)
# damageType -> its resist property and its mitigation offset property (UnitProperty2 DamageMitigationPctOffsetPhysical,
# ...Tech and ...Magic; DamageCalculator @damage_mitigation_*)
SCHOOLS = {1: (26, 144), 2: (27, 145), 3: (28, 146)}
# CCState: the ones that take the player's control away (Stun, Sleep, Polymorph, Fear, Hold, Knockdown, Disable, Subdue)
HARD_CC = {0: 'stun', 1: 'sleep', 5: 'polymorph', 6: 'fear', 7: 'hold', 8: 'knockdown', 12: 'disable', 24: 'subdue'}
MOVED_BY = (16, 17, 18, 19)  # CCState: Knockback, Pushback, Pull, PositionSwitch
ONE_BLOW_MS = 200           # hits that land closer together than this are one to a player
RUN_SPEED = 7.0             # metres a second a player runs (EncounterSim.Bot)
RUN_STEP, RUN_WAYS = 0.5, 24  # metres between the places a runner starts from, the directions tried from each
PLAYER_RADIUS = 0.5         # half a player's hit radius (Spell.Unit, BezgelorCore.Telegraph)
STEP = 0.25                 # metres between the places tried

SPELL_COLUMNS = {'id', 'description', 'base_spell_id', 'tier_index', 'cast_time', 'duration', 'channel_initial_delay',
                 'channel_max_time', 'channel_pulse_time'}
EFFECT_COLUMNS = {'ID', 'spellId', 'effectType', 'targetFlags', 'damageType', 'delayTime', 'tickTime', 'durationTime',
                  'flags', 'phaseFlags', 'dataBits00', 'dataBits01', 'dataBits02', 'dataBits03', 'dataBits04', 'dataBits08',
                  'prerequisiteIdCasterApply', *('parameter%s0%d' % (k, i) for k in ('Type', 'Value') for i in range(4))}
CREATURE_COLUMNS = {'ID', 'description', 'creature2ModelInfoId', 'unitRaceId', 'itemIdDisplayItemRight', 'minLevel',
                    'maxLevel', 'creature2ArcheTypeId', 'creature2DifficultyId', 'creature2TierId', 'modelScale',
                    'creature2DisplayGroupId'}
ITEM_COLUMNS = {'id', 'required_level', 'quality_id', 'class_required', 'type_id', 'family_id', 'category_id',
                'power_level', 'stat_id', 'budget_id'}

# EncounterSim.Kit: the armor types of a class (chest, legs, head, shoulder, feet, hands)
HEAVY, MEDIUM, LIGHT = range(15, 21), range(8, 14), range(1, 7)
ARMOR_TYPES = {1: HEAVY, 2: HEAVY, 4: MEDIUM, 5: MEDIUM, 3: LIGHT, 7: LIGHT}
WEAPON_TYPE = {1: 51, 2: 204, 3: 46, 4: 79, 5: 48, 7: 45}
# CharacterCreation: the items a new character gets
STARTING_ITEMS = ('itemId0', *('itemId0%d' % i for i in range(1, 16)))
# Spell.PlayerProperties: base health per level
PLAYER_HEALTH = 200.0


def f32(bits):
    v = struct.unpack('<f', struct.pack('<I', int(bits or 0) & 0xFFFFFFFF))[0]
    return 0.0 if math.isnan(v) or math.isinf(v) else v


def power(x, y):
    if x == 0:
        return 1.0 if y == 0 else 0.0
    return 0.0 if x < 0 and y != int(y) else x ** y


def inside(area, x, z, caster):
    """Does a TelegraphDamage row of a caster at (0, 0) that faces +z hit a player at (x, z)? `caster`: half its hit radius,
    which a cone starts nearer and reaches farther by, as far as the client draws it (BezgelorCore.Telegraph `inside?/3`)."""
    shape, a, b, c = area.get('damageShapeEnum') or 0, *(area.get('param0%d' % i) or 0.0 for i in range(3))
    turn, r = math.radians(area.get('rotationDegrees') or 0.0), PLAYER_RADIUS
    x, z = x - (area.get('xPositionOffset') or 0.0), z - (area.get('zPositionOffset') or 0.0)
    x, z = x * math.cos(turn) - z * math.sin(turn), x * math.sin(turn) + z * math.cos(turn)
    away = math.hypot(x, z)
    if shape == 0:  # circle
        return away <= a + r
    if shape == 1:  # ring
        return a - r <= away <= b + r
    if shape in (2, 7):  # square, rectangle: a wide and c long, whole sizes; a rectangle starts at the caster
        near, far = (0.0, c) if shape == 7 else (-c / 2, c / 2)
        if area.get('segment') and not near - r <= z <= far + r:  # half the radius at the ends of a piece of a lane
            return False
        return math.hypot(max(abs(x) - a / 2, 0.0), max(near - z, z - far, 0.0)) <= r  # (a creature's lane: half the hit radius)
    if shape == 3:  # cross
        return min(abs(x), abs(z)) <= a / 2 + r and max(abs(x), abs(z)) <= c / 2 + r
    angle = abs(math.degrees(math.atan2(x, z)))
    if shape in CONES:
        body = 0.0 if (area.get('telegraphDamageFlags') or 0) & 0x200 else 2 * r
        return a - body <= away <= b + body and angle <= drawn_half_angle(area) and in_cone(away, angle, a - caster, b + caster, c, c + a / 2)
    if shape == 5:  # pie
        return away <= b + r and not in_cone(away, angle, 0.0, b, c)
    return False


def drawn_half_angle(area):
    """Half the angle the client draws a cone with for a player (BezgelorCore.Telegraph `drawn_half_angle/2`)."""
    a, b, c = (area.get('param0%d' % i) or 0.0 for i in range(3))
    c, body = min(c, 360.0), 2 * PLAYER_RADIUS
    if area.get('damageShapeEnum') == 8 or (area.get('telegraphDamageFlags') or 0) & 0x200 or c >= 360.0:
        return c / 2
    half, far = max(math.radians(c / 2 if c < 180 else 180 - c / 2), 0.01), max(a, b, body)
    turned = math.atan((math.tan(half) * far + 2 * body) / max(far + body, 1.0))
    return c / 2 + min(max(math.degrees(turned - half), 0.0), 7.0)


def follows(a, b):
    """Does the piece `b` of a lane begin where `a` ends and go off in another phase (Spell.TelegraphRows `mark_segments/1`)?"""
    if a.get('damageShapeEnum') != 7 or b.get('damageShapeEnum') != 7:
        return False
    if (a.get('rotationDegrees') or 0) != (b.get('rotationDegrees') or 0) \
            or ((a.get('telegraphDamageFlags') or 0) ^ (b.get('telegraphDamageFlags') or 0)) & 0x40:
        return False
    fa, fb = a.get('phaseFlags') or 0, b.get('phaseFlags') or 0
    if not fa or not fb or fb & fa & -fa or fa & fb & -fb:
        return False
    x, z = ((b.get(k) or 0.0) - (a.get(k) or 0.0) for k in ('xPositionOffset', 'zPositionOffset'))
    turn = math.radians(a.get('rotationDegrees') or 0.0)
    x, z = x * math.cos(turn) - z * math.sin(turn), x * math.sin(turn) + z * math.cos(turn)
    long, other = a.get('param02') or 0.0, b.get('param02') or 0.0
    return abs(x) <= 0.1 and abs(z - long) <= min(long, other) / 2


def in_cone(away, angle, start, end, width, widest=None):
    """Between `start` and `end`, and inside the angle or within the player's radius of its edge, at most `widest` off its middle."""
    if not start - PLAYER_RADIUS <= away <= end + PLAYER_RADIUS or angle > (widest or width):
        return False
    beside = math.radians(angle - width / 2)
    if beside <= 0:
        return True
    along = away * math.cos(beside)
    nearest = min(max(along, 0.0), max(start, 0.0) + end)
    return math.hypot(along - nearest, away * math.sin(beside)) <= PLAYER_RADIUS


def reach(area, caster):
    a, b, c = (area.get('param0%d' % i) or 0.0 for i in range(3))
    far = {0: a, 1: b, 2: math.hypot(a, c) / 2, 3: a + c / 2, 4: b + caster, 5: b, 7: math.hypot(a / 2, c), 8: b + caster}
    offset = math.hypot(area.get('xPositionOffset') or 0.0, area.get('zPositionOffset') or 0.0)
    return far.get(area.get('damageShapeEnum') or 0, 0.0) + offset + PLAYER_RADIUS


def read(path, columns=None):
    """The JSON of a client table, its rows with the wanted columns only (the big tables fill gigabytes otherwise)."""
    keep = columns and (lambda pairs: {sys.intern(k): v for k, v in pairs if k in columns or isinstance(v, list)})
    with open(path, encoding='utf8') as f:
        return json.load(f, object_pairs_hook=keep)


class Model:
    def __init__(self, find, spells, effects, creatures):
        """`find(file name)` gives the path of a client table's JSON; `spells` {Spell4: row}, `effects` {Spell4: its
        rows} and `creatures` {Creature2: its creatures_part*.json row}."""
        self.find = find
        self.spells, self.effects, self.creatures = spells, effects, creatures
        self.telegraphs = self.many('Spell4Telegraph', 'spell4Id')
        self.phases = {k: sorted(v, key=lambda r: r.get('orderIndex') or 0)
                       for k, v in self.many('SpellPhase', 'spell4IdOwner').items()}
        self.bases = self.rows('Spell4Base')
        self.telegraph_damage = self.rows('TelegraphDamage')
        self.by_base = {}
        for s in self.spells.values():
            if s.get('tier_index') == 1:
                self.by_base.setdefault(s['base_spell_id'], s['id'])
        self.levels = self.rows('CreatureLevel')
        self.multipliers = [(self.rows('Creature2ArcheType'), 'creature2ArcheTypeId'),
                            (self.rows('Creature2Difficulty'), 'creature2DifficultyId'),
                            (self.rows('Creature2Tier'), 'creature2TierId')]
        self.overrides = {k: dict(map(tuple, r['properties'])) for k, r in
                          self.rows('Creature2OverrideProperties').items()}
        self.unit_properties = self.rows('UnitProperty2')
        self.formulas = self.rows('GameFormula')
        self.auto_attacks = self.rows('creature_auto_attacks')
        self.models = self.rows('Creature2ModelInfo')
        self.displays, self.display_groups = self.rows('Creature2DisplayInfo'), self.rows('Creature2DisplayGroupEntry')
        self.items = read(find('items.json'), ITEM_COLUMNS)['items']
        self.item_types = self.rows('Item2Type')
        self.item_categories = self.rows('Item2Category')
        self.item_slots = self.rows('ItemSlot')
        self.item_budgets = self.rows('ItemBudget')
        self.item_stats = self.rows('ItemStat')
        self.prerequisites = self.rows('prerequisites')
        self._players, self._starting, self._places, self._spots, self._runs = {}, None, {}, {}, {}

    def list(self, name):
        return next(v for v in read(self.find(name + '.json')).values() if isinstance(v, list))

    def rows(self, name):
        return {r.get('ID', r.get('id')): r for r in self.list(name)}

    def many(self, name, key):
        out = {}
        for r in self.list(name):
            out.setdefault(r.get(key) or 0, []).append(r)
        return out

    # -- the creature (BezgelorWorld.CreatureProperties) ------------------------------------------

    def creature_property(self, cid, level, prop):
        if prop == HEALTH:
            return self.raw_property(cid, level, HEALTH) + HEALTH_PER_STAMINA * self.raw_property(cid, level, STAMINA)
        return self.raw_property(cid, level, prop)

    def raw_property(self, cid, level, prop):
        if prop in (HEALTH, STAMINA) and prop in self.overrides.get(cid, {}):
            return float(self.overrides[cid][prop])
        entry = self.unit_properties.get(prop)
        if not entry:
            return 0.0
        value = float(entry.get('defaultValue') or 0)
        if not (entry.get('flags') or 0) & 1:
            row = self.levels[max(self.levels) if prop >= 100 else level]['values']
            i = prop - 100 if prop >= 100 else prop
            value = row[i] if i < len(row) else value
        for table, key in self.multipliers:
            m = (table.get(self.creatures[cid].get(key)) or {}).get('multipliers') or []
            value *= m[prop] if prop < len(m) else 1.0
        return value

    # -- a hit (Spell.DamageCalculator) -----------------------------------------------------------

    @staticmethod
    def parameters(effect):
        return [(effect.get('parameterType0%d' % i), effect.get('parameterValue0%d' % i) or 0.0)
                for i in range(4) if effect.get('parameterType0%d' % i)]

    def level_budget(self, level):
        low, mid, high = (self.formulas[i] for i in (991, 65, 253))
        f = low if level < mid['dataint0'] else mid if level < high['dataint0'] else high
        x = level - f['dataint0']
        return f['datafloat0'] * math.exp(f['datafloat01'] * x) + f['datafloat02'] * power(x, f['datafloat03'])

    def base_value(self, cid, level, effect, player):
        """What the row deals before armor to a player at full health."""
        parameters = self.parameters(effect)
        if not parameters:
            return self.auto_attack(cid, level, player)
        scale = self.formulas[1266]
        stat = unit = 0.0
        for kind, value in parameters:
            if kind in STATS:
                stat += self.creature_property(cid, level, STATS[kind]) * value
            elif kind == 12:
                stat += self.creature_property(cid, level, ASSAULT) * scale['datafloat0'] * value
            elif kind == 13:
                stat += self.creature_property(cid, level, SUPPORT) * scale['datafloat01'] * value
            elif kind in (7, 19):
                unit += player['health'] * value
            elif kind in (8, 23):
                unit += int(self.creature_property(cid, level, HEALTH)) * value
            elif kind == 10:
                unit += level * value
            elif kind == 18:
                unit += self.level_budget(level) * value
        stat = math.floor(stat + 0.5)
        if effect['effectType'] == TRANSFERENCE:
            multiplier, base = f32(effect.get('dataBits02')), effect.get('dataBits03') or 0
        else:
            multiplier, base = f32(effect.get('dataBits00')), effect.get('dataBits01') or 0
        typed = (base + unit) * multiplier
        # A creature's stat part is capped (GameFormula 712).
        f = self.formulas[712]
        values = [v for k, v in parameters if k in STAT_PARAMETERS]
        cap = (level * f['datafloat0'] + f['datafloat01']) * (abs(sum(values) / len(values)) if values else 0.0)
        if stat > cap:
            excess = (stat - cap) / cap if cap else 0.0
            stat = ((1.0 - math.exp(-excess)) * f['datafloat02'] + 1.0) * cap
        least = 0.0 if effect['effectType'] in (DAMAGE, TRANSFERENCE) else 1.0
        dealt = max(least, self.creature_property(cid, level, (effect.get('damageType') or 0) + 140))
        return dealt * (stat + typed) / f['datafloat03']

    def auto_attack(self, cid, level, player):
        """A row with nothing to compute from hits as the creature's own swing, times 1.5."""
        row = self.auto_attacks.get(self.creatures[cid].get('creature2ModelInfoId')) or {}
        for e in self.effects.get(row.get('spell4Id'), []):
            if e['effectType'] == DAMAGE and self.parameters(e):
                return PARAMETERLESS_FACTOR * self.base_value(cid, level, e, player)
        return 0.0

    def rating(self, formula, level, rating, base):
        f = self.formulas[formula]
        offset, soft = f['dataint0'], f['datafloat02']
        k = f['datafloat0'] / max(level, 1) * f['datafloat01']
        if k <= 0:
            pct = offset
        elif rating < (soft - offset) / k:
            pct = offset + k * rating
        else:
            e = rating - (soft - offset) / k
            d = e + f['datafloat03']
            pct = soft + k * e * (math.cos(e / d * math.pi / 2) if d > 0 else 1.0)
        return max(min(pct / 100 + base, f['dataint01'] / 100), 0.0)

    def hit(self, cid, level, effect, player):
        """The share of the player's full health one execution of a damage row takes."""
        value = self.base_value(cid, level, effect, player)
        school = SCHOOLS.get(effect.get('damageType'))
        if school:
            default = lambda p: float((self.unit_properties.get(p) or {}).get('defaultValue') or 0)
            # A share of the target's health pierces as much armor as its row says.
            kinds = [k for k, v in self.parameters(effect) if v]
            pierce = min(max(f32(effect.get('dataBits04')), 0.0), 1.0) if kinds and set(kinds) <= {7, 19, 21} else 0.0
            armor = self.rating(1234, level, player['armor'] + default(school[0]), default(103) + default(school[1]))
            value *= 1.0 - armor * (1.0 - pierce)
        return value / player['health']

    # -- the player (Spell.PlayerProperties, EncounterSim.Kit, ItemProperties) ----------------------

    def players(self, level):
        """A player of each class at a level, in quest gear (those with the same health and armor once)."""
        if level not in self._players:
            dressed = [self.dressed(c, level) for c in ARMOR_TYPES]
            self._players[level] = list({(p['health'], p['armor']): p for p in dressed}.values())
        return self._players[level]

    def new_players(self, level):
        """A player of each class at a level who wears what the character was made with and nothing else (those with the
        same health and armor once)."""
        if self._starting is None:
            items = {i['id']: i for i in self.items}
            self._starting = set()
            for row in self.list('CharacterCreation'):
                if row.get('enabled') and not row.get('costumeOnly'):
                    worn = [self.item(items[row[k]]) for k in STARTING_ITEMS if row.get(k) in items]
                    self._starting.add((sum(h for h, _ in worn), sum(a for _, a in worn)))
        return [{'health': int(PLAYER_HEALTH * level + h), 'armor': a} for h, a in sorted(self._starting)]

    def dressed(self, cls, level):
        candidates = [i for i in self.items if level - 2 <= i['required_level'] <= level and i['quality_id'] in (2, 3)
                      and (i['class_required'] == 0 or i['class_required'] >> (cls - 1) & 1)]
        health, armor = PLAYER_HEALTH * level, 0.0
        for kind in [*ARMOR_TYPES[cls], WEAPON_TYPE[cls]]:
            worn = min((i for i in candidates if i['type_id'] == kind), key=lambda i: (i['quality_id'], i['id']),
                       default=None)
            if worn:
                h, a = self.item(worn)
                health, armor = health + h, armor + a
        return {'health': int(health), 'armor': armor}

    def item(self, item):
        """The health and armor an item gives (its stat budgets and its slot's own)."""
        level = item['power_level'] or 0
        slot = self.item_slots.get((self.item_types.get(item['type_id']) or {}).get('itemSlotId')) or {}
        modifier = slot.get('armorModifier') or 1.0
        f = self.formulas[1028 if level < 50 else 1027 if level < 130 else 1255]
        x = level - f['dataint0']
        item_power = (math.exp(f['datafloat01'] * x) * f['datafloat0'] + power(x, f['datafloat03']) * f['datafloat02'])
        item_power *= modifier
        out = {HEALTH: 0.0, ARMOR: 0.0}
        stat, budget = self.item_stats.get(item['stat_id']), self.item_budgets.get(item['budget_id'])
        if stat and budget:
            given = {p: b for t, p, b in zip(stat['types'], stat['data'], budget['budgets']) if t == 1}
            for prop, amount in given.items():
                entry = self.unit_properties.get(prop) or {}
                if prop in out and (entry.get('flags') or 0) & 4:
                    out[prop] = amount * item_power * (entry.get('valuePerPoint') or 0.0)
        if item['family_id'] == 1 and level and slot:
            f = self.formulas[547 if level < 50 else 1286 if level < 120 else 1287]
            category = (self.item_categories.get(item['category_id']) or {}).get('armorModifier') or 0.0
            out[ARMOR] = (f['datafloat0'] * f['datafloat03'] + f['datafloat02'] * (level - f['dataint0'])) * category * modifier
            f = self.formulas[67]
            out[HEALTH] = ((f['datafloat03'] * f['datafloat0'] + level * f['datafloat02']) * modifier
                           * (slot.get('itemLevelModifier') or 1.0))
        return out[HEALTH], out[ARMOR]

    # -- a cast (Spell.CastMethod.schedule/2, CreatureAbilityRotation.unwarned?/1) ------------------

    def steps(self, sid):
        """[(ms after the cast starts, phase)]: when the spell's rows run."""
        s = self.spells[sid]
        method = (self.bases.get(s['base_spell_id']) or {}).get('castMethod') or 0
        initial, longest, pulse = (s.get(k) or 0 for k in
                                   ('channel_initial_delay', 'channel_max_time', 'channel_pulse_time'))
        if method in (CHANNELED, CHANNELED_FIELD) and longest > 0 and pulse > 0:
            return [(initial + k * pulse, -1) for k in range((longest - initial + pulse) // pulse)]
        if method == MULTIPHASE and self.phases.get(sid):
            out, at = [], 0
            for row in self.phases[sid]:
                at += row.get('phaseDelay') or 0
                out.append((at, row.get('orderIndex') or 0))
            return out
        delay = min((e.get('delayTime') or 0 for e in self.effects.get(sid, [])), default=0)
        return [((s.get('cast_time') or 0) + delay, -1)]

    def proxied(self, effect):
        target = effect.get('dataBits00') or 0
        return self.by_base.get(target) if effect.get('dataBits08') == 1 else target if target in self.spells else None

    def applies(self, effect, rank):
        """Does a row run for a caster of this rank (Creature2Difficulty; None: any)? Many kit spells and most swings have
        their damage row twice, for up to Prime and for groups (prerequisites 30526 and 30527). Some have two sets, for a
        caster under a spell of its own and for one that is not: the second counts. Other conditions count as met."""
        p = self.prerequisites.get(effect.get('prerequisiteIdCasterApply') or 0)
        checks = []
        for i in range(3) if p else ():
            kind, how, wanted = (p[k + str(i)] for k in ('prerequisiteTypeId', 'prerequisiteComparisonId', 'objectId'))
            if kind == UNIT_RANK and rank is not None:
                checks.append(COMPARE[how](rank, wanted))
            elif kind == UNDER_SPELL:
                checks.append(how == NOT_EQUAL)
        return not checks or (any if p['flags'] & 1 else all)(checks)

    def late(self, sid, effect):
        """How long after its execution, which waits for the spell's first row, a row lands (Spell.Caster `late/2`, a
        ticking one Spell.Auras `late_start/2`). A creature casts what a Proxy row names at once, whatever its delay, unless
        its script says otherwise (Living Fireball, 29287, never waits); only one that repeats starts its ticks later.
        Until the server has those two, all rows of an execution land with its first; the kits are the same either way."""
        if sid in LANDS_WITH_THE_FIRST:
            return 0
        ms = (effect.get('delayTime') or 0) - min(e.get('delayTime') or 0 for e in self.effects[sid])
        return ms if ms >= SAME_MOMENT_MS else 0

    def areas(self, sid, phase):
        """The telegraphs an execution hits with (Spell.TelegraphRows `hit_areas/2`)."""
        rows = [self.telegraph_damage[t.get('telegraphDamageId')] for t in self.telegraphs.get(sid, [])
                if t.get('telegraphDamageId') in self.telegraph_damage]
        rows = [t for t in rows if phase < 0 or (t.get('phaseFlags') or 0) >> phase & 1]
        hidden = [t for t in rows if (t.get('telegraphDamageFlags') or 0) & HIDDEN]
        own = [t for t in rows if t.get('phaseFlags') != ALL_PHASES] if phase >= 0 else []
        return tuple(sorted(t['ID'] for t in hidden or own or rows))

    def lands(self, sid, phase, effect):
        """The TelegraphDamage ids a player has to stand in one of to be hit by a row, () when it lands wherever they are
        (Spell.Caster `select_targets/5`): an execution without a telegraph hits the creature's target, and so does a row
        for the target itself, unless every such row of the spell names the telegraph too."""
        flags = [e.get('targetFlags') or 0 for e in self.effects.get(sid, [])]
        follows = any(f & HITS_OTHERS == PRIMARY for f in flags)
        return () if (effect.get('targetFlags') or 0) & PRIMARY and follows else self.areas(sid, phase)

    def executions(self, sid, start=0, warned=None, seen=(), within=(), rank=None):
        """[(ms, row, ms from the first telegraph or None, where)] of a cast, the spells its Proxy rows cast included. The
        first ms is when the row lands, the second when it chooses whom it hits: a late row takes who stood there at the
        execution, so its delay is no time to step out.
        `where`: what `lands` gives, for the row and the Proxy rows before it. A proxied spell's own telegraphs are placed
        when it is cast, wherever the creature is by then: they count as everywhere."""
        drawn = [start + self.telegraph_start(t) for t in self.telegraphs.get(sid, [])]
        warned = min([t for t in [warned, min(drawn, default=None)] if t is not None], default=None)
        out = []
        for at, phase in self.steps(sid):
            for e in self.effects.get(sid, []):
                flags = e.get('phaseFlags') or 0
                if phase >= 0 and flags != ALL_PHASES and not flags >> phase & 1 or not self.applies(e, rank):
                    continue
                here = self.lands(sid, phase, e) if not seen else ()
                where = (*within, here) if here else within
                if e['effectType'] == PROXY:
                    if not (e.get('targetFlags') or 0) & HITS_OTHERS:
                        where = within
                    casts = [(at, self.proxied(e))]
                    if self.lasts(e):
                        # One that repeats casts dataBits00 at once and dataBits01 at every tick (Spell.AuraEffects).
                        first = at + self.late(sid, e)
                        casts += [(first + (k + 1) * e['tickTime'], e.get('dataBits01')) for k in range(self.ticks(e))]
                    for then, child in casts:
                        if child in self.spells and child not in (*seen, sid):
                            out += self.executions(child, start + then, warned, (*seen, sid), where, rank)
                else:
                    out.append((start + at + self.late(sid, e), e, None if warned is None else start + at - warned, where))
        return out

    def telegraph_start(self, row):
        return (self.telegraph_damage.get(row.get('telegraphDamageId')) or {}).get('telegraphTimeStartMs') or 0

    def unwarned(self, sid):
        return any(since is not None and since <= MIN_WARNING_MS and (e.get('targetFlags') or 0) & HITS_OTHERS
                   and e['effectType'] != NPC_DELAY for _, e, since, _ in self.executions(sid))

    def warning(self, sid):
        """The ms from a spell's first telegraph to its first damage, or None without a telegraph."""
        return min((since for _, e, since, _ in self.executions(sid) if since is not None and e['effectType'] in DAMAGES
                    and (e.get('targetFlags') or 0) & HITS_OTHERS), default=None)

    def lasts(self, effect):
        """The ms a row with a tick holds on the unit it lands on, 0 when it strikes once (Spell.AuraEffects `bounded/2`):
        one with no time of its own that holds until removed lasts as long as its spell. A spell without an end counts
        as one strike (Spell.Caster `bound_periodic_damage/2`)."""
        if not effect.get('tickTime') or effect['effectType'] not in (DAMAGE, TRANSFERENCE, PROXY):
            return 0
        lasts = effect.get('durationTime') or 0
        if not lasts and (effect.get('flags') or 0) & UNTIL_REMOVED:
            lasts = (self.spells.get(effect.get('spellId')) or {}).get('duration') or 0
        return lasts if lasts < ENDLESS else 0

    def ticks(self, effect):
        """How often a row strikes the unit it lands on (Spell.Auras: every tick, and it goes with the unit)."""
        lasts = self.lasts(effect)
        return lasts // effect['tickTime'] if lasts else 1

    def radius(self, cid):
        """A creature's hit radius (Spell.Unit `hit_radius/1`)."""
        row = self.creatures[cid]
        size = self.models.get(row.get('creature2ModelInfoId'))
        if size is None:  # its display's, of the first in its group
            size = self.displays.get(self.display_groups.get(row.get('creature2DisplayGroupId'), {}).get('entries', [[0]])[0][0])
        if size is None:
            return 1.0
        return (size.get('hitRadius') or 0.0) * (size.get('scale') or 1.0) * (row.get('modelScale') or 1.0)

    def rank(self, cid):
        return self.creatures[cid]['creature2DifficultyId']

    def shapes(self, sid, ids):
        """{id: TelegraphDamage row} of a spell, the pieces of a lane that goes off piece after piece marked `segment`."""
        lanes = [self.telegraph_damage[t['telegraphDamageId']] for t in self.telegraphs.get(sid, [])
                 if t.get('telegraphDamageId') in self.telegraph_damage]
        rows = {i: self.telegraph_damage[i] for i in ids}
        pieces = {i for i, row in rows.items() if any(follows(row, other) or follows(other, row) for other in lanes)}
        if not pieces or all(phase < 0 for _, phase in self.steps(sid)):
            return rows
        return {i: {**row, 'segment': True} if i in pieces else row for i, row in rows.items()}

    def spots(self, sid, wheres, caster):
        """The sets of telegraphs (`lands`) that a player can stand in at once, for every place around the creature."""
        if (sid, wheres, caster) not in self._spots:
            rows = self.shapes(sid, {i for w in wheres for i in w})
            n = math.ceil(max(reach(t, caster) for t in rows.values()) / STEP)
            # Half a step off the middle: no place lies on the edge of a shape with whole or quarter sizes.
            steps, hits = [(i + 0.5) * STEP for i in range(-n - 1, n + 1)], set()
            for x in steps:
                for z in steps:
                    hits.add(frozenset(i for i, t in rows.items() if inside(t, x, z, caster)))
            self._spots[sid, wheres, caster] = list({frozenset(w for w in wheres if not hit.isdisjoint(w)) for hit in hits})
        return self._spots[sid, wheres, caster]

    def cones(self, sid):
        """Has the spell a cone, the only shape that grows with its caster?"""
        return any(self.telegraph_damage[t['telegraphDamageId']].get('damageShapeEnum') in CONES
                   for t in self.telegraphs.get(sid, []) if t.get('telegraphDamageId') in self.telegraph_damage)

    def places(self, sid, caster, rank=None):
        """For every place that differs: [(ms, damage row)] of what lands on a player who stays there for the whole cast of
        a creature of this rank. `caster`: half its hit radius. Phases that hit different places do not add up. All of
        them do in a cast that moves the player before its last hit, or with telegraphs both at the creature and at its
        target: how far apart those are is not known."""
        key = (sid, caster if self.cones(sid) else 0.0, rank)
        if key not in self._places:
            cast = [(at, e, where) for at, e, _, where in self.executions(sid, rank=rank)
                    if (e.get('targetFlags') or 0) & HITS_OTHERS]
            hits = [(at, e, where) for at, e, where in cast if e['effectType'] in DAMAGES]
            wheres = {w for _, _, where in hits for w in where}
            rows = {i: self.telegraph_damage[i] for w in wheres for i in w}
            # A late row takes who stood there at its execution.
            last = max((at - self.late(e['spellId'], e) for at, e, _ in hits), default=0)
            moved = any(at < last and (e['effectType'] == FORCED_MOVE or e['effectType'] == CC_STATE_SET
                                       and (e.get('dataBits00') or 0) in MOVED_BY) for at, e, _ in cast)
            apart = not moved and len({(t.get('targetTypeFlags') or 0) & AT_TARGET for t in rows.values()}) == 1
            spots = self.spots(sid, frozenset(wheres), key[1]) if len(wheres) > 1 and apart else [frozenset(wheres)]
            self._places[key] = [[(at, e) for at, e, where in hits if spot.issuperset(where)] for spot in spots]
        return self._places[key]

    def taken(self, cid, level, sid, player):
        """What a whole cast takes from a player who stays where it takes the most, as shares of their health: `hit` the most
        that lands at once (within ONE_BLOW_MS) anywhere, `all` the sum, and `rows` [(ms, damage row, share)] of that place."""
        hit, total, worst, shares = 0.0, 0.0, [], {}
        for place in self.places(sid, self.radius(cid) / 2, self.rank(cid)):
            moments, here = {}, 0.0
            for at, e in place:
                if id(e) not in shares:
                    shares[id(e)] = self.hit(cid, level, e, player)
                moments[at] = moments.get(at, 0.0) + shares[id(e)]
                here += shares[id(e)] * self.ticks(e)
            hit = max([hit, *(sum(v for t, v in moments.items() if at <= t < at + ONE_BLOW_MS) for at in moments)])
            if here > total:
                total, worst = here, [(at, e, shares[id(e)]) for at, e in place]
        return {'hit': hit, 'all': total, 'rows': worst}

    def runs(self, sid, caster, rank=None):
        """As `places`, for a player who stands still until the first telegraph hits them and then runs straight away, from
        every place and in every direction: a wave that moves outward goes with some of them. None of a cast that `places`
        counts whole."""
        key = (sid, caster if self.cones(sid) else 0.0, rank)
        if key not in self._runs:
            self._runs[key] = self.find_runs(sid, caster, rank)
        return self._runs[key]

    def find_runs(self, sid, caster, rank):
        # A late row takes who stood there at its execution.
        hits = sorted(((at - self.late(e['spellId'], e), e, where) for at, e, _, where in self.executions(sid, rank=rank)
                       if (e.get('targetFlags') or 0) & HITS_OTHERS and e['effectType'] in DAMAGES), key=lambda h: h[0])
        rows = self.shapes(sid, {i for _, _, where in hits for w in where for i in w})
        if len(self.places(sid, caster, rank)) < 2:
            return []
        n = math.ceil(max(reach(t, caster) for t in rows.values()) / RUN_STEP)
        steps = [(i + 0.5) * RUN_STEP for i in range(-n - 1, n + 1)]
        ways = [(math.sin(2 * math.pi * k / RUN_WAYS), math.cos(2 * math.pi * k / RUN_WAYS)) for k in range(RUN_WAYS)]

        def struck(where, x, z):
            return all(any(inside(rows[i], x, z, caster) for i in w) for w in where)

        found = set()
        for x in steps:
            for z in steps:
                first = next((k for k, (_, _, where) in enumerate(hits) if where and struck(where, x, z)), None)
                if first is None:
                    continue
                for dx, dz in ways:
                    ran = [max(at - hits[first][0], 0) * RUN_SPEED / 1000 for at, _, _ in hits]
                    found.add(tuple(k for k, (_, _, where) in enumerate(hits)
                                    if not where or k >= first and struck(where, x + dx * ran[k], z + dz * ran[k])))
        return [[hits[k][:2] for k in run] for run in found]

    def running(self, cid, level, sid):
        """The most a whole cast takes from such a runner, as a share of their health (the class that loses the most)."""
        return max((sum(self.hit(cid, level, e, player) * self.ticks(e) for _, e in run)
                    for run in self.runs(sid, self.radius(cid) / 2, self.rank(cid)) for player in self.players(level)), default=0.0)

    def running_hit(self, cid, level, sid):
        """The most that lands on such a runner at once (within ONE_BLOW_MS), as a share of their health."""
        runs = [[(at + self.late(e['spellId'], e), e) for at, e in run]  # when it lands
                for run in self.runs(sid, self.radius(cid) / 2, self.rank(cid))]
        return max((sum(self.hit(cid, level, e, player) for t, e in run if at <= t < at + ONE_BLOW_MS)
                    for run in runs for player in self.players(level) for at, _ in run), default=0.0)

    def whole(self, cid, level, sid):
        """All of a cast, wherever it hits: the most anybody could take."""
        return max(sum(self.hit(cid, level, e, player) * self.ticks(e) for _, e, _, _ in self.executions(sid, rank=self.rank(cid))
                       if (e.get('targetFlags') or 0) & HITS_OTHERS and e['effectType'] in DAMAGES)
                   for player in self.players(level))

    def cast(self, cid, level, sid):
        """What a whole cast does to a player who stays where it takes the most: `hit` and `all` of `taken`, for the class that
        loses the most, and `cc` the ms of the longest state that takes their control away."""
        casts = [self.taken(cid, level, sid, player) for player in self.players(level)]
        cc = max((e.get('durationTime') or 0 for _, e, _, _ in self.executions(sid, rank=self.rank(cid))
                  if e['effectType'] == CC_STATE_SET and (e.get('targetFlags') or 0) & HITS_OTHERS
                  and (e.get('dataBits00') or 0) in HARD_CC), default=0)
        return {'hit': max(t['hit'] for t in casts), 'all': max(t['all'] for t in casts), 'cc': cc}


def finder(*dirs):
    def find(name):
        for d in dirs:
            path = os.path.join(d, name)
            if os.path.exists(path):
                return path
        raise SystemExit('%s: not in %s' % (name, ' or '.join(dirs)))
    return find
