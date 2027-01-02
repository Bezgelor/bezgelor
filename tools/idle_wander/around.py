"""What stands round the walkers of a world, and what a walk keeps away from (issue 1291).

  * `staged`: units that square off with an enemy. The rule is the server's (`BezgelorWorld.Zone.Sparring`, "Who"), and
    wider: any two units of different factions within PAIR metres that face each other.
  * `ringed`: units that surround an enemy who can face only one of them: RING of one name or more within BESIDE metres of a
    creature of another faction, each facing it within RING_FACING.
  * `talking`: two units within TALK metres that face each other, whatever their factions: one does not walk off from a talk.
  * `beside`: units captured within BESIDE metres of someone who gives or takes a quest: part of that scene.
  * `attending`: units captured within SCENE metres of a corpse, a captive or something players use, and facing it: they eat
    it, watch it or guard it.
  * `audience`: HEARERS units or more within AUDIENCE metres of one unit that all face it: they listen to it or watch it.
  * `Around.free`: is a walk clear of every unit that stands? Two units have a common place when they are nearer than
    their two bodies are wide.
  * `Around.quiet`: a walker that starts fights keeps SERVICE metres from the people players come to.

A unit whose facing nobody knows (`blind`: a player's sighting) counts by its distance alone where that keeps it in place: at a corpse,
a captive or something players use, and one of the peoples beside another of them (CLOSE metres). Whether it squares off with
somebody, or listens to one, can't be told.

A walker that was captured nearer than that to something may walk, but no nearer to it than its own captured spot.
"""

import collections
import math
import os
import re

import captured

PAIR, FACING = 6.5, math.radians(40)       # (the server: 6 m and 35 degrees)
BESIDE, RING, RING_FACING = 5.0, 3, math.radians(30)
TALK = 3.5              # with RING_FACING; two within CLOSE of each other may stand a little more side by side
CLOSE, CLOSE_FACING = 2.5, math.radians(45)
SCENE = 3.0             # with RING_FACING
AUDIENCE, HEARERS, LISTENING = 12.0, 4, math.radians(10)
# Our value (docs/design/designed-values.md): a creature notices a player at 12 m, and people stand a step round a vendor.
SERVICE = 15.0
LEAST = 0.6             # units nearer to each other than this share a place, however small they are
WIDEST = 1.5            # the most of a unit's hit radius that counts
STOREY = 3.0            # units further apart in height than this do not meet
CELL = 20.0
INVISIBLE = 21780       # Creature2DisplayInfo of units nobody sees
PLAYERS = (166, 167)    # Faction2 of Exiles and Dominion
HOSTILE = 3             # a faction level below this is hostile
SERVICE_TYPES = {12, 14, 19}    # EntityType mailbox, instance portal, bind point
SERVICES = ['gossipSetId', 'taxiNodeId', 'bindPointId', 'instancePortalId', 'tradeSkillIdStation', 'tradeSkillIdTrainer',
            'trainerClassIdMask']       # Creature2 columns of someone players come to
CRYPTS = os.path.join(captured.ROOT, 'apps', 'bezgelor_world', 'lib', 'bezgelor_world', 'holo_crypt.ex')
DESIGNED = ('designed_spawns.json', 'designed_scenery.json')


def turn(a, b, unknown=math.pi):
    """How far unit `a` would have to turn to face unit `b`: a unit faces atan2(dx, dz) = yaw + 180 degrees. `unknown`: the answer for
    one whose facing nobody knows."""
    if a.get('blind'):
        return unknown
    to = math.atan2(b['position'][0] - a['position'][0], b['position'][2] - a['position'][2])
    return abs((to - a['yaw'] - math.pi + math.pi) % (2 * math.pi) - math.pi)


def key(u):
    return (u['world'], u['creature'], *u['position'])


def cell(p):
    return math.floor(p[0] / CELL), math.floor(p[2] / CELL)


def near(grid, p, reach):
    """What the grid holds in the cells within `reach` of p."""
    n = math.ceil(reach / CELL)
    cx, cz = cell(p)
    for a in range(cx - n, cx + n + 1):
        for b in range(cz - n, cz + n + 1):
            yield from grid.get((a, b), ())


def neighbours(units, reach):
    """(i, j) of every two creatures of a world without a route that stand within `reach` (at most CELL) of each other."""
    grid = collections.defaultdict(list)
    for i, u in enumerate(units):
        if u['type'] == 0 and not u['route']:
            grid[(u['world'], *cell(u['position']))].append(i)
    for (world, cx, cz), own in list(grid.items()):
        others = [j for a in (-1, 0, 1) for b in (-1, 0, 1) for j in grid.get((world, cx + a, cz + b), ())]
        for i in own:
            for j in others:
                if i != j and math.dist(units[i]['position'], units[j]['position']) <= reach:
                    yield i, j


def staged(units):
    """The ids (index in `units`) of the creatures that square off with another."""
    return {i for i, j in neighbours(units, PAIR) if units[i]['faction'] != units[j]['faction'] and
            turn(units[i], units[j]) <= FACING and turn(units[j], units[i]) <= FACING}


def talking(units, people=frozenset()):
    """The ids of the creatures of every two that stand near and face each other. `people`: the races of the peoples."""
    def face(a, b):
        if a.get('blind') or b.get('blind'):
            return {a['race'], b['race']} <= people and math.dist(a['position'], b['position']) <= CLOSE
        most = CLOSE_FACING if math.dist(a['position'], b['position']) <= CLOSE else RING_FACING
        return turn(a, b) <= most and turn(b, a) <= most
    return {i for i, j in neighbours(units, TALK)
            if INVISIBLE not in (units[i]['display'], units[j]['display']) and face(units[i], units[j])}


def ringed(units):
    """The ids of the creatures of a ring round an enemy."""
    rings = collections.defaultdict(set)
    for i, j in neighbours(units, BESIDE):
        a, b = units[i], units[j]
        if a['faction'] != b['faction'] and b['display'] != INVISIBLE and turn(a, b) <= RING_FACING:
            rings[(j, a['name'])].add(i)
    return {i for ring in rings.values() if len(ring) >= RING for i in ring}


def beside(units, gives):
    """The ids of the creatures beside someone who gives or takes a quest (`gives(unit)`)."""
    return {i for i, j in neighbours(units, BESIDE) if gives(units[j])}


def attending(units, things):
    """The keys of the creatures that face one of `things` (captured units, objects too) from within SCENE metres of it."""
    grid = collections.defaultdict(list)
    for thing in things:
        if thing['display'] != INVISIBLE:
            grid[(thing['world'], *cell(thing['position']))].append(thing)
    out = set()
    for u in units:
        cx, cz = cell(u['position'])
        if any(math.dist(u['position'], t['position']) <= SCENE and key(t) != key(u) and turn(u, t, 0.0) <= RING_FACING
               for a in (-1, 0, 1) for b in (-1, 0, 1) for t in grid.get((u['world'], cx + a, cz + b), ())):
            out.add(key(u))
    return out


def audience(units, things):
    """The keys of the creatures of every HEARERS or more within AUDIENCE metres of one of `things` (any unit) that all face it."""
    grid, rounds = collections.defaultdict(list), collections.defaultdict(set)
    for thing in things:
        if thing['display'] != INVISIBLE:
            grid[(thing['world'], *cell(thing['position']))].append(thing)
    for u in units:
        cx, cz = cell(u['position'])
        for t in (t for a in (-1, 0, 1) for b in (-1, 0, 1) for t in grid.get((u['world'], cx + a, cz + b), ())):
            if key(t) != key(u) and math.dist(u['position'], t['position']) <= AUDIENCE and turn(u, t) <= LISTENING:
                rounds[key(t)].add(key(u))
    return {u for some in rounds.values() if len(some) >= HEARERS for u in some}


class Factions:
    """Which factions start fights with players: `BezgelorWorld.Faction.disposition/2`, as the server's aggro asks it."""

    def __init__(self):
        self.parent = {f['ID']: f['faction2IdParent'] for f in captured.rows('Faction2.json')}
        self.rows = collections.defaultdict(dict)
        for r in captured.rows('Faction2Relationship.json'):
            self.rows[r['factionId0']].setdefault(r['factionId1'], r['factionLevel'])
        self.known = {}

    def line(self, faction):
        out = []
        while faction is not None and faction not in out:
            out.append(faction)
            faction = self.parent.get(faction)
        return out

    def _towards(self, faction, others):
        for node in self.line(faction):
            if node not in self.parent:
                return None
            for other, level in self.rows[node].items():
                if other in others:
                    return level
        return None

    def hostile(self, faction):
        if faction not in self.known:
            self.known[faction] = False
            for player in PLAYERS:
                level = self._towards(player, self.line(faction))
                if level is None:
                    level = self._towards(faction, self.line(player))
                if level is not None and level < HOSTILE:
                    self.known[faction] = True
        return self.known[faction]

    def enemies(self, one, other):
        """Do these two factions fight each other?"""
        levels = (self._towards(a, self.line(b)) for a, b in ((one, other), (other, one)))
        return any(level is not None and level < HOSTILE for level in levels)


class Around:
    """The units and people of one world. `units`: every captured unit there; `walkers`: the `key`s of those that may walk;
    `reach(unit)`: half a unit's width; `serves(unit)`: do players come to it."""

    settled = frozenset()       # the keys of the walkers that have their walks already (generate.py)

    def __init__(self, world, units, walkers, reach, serves):
        self.stand, self.people = collections.defaultdict(list), collections.defaultdict(list)
        self.places, self.homes = collections.defaultdict(list), collections.defaultdict(list)
        with open(CRYPTS) as f:
            crypts = {int(n.replace('_', '')) for n in
                      re.findall(r'\d[\d_]+', re.search(r'@holo_crypt_creatures \[(.*?)\]', f.read(), re.S)[1])}
        extra = []
        for name in DESIGNED:
            data = captured.load(name)
            rows = data if isinstance(data, list) else data['spawns']
            extra += [{'creature': s['creature_id'], 'position': s['position'], 'type': s.get('entity_type') or 0,
                       'display': s.get('display_info') or 0, 'route': False, 'world': world, 'faction': s.get('faction1') or 0}
                      for s in rows if s.get('world_id') == world and s.get('position')]
        self.factions = {(u['creature'], *u['position']): u['faction'] for u in units + extra}
        for u in units + extra:
            p = tuple(u['position'])
            if u['type'] in SERVICE_TYPES or u['creature'] in crypts or serves(u):
                self.people[cell(p)].append(p)
            if u['display'] == INVISIBLE or u['route']:
                continue
            if key(u) in walkers:
                self.places[cell(p)].append((p, reach(u), key(u)))
                self.homes[cell(p)].append((p, reach(u), key(u)))
            else:
                self.stand[cell(p)].append((p, reach(u)))

    def stands(self, u, reach):
        """A unit that turned out to have no walk: others keep clear of it too."""
        self.stand[cell(u['position'])].append((tuple(u['position']), reach))

    def free(self, home, path, reach):
        """Does the way (points a step apart) stay clear of everything that stands?"""
        for p in path:
            for q, other in near(self.stand, p, LEAST + 2 * WIDEST):
                if abs(p[1] - q[1]) < STOREY:
                    clear = min(max(reach + other, LEAST), math.hypot(home[0] - q[0], home[2] - q[2]) - 0.01)
                    if math.hypot(p[0] - q[0], p[2] - q[2]) < clear:
                        return False
        return True

    def own(self, unit, p, reach):
        """Is a place to stop at nobody else's, neither a home nor a place?"""
        return all(who == key(unit) or abs(p[1] - q[1]) >= STOREY or
                   math.hypot(p[0] - q[0], p[2] - q[2]) >= max(reach + other, LEAST)
                   for q, other, who in near(self.places, p, LEAST + 2 * WIDEST))

    def second(self, unit):
        """Was another walker captured on the same spot, and is that one's the turn? One that has its walks already keeps them."""
        p = unit['position']
        return key(unit) not in self.settled and any(
            (who in self.settled or who < key(unit)) and math.dist(p, q) < LEAST for q, _, who in near(self.homes, p, LEAST)
            if who != key(unit))

    def take(self, unit, p, reach):
        self.places[cell(p)].append((tuple(p), reach, key(unit)))

    def quiet(self, home, path):
        """Does the way keep its distance from the people players come to?"""
        for p in path:
            for q in near(self.people, p, SERVICE):
                if math.dist(p, q) < min(SERVICE, math.dist(home, q) - 0.01):
                    return False
        return True
