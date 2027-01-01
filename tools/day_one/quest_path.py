#!/usr/bin/env python3
"""The 1 to 15 quest path, derived from the game data with the server's own eligibility rules.

Shared by tools/day_one/coverage_matrix.py (the coverage matrix) and tools/day_one/objective_lint.py (the
unreachable-objective lint). It is a library: it prints nothing and writes nothing. Standard library only.

A quest is on the path of a lane (a class of a faction, human) when

  * its level (Quest2 `conLevel`) is 1 to 15 and it has a title (an untitled row is cut or internal content);
  * the character may take it: `BezgelorWorld.Quest.QuestLog.suits?/2` (faction, race, class, minimum level), with the
    level capped at 15, and its Prerequisite entry (`prerequisiteId`) can be met by a character of the lane
    (`BezgelorWorld.Spell.Prerequisite`: level, race, class and faction are tested; a quest state asks for the
    quest to be on the path too; a tradeskill tier asks for a profession the bar does not cover; a condition the
    tool cannot decide offline counts as met);
  * every quest it needs first (`preq_quest0-2`, all of them, or one of them with the `preq_flags` "any" bit,
    `QuestLog.prerequisite_quests_met?/2`) is on the path too;
  * a player can get it: a creature that spawns gives it (`questIdGiven00-24`), a communicator call delivers it,
    an item starts it, or it is a task (type 11), which the client's own zone list shows;
  * it is not a contract, a repeatable (daily or weekly) quest or a tradeskill quest: the bar does not cover them.

The classes and factions are the ones the day-one bot plays. Race is Human for both factions (no Quest2 row names a
race: `preq_race` is 0 in every row). The Faction2 ids are the server's: Exile 167 (Quest2 `questPlayerFactionEnum` 0),
Dominion 166 (1).
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from unit_name_groups import stated_units  # noqa: E402

PRIV = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
QUEST_LOG = os.path.join(ROOT, 'apps', 'bezgelor_world', 'lib', 'bezgelor_world', 'quest', 'quest_log.ex')
PREREQUISITE = os.path.join(ROOT, 'apps', 'bezgelor_world', 'lib', 'bezgelor_world', 'spell', 'prerequisite.ex')
RELATIONS = os.path.join(ROOT, 'apps', 'bezgelor_world', 'lib', 'bezgelor_world', 'quest', 'relations.ex')

MAX_LEVEL = 15
HUMAN = 1
# The class ids of the Class table, in the order the pages list them.
CLASS_IDS = {'warrior': 1, 'engineer': 2, 'esper': 3, 'medic': 4, 'stalker': 5, 'spellslinger': 7}
# faction name -> (Faction2 id, Quest2 questPlayerFactionEnum)
FACTION_IDS = {'Exile': (167, 0), 'Dominion': (166, 1)}
FACTIONS = list(FACTION_IDS)
CLASSES = list(CLASS_IDS)
LANES = [(cls, faction) for faction in FACTIONS for cls in CLASSES]

OBJECTIVE_KEYS = ['objective0', 'objective01', 'objective02', 'objective03', 'objective04', 'objective05']
PREQ_KEYS = ['preq_quest0', 'preq_quest01', 'preq_quest02']
EXCLUSION_KEYS = ['questIdExclusionPreq0', 'questIdExclusionPreq1', 'questIdExclusionPreq2']
CONTRACT_FLAG = 0x80000
# Developer and capture rows no giver hands out (the same pattern as `tools/research/type5_objectives.py`, plus the
# quest-item and reward test rows).
INTERNAL_TITLE = re.compile(r'^(MC\d|GC\d|FX-|zTrack|IMBUEMENT TEST|shafner|\(TEST\)|QTI:|Faction Reputation Reward Test)')
TASK_TYPE = 11

# Prerequisite condition types and comparisons (the client's reading, see prerequisite.ex).
T_LEVEL, T_RACE, T_CLASS, T_QUEST_STATE, T_OTHER, T_TRADESKILL, T_FACTION, T_BASE_FACTION = 1, 2, 3, 6, 11, 19, 243, 250
T_QUEST_OBJECTIVE = 68
EQ, NE, GT, GE, LT, LE = 1, 2, 3, 4, 5, 6
COMPLETED = 3

# Creature groups: types that list creatures, and types that list groups (`Quest.Relations`).
CREATURE_GROUPS = {1, 9}
GROUP_GROUPS = {10, 11}
# A group of this type can stand for other units than it lists (`UnitNameGroups.units/1`).
UNIT_NAME_GROUP = 9
STATED_UNITS = stated_units()


def data_dir():
    return os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(
        os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor', 'data')


def _path(name):
    for d in (data_dir(), PRIV):
        path = os.path.join(d, name)
        if os.path.exists(path):
            return path
    raise SystemExit(f'{name}: not found in {data_dir()} or {PRIV}')


def load(name):
    with open(_path(name), encoding='utf-8') as f:
        d = json.load(f)
    return d if not isinstance(d, dict) or len(d) != 1 else next(iter(d.values()))


SCRIPT_SPAWNS = re.compile(r'(BezgelorWorld\.Scripts\.[\w.]+) spawns ')


def script_spawned():
    """(creature id, quest id) -> the map script that spawns the creature for the quest: the `unplaced` units of
    `designed_spawns.json` whose reason is that script (`SCRIPT_SPAWNED` in tools/designed_spawns/generate.py)."""
    with open(_path('designed_spawns.json'), encoding='utf-8') as f:
        said = [(u, SCRIPT_SPAWNS.match(u['reason'])) for u in json.load(f)['unplaced']]
    return {(u['creature_id'], u['quest_id']): m.group(1) for u, m in said if m}


def creature_rows():
    """Every Creature2 row (creatures_part*.json, the same files `type5_objectives.py` reads)."""
    parts = sorted(glob.glob(os.path.join(data_dir(), 'creatures_part*.json'))) or \
        sorted(glob.glob(os.path.join(PRIV, 'creatures_part*.json')))
    for p in parts:
        with open(p, encoding='utf-8') as f:
            yield from json.load(f)['creature2']


def compare(comparison, actual, value):
    if comparison == EQ:
        return actual == value
    if comparison == NE:
        return actual != value
    if comparison == GT:
        return actual > value
    if comparison == GE:
        return actual >= value
    if comparison == LT:
        return actual < value
    if comparison == LE:
        return actual <= value
    return False


def mirror_problems():
    """What the server's source says that this module mirrors; a list of differences (empty when they agree)."""
    out = []
    with open(QUEST_LOG, encoding='utf-8') as f:
        log = f.read()
    for name, value in (('dominion', FACTION_IDS['Dominion'][0]), ('exile', FACTION_IDS['Exile'][0])):
        m = re.search(r'^\s*@' + name + r'\s+(\d+)', log, re.M)
        if not m or int(m.group(1)) != value:
            out.append(f'FACTION_IDS {name} {value} does not mirror quest_log.ex @{name} ({m.group(1) if m else None})')
    # suits?/2 is identity_suits?/2 (faction, race, class) and level_met?/2 (the level).
    m = re.search(r'defp identity_suits\?\(info, ctx\) do(.*?)\n  end', log, re.S)
    body = m.group(1) if m else ''
    m = re.search(r'defp level_met\?\(info, ctx\), do: (.*)', log)
    body += m.group(1) if m else ''
    for needle in ('faction_enum == 0 and faction != @exile -> false', 'faction_enum == 1 and faction != @dominion -> false',
                   'race != 0 and Map.get(ctx, :race) != race -> false', 'class != 0 and Map.get(ctx, :class) != class -> false',
                   'Map.get(ctx, :level, 1) >= Info.field(info, :preq_level)'):
        if needle not in body:
            out.append(f'QuestLog.suits?/2 no longer reads: {needle}')
    with open(PREREQUISITE, encoding='utf-8') as f:
        pre = f.read()
    for name, value in (('equal', EQ), ('not_equal', NE), ('greater', GT), ('greater_or_equal', GE), ('less', LT),
                        ('less_or_equal', LE), ('type_level', T_LEVEL), ('type_race', T_RACE), ('type_class', T_CLASS),
                        ('type_quest_state', T_QUEST_STATE), ('type_other_prerequisite', T_OTHER),
                        ('type_tradeskill_profession', T_TRADESKILL), ('type_base_faction', T_BASE_FACTION),
                        ('type_quest_objective', T_QUEST_OBJECTIVE)):
        m = re.search(r'^\s*@' + name + r'\s+(\d+)', pre, re.M)
        if not m or int(m.group(1)) != value:
            out.append(f'prerequisite.ex @{name} is {m.group(1) if m else None}, this module has {value}')
    with open(RELATIONS, encoding='utf-8') as f:
        rel = f.read()
    for name, value in (('creature_id_groups', CREATURE_GROUPS), ('group_id_groups', GROUP_GROUPS)):
        m = re.search(r'^\s*@' + name + r'\s+\[([^\]]*)\]', rel, re.M)
        found = {int(v) for v in re.findall(r'\d+', m.group(1))} if m else None
        if found != value:
            out.append(f'relations.ex @{name} is {sorted(found or [])}, this module has {sorted(value)}')
    return out


class Game:
    """The tables the path and the lint read, loaded once."""

    def __init__(self):
        self.texts = load('texts.json')
        self.quests = {q['ID']: q for q in load('quests.json')}
        self.objectives = {o['ID']: o for o in load('quest_objectives.json')}
        self.groups = {g['ID']: g for g in load('TargetGroup.json')}
        self.prerequisites = {p['ID']: p for p in load('prerequisites.json')}
        self.locations = {w['ID']: w for w in load('world_locations.json')}
        self.zones = {z['id']: z for z in load('zones.json')}
        self.spawn_worlds = self._spawn_worlds()
        self.script_spawned = script_spawned()
        self.creature_ids = set()
        self.creature_faction = {}
        self.creature_name = {}
        self.givers = {}
        self.receivers = {}
        for c in creature_rows():
            self.creature_ids.add(c['ID'])
            self.creature_faction[c['ID']] = c.get('factionId')
            self.creature_name[c['ID']] = c.get('localizedTextIdName')
            for i in range(25):
                q = c.get('questIdGiven%02d' % i)
                if q:
                    self.givers.setdefault(q, []).append(c['ID'])
                q = c.get('questIdReceive%02d' % i)
                if q:
                    self.receivers.setdefault(q, []).append(c['ID'])
        self.calls = set()
        for row in load('CommunicatorMessages.json'):
            for k in ('quest00', 'quest01', 'quest02', 'questIdDelivered'):
                if row.get(k):
                    self.calls.add(row[k])
        self.items = {}
        for row in load('Item2QuestActivation.json'):
            if row.get('quest2IdActivation'):
                self.items.setdefault(row['quest2IdActivation'], []).append(row['ID'])
        self.avail = {}

    def text(self, text_id):
        return self.texts.get(str(text_id), '') if text_id else ''

    def title(self, qid):
        return self.text(self.quests[qid]['localizedTextIdTitle']).strip()

    # -- spawns --------------------------------------------------------------------------------------------

    def _spawn_worlds(self):
        """creature id -> the worlds it stands in: the captured spawns, the object spawns the zone makes into units,
        the designed spawns and the instance definitions (`Zone.Creatures.world_spawn_defs/1`)."""
        out = {}
        self.spawn_factions = {}
        unit_objects = {5, 8, 12, 14, 19}

        def add(spawn, world):
            out.setdefault(spawn['creature_id'], set()).add(world)
            if spawn.get('faction1') is not None:
                self.spawn_factions.setdefault(spawn['creature_id'], set()).add(spawn['faction1'])

        with open(_path('creature_spawns.json'), encoding='utf-8') as f:
            for z in json.load(f)['zone_spawns']:
                for s in z['creature_spawns']:
                    add(s, z['world_id'])
                for s in z.get('object_spawns', []):
                    if s.get('entity_type') in unit_objects:
                        add(s, z['world_id'])
        # designed_scenery.json has the same entry shape and is loaded with designed_spawns.json
        # (`BezgelorWorld.DesignedSpawns`), so a unit placed only there stands in the world too.
        for name in ('designed_spawns.json', 'designed_scenery.json'):
            with open(_path(name), encoding='utf-8') as f:
                for s in json.load(f)['spawns']:
                    add(s, s['world_id'])
        for p in sorted(glob.glob(os.path.join(PRIV, 'instances', '*.json'))):
            with open(p, encoding='utf-8') as f:
                inst = json.load(f)
            for s in inst.get('spawns') or []:
                ids = s.get('creature_id')
                for cid in (ids.values() if isinstance(ids, dict) else [ids]):
                    if isinstance(cid, int):
                        out.setdefault(cid, set()).add(inst['world_id'])
        return out

    # -- groups --------------------------------------------------------------------------------------------

    def group_creatures(self, gid, depth=0):
        """The creature ids a TargetGroup stands for, through groups of groups (`Paths.target_group_creatures/1`): what it
        lists, or for some groups of type 9 the units the server counts in their place (`BezgelorData.UnitNameGroups`)."""
        g = self.groups.get(gid)
        if not gid or g is None or depth > 4:
            return []
        if g['type'] == UNIT_NAME_GROUP and gid in STATED_UNITS:
            return list(STATED_UNITS[gid])
        members = [g['data%d' % i] for i in range(7) if g.get('data%d' % i, 0) > 0]
        if g['type'] in CREATURE_GROUPS:
            return members
        if g['type'] in GROUP_GROUPS:
            out = []
            for m in members:
                out.extend(self.group_creatures(m, depth + 1))
            return out
        return []

    # -- eligibility ---------------------------------------------------------------------------------------

    def suits(self, q, lane):
        """`QuestLog.suits?/2` for a lane's character, at the level cap."""
        cls, faction = lane
        fid, enum = FACTION_IDS[faction]
        if q['questPlayerFactionEnum'] in (0, 1) and q['questPlayerFactionEnum'] != enum:
            return False
        if q['preq_race'] != 0 and q['preq_race'] != HUMAN:
            return False
        if q['preq_class'] != 0 and q['preq_class'] != CLASS_IDS[cls]:
            return False
        return q['preq_level'] <= MAX_LEVEL

    def obtainable(self, qid):
        """How a player gets the quest: 'creature N' (a giver that spawns), 'call', 'item', 'task'; None when nobody can."""
        for cid in sorted(self.givers.get(qid, [])):
            if self.spawn_worlds.get(cid):
                return 'creature %d' % cid
        if qid in self.calls:
            return 'call'
        if qid in self.items:
            return 'item'
        if self.quests[qid]['type'] == TASK_TYPE:
            return 'task'
        return None

    def out_of_bar(self, q):
        """Why the bar does not cover a quest, or None: a developer row, a contract or a repeatable quest."""
        if INTERNAL_TITLE.match(self.title(q['ID'])):
            return 'internal'
        if q['flags'] & CONTRACT_FLAG:
            return 'contract'
        if q['questRepeatPeriodEnum']:
            return 'repeatable'
        return None

    def entry_text(self, pid):
        """The conditions of a Prerequisite entry, for evidence: 'Level < 3; QuestState == 5 3'."""
        e = self.prerequisites.get(pid)
        if e is None:
            return 'entry %d is not in `prerequisites.json`' % pid
        names = {T_LEVEL: 'Level', T_RACE: 'Race', T_CLASS: 'Class', T_QUEST_STATE: 'QuestState', T_OTHER: 'OtherPrerequisite',
                 T_TRADESKILL: 'Tradeskill', T_FACTION: 'Faction', T_BASE_FACTION: 'Faction', T_QUEST_OBJECTIVE: 'QuestObjective'}
        ops = {EQ: '==', NE: '!=', GT: '>', GE: '>=', LT: '<', LE: '<='}
        parts = []
        for i in range(3):
            t = e['prerequisiteTypeId%d' % i]
            if t:
                parts.append('%s %s %s (object %d)' % (names.get(t, 'type %d' % t), ops.get(e['prerequisiteComparisonId%d' % i], '?'),
                                                    e['value%d' % i], e['objectId%d' % i]))
        return (' or ' if e['flags'] & 1 else ' and ').join(parts)

    def lane_specific(self, pid):
        """Does the entry ask for a tradeskill or a race? Such a quest is not meant for the lanes' Human characters."""
        e = self.prerequisites.get(pid)
        return bool(e) and any(e['prerequisiteTypeId%d' % i] in (T_TRADESKILL, T_RACE) for i in range(3))

    def entry_met(self, pid, lane, avail, depth=0):
        """Can a character of the lane (level 1 to 15) meet Prerequisite entry `pid`, given the quests available?"""
        if not pid:
            return True
        e = self.prerequisites.get(pid)
        if e is None or depth > 3:
            return False
        cls, faction = lane
        conditions = [(e['prerequisiteTypeId%d' % i], e['prerequisiteComparisonId%d' % i], e['objectId%d' % i],
                       e['value%d' % i]) for i in range(3) if e['prerequisiteTypeId%d' % i]]
        if not conditions:
            return True

        def met(level):
            results = [self._condition(c, lane, level, avail, depth) for c in conditions]
            return any(results) if e['flags'] & 1 else all(results)

        return any(met(level) for level in range(1, MAX_LEVEL + 1))

    def _condition(self, condition, lane, level, avail, depth):
        t, cmp, obj, val = condition
        cls, faction = lane
        if t == T_LEVEL:
            return compare(cmp, level, val)
        if t == T_RACE and cmp in (EQ, NE):
            return compare(cmp, HUMAN, val)
        if t == T_CLASS and cmp in (EQ, NE):
            return compare(cmp, CLASS_IDS[cls], val)
        if t in (T_FACTION, T_BASE_FACTION):
            return compare(cmp, FACTION_IDS[faction][0], val)
        if t == T_TRADESKILL:
            return False
        if t == T_QUEST_STATE:
            if (cmp, val) == (EQ, COMPLETED) or (cmp, val) == (NE, 0):
                return obj in avail
            return True
        if t == T_QUEST_OBJECTIVE and cmp == EQ:
            return obj in avail
        if t == T_OTHER:
            if cmp == NE:
                return True
            return self.entry_met(obj, lane, avail, depth + 1)
        return True

    def availability(self, lane):
        """The set of quests a character of the lane can take and finish on the way to level 15 (least fixed point:
        a quest joins once every quest it needs has joined)."""
        if lane in self.avail:
            return self.avail[lane]
        base = set()
        for qid, q in self.quests.items():
            if not self.title(qid) or not self.suits(q, lane) or self.out_of_bar(q) or self.obtainable(qid) is None:
                continue
            base.add(qid)
        avail = set()
        changed = True
        while changed:
            changed = False
            for qid in sorted(base - avail):
                q = self.quests[qid]
                needs = [q[k] for k in PREQ_KEYS if q[k]]
                needs = [n for n in needs if n in self.quests]
                if needs:
                    done = [n in avail for n in needs]
                    if not (any(done) if q['preq_flags'] & 1 else all(done)):
                        continue
                if not self.entry_met(q['prerequisiteId'], lane, avail):
                    continue
                avail.add(qid)
                changed = True
        self.avail[lane] = avail
        return avail

    def path(self, lane):
        """The quest ids of level 1 to 15 on the lane's path, ascending."""
        return sorted(qid for qid in self.availability(lane) if 1 <= self.quests[qid]['conLevel'] <= MAX_LEVEL)

    def exclusions(self, qid):
        return sorted({self.quests[qid][k] for k in EXCLUSION_KEYS if self.quests[qid][k]})

    def why_not(self, qid, lane):
        """Why a quest of level 1 to 15 is not on the lane's path: 'other faction', 'other class', 'level', 'untitled',
        'contract', 'repeatable', 'no giver', 'needs <id>' (a quest it needs is not on the path) or 'prerequisite'."""
        q = self.quests[qid]
        cls, faction = lane
        if not self.title(qid):
            return 'untitled'
        if q['questPlayerFactionEnum'] in (0, 1) and q['questPlayerFactionEnum'] != FACTION_IDS[faction][1]:
            return 'other faction'
        if q['preq_class'] not in (0, CLASS_IDS[cls]):
            return 'other class'
        if q['preq_level'] > MAX_LEVEL:
            return 'level'
        if self.out_of_bar(q):
            return self.out_of_bar(q)
        if self.obtainable(qid) is None:
            return 'no giver'
        avail = self.availability(lane)
        needs = [q[k] for k in PREQ_KEYS if q[k] and q[k] in self.quests]
        missing = [n for n in needs if n not in avail]
        if needs and (len(missing) == len(needs) if q['preq_flags'] & 1 else bool(missing)):
            return 'needs %d' % missing[0]
        return 'prerequisite' if qid not in avail else None


_GAME = None


def game():
    global _GAME
    if _GAME is None:
        _GAME = Game()
    return _GAME
