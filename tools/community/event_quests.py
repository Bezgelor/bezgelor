"""Which quests name a public event (QuestObjective type 25, CompleteEvent), and how each can be completed.

Shared by `tools/community/fidelity_map.py` and `tools/research/open_world_events.py`. The rule is the server's
(`BezgelorWorld.Quest.ObjectiveRules.event_stand_in?/1`, `paired_event?/1`, `event_runs_for_quest?/1`):

  run       the event has a definition and runs where the quest is done: its world is one of the worlds of the
            quest's map markers and receiver;
  stand-in  the server runs no event for it and the objective has a map marker: being in the marker completes it
            (designed stand-in, docs/design/designed-values.md, Quests). A step with a marker whose fight a script
            runs (BezgelorData.QuestHoldouts and the scripts ObjectiveRules.event_stand_in?/1 names) counts here too;
  paired    no event and no marker: the objective completes with the one before it. A step without a marker whose
            fight a script runs (BezgelorData.QuestHoldouts: "Terminated!", 5696) counts here too;
  instance  the event is defined but belongs to an adventure, dungeon or arena map that the quest is not done in,
            and the objective has a marker: only a run of that instance completes it;
            the quest's players never run that instance for it (`unserved`, issues #343 and #2020): an instance's
            event in a world that is none of the quest's is stood in for by the marker like an event the server
            does not run, at any level (Recognition of Faith names a step of the Crimelords of Whitevale; Dark
            Moodie Magic the Skullcano dungeon), and without a marker it is paired; so with a definition this status is not
            reached. An open-world event of another world (the second flare of Here They Come, Whitevale, names the Iron
            Sentry of Levian Bay) or above the quest's level is unserved too.

Reads only apps/bezgelor_data/priv/data; no network.
"""
import collections
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ground_truth'))
import gt_common as g  # noqa: E402

OPEN_FILES = ('public_event_definitions.json', 'public_event_open_world.json')
INSTANCE_FILES = ('public_event_expeditions.json', 'public_event_pvp.json', 'public_event_dungeons.json')
COMPLETE_EVENT = 25
MARKERS = ('worldLocationsIdIndicator00', 'worldLocationsIdIndicator01', 'worldLocationsIdIndicator02',
           'worldLocationsIdIndicator03')
OBJECTIVES = ('objective0', 'objective01', 'objective02', 'objective03', 'objective04', 'objective05')


def definitions(open_world_file=True):
    """(ids of the events that run in the open world, ids of the instanced events that have a definition)."""
    open_ids, inst_ids = set(), set()
    for name in OPEN_FILES:
        if name == 'public_event_open_world.json' and not open_world_file:
            continue
        try:
            events = g.jload(name)['events']
        except FileNotFoundError:
            continue
        for e in events:
            (inst_ids if e.get('scope') == 'instance' else open_ids).add(e['id'])
    for name in INSTANCE_FILES:
        inst_ids |= {e['id'] for e in g.jload(name)['events']}
    return open_ids, inst_ids


class Tables:
    def __init__(self, quests):
        self.quests = quests
        self.objectives = {o['ID']: o for o in g.jload('quest_objectives.json')['questobjective']}
        self.events = {p['ID']: p for p in g.jload('public_events.json')['publicevent']}
        self.wls = {w['ID']: w for w in g.jload('world_locations.json')['worldlocation2']}

    def event_objectives(self, quest):
        """The quest's CompleteEvent objectives: [(objective row, [marker world ids])]."""
        out = []
        for k in OBJECTIVES:
            o = self.objectives.get(quest.get(k))
            if o and o['type'] == COMPLETE_EVENT and o['data']:
                out.append(o)
        return out

    def quest_worlds(self, quest):
        ids = []
        for k in OBJECTIVES:
            o = self.objectives.get(quest.get(k))
            if o:
                ids += [o.get(m) for m in MARKERS]
        ids.append(quest.get('WorldLocation2IdReceiver'))
        return {self.wls[i]['worldId'] for i in ids if i in self.wls}

    def has_marker(self, o):
        return any(o.get(m) for m in MARKERS)


def unserved(t, quest, pe, worlds, instanced):
    """BezgelorWorld.Quest.ObjectiveRules.unserved?/1: an event of a world that is none of the quest's (at any level,
    #2020), or an open-world event whose table minimum level is above the quest's level (#343)."""
    if worlds and pe['worldId'] not in worlds:
        return True
    if instanced:
        return False
    level = quest.get('conLevel') or 0
    low = pe.get('minPlayerLevel') or 0
    return low > 0 and level < low


def status_of(t, quest, o, open_ids, inst_ids, level_rule=True):
    eid = o['data']
    pe = t.events.get(eid)
    worlds = t.quest_worlds(quest)
    if eid in open_ids:
        if level_rule and pe is not None and unserved(t, quest, pe, worlds, False):
            return 'stand-in' if t.has_marker(o) else 'paired'
        return 'run'
    if eid in inst_ids:
        if level_rule and pe is not None and unserved(t, quest, pe, worlds, True):
            return 'stand-in' if t.has_marker(o) else 'paired'
        if pe is None or not worlds or pe['worldId'] in worlds:
            return 'run'
        return 'instance' if t.has_marker(o) else 'paired'
    return 'stand-in' if t.has_marker(o) else 'paired'


ORDER = ['instance', 'paired', 'stand-in', 'run']  # the worst first


def quest_statuses(quests, open_ids, inst_ids, tables=None, level_rule=True):
    """{quest id: status} for every quest that names an event, the worst of its CompleteEvent objectives."""
    t = tables or Tables(quests)
    out = {}
    for qid, q in quests.items():
        sts = [status_of(t, q, o, open_ids, inst_ids, level_rule) for o in t.event_objectives(q)]
        if sts:
            out[qid] = min(sts, key=ORDER.index)
    return out


def summary(statuses):
    c = collections.Counter(statuses.values())
    return {k: c.get(k, 0) for k in ORDER}
