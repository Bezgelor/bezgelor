#!/usr/bin/env python3
"""Quest steps that move the player: find the ones nothing moves, and derive where they go (bez-8ta3).

A teleporter step is a quest objective whose text (with its creature links spelled out) says to use, take,
enter, ride, launch, go through or activate a teleporter, transporter, portal, teleport pad or transport ship.
A step is covered when something in the server already moves the player there:

  * an Eldan teleporter (`eldan_teleporters.json`) whose pad stands within 30 units of one of the
    objective's places (those a `replace` record of `designed_quest_areas.json` gives it, else its map markers
    and its QuestDirection's markers, but not the direction's entry for
    "anywhere else", zone 0, which is the way to the area: a lab's outer door, the quest hub);
  * a unit (captured creature or object spawn, or a designed spawn) within 30 units of those places whose
    Creature2 activate spell has a Teleport-type effect (Teleport, RapidTransport, HousingTeleport,
    HousingEscape) or that is an instance portal (for an EnterZone step, a portal into another world only
    when the zone is in it); or, for an ActivateEntity objective, its own unit; or, for an EnterZone step into an
    instance's world, a portal into that world anywhere in the world the step starts in;
  * a hand-written entry of `objective_teleports.json` (keyed by the objective, or by its unit and quest);
  * a pad the step lights (`lit_door`): a hand-written exit unit for anyone within 30 units of those places, with
    no activate spell, one of whose animation priorities asks for this very objective of this quest (a
    QuestObjective prerequisite). The step moves nobody; the pad it switches on does, when the player walks onto it
    ("Blinding Light": the Exit Teleporter Panel lights the Exit Teleporter 33884).

For a step left uncovered, two rules derive a destination, in order:

  * `next_enter_zone` (derived): the step is credited where the player stands (an EnterArea or an
    ActivateEntity) and the quest's next objective is an EnterZone with a map marker in another world, or more
    than 20 units from the step's first place: the step leads there ("Revealing the Source": "Use the teleporter
    to return to Darkwhisper Enclave", then "Return to Darkwhisper Enclave" at WorldLocation2 26686). A marker a
    few units from where the player already stands is no destination ("Psychic Rescue in Progress": 4-5 m, in a
    zone that does not credit the EnterZone step). The entry is keyed by the objective.
  * `next_direction` (guess): the step activates a unit described as an exit teleporter: it leads into the zone
    the next objective's direction names after the unit's own zone, onto the marker that direction points at
    there. The entry is keyed by the unit, while the quest is in the log. No step needs it now: its one case,
    the Exit Teleporter Panel of "Blinding Light", moves nobody in a retail recording (`lit_door` above).

Anything else is written as unknown (`"to": null` with the reason), which the server skips and the coverage
test (`objective_teleports_coverage_test.exs`) fails on, with the reason, until something moves the player. Steps the server cannot reach or the test
does not judge are under `skipped` (with a reason). Every level is read the same way. `covered` says, for each
covered step, what moves the player; the coverage test checks each claim against the server's own data.

Besides the steps, rule `explorer_door` (derived) writes the Explorer doors of the client's PathExplorerDoorEntrance
table as exit units for anyone, each with its way back (`explorer_doors`); it prints, for every row, what it wrote
or why not, and whether it agrees with a hand-written door the table also pairs.

Hand-written entries (no `generated` key) are kept as they are; generated ones are rewritten. Every
generated destination is a designed value (docs/design/designed-values.md, "Objective teleports").

Usage (from the repository root; needs the client tables):

    python3 -I tools/objective_teleports/generate.py [--client-db $XDG_DATA_HOME/bezgelor/client-data/DB]
"""
import argparse
import collections
import glob
import json
import math
import os
import re
import sys

DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/')
sys.path.insert(0, os.path.join(ROOT, 'tools/tbl_extractor'))

# The coverage test uses the same reading (keep the two in step).
# A step's own text that links the place the portal leads to (`Link="Location:N"`), the destination of rule portal_link.
PORTAL_LINK = re.compile(r'Link="Location:(\d+)"')
STEP = re.compile(r"\b(use|take|enter|go through|step onto|step on|ride|launch|activate)\b[^.]{0,40}?"
                  r"\b(teleporters?|transporter|portal|teleport pad|transport ship)\b", re.I)
CREATURE_LINK = re.compile(r'\$m?\(creature=(\d+)\)')
# "Take the Transport Ship in Thayd to Crimson Badlands or Northern Wastes": the capital, then the destinations.
TRANSPORT_STEP = re.compile(r'\bTake the Transport Ship in (Thayd|Illium) to (.+)$')
MARKUP = re.compile(r'<[^>]+>')
NEAR = 30.0
# `next_enter_zone` needs the next step's marker in another world or at least this far from the step's first place.
NEXT_ZONE_MIN = 20.0
# Spell4Effects types that move the caster's target (BezgelorWorld.Spell.Caster).
MOVE_EFFECTS = {0x41, 0x42, 0x6E, 0x7B}
ENTER_AREA, ACTIVATE_ENTITY, ENTER_ZONE = 22, 12, 17
# InstancePortal types the server takes as exits (BezgelorWorld.Instances @portal_exits); Prerequisite QuestState.
PORTAL_EXITS = {2, 3}
QUEST_STATE, QUEST_OBJECTIVE, PATH_MISSION = 6, 68, 67
EXIT_TELEPORTER = re.compile(r'exit teleporter', re.I)

COMMENT = ("Quest steps that move the player where nothing in the client data does (docs/design/designed-values.md, "
           "'Objective teleports'; bez-8ta3). Keyed by an objective (the move happens when the objective completes) or "
           "by an exit unit (`creature`: the move happens when the unit's activation succeeds, only while `quest` is in "
           "the log; one entry per unit and quest, and a unit's entry with `quest` null serves a player with none of its quests; "
           "`used_unit` names the unit a player uses for a step a script credits, for the drill; `used_from` the spot a player stands on to use it where the captures show no floor, for the drill; `pressed` true for a door used only by the client's own click on it, never by walking into it; `challenge` a challenge whose race passes the unit, read when the unit's activation succeeds and not when a player walks into it: the unit then carries nobody while that runs, and arriving by it does not start it). `to` is a WorldLocation2 (`world_location`) or an explicit world, zone, position and yaw "
           "(degrees); `loading_screen` false in `to` cuts to a place near enough to be loaded already; `to: null` is a known gap (`unknown` says why), which the server skips. `derived` says how the "
           "destination was found; `provenance` is derived or guess. Entries without `generated` are hand-written; "
           "tools/objective_teleports/generate.py keeps them and rewrites the rest, `skipped` and `covered` (what moves the player at each covered step, all levels). "
           "objective_teleports_coverage_test.exs checks every teleporter step, at all levels, has a mover.")

# Steps of quests nobody can take, which stay gaps: the reason stands in the entry's `unknown`.
UNRELEASED = ('the quest was never released: no table places its giver, no unit of world 1068 was captured, and the '
              'artist of the zone writes that "the actual Halon Ring zone is unreleased post level-cap content" '
              '(http://www.midnight-illustration.com/wildstar/halonring.html). Nobody can take it')
UNRELEASED_QUESTS = {6273: UNRELEASED, 6483: UNRELEASED}  # Deadman's Landing

SKIPPED = [
    {'world': 1537, 'reason': "The Exile arkship tutorial (Gambler's Ruin): every Arkship CharacterCreation row is "
                              'disabled, players start in the New Player Experience (3460); its own table '
                              '(instances/exile-arkship.json) moves the four steps of its route.'},
    {'world': 1634, 'reason': 'The Dominion arkship tutorial (Destiny): not offered at character creation (every '
                              'Arkship CharacterCreation row is disabled); players start in the New Player Experience.'},
    {'quest': 9527, 'reason': "Pillar Hop: Grimvault (world 1061) content; the quest's conLevel 1 is a placeholder, "
                              'not a level-1 quest.'},
]


# Explorer doors (rule `explorer_door`): how far a door's landing marker may stand from the unit it lands beside.
DOOR_SURFACE_NEAR = 10.0      # the entrance row's surface marker from the surface unit
DOOR_INSIDE_NEAR = 15.0       # the inside landing from the inside (micro) unit
# A row's surface marker that lies on a shut prop with no way on foot: the inside unit lands on the marker named
# here instead, which must also stand within DOOR_SURFACE_NEAR of the surface unit.
# 32391 is on the shut door prop of the Deadrock Prison hatch (inside unit 58899); 16773 is open ground 5.6 m from
# it and 9.1 m from the surface entrance 23183, which is walked into, so the landing must not lie on it.
DOOR_SURFACE_INSTEAD = {32391: 16773}
# The outside landing of a row that names no surface marker, by the row's id, with the same distance check.
# Row 23 (the air vents of Cragshank Passage): 16770 is open ground 5 m from the vent 23182, facing away from it;
# 16771 lies on the vent itself.
DOOR_SURFACE_MISSING = {23: 16770}
NO_UNIT = (0, 0xFFFFFFFF)
OPENS_IN_PLACE = 2            # PathExplorerDoorTypeEnum of a floor or rock the Explorer opens where it is


def explorer_doors(creatures, units, moves, wl, wz, hand, prerequisites):
    """Exit units for the Explorer doors of the client's PathExplorerDoorEntrance table (rule `explorer_door`).

    A row pairs a door's surface entrance (creature2IdSurface) with the unit inside it (creature2IdMicro); its
    PathExplorerDoor names the inside zone (worldZoneIdInsideMicro), and the row names the surface marker
    (worldLocation2IdSurfaceRevealed). Both units' activate spells are Activate only, so nothing moves the player.
    The rule writes the pair, both ways or not at all (no door without its way back):

      * the surface unit lands on the inside zone's exit marker (WorldZone worldLocation2IdExit) when it stands
        within DOOR_INSIDE_NEAR of the inside unit, else on the marker of the inside zone (or a zone inside it)
        nearest the inside unit within that distance;
      * the inside unit lands on the row's surface marker, which must stand within DOOR_SURFACE_NEAR of the surface
        unit (two rows name the wrong one: 38 and 54), or on the marker DOOR_SURFACE_INSTEAD names for it, or, for a
        row without one, on the marker DOOR_SURFACE_MISSING names;
      * each unit has one spawn, both in one world, and the server has a use for it: an activate spell, a prompt
        (`pressable`), or neither, and then the player walks into it (`walked_into`) or presses it on the
        Explorer's mission (`mission_press`);
      * the entrance is not a floor or a rock that opens in place (PathExplorerDoorTypeEnum 2,
        BezgelorWorld.Scripts.ExplorerSurfaceDoors);
      * neither unit moves the player already, and neither has a hand-written entry (the hand entry stays, and the
        rule's answer for it is reported beside it: the Whitevale Geyser, 24927 / 24928, is one).

    No quest gate. Returns (entries, report lines)."""
    doors = {r['ID']: r for r in load('PathExplorerDoor.json')}
    spots = collections.defaultdict(list)
    for w, ps in units.items():
        for cid, p in ps:
            spots[cid].append((w, p))
    hand_by_unit = {e['creature']: e for e in hand if e.get('creature') and e.get('to')}

    def pos(r):
        return (r['position0'], r['position1'], r['position2'])

    def inside(zone):
        family, grew = {zone}, True
        while grew:
            more = {z for z, r in wz.items() if r.get('parentZoneId') in family} - family
            family |= more
            grew = bool(more)
        return family

    def inside_landing(world, at, zone):
        exit_id = wz.get(zone, {}).get('worldLocation2IdExit', 0)
        if exit_id in wl and wl[exit_id]['worldId'] == world and math.dist(pos(wl[exit_id]), at) <= DOOR_INSIDE_NEAR:
            return exit_id, 'the exit marker of WorldZone %d' % zone
        family = inside(zone)
        near = sorted((math.dist(pos(m), at), m['ID']) for m in wl.values()
                      if m['worldId'] == world and m['worldZoneId'] in family and math.dist(pos(m), at) <= DOOR_INSIDE_NEAR)
        if near:
            return near[0][1], 'the marker of WorldZone %d (inside zone %d) nearest it' % (wl[near[0][1]]['worldZoneId'], zone)
        return None, None

    def has_spell(cid):
        return any((creatures.get(cid) or {}).get('spell4IdActivate%02d' % i) for i in range(4))

    def pressable(cid):
        """A unit the client offers a click on: an activate spell, or no spell and an activation prompt (the
        prompt's text, localizedTextIdActivateSpellText). The server runs an exit unit on the second kind's
        ClientActivateUnit press (Zone.Instance.plain_exit_unit/4, ObjectiveRules.spell_less?/1), as for the
        Prosperity Caverns 'Tunnel' (45987), which has the same shape as the Explorer door entrance 26655."""
        c = creatures.get(cid) or {}
        return has_spell(cid) or bool(c.get('localizedTextIdActivateSpellText'))

    def walked_into(cid):
        """A unit the client offers no press for (no activate spell, no prompt, no prerequisiteIdAnimState) and that is
        no portal: the player walks into it (BezgelorWorld.Zone.PortalPads.walk_in_door?/1)."""
        c = creatures.get(cid) or {}
        return (not has_spell(cid) and not c.get('localizedTextIdActivateSpellText')
                and not c.get('prerequisiteIdAnimState') and not c.get('instancePortalId'))

    def mission_press(cid):
        """A unit with no activate spell and no prompt that the client offers a press on once the player has completed a path
        mission (its prerequisiteIdAnimState asks for one): the air vent 23182, mission 884."""
        c = creatures.get(cid) or {}
        p = prerequisites.get(c.get('prerequisiteIdAnimState') or 0) or {}
        return not has_spell(cid) and p.get('prerequisiteTypeId0') == PATH_MISSION and not p.get('prerequisiteTypeId1')

    entries, lines = [], []
    for row in load('PathExplorerDoorEntrance.json'):
        s, m, rid = row['creature2IdSurface'], row['creature2IdMicro'], row['ID']
        zone = doors.get(row['pathExplorerDoorId'], {}).get('worldZoneIdInsideMicro', 0)

        def skip(why):
            lines.append((0, 0, rid, 'explorer door row %d (%s / %s): not written, %s' % (rid, s, m, why)))

        if s in NO_UNIT or m in NO_UNIT or s == m:
            skip('the row has no unit pair')
            continue
        if len(spots[s]) != 1 or len(spots[m]) != 1 or spots[s][0][0] != spots[m][0][0]:
            skip('spawns: surface %d, inside %d (one each, in one world, needed)' % (len(spots[s]), len(spots[m])))
            continue
        (world, s_at), (_, m_at) = spots[s][0], spots[m][0]
        if moves(s) or moves(m):
            skip('a unit moves the player already')
            continue
        landing, how = inside_landing(world, m_at, zone)
        named = row['worldLocation2IdSurfaceRevealed']
        surface = named or DOOR_SURFACE_MISSING.get(rid, 0)
        if landing is None:
            skip('no marker of inside zone %d within %.0f of the inside unit' % (zone, DOOR_INSIDE_NEAR))
            continue
        if surface not in wl or wl[surface]['worldId'] != world or math.dist(pos(wl[surface]), s_at) > DOOR_SURFACE_NEAR:
            skip('the surface marker %d is not within %.0f of the surface unit' % (surface, DOOR_SURFACE_NEAR))
            continue
        surface_landing = DOOR_SURFACE_INSTEAD.get(surface, surface)
        if (surface_landing not in wl or wl[surface_landing]['worldId'] != world
                or math.dist(pos(wl[surface_landing]), s_at) > DOOR_SURFACE_NEAR):
            skip('the landing marker %d is not within %.0f of the surface unit' % (surface_landing, DOOR_SURFACE_NEAR))
            continue
        if not named:
            surface_why = ("the inside unit of PathExplorerDoorEntrance %d, a row without a surface marker, lands on "
                           "WorldLocation2 %d, the open ground %.1f m from the surface entrance Creature2 %d"
                           % (rid, surface, math.dist(pos(wl[surface]), s_at), s))
        elif surface_landing == surface:
            surface_why = ("the inside unit of PathExplorerDoorEntrance %d lands on the row's surface marker "
                           "(worldLocation2IdSurfaceRevealed) WorldLocation2 %d, %.1f m from the surface entrance "
                           "Creature2 %d"
                           % (rid, surface, math.dist(pos(wl[surface]), s_at), s))
        else:
            surface_why = ("the inside unit of PathExplorerDoorEntrance %d lands on WorldLocation2 %d, %.1f m from "
                           "the surface entrance Creature2 %d: the row's surface marker (worldLocation2IdSurfaceRevealed) "
                           "WorldLocation2 %d lies on a shut door prop with no way on foot, so the landing is the "
                           "nearby open ground marker, %.1f m away"
                           % (rid, surface_landing, math.dist(pos(wl[surface_landing]), s_at), s, surface,
                              math.dist(pos(wl[surface_landing]), pos(wl[surface]))))
        pair = [
            (s, landing, "the surface entrance of PathExplorerDoorEntrance %d (PathExplorerDoor %d, inside zone %d) lands "
                         "on WorldLocation2 %d, %s, %.1f m from the inside unit Creature2 %d"
             % (rid, row['pathExplorerDoorId'], zone, landing, how, math.dist(pos(wl[landing]), m_at), m)),
            (m, surface_landing, surface_why),
        ]
        if s in hand_by_unit or m in hand_by_unit:
            agree = ['%d: rule %d, hand %s' % (u, to, (hand_by_unit.get(u) or {}).get('to')) for u, to, _ in pair]
            same = all((hand_by_unit.get(u) or {}).get('to') == {'world_location': to} for u, to, _ in pair)
            lines.append((0, 0, rid, 'explorer door row %d: hand-written, the rule %s (%s)'
                          % (rid, 'agrees' if same else 'DIFFERS', '; '.join(agree))))
            continue
        if row['pathExplorerDoorTypeEnumSurface'] == OPENS_IN_PLACE:
            skip('the entrance opens in place')
            continue
        unused = [u for u in (s, m) if not (pressable(u) or walked_into(u) or mission_press(u))]
        if unused:
            skip('no activate spell or prompt on %s, and it has an animation prerequisite: no use of it runs an exit unit'
                 % ' and '.join(map(str, unused)))
            continue
        for unit, to, why in pair:
            name = (creatures.get(unit) or {}).get('description') or ''
            entries.append({'creature': unit, 'quest': None,
                            'label': 'Explorer door %d: %s' % (row['pathExplorerDoorId'], name),
                            'to': {'world_location': to}, 'provenance': 'derived', 'rule': 'explorer_door',
                            'derived': ('Activate only, or a prompt with no activate spell (no move effect). ' if pressable(unit) else
                                        "No activate spell and no prompt: pressed on the Explorer's mission. " if mission_press(unit) else
                                        'No activate spell and no prompt: walked into. ') + why + '. No quest gate.', 'generated': True})
        lines.append((0, 0, rid, 'explorer door row %d: written (%d -> %d, %d -> %d)' % (rid, s, landing, m, surface_landing)))
    return entries, lines


def load(name):
    d = json.load(open(DATA + name))
    ks = [k for k in d if k != '_comment']
    return d[ks[0]] if len(ks) == 1 else d


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--client-db', default=os.path.join(DATA_HOME, 'client-data', 'DB'))
    ap.add_argument('--out', default=DATA + 'objective_teleports.json')
    args = ap.parse_args()

    from tbl_extractor import TblExtractor
    wz = {r['ID']: r for r in TblExtractor(os.path.join(args.client_db, 'WorldZone.tbl')).extract()}

    texts = load('texts.json')
    ships = {s['creature']: s for s in json.load(open(DATA + 'transport_ships.json'))['ships']}
    quests = {q['ID']: q for q in load('quests.json')}
    objectives = {o['ID']: o for o in load('quest_objectives.json')}
    wl = {r['ID']: r for r in load('world_locations.json')}
    qd = {r['ID']: r for r in load('QuestDirection.json')}
    qe = {r['ID']: r for r in load('QuestDirectionEntry.json')}
    creatures = {}
    for f in sorted(glob.glob(DATA + 'creatures_part*.json')):
        for r in load(os.path.basename(f)):
            creatures[r['ID']] = r
    effects = collections.defaultdict(set)
    for r in load('Spell4Effects.json'):
        effects[r.get('spellId')].add(r.get('effectType'))
    portal_types = {r['ID']: r['instancePortalTypeEnum'] for r in load('InstancePortal.json')}
    prerequisites = {r['ID']: r for r in load('prerequisites.json')}
    eldan = load('eldan_teleporters.json')
    arkship = json.load(open(DATA + 'instances/exile-arkship.json')).get('tutorial', {})
    table = DATA + 'objective_teleports.json'
    current = json.load(open(table)) if os.path.exists(table) else {'teleports': []}
    hand = [e for e in current.get('teleports', []) if not e.get('generated')]

    def text(i):
        return texts.get(str(i), '') if i else ''

    def objective_text(o):
        t = MARKUP.sub('', text(o['localizedTextIdFull']))
        return CREATURE_LINK.sub(lambda m: creatures.get(int(m.group(1)), {}).get('description') or '', t)

    def pos(r):
        return (r['position0'], r['position1'], r['position2'])

    def moves(cid):
        c = creatures.get(cid) or {}
        return portal_moves(c) or any(
            effects.get(c.get('spell4IdActivate%02d' % i, 0), set()) & MOVE_EFFECTS for i in range(4))

    def portal_moves(c):
        """An instance portal moves a player only where the server knows where it leads
        (BezgelorWorld.Instances.portal/1): an exit (InstancePortal type 2 or 3, or an `exit_portal`
        entrance), or a portal an instance's data lists. Any other portal row answers "instance not
        found" (the spaceport's transport terminals). A unit without a portal row is one when an
        instance's data lists it (The Arkship Heist's teleporters 62121 and 62122, walked onto)."""
        p = c.get('instancePortalId') or 0
        if not p:
            return c.get('ID') in portal_known
        return portal_types.get(p) in PORTAL_EXITS or c.get('ID') in portal_known

    def shown_at(cid, quest_id):
        """Is the unit shown to a player on the step, on quest `quest_id` and no other? A visibility
        prerequisite made only of QuestState conditions (BezgelorWorld.Zone.VisibilityGates applies it) is
        evaluated with that quest accepted and every other quest not taken; any other gate keeps the unit in
        view, as the server does. Alpha Sanctum's Mysterious Portals (71609, 71610) show only on "Alpha Sanctum
        Expedition" (10096, 10097), not on the five Drusera quests whose marker they stand by."""
        p = (creatures.get(cid) or {}).get('prerequisiteIdVisibility') or 0
        row = prerequisites.get(p)
        if not row:
            return True
        conds = [(row['prerequisiteTypeId%d' % i], row['prerequisiteComparisonId%d' % i], row['objectId%d' % i],
                  row['value%d' % i]) for i in range(3) if row['prerequisiteTypeId%d' % i]]
        if not conds or any(t != QUEST_STATE or cmp not in (1, 2) for t, cmp, _, _ in conds):
            return True
        met = [((1 if q == quest_id else 0) == v) == (cmp == 1) for _, cmp, q, v in conds]
        return any(met) if row['flags'] & 1 else all(met)

    units = collections.defaultdict(list)          # world -> [(creature, position)]
    for z in json.load(open(DATA + 'creature_spawns.json'))['zone_spawns']:
        for s in z['creature_spawns'] + (z.get('object_spawns') or []):
            if s.get('position'):
                units[z['world_id']].append((s['creature_id'], tuple(s['position'])))
    scenery = json.load(open(DATA + 'designed_scenery.json'))['spawns']   # hand-written units, movers too
    for s in json.load(open(DATA + 'designed_spawns.json'))['spawns'] + scenery:
        units[s['world_id']].append((s['creature_id'], tuple(s['position'])))

    # Instance portals and the world they lead into (the `entrances` of instances/*.json, as
    # BezgelorData.Instances.portals/0 reads them); the worlds a zone has map markers in.
    portal_world, portal_known = {}, set()
    for f in glob.glob(DATA + 'instances/*.json'):
        doc = json.load(open(f))
        for i in doc.get('instances', [doc]):
            for e in i.get('entrances') or []:
                if isinstance(e.get('creature_id'), int) and e.get('kind') == 'open_world_portal':
                    portal_world[e['creature_id']] = i.get('world_id')
                if isinstance(e.get('creature_id'), int) and e.get('kind') in ('open_world_portal', 'exit_portal'):
                    portal_known.add(e['creature_id'])
    zone_worlds = collections.defaultdict(set)
    for r in wl.values():
        z, seen = r['worldZoneId'], set()
        while z and z not in seen:
            seen.add(z)
            zone_worlds[z].add(r['worldId'])
            z = wz.get(z, {}).get('parentZoneId', 0)

    def leads(cid, o):
        """Whether a moving unit can serve the step: an instance portal into another world serves an EnterZone
        step only when the zone is in that world (a town's Fragment Zero portal is not its Combat Training Room's)."""
        world = portal_world.get(cid)
        return o['type'] != ENTER_ZONE or world is None or world in zone_worlds.get(o['data'], set())

    def direction_entries(o):
        d = qd.get(o['questDirectionId'])
        if not d:
            return []
        return [qe[d['questDirectionEntryId%02d' % i]] for i in range(16) if d['questDirectionEntryId%02d' % i] in qe]

    # A step done at a designed place instead of its own markers (designed_quest_areas.json, `replace`).
    moved_steps = {a['objective_id']: a['world_locations'] for a in load('designed_quest_areas.json') if a.get('replace')}

    def places(o):
        if o['ID'] in moved_steps:
            return [(wl[i]['worldId'], pos(wl[i])) for i in moved_steps[o['ID']] if i in wl]
        ids = [o['worldLocationsIdIndicator%02d' % i] for i in range(4) if o['worldLocationsIdIndicator%02d' % i]]
        # A direction's entry for "anywhere else" (zone 0) is the way to the area (a lab's outer door, the quest
        # hub), not the step's own teleporter.
        ids += [e['worldLocation2Id'] for e in direction_entries(o) if e['worldZoneId']]
        return [(wl[i]['worldId'], pos(wl[i])) for i in ids if i in wl]

    hand_objectives = {e.get('objective') for e in hand}
    # An exit unit has one entry per quest (BezgelorWorld.ObjectiveTeleports: the Psionic Portal 52961 returns the
    # players of 9063 and 9122 to different places); `quest` None serves anyone.
    hand_units = {(e['creature'], e.get('quest')) for e in hand if e.get('creature') and e.get('to')}
    arkship_objectives = {t['objective'] for t in arkship.get('objective_teleports', [])}

    def lit_doors(quest_id, o):
        """The exit units for anyone by the step, with no activate spell, that the client draws lit once this
        objective of this quest is done (an animation priority under a QuestObjective prerequisite: `objectId`
        the quest, `value` the objective's index; BezgelorWorld.Zone.PortalPads fires them only then)."""
        q, out = quests[quest_id], []
        index = [x['ID'] for x in quest_objectives(q)].index(o['ID'])
        for cid in sorted(c for c, only in hand_units if only is None):
            c = creatures.get(cid) or {}
            rows = [prerequisites.get(c.get('prerequisiteIdPriority%02d' % i) or 0) for i in range(5)]
            asks = any(r and r['prerequisiteTypeId0'] == QUEST_OBJECTIVE and r['prerequisiteComparisonId0'] == 1
                       and r['objectId0'] == quest_id and r['value0'] == index for r in rows)
            if asks and not any(c.get('spell4IdActivate%02d' % i) for i in range(4)) and any(
                    w == pw and math.dist(at, p) <= NEAR for pw, p in places(o)
                    for w, ups in units.items() for u, at in ups if u == cid):
                out.append(cid)
        return out

    def covered(quest_id, o):
        if o['ID'] in hand_objectives or o['ID'] in arkship_objectives:
            return {'by': 'objective_teleports'} if o['ID'] in hand_objectives else {'by': 'arkship'}
        if o['type'] == ACTIVATE_ENTITY and ((o['data'], quest_id) in hand_units or (o['data'], None) in hand_units
                                             or moves(o['data'])):
            return {'by': 'own_unit', 'creatures': [o['data']]}
        lit = lit_doors(quest_id, o)
        if lit:
            return {'by': 'lit_door', 'creatures': lit}
        # Every candidate, nearest the step's first place first (its map marker, then its direction in
        # order): a town has several pads side by side, lit for different quests (the Combat Training
        # Room's four), and the Elder Vault's doors stand near each other's markers. The drill tries them
        # in order.
        ps = places(o)

        def rank(pos3, world):
            near = [(i, math.dist(p, pos3)) for i, (w, p) in enumerate(ps) if w == world and math.dist(p, pos3) <= NEAR]
            return min(near) if near else None

        pads = sorted((rank(r['from']['position'], r['from']['world_id']), r['id']) for r in eldan
                      if rank(r['from']['position'], r['from']['world_id']))
        if pads:
            return {'by': 'eldan', 'ids': [i for _, i in pads]}
        # A transport ship step: the terminals of the capital it names that carry the player to a destination the
        # text names (the terminals stand in the capital; their descriptions say "Thayd - Ship to <destination>").
        trip = TRANSPORT_STEP.search(objective_text(o))
        if trip:
            dests = [d.strip() for d in trip.group(2).split(' or ')]
            ships_cap = [cid for cid in ships
                         if any((creatures.get(cid) or {}).get('description', '').startswith(
                             '%s - Ship to %s - ' % (trip.group(1), d)) for d in dests)]
            if ships_cap:
                return {'by': 'unit', 'creatures': sorted(ships_cap)}
        movers = {}
        for w, _ in ps:
            for cid, up in units.get(w, []):
                k = rank(up, w)
                if k and moves(cid) and leads(cid, o) and shown_at(cid, quest_id) and (cid not in movers or k < movers[cid]):
                    movers[cid] = k
        if movers:
            return {'by': 'unit', 'creatures': sorted(movers, key=lambda c: (movers[c], c))}
        # An EnterZone step into an instance's world is served by a portal into that world anywhere in the world
        # the step starts in ("Expedition: The Steady Traveler", Dominion: the Ellevar transport 51752 stands
        # 219 units from the step's marker).
        if o['type'] == ENTER_ZONE:
            for w in {w for w, _ in ps}:
                for cid, _ in units.get(w, []):
                    if portal_world.get(cid) in zone_worlds.get(o['data'], set()) and shown_at(cid, quest_id):
                        return {'by': 'portal', 'creatures': [cid], 'world': portal_world[cid]}
        return None

    def skipped(quest_id, o):
        worlds = {w for w, _ in places(o)}
        return any(s.get('quest') == quest_id or s.get('world') in worlds for s in SKIPPED)

    def quest_objectives(q):
        return [objectives[q[k]] for k in ('objective0', 'objective01', 'objective02', 'objective03', 'objective04',
                                           'objective05') if q.get(k) in objectives]

    def portal_of(quest_id):
        """The Simple-kind portal (CreationTypeEnum 10, its description says Portal and names quest `quest_id`) that
        no capture has, or None (rule `portal_link`; the generator places it, tools/designed_spawns/generate.py)."""
        captured = {cid for ps in units.values() for cid, _ in ps}
        found = [cid for cid, c in sorted(creatures.items())
                 if c.get('CreationTypeEnum') == 10 and cid not in captured
                 and re.search(r'portal', c.get('description') or '', re.I)
                 and re.search(r'\bQ%d\b' % quest_id, c.get('description') or '')]
        return found[0] if len(found) == 1 else None

    def derive(q, o):
        """A generated entry for an uncovered step (with `to` null when nothing derives one)."""
        title = text(q['localizedTextIdTitle'])
        label = "%s: '%s'" % (title, objective_text(o).strip())
        base = {'objective': o['ID'], 'quest': q['ID'], 'label': label, 'generated': True}
        objs = quest_objectives(q)
        after = objs[objs.index(o) + 1] if objs.index(o) + 1 < len(objs) else None
        close = ''
        if o['type'] in (ENTER_AREA, ACTIVATE_ENTITY) and after and after['type'] == ENTER_ZONE:
            marks = [after['worldLocationsIdIndicator%02d' % i] for i in range(4)
                     if after['worldLocationsIdIndicator%02d' % i] in wl]
            here = places(o)[:1]
            gap = [math.dist(p, pos(wl[marks[0]])) for w, p in here if marks and w == wl[marks[0]]['worldId']]
            if marks and gap and gap[0] <= NEXT_ZONE_MIN:
                close = (" (the next objective %d's marker, WorldLocation2 %d, is %.1f units from the step's first place: "
                         'no destination)' % (after['ID'], marks[0], gap[0]))
            elif marks:
                m = wl[marks[0]]
                return dict(base, to={'world_location': m['ID']}, provenance='derived', rule='next_enter_zone',
                            derived="the quest's next objective %d '%s' (EnterZone %d) has the map marker WorldLocation2 "
                                    '%d (world %d, zone %d); the step leads there, and arriving credits it.'
                                    % (after['ID'], objective_text(after).strip(), after['data'], m['ID'], m['worldId'],
                                       m['worldZoneId']))
        if o['type'] == ACTIVATE_ENTITY and EXIT_TELEPORTER.search(creatures.get(o['data'], {}).get('description') or ''):
            spots = [(w, p) for w, ps in units.items() for cid, p in ps if cid == o['data']]
            own = [e for e in direction_entries(o) if e['worldLocation2Id'] in wl]
            onward = direction_entries(after) if after else []
            for w, p in spots:
                near = min(own, key=lambda e: math.dist(pos(wl[e['worldLocation2Id']]), p), default=None)
                zone = near['worldZoneId'] if near else 0
                at = next((i for i, e in enumerate(onward) if e['worldZoneId'] == zone), None)
                nxt = next((e for e in onward[at + 1:] if e['worldZoneId'] and e['worldLocation2Id'] in wl), None) \
                    if at is not None else None
                if zone and nxt and wl[nxt['worldLocation2Id']]['worldId'] == w:
                    m = wl[nxt['worldLocation2Id']]
                    return dict(base, creature=o['data'], to={'world_location': m['ID']}, provenance='guess',
                                rule='next_direction',
                                basis='the destination is read from the next objective\'s direction entries (see derived); '
                                      'no table names where the panel sends the player',
                                derived="Creature2 %d '%s' is an exit teleporter in zone %d (the step's direction entry for that "
                                        "zone, WorldLocation2 %d, is %.1f units from its spawn). The next objective %d '%s' "
                                        "leads, by its direction, from zone %d into zone %d, where it points at WorldLocation2 "
                                        "%d (zone %d): the panel's teleporter leads into zone %d and the player lands on that "
                                        'marker. A guess: no table names where the panel sends the player.'
                                        % (o['data'], creatures[o['data']]['description'], zone, near['worldLocation2Id'],
                                           math.dist(pos(wl[near['worldLocation2Id']]), p), after['ID'],
                                           objective_text(after).strip(), zone, nxt['worldZoneId'], m['ID'],
                                           m['worldZoneId'], nxt['worldZoneId']))
        link = PORTAL_LINK.search(text(o['localizedTextIdFull']))
        portal = portal_of(q['ID'])
        if link and portal and int(link.group(1)) in wl:
            m = wl[int(link.group(1))]
            return dict(base, creature=portal, quest=q['ID'], to={'world_location': m['ID']}, provenance='derived',
                        rule='portal_link',
                        derived="the step's own text links WorldLocation2 %d (%s, world %d, zone %d): the portal the step "
                                "names is Creature2 %d (CreationTypeEnum 10, a prompt with no activate spell, named for quest "
                                "%d, in no capture); using it leads there (bez-933)."
                                % (m['ID'], objective_text(o).strip(), m['worldId'],
                                   m['worldZoneId'], portal, q['ID']))
        return dict(base, to=None, provenance='guess', rule='unknown',
                    basis='no rule derives the destination (see unknown); to is null, so the server skips the step',
                    unknown=UNRELEASED_QUESTS.get(q['ID']) or
                            'no rule derives the destination: no EnterZone objective follows with a map marker%s, and the '
                            "step's unit is not an exit teleporter with a direction onward. Directions: %s.%s"
                            % (close, ', '.join('WorldLocation2 %d in zone %d' % (e['worldLocation2Id'], e['worldZoneId'])
                                                for e in direction_entries(o)), idle_movers(q['ID'], o)))

    def idle_movers(quest_id, o):
        """What stands by the step that would move a player but does not move this one: a portal whose destination
        the server does not know, or a unit hidden from a player on this quest. Said in the gap's reason."""
        ps, seen, out = places(o), set(), []
        for w, _ in ps:
            for cid, up in units.get(w, []):
                c = creatures.get(cid) or {}
                if cid in seen or not any(pw == w and math.dist(p, up) <= NEAR for pw, p in ps):
                    continue
                seen.add(cid)
                why = []
                if c.get('instancePortalId') and not portal_moves(c):
                    why.append('an instance portal (InstancePortal %d) the server knows no destination for'
                               % c['instancePortalId'])
                if (moves(cid) or c.get('instancePortalId')) and not shown_at(cid, quest_id):
                    why.append('shown only under prerequisite %d, not to a player on this quest'
                               % c['prerequisiteIdVisibility'])
                if why:
                    out.append('Creature2 %d (%s) is %s' % (cid, c.get('description') or '', ' and '.join(why)))
        # The client's own unit for this quest: a portal or mover whose visibility gate names the quest, with no
        # spawn in any world ("Opening Doors" 8869: the Mysterious Portal 50377 into Drusera Instance 1).
        spawned = {cid for ps_ in units.values() for cid, _ in ps_}
        for cid in sorted(gated_for.get(quest_id, ())):
            if cid not in spawned:
                c = creatures[cid]
                out.append('Creature2 %d (%s), shown on this quest (prerequisite %d), has no spawn%s'
                           % (cid, c.get('description') or '', c['prerequisiteIdVisibility'],
                              '' if portal_moves(c) or not c.get('instancePortalId') else
                              ' and no destination the server knows (InstancePortal %d)' % c['instancePortalId']))
        return (' Not movers for this step: %s.' % '; '.join(out)) if out else ''

    # Moving units and instance portals by the quests their visibility gate names (QuestState conditions).
    gated_for = collections.defaultdict(set)
    for cid, c in creatures.items():
        row = prerequisites.get(c.get('prerequisiteIdVisibility') or 0)
        if row and (c.get('instancePortalId') or moves(cid)):
            for i in range(3):
                if row['prerequisiteTypeId%d' % i] == QUEST_STATE and row['prerequisiteComparisonId%d' % i] == 1:
                    gated_for[row['objectId%d' % i]].add(cid)

    generated, report, coverage = [], [], []
    for qid in sorted(quests):
        q = quests[qid]
        for o in quest_objectives(q):
            if not STEP.search(objective_text(o)):
                continue
            how = covered(qid, o)
            if how:
                report.append((q['conLevel'], qid, o['ID'], 'covered: %s' % json.dumps(how)))
                if not skipped(qid, o):
                    coverage.append(dict({'objective': o['ID'], 'quest': qid}, **how))
                continue
            if skipped(qid, o):
                report.append((q['conLevel'], qid, o['ID'], 'skipped'))
            else:
                e = derive(q, o)
                generated.append(e)
                report.append((q['conLevel'], qid, o['ID'], 'generated: %s' % e['rule']))

    # A claim written by hand for a hand entry's step that the reading does not find (Camp Icefury's ship controls,
    # 5201: "Activate the Ship Controls inside one of the Dominion ships") is kept, in its place.
    found = {c['objective'] for c in coverage}
    old = current.get('covered', [])
    for i, c in enumerate(old):
        if c.get('by') == 'objective_teleports' and c['objective'] in hand_objectives and c['objective'] not in found:
            at = [j for j, n in enumerate(coverage) if i and n['objective'] == old[i - 1]['objective']]
            coverage.insert(at[0] + 1 if at else min(i, len(coverage)), c)

    doors, door_report = explorer_doors(creatures, units, moves, wl, wz, hand, prerequisites)
    generated += doors
    report += door_report

    # One entry per exit unit and quest: the server keys them so (a second would hide the first).
    keys = collections.Counter((e['creature'], e.get('quest')) for e in hand + generated if e.get('creature'))
    twice = sorted(k for k, n in keys.items() if n > 1)
    if twice:
        sys.exit('more than one entry for the exit unit and quest %s' % twice)

    out = {
        '_comment': COMMENT,
        'teleports': hand + generated,
        'skipped': SKIPPED,
        'covered': coverage,
    }
    with open(args.out, 'w') as f:
        json.dump(out, f, indent=1)
        f.write('\n')
    for r in sorted(report):
        print(*r)
    print('wrote %d hand + %d generated (%d unknown) entries, to %s'
          % (len(hand), len(generated), sum(1 for e in generated if e['to'] is None), args.out))


if __name__ == '__main__':
    main()
