"""Area hierarchy, spatial selection and collision table regressions."""

import struct
import unittest

import numpy as np

from placements import HIDDEN_BY_PLUG, collision_states, nearby, placed


def area(*rows):
    table = bytearray(4 + 104 * len(rows))
    struct.pack_into("<I", table, 0, len(rows))
    for i, (key, parent, kind, name, pos, quat) in enumerate(rows):
        start = 4 + i * 104
        struct.pack_into("<II8xII", table, start, key, parent, kind, len(table) if name else 0)
        if name:
            table.extend((name + "\0").encode("utf-16le"))
        struct.pack_into("<8f", table, start + 28, 2., *quat, *pos)
        struct.pack_into("<4H", table, start + 60, 1024, 1024, 1025, 1025)
        struct.pack_into("<II", table, start + 92, key + 1000, 3)
    return struct.pack("<4sI4sI", b"aera", 0, b"pORP", len(table)) + table


IDENTITY = (0, 0, 0, 1)
CHILD = (21, 31, 0, "Art\\Chair.M3", (2, 0, 0), IDENTITY)
PARENT = (31, 0, 4, "", (20, 0, 8), (0, 1, 0, 0))
AUDIO = (42, 0, 2, "", (1, 2, 3), IDENTITY)
LOW = (0, -8, 0)
HIGH = (32, 8, 32)


class PlacementsTest(unittest.TestCase):
    def test_local_group_is_applied_after_child_even_if_parent_is_listed_last(self):
        data = area(CHILD, AUDIO, PARENT)
        placement, = nearby(data, LOW, HIGH)
        self.assertEqual((placement.uid, placement.path), (1021, "art/chair.m3"))
        np.testing.assert_allclose(placed(np.array([1, 0, 0]), placement.transforms), [12, 0, 8])
        self.assertFalse(list(nearby(data, (33, -8, 33), (34, 8, 34))))

    def test_the_cells_and_the_flags_of_a_record(self):
        data = bytearray(area(CHILD, PARENT))
        struct.pack_into("<4HI", data, 8 + 8 + 4 + 0x3C, 1024, 1023, 1025, 1026, 6)
        placement, = nearby(bytes(data), LOW, HIGH)
        self.assertEqual((placement.cells, placement.flags & HIDDEN_BY_PLUG), ((1024, 1023, 1025, 1026), 2))

    def test_missing_or_cyclic_parent_and_truncated_tables(self):
        loop = (31, 21, *PARENT[2:])
        for data in (area(CHILD), area(CHILD, loop), area(CHILD, PARENT, PARENT),
                     area(CHILD, PARENT)[:-1], area((3, 0, 0, "", *CHILD[-2:]))):
            with self.assertRaises(ValueError):
                list(nearby(data, LOW, HIGH))

    def test_collision_offsets_start_after_all_descriptors_and_may_be_empty(self):
        model = bytearray(0x630 + 2 * 64 + 48)
        model[:8] = b"LDOMd\0\0\0"
        struct.pack_into("<QQ", model, 0x490, 2, 0)
        struct.pack_into("<4Q", model, 0x640, 3, 0, 3, 36)
        struct.pack_into("<9f3I", model, len(model) - 48, *range(9), 2, 0, 1)
        mesh, empty = collision_states(model)
        self.assertEqual(mesh.shape, (1, 3, 3))
        np.testing.assert_array_equal(mesh[0, 0], [6, 7, 8])
        self.assertEqual(empty.shape, (0, 3, 3))
        for broken in (model[:-1], model[:400], model[:0x630]):
            with self.assertRaises(ValueError):
                collision_states(broken)
