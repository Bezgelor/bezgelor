#!/usr/bin/env python3
"""The unreachable-objective lint: which objectives of the 1 to 15 quest path a player cannot do, found offline.

    python3 -I tools/day_one/objective_lint.py            # rewrite docs/design/objective-lint.md
    python3 -I tools/day_one/objective_lint.py --check    # fail when the page is stale or a mirrored rule drifts
    python3 -I tools/day_one/objective_lint.py --list     # every finding, one line each

It runs in seconds and needs no server, no database and no bot. For every objective of every quest on the path
(tools/day_one/quest_path.py: level 1 to 15, takeable by some class and faction) it asks whether the server can credit it,
using the server's own rules:

  * which creatures credit an objective: `BezgelorWorld.Quest.ObjectiveRules.unit_matches?/3` (mirrored by `credited/2`);
  * where creatures stand: `creature_spawns.json`, `designed_spawns.json`, `designed_scenery.json` and the instance definitions
    (`BezgelorWorld.Zone.Creatures.world_spawn_defs/1`), or a map script spawns them for the quest (`quest_path.script_spawned`);
  * whether a player can fight a creature: `BezgelorWorld.Faction` (`client_level/3`, `service_npc?/1`);
  * where collected items come from: `BezgelorWorld.Zone.PlayerQuests.quest_drops/2` and `Quest.Info`;
  * which objective types the server implements: the semantic registry (`apps/bezgelor_data/priv/semantics`);
  * who can take a quest: `BezgelorWorld.Quest.QuestLog.suits?/2` and its prerequisites.

Each finding names the quest, the objective, the rule, the evidence (data file and ids) and a severity:

  * blocker: a required objective, or the quest, that no player can complete as the data stands;
  * warning: it can be done, but the place it names is wrong or the data contradicts its own text;
  * note: the same, for an optional or hidden objective, or evidence that needs a person's eye.

The lint reads data and the mirrored rules; where the server has a path the lint does not know (a spell that summons a
creature, a script that spawns one), it reports a finding the server might still serve. The page says so.
"""
import argparse
import json
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import quest_path as qp  # noqa: E402

ROOT = qp.ROOT
DOC = os.path.join(ROOT, 'docs', 'design', 'objective-lint.md')
TRAINING_ROOM = os.path.join(ROOT, 'apps', 'bezgelor_world', 'lib', 'bezgelor_world', 'scripts', 'combat_training_room.ex')
SEMANTICS = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'semantics', 'quest_objectives.json')

HIDDEN, OPTIONAL = 0x08, 0x20
BLOCKER, WARNING, NOTE = 'blocker', 'warning', 'note'
SEVERITIES = [BLOCKER, WARNING, NOTE]

# The dummies of the Combat Training Room, credited by the room's script (@healers and @tankers in combat_training_room.ex).
SCRIPTED_DUMMIES = [70966, 70967, 70968, 70975, 71382, 71386]
# Objective types whose creatures are the objective's kill, talk or activation targets.
KILL_TYPES = {2, 8, 15, 16, 46}
FRIENDLY_LEVEL, NEUTRAL_LEVEL, BELOVED, NEUTRAL = 8, 3, 10, 5
COLLECT_ITEM = 4
ENTER_ZONE = 17

# (key, default severity, title, what it means), in the order the page lists them.
RULES = [
    ('no-spawn', BLOCKER, 'No creature of the objective has a spawn',
     'The objective is credited by creatures (its `data` or TargetGroup), and none of them stands in any world: not in '
     '`creature_spawns.json`, `designed_spawns.json` or an instance definition, and no map script spawns one for the quest. '
     'Nothing can be killed, used or talked to.'),
    ('no-target', BLOCKER, 'The objective names no creature',
     'The objective type is credited by creatures, but its `data` and TargetGroup list none (an empty or missing group), '
     'so no unit can ever advance it.'),
    ('marker-world', WARNING, 'The map marker is in a world where the creatures do not stand',
     'The objective\'s map marker (`worldLocationsIdIndicator00-03`, a WorldLocation2) is in a world where none of its creatures '
     'has a spawn, while they stand in another world. The creatures can be reached, but the arrow, the map and the bots '
     'lead to the wrong world.'),
    ('named-no-spawn', WARNING, 'The creature the text names has no spawn',
     'The objective text names a creature that advances the objective, and that creature has no spawn, while another creature '
     'of the same TargetGroup does. The objective can be done, but not on the unit the player is told to find.'),
    ('zone-split', WARNING, 'Another zone lies inside the place the objective enters',
     'An EnterZone objective asks for a WorldZone (`data`), and the place its text links (a WorldLocation2) has other map '
     'locations inside its radius that carry an unrelated zone. The client reports the zone of the spot a player stands on, so '
     'standing in the place may never report the zone asked for.'),
    ('text-names-other', WARNING, 'The text names a creature the objective does not credit',
     'The objective text names a creature (`$(creature=N)`) that is not among the creatures that advance the objective, and is '
     'not a giver or receiver of the quest. The TargetGroup probably lists the wrong unit.'),
    ('unfightable-target', BLOCKER, 'The objective asks for a kill the player cannot make',
     'Every creature that advances the kill objective is friendly to the player\'s faction, or a neutral quest giver, receiver or '
     'vendor, which the server keeps players from hurting (`Faction.units_hostile?/2`).'),
    ('collect-no-source', BLOCKER, 'Nothing gives the item to collect',
     'A CollectItem objective names an item that no TargetGroup creature that stands in a world, no designed drop, no item the quest '
     'pushes, no quest reward and no vendor gives.'),
    ('type-not-implemented', BLOCKER, 'The server does not implement the objective type',
     'The semantic registry lists no code that credits this objective type, so the objective never advances.'),
    ('no-giver', BLOCKER, 'Nobody can give the quest',
     'No creature that stands in a world gives the quest (`questIdGiven`), no communicator call delivers it, no item starts it and it '
     'is not a task. A character who could otherwise take it never gets it.'),
    ('prerequisite-other-side', BLOCKER, 'The quest needs a quest of another faction or class',
     'A quest the chain needs first cannot be taken by this faction or class, so the quest can never be taken by it, '
     'though its own faction, class and level fit.'),
    ('prerequisite-unmet', BLOCKER, 'The quest\'s prerequisite cannot be met',
     'The quest\'s own Prerequisite entry (or a quest in its chain that cannot be reached) cannot be met by a character of level 15 '
     'or below, so the quest is retired or waits on content outside the path.'),
]
RULE_INFO = {key: (severity, title, text) for key, severity, title, text in RULES}

CREATURE_IN_TEXT = re.compile(r'\$\w?\(creature=(\d+)\)')
LOCATION_IN_TEXT = re.compile(r'Location:(\d+)')
# Kill clusters (type 15) whose units the text names in plain words only: Gorash and Borash of quest 8181.
KILL_CLUSTERS = {15167: (41565, 41572)}


def credited(g, o):
    """The creatures that advance objective `o`, as `ObjectiveRules.unit_matches?/3` reads them, or None when the objective
    type is not credited by creatures. Returns (creature ids, kind) with kind 'direct' or 'group'."""
    t, data, tg = o['type'], o['data'], o['targetGroupIdRewardPane']
    group = g.group_creatures
    if t in (2, 46, 21):
        return {data} if data else set()
    if t in (3, 9, 12):
        out = {data} if data else set()
        if data == 0 or data == tg:
            out |= set(group(tg))
        return out
    if t == 5:
        # `data` is a creature, or a TargetGroup, or a trigger volume (no table holds those: the type-5 audit covers them).
        out = set(group(tg))
        if data in g.creature_ids:
            out.add(data)
        elif data:
            out |= set(group(data))
        return out
    if t in (8, 16, 18, 23, 14):
        return set(group(data))
    if t == 15:
        # A kill cluster (BezgelorWorld.Quest.KillClusters): `data` is no creature.
        named = {int(c) for key in ('localizedTextIdFull', 'localizedTextIdShort') if o.get(key)
                 for c in CREATURE_IN_TEXT.findall(g.text(o[key]))}
        return (set(group(tg)) & named) or set(group(tg)) or named or set(KILL_CLUSTERS.get(o['ID'], ()))
    if t == 10:
        out = ({data} if data else set()) | set(group(data))
        if data == 0:
            out |= set(group(tg))
        return out
    if t in (28, 32):
        return set(group(tg))
    return None


def markers(o):
    return [o['worldLocationsIdIndicator0%d' % i] for i in range(4) if o['worldLocationsIdIndicator0%d' % i]]


def severity_for(o, default):
    """An optional or hidden objective does not hold the quest back: its findings are notes."""
    if default == BLOCKER and o['flags'] & (OPTIONAL | HIDDEN):
        return NOTE
    return default


def zone_chain(g, zone_id):
    out = []
    while zone_id and zone_id not in out and zone_id in g.zones:
        out.append(zone_id)
        zone_id = g.zones[zone_id].get('parent_zone_id')
    return out


def ids(values, limit=8):
    values = sorted(values)
    more = '' if len(values) <= limit else ' and %d more' % (len(values) - limit)
    return ', '.join(str(v) for v in values[:limit]) + more


class Faction:
    """The client's faction levels of a unit towards a player faction (`BezgelorWorld.Faction.client_level/3`, no reputation)."""

    def __init__(self):
        self.parent = {f['ID']: f['faction2IdParent'] for f in qp.load('Faction2.json')}
        self.rows = {}
        for r in qp.load('Faction2Relationship.json'):
            self.rows.setdefault(r['factionId0'], []).append((r['factionId1'], r['factionLevel']))

    def ancestors(self, faction):
        out = []
        while faction and faction not in out:
            out.append(faction)
            faction = self.parent.get(faction, 0)
        return out

    def level(self, own, target):
        for t in self.ancestors(target):
            for o in self.ancestors(own):
                for related, level in self.rows.get(o, []):
                    if related == t:
                        return level
        return BELOVED if own == target else NEUTRAL


class Lint:
    def __init__(self, g=None):
        self.g = g or qp.game()
        self.faction = Faction()
        with open(SEMANTICS, encoding='utf-8') as f:
            self.registry = json.load(f)['values']
        self.vendor_items = set()
        with open(qp._path('vendor_stock.json'), encoding='utf-8') as f:
            vendors = json.load(f)['vendor_stock']
        for v in vendors:
            self.vendor_items.update(i['item_id'] for i in v.get('items', []))
        self.reward_items = {}
        for r in qp.load('quest_rewards.json'):
            if r['quest2RewardTypeId'] == 1:
                self.reward_items.setdefault(r['objectId'], set()).add(r['quest2Id'])
        self.service = {c for cs in self.g.givers.values() for c in cs} | {c for cs in self.g.receivers.values() for c in cs}
        self.service |= {v['creature_id'] for v in qp.load('npc_vendors.json')}
        with open(qp._path('designed_collect_drops.json'), encoding='utf-8') as f:
            self.designed_drops = {(d['quest_id'], d['objective_id']): d['creature_ids'] for d in json.load(f)['drops']}
        with open(qp._path('escort_routes.json'), encoding='utf-8') as f:
            self.watch_routes = {(r['quest_id'], r['objective_id']): r for r in json.load(f)['escort_routes']
                                 if r['kind'] == 'watch' and (r.get('spline_ids') or r.get('points'))}
        self.by_world = {}
        for w in self.g.locations.values():
            self.by_world.setdefault(w['worldId'], []).append(w)
        self.findings = []

    def add(self, rule, qid, objective, evidence, severity=None):
        g = self.g
        o = g.objectives.get(objective) if objective else None
        sev = severity or RULE_INFO[rule][0]
        if o is not None and severity is None:
            sev = severity_for(o, sev)
        self.findings.append({'rule': rule, 'severity': sev, 'quest': qid, 'title': g.title(qid), 'objective': objective,
                              'evidence': evidence})

    def spawns(self, creatures):
        """The creatures of the set that stand somewhere, and the worlds they stand in."""
        standing = {c for c in creatures if self.g.spawn_worlds.get(c)}
        worlds = set()
        for c in standing:
            worlds |= self.g.spawn_worlds[c]
        return standing, worlds

    def script_brings(self, qid, creatures):
        """The creatures of the set that a map script spawns for the quest."""
        return {c for c in creatures if (c, qid) in self.g.script_spawned}

    # -- the rules, per objective ------------------------------------------------------------------------------------

    def objective(self, qid, o):
        g = self.g
        creatures = credited(g, o)
        t = o['type']
        if creatures is not None:
            if not creatures:
                # A type-5 `data` that is no creature and no group is a trigger volume: the type-5 audit covers it.
                if (o['data'] or o['targetGroupIdRewardPane']) and not (t == 5 and not o['targetGroupIdRewardPane']):
                    self.add('no-target', qid, o['ID'], 'objective type %d, `data` %d, TargetGroup %d: `TargetGroup.json` lists no '
                             'creature for either (%s)' % (t, o['data'], o['targetGroupIdRewardPane'], self._why_empty(o)))
                return
            standing, worlds = self.spawns(creatures)
            # The watch script spawns its actor for this objective, not as world scenery.
            watch = self.watch_routes.get((qid, o['ID']))
            if watch and watch['creature_id'] in creatures:
                standing.add(watch['creature_id'])
                worlds.add(watch['world_id'])
            if not standing and self.script_brings(qid, creatures):
                # The script places it when its moment comes, with the faction it fights in: no spawn row tells either.
                pass
            elif not standing:
                absent = [c for c in sorted(creatures) if c not in g.creature_ids]
                self.add('no-spawn', qid, o['ID'], 'creatures %s: no spawn in `creature_spawns.json`, `designed_spawns.json` or '
                         'the instance definitions%s' % (ids(creatures), '; %s not in the Creature2 table' % ids(absent)
                                                           if absent else ''))
            else:
                self.marker_world(qid, o, standing, worlds)
                if t in KILL_TYPES:
                    self.unfightable(qid, o, standing)
            self.text_names_other(qid, o, creatures)
        if t == COLLECT_ITEM:
            self.collect(qid, o)
        if t == ENTER_ZONE:
            self.zone_split(qid, o)
        self.implemented(qid, o)

    def _why_empty(self, o):
        g = self.g
        bits = []
        for label, gid in (('data', o['data']), ('TargetGroup', o['targetGroupIdRewardPane'])):
            if gid:
                grp = g.groups.get(gid)
                bits.append('%s %d is %s' % (label, gid, 'not in `TargetGroup.json`' if grp is None else
                                              'a group of type %d with no creature' % grp['type']))
        return '; '.join(bits)

    def marker_world(self, qid, o, standing, worlds):
        g = self.g
        places = [(m, g.locations[m]['worldId']) for m in markers(o) if m in g.locations]
        if not places:
            return
        marker_worlds = {w for _, w in places}
        if marker_worlds & worlds:
            return
        self.add('marker-world', qid, o['ID'], 'marker %s in world %s (`world_locations.json`); creatures %s stand in world %s '
                 '(`creature_spawns.json`, `designed_spawns.json`)' % (
                     ids(m for m, _ in places), ids(marker_worlds), ids(standing), ids(worlds)))

    def text_names_other(self, qid, o, creatures):
        g = self.g
        q = g.quests[qid]
        named = set()
        for key in ('localizedTextIdFull', 'localizedTextIdShort'):
            named |= {int(c) for c in CREATURE_IN_TEXT.findall(g.text(o[key]))}
        if named & creatures:
            standing, _ = self.spawns(creatures)
            lacking = sorted((named & creatures) - standing - self.script_brings(qid, creatures))
            if lacking and standing:
                self.add('named-no-spawn', qid, o['ID'], 'text names creature %s, which has no spawn in `creature_spawns.json` or '
                         '`designed_spawns.json`; %s do (of the %d the objective credits)' % (
                             ids(lacking), ids(standing), len(creatures)))
            return
        if not named:
            return
        names = {g.creature_name.get(c) for c in creatures} - {None, 0}
        # Two creature rows of one character (a placeholder and its quest variant) carry two name text ids with the same
        # string: the name the text shows is the name of a credited creature.
        shown = {g.text(n).strip() for n in names} - {''}
        if all(g.creature_name.get(c) in names or g.text(g.creature_name.get(c)).strip() in shown for c in named):
            return
        involved = set(g.givers.get(qid, [])) | set(g.receivers.get(qid, []))
        if named & involved or not named & set(g.creature_ids):
            return
        source = 'TargetGroup %d' % o['targetGroupIdRewardPane'] if o['targetGroupIdRewardPane'] else 'data %d' % o['data']
        dummies = ' (all are Combat Training Room dummies, credited by the room\'s script)' if \
            creatures <= set(SCRIPTED_DUMMIES) and named <= set(SCRIPTED_DUMMIES) else ''
        self.add('text-names-other', qid, o['ID'], 'text names creature %s; %s credits %s%s' % (
            ids(named), source, ids(creatures), dummies))

    def unfightable(self, qid, o, standing):
        g = self.g
        q = g.quests[qid]
        sides = [f for f in qp.FACTIONS if q['questPlayerFactionEnum'] in (2, qp.FACTION_IDS[f][1])]
        reasons = {}
        for faction in sides:
            fid = qp.FACTION_IDS[faction][0]
            blocked = []
            for c in sorted(standing):
                spawn_factions = g.spawn_factions.get(c) or ({g.creature_faction.get(c)} - {None})
                levels = [self.faction.level(fid, f) for f in spawn_factions if f]
                if not levels:
                    break
                if all(l >= FRIENDLY_LEVEL for l in levels):
                    blocked.append((c, 'friendly'))
                elif all(l >= NEUTRAL_LEVEL for l in levels) and c in self.service:
                    blocked.append((c, 'neutral service NPC'))
                else:
                    break
            else:
                reasons[faction] = blocked
        if reasons:
            parts = ['%s: %s' % (f, ', '.join('%d %s' % b for b in bs)) for f, bs in sorted(reasons.items())]
            self.add('unfightable-target', qid, o['ID'], 'player cannot hurt any credited creature (%s); `Faction2.json`, '
                     '`Faction2Relationship.json`, spawn `faction1`' % '; '.join(parts))

    def collect(self, qid, o):
        g = self.g
        item, tg = o['data'], o['targetGroupIdRewardPane']
        if not item:
            return
        q = g.quests[qid]
        if tg:
            members = set(g.group_creatures(tg))
            if self.spawns(members)[0]:
                return
        drops = self.designed_drops.get((qid, o['ID']))
        if drops and self.spawns(set(drops))[0]:
            return
        if item in [q['pushed_itemId%d' % i] if i == 0 else q['pushed_itemId0%d' % i] for i in range(6)]:
            return
        if item in self.reward_items or item in self.vendor_items:
            return
        self.add('collect-no-source', qid, o['ID'], 'item %d: %s; no designed drop with a spawn (`designed_collect_drops.json`), '
                 'not pushed on accept, no quest reward, no vendor' % (
                     item, ('TargetGroup %d lists %s, none standing in a world' % (tg, ids(members)) if tg and members
                            else 'TargetGroup %d is empty' % tg if tg else 'no TargetGroup')))

    def zone_split(self, qid, o):
        g = self.g
        zone = o['data']
        if zone not in g.zones:
            return
        places = []
        for key in ('localizedTextIdFull', 'localizedTextIdShort'):
            for loc in LOCATION_IN_TEXT.findall(g.text(o[key])):
                w = g.locations.get(int(loc))
                if w is not None and w['worldZoneId'] == zone and w not in places:
                    places.append(w)
        family = set(zone_chain(g, zone))
        for place in places:
            radius = max(place['radius'], 1.0)
            odd = []
            for w in self.by_world.get(place['worldId'], []):
                z = w['worldZoneId']
                if not z or z == zone or z in family or zone in zone_chain(g, z):
                    continue
                d = math.dist((w['position0'], w['position1'], w['position2']),
                              (place['position0'], place['position1'], place['position2']))
                if d <= radius:
                    odd.append((w['ID'], z, d))
            if odd:
                odd.sort(key=lambda x: x[2])
                self.add('zone-split', qid, o['ID'], 'EnterZone `data` is zone %d (`zones.json`); its place WorldLocation2 %d '
                         '(radius %g, zone %d) holds %s (`world_locations.json`)' % (
                             zone, place['ID'], place['radius'], zone, ', '.join(
                                 'WorldLocation2 %d of zone %d, %.1f m from the centre' % x for x in odd[:3])))
                return

    def implemented(self, qid, o):
        t = o['type']
        entry = self.registry.get(str(t))
        if entry is not None and entry.get('consumers'):
            return
        name = entry['name'] if entry else 'unknown'
        self.add('type-not-implemented', qid, o['ID'], 'type %d (%s): `semantics/quest_objectives.json` lists no consumer' % (t, name))

    # -- the rules, per quest ----------------------------------------------------------------------------------------

    def quest(self, qid):
        g = self.g
        q = g.quests[qid]
        giver = g.obtainable(qid)
        taker = [l for l in qp.LANES if g.suits(q, l)]
        if not taker or not g.title(qid) or g.out_of_bar(q):
            return
        if giver is None:
            creatures = g.givers.get(qid, [])
            why = ('creature %s give it but none stands in a world' % ids(creatures) if creatures
                   else 'no creature has it in `questIdGiven`')
            self.add('no-giver', qid, None, '%s; no communicator call (`CommunicatorMessages.json`) and no item '
                     '(`Item2QuestActivation.json`) delivers it' % why)
            return
        avail = {l for l in taker if qid in g.availability(l)}
        for faction in qp.FACTIONS:
            lanes = [l for l in taker if l[1] == faction]
            lost = [l for l in lanes if l not in avail]
            if not lost or len(lost) < len(lanes):
                continue
            chain = self.root_cause(qid, lost[0])
            if chain is None:
                continue
            kind, ids_, detail = chain
            who = '%s (%s)' % (faction, 'all classes' if len(lost) == 6 else ', '.join(qp.CLASSES[qp.CLASSES.index(l[0])] for l in lost))
            rule = 'prerequisite-other-side' if kind == 'other' else 'prerequisite-unmet'
            self.add(rule, qid, None, '%s: %s' % (who, detail))

    def root_cause(self, qid, lane, seen=None):
        """Why a takeable quest is not on the lane's path: (kind, chain, text), kind 'other' when a quest of another side is
        in the chain."""
        g = self.g
        seen = seen or []
        if qid in seen:
            return None
        q = g.quests[qid]
        needs = [q[k] for k in qp.PREQ_KEYS if q[k] and q[k] in g.quests]
        avail = g.availability(lane)
        anyflag = q['preq_flags'] & 1
        bad = [n for n in needs if n not in avail]
        if needs and (len(bad) == len(needs) if anyflag else bad):
            n = bad[0]
            nq = g.quests[n]
            reason = g.why_not(n, lane)
            if reason in ('other faction', 'other class'):
                return ('other', seen + [qid, n], 'needs quest %d "%s" (`preq_quest`), which is for %s (%s)' % (
                    n, g.title(n), 'the other faction' if reason == 'other faction' else 'another class', 'Quest2 `questPlayerFactionEnum` %d, '
                    '`preq_class` %d' % (nq['questPlayerFactionEnum'], nq['preq_class'])))
            if reason is None or reason.startswith(('needs', 'prerequisite')):
                deeper = self.root_cause(n, lane, seen + [qid])
                if deeper is None:
                    return None
                return (deeper[0], deeper[1], 'needs quest %d "%s", which %s' % (n, g.title(n), deeper[2]))
            return ('unmet', seen + [qid, n], 'needs quest %d "%s" (`preq_quest`), which %s' % (
                n, g.title(n), {'no giver': 'nobody can give', 'level': 'needs a level above 15', 'untitled': 'has no title (cut content)',
                                'repeatable': 'is a repeatable quest', 'contract': 'is a contract'}.get(reason, 'cannot be taken (%s)' % reason)))
        if q['prerequisiteId'] and not g.entry_met(q['prerequisiteId'], lane, avail):
            if g.lane_specific(q['prerequisiteId']):
                return None
            return ('unmet', seen + [qid], 'Prerequisite entry %d cannot be met at level 15 or below (`prerequisites.json`: %s)' % (
                q['prerequisiteId'], g.entry_text(q['prerequisiteId'])))
        return None

    def run(self):
        g = self.g
        scope = sorted({qid for l in qp.LANES for qid in g.path(l)})
        for qid in scope:
            q = g.quests[qid]
            for key in qp.OBJECTIVE_KEYS:
                oid = q[key]
                if oid and oid in g.objectives:
                    self.objective(qid, g.objectives[oid])
        for qid in sorted(g.quests):
            q = g.quests[qid]
            if 1 <= q['conLevel'] <= qp.MAX_LEVEL:
                self.quest(qid)
        order = {key: i for i, (key, *_rest) in enumerate(RULES)}
        self.findings.sort(key=lambda f: (order[f['rule']], f['quest'], f['objective'] or 0))
        return self.findings


def mirror_problems():
    out = qp.mirror_problems()
    with open(TRAINING_ROOM, encoding='utf-8') as f:
        lists = re.findall(r'^\s*@(?:healers|tankers)\s+\[([^\]]*)\]', f.read(), re.M)
    found = [int(v.replace('_', '')) for ids in lists for v in re.findall(r'[\d_]+', ids)]
    if found != SCRIPTED_DUMMIES:
        out.append('SCRIPTED_DUMMIES %s does not mirror combat_training_room.ex @healers and @tankers %s' % (SCRIPTED_DUMMIES, found))
    return out


def cell(text, width=260):
    text = (text or '').replace('|', '/').replace('\n', ' ').strip()
    return text if len(text) <= width else text[:width - 1] + '...'


def render(findings, scope):
    by_rule = {key: [f for f in findings if f['rule'] == key] for key, *_ in RULES}
    lines = ['# Unreachable-objective lint', '']
    lines += [
        'Every objective on the 1 to 15 quest path, checked offline against the data and the rules the server applies, to find '
        'the ones a player cannot do before any test run reaches them. The page is generated by '
        '`tools/day_one/objective_lint.py`; `--check` fails when it is stale. The [coverage matrix](../community/coverage-matrix.md) '
        'shows which quests the test runs have completed.',
        '',
        '## Scope and method', '',
        f'{scope["quests"]} quests of level 1 to 15 that some class and faction can take ({scope["objectives"]} objectives; '
        'the path is derived by `tools/day_one/quest_path.py` from `quests.json`, `prerequisites.json` and the creature, spawn '
        'and communicator tables). The lint mirrors, and checks against the server source, the rules that decide which creature '
        'advances an objective, whether a player can fight a creature, where an item can come from and which objective types '
        'have code.',
        '',
        'A finding says what the data shows, not that the quest is broken in play. The server has paths the lint does not '
        'follow: a spell that summons a creature, a script that spawns one, a public event that runs. A `no-spawn` finding on '
        'a creature such a path creates is a false positive; the evidence names the ids so each can be checked.',
        '',
        'Severities: **blocker** is a required objective, or a quest, that no player can complete as the data stands; **warning** '
        'is one that can be done but whose place is wrong or whose data contradicts its text; **note** is the same for an optional '
        'or hidden objective.',
        '',
        '## Summary by rule', '',
        '| Rule | Severity | Findings | Quests | What it finds |', '|---|---|---:|---:|---|',
    ]
    for key, severity, title, _ in RULES:
        fs = by_rule[key]
        sev = ', '.join('%d %s' % (sum(1 for f in fs if f['severity'] == s), s) for s in SEVERITIES if any(f['severity'] == s for f in fs))
        lines.append(f'| `{key}` | {sev or severity} | {len(fs)} | {len({f["quest"] for f in fs})} | {title} |')
    lines.append(f'| **Total** | | {len(findings)} | {len({f["quest"] for f in findings})} | |')
    lines.append('')
    for key, severity, title, text in RULES:
        fs = by_rule[key]
        lines += [f'## `{key}`: {title}', '', text, '']
        if not fs:
            lines += ['No findings.', '']
            continue
        lines += ['| Quest | Objective | Severity | Evidence |', '|---|---:|---|---|']
        for f in fs:
            lines.append(f'| {f["quest"]} {cell(f["title"], 60)} | {f["objective"] or "-"} | {f["severity"]} | {cell(f["evidence"])} |')
        lines.append('')
    return '\n'.join(lines)


def generate():
    lint = Lint()
    findings = lint.run()
    g = lint.g
    scope_q = sorted({qid for l in qp.LANES for qid in g.path(l)})
    n_obj = sum(1 for qid in scope_q for k in qp.OBJECTIVE_KEYS if g.quests[qid][k] in g.objectives)
    return findings, render(findings, {'quests': len(scope_q), 'objectives': n_obj})


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--check', action='store_true', help='fail when the page is stale or a mirrored rule drifts from the server')
    ap.add_argument('--list', action='store_true', help='print every finding')
    args = ap.parse_args()
    problems = mirror_problems()
    if problems:
        sys.exit('\n'.join(problems))
    findings, page = generate()
    if args.list:
        for f in findings:
            print(f['rule'], f['severity'], f['quest'], f['objective'], '|', f['title'][:30], '|', f['evidence'])
        return
    if args.check:
        current = open(DOC, encoding='utf-8').read() if os.path.exists(DOC) else None
        if current != page:
            sys.exit('%s is stale: run python3 -I tools/day_one/objective_lint.py' % os.path.relpath(DOC, ROOT))
        print('%s is current (%d findings); the mirrored rules agree with the server' % (os.path.relpath(DOC, ROOT), len(findings)))
        return
    with open(DOC, 'w', encoding='utf-8') as f:
        f.write(page)
    print('wrote', DOC, '(%d findings)' % len(findings))


if __name__ == '__main__':
    main()
