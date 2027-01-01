"""Tests for jabbithole_spawns.py.

    python3 -I -m unittest discover -s tools/spawn_importer
"""

import os
import sys
import collections
import unittest
import unittest.mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jabbithole_spawns as js  # noqa: E402


def candidate(cid, **kw):
    c = {"id": cid, "factionId": 7, "creationTypeEnum": 0, "looks_veteran": False, "level_matches_jh": True,
         "display_infos": [{"displayInfoId": cid * 10, "weight": 1}]}
    c.update(kw)
    return c


class Places(unittest.TestCase):
    def test_a_pack_becomes_one_spawn_on_its_busiest_sighting(self):
        # The centre and four sightings 4.5 m round it (more than 5 m from each other): the centre is taken.
        pack = [(100.0, 0.0, 100.0), (104.5, 0.0, 100.0), (95.5, 0.0, 100.0), (100.0, 0.0, 104.5),
                (100.0, 0.0, 95.5)]
        self.assertEqual(js.places(pack, 25.0), [(100.0, 0.0, 100.0)])

    def test_packs_further_apart_than_the_spacing_each_get_a_spawn(self):
        pts = [(0.0, 0.0, 0.0), (1.0, 0.0, 0.0), (40.0, 0.0, 0.0)]
        self.assertEqual(sorted(js.places(pts, 25.0)), [(0.0, 0.0, 0.0), (40.0, 0.0, 0.0)])

    def test_a_single_sighting_is_a_spawn(self):
        self.assertEqual(js.places([(5.0, -900.5, 5.0)], 25.0), [(5.0, -900.5, 5.0)])


class Choose(unittest.TestCase):
    def test_the_veteran_twin_is_not_taken(self):
        jh = {"creature_type": "NonPlayer"}
        self.assertEqual(js.choose([candidate(1, looks_veteran=True), candidate(2)], jh)["id"], 2)

    def test_the_row_whose_levels_match_comes_first(self):
        jh = {"creature_type": "NonPlayer"}
        self.assertEqual(js.choose([candidate(1, level_matches_jh=False), candidate(2)], jh)["id"], 2)

    def test_the_creation_type_follows_the_archive_type(self):
        jh = {"creature_type": "Simple"}
        self.assertEqual(js.choose([candidate(1), candidate(2, creationTypeEnum=10)], jh)["id"], 2)


class CloseUnits(unittest.TestCase):
    CLOSE = {(1421, 500): [(10.0, -1.0, 10.0), (20.0, -2.0, 10.0), (30.0, -3.0, 10.0)]}

    def zone(self, world=1421):
        return {"world_id": world, "object_spawns": [],
                "creature_spawns": [{"id": 4, "creature_id": 500, "position": [10.0, -1.5, 11.0], "faction1": 219},
                                    {"id": 9, "creature_id": 501, "position": [20.0, -2.0, 10.0], "faction1": 7}]}

    def test_each_place_without_the_unit_gets_one(self):
        zone = self.zone()
        self.assertEqual(js.add_close_units(zone, self.CLOSE), [(500, 2)])
        added = zone["creature_spawns"][2:]
        self.assertEqual([(s["id"], s["creature_id"], s["position"], s["faction1"]) for s in added],
                         [(10, 500, [20.0, -2.0, 10.0], 219), (11, 500, [30.0, -3.0, 10.0], 219)])

    def test_a_second_run_changes_nothing(self):
        zone = self.zone()
        js.add_close_units(zone, self.CLOSE)
        self.assertEqual(js.add_close_units(zone, self.CLOSE), [])

    def test_a_place_far_over_another_is_a_place_of_its_own(self):
        close = {(1421, 500): [(10.0, 48.0, 11.0), (10.0, 5.0, 11.0)]}
        zone = self.zone()
        self.assertEqual(js.add_close_units(zone, close), [(500, 1)])
        self.assertEqual(zone["creature_spawns"][-1]["position"], [10.0, 48.0, 11.0])

    def test_another_world_is_left_alone(self):
        self.assertEqual(js.add_close_units(self.zone(world=2979), self.CLOSE), [])

    def test_an_object_spawn_gets_its_places_too(self):
        # A collectable stands in object_spawns, whose rows have no id; its display is picked again for each place.
        zone = {"world_id": 1421, "creature_spawns": [], "object_spawns": [
            {"creature_id": 500, "position": [10.0, -1.5, 10.0], "display_info": 1, "entity_type": 8}]}
        done = js.add_close_units(zone, self.CLOSE, lambda unit: [{"displayInfoId": unit * 10, "weight": 1}])
        self.assertEqual(done, [(500, 2)])
        self.assertEqual(zone["object_spawns"][1:], [
            {"creature_id": 500, "position": [20.0, -2.0, 10.0], "display_info": 5000, "entity_type": 8},
            {"creature_id": 500, "position": [30.0, -3.0, 10.0], "display_info": 5000, "entity_type": 8}])
        self.assertEqual(zone["creature_spawns"], [])

    def test_no_two_places_of_a_unit_are_one(self):
        for (world, unit), spots in js.CLOSE_UNITS.items():
            for i, p in enumerate(spots):
                for q in spots[:i]:
                    if abs(p[1] - q[1]) <= js.LEVEL_APART:
                        self.assertGreater(js.d2(p, q), js.SAME_PLACE ** 2, (world, unit, p, q))

    def test_the_committed_file_has_every_place(self):
        doc = js.json.loads(js.OUT.read_text())
        have = {}
        for zone in doc["zone_spawns"]:
            for s in zone["creature_spawns"] + zone["object_spawns"]:
                have.setdefault((zone["world_id"], s["creature_id"]), []).append(s["position"])
        for key, spots in js.CLOSE_UNITS.items():
            for p in spots:
                self.assertTrue(any(js.math.hypot(p[0] - q[0], p[2] - q[2]) <= js.SAME_PLACE
                                    and abs(p[1] - q[1]) <= js.LEVEL_APART for q in have.get(key, [])),
                                (key, p))


class RaiseSunk(unittest.TestCase):
    def test_only_the_unit_at_that_place_gets_the_height(self):
        def spawn(unit, z):
            return {"creature_id": unit, "position": [1.0, 5.0, z]}
        zone = {"world_id": 9, "creature_spawns": [spawn(1, 2.0), spawn(1, 3.0)], "object_spawns": [spawn(2, 2.0), spawn(3, 2.0)]}
        sunk = {(9, 1): {(1.0, 2.0): 5.5}, (9, 2): {(1.0, 2.0): 6.0}, (22, 3): {(1.0, 2.0): 7.0}}
        self.assertEqual(js.raise_sunk(zone, sunk), 2)
        self.assertEqual([s["position"] for s in zone["creature_spawns"] + zone["object_spawns"]],
                         [[1.0, 5.5, 2.0], [1.0, 5.0, 3.0], [1.0, 6.0, 2.0], [1.0, 5.0, 2.0]])
        self.assertEqual(js.raise_sunk(zone, sunk), 0)

    def test_the_committed_file_has_every_height(self):
        have = {(zone["world_id"], s["creature_id"], *s["position"]) for zone in js.json.loads(js.OUT.read_text())["zone_spawns"]
                for s in zone["creature_spawns"] + zone["object_spawns"]}
        for (world, unit), heights in js.SUNK.items():
            for (x, z), y in heights.items():
                self.assertIn((world, unit, x, y, z), have)


class RightRows(unittest.TestCase):
    TABLES = {"creatures": {600: {"factionId": 219}}, "displays": lambda unit: [{"displayInfoId": 6, "weight": 1}]}

    def zone(self):
        def spawn(cid, z):
            return {"creature_id": cid, "position": [1.0, 0.0, z], "display_info": 5, "faction1": 7, "faction2": 7}
        return {"world_id": 1421, "object_spawns": [], "creature_spawns": [spawn(500, 10.0), spawn(500, 90.0)]}

    def test_the_spawns_of_one_part_become_the_right_row(self):
        zone = self.zone()
        self.assertEqual(js.right_rows(zone, self.TABLES, [(1421, 500, 600, (0.0, 50.0), "")]), [(500, 600, 1)])
        self.assertEqual([(s["creature_id"], s["display_info"], s["faction1"]) for s in zone["creature_spawns"]],
                         [(600, 6, 219), (500, 5, 7)])
        self.assertEqual(js.right_rows(zone, self.TABLES, [(1421, 500, 600, (0.0, 50.0), "")]), [])

    def test_the_right_row_has_the_entity_type_of_its_own_creation_type(self):
        # As the consoles of Alpha Complex: 38552 is of type 10, 38219 of type 20.
        zone, tables = self.zone(), dict(self.TABLES, creatures={600: {"factionId": 219, "CreationTypeEnum": 20}})
        for s in zone["creature_spawns"]:
            s["entity_type"] = 10
        js.right_rows(zone, tables, [(1421, 500, 600, (0.0, 50.0), "")])
        self.assertEqual([s["entity_type"] for s in zone["creature_spawns"]], [32, 10])

    def test_a_name_of_several_units_puts_each_on_its_place(self):
        zone, tables = self.zone(), dict(self.TABLES, creatures={600: {"factionId": 219}, 601: {"factionId": 166}})
        for i, s in enumerate(zone["creature_spawns"]):
            s["id"] = i + 1
        zone["creature_spawns"].append(dict(zone["creature_spawns"][0], id=3, creature_id=7))
        wrong = [(1421, 500, [(600, (1.0, 2.0, 3.0)), (601, (4.0, 5.0, 6.0))], None, "")]
        self.assertEqual(js.right_rows(zone, tables, wrong), [(500, wrong[0][2], 2)])
        self.assertEqual([(s["id"], s["creature_id"], s["position"], s["faction1"]) for s in zone["creature_spawns"]],
                         [(3, 7, [1.0, 0.0, 10.0], 7), (4, 600, [1.0, 2.0, 3.0], 219), (5, 601, [4.0, 5.0, 6.0], 166)])
        self.assertEqual(js.right_rows(zone, tables, wrong), [])

    def test_no_right_row_leaves_them_out(self):
        zone = self.zone()
        self.assertEqual(js.right_rows(zone, self.TABLES, [(1421, 500, None, None, "")]), [(500, None, 2)])
        self.assertEqual(zone["creature_spawns"], [])

    def test_the_committed_file_has_none_of_what_is_left_out(self):
        left_out = {(world, unit, part) for world, unit, right, part, _why in js.WRONG_ROWS if right is None}
        self.assertIn((2979, 59013, None), left_out)  # what an Ikthian Vent lets out does not stand there for good
        for zone in js.json.loads(js.OUT.read_text())["zone_spawns"]:
            stand = [(s["creature_id"], s["position"][2]) for s in zone["creature_spawns"] + zone["object_spawns"]]
            for world, unit, part in left_out:  # (with a part, only the sightings between these two z are out)
                if world == zone["world_id"]:
                    there = [z for c, z in stand if c == unit and (part is None or part[0] <= z <= part[1])]
                    self.assertEqual(there, [], (world, unit))

    def test_the_right_units_are_step_7s_to_place(self):
        wrong = [(1421, 500, 600, (0.0, 50.0), ""), (1421, 500, None, None, ""), (22, 500, 700, None, ""),
                 (1421, 501, [(601, (1.0, 2.0, 3.0)), (602, (4.0, 5.0, 6.0))], None, "")]
        self.assertEqual(js.right_units(1421, wrong), {600, 601, 602})

    def test_another_world_is_left_alone(self):
        self.assertEqual(js.right_rows(self.zone(), self.TABLES, [(22, 500, None, None, "")]), [])


class Build(unittest.TestCase):
    def extract(self, **jh):
        row = {"id": "9", "name": "Sand Runt", "creature_type": "NonPlayer", "public_event_creatures_count": "0"}
        row.update(jh)
        return {
            "jh_creatures": [row],
            "creature2": [{"jh_id": 9, "candidates": [candidate(500)]}],
            "sightings": [
                {"location_type": "Creature", "location_id": 9, "x": 10, "y": -900, "z": 20,
                 "bounds_zone_id": 24, "last_seen_in": "7"},
                {"location_type": "Creature", "location_id": 9, "x": 3000, "y": -900, "z": 20,
                 "bounds_zone_id": None, "last_seen_in": "7"},
                {"location_type": "Creature", "location_id": 9, "x": 500, "y": -900, "z": 20,
                 "bounds_zone_id": 24, "last_seen_in": "3"},
            ],
        }

    def test_a_sighting_becomes_a_spawn_half_a_metre_lower(self):
        zone, skipped = js.build(self.extract())
        [spawn] = zone["creature_spawns"]
        self.assertEqual(spawn["creature_id"], 500)
        self.assertEqual(spawn["position"], [10.0, -900.5, 20.0])
        self.assertEqual(spawn["display_info"], 5000)
        self.assertEqual((spawn["faction1"], spawn["faction2"]), (7, 7))
        self.assertEqual(zone["world_id"], 1421)
        self.assertEqual(skipped, [])

    def test_what_a_script_brought_is_left_out(self):
        zone, skipped = js.build(self.extract(name="Summoned Razortail"))
        self.assertEqual(zone["creature_spawns"], [])
        self.assertEqual(skipped[0]["creature_id"], 500)

    def test_a_public_event_unit_is_left_out(self):
        zone, skipped = js.build(self.extract(public_event_creatures_count="2"))
        self.assertEqual(zone["creature_spawns"], [])
        self.assertEqual(skipped[0]["reason"], "public event unit")

    def test_a_gathering_event_unit_is_left_out(self):
        # A Wurm Tunnel (35379) seen where a wurm was killed: the server opens it, it is no spawn.
        ex = self.extract(name="Wurm Tunnel")
        ex["creature2"][0]["candidates"] = [candidate(35379)]
        zone, skipped = js.build(ex)
        self.assertEqual(zone["creature_spawns"], [])
        self.assertEqual(skipped[0]["creature_id"], 35379)
        self.assertTrue(skipped[0]["reason"].startswith("gathering event unit"))

    def test_a_gathering_node_is_an_object_spawn(self):
        ex = self.extract(creature_type="Harvest")
        ex["creature2"][0]["candidates"] = [candidate(600, creationTypeEnum=5)]
        zone, _ = js.build(ex)
        self.assertEqual(zone["creature_spawns"], [])
        self.assertEqual([(s["creature_id"], s["entity_type"]) for s in zone["object_spawns"]], [(600, 5)])


class ClearPlaces(unittest.TestCase):
    PLACES = [(9, 0.0, 0.0, 17.0, {5}, "")]

    def test_only_who_stands_there_stays(self):
        zone = {"world_id": 9, "creature_spawns": [
            {"creature_id": c, "position": [x, 3.0, 0.0]} for c, x in ((5, 1.0), (6, 16.0), (6, 18.0))]}
        self.assertEqual(js.clear_places(zone, self.PLACES), 1)
        self.assertEqual([s["position"][0] for s in zone["creature_spawns"]], [1.0, 18.0])
        self.assertEqual(js.clear_places(zone, self.PLACES), 0)

    def test_another_world_is_left_alone(self):
        zone = {"world_id": 8, "creature_spawns": [{"creature_id": 6, "position": [1.0, 3.0, 0.0]}]}
        self.assertEqual(js.clear_places(zone, self.PLACES), 0)


class PluralNames(unittest.TestCase):
    """A unit whose client name carries its plural has no row in the extract (step 10, #3892)."""
    PLURAL = {(9, 600): ((40, 41), [(10.0, -1.0, 10.0), (50.0, -2.0, 10.0)])}
    CRATES = {(9, 602): ((43,), [(10.0, -1.0, 10.0), (26.0, -2.0, 10.0)])}
    TABLES = {"creatures": {600: {"factionId": 310}, 602: {"CreationTypeEnum": 8, "factionId": 219}},
              "displays": lambda unit: [{"displayInfoId": 6, "weight": 1}]}

    def zone(self, world=9):
        return {"world_id": world, "object_spawns": [], "creature_spawns": [
            {"id": 4, "creature_id": 600, "position": [10.0, -1.5, 11.0]},
            {"id": 7, "creature_id": 601, "position": [50.0, -2.0, 10.0]}]}

    def test_each_place_without_the_unit_gets_one(self):
        zone = self.zone()
        self.assertEqual(js.add_plural_names(zone, self.TABLES, self.PLURAL), [(600, 1)])
        [new] = zone["creature_spawns"][2:]
        self.assertEqual(new, {
            "id": 8, "entity_type": 0, "creature_id": 600, "quest_checklist_idx": 0, "position": [50.0, -2.0, 10.0],
            "rotation": [0.0, 0.0, 0.0], "area_id": 0, "display_info": 6, "outfit_info": 0, "faction1": 310,
            "faction2": 310, "respawn_time_ms": js.RESPAWN_MS, "patrol_path_id": None})

    def test_an_object_goes_to_the_objects(self):
        # As the Stolen Munitions of 7463: the client's table says CreationTypeEnum 8, a collectable.
        zone = self.zone()
        self.assertEqual(js.add_plural_names(zone, self.TABLES, self.CRATES), [(602, 2)])
        self.assertEqual(len(zone["creature_spawns"]), 2)
        self.assertEqual(zone["object_spawns"], [
            {"creature_id": 602, "position": [x, y, 10.0], "rotation": [0.0, 0.0, 0.0], "display_info": 6,
             "entity_type": 8} for x, y in ((10.0, -1.0), (26.0, -2.0))])

    def test_a_second_run_changes_nothing(self):
        zone = self.zone()
        for plural in (self.PLURAL, self.CRATES):
            js.add_plural_names(zone, self.TABLES, plural)
            self.assertEqual(js.add_plural_names(zone, self.TABLES, plural), [])

    def test_another_world_is_left_alone(self):
        self.assertEqual(js.add_plural_names(self.zone(world=8), self.TABLES, self.PLURAL), [])

    def test_its_archive_rows_are_no_longer_left_out_in_that_world(self):
        rows = [{"jh_id": 40, "world_id": 9}, {"jh_id": 41, "world_id": 9}, {"jh_id": 42, "world_id": 9},
                {"jh_id": 40, "world_id": 8}, {"jh_id": 40}, {"creature_id": 58829, "world_id": 9}]
        self.assertEqual(js.still_left_out(rows, self.PLURAL), rows[2:])

    def test_the_places_keep_the_spacing_of_their_kind(self):
        # Creatures step 2's; objects that stand still may be nearer (step 6), but two sightings of one are one.
        objects = {(2997, 36211): 2.5}
        for key, (_archive, spots) in js.PLURAL_NAMES.items():
            for i, p in enumerate(spots):
                for q in spots[:i]:
                    self.assertGreater(js.d2(p, q), objects.get(key, js.SPACING) ** 2, (key, p, q))

    def test_the_committed_file_has_every_place_and_leaves_none_of_them_out(self):
        doc = js.json.loads(js.OUT.read_text())
        self.assertEqual(js.still_left_out(doc["skipped"]), doc["skipped"])
        zones = {z["world_id"]: z["creature_spawns"] + z["object_spawns"] for z in doc["zone_spawns"]}
        for (world, unit), (_archive, spots) in js.PLURAL_NAMES.items():
            have = sorted(tuple(s["position"]) for s in zones[world] if s["creature_id"] == unit)
            self.assertEqual(have, sorted(spots), (world, unit))


class SharedPlaces(unittest.TestCase):
    """Units that stood at the same places one at a time, each imported for itself (step 11)."""
    SHARED = {(9, (5, 6)): [(5, 0.0, 0.0), (6, 40.0, 0.0)]}

    def zone(self, world=9):
        return {"world_id": world, "creature_spawns": [
            {"creature_id": c, "position": [x, 3.0, 0.0]}
            for c, x in ((5, 0.0), (5, 2.0), (6, 0.0), (6, 40.0), (5, 40.0), (7, 0.0))]}

    def test_only_the_unit_named_for_a_place_stays(self):
        zone = self.zone()
        self.assertEqual(js.share_places(zone, self.SHARED), [((5, 6), 3, 0)])
        self.assertEqual([(s["creature_id"], s["position"][0]) for s in zone["creature_spawns"]],
                         [(5, 0.0), (6, 40.0), (7, 0.0)])
        self.assertEqual(js.share_places(zone, self.SHARED), [])

    def test_another_world_is_left_alone(self):
        self.assertEqual(js.share_places(self.zone(world=8), self.SHARED), [])

    def test_a_unit_beside_its_spot_is_put_on_it(self):
        zone, shared = self.zone(), {(9, (5, 6)): [(5, 0.0, 0.0), (5, 3.0, 1.0, 2.5), (6, 40.0, 0.0)]}
        self.assertEqual(js.share_places(zone, shared), [((5, 6), 2, 1)])
        self.assertEqual([(s["creature_id"], s["position"]) for s in zone["creature_spawns"]],
                         [(5, [0.0, 3.0, 0.0]), (5, [3.0, 2.5, 1.0]), (6, [40.0, 3.0, 0.0]), (7, [0.0, 3.0, 0.0])])
        self.assertEqual(js.share_places(zone, shared), [])

    def test_a_spot_without_a_unit_near_it_is_an_error(self):
        with self.assertRaisesRegex(ValueError, "5 .*100"):
            js.share_places(self.zone(), {(9, (5, 6)): [(5, 100.0, 0.0)]})

    def test_the_committed_file_has_every_place_and_no_other(self):
        zones = {z["world_id"]: z["creature_spawns"] for z in js.json.loads(js.OUT.read_text())["zone_spawns"]}
        for (world, units), stay in js.SHARED_PLACES.items():
            have = sorted((s["creature_id"], s["position"][0], s["position"][2])
                          for s in zones[world] if s["creature_id"] in units)
            self.assertEqual(have, sorted(spot[:3] for spot in stay), (world, units))


class OfOneName(unittest.TestCase):
    """Two units of one name: the first has every sighting (step 5)."""

    def tables(self, quests, objectives, **creatures):
        rows = {1: {"factionId": 219}, 2: {"factionId": 219}, 10: {"factionId": 170}, 11: {"factionId": 171}}
        for c, row in creatures.items():
            rows[int(c[1:])].update(row)
        return {"creatures": rows, "quests": {q["ID"]: q for q in quests},
                "objectives": {o["ID"]: o for o in objectives},
                "locations": {5: {"position0": 0.0, "position2": 0.0, "radius": 50.0, "worldId": 9},
                              6: {"position0": 500.0, "position2": 0.0, "radius": 50.0, "worldId": 9}},
                "groups": {7: {"type": 1, "data0": 2}, 8: {"type": 1, "data0": 1}},
                "displays": lambda c: [{"displayInfoId": c * 100, "weight": 1}],
                "name": lambda c: "Explorer" if c < 10 else "Guard %d" % c}

    def zone(self, *spawns):
        return {"world_id": 9, "object_spawns": [], "creature_spawns": [
            {"id": i + 1, "entity_type": 0, "creature_id": c, "position": [x, 0.0, 0.0], "display_info": 0,
             "faction1": f, "faction2": f} for i, (c, x, f) in enumerate(spawns)]}

    def units(self, zone):
        return [(s["creature_id"], s["position"][0]) for s in zone["creature_spawns"]]

    QUESTS = [{"ID": 20, "questPlayerFactionEnum": 1, "objective0": 30},
              {"ID": 21, "questPlayerFactionEnum": 0, "objective0": 31}]
    STEPS = [{"ID": 30, "type": 23, "data": 7, "targetGroupIdRewardPane": 8, "worldLocationsIdIndicator00": 5},
             {"ID": 31, "type": 23, "data": 8, "worldLocationsIdIndicator00": 6}]


class Share(OfOneName):
    def test_a_step_s_unit_gets_the_sightings_in_its_marker(self):
        # As 7103: the reward pane names the other side's unit; the step's own group decides.
        zone = self.zone((1, 10.0, 219), (1, 510.0, 219), (1, 200.0, 219))
        done = js.share_sightings(zone, self.tables(self.QUESTS, self.STEPS))
        self.assertEqual(self.units(zone), [(2, 10.0), (1, 510.0), (1, 200.0)])
        self.assertEqual(zone["creature_spawns"][0]["display_info"], 200)
        self.assertEqual(done, [(2, 1, "b", 1)])
        self.assertEqual(js.share_sightings(zone, self.tables(self.QUESTS, self.STEPS)), [])

    def test_the_other_unit_s_own_marker_keeps_its_sightings(self):
        steps = [self.STEPS[0], dict(self.STEPS[1], worldLocationsIdIndicator00=5)]
        zone = self.zone((1, 10.0, 219))
        self.assertEqual(js.share_sightings(zone, self.tables(self.QUESTS, steps)), [])

    def test_a_unit_no_quest_of_the_world_names_gives_all(self):
        zone = self.zone((1, 10.0, 219), (1, 200.0, 219))
        js.share_sightings(zone, self.tables(self.QUESTS[:1], self.STEPS))
        self.assertEqual(self.units(zone), [(2, 10.0), (2, 200.0)])

    def test_a_step_s_units_of_another_name_do_not_stand_in_for_it(self):
        # As 7068: the step's Skeech stand in its marker, its Stolen Supplies nowhere.
        tables = self.tables(self.QUESTS[:1], self.STEPS)
        tables["groups"][7]["data1"] = 10
        zone = self.zone((10, 5.0, 170), (1, 10.0, 219))
        self.assertEqual(js.share_sightings(zone, tables), [(2, 1, "b", 1)])
        self.assertEqual(self.units(zone), [(10, 5.0), (2, 10.0)])
        self.assertEqual(js.share_sightings(zone, tables), [])

    def test_a_unit_placed_by_design_stays_there(self):
        zone = self.zone((1, 10.0, 219))
        self.assertEqual(js.share_sightings(zone, self.tables(self.QUESTS, self.STEPS), frozenset({2})), [])

    def test_units_shown_to_one_faction_each_stand_on_the_same_spots(self):
        tables = self.tables(self.QUESTS, self.STEPS, c1={"prerequisiteIdVisibility": 19},
                             c2={"prerequisiteIdVisibility": 18})
        zone = self.zone((1, 10.0, 219), (1, 510.0, 219))
        js.share_sightings(zone, tables)
        self.assertEqual(self.units(zone), [(1, 10.0), (1, 510.0), (2, 10.0), (2, 510.0)])
        self.assertEqual([s["id"] for s in zone["creature_spawns"]], [1, 2, 3, 4])

    def test_a_giver_stands_in_its_faction_s_camp(self):
        steps = [dict(o, type=2, data=0) for o in self.STEPS]
        tables = self.tables(self.QUESTS, steps, c1={"questIdGiven00": 21}, c2={"questIdGiven00": 20})
        zone = self.zone((1, 500.0, 219), (1, 0.0, 219), (11, 505.0, 171), (10, 5.0, 170))
        self.assertEqual(js.share_sightings(zone, tables), [(2, 1, "c", 1)])
        self.assertEqual(self.units(zone)[:2], [(1, 500.0), (2, 0.0)])

    def test_a_giver_seen_once_is_not_taken_away(self):
        steps = [dict(o, type=2, data=0) for o in self.STEPS]
        tables = self.tables(self.QUESTS, steps, c1={"questIdGiven00": 21}, c2={"questIdGiven00": 20})
        self.assertEqual(js.share_sightings(self.zone((1, 0.0, 219), (10, 5.0, 170)), tables), [])

    def test_a_named_door_stands_at_its_own_marker(self):
        # As Drybore Hollow (#3166): three entrances of one name, all seen as the first.
        zone, tables = self.zone((1, 501.0, 219), (1, 2.0, 219), (1, 200.0, 219)), self.tables([], [])
        with unittest.mock.patch.dict(js.NAMED_DOORS, {9: [(2, 1, 5)]}):
            self.assertEqual(js.share_sightings(zone, tables), [(2, 1, "d", 1)])
            self.assertEqual(self.units(zone), [(1, 501.0), (2, 2.0), (1, 200.0)])
            self.assertEqual(js.share_sightings(zone, tables), [])

    def test_a_lone_boss_keeps_its_busiest_place_at_the_marker(self):
        # As Rotter the Undying (#3166): the first place inside the marker stays, one outside it and a second one go.
        zone, tables = self.zone((1, 90.0, 219), (1, 4.0, 219), (1, 0.0, 219), (10, 90.0, 170)), self.tables([], [])
        with unittest.mock.patch.dict(js.ONE_PLACE, {9: [(1, 5)]}):
            self.assertEqual(js.share_sightings(zone, tables), [(1, 1, "e, left out", 2)])
            self.assertEqual(self.units(zone), [(1, 4.0), (10, 90.0)])
            self.assertEqual(js.share_sightings(zone, tables), [])


class Twins(OfOneName):
    """Two units of one name in a world of two halves, one for each side (rule f of step 5): the Dominion's (2) is counted in
    the circle round 0, the Exiles' (1) in the one round 500."""
    GATES = {"prerequisites": {8: {"prerequisiteTypeId0": 250, "prerequisiteComparisonId0": 1, "value0": 166},
                               9: {"prerequisiteTypeId1": 6, "objectId1": 21},
                               10: {"prerequisiteTypeId0": 11, "objectId0": 8}}}
    OWN = {"c1": {"prerequisiteIdActivate00": 9}, "c2": {"prerequisiteIdActivate00": 10}}

    def setUp(self):
        patch = unittest.mock.patch.object(js, "TWIN_WORLDS", (9,))
        patch.start()
        self.addCleanup(patch.stop)

    def tables(self, quests, objectives, **creatures):
        return dict(super().tables(quests, objectives, **creatures), **self.GATES)

    def twins(self, *spawns, steps=None, **creatures):
        zone = self.zone(*spawns)
        return zone, self.tables(self.QUESTS, steps or self.STEPS, **(creatures or self.OWN))

    def test_a_sighting_is_the_unit_s_whose_places_are_nearer(self):
        # In the circle, 70 m from its edge, in the other's circle, and nearer to the other's edge.
        zone, tables = self.twins((1, 10.0, 219), (1, 120.0, 219), (1, 510.0, 219), (1, 390.0, 219))
        self.assertEqual(js.share_twins(zone, tables), [(2, 1, "f", 2)])
        self.assertEqual(self.units(zone), [(2, 10.0), (2, 120.0), (1, 510.0), (1, 390.0)])
        self.assertEqual(zone["creature_spawns"][0]["display_info"], 200)
        self.assertEqual(js.share_twins(zone, tables), [])

    def test_a_sighting_far_from_both_stays(self):
        zone, tables = self.twins((1, -151.0, 219), (1, -150.0, 219))
        js.share_twins(zone, tables)
        self.assertEqual(self.units(zone), [(1, -151.0), (2, -150.0)])

    def test_a_step_that_names_both_units_is_a_place_of_its_own_side_s(self):
        # As "Flamewalker Relics": the Exiles' group names the Dominion's unit too.
        zone, tables = self.twins((1, 510.0, 219), (2, 520.0, 219))
        tables["groups"][8]["data1"] = 2
        self.assertEqual(js.share_twins(zone, tables), [(1, 2, "f", 1)])
        self.assertEqual(self.units(zone), [(1, 510.0), (1, 520.0)])

    def test_who_takes_a_quest_in_stands_at_the_quest_s_place(self):
        steps = [dict(o, type=2, data=0) for o in self.STEPS]
        zone, tables = self.twins((1, 10.0, 466), (1, 510.0, 466), steps=steps,
                                  c1={"questIdReceive00": 21}, c2={"questIdReceive00": 20})
        tables["quests"] = {20: dict(self.QUESTS[0], WorldLocation2IdReceiver=5),
                            21: dict(self.QUESTS[1], worldLocation2IdAltReceiver01=6)}
        self.assertEqual(js.share_twins(zone, tables), [(2, 1, "f", 1)])
        self.assertEqual(self.units(zone), [(2, 10.0), (1, 510.0)])

    def test_the_other_places_the_tables_name(self):
        # A datacube's, a Soldier's beacon's mission's, an experiment's mission's, a challenge's and a depot's place.
        nobody = [dict(o, type=2, data=0) for o in self.STEPS]
        for of in (lambda n: {"datacubeId": n}, lambda n: {"pathMissionIdSoldier": n + 2},
                   lambda n: {"pathScientistExperimentationId": n + 6}, lambda n: {"description": "Farside - Ch%d" % (n + 950)},
                   lambda n: {"depot": n}):
            with self.subTest(of(1)):
                zone, tables = self.twins((1, 10.0, 219), (1, 510.0, 219), steps=nobody,
                                          c1=dict(self.OWN["c1"], **of(1)), c2=dict(self.OWN["c2"], **of(2)))
                tables["cubes"] = {1: {"worldLocation2Id": 6}, 2: {"worldLocation2Id": 5}}
                tables["missions"] = {3: {"worldLocation2Id00": 6}, 4: {"worldLocation2Id00": 5},
                                      5: {"pathMissionTypeEnum": 22, "objectId": 7, "worldLocation2Id00": 6},
                                      6: {"pathMissionTypeEnum": 22, "objectId": 8, "worldLocation2Id00": 5},
                                      7: {"pathMissionTypeEnum": 2, "objectId": 7, "worldLocation2Id00": 5}}
                tables["challenges"] = {951: {"worldLocation2IdIndicator": 6}, 952: {"worldLocation2IdIndicator": 5}}
                if "depot" in of(1):
                    tables["improvements"] = {1: {"creature2IdDepot": 1, "worldLocation2IdDisplayPoint": 6},
                                              2: {"creature2IdDepot": 2, "worldLocation2IdDisplayPoint": 5}}
                self.assertEqual(js.share_twins(zone, tables), [(2, 1, "f", 1)])
                self.assertEqual(self.units(zone), [(2, 10.0), (1, 510.0)])

    def test_two_units_of_one_side_are_not_told_apart(self):
        zone, tables = self.twins((1, 10.0, 219))
        tables["creatures"][3] = dict(tables["creatures"][2])
        tables["groups"][7]["data1"] = 3
        self.assertEqual(js.share_twins(zone, tables), [])

    def test_a_name_left_alone_and_another_world(self):
        zone, tables = self.twins((1, 10.0, 219))
        with unittest.mock.patch.dict(js.TWINS_LEFT, {"Explorer": ""}):
            self.assertEqual(js.share_twins(zone, tables), [])
        with unittest.mock.patch.object(js, "TWIN_WORLDS", (1421,)):
            self.assertEqual(js.share_twins(zone, tables), [])

    def test_whose_a_unit_is(self):
        _, tables = self.twins(c1={"prerequisiteIdActivate00": 9, "factionId": js.DOMINION}, c2={"factionId": js.DOMINION},
                               c10={"questIdGiven00": 21}, c11={"prerequisiteIdActivate00": 8, "prerequisiteIdVisibility": 9})
        sides = js.Sides(tables)
        # A quest's state before its faction; its faction; the quests it gives before its faction; both sides: nobody's.
        self.assertEqual([sides.unit(c) for c in (1, 2, 10, 11)], [js.EXILE, js.DOMINION, js.EXILE, None])
        tables["cubes"] = {1: {"datacubeFactionEnum": 1}, 2: {"datacubeFactionEnum": 2}, 3: {"datacubeFactionEnum": 0}}
        for cube, side in ((1, js.EXILE), (2, js.DOMINION), (3, js.EXILE)):
            tables["creatures"][11] = {"datacubeId": cube, "factionId": js.EXILE}
            self.assertEqual(sides.unit(11), side)


class Transients(unittest.TestCase):
    """Units an ability makes for a while (step 10)."""

    def tables(self, objectives=(), **descriptions):
        return {"creatures": {int(c[1:]): {"description": d} for c, d in descriptions.items()},
                "objectives": {o["ID"]: o for o in objectives}, "groups": {}, "name": lambda c: "Unit %d" % c}

    def zone(self, *units, world_id=2997):
        return {"world_id": world_id, "object_spawns": [],
                "creature_spawns": [{"id": i + 1, "creature_id": c} for i, c in enumerate(units)]}

    def test_an_ability_s_unit_is_left_out_and_recorded_once(self):
        zone = self.zone(1, 2, 1, 3)
        tables = self.tables(c1="[SPELL](ct) Warbot - Anchor", c2="Warbot [CB-CBC]", c3="(ct) Shock Wave - Orbitog")
        skipped = js.leave_out_transients(zone, tables)
        self.assertEqual([s["creature_id"] for s in zone["creature_spawns"]], [2])
        self.assertEqual([(e["creature_id"], e["world_id"]) for e in skipped], [(1, 2997), (3, 2997)])
        self.assertEqual(js.leave_out_transients(zone, tables), [])

    def test_a_creature_from_a_combat_template_stays(self):
        zone = self.zone(1)
        self.assertEqual(js.leave_out_transients(zone, self.tables(c1="Guard - [GUARDTEMPLATE](ct) PvE Chua")), [])
        self.assertEqual(len(zone["creature_spawns"]), 1)

    def test_what_players_set_up_for_others_stays(self):
        zone = self.zone(28142, 25857, 59334, 70317)
        tables = self.tables(c28142="Settler's Campfire - Tier 1", c59334="LB0004 - Soldier - Path Ability - Supply Drop",
                             c25857="Settler Template - Improvement - Activate - Move Speed", c70317="Toy - Boom-box")
        self.assertEqual(js.leave_out_transients(zone, tables), [])
        self.assertEqual(len(zone["creature_spawns"]), 4)

    def test_a_named_unit_is_left_out(self):
        zone = self.zone(33916)
        [entry] = js.leave_out_transients(zone, self.tables(c33916="Tether Anchor"))
        self.assertEqual(zone["creature_spawns"], [])
        self.assertIn("Tether", entry["reason"])

    def test_a_plant_that_comes_out_of_a_harvest_is_left_out(self):
        zone = self.zone(1, 2, 3, 4, 5)
        tables = self.tables(c1="Budding Stoutroot - Harvesting - Farming - Random Add",
                             c2="Budding Logicleaf - Harvesting - Farming - Global Add",
                             c3="Budding Octopod - Harvesting - Farming - Add",
                             c4="Stoutroot - Harvesting - Farming - Normal Node",
                             c5="Additional Farmhand - Harvesting - Farming")
        skipped = js.leave_out_transients(zone, tables)
        self.assertEqual([s["creature_id"] for s in zone["creature_spawns"]], [4, 5])
        self.assertEqual([e["creature_id"] for e in skipped], [1, 2, 3])
        self.assertIn("Megatech Station", skipped[0]["reason"])
        [entry] = js.leave_out_transients(self.zone(1, world_id=1658), tables)
        self.assertIn("not checked in a recording", entry["reason"])

    def test_a_unit_a_quest_step_counts_stays(self):
        zone = self.zone(1)
        step = {"ID": 5, "type": 2, "data": 1}
        self.assertEqual(js.leave_out_transients(zone, self.tables([step], c1="[SUMMON](ct) Beast")), [])
        self.assertEqual(len(zone["creature_spawns"]), 1)


class Unseen(unittest.TestCase):
    """Units no recording of the live game shows at their place (step 13)."""

    ROWS = {9: [(5, 100, 0, "A 0/300")]}

    def zone(self, world=9):
        spawns = [(5, 100.0), (5, 101.0), (6, 100.0), (5, 0.0)]
        return {"world_id": world, "object_spawns": [], "creature_spawns": [
            {"id": i + 1, "creature_id": c, "position": [x, 3.0, 0.0]} for i, (c, x) in enumerate(spawns)]}

    def left(self, zone):
        return [(s["creature_id"], s["position"][0]) for s in zone["creature_spawns"]]

    def test_only_that_unit_at_that_place_goes(self):
        zone = self.zone()
        self.assertEqual(js.leave_out_unseen(zone, self.ROWS), collections.Counter({5: 1}))
        self.assertEqual(self.left(zone), [(5, 101.0), (6, 100.0), (5, 0.0)])

    def test_a_second_run_changes_nothing(self):
        zone = self.zone()
        js.leave_out_unseen(zone, self.ROWS)
        self.assertEqual(js.leave_out_unseen(zone, self.ROWS), {})
        self.assertEqual(len(zone["creature_spawns"]), 3)

    def test_another_world_is_left_alone(self):
        zone = self.zone(world=8)
        self.assertEqual(js.leave_out_unseen(zone, self.ROWS), {})
        self.assertEqual(len(zone["creature_spawns"]), 4)

    def test_every_row_keeps_to_the_rule_it_was_made_by(self):
        """Under a fifth of the frames of every recording; two recordings, or 100 frames of one; an attacker of a holdout needs neither."""
        for world, rows in js.UNSEEN.items():
            self.assertEqual(len(rows), len({row[:3] for row in rows}))
            for unit, x, z, frames in rows:
                seen = [tuple(map(int, f.split()[1].split("/"))) for f in frames.split(", ")]
                self.assertTrue(all(dots < 0.2 * n for dots, n in seen), (world, unit, x, z))
                self.assertTrue(unit in js.HOLDOUT_2223 or len(seen) > 1 or seen[0][1] >= 100, (world, unit, x, z))

    def test_the_committed_file_has_none_of_them(self):
        zones = {z["world_id"]: z["creature_spawns"] for z in js.json.loads(js.OUT.read_text())["zone_spawns"]}
        for table in (js.UNSEEN, js.HOLDOUT_ATTACKERS):
            for world, rows in table.items():
                have = {(s["creature_id"], s["position"][0], s["position"][2]) for s in zones[world]}
                self.assertEqual([row for row in rows if row[:3] in have], [])

    def test_both_tables_are_read_without_a_word(self):
        """The importer itself names no table: the recordings' rows and the attackers of the defence fights both go."""
        for table in (js.UNSEEN, js.HOLDOUT_ATTACKERS):
            unit, x, z = table[1421][0][:3]
            zone = {"world_id": 1421, "object_spawns": [], "creature_spawns": [
                {"id": 1, "creature_id": unit, "position": [float(x), 3.0, float(z)]}]}
            self.assertEqual(js.leave_out_unseen(zone), {unit: 1})

    def test_every_attacker_names_its_fight_and_what_it_rests_on(self):
        """A recording of the place before the fight, or the client's text and our own holdout: then the row says that none was found."""
        for world, rows in js.HOLDOUT_ATTACKERS.items():
            self.assertEqual(len(rows), len({row[:3] for row in rows}))
            for unit, x, z, fight, basis in rows:
                self.assertRegex(fight, r"^[MQ]\d+/[MQ]\d+ \w")
                self.assertRegex(basis, r"^(recording: .*youtube\.com/watch\?v=[\w-]{11}&t=\d+|client text and our own holdout, no recording found)", (unit, x, z))


if __name__ == "__main__":
    unittest.main()


class Sides(unittest.TestCase):
    """A unit with a Dominion and an Exile row of one name stands as the row of the camp it is seen in (#2639)."""

    def sighting(self, jh_id, x, z):
        return {"location_type": "Creature", "location_id": jh_id, "x": x, "y": -900, "z": z,
                "bounds_zone_id": 24, "last_seen_in": "7"}

    def extract(self):
        rows = [{"id": "1", "name": "Scanbot", "creature_type": "NonPlayer", "public_event_creatures_count": "0"},
                {"id": "2", "name": "Exile Guard", "creature_type": "NonPlayer", "public_event_creatures_count": "0"},
                {"id": "3", "name": "Dominion Guard", "creature_type": "NonPlayer",
                 "public_event_creatures_count": "0"}]
        return {
            "jh_creatures": rows,
            "creature2": [
                {"jh_id": 1, "candidates": [candidate(62315, factionId=170), candidate(62316, factionId=171),
                                            candidate(13111, factionId=219, level_matches_jh=False)]},
                {"jh_id": 2, "candidates": [candidate(56487, factionId=171)]},
                {"jh_id": 3, "candidates": [candidate(56488, factionId=170)]},
            ],
            # an Exile camp at x 0 and a Dominion camp at x 1000, a scanbot in each and one far from both
            "sightings": [self.sighting(2, 0, 0), self.sighting(3, 1000, 0), self.sighting(1, 20, 10),
                          self.sighting(1, 1010, 30), self.sighting(1, 5000, 0)],
        }

    def test_each_camp_gets_its_own_side_s_row(self):
        zone, _ = js.build(self.extract(), world_id=2997, zone_name="Crimson Badlands")
        by_x = {s["position"][0]: (s["creature_id"], s["faction1"]) for s in zone["creature_spawns"]}
        self.assertEqual(by_x[20.0], (62316, 171))
        self.assertEqual(by_x[1010.0], (62315, 170))

    def test_far_from_any_camp_the_row_stays_the_one_chosen(self):
        zone, _ = js.build(self.extract(), world_id=2997, zone_name="Crimson Badlands")
        self.assertIn((5000.0, 62315), [(s["position"][0], s["creature_id"]) for s in zone["creature_spawns"]])

    def test_a_row_of_one_side_only_has_no_twin(self):
        jh = {"creature_type": "NonPlayer"}
        self.assertIsNone(js.side_twins([candidate(56487, factionId=171)], candidate(56487, factionId=171), jh))


class Worlds(unittest.TestCase):
    def zone(self, world_id, n):
        return {"world_id": world_id, "zone_name": str(world_id), "creature_spawns": [{"id": n}],
                "resource_spawns": [], "object_spawns": []}

    def test_a_run_replaces_its_world_and_keeps_the_others(self):
        doc = {"zone_spawns": [self.zone(1421, 1), self.zone(2979, 1)],
               "skipped": [{"jh_id": 1, "reason": "x"}, {"jh_id": 2, "reason": "y", "world_id": 2979}]}
        zones, skipped = js.merge(doc, self.zone(2979, 2), [{"jh_id": 3, "reason": "z", "world_id": 2979}])
        self.assertEqual([(z["world_id"], z["creature_spawns"][0]["id"]) for z in zones], [(1421, 1), (2979, 2)])
        self.assertEqual([e["jh_id"] for e in skipped], [1, 3])

    def test_a_new_world_is_added_in_order(self):
        zones, _ = js.merge({"zone_spawns": [self.zone(2979, 1)], "skipped": []}, self.zone(1421, 1), [])
        self.assertEqual([z["world_id"] for z in zones], [1421, 2979])

    def test_another_world_s_left_out_entries_name_it(self):
        self.assertEqual(js.tag({"jh_id": 1}, 2979), {"jh_id": 1, "world_id": 2979})
        self.assertEqual(js.tag({"jh_id": 1}, 1421), {"jh_id": 1})

    def test_the_quests_of_the_world_placed_choose_the_row(self):
        extract = {"jh_creatures": [{"id": "5", "name": "Guard", "creature_type": "NonPlayer"}],
                   "creature2": [{"jh_id": 5, "candidates": [candidate(1), candidate(2)]}],
                   "quest_creatures": [{"creature2_id": 2, "role": "giver", "quest_id": 9}],
                   "sightings": [{"location_type": "Creature", "location_id": 5, "x": 1, "y": -900, "z": 1,
                                  "bounds_zone_id": 4197, "last_seen_in": "7"}]}
        zone, _ = js.build(extract, world_id=2979, zone_name="Star-Comm Basin")
        self.assertEqual((zone["world_id"], zone["creature_spawns"][0]["creature_id"]), (2979, 2))
