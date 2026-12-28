"""Synthetic structure catalogs and optional comparisons against build 16042."""

from contextlib import closing
import os
from pathlib import Path
import struct
import unittest

from exolab import unpack
from structures import Structures


def catalog():
    root = "Art\\House.i3\0".encode("utf-16le")
    layout = "Art\\Other.7.dgn\0".encode("utf-16le")
    data = bytearray(0xA0)
    data[:8] = b"NGND\x06\0\0\0"
    struct.pack_into("<4Q", data, 0x28, len(root) // 2, 0, 1, 32)
    data[0x50:0x50 + len(root)] = root
    struct.pack_into("<I", data, 0x70, 7)
    struct.pack_into("<2Q", data, 0x88, len(layout) // 2, 0)
    return data + layout


def house():
    # One of the sector names lacks the "sector_" prefix, and the final string
    # in the table is a portal with its own unrelated archive entry.
    names = ("House\0", "Sector_A\0", "Scene_Root\0", "Portal\0")
    pool = "".join(names).encode("utf-16le")
    data = bytearray(0x170 + 2 * 0x40)
    data[:8] = b"FEDI\x29\0\0\0"
    struct.pack_into("<QQ", data, 0x20, 2, 0)
    struct.pack_into("<I", data, 0x170, 1)
    struct.pack_into("<I", data, 0x1B0, 2)
    struct.pack_into("<4Q", data, 0x120, len(pool) // 2, 128, len(names), 128 + len(pool))
    offsets = [len("".join(names[:i])) for i in range(len(names))]
    return data + pool + struct.pack("<4I", *offsets)


def files():
    return {
        "art/config.dgn": catalog(),
        "art/other.7.dgn": bytearray(struct.pack("<6Q", 7, 0, 0, 0, 0, 0)),
        "art/house.i3": house(),
        "art/house.sector_a.i3": b"",
        "art/house.scene_root.i3": b"",
        "art/house.portal.i3": b"",
        "art/house.sector_extra.i3": b"",
    }


class StructureTest(unittest.TestCase):
    def setUp(self):
        self.data = files()
        self.loader = Structures(self.data, self.data.__getitem__)

    def test_exact_manifest_names_and_empty_dressing(self):
        expected = (("art/house.sector_a.i3", "art/house.scene_root.i3"), ())
        self.assertEqual(self.loader.resolve("Art\\Config.dgn", 7), expected)
        for sentinel in (0, 0xFFFFFFFF):
            self.assertEqual(self.loader.resolve("art/house.i3", sentinel), expected)

    def test_a_catalogs_structure_placed_undressed_has_its_sectors_only(self):
        expected = (("art/house.sector_a.i3", "art/house.scene_root.i3"), ())
        del self.data["art/other.7.dgn"]
        self.assertEqual(self.loader.resolve("art/config.dgn", 0xFFFFFFFF), expected)

    def test_dressing_by_id_returns_local_scale_position_and_rotation(self):
        prop = bytearray(0x80)
        struct.pack_into("<I", prop, 0, 42)
        name = "Art\\Prop.m3\0".encode("utf-16le")
        struct.pack_into("<QQ", prop, 8, len(name) // 2, 0)
        struct.pack_into("<f", prop, 0x30, 2)
        struct.pack_into("<3f", prop, 0x40, 1, 2, 3)
        struct.pack_into("<4f", prop, 0x50, 0, 0, 0, 1)
        layout = self.data["art/other.7.dgn"]
        struct.pack_into("<Q", layout, 8, 1)
        layout.extend(prop + name)
        _, props = self.loader.resolve("art/config.dgn", 7)
        self.assertEqual(props, ((42, "art/prop.m3", 2, (1, 2, 3), (0, 0, 0, 1)),))
        struct.pack_into("<Q", layout, 8, 2**32 + 1)
        with self.assertRaisesRegex(ValueError, "inconsistent"):
            self.loader.resolve("art/config.dgn", 7)

    def test_dressing_is_required_even_when_its_props_may_be_empty(self):
        for path, dressing in (("art/config.dgn", 0), ("art/house.i3", 7), ("art/unknown.dgn", 7)):
            with self.subTest(path=path), self.assertRaises(ValueError):
                self.loader.resolve(path, dressing)
        self.data["art/other.7.dgn"][0] = 8
        with self.assertRaisesRegex(ValueError, "inconsistent"):
            self.loader.resolve("art/config.dgn", 7)

    def test_malformed_manifest_or_missing_sector_cannot_produce_partial_geometry(self):
        for name, offset, replacement in [
            ("art/config.dgn", 4, 5), ("art/config.dgn", 0x40, 9999), ("art/config.dgn", 0x90, 1),
            ("art/house.i3", 0x20, 9999), ("art/house.i3", 0x170, 3), ("art/house.i3", 0x1B0, 1),
            ("art/other.7.dgn", 0x20, 256),
        ]:
            data = files()
            struct.pack_into("<I", data[name], offset, replacement)
            with self.subTest(name=name, offset=offset), self.assertRaises(ValueError):
                Structures(data, data.__getitem__).resolve("art/config.dgn", 7)
        del self.data["art/house.scene_root.i3"]
        with self.assertRaisesRegex(ValueError, "missing structure file"):
            self.loader.resolve("art/config.dgn", 7)

    @unittest.skipUnless(os.environ.get("WILDSTAR_CLIENT_INDEX"), "requires build 16042")
    def test_installed_docking_bay_and_direct_crater(self):
        path = Path(os.environ["WILDSTAR_CLIENT_INDEX"])
        index = unpack.Index(path)
        self.assertEqual(index.build, 16042)
        entries = {entry.path.lower(): entry for entry in index.entries}
        with closing(unpack.ArchiveData(unpack.archive_path_for(path))) as archive:
            def read(name):
                return b"".join(unpack.file_data(archive, entries[name]))

            structures = Structures(entries, read)
            # Independent prop count documented by tools/research/npe/prop_bindings.py.
            bay = "str_layout_exilesarkship_tutorial_dockingbay_001"
            sectors, props = structures.resolve(f"art/structure/model/cities/arkship/layouts/{bay}_{bay}.dgn", 4)
            self.assertEqual((len(sectors), len(props)), (7, 4895))
            self.assertTrue(all(read(name)[:4] == b"FEDS" for name in sectors))
            crater = "art/structure/model/natural_formations/crater/str_crater_sidewalls_jagedbroken_001"
            self.assertEqual(structures.resolve(crater + ".i3", 0), ((crater + ".scene_root.i3",), ()))
