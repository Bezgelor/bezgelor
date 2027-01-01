#!/usr/bin/env python3
"""Gestures for the people nobody recorded: writes apps/bezgelor_data/priv/data/creature_gestures.json. All of it is our choice.

The recordings (creature_ambient_emotes.json) say what about 500 kinds of the open worlds' people do while they stand: they talk, laugh,
nod. Most people have no entry and stand still. This gives those the gestures of people like them (`Pools.like`):

  * of their own name, when it was recorded gesturing;
  * else of their role: townsfolk, workers and scientists;
  * else of all people;
  * and when somebody of their name was recorded at something else (at work, cowering, drinking): only what the recorded people of
    their own series do, who stand at the same place (`series`), a drink among it.

Only gestures that a person makes standing (GESTURES; the server ends each after 3 s), and of those only what somebody of the same
race was recorded doing. Nobody gets any who guards or fights (`on_duty`), is dead, hurt, held, asleep, mad, on parade, part of a
staged fight or quarrel, held in a pose by a quest's state, at work, used, or has a pose of its own or something in hand, by its row or by an effect, whether the
server sends it or the client plays it by itself (`Who.never`, `Who.here`); a creature id is left out as a whole when that holds for
some of its units.

Two who face each other talk, unless their factions are enemies or one of them is on duty. A vignette, a refugee, a line that waits
for a quest, a condition on who sees them are no reasons to stand still: recorded people of each kind gesture.

The captures lack some people a quest needs, whom we placed ourselves (designed_spawns.json). They gesture by the same rules, and only who gives
or takes a quest or is there to be spoken with, always stands there, and holds no weapon (`ours`). Nobody knows which way one of them looked,
so whom they stand beside was read by hand (READ).

    python3 -I tools/ambient_gestures/generate.py            # write the file, print a summary
    python3 -I tools/ambient_gestures/generate.py --check    # fail when the file is stale

It needs the extracted client tables (tools/extract/README.md) and WILDSTAR_DB, as tools/idle_wander does.
"""

import collections
import json
import os
import re
import statistics
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), 'idle_wander'))
import around  # noqa: E402
import captured  # noqa: E402
import choose  # noqa: E402

OUT = os.path.join(captured.DATA, 'creature_gestures.json')
RANGE = 80          # m: a gesture is played only for the players this near (the server sends people up to 200 m)
# Emotes rows by the animation they play (ModelSequence.description, Default_...): all of them made standing.
GESTURES = {75: 'Talk', 113: 'Emote_Laugh', 116: 'Emote_No', 117: 'Emote_Shrug', 118: 'Emote_Yes', 122: 'Emote_Point', 124: 'Emote_Wave'}
# Drinks, sitting (Default_Emote_Drink_Loop, the cup by its VisualEffect; the server gives it to those captured in a pose, and they stay seated): only for who has recorded fellows of its own series.
DRINK = 381
# No gesture of ours, but no reason against one either: Default_Stand and Default_Ready, and what is made standing and looks odd without
# its occasion: cheer, applaud, beckon, bow, shout, salute.
PLAIN = {50, 43, 53, 137, 125, 126, 127, 257, 67, 74}
STANDS = {50, 43}
# What an effect may do to somebody who gestures: play Default_Stand (ModelSequence), or draw a sign of the interface over the head. Any
# other pose is theirs, a talk without end too, and any other model is something in the hand or on the body, a hologram or a veil.
STAND, SIGN = 150, 'UI\\'
HURT = re.compile(r'injured|wounded', re.I)    # but not the sign of the hurt: their recorded fellows lie on the ground
CLEAN = 0.8         # a recorded kind counts when so much of what it did is a gesture or plain standing
PLAYS = 20          # and when so many gestures of it were recorded
KINDS = 10          # a pool needs so many recorded kinds, a name's own needs one
SEEN = 2            # so many recorded kinds of a race show that its people make a gesture
ACTS = [c for c in choose.PRESSED if c.startswith('spell4IdActivate')]       # Creature2 columns of what a player does to somebody
SPOKEN = {'giver', 'receiver', 'talk'}        # designed_spawns.json `role` of the people a quest has players speak with
GAPS = (8_000, 30_000)      # ms: a gesture's gap stays within these
STRAY = 0.25        # a creature id is left out when more of its units than this stand at a wrong place
# Who has no mind to chat, or has something in hand, by the name or the row's description (choose.HELD names the held and the hurt).
BUSY = re.compile(r'\b(survivors?|famished|lost|plagued|infected|diseased|hungry|starving|risen|undead|mourning|invis\w*|crazed|corrupted|'
                  r'enthralled|possessed|supplicant|hologram|bot|saboteur|assassin|drunk|drunken|dancer|player|sit|kneel\w*|carrying|eating|'
                  r'fleeing|chas(?:ing|ed)|riot|clone|mining|ravenous|writhing|insane|tortured?|crouch\w*|boxers?|streetfighters?|firing|shooting|'
                  r'cinematic|kiosk)\b', re.I)
# No reason here, though a walk minds them: a vignette is a few people beside each other (14 of the 15 recorded kinds of one gesture), and
# who sells mounts holds none.
NO_MATTER = re.compile(r'\b(vin?gn?ett?es?|mounts?(?= (?:flair )?vendor))\b', re.I)

# Read by hand, for no script and no word of their rows says it.
READ = {20264,                      # in her cage (zone/tremor_ridge_cages.ex)
        48657, 48659,               # on trial
        27092, 33708,               # at the graves of the Draken burial ground
        70427, 40675, 13099, 47850, # a robot, a barfly, two at work
        17327, 17328, 17539, 19015, 27481,  # in a staged fight
        20901,                      # over captives
        38410, 35657, 37319, 32386, # beside the wounded
        22933,                      # beside a stunned patient
        23768,                      # a priest over the dead
        66008, 66009, 66011, 66012, 65078,  # Shade's Eve's chroniclers and the Hooligans' victims in Thayd: people of the event
        17913,                      # saboteurs at a fence
        53933, 30530, 47391,        # over a prisoner, before a corpse, at a device
        35546, 35547, 35548,        # at a ball game
        29887, 54777, 54778,        # a pilot and two citizens in a staged scene
        30574, 37581,               # out of her mind, by her name; a miner by the row on a round
        44323, 42153, 17681, 53435, # at a grave, throwing somebody out, beside the wounded, a commander
        22364, 30511, 32488,        # over a dead beast, or before a training pillar
        58612, 31830,               # at their food and drink
        23831, 37604,               # on the run, at a gun
        38472, 38475, 38477, 38478, 9605, 25243,   # a gang at its hideaway, a fighter by his name, bandits
        24305, 23931, 21302,        # the scouts and the miners of enemy camps, a miner in a public event
        12930, 27442, 34446, 55079, 22821,  # a quest or a mission has players kill them
        48891, 13424, 17348, 44693, 40084,  # whose part is unclear: a sword, a watch's instructor, a soldier by his row, a tanker, a road warrior
        10476, 11904, 16814, 17498, # placed by us: a clan's lord by a row of no use, among fighters, twice at one spot, beside a poisoned farmer,
        22695, 31234, 40432,        # nearly frozen, beside a cage, at a prison,
        30313, 40726, 56778, 65943, # the only survivor, on guard over a pod in quarantine, two archivists of enemy sides face to face
        36329,                      # hunters round the Elderoot Refuge, each alone with a drawn weapon: they may be its watch
        54826, 54827, 54828, 54836, 54837, 54838, 54841, 54842, 54843, 54844, 54853, 54854}     # squirgs run at them (squirg_attack.ex)
# Who guards, or is a soldier or a fighter, is on duty and stands still, the weapon at hand: by the name (DUTY), by the row's description when the
# name is no trade's (ON_DUTY), and by the combat class such a description gives (FIGHTS). Whose part is unclear stands too. OFF_DUTY are words
# of a name or a description that hold one of these and mean no such thing.
DUTY = re.compile(r'\b(\w*guard(?:s|sman|smen|ians?|ing|man|men)?|soldiers?|troopers?|sentr(?:y|ies)|sentinel|lookout|watch(?:man|men|er)|gunners?|marines?|'
                  r'officer|captain|commander|commando|commandant|sergeant|corporal|lieutenant|major|colonel|admiral|general|private|security\w*|'
                  r'keeper|peacekeeper|recruit|legionnaire|rifleman|sniper|sharpshot|sharpshooter|longshot|deadeye|pistolier|militia\w*|infantry\w*|'
                  r'cadet|centurion|vanguard|dragoon|trabant|legion|battalion|squad|patrol\w*|defender|protector|\w*warden|overseer|enforcer|'
                  r'mercenary|warrior|fighter|berserker|vindicator|vanquisher|conqueror|lancer|artillerist|bombardier|warblade|striker|marksman|'
                  r'raider|ranger|knight|templar|champion|slayer|deathbringer|swordmaiden|destructor|esper|spybreaker|operative|breechloader|'
                  r'gunmancer)\b', re.I)
ON_DUTY = re.compile(r'\b(\w*guards?|guarding|\w*guardsman|soldiers?|troopers?|sentry|militia\w*|marine|gunner|lookout|patrol\w*|mercenary)\b', re.I)
FIGHTS = re.compile(r'\b(cbc|d\d\w?|\w*dps|tank|\w*healer|nuker|pistols|rifle|\dh|melee|ranged)\b', re.I)
# An enemy whatever the name's trade: one of a horde, or who fights alone or with fire by its row.
FOE = re.compile(r'\b(fodder|horde|solos|flamethrower)\b', re.I)
OFF_DUTY = re.compile(r'\b(off-duty .*|general goods|keeper (?:lomem|shyroot)|(?:supply|science|medical|munitions|logistics) officer|supply sergeant)\b', re.I)
# At the soldiers' mess and in the officers' lounge of Illium nobody is on duty but who minds the door.
AT_EASE = re.compile(r'\b(soldier ?mess ?hall|mess ?hall|officer s lounge)\b', re.I)
GUARDS = re.compile(r'\b(\w*guards?|bouncer)\b', re.I)
ARMED_GAP = 45_000  # ms: the gap of who has a weapon or a tool in the hand, for the client puts it away for each gesture at one stroke
SHEATHED = 15       # the stat of a captured unit that says whether its weapon is put away (1) or in its hand (0)


def role(name):
    """'folk' or None."""
    return 'folk' if choose.FOLK.search(name) or re.search(r'\bcitizen|farm\w*\b', name, re.I) else None


def on_duty(name, words, sells=False):
    """Does somebody of this name and description (`words`) guard or fight? A trade or a stall (`sells`) says more than the description, and
    who is at the mess is off duty."""
    if AT_EASE.search(words):
        return bool(GUARDS.search(name + ' ' + words))
    name = OFF_DUTY.sub('', name)
    if DUTY.search(name):
        return True
    words = OFF_DUTY.sub('', words)
    if FOE.search(words):
        return True
    return not (role(name) or sells) and bool(ON_DUTY.search(words) or FIGHTS.search(words))


def series(row):
    """What the rows of one writer's people of one place share: the last three parts of the description ("Bar Flavor Vignette - Ellevar T1 -
    KLW"), before which stand the name, the race and the sex. None when the row says less."""
    parts = [p.strip() for p in (row.get('description') or '').split(' - ')]
    return tuple(parts[-3:]) if len(parts) > 3 and all(parts[-3:]) else None


def shares(entry, gestures=frozenset(GESTURES)):
    """({gesture: its share of all the entry's plays}, the share of these and what is PLAIN, that of these and what STANDS)."""
    total = sum(n for _, n in entry['emotes'])
    some = {e: n / total for e, n in entry['emotes'] if e in gestures}
    plain, stands = (sum(n for e, n in entry['emotes'] if e in which) / total for which in (PLAIN, STANDS))
    return some, sum(some.values()) + plain, sum(some.values()) + stands


class Pools:
    """What the recorded people do: `kinds` is [(name, race, entry of creature_ambient_emotes.json, its `series`)], one per creature."""

    def __init__(self, kinds):
        self.good, self.other = [], set()
        self.races = collections.defaultdict(collections.Counter)
        self.series = collections.defaultdict(list)
        for name, race, entry, group in kinds:
            some, clean, _ = shares(entry, {*GESTURES, DRINK})
            if group and clean >= CLEAN and sum(n for e, n in entry['emotes'] if e in some) >= PLAYS:
                self.series[group].append((name, None, some, entry['gap_ms'] / sum(some.values())))
            self.races[race][DRINK] += DRINK in some
            some, clean, stands = shares(entry)
            for e in some:
                self.races[race][e] += 1
            plays = sum(n for e, n in entry['emotes'] if e in GESTURES)
            if some and clean >= CLEAN and plays >= PLAYS:
                self.good.append((name, role(name), some, entry['gap_ms'] / sum(some.values())))
            elif stands < 1 - CLEAN:
                self.other.add(name)        # it works, sits, cowers, shouts: people of its name are not given anything else
        self.other -= {g[0] for g in self.good}

    def pool(self, some):
        """{gesture: weight, all together about 100} and the gap of some recorded kinds, each counting alike."""
        weights = collections.Counter()
        for _, _, shown, _ in some:
            for e, share in shown.items():
                weights[e] += share / sum(shown.values()) / len(some)
        gap = statistics.median(gap for *_, gap in some)
        return dict(weights), int(round(min(max(gap, GAPS[0]), GAPS[1]), -2))

    def like(self, name, race, group=None):
        """(which pool, {gap_ms, emotes}) for a person of the series `group` without a recording, or None."""
        if name in self.other:
            return self.given('series ' + ' - '.join(group), self.series[group], race) if self.series.get(group) else None
        mine = role(name)
        of_name = [g for g in self.good if g[0] == name]
        of_role = [g for g in self.good if mine and g[1] == mine]
        what, some = ('name ' + name, of_name) if of_name else (mine, of_role) if len(of_role) >= KINDS else ('people', self.good)
        if not of_name and len(some) < KINDS:
            return None
        return self.given(what, some, race)

    def given(self, what, some, race):
        """What people of `race` do of what the recorded kinds `some` do, as `like` returns it."""
        weights, gap = self.pool(some)
        weights = {e: w for e, w in weights.items() if self.races[race][e] >= SEEN}
        if not weights:
            return None
        total = sum(weights.values())
        emotes = sorted(([e, round(100 * w / total)] for e, w in weights.items()), key=lambda p: (-p[1], p[0]))
        return '%s, race %d' % (what, race), {'gap_ms': gap, 'emotes': [p for p in emotes if p[1]]}


class Who:
    """Who may gesture: the rules of tools/idle_wander say who is part of a scene."""

    def __init__(self, rules, posed=frozenset(), units=(), objects=()):
        """`posed`: the creatures an effect holds in a pose (the function of that name). `units`, `objects`: as choose.Rules has them."""
        self.rules, self.posed = rules, posed
        # Two of different factions who face each other quarrel when the factions are enemies or one of the two is on duty; others talk.
        self.quarrels = {id(units[k]) for i, j in around.neighbours(units, around.PAIR) if id(units[i]) in rules.squaring and
                         faces(units[i], units[j]) and self.quarrel(units[i], units[j]) for k in (i, j)}
        self.attending = around.attending(units, [u for u in objects if self.scene(u)])

    def quarrel(self, *two):
        if self.rules.factions.enemies(*(u['faction'] for u in two)):
            return True
        words = [re.sub(r'[_\W]+', ' ', (self.rules.table.get(u['creature']) or {}).get('description') or '') for u in two]
        return any(on_duty(u['name'], said, self.rules.sells(u)) for u, said in zip(two, words))

    def scene(self, unit):
        """Is there more to face than somebody to talk to? One who has a quest, wares or a line to say is that and no
        more, unless there is something to do with it or it is in a pose of its own."""
        r, row = self.rules, self.rules.table.get(unit['creature']) or {}
        if not r.scene(unit):
            return False
        return unit['race'] not in choose.PEOPLE or not unit['name'] or r.held(unit) or unit['creature'] in r.asked or \
            unit['creature'] in r.lifeless or unit['creature'] in self.posed or bool((row.get('uiFlags') or 0) & choose.DEAD) or \
            any(row.get(c) not in (None, 0, STAND) for c in choose.POSES) or any(row.get(c) for c in ACTS)

    def never(self, unit):
        """Why no unit of this one's creature may, or None."""
        r, i, name = self.rules, unit['creature'], unit['name']
        row = r.table.get(i)
        if row is None or not name or unit['race'] not in choose.PEOPLE:
            return 'no name, or nobody'
        words = NO_MATTER.sub('', re.sub(r'[_\W]+', ' ', row.get('description') or ''))
        if choose.STAGED.search(words) or id(unit) in self.quarrels or id(unit) in r.ringed or i in r.staged or i in r.moved:
            return 'staged'
        flags = row['uiFlags'] or 0
        if flags & choose.DEAD or flags & choose.THING == choose.THING or i in r.lifeless or i in r.asleep:
            return 'dead, asleep or drawn as a thing'
        if choose.HELD.search(re.sub(r'[_\W]+', ' ', name) + ' ' + words):
            return 'held, kept or hurt'
        if BUSY.search(re.sub(r'[_\W]+', ' ', name + ' ' + words)):
            return 'in no mood for it, or busy'
        # (Neither a line that waits for a quest nor a condition on who sees them says how they stand: the server shows a gesture only to
        # those who are sent its unit, and recorded people whom only some players see talk, like Whitevale's Palerock Settlers.)
        if row['prerequisiteIdAnimState'] or row['questAnimStateId']:
            return 'a quest scene'
        if any(row.get(c) for c in choose.POSES):
            return 'a pose of its own'
        if i in self.posed or i in choose.AT_REST or i in choose.LOOK_STANDS:
            return 'a pose, or something in hand, by its effect'
        if on_duty(name, words, r.sells(unit)):
            return 'on duty'
        if i in r.scripted or i in READ:
            return 'named by a script, or read by hand'
        if row['aimYawConstraint'] or choose.THINGS.search(name) or choose.PLACED.search(name):
            return 'a thing or a turret'
        if (row['creature2DifficultyId'] or 0) > choose.SOLO and not choose.WATCH.search(name):
            return 'a boss or a group\'s'
        serves = r.gives(unit) or r.sells(unit)
        used = any(row[c] for c in choose.USED if c != choose.LINES) or row['CreationTypeEnum'] or \
            (row['activationFlags'] or 0) & ~choose.ASKED_THE_WAY
        if used and not serves or any(row[c] for c in choose.PRESSED if c != choose.LINES):
            return 'used'
        return None

    def here(self, unit):
        """Why this unit may not where it stands, or None."""
        if around.key(unit) in self.attending:
            return 'at a corpse, a captive or something used'
        return 'on parade' if self.rules.parade(unit) else None

    def may(self, units):
        """({creature: unit} of those who may, Counter of the reasons against the others, by unit)."""
        of, why, out = collections.defaultdict(list), collections.Counter(), {}
        for u in units:
            of[u['creature']].append(u)
        for creature, some in sorted(of.items()):
            no = next((w for w in map(self.never, some) if w), None)
            if no:
                why[no] += len(some)
                continue
            if all(u['route'] for u in some):
                why['always on its way'] += len(some)
                continue
            here = [w for w in map(self.here, some) if w]
            if len(here) > STRAY * len(some):
                why[here[0]] += len(some)
            else:
                out[creature] = some[0]
        return out, why


def faces(a, b):
    return a['faction'] != b['faction'] and around.turn(a, b) <= around.FACING and around.turn(b, a) <= around.FACING


def posed(effects, shows):
    """The creatures an effect holds in a pose or gives something. `effects`: {creature: [VisualEffect id]}, `shows`: {VisualEffect id:
    (its ModelSequence ids, the path of its model)}."""
    def theirs(effect):
        poses, model = shows.get(effect, ((), ''))
        return set(poses) - {STAND} or model and (not model.startswith(SIGN) or HURT.search(model))
    return {i for i, some in effects.items() if any(map(theirs, some))}


def client(name):
    """The rows of a table of the client's own that is not among the extracted ones."""
    sys.path.insert(0, os.path.join(captured.ROOT, 'tools', 'tbl_extractor'))
    from tbl_extractor import TblExtractor
    path = os.path.join(os.environ.get('WILDSTAR_DB') or os.path.join(captured.DATA_HOME, 'client-data', 'DB'), name)
    return TblExtractor(path).extract()


def armed(table):
    """The creatures of which a unit was captured with its weapon or tool in the hand (Creature2.itemIdDisplayItemRight). Of the 151
    such kinds with a recording 108 never gestured, and of the 62 that had it in the hand every time 58."""
    keep = ('creature_id', 'stat_overrides')
    return {s['creature_id'] for zone in captured.load('creature_spawns.json', keep)['zone_spawns'] for s in zone['creature_spawns']
            if (table.get(s['creature_id']) or {}).get('itemIdDisplayItemRight') and
            any(stat['stat_id'] == SHEATHED and not stat['value'] for stat in s['stat_overrides'] or [])}


def ours(placed, captured_ones, table):
    """The people of the open worlds whom only we placed (captured.placed), those of a creature who all are of the SPOKEN, with no pose, height
    or walk of their own and no event that brings them (`for`), and with no weapon: nobody knows whether it was in the hand. Nor those whom only
    some players see: whom they stand beside has not been read."""
    seen, of = {u['creature'] for u in captured_ones}, collections.defaultdict(list)
    for u in placed:
        of[u['creature']].append(u)
    out = lambda row: row.get('itemIdDisplayItemRight') or row.get('prerequisiteIdVisibility')
    return [u for i, some in sorted(of.items()) if i not in seen and not out(table.get(i) or {}) and
            all(u['for'] in SPOKEN and not u['type'] and u['world'] in choose.OPEN_WORLDS for u in some)
            for u in some if u['race'] in choose.PEOPLE and u['name']]


def effects(table):
    """{creature: [VisualEffect id]}: what we send with it, what the client plays for it by itself (Creature2.creature2ActionSetId), and what is
    attached to it (Creature2.spell4VisualGroupIdAttached)."""
    out = collections.defaultdict(list)
    for i, some in captured.load('creature_visual_effects.json')['creature_visual_effects'].items():
        out[int(i)] += some
    acts = collections.defaultdict(list)
    for a in client('Creature2Action.tbl'):
        acts[a['creatureActionSetId']].append(a['visualEffectId'])
    for i, row in table.items():
        if row['creature2ActionSetId']:
            out[i] += acts[row['creature2ActionSetId']]
    shown = {v['ID']: v['visualEffectId'] for v in client('Spell4Visual.tbl')}
    attached = {g['ID']: [shown.get(v, 0) for c, v in g.items() if c.startswith('spell4VisualIdVisual') and v] for g in client('Spell4VisualGroup.tbl')}
    for i, row in table.items():
        if row['spell4VisualGroupIdAttached']:
            out[i] += attached.get(row['spell4VisualGroupIdAttached'], [])
    return out


def shown():
    """{VisualEffect id: (the ModelSequence ids it plays, the path of the model it draws)}."""
    return {v['ID']: ({v['modelSequenceIdTarget%02d' % k] for k in range(3)} - {0}, v['modelAssetPath'] or '') for v in client('VisualEffect.tbl')}


def build(table, units, objects, recorded, placed=()):
    """The file's contents and the figures for the summary. `placed`: as captured.placed has them."""
    rules = choose.Rules(table, units, objects)
    people = [u for u in units if u['race'] in choose.PEOPLE and u['name']]
    kinds = {u['creature']: (u['name'], u['race'], recorded[u['creature']], series(table[u['creature']])) for u in people if u['creature'] in recorded}
    pools = Pools([kinds[i] for i in sorted(kinds)])
    # Only who stands in the open worlds; one that also stands in an instance is judged by those units too.
    outside = {u['creature'] for u in people if u['world'] in choose.OPEN_WORLDS}
    mine = ours(placed, [*units, *objects], table)
    who, why = Who(rules, posed(effects(table), shown()), units, objects).may(
        [u for u in people if u['creature'] in outside and u['creature'] not in recorded] + [u for u in mine if u['creature'] not in recorded])
    out, used, holding = {}, {}, armed(table)
    for creature, u in who.items():
        like = pools.like(u['name'], u['race'], series(table[creature]))
        if like is None:
            why['nobody like it was recorded gesturing'] += sum(v['creature'] == creature for v in people + mine)
            continue
        if creature in holding:
            like = seldom(like)
        out[str(creature)], used[like[0]] = like[0], like[1]
    keys = unnamed(out)
    return {'range_m': RANGE, 'pools': dict(sorted((keys[k], v) for k, v in used.items())),
            'creatures': {i: keys[k] for i, k in out.items()}}, people, mine, why


def seldom(like):
    """The pool `like` (Pools.like) for who has a weapon or a tool in the hand: the same gestures, far apart."""
    return like[0] + ', armed', {**like[1], 'gap_ms': ARMED_GAP}


def unnamed(out):
    """{pool: its key in the file}. The file carries ids and numbers, no text of the game: the pool of a name or a series goes by the first creature in it."""
    first = {}
    for creature, pool in out.items():
        first[pool] = min(int(creature), first.get(pool, int(creature)))
    return {pool: 'creature %d' % i if pool.startswith(('name ', 'series ')) else pool for pool, i in first.items()}


def text(data):
    """One pool or sixteen creatures a line."""
    pools = ',\n'.join('  %s: %s' % (json.dumps(k), json.dumps(v)) for k, v in data['pools'].items())
    by = collections.defaultdict(list)
    for creature, pool in data['creatures'].items():
        by[pool].append(int(creature))
    rows = ',\n'.join('  %s: %s' % (json.dumps(k), json.dumps(sorted(v))) for k, v in sorted(by.items()))
    return '{\n "range_m": %d,\n "pools": {\n%s\n },\n "creatures": {\n%s\n }\n}\n' % (data['range_m'], pools, rows)


def main():
    table = captured.creatures(choose.COLUMNS + ['creature2ActionSetId', 'spell4VisualGroupIdAttached', 'itemIdDisplayItemRight'])
    recorded = {int(i): e for i, e in captured.load('creature_ambient_emotes.json')['creature_ambient_emotes'].items()}
    data, people, mine, why = build(table, list(captured.units(table)), captured.units(table, set(choose.OPEN_WORLDS)), recorded, captured.placed(table))
    new = text(data)
    if '--check' in sys.argv[1:]:
        with open(OUT) as f:
            if f.read() != new:
                raise SystemExit('creature_gestures.json is stale: run python3 -I tools/ambient_gestures/generate.py')
        return
    with open(OUT, 'w') as f:
        f.write(new)
    count = collections.Counter(re.split('[, ]', data['creatures'][str(u['creature'])])[0] for u in people if str(u['creature']) in data['creatures'])
    outside = [u for u in people if u['world'] in choose.OPEN_WORLDS]
    print('%d kinds, %d units (without those on a round) in the open worlds of %d people; recorded: %d' % (
        len(data['creatures']), sum(str(u['creature']) in data['creatures'] and not u['route'] for u in outside), len(outside),
        sum(u['creature'] in recorded for u in outside)))
    print('of these placed by us: %d kinds, %d units' % (len({u['creature'] for u in mine if str(u['creature']) in data['creatures']}),
                                                         sum(str(u['creature']) in data['creatures'] for u in mine)))
    print('by pool:', count.most_common(12))
    print('without:', why.most_common())


if __name__ == '__main__':
    main()
