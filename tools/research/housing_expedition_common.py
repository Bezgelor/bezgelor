"""Shared helpers of the housing expedition generators (tools/research/housing_*.py; docs/research/2026-12-25-housing-expeditions.md).

A housing expedition is a small instanced dungeon for one to five players, entered from the plug of a housing plot (GitHub #152). The client
tables give its map, its public event with the objectives, its creatures, their spells and texts, and WorldLocation2 anchors. Where the units
stood comes from the sightings of Datacube, the successor of Jabbithole (https://datacube.nexus, free for non-commercial use with a link):
players' addons wrote down x and z of the units they saw. The heights are those of the map's own floors at these places. Every record carries

    provenance: derived  (client tables: the table and row are in the basis)
                reference (a public source: the source is in the basis)
                guess     (our extrapolation: the reasoning is in the basis)

`Expedition` collects one: its instance document (instances/housing-<slug>.json) and its event definition (public_event_expeditions.json).
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from shiphand_common import (DATA, ab, canonicalise, cdesc, cname, encounter, faction_of, ph, row, wl, wl_yaw,  # noqa: E402,F401
                             write_definition)

DATACUBE = 'https://datacube.nexus'
TOOLTIP = 'made for one to five players, whatever their level (text 375437)'
INSTANCE_PORTAL = 14


def facing(frm, to):
    """Yaw in degrees of a unit at `frm` that looks at `to`: 0 looks along -z, 90 along -x (`BezgelorCore.Telegraph.angle_to/2`)."""
    return round(math.degrees(math.atan2(frm[0] - to[0], frm[2] - to[2])), 1)


def seen(name, zone):
    """The basis of a place taken from the sightings."""
    return 'the sightings of "%s" in %s on Datacube (%s) (reference); the height is the map\'s own floor there (derived)' % (name, zone, DATACUBE)


class Expedition:
    def __init__(self, slug, name, world, event, zones, zone_name, plug, start_wl, party, entrance, trigger_radius, exits, sources, notes=()):
        """`party` = (lowest, highest) level of a run; `entrance` = (Creature2, InstancePortal); `exits` = [{creature, portal, at, yaw, basis, triggers, later}]."""
        self.slug, self.name, self.world, self.event, self.zones = 'housing-' + slug, name, world, event, zones
        self.asset = row('World', world)['assetPath'].replace('\\', '/')
        self.zone_name, self.plug, self.start_wl, self.party = zone_name, plug, start_wl, party
        self.entrance, self.trigger_radius, self.exits = entrance, trigger_radius, exits
        self.sources, self.notes = list(sources), list(notes)
        self.spawns, self.encounters, self.units, self.block, self.counts = [], [], [], {}, {}
        self.definition = None

    def add(self, creature, pos, yaw, basis, prov='derived', phase=0, **extra):
        """One spawn of `phase` (0: there from the start)."""
        self.counts[phase] = self.counts.get(phase, 0) + 1
        s = {'id': 'p%d-%d' % (phase, self.counts[phase]), 'creature_id': creature, 'name': cname(creature), 'position': [round(c, 2) for c in pos],
             'yaw': yaw, 'phase': phase, 'provenance': prov, 'basis': basis}
        f = faction_of(creature)
        if f:
            s['faction1'] = s['faction2'] = f
        s.update(extra)
        self.spawns.append(s)
        return s

    def document(self):
        start = {'kind': 'start', 'label': 'where players arrive', 'world_id': self.world, 'world_location_id': self.start_wl, 'position': wl(self.start_wl),
                 'yaw': wl_yaw(self.start_wl) or 0.0, 'provenance': 'derived', 'basis': 'WorldLocation2 %d, the entrance of world %d' % (self.start_wl, self.world)}
        creature, portal = self.entrance
        door = {'kind': 'housing_portal', 'label': '%s, housing plug %d' % (self.name, self.plug), 'creature_id': creature, 'instance_portal_id': portal, 'world_id': 1229,
                'dialog': False, 'provenance': 'derived',
                'basis': 'Creature2 %d "%s" with InstancePortal %d. No position: it stands on the plots that have the plug (BezgelorWorld.Housing.Expeditions). dialog false: '
                         'the expedition has no difficulties to choose from' % (creature, cdesc(creature), portal)}
        if self.trigger_radius:
            door['trigger_radius'] = self.trigger_radius
            door['basis'] += '. trigger_radius: the opening of the plug\'s model, measured (designed)'
        ways_out = []
        for x in self.exits:
            way = {'kind': 'exit_portal', 'label': 'way out', 'world_id': self.world, 'creature_id': x['creature'], 'instance_portal_id': x['portal'],
                   'position': x['at'], 'yaw': x['yaw'], 'provenance': 'reference', 'basis': x['basis']}
            way.update({k: x[k] for k in ('trigger_radius', 'triggers') if k in x})
            ways_out.append(way)
            if not x.get('later'):  # (a way out that a script opens when the run is done)
                self.add(x['creature'], x['at'], x['yaw'], x['basis'], prov='reference', entity_type=INSTANCE_PORTAL, keep_height=True)
        doc = {
            'schema': 'bezgelor.instance.v2',
            'generated_by': 'tools/research/%s.py (docs/research/2026-12-25-housing-expeditions.md)' % self.slug.replace('-', '_'),
            'slug': self.slug, 'name': self.name, 'kind': 'expedition', 'world_id': self.world, 'world_asset': self.asset, 'zone_ids': self.zones,
            'public_event_ids': [self.event],
            'level': {'party': {'min': self.party[0], 'max': self.party[1]}, 'provenance': 'derived',
                      'basis': 'the plug\'s tooltip: %s, and its creatures\' Creature2 rows run from level %d to %d (derived): a run has the level of the lowest '
                               'player of the group it was begun for, within that range (designed, docs/design/designed-values.md, "Housing expeditions")' % ((TOOLTIP,) + tuple(self.party))},
            'group_size': {'max': 5, 'provenance': 'derived', 'basis': 'the plug\'s tooltip: %s' % TOOLTIP},
            'lockout': {'period': 'none', 'provenance': 'reference',
                        'basis': 'a player of 2014 ran one expedition three times in a row (the Mayday walkthrough, https://www.youtube.com/watch?v=fb5R_NkOjFc)'},
            'spawn_source': 'instance',
            'coordinate_note': 'position = [x, y, z] with y up; yaw in degrees about +y, 0 looks along -z',
            'labels': {'derived': 'from client tables (table and row cited in basis)', 'reference': 'from a public guide, video or database (named in basis)',
                       'guess': 'extrapolated (reasoning in basis)'},
            'entrances': [start] + ways_out + [door],
            'objectives': [], 'spawns': self.spawns, 'encounters': self.encounters, 'units': self.units, 'expedition': self.block,
            'notes': self.notes, 'sources': self.sources,
        }
        return doc

    def write(self):
        path = os.path.join(DATA, 'instances', self.slug + '.json')
        doc = canonicalise(self.document())
        with open(path, 'w') as f:
            json.dump(doc, f, indent=1)
            f.write('\n')
        write_definition(self.definition)
        print('wrote %s: %d spawns, %d encounters, %d units, event %d' % (path, len(self.spawns), len(self.encounters), len(self.units), self.event))


def unit(uid, creature, spec, label, basis):
    """A scripted creature that is no encounter of its own (`BezgelorWorld.Script.EncounterSpec`, an instance's `units`)."""
    spec = dict({'leash_range': 90.0, 'events': False, 'phases': [ph(1, 100, 'guess', 'one phase')]}, **spec)
    return {'id': uid, 'name': cname(creature), 'creature_id': creature, 'provenance': 'derived', 'basis': 'Creature2 %d (%s)' % (creature, cdesc(creature)),
            'script': {'provenance': label, 'basis': basis, 'encounter': spec}}


def event_definition(event, name, basis, sequence, **extra):
    d = {'id': event, 'name': name, 'label': basis, 'start': {'kind': 'script'}, 'scope': 'instance', 'sequence': sequence}
    d.update(extra)
    return d
