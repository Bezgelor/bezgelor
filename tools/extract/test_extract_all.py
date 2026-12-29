"""Tests for extract_all.py.

    python3 -I -m unittest discover -s tools/extract

No client is needed: the table extractor is replaced by a stub, so the tests
cover the mechanism (which files are produced, the raw/split writing format,
the manifest and the --check comparison), not the client tables themselves.
"""

import json
import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import extract_all  # noqa: E402
import extract_game_data  # noqa: E402


class TransformItem(unittest.TestCase):
    def test_item_source_id_is_emitted(self):
        # The item display lookup (Store.get_item_display_id) reads this field;
        # the committed items.json has it and the producer had dropped it.
        item = extract_game_data.transform_item({"ID": 7, "itemSourceId": 75})
        self.assertEqual(item["item_source_id"], 75)
        self.assertEqual(item["id"], 7)

    def test_item_source_id_defaults_to_zero(self):
        self.assertEqual(extract_game_data.transform_item({"ID": 7})["item_source_id"], 0)

    def test_color_set_id_is_emitted(self):
        # The default colours of an undyed item (Store.get_item_color_set_id).
        self.assertEqual(extract_game_data.transform_item({"ID": 7, "itemColorSetId": 319})["color_set_id"], 319)
        self.assertEqual(extract_game_data.transform_item({"ID": 7})["color_set_id"], 0)

    def test_the_type_of_the_own_display_is_emitted(self):
        # Store.get_item_display_id asks it whether the display belongs to the item's slot: 47492, hand wraps, name boots.
        item = extract_game_data.transform_item({"ID": 47492, "item2TypeId": 6, "itemDisplayId": 4056}, {4056: 5})
        self.assertEqual((item["type_id"], item["display_type_id"]), (6, 5))
        self.assertEqual(extract_game_data.transform_item({"ID": 7}, {4056: 5})["display_type_id"], 0)

    def test_color_sets_keep_their_three_ramps(self):
        config = extract_game_data.TABLE_CONFIG["ItemColorSet.tbl"]
        row = {"ID": 1, "dyeColorRampId00": 14, "dyeColorRampId01": 39, "dyeColorRampId02": 3}
        self.assertEqual(config["transform"]([row]), [row])

    def test_dyeable_displays_keep_their_color_set(self):
        config = extract_game_data.TABLE_CONFIG["ItemDisplayDye"]
        row = {"ID": 1336, "dyeChannelFlags": 7, "itemColorSetId": 261}
        plain = {"ID": 5, "dyeChannelFlags": 0, "itemColorSetId": 9}
        self.assertEqual(config["transform"]([row, plain]), [row])


class DisplayAttacks(unittest.TestCase):
    """The attack of the model an appearance draws (creatures with no model info)."""

    def test_an_appearance_takes_the_attack_of_its_model(self):
        tables = {
            "Race.tbl": [{"ID": 1, "maleAssetPath": "Art\\Character\\Human\\Male\\m.m3",
                          "femaleAssetPath": "Art\\Character\\Human\\Female\\f.m3"}],
            "Spell4.tbl": [{"ID": 100, "description": "Yeti - Auto-Attack #1"}],
            "Spell4Effects.tbl": [{"spellId": 100, "effectType": 8, "parameterType00": 1}],
        }
        displays = [
            {"ID": 1, "assetPath": "Art\\Creature\\Yeti\\Yeti.m3", "raceId": 0, "sex": 0},
            {"ID": 2, "assetPath": "", "raceId": 1, "sex": 1},
            {"ID": 3, "assetPath": "Art\\Prop\\Egg\\Egg.m3", "raceId": 0, "sex": 0},
            {"ID": 4, "assetPath": "", "raceId": 0, "sex": 0},
        ]

        class Stub:
            def __init__(self, path):
                self.rows = tables[os.path.basename(path)]

            def extract(self):
                return self.rows

        with mock.patch.object(extract_game_data, "TblExtractor", Stub), \
                mock.patch.object(extract_game_data, "TBL_DIR", Path("DB")):
            rows = {r["ID"]: r["spell4Id"] for r in extract_game_data.transform_creature_display_attacks(displays)}

        self.assertEqual(rows[1], 100)
        self.assertEqual(rows[2], extract_game_data.HUMANOID_AUTO_ATTACK)
        self.assertEqual(rows[3], 0)
        self.assertEqual(rows[4], 0)


class FamilyAttacks(unittest.TestCase):
    """The attack the client has for a creature's family, found from its model's folder."""

    def attacks(self, descriptions, *paths):
        tables = {
            "Spell4.tbl": [{"ID": i, "description": d} for i, d in descriptions.items()],
            "Spell4Effects.tbl": [{"spellId": i, "effectType": 8, "parameterType00": 1} for i in descriptions],
        }

        class Stub:
            def __init__(self, path):
                self.rows = tables[os.path.basename(path)]

            def extract(self):
                return self.rows

        with mock.patch.object(extract_game_data, "TblExtractor", Stub), \
                mock.patch.object(extract_game_data, "TBL_DIR", Path("DB")):
            rows = extract_game_data.transform_creature_auto_attacks(
                [{"ID": i, "assetPath": p} for i, p in enumerate(paths)])
        return [r["spell4Id"] for r in rows]

    def test_a_family_the_client_names_otherwise_has_its_own_attack(self):
        spells = {1: "[AUTO-ATTACK](ct) Stumpkin - Auto-Attack #1 - Tier 1",
                  2: "[AUTO-ATTACK](ct) Longfish/Piranha/Sunfish/Shellark - Auto-Attack #1 - Tier 1"}
        self.assertEqual(
            self.attacks(spells, "Art\\Creature\\TreeElemental\\TreeElemental.m3",
                         "Art\\Creature\\Long_Snout\\Long_Snout.m3", "Art\\Creature\\Piranha\\Piranha.m3"),
            [1, 2, 2])

    def test_a_variant_with_an_attack_of_its_own_does_not_take_its_familys(self):
        spells = {1: "[AUTO-ATTACK](ct) Skug - Auto-Attack #1 - Tier 1",
                  2: "[AUTO-ATTACK](ct) Skug Queen - Auto-Attack #1 - Tier 1",
                  3: "[AUTO-ATTACK](ct) Falkrin Male Unarmed (Claws) - Auto-Attack #1 - Tier 1",
                  4: "[AUTO-ATTACK](ct) Falkrin Female Unarmed (Claws) - Auto-Attack #1 - Tier 1"}
        self.assertEqual(
            self.attacks(spells, "Art\\Creature\\Skugs\\Skug_01\\Skug_01.M3",
                         "Art\\Creature\\Skugs\\SkugQueen_01\\SkugQueen01.M3",
                         "Art\\Creature\\Falkrin\\Falkrin_M\\Falkrin_M.m3",
                         "Art\\Creature\\Falkrin\\Falkrin_F\\Falkrin_F.m3"),
            [1, 2, 3, 4])

    def test_a_family_without_an_attack_has_the_shared_claws(self):
        self.assertEqual(self.attacks({1: "Yeti - Auto-Attack #1"}, "Art\\Creature\\Jabbit\\Jabbit.m3"),
                         [extract_game_data.FALLBACK_AUTO_ATTACK])


class SpellCharges(unittest.TestCase):
    def test_spell_recharge_count_is_emitted(self):
        for count in (1, 2, 3):
            with self.subTest(count=count):
                spell = extract_game_data.transform_spell({"abilityRechargeCount": count})
                self.assertEqual(spell["ability_recharge_count"], count)

    def test_spell_recharge_count_defaults_to_zero(self):
        spell = extract_game_data.transform_spell({})
        self.assertEqual(spell["ability_recharge_count"], 0)


class SharedCooldowns(unittest.TestCase):
    def test_every_shared_cooldown_row_exports_the_reduction_flag(self):
        transform = extract_game_data.TABLE_CONFIG["Spell4Aura"]["transform"]
        for tag in (1, 2, 7):
            with self.subTest(tag=tag):
                self.assertEqual(transform([
                    {"ID": 1, "spellCoolDownId02": 229, "spell4TagId04": tag},
                    {"ID": 2, "spellCoolDownId00": 133, "spell4TagId00": 3},
                    {"ID": 3, "spell4TagId00": tag},
                    {"ID": 4, "spellCoolDown": 10000, "spell4TagId00": tag},
                    {"ID": 5, "spellCoolDown": 10000, "spell4TagId00": 3},
                    {"ID": 6, "abilityChargeCount": 2, "abilityRechargeTime": 15000},
                    {"ID": 7, "spellCoolDown": 0, "abilityChargeCount": 0, "spell4TagId00": tag},
                ]), [
                    {"ID": 1, "spellCoolDownId02": 229, "sharedCooldownUsesReduction": True},
                    {"ID": 2, "spellCoolDownId00": 133, "sharedCooldownUsesReduction": False},
                    {"ID": 4, "sharedCooldownUsesReduction": True},
                    {"ID": 5, "sharedCooldownUsesReduction": False},
                ])


class SpellCasting(unittest.TestCase):
    def test_cast_event_links_keep_their_slots_and_zero_metadata(self):
        transform = extract_game_data.TABLE_CONFIG["Spell4Casting"]["transform"]
        self.assertEqual(transform([
            {"ID": 1, "spell4IdCastEvent01": 11, "castEventConditionEnum01": 0,
             "castEventTargetFlags01": 1, "castEventTargetFlags00": 2},
            {"ID": 2, "spell4IdCastEvent00": 12, "spell4IdCastEvent01": 12,
             "castEventConditionEnum00": 5, "castEventTargetFlags01": 0, "propertyFlags": 0x4000002},
            {"ID": 3, "spell4IdCastEvent02": 13, "spell4IdCastEvent03": 14,
             "castEventConditionEnum02": 2, "castEventTargetFlags03": 4, "propertyFlags": 0x200},
            {"ID": 4, "spell4IdCastEvent00": 0, "castEventConditionEnum00": 5,
             "castEventTargetFlags00": 1},
        ]), [
            {"ID": 1, "spell4IdCastEvent01": 11, "castEventConditionEnum01": 0, "castEventTargetFlags01": 1},
            {"ID": 2, "spell4IdCastEvent00": 12, "castEventConditionEnum00": 5, "castEventTargetFlags00": 0,
             "spell4IdCastEvent01": 12, "castEventConditionEnum01": 0, "castEventTargetFlags01": 0},
            {"ID": 3, "spell4IdCastEvent02": 13, "castEventConditionEnum02": 2, "castEventTargetFlags02": 0,
             "spell4IdCastEvent03": 14, "castEventConditionEnum03": 0, "castEventTargetFlags03": 4,
             "propertyFlags": 0x200},
        ])

    def test_stationary_flag_alone_keeps_a_casting_row(self):
        transform = extract_game_data.TABLE_CONFIG["Spell4Casting"]["transform"]
        self.assertEqual(transform([
            {"ID": 1, "propertyFlags": 0x10000200},
            {"ID": 2, "propertyFlags": 0x10000000},
        ]), [
            {"ID": 1, "propertyFlags": 0x10000200},
        ])

    def test_casting_keeps_the_existing_damage_flag_alongside_persistence(self):
        transform = extract_game_data.TABLE_CONFIG["Spell4Casting"]["transform"]
        rows = [
            {"ID": 1, "propertyFlags": 0x8},
            {"ID": 2, "propertyFlags": 0x08000008},
            {"ID": 3, "propertyFlags": 0x08000000},
        ]
        self.assertEqual(transform(rows + [{"ID": 4, "propertyFlags": 0x2}]), rows)

    def test_persistent_flag_alone_keeps_a_casting_row(self):
        transform = extract_game_data.TABLE_CONFIG["Spell4Casting"]["transform"]
        self.assertEqual(transform([
            {"ID": 1, "propertyFlags": 0x08000100},
            {"ID": 2, "propertyFlags": 0x02000800},
        ]), [
            {"ID": 1, "propertyFlags": 0x08000100},
        ])

    def test_cast_prerequisites_keep_rows_without_costs_or_flags(self):
        transform = extract_game_data.TABLE_CONFIG["Spell4Casting"]["transform"]
        self.assertEqual(transform([
            {"ID": 1, "prerequisiteIdCasterCast": 31, "prerequisiteIdTargetCast": 0},
            {"ID": 2, "prerequisiteIdTargetCast": 32},
            {"ID": 3, "prerequisiteIdCasterCast": 33, "prerequisiteIdTargetCast": 34,
             "innateCostType0": 6, "innateCost0": 2, "propertyFlags": 0x200},
            {"ID": 4, "propertyFlags": 0x40},
            {"ID": 5, "prerequisiteIdCasterCast": 0, "prerequisiteIdTargetCast": 0},
            {"ID": 6, "propertyFlags": 0x200},
        ]), [
            {"ID": 1, "prerequisiteIdCasterCast": 31},
            {"ID": 2, "prerequisiteIdTargetCast": 32},
            {"ID": 3, "prerequisiteIdCasterCast": 33, "prerequisiteIdTargetCast": 34,
             "innateCostType0": 6, "innateCost0": 2, "propertyFlags": 0x200},
            {"ID": 4, "propertyFlags": 0x40},
            {"ID": 6, "propertyFlags": 0x200},
        ])

    def test_vital_requirements_keep_explicit_zero_and_nonzero_caster_prerequisites(self):
        transform = extract_game_data.TABLE_CONFIG["Spell4Casting"]["transform"]
        self.assertEqual(transform([
            {"ID": 1, "casterInnateRequirement0": 6, "prerequisiteIdCasterCast": 0},
            {"ID": 2, "casterInnateRequirement1": 6, "prerequisiteIdCasterCast": 11,
             "propertyFlags": 0x4},
            {"ID": 3, "casterInnateRequirement0": 6},
            {"ID": 4, "casterInnateRequirement0": 0, "propertyFlags": 0x40,
             "prerequisiteIdCasterCast": 0},
        ]), [
            {"ID": 1, "prerequisiteIdCasterCast": 0},
            {"ID": 2, "prerequisiteIdCasterCast": 11, "propertyFlags": 0x4},
            {"ID": 3, "prerequisiteIdCasterCast": 0},
            {"ID": 4, "propertyFlags": 0x40},
        ])


class ProducedFiles(unittest.TestCase):
    def test_raw_dumps_have_their_renamed_outputs(self):
        names = {name for name, _ in extract_all.produced_files()}
        # The 28 files that were hand-renamed dumps before they were config entries.
        for name in ("bind_points.json", "CharacterCreation.json", "gossip_entries.json",
                     "Item2Type.json", "path_missions.json", "prerequisites.json", "quests.json",
                     "Spline2.json", "world_locations.json", "creature_affiliations.json",
                     "ItemDisplaySourceEntry.json"):
            self.assertIn(name, names, name)

    def test_split_tables_produce_numbered_parts(self):
        names = {name for name, _ in extract_all.produced_files()}
        for part in range(1, 5):
            self.assertIn("creatures_part%d.json" % part, names)
            self.assertIn("Spline2Node_part%d.json" % part, names)

    def test_every_entry_names_a_source_table(self):
        for name, table in extract_all.produced_files():
            self.assertTrue(table.startswith("ClientDB "), "%s: %r" % (name, table))


class RawAndSplit(unittest.TestCase):
    """extract_table with a stubbed table reader."""

    def setUp(self):
        self.dir = Path(tempfile.mkdtemp(prefix="extract-all-test-"))
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.original = extract_game_data.TblExtractor

        class Stub:
            def __init__(self, path):
                self.path = path

            def extract(self):
                return [{"ID": i, "value": "row %d" % i} for i in range(1, 11)]

        extract_game_data.TblExtractor = Stub
        self.addCleanup(setattr, extract_game_data, "TblExtractor", self.original)
        self.tbl = self.dir / "Fake.tbl"
        self.tbl.write_bytes(b"")

    def test_split_writes_contiguous_parts_with_spaced_separators(self):
        config = {"source": "Fake.tbl", "output": "fake", "key": "fake", "raw": True, "split": 3}
        self.assertTrue(extract_game_data.extract_table(self.tbl, config, self.dir))
        sizes = []
        for part in range(1, 4):
            text = (self.dir / ("fake_part%d.json" % part)).read_text()
            self.assertIn(": ", text)  # separators=(', ', ': ')
            self.assertNotIn(":  ", text)
            sizes.append(len(json.loads(text)["fake"]))
        self.assertEqual(sizes, [4, 4, 2])

    def test_raw_without_split_writes_pretty_json(self):
        config = {"source": "Fake.tbl", "output": "plain.json", "key": "fake", "raw": True}
        self.assertTrue(extract_game_data.extract_table(self.tbl, config, self.dir))
        text = (self.dir / "plain.json").read_text()
        self.assertIn('\n  "fake"', text)

    def test_transform_config_still_applies(self):
        config = {"source": "Fake.tbl", "output": "transformed.json", "key": "fake",
                  "transform": lambda rows: [{"ID": r["ID"]} for r in rows]}
        self.assertTrue(extract_game_data.extract_table(self.tbl, config, self.dir))
        rows = json.loads((self.dir / "transformed.json").read_text())["fake"]
        self.assertEqual(rows, [{"ID": i} for i in range(1, 11)])


class Check(unittest.TestCase):
    def setUp(self):
        self.fresh = Path(tempfile.mkdtemp(prefix="extract-all-fresh-"))
        self.against = Path(tempfile.mkdtemp(prefix="extract-all-against-"))
        self.addCleanup(shutil.rmtree, self.fresh, True)
        self.addCleanup(shutil.rmtree, self.against, True)

    def _touch_every(self, root):
        for name, _ in extract_all.produced_files():
            (root / name).write_text('{"x": []}')
        for name in ("texts.json", "ItemSpecial.json", "item_specials.json"):
            (root / name).write_text('{"x": []}')

    def test_identical_when_files_match(self):
        self._touch_every(self.fresh)
        self._touch_every(self.against)
        import contextlib, io
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(extract_all.check(self.fresh, self.against), 0)

    def test_differs_and_missing_are_reported(self):
        self._touch_every(self.fresh)
        self._touch_every(self.against)
        (self.fresh / "items.json").write_text('{"items": [{"id": 1}]}')
        (self.against / "items.json").write_text('{"items": [{"id": 2}]}')
        (self.fresh / "texts.json").unlink()
        import contextlib, io
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = extract_all.check(self.fresh, self.against)
        self.assertEqual(rc, 1)
        self.assertIn("differs   items.json", out.getvalue())
        self.assertIn("missing   texts.json", out.getvalue())


class Manifest(unittest.TestCase):
    def test_manifest_lists_every_produced_file_with_a_hash(self):
        out = Path(tempfile.mkdtemp(prefix="extract-all-manifest-"))
        self.addCleanup(shutil.rmtree, out, True)
        for name, _ in extract_all.produced_files():
            (out / name).write_text('{"x": []}')
        (out / "texts.json").write_text('{"texts": {}}')
        (out / "ItemSpecial.json").write_text('{"itemspecial": []}')
        (out / "item_specials.json").write_text('{"itemspecials": []}')
        manifest = extract_all.build_manifest(out, None)
        files = {e["file"] for e in manifest["files"]}
        self.assertEqual(files, {name for name, _ in extract_all.produced_files()}
                         | {"texts.json", "ItemSpecial.json", "item_specials.json"})
        for entry in manifest["files"]:
            self.assertEqual(len(entry["sha256"]), 64)
            self.assertGreater(entry["size"], 0)
            self.assertTrue(entry["producer"].startswith("tools/"))


class UnpackWiring(unittest.TestCase):
    """--client-dir runs the unpacker into a temp dir and uses its output."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="extract-all-client-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def test_db_dir_picks_up_the_unpacked_tables(self):
        patch = self.tmp / "Patch"
        patch.mkdir()
        (patch / "ClientData.index").write_bytes(b"index")
        (patch / "ClientDataEN.index").write_bytes(b"index")
        calls = []

        def fake_run(cmd, **kwargs):
            args = [str(c) for c in cmd]
            calls.append(args)
            # The unpacker would write DB/*.tbl; do it here so the caller's
            # paths are tested end to end.
            if "DB/*.tbl" in args:
                (self.tmp / "unpacked" / "DB").mkdir(parents=True, exist_ok=True)
            elif "en-US.bin" in args:
                (self.tmp / "unpacked" / "lang").mkdir(parents=True, exist_ok=True)
                (self.tmp / "unpacked" / "lang" / "en-US.bin").write_bytes(b"lang")

        original = extract_all.run
        extract_all.run = fake_run
        self.addCleanup(setattr, extract_all, "run", original)
        db, lang = extract_all.unpack_client(patch, self.tmp / "unpacked")
        self.assertEqual(db, self.tmp / "unpacked" / "DB")
        self.assertEqual(lang, self.tmp / "unpacked" / "lang" / "en-US.bin")
        self.assertTrue(any("ClientData.index" in " ".join(c) for c in calls))

    def test_missing_table_index_is_an_error(self):
        with self.assertRaises(SystemExit):
            extract_all.unpack_client(self.tmp, self.tmp / "unpacked")


if __name__ == "__main__":
    unittest.main()
