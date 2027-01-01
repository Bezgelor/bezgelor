"""Bind captured units to the world props they stand on (ActivePropId), from the map's own props.

    python3 -I tools/research/npe/prop_bindings.py --index <Patch/ClientData.index> [--check]

Writes apps/bezgelor_data/priv/data/prop_bindings.json (`--check`: exit 1 when it differs).

A unit created with ServerEntityCreate's WorldPlacement type 1 (ActivePropId) is drawn in place of
that prop of the client's own world; without it the prop is drawn too. The NexusForever capture of
the New Player Experience (world 3460) has the ActivePropId of twelve units of the Exile docking
bay (the two destination monitors and the two Departures Terminals among them), but none for the
five "Screen" units (74908) on the bay's walls, each of which stands on a PRP_DestinationScreen_* prop: the client drew the prop
(Default_Stand, a dark screen) over the unit.

The docking bay is a layout, STR_Layout_ExilesArkShip_Tutorial_DockingBay_001 (the area files'
PROp chunks place it); its .4.dgn holds 4,895 prop records of 0x80 bytes from 0x30 (u32 unique
id +0x00, u64 offset of the model path +0x10 counted from the end of the records, position +0x40).
A captured ActivePropId is (unique id << 32) | a layout word (0x006cc10a for all twelve). The tool
finds the layout's offset from the captured bound units (all must agree), then binds each unbound
captured unit of the world that stands within 0.05 m of one of the layout's props.

Props placed in the map itself are in the area files' PROp chunk ('pORP'): u32 count, then records
of 0x68 bytes (u32 offset of the model path +0x14 from the chunk start, position +0x30, u32 prop id
+0x5c). Their ActivePropId is that id alone: the six captured units bound to such props (the
Rider's Reef pressure plates, the Solitude of Secrets' three Circuit Switches) stand exactly on the
prop of their id. In the Solitude of Secrets nine "Circuit" units (73737, 73738, 73739, 75128,
drawn with PRP_Floor_Circuit_LongWalkway_000) stand exactly on circuit floor props
(PRP_Floor_Circuit_Corner_000, LongWalkway_000/001) but are not bound: the client drew a second,
loose walkway piece at each, which the player walked through.

A layout's placement is a PROp record too, whose prop id is the layout word and whose u32 at +0x60
is the dressing (the .N.dgn); for the Exile docking bay it agrees with the captured bindings (offset,
word 0x006cc10a, dressing 4), which is the check for the Destiny's bay (placement at -3718.779,
-523.724, -4230.307, word 0x006cc0fc, dressing 1 "Arkship_Dominion_Tutorial"). The capture has no
unit there, so `designed_units` puts a 74908 Screen (the Exile bay's wall screen, State3) on each
of that dressing's eight PRP_DestinationScreen props, bound to it: a designed set (provenance guess).

The same area rule runs around each Veteran start (`ARRIVALS`, within the 200 m the arriving player
is sent). It binds nothing there today. Crimson Isle's "Cinematic Active Prop Controller 1" (34156)
stands on its arrival prop (Cine_CrimsonIsle_ChuaArrival), and Northern Wilds' drop pod (13649) on its
pod prop: both are bound by the capture.

A prop that draws nothing is not bound to (`draws_nothing`). The client gives a bound unit its prop's
model and does not build the unit's own (0x140458a40 calls the model builder 0x1404674c0 only for a
unit without an ActivePropId, unit +0x1708), so such a unit is invisible. Everstar Grove has one:
"GC035 - Aurin Arrival - Aurin Ship" (48242, drawn with Cine_EverstarGrove_AurinArrival_CameraShip)
stands on the map prop 3349258, Cine_EverstarGrove_AurinArrival_collision. That model is the landed
ship's solid shape: it has textures, but each of its four parts is marked as not drawn. The capture has
the unit without an ActivePropId; the prop stops the player and the unit is what is seen.
"""
import argparse, json, math, os, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'archive'))
import unpack  # noqa: E402
sys.path.insert(0, os.path.join(ROOT, 'tools', 'tbl_extractor'))
from tbl_extractor import GameTableHeader  # noqa: E402

WORLD = 3460
LAYOUT = ('Art/Structure/Model/Cities/ArkShip/Layouts/STR_Layout_ExilesArkShip_Tutorial_DockingBay_001_'
          'STR_Layout_ExilesArkShip_Tutorial_DockingBay_001.4.dgn')
SPAWNS = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/creature_spawns.json')
OUT = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/prop_bindings.json')
NEAR = 0.05
AREA_PREFIX = 'map/newplayerexperience/newplayerexperience.'
DOMINION_ROOT = ('Art/Structure/Model/Cities/ArkShip_Dominion/Layouts/STR_Layout_DominionArkship_DockingBay_001_'
                 'STR_Layout_DominionArkship_DockingBay_001.dgn')
SCREEN = 74908
# The Veteran starts (BezgelorCore.Zone.veteran_start/2): world, its map (World.assetPath), start.
ARRIVALS = [
    (426, 'eastern', (4110.71, -658.6249, -5145.48)),     # Northern Wilds: Exile Human, Granok
    (990, 'eastern', (-771.823, -904.2852, -2269.56)),    # Everstar Grove: Exile Aurin, Mordesh
    (1387, 'western', (-3835.341, -980.2174, -6050.524)),  # Levian Bay: Dominion Cassian, Mechari
    (870, 'western', (-8261.398, -995.471, -242.3648)),   # Crimson Isle: Dominion Draken, Chua
]
ARRIVAL_RANGE = 200.0  # BezgelorProtocol.CreatureView's view range


def read_layout(index_path, path):
    index = unpack.Index(index_path)
    entry = {e.path.lower(): e for e in index.entries}[path.lower()]
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    b = b''.join(unpack.file_data(archive, entry))
    count, = struct.unpack_from('<I', b, 8)
    base = 0x30 + count * 0x80
    props = {}
    for k in range(count):
        o = 0x30 + k * 0x80
        uid, = struct.unpack_from('<I', b, o)
        ptr, = struct.unpack_from('<Q', b, o + 0x10)
        pos = struct.unpack_from('<3f', b, o + 0x40)
        qx, qy, qz, qw = struct.unpack_from('<4f', b, o + 0x50)
        end = b.find(b'\x00\x00', base + ptr)
        while end >= 0 and (end - base - ptr) % 2:
            end = b.find(b'\x00\x00', end + 1)
        model = b[base + ptr:end].decode('utf-16le', 'replace').split('\\')[-1]
        props[uid] = (pos, model, yaw(qy, qw))
    return props


def yaw(qy, qw):
    """A unit's yaw (radians, -pi..pi) for a layout prop's rotation quaternion: 2 atan2(y, w) + pi,
    checked against the captured units bound to the Exile docking bay's props."""
    a = 2 * math.atan2(qy, qw) + math.pi
    return round((a + math.pi) % (2 * math.pi) - math.pi, 4)


def placement(area, layout_path):
    """The area PROp record that places a layout (its root .dgn): (position, word, dressing)."""
    root = os.path.basename(layout_path).rsplit('.', 2)[0] + '.dgn'
    hits = [(pos, pid, dressing) for pid, (pos, model, dressing) in area.items() if model.lower() == root.lower()]
    if len(hits) != 1:
        sys.exit('%d placements of %s' % (len(hits), root))
    return hits[0]


def read_area_props(index_path, prefix=AREA_PREFIX, names=None):
    """{prop id: ((x, y, z), model)} of every PROp record of the world's area files (`names`: only these)."""
    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    props = {}
    for e in index.entries:
        path = e.path.lower()
        if not (path.startswith(prefix) and path.endswith('.area')) or (names is not None and path not in names):
            continue
        b = b''.join(unpack.file_data(archive, e))
        i = b.find(b'pORP')
        while i >= 0:
            size, = struct.unpack_from('<I', b, i + 4)
            c = b[i + 8:i + 8 + size]
            n, = struct.unpack_from('<I', c, 0)
            for k in range(n):
                o = 4 + k * 0x68
                if o + 0x68 > len(c):
                    break
                noff, = struct.unpack_from('<I', c, o + 0x14)
                pos = struct.unpack_from('<3f', c, o + 0x30)
                pid, dressing = struct.unpack_from('<II', c, o + 0x5c)
                end = noff
                while end + 1 < len(c) and c[end:end + 2] != b'\x00\x00':
                    end += 2
                props[pid] = (pos, c[noff:end].decode('utf-16le', 'replace').split('\\')[-1], dressing)
            i = b.find(b'pORP', i + 8)
    return props


def draws_nothing(m3):
    """Whether a model file (.m3) has parts and draws none of them. The client's list of a model's drawn
    parts (built by 0x1402f9f10) leaves out a part whose flags (the byte at +0x38 of its 0x70-byte record)
    have both 0x02 and 0x08. Offsets in the file count from 0x630, the end of its header."""
    if m3[:4] != b'LDOM':
        return False
    geometry = 0x630 + struct.unpack_from('<Q', m3, 0x258)[0]
    count, offset = struct.unpack_from('<QQ', m3, geometry + 0x80)
    parts = (geometry + 0xd0 + 15) // 16 * 16 + offset
    return count > 0 and all(m3[parts + k * 0x70 + 0x38] & 0x0a == 0x0a for k in range(count))


def undrawn_props(index_path):
    """A function that says of a prop's model file name whether it draws nothing."""
    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    models = {}
    for e in index.entries:
        if e.path.lower().endswith('.m3'):
            models.setdefault(e.path.lower().split('/')[-1], []).append(e)

    def undrawn(model):
        files = models.get(model.lower(), [])
        return bool(files) and all(draws_nothing(b''.join(unpack.file_data(archive, e))) for e in files)

    return undrawn


def area_bindings(props, spawns, undrawn, world=WORLD, strict=True):
    """`strict`: there are captured units bound to map props, and every one stands on its prop; else
    only those whose prop id is a PROp record here must (around a Veteran start, Northern Wilds' NPC
    drop pod 13747 names a prop 324134 that no area file of Map\\Eastern has; Levian Bay's start
    has no bound unit). `undrawn` (model file name) says which props draw nothing: a unit on one keeps
    its own model."""
    bound = [s for s in spawns if 0 < (s.get('active_prop_id') or 0) < 2 ** 32
             and (strict or s['active_prop_id'] in props)]
    bad = [s['id'] for s in bound
           if s['active_prop_id'] not in props or math.dist(props[s['active_prop_id']][0], s['position']) > NEAR]
    if (strict and not bound) or bad:
        sys.exit('the captured map-prop bindings do not stand on their props: %s' % bad)
    out = []
    for s in spawns:
        if s.get('active_prop_id'):
            continue
        for pid, (pos, model, _dressing) in props.items():
            d = math.dist(pos, s['position'])
            if d <= NEAR and not undrawn(model):
                out.append({
                    'world_id': world, 'creature_id': s['creature_id'], 'position': s['position'],
                    'active_prop_id': pid, 'prop': pid, 'prop_model': model, 'provenance': 'derived',
                    'basis': "capture spawn %d stands %.3f m from the map prop %d (%s); a map prop's "
                             'ActivePropId is its id, as for the %d captured units bound to one'
                             % (s['id'], d, pid, model, len(bound)),
                })
    return sorted(out, key=lambda e: e['prop'])


def arrival_bindings(index_path, zones, undrawn):
    """The area rule around each Veteran start (the units its player is sent on arrival)."""
    out = []
    for world, map_name, start in ARRIVALS:
        names = set()
        for dx in (-ARRIVAL_RANGE, 0, ARRIVAL_RANGE):
            for dz in (-ARRIVAL_RANGE, 0, ARRIVAL_RANGE):
                gx = math.floor((start[0] + dx + 64 * 512) / 512)
                gz = math.floor((start[2] + dz + 64 * 512) / 512)
                names.add('map/%s/%s.%02x%02x.area' % (map_name, map_name, gz, gx))
        props = read_area_props(index_path, 'map/%s/%s.' % (map_name, map_name), names)
        near = [s for s in zones[world] if math.dist(s['position'], start) <= ARRIVAL_RANGE]
        out += area_bindings(props, near, undrawn, world, strict=False)
    return out


def bindings(props, spawns, place):
    bound = [s for s in spawns if s.get('active_prop_id') and (s['active_prop_id'] >> 32) in props]
    if not bound:
        sys.exit('no captured unit of world %d is bound to a prop of the layout' % WORLD)
    words = {s['active_prop_id'] & 0xFFFFFFFF for s in bound}
    offsets = [tuple(s['position'][i] - props[s['active_prop_id'] >> 32][0][i] for i in range(3)) for s in bound]
    off = offsets[0]
    if len(words) != 1 or any(math.dist(o, off) > NEAR for o in offsets):
        sys.exit('the captured bindings disagree: words %s offsets %s' % (words, offsets))
    word = words.pop()
    # The placement record says the same: its position is the offset, its id the word, its dressing the
    # .N.dgn (the check that lets the Destiny's bay, which has no captured unit, use its placement alone).
    if math.dist(place[0], off) > NEAR or place[1] != word or not LAYOUT.endswith('.%d.dgn' % place[2]):
        sys.exit('the layout placement %s disagrees with the captured bindings (%s, 0x%08x)' % (place, off, word))
    # Yaw: the captured units' rotation[0] is the prop's.
    for s in bound:
        d = abs((s['rotation'][0] - props[s['active_prop_id'] >> 32][2] + math.pi) % (2 * math.pi) - math.pi)
        if d > 0.05:
            sys.exit('yaw of capture spawn %d differs from its prop by %.3f' % (s['id'], d))
    out = []
    for s in spawns:
        if s.get('active_prop_id'):
            continue
        for uid, (pos, model, _yaw) in props.items():
            world = [pos[i] + off[i] for i in range(3)]
            d = math.dist(world, s['position'])
            if d <= NEAR:
                out.append({
                    'world_id': WORLD, 'creature_id': s['creature_id'], 'position': s['position'],
                    'active_prop_id': (uid << 32) | word, 'prop': uid, 'prop_model': model,
                    'provenance': 'derived',
                    'basis': 'capture spawn %d stands %.3f m from prop %d (%s) of %s; layout word 0x%08x and '
                             'offset from the %d captured ActivePropIds of the layout'
                             % (s['id'], d, uid, model, os.path.basename(LAYOUT), word, len(bound)),
                })
    return sorted(out, key=lambda e: e['prop'])


def designed_screens(index_path, area):
    """A 74908 Screen on each PRP_DestinationScreen prop of the Destiny's docking bay (designed)."""
    pos0, word, dressing = placement(area, DOMINION_ROOT)
    path = DOMINION_ROOT.replace('.dgn', '.%d.dgn' % dressing)
    out = []
    for uid, (pos, model, y) in sorted(read_layout(index_path, path).items()):
        if not model.startswith('PRP_DestinationScreen_'):
            continue
        out.append({
            'world_id': WORLD, 'creature_id': SCREEN, 'entity_type': 10, 'display_info': 31525,
            'position': [round(pos[i] + pos0[i], 3) for i in range(3)], 'rotation': [y, 0.0, 0.0],
            'active_prop_id': (uid << 32) | word, 'prop': uid, 'prop_model': model, 'provenance': 'guess',
            'basis': 'Designed: the capture has no unit in the Destiny docking bay, whose screens are dark '
                     '(test reports bez-2mpm, bez-r6kx). Prop %d (%s) of dressing %d of %s, placed at the '
                     "layout's PROp record (word 0x%08x); the unit is the Exile bay's wall screen, Creature2 "
                     '74908 "NPEU - Screen - Flavor - State3", which stands on such props there'
                     % (uid, model, dressing, os.path.basename(DOMINION_ROOT), word),
        })
    return out


# -- the Combat Training Room teleporters ---------------------------------------------------------
#
# The teleporter units at the M.A.C.s of Deradune and Algoroc (Creature2 71103, 71122, 71123, 71124)
# are drawn with PRP_Quest_Teleporter_000, the model of the map's own teleporter props. The captured
# ones (71122 in world 22, 71123/71124 in world 51) stand exactly on such a prop and carry its id.
# Deradune's Tanking pads (71103) are designed spawns at the quest marker, 0.4-0.6 m off the prop, so
# the client drew them as a second pad beside the map's. Each is bound to the nearest pad prop within
# PAD_NEAR and moved onto it (`move_to`, `yaw`): the prop is where the client draws the pad. (The
# Combat Training Room's exits, 70970, stand 0.6 m from the room layout's pad props too, but are
# drawn invisible on purpose so the room's own pad is the one seen; binding one would replace that
# pad with the invisible model, so they are left as they are.)

PAD_MODEL = 'PRP_Quest_Teleporter_000.m3'
PAD_UNITS = {71103, 71122, 71123, 71124}
PAD_NEAR = 1.0
PAD_WORLDS = {22: 'map/western/western.', 51: 'map/eastern/eastern.'}
DESIGNED = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/designed_spawns.json')


def area_records(index, archive, names):
    """{prop id: (position, model, dressing, yaw)} of the PROp records of the named area files.
    Records: scale +0x1c, rotation quaternion (x, y, z, w) +0x20, position +0x30, id +0x5c."""
    entries = {e.path.lower(): e for e in index.entries}
    out = {}
    for n in sorted(names):
        e = entries.get(n)
        if not e:
            continue
        b = b''.join(unpack.file_data(archive, e))
        i = b.find(b'pORP')
        while i >= 0:
            size, = struct.unpack_from('<I', b, i + 4)
            c = b[i + 8:i + 8 + size]
            cnt, = struct.unpack_from('<I', c, 0)
            for k in range(cnt):
                o = 4 + k * 0x68
                if o + 0x68 > len(c):
                    break
                noff, = struct.unpack_from('<I', c, o + 0x14)
                qx, qy, qz, qw = struct.unpack_from('<4f', c, o + 0x20)
                pos = struct.unpack_from('<3f', c, o + 0x30)
                pid, dressing = struct.unpack_from('<II', c, o + 0x5c)
                end = noff
                while end + 1 < len(c) and c[end:end + 2] != b'\x00\x00':
                    end += 2
                model = c[noff:end].decode('utf-16le', 'replace').split('\\')[-1]
                out[pid] = (pos, model, dressing, yaw(qy, qw), (qx, qy, qz, qw))
            i = b.find(b'pORP', i + 8)
    return out


def cells(prefix, points):
    """The area files around `points` (both name orders, the neighbouring cells too)."""
    names = set()
    for x, _y, z in points:
        cx, cz = int((x + 32768) // 512), int((z + 32768) // 512)
        for dx in (-1, 0, 1):
            for dz in (-1, 0, 1):
                names.add('%s%02x%02x.area' % (prefix, cz + dz, cx + dx))
                names.add('%s%02x%02x.area' % (prefix, cx + dx, cz + dz))
    return names


def pad_binding(world, s, pads, why):
    """The binding of spawn `s` to the nearest pad prop within PAD_NEAR: pads = {id: (pos, yaw, label)}."""
    near = sorted((math.dist(pos, s['position']), pid) for pid, (pos, _y, _l) in pads.items())
    if not near or near[0][0] > PAD_NEAR or (len(near) > 1 and near[1][0] <= PAD_NEAR):
        return None
    d, pid = near[0]
    pos, y, label = pads[pid]
    return {'world_id': world, 'creature_id': s['creature_id'], 'position': s['position'],
            'active_prop_id': pid, 'prop': pid >> 32 if pid >= 2 ** 32 else pid, 'prop_model': PAD_MODEL,
            'move_to': [round(v, 3) for v in pos], 'yaw': y, 'provenance': 'derived',
            'basis': '%s; it stands %.2f m from the teleporter prop %s, the model it is drawn with, so it is '
                     'bound to it and moved onto it. The captured pads stand exactly on such props, by their id'
                     % (why, d, label)}


def pad_bindings(index_path):
    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    zones = {z['world_id']: z for z in json.load(open(SPAWNS))['zone_spawns'] if z['world_id'] in PAD_WORLDS}
    designed = [s for s in json.load(open(DESIGNED))['spawns'] if s['world_id'] in PAD_WORLDS and s['creature_id'] in PAD_UNITS]
    out = []
    for world, prefix in sorted(PAD_WORLDS.items()):
        captured = [s for s in zones[world]['creature_spawns'] + zones[world].get('object_spawns', [])
                    if s['creature_id'] in PAD_UNITS]
        mine = [s for s in designed if s['world_id'] == world]
        records = area_records(index, archive, cells(prefix, [s['position'] for s in captured + mine]))
        pads = {pid: (r[0], r[3], '%d (%s)' % (pid, os.path.basename(prefix.rstrip('.')))) for pid, r in records.items()
                if r[1] == PAD_MODEL}
        for s in captured:
            pid = s.get('active_prop_id') or 0
            if pid not in pads or math.dist(pads[pid][0], s['position']) > NEAR:
                sys.exit('captured pad %s in world %d is not on the prop of its id' % (s['creature_id'], world))
        for s in mine:
            b = pad_binding(world, s, pads, 'Designed spawn of %d (quest %s marker)' % (s['creature_id'], s.get('quest_id')))
            if b:
                out.append(b)
    return out


# -- designed units drawn as a map prop ------------------------------------------------------------
#
# Elderoot (Creature2 36247, "Everstar Grove - 1 - Q7540 - Quest Giver - Elderoot") is drawn with the
# whole tree, PRP_Tree_Elderoot_000 (Creature2DisplayInfo 27745, hit radius 75). The capture has no unit
# of him; his designed spawn stands at the quest marker WorldLocation2 40355, a point 41 m above the
# ground and 28 m from the trunk of the map's own Elderoot, the prop 1616496
# (Cine_EverstarGrove_ElderrootAwakened_EXPORT_elderoot, the only Elderoot prop of its area). Unbound,
# the client drew a second tree in the air beside the map's (player reports on 8784: "Elderoot is
# double spawned"), and the map's tree, a prop, could not be talked to. The unit is bound to the prop
# and moved onto it.
#
# Subject A43K (26211, "Q5911 - Subject A43K - Owanee Basin - ALT"), the mammodin "Lost Mammodin" (5911) has
# the player use, is drawn with PRP_Corpse_Meomoth_Exotic_000 (Creature2DisplayInfo 22924). Its designed spawn
# stands at the objective's marker (WorldLocation2 19430), 0.9 m from the map's own corpse prop 1593676 of that
# model; Jabbithole's users saw the unit at the prop's place, (-4815, -959, -376). Unbound, the client drew the
# corpse twice, one inside the other, and the prop's body blocked the use (a line of sight error, report 2320,
# #1300). Bound and moved onto the prop, as Elderoot is.
# The two Eldan Generator Controllers of the Scientist's "Power of the Resonator" (3242: 56563 west, 64849 east) are drawn
# with PRP_ControlPanel_Eldan_towermonitor_000 and stand on the map's consoles of that model, as the captured Power Infuser
# Control Panel (56579) of the same mission does, which is bound to its console (4459480).
# creature -> (world, map prefix, prop model, how far the prop may be, what the unit is drawn as, the thing).
PROP_UNITS = {
    26211: (22, 'map/western/western.', 'PRP_Corpse_Meomoth_Exotic_000.m3', 2.0, 'the mammodin corpse', 'corpse'),
    36247: (990, 'map/eastern/eastern.', 'Cine_EverstarGrove_ElderrootAwakened_EXPORT_elderoot.m3', 75.0,
            'the whole tree', 'tree'),
    56563: (1061, 'map/newcentral/newcentral.', 'PRP_ControlPanel_Eldan_towermonitor_000.m3', 1.0, 'the console', 'console'),
    64849: (1061, 'map/newcentral/newcentral.', 'PRP_ControlPanel_Eldan_towermonitor_000.m3', 1.0, 'the console', 'console'),
}


def prop_unit_bindings(index_path):
    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    designed = json.load(open(DESIGNED))['spawns']
    out = []
    for cid, (world, prefix, model, reach, drawn_as, thing) in sorted(PROP_UNITS.items()):
        for s in [s for s in designed if s['world_id'] == world and s['creature_id'] == cid]:
            records = area_records(index, archive, cells(prefix, [s['position']]))
            near = [(math.dist(r[0], s['position']), pid, r) for pid, r in records.items()
                    if r[1] == model and math.dist(r[0], s['position']) <= reach]
            if len(near) != 1:
                sys.exit('%d props %s within %.0f m of the designed %d' % (len(near), model, reach, cid))
            d, pid, r = near[0]
            out.append({'world_id': world, 'creature_id': cid, 'position': s['position'],
                        'active_prop_id': pid, 'prop': pid, 'prop_model': model,
                        'move_to': [round(v, 3) for v in r[0]], 'yaw': r[3], 'provenance': 'derived',
                        'basis': 'Designed spawn of %d (%s); the unit is drawn as %s and the map prop %d '
                                 '(%s), %.1f m away, is that %s: it is bound to it and moved onto it, so the '
                                 'client draws one %s, the unit' % (cid, s.get('basis', ''), drawn_as, pid, model, d,
                                                                   thing, thing)})
    return out


# -- mailboxes the capture has no unit for ---------------------------------------------------------
#
# A mailbox is a unit (entity type 12) on a mailbox prop of the client's map: the client draws the unit
# in place of the prop (ActivePropId = the prop's id) and the mail window opens on using the unit.
# The NexusForever capture lacks the unit of some mailbox props (Galeras' Tempest Chronicle House, XAS
# Forward Camp, Skywatch and two more props of Galeras, one of Malgrave), so the client drew the prop alone: nothing to
# highlight or use (#1005). Each such prop of an open world's map gets the unit the capture puts on
# most mailbox props, Creature2 40836 "Mailbox - Neutral - Generic Global Mailbox", display 24683
# (a designed unit, provenance guess; the prop and its position are derived).
# map prefix -> the open worlds drawn on it; a prop belongs to the world whose captured units are
# nearest, within MAILBOX_REACH of one (a prop far from every captured unit is not known to be in the world:
# the layouts' own props sit near the origin, and five Auroria props 300 to 1450 m from the nearest unit are left out).

MAILBOX_UNIT = 40836
MAILBOX_DISPLAY = 24683
MAILBOX_TYPE = 12
MAILBOX_REACH = 100.0
MAILBOX_MAPS = {'eastern': (51, 426, 990), 'western': (22, 870, 1387), 'newcentral': (1061,)}
MAILBOX_UNIT_NEAR = 2.0  # a captured mailbox unit this close to the prop is the prop's unit


def designed_mailboxes(index_path, zones):
    """zones: {world id: the world's captured spawn block}."""
    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    out = []
    for name, worlds in sorted(MAILBOX_MAPS.items()):
        prefix = 'map/%s/%s.' % (name, name)
        names = {e.path.lower() for e in index.entries
                 if e.path.lower().startswith(prefix) and e.path.lower().endswith('.area')}
        records = area_records(index, archive, names)
        units = {w: zones[w]['creature_spawns'] + zones[w].get('object_spawns', []) for w in worlds}
        for pid, (pos, model, _dressing, y, _q) in sorted(records.items()):
            if 'mailbox' not in model.lower():
                continue
            reach, world = sorted((min([math.dist(pos, s['position']) for s in units[w]] or [1e9]), w)
                                  for w in worlds)[0]
            if reach > MAILBOX_REACH:
                continue
            if any(s['entity_type'] == MAILBOX_TYPE
                   and (s.get('active_prop_id') == pid or math.dist(pos, s['position']) <= MAILBOX_UNIT_NEAR)
                   for s in units[world]):
                continue
            out.append({
                'world_id': world, 'creature_id': MAILBOX_UNIT, 'entity_type': MAILBOX_TYPE,
                'display_info': MAILBOX_DISPLAY, 'faction1': None, 'faction2': None, 'position': [round(v, 3) for v in pos], 'rotation': [y, 0.0, 0.0],
                'active_prop_id': pid, 'prop': pid, 'prop_model': model, 'provenance': 'guess',
                'basis': 'Designed: the capture has no mailbox unit on the map prop %d (%s), so the client drew '
                         'the prop alone and it could not be used (#1005). The unit is the one the capture puts '
                         'on most mailbox props, Creature2 %d, bound to the prop and standing on it'
                         % (pid, model, MAILBOX_UNIT),
            })
    return out


# -- units placed by Jabbithole sightings that are drawn as a map prop --------------------------------
#
# creature_spawns_jabbithole.json (tools/spawn_importer/jabbithole_spawns.py) places the worlds no capture
# holds, Farside above all. Its positions are whole metres and it has no ActivePropId, so a unit that retail
# had on a map prop stands a little off it and is drawn a second time, inside the prop. The prop's body then
# blocks the use: Farside's Power Drills (44567, "Wield the Lightning" 6169, #2779) are drawn with
# PRP_Generator_Ikthian_000 and each stands inside a generator of the map, a 20 m prop on a 5 m pod (the
# fault of Subject A43K above).
#
# The rule: a sighted unit with a map prop of its own model within SIGHTED_NEAR is that prop's unit. Checked
# on the captures, where the position is exact: of the captured units within NEAR of a map prop of their own
# model, CAPTURED_SHARE or more carry that prop's id (2,033 of 2,053 when this was written). SIGHTED_NEAR is
# the error of a whole-metre position (0.87 m at most from the rounding; the sightings' median against the
# captures is 1.1 m). Each prop takes one unit, the nearest. The unit is moved onto the prop.

SIGHTED = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/creature_spawns_jabbithole.json')
SIGHTED_NEAR = 1.5
CAPTURED_SHARE = 0.98


def table(index, archive, name):
    """(header, record bytes, strings' base) of a client table, for the few columns read here."""
    entry = {e.path.lower(): e for e in index.entries}['db/%s.tbl' % name]
    b = b''.join(unpack.file_data(archive, entry))
    head = GameTableHeader.from_bytes(b)
    return b, head, GameTableHeader.STRUCT_SIZE + head.record_offset


def display_models(index, archive):
    """{Creature2DisplayInfo id: model file name, lower case}: ID at 0, the assetPath00 string offset at 8."""
    b, head, base = table(index, archive, 'creature2displayinfo')
    out = {}
    for o in range(base, base + head.record_count * head.record_size, head.record_size):
        did, = struct.unpack_from('<I', b, o)
        off, = struct.unpack_from('<Q', b, o + 8)
        end = base + off
        while off and b[end:end + 2] != b'\x00\x00':
            end += 2
        if off:
            out[did] = b[base + off:end].decode('utf-16le').split('\\')[-1].lower()
    return out


def map_of_world(index, archive):
    """{world id: its map's area file prefix}, from World.assetPath (string offset at 8)."""
    b, head, base = table(index, archive, 'world')
    out = {}
    for o in range(base, base + head.record_count * head.record_size, head.record_size):
        wid, = struct.unpack_from('<I', b, o)
        off, = struct.unpack_from('<Q', b, o + 8)
        end = base + off
        while off and b[end:end + 2] != b'\x00\x00':
            end += 2
        path = b[base + off:end].decode('utf-16le').replace('\\', '/').lower() if off else ''
        if path.startswith('map/'):
            out[wid] = '%s/%s.' % (path, path.split('/')[-1])
    return out


def tiles(prefix, points):
    """The area files that hold `points`: <map>.ZZXX.area, 512 m each."""
    return {'%s%02x%02x.area' % (prefix, int((z + 32768) // 512), int((x + 32768) // 512)) for x, _y, z in points}


def same_model(records, spawns, models, reach):
    """(distance, prop id, spawn number) of every spawn and map prop of its own model within `reach`."""
    by_model = {}
    for pid, r in records.items():
        by_model.setdefault(r[1].lower(), []).append((pid, r[0]))
    return sorted((math.dist(pos, s['position']), pid, n) for n, s in enumerate(spawns)
                  for pid, pos in by_model.get(models.get(s['display_info']), ())
                  if math.dist(pos, s['position']) <= reach)


def one_each(pairs):
    """{spawn number: (distance, prop id)}: the nearest pairs first, each prop and each spawn once."""
    taken, out = set(), {}
    for d, pid, n in pairs:
        if pid not in taken and n not in out:
            taken.add(pid)
            out[n] = (d, pid)
    return out


def sighted_bindings(index_path, zones):
    """zones: {world id: the world's captured spawns}."""
    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    models, maps = display_models(index, archive), map_of_world(index, archive)

    bound = total = 0
    for world, spawns in sorted(zones.items()):
        if world not in maps:
            continue
        records = area_records(index, archive, tiles(maps[world], [s['position'] for s in spawns]))
        for n, (_d, pid) in one_each(same_model(records, spawns, models, NEAR)).items():
            total += 1
            bound += spawns[n].get('active_prop_id') == pid
    if not total or bound / total < CAPTURED_SHARE:
        sys.exit('only %d of %d captured units on a map prop of their model are bound to it' % (bound, total))

    out = []
    for z in json.load(open(SIGHTED))['zone_spawns']:
        world, spawns = z['world_id'], z['creature_spawns']
        if world not in maps or world in zones and zones[world]:
            continue
        records = area_records(index, archive, tiles(maps[world], [s['position'] for s in spawns]))
        pairs = [p for p in same_model(records, spawns, models, SIGHTED_NEAR) if not spawns[p[2]].get('active_prop_id')]
        for n, (d, pid) in sorted(one_each(pairs).items(), key=lambda e: (spawns[e[0]]['creature_id'], e[1][1])):
            pos, model, _dressing, y, _q = records[pid]
            s = spawns[n]
            out.append({'world_id': world, 'creature_id': s['creature_id'], 'position': s['position'],
                        'active_prop_id': pid, 'prop': pid, 'prop_model': model,
                        'move_to': [round(v, 3) for v in pos], 'yaw': y, 'provenance': 'derived',
                        'basis': 'Jabbithole sighting (whole metres) %.2f m from the map prop %d (%s), the model '
                                 'the unit is drawn with: bound to it and moved onto it, as %d of the %d captured '
                                 'units that stand on a map prop of their own model are bound to theirs'
                                 % (d, pid, model, bound, total)})
    return out


# -- the Transmat Terminals of a world without a capture ---------------------------------------------
#
# A Transmat Terminal (entity type 19, kept among the objects) is drawn over the Eldan gate of the client's map,
# another model: every captured one is bound to the gate nearest to it (checked below). Farside's four are
# sightings; the importer puts them on their gates (WRONG_ROWS), and here they are bound and turned as the gates are.
TERMINAL = 19
GATE = 'PRP_RezStone_EldanGate_000.m3'


def terminal_bindings(index_path, zones):
    """zones: {world id: the world's captured spawn block}."""
    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    maps = map_of_world(index, archive)

    def gates(world, units):
        records = area_records(index, archive, tiles(maps[world], [s['position'] for s in units]))
        return {pid: r for pid, r in records.items() if r[1] == GATE}

    def nearest(props, s):
        return min((math.dist(r[0], s['position']), pid) for pid, r in props.items())

    captured = 0
    for world, z in sorted(zones.items()):
        units = [s for s in z.get('object_spawns') or [] if s['entity_type'] == TERMINAL and world in maps]
        props = gates(world, units) if units else {}
        for s in units:
            if s.get('active_prop_id') in props:
                captured += 1
                if nearest(props, s)[1] != s['active_prop_id']:
                    sys.exit('captured terminal %d in world %d is bound to another gate than the nearest' % (s['creature_id'], world))
    out = []
    for z in json.load(open(SIGHTED))['zone_spawns']:
        units = [s for s in z.get('object_spawns') or [] if s['entity_type'] == TERMINAL and z['world_id'] in maps]
        props = gates(z['world_id'], units) if units else {}
        for s in sorted(units, key=lambda s: s['creature_id']):
            d, pid = nearest(props, s) if props else (math.inf, None)
            if d > 1.0:
                continue
            pos, model, _dressing, y, _q = props[pid]
            out.append({'world_id': z['world_id'], 'creature_id': s['creature_id'], 'position': s['position'],
                        'active_prop_id': pid, 'prop': pid, 'prop_model': model,
                        'move_to': [round(v, 3) for v in pos], 'yaw': y, 'provenance': 'derived',
                        'basis': 'Transmat Terminal on the Eldan gate %d of the map (%s): bound to it and turned as it '
                                 'is, as the %d captured terminals on such a gate are' % (pid, model, captured)})
    return out


# Exile Express (5181): four units stood unbound at objective markers and drew extra
# furniture. The client's Eastern.3b48.area places these props beside the markers,
# in the delivery locations named by the quest. Two markers have no nearby Pell
# bench: use the existing container and weapons crate with their matching displays.
EXILE_EXPRESS_PROPS = {
    20787: (960343, 'PRP_SanctuaryCommon_Desk_000.m3', None),
    20788: (954373, 'PRP_Container_Defiance_000.m3', 23438),
    20789: (954166, 'PRP_Table_PicnicBoardsFold_Brown_003.m3', None),
    20790: (957819, 'PRP_Crate_SmugglerWeapon_Brown_000.m3', 22594),
}


def exile_express_bindings(index_path):
    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    records = area_records(index, archive, {'map/eastern/eastern.3b48.area'})
    spawns = [s for s in json.load(open(DESIGNED))['spawns']
              if s['world_id'] == 51 and s.get('quest_id') == 5181 and s['creature_id'] in EXILE_EXPRESS_PROPS]
    out = []
    for cid, (pid, model, display) in EXILE_EXPRESS_PROPS.items():
        target = [s for s in spawns if s['creature_id'] == cid]
        if len(target) != 1 or pid not in records or records[pid][1] != model:
            sys.exit('Exile Express delivery %d: expected one designed spawn and map prop %d (%s)'
                     % (cid, pid, model))
        s = target[0]
        pos, _, _, y, _ = records[pid]
        b = {'world_id': 51, 'creature_id': cid, 'position': s['position'],
             'active_prop_id': pid, 'prop': pid, 'prop_model': model,
             'move_to': [round(v, 3) for v in pos], 'yaw': y, 'provenance': 'derived',
             'basis': 'Exile Express delivery point (%s); moved onto the furniture at the delivery location, '
                      'prop %d (%s) in Eastern.3b48.area, so the client draws one piece of furniture'
                      % (s['basis'], pid, model)}
        if display is not None:
            b['display_info'] = display
            b['basis'] += '; display %d matches this prop instead of drawing a Pell bench' % display
        out.append(b)
    return out


# -- captured units whose siblings are bound ---------------------------------------------------------
#
# The capture has the ActivePropId of 23 of the 24 Massive Skulls of Malgrave (35261, the Scientist's "Scan Massive
# Skulls"); the one in Rattlebone Sands has none (#3289). Its own model is an empty box, so the client drew the map's skull
# with no unit in it, and the unit that can be scanned was a box 4 m under the sand.
#
# The rule: an unbound captured unit that stands on a free map prop (NEAR), and whose creature has a unit in the same world
# that is bound to the map prop it stands on, is that prop's unit. The others keep what the capture says: a vent's helper or a
# caged beast stands on a prop too, but none of its kind is bound to one.


def sibling_bindings(index_path, zones, undrawn):
    """zones: {world id: the world's captured spawns}."""
    index = unpack.Index(index_path)
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    maps = map_of_world(index, archive)
    out = []
    for world, spawns in sorted(zones.items()):
        named = {s['creature_id'] for s in spawns if s.get('active_prop_id')}
        unbound = [s for s in spawns if not s.get('active_prop_id') and s['creature_id'] in named]
        if world == WORLD or world not in maps or not unbound:
            continue  # (the New Player Experience's whole world has the area rule above)
        kinds = {s['creature_id'] for s in unbound}
        kin = [s for s in spawns if s.get('active_prop_id') and s['creature_id'] in kinds]
        records = area_records(index, archive, tiles(maps[world], [s['position'] for s in unbound + kin]))
        siblings = {}
        for s in kin:
            r = records.get(s['active_prop_id'])
            if r and math.dist(r[0], s['position']) <= NEAR:
                siblings[s['creature_id']] = siblings.get(s['creature_id'], 0) + 1
        taken = {s.get('active_prop_id') for s in spawns}
        for s in sorted(unbound, key=lambda s: (s['creature_id'], s['id'])):
            near = sorted((math.dist(r[0], s['position']), pid) for pid, r in records.items() if pid not in taken)
            if s['creature_id'] not in siblings or not near or near[0][0] > NEAR or undrawn(records[near[0][1]][1]):
                continue
            d, pid = near[0]
            model = records[pid][1]
            out.append({'world_id': world, 'creature_id': s['creature_id'], 'position': s['position'],
                        'active_prop_id': pid, 'prop': pid, 'prop_model': model, 'provenance': 'derived',
                        'basis': 'capture spawn %d stands %.3f m from the map prop %d (%s) and names no prop; the capture binds '
                                 '%d of its creature to the map prop each stands on'
                                 % (s['id'], d, pid, model, siblings[s['creature_id']])})
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--index', default=os.path.join(os.environ.get('XDG_DATA_HOME', os.path.expanduser('~/.local/share')),
                                                    'bezgelor/client/Patch/ClientData.index'))
    ap.add_argument('--check', action='store_true')
    a = ap.parse_args()
    zones_all = {z['world_id']: z for z in json.load(open(SPAWNS))['zone_spawns']}
    zones = {w: z['creature_spawns'] for w, z in zones_all.items()}
    spawns = zones[WORLD]
    area, undrawn = read_area_props(a.index), undrawn_props(a.index)
    found = (bindings(read_layout(a.index, LAYOUT), spawns, placement(area, LAYOUT)) + area_bindings(area, spawns, undrawn)
             + pad_bindings(a.index) + arrival_bindings(a.index, zones, undrawn) + prop_unit_bindings(a.index)
             + exile_express_bindings(a.index) + sighted_bindings(a.index, zones)
             + terminal_bindings(a.index, zones_all) + sibling_bindings(a.index, zones, undrawn))
    doc = {'generated_by': 'tools/research/npe/prop_bindings.py', 'bindings': found,
           'designed_units': designed_screens(a.index, area) + designed_mailboxes(a.index, zones_all)}
    text = json.dumps(doc, indent=1) + '\n'
    if a.check:
        same = os.path.exists(OUT) and open(OUT).read() == text
        print(OUT, 'is current' if same else 'is stale')
        sys.exit(0 if same else 1)
    open(OUT, 'w').write(text)
    print('wrote', OUT, len(doc['bindings']), 'bindings')


if __name__ == '__main__':
    main()
