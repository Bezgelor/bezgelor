"""Which captured units wander while idle, and how far (issue 1291): by kind, from kinds.json.

A unit wanders when its kind moved about on retail (home share under MOVED) and nothing gives it a place to keep.
Ordinary animals on the ANIMALS list walk by our choice when no page shows their kind. The reasons to stand are in
`Rules.stands`; `python3 -I tools/idle_wander/choose.py` prints how many units each holds back.
"""

import collections
import glob
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import around  # noqa: E402
import captured  # noqa: E402

KINDS = os.path.join(captured.HERE, 'kinds.json')
SCRIPTS = os.path.join(captured.ROOT, 'apps', 'bezgelor_world', 'lib', 'bezgelor_world', 'scripts')
OPEN_WORLDS = (22, 51, 426, 870, 990, 1061, 1387)     # World.tbl type 0, flags 0, with captured units

MOVED = 0.35        # a kind seen at home less than this share of the time moved
# How far a walk goes from home. Over all the kinds that moved half of the places lie within 8 m of the captured spot; a
# circle of 10 m fits that. A kind's own circle is as much wider or narrower as its places are, within these bounds.
RADIUS, SPREAD = 10.0, 8.0
RADII = (5.0, 12.0)
ANIMALS = {
    # Ordinary animals no page shows, by Creature2 race: they walk by our choice. Left out: bosses, one of a kind,
    # perched ones, a quest's or a mission's own, and creatures that are not plain animals (mutated, warped, augmented,
    # cloned).
    38: ('Blightwing Howler', 'Bluff Bonestripper', 'Dunbeak Scavenger', 'Dunbeak Shadow', 'Dunbeak Shrieker',
         'Feathersquall Razorclaw', 'Fetid Scavenger', 'Fetid Screecher', 'Ripbeak Skyhunter', 'Ripbeak Slayer',
         'Wastebeak Lurker', 'Wastebeak Watcher', 'Windswept Bonestripper', 'Witchwake Screecher',
         'Zomclaw Buzzard', 'Zomclaw Scavenger', 'Zomclaw Screecher'),
    108: ('Bloodmaul Ravager', 'Bloodsnout Bellower', 'Bloodsnout Charger', 'Bloodsnout Stalker', 'Enraged Sandeater',
          'Sandstorm Heynar', 'Voreth Fiend'),
    122: ('Greycrest Striker', 'Highland Brightplume', 'Highland Broadwing', 'Highland Gribbon', 'Highland Prismcrest',
          'Razorbeak Render', 'Razorbeak Riptalon'),
    142: ('Razorback Cuboar',),
    144: ('Greenleaf Kurg',),
    155: ('Darkcavern Slank', 'Darkspire Slank', 'Darkwood Fester', 'Exocave Slank', 'Ferocious Darkspire Slank',
          'Hearty Slank', 'Larallen Slank', 'Mole Slank', 'Pesky Vermin', 'Watersniffer Slank'),
    220: ('Bloodfire Warpig', 'Corpsetusk Bull', 'Corpsetusk Squealer', 'Corpsetusk Trampler', 'Crimson Gorger'),
    278: ('Ulgar Mauler', 'Vishal-Dagh Bloodhound', 'Vishal-Dagh Howler', 'Vishal-Dagh Mutilator', 'Vishal-Dagh Pup'),
}
OURS = 'our choice: animal'
OURS_HOME = 0.12      # the median home share of the 132 names that moved, kinds.json

GIVEN = ['questId%s%02d' % (k, i) for k in ('Given', 'Receive') for i in range(25)]
PRESSED = ['spell4IdActivate%02d' % i for i in range(4)] + ['localizedTextIdActivateSpellText', 'gossipSetId']
USED = PRESSED + ['taxiNodeId', 'bindPointId', 'instancePortalId', 'datacubeId', 'datacubeVolumeId', 'tradeSkillIdStation',
                  'tradeSkillIdTrainer', 'trainerClassIdMask', 'unitVehicleId', 'tradeskillHarvestingInfoId']
COLUMNS = ['localizedTextIdName', 'unitRaceId', 'description', 'creature2ModelInfoId', 'creature2ArcheTypeId', 'modelScale',
           'prerequisiteIdVisibility', 'prerequisiteIdAnimState', 'aimYawConstraint', 'flags', 'CreationTypeEnum',
           'factionId'] + GIVEN + USED
OBJECT = 29         # Creature2ArcheType of objects
SWIMMER = 0x200     # Creature2.flags
# Units that stand whatever their race did: the archive has people of these trades at their posts (90 to 100 %).
POSTED = re.compile(r'\b(guards?|guardsman|soldiers?|troopers?|sentry|sentries|sentinel|miners?|lookout|watchman|gunner|'
                    r'marine|officer|captain|commander|sergeant|merchant|vendor|trader|citizen|patron|turret|security\w*)\b', re.I)
# Units that are held, kept or hurt, or that another one leads, by their name or their row's description.
HELD = re.compile(r'\b(corpse|dead|deceased|slain|dying|captives?|captured|prisoners?|imprisoned|kidnapped|hostage|caged|'
                  r'chained|shackled|tied|leashed|tethered|trapped|tamed?|companion|pets?|mounts?|broken|disabled|'
                  r'deactivated|inactive|dormant|offline|frozen|petrified|sleeping|asleep|unconscious|stunned|resting|wounded|'
                  r'injured|hurt|crippled|kneeling|praying|worshipping|sitting|seated|cowering|crying|begging|dancing|statue|'
                  r'corralled|stolen|trained|vignette|combat flavor|invisible|trigger|dummy)\b', re.I)
TALK, TALK_GROUP, INTERACT = 3, 18, {12, 28}     # QuestObjective types: talk to it; free it, hold it, tame it


def ints(o, key, out):
    """Every integer under a key named `key` anywhere in `o`."""
    if isinstance(o, dict):
        for k, v in o.items():
            if k == key:
                out.update(x for x in (v if isinstance(v, list) else [v]) if isinstance(x, int))
            ints(v, key, out)
    elif isinstance(o, list):
        for v in o:
            ints(v, key, out)
    return out


class Rules:
    def __init__(self, table, units, objects=()):
        """`units`: the captured creatures everywhere; `objects`: every captured unit of the open worlds, the objects too."""
        self.table, self.units = table, units
        self.named = collections.Counter(u['name'] for u in units)
        self.squaring = {id(units[i]) for i in around.staged(units)}
        self.ringed = {id(units[i]) for i in around.ringed(units)}
        self.company = {id(units[i]) for i in around.beside(units, self.gives)}
        self.factions, self.races = around.Factions(), None
        with open(KINDS) as f:
            self.kinds = json.load(f)
        self.walk = {m['ID']: m for m in captured.rows(
            'Creature2ModelInfo.json', ('ID', 'walkLand', 'walkAir', 'walkHover', 'hitRadius', 'scale'))}
        self.scripted = set()
        for path in glob.glob(os.path.join(SCRIPTS, '**', '*.ex'), recursive=True):
            with open(path) as f:
                self.scripted.update(int(n.replace('_', '')) for n in re.findall(r'\b\d{1,3}(?:_\d{3})+\b|\b\d{4,6}\b', f.read()))
        self.staged = {int(i) for i in captured.load('creature_rest_cycles.json')['creature_rest_cycles']}
        self.staged |= ints(captured.load('escort_routes.json'), 'creature_id', set())
        self.vendors = ints(captured.load('npc_vendors.json'), 'creature_id', set())
        self.sold_at = {(v['world_id'], *(round(p, 1) for p in v['position']))
                        for v in captured.load('entity_vendors.json')['entity_vendors']}
        self.moved = ints(captured.load('designed_spawn_moves.json'), 'creature_id', set())
        self.asked = self._asked()
        self.attending = around.attending(units, [u for u in objects if self.scene(u)])

    def _asked(self):
        """The creatures a quest step has the player talk to or interact with. Those to press have an activate spell or
        text of their own (USED); those of a kill, a drop or an item used on them may walk."""
        groups = {g['ID']: g for g in captured.rows('TargetGroup.json')}

        def members(i, seen=()):
            g = groups.get(i)
            if not g or i in seen:
                return set()
            data = [g['data%d' % k] for k in range(7) if g.get('data%d' % k)]
            if g['type'] in (10, 11):
                return set().union(*(members(d, (*seen, i)) for d in data)) if data else set()
            return set(data) if g['type'] in (1, 9) else set()
        out = set()
        for o in captured.rows('quest_objectives.json'):
            if o['type'] == TALK:
                out |= {o['data']}
            if o['type'] == TALK_GROUP:
                out |= members(o['data'])
            if o['type'] in INTERACT or o['type'] in (TALK, TALK_GROUP) and not o['data']:
                out |= members(o['targetGroupIdRewardPane'])
        return out

    def kind(self, unit):
        """(what it is called in kinds.json, its figures) or None: the name when it was seen often enough, else the race;
        a name on the ANIMALS list without figures walks by our choice, else None."""
        k = self.kinds['names'].get(unit['name'].lower())
        if k:
            return unit['name'].lower(), k
        k = self.kinds['races'].get(str(unit['race']))
        if k:
            return 'race %d' % unit['race'], k
        if unit['name'] in ANIMALS.get(unit['race'], ()):
            return OURS, {'home': OURS_HOME, 'units': 0}
        return None

    def mixed(self, race):
        """Did at least as many units of the race stand as moved, each by the figures of its own name?"""
        if self.races is None:
            self.races = collections.defaultdict(lambda: [0, 0])
            for name, race_of in sorted({(u['name'].lower(), u['race']) for u in self.units}):
                k = self.kinds['names'].get(name) or self.kinds['few'].get(name)
                if k:
                    self.races[race_of][k['home'] < MOVED] += k['units']
        stood, moved = self.races[race]
        return stood >= moved

    def gives(self, unit):
        """Does it give or take a quest?"""
        row = self.table.get(unit['creature']) or {}
        return any(row.get(c) for c in GIVEN)

    def scene(self, unit):
        """Is it held, kept, hurt or dead, or something players use, talk to or need for a quest step?"""
        row = self.table.get(unit['creature']) or {}
        return self.held(unit) or unit['creature'] in self.asked or any(row.get(c) for c in GIVEN + PRESSED)

    def held(self, unit):
        row = self.table.get(unit['creature']) or {}
        return bool(HELD.search(re.sub(r'[_\W]+', ' ', unit['name'] + ' ' + (row.get('description') or ''))))

    def evidence(self, unit):
        """'name' when the figures are of its own kind, 'race' when only of its race, 'ours' when we chose it."""
        what = self.kind(unit)[0]
        if what == OURS:
            return 'ours'
        return 'race' if what.startswith('race ') else 'name'

    def stood(self, unit):
        """Has its name too few units for a figure that counts, but was seen at home?"""
        few = self.kinds['few'].get(unit['name'].lower())
        return few is not None and few['home'] >= MOVED

    def serves(self, unit):
        """Is it someone players come to: a quest, wares, a service?"""
        row = self.table.get(unit['creature']) or {}
        return any(row.get(c) for c in GIVEN + around.SERVICES) or self.sells(unit)

    def sells(self, unit):
        return unit['creature'] in self.vendors or (
            unit['world'], *(round(p, 1) for p in unit['position'])) in self.sold_at

    def hostile(self, unit):
        """Does it start fights with players?"""
        return self.factions.hostile(unit['faction'] or self.table[unit['creature']]['factionId'])

    def radius(self, unit):
        name, k = self.kind(unit)
        spread = k.get('spread') or self.kinds['races'].get(str(unit['race']), {}).get('spread') or SPREAD
        return round(min(max(RADIUS * spread / SPREAD, RADII[0]), RADII[1]), 1)

    def speed(self, unit):
        m = self.walk.get(self.table.get(unit['creature'], {}).get('creature2ModelInfoId'))
        return (m or {}).get('walkLand') or 0

    def body(self, unit):
        """The radius a walk keeps clear of walls: the model's hit radius at the creature's scale, 0.4 to 1.5 m."""
        row = self.table.get(unit['creature']) or {'creature2ModelInfoId': 0, 'modelScale': 1}
        m = self.walk.get(row['creature2ModelInfoId']) or {}
        return min(max((m.get('hitRadius') or 0.5) * (row['modelScale'] or 1), 0.4), 1.5)

    def stands(self, unit):
        """Why this unit stands, or None when it wanders."""
        row, i = self.table.get(unit['creature']), unit['creature']
        k = self.kind(unit)
        if row is None or k is None:
            return 'no evidence of its kind'
        if k[1]['home'] >= MOVED:
            return 'its kind stood'
        if k[0].startswith('race ') and self.mixed(unit['race']):
            return 'as many of its race stood as moved'
        if k[0].startswith('race ') and self.stood(unit):
            return 'its name stood, whatever its race did'
        if k[0] == OURS and self.stood(unit):
            return 'its name stood, whatever its race did'
        if id(unit) in self.squaring:
            return 'a staged fight'
        if id(unit) in self.ringed:
            return 'one of a ring round an enemy'
        if id(unit) in self.company:
            return 'beside someone who gives or takes a quest'
        if around.key(unit) in self.attending:
            return 'at a corpse, a captive or something players use'
        if unit['route']:
            return 'a captured route'
        if k[0].startswith('race ') and self.named[unit['name']] == 1:
            return 'one of a kind (no figures of its own)'
        if k[0] == OURS and self.named[unit['name']] == 1:
            return 'one of a kind (no figures of its own)'
        if self.gives(unit):
            return 'gives or takes a quest'
        if self.sells(unit):
            return 'a vendor'
        if any(row[c] for c in USED) or row['CreationTypeEnum']:
            return 'used or talked to'
        if i in self.asked:
            return 'a quest step talks to it or interacts with it'
        if row['prerequisiteIdVisibility'] or row['prerequisiteIdAnimState']:
            return 'a quest scene'
        if i in self.scripted:
            return 'named by a script'
        if i in self.staged or i in self.moved:
            return 'a rest cycle, an escort or a moved unit'
        if row['creature2ArcheTypeId'] == OBJECT or row['aimYawConstraint']:
            return 'an object or a turret'
        if POSTED.search(unit['name']):
            return 'a guard, soldier, miner or the like'
        if self.held(unit):
            return 'held, kept or hurt'
        if row['flags'] & SWIMMER:
            return 'a swimmer'
        if not self.speed(unit):
            return 'no walking speed'
        return None


def chosen():
    """(rules, [unit that wanders], Counter of the reasons to stand)."""
    table = captured.creatures(COLUMNS)
    units = list(captured.units(table))
    rules, out, why = Rules(table, units, captured.units(table, set(OPEN_WORLDS))), [], collections.Counter()
    for unit in units:
        if unit['world'] not in OPEN_WORLDS:
            why['an instance'] += 1
            continue
        reason = rules.stands(unit)
        why[reason or 'wanders'] += 1
        if reason is None:
            out.append(unit)
    return rules, out, why


if __name__ == '__main__':
    r, units, reasons = chosen()
    for reason, n in reasons.most_common():
        print('%6d  %s' % (n, reason))
    print(sorted(collections.Counter(u['world'] for u in units).items()))
    print(collections.Counter(r.kind(u)[0] for u in units).most_common(60))
    print(collections.Counter(r.radius(u) for u in units).most_common(20))
