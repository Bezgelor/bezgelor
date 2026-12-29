"""Synthetic .area terrain and an optional installed-client walking check."""

from contextlib import closing
import os
from pathlib import Path
import struct
import unittest

import numpy as np

from ground import _BLOCKS, cells, faces
from walk import Scene


def chunk(tag, payload):
    return struct.pack("<4sI", tag, len(payload)) + payload


def area(*cells):
    return b"aera\0\0\0\0" + chunk(b"KNHC", b"".join(cells))


def cell(skip=0, heights=16384):
    grid = np.zeros((19, 19), dtype="<u2")
    grid[1:-1, 1:-1] = heights
    payload = grid.tobytes()
    return struct.pack("<II", (skip << 24) | (4 + len(payload)), 1) + payload


class TerrainTests(unittest.TestCase):
    def test_sparse_cells_world_axes_and_diagonal(self):
        heights = np.full((17, 17), 16384)
        heights[:2, :2] += [[8, 10], [12, 18]]
        # Grid x=65, z=63 starts at (512, -512). Cell 35 starts at (608, -448).
        no_ground = struct.pack("<II", 4, 0)
        data = area(no_ground, cell(34, heights))
        triangles = faces(data, 65, 63, (608.1, -10, -447.9), (609.9, 10, -446.1))
        np.testing.assert_array_equal(triangles, [
            [[608, 1, -448], [608, 1.5, -446], [610, 1.25, -448]],
            [[610, 2.25, -446], [610, 1.25, -448], [608, 1.5, -446]],
        ])
        self.assertEqual(faces(data, 65, 63, (608, 5, -448), (610, 6, -446)).shape, (0, 3, 3))

    def test_adjacent_cells_share_a_walkable_edge_but_no_floor_spans_a_gap(self):
        lower, upper = (0, -2, 0), (96, 5, 32)
        for skip, status in ((0, "clear"), (1, "unknown")):
            triangles = faces(area(cell(), cell(skip)), 64, 64, lower, upper)
            self.assertEqual(triangles.shape, (1024, 3, 3))
            scene = Scene(triangles, np.full(len(triangles), -1), lower, upper)
            self.assertEqual(scene.check([(30, 0, 4), (34, 0, 4)]).status, status)

    def test_empty_and_uncertain_vertices_do_not_support_walks(self):
        for raw in (0, 8, 0x8000, 0xC000):
            heights = np.full((17, 17), 16384)
            heights[4, 4] = raw
            lower, upper = (0, -3000, 0), (32, 5000, 32)
            triangles = faces(area(cell(heights=heights)), 64, 64, lower, upper)
            self.assertEqual(triangles.shape, (512 - 6, 3, 3))
            self.assertTrue((triangles[:, :, 1] == 0).all())
            scene = Scene(triangles, np.full(len(triangles), -1), lower, upper)
            self.assertEqual(scene.check([(4, 0, 8), (12, 0, 8)]).status, "unknown")

    def test_no_terrain_or_terrain_in_an_unrelated_chunk(self):
        for data in (area(), area(struct.pack("<II", 4, 0)), area() + chunk(b"pORP", area(cell()))):
            self.assertEqual(faces(data, 64, 64, (0, -2, 0), (32, 5, 32)).shape, (0, 3, 3))

    def test_malformed_areas_do_not_produce_partial_coverage(self):
        for data in (b"", b"aera\1\0\0\0", area() + b"x", area(cell())[:-1], area(b"x"),
                     area(cell(), cell(255)), area(cell()) + chunk(b"KNHC", cell()),
                     area(struct.pack("<II", 3, 0)), area(struct.pack("<II", 4, 1)),
                     area(cell()[:-1]) + chunk(b"pORP", bytes(800))):
            with self.assertRaises(ValueError):
                faces(data, 64, 64, (0, -2, 0), (32, 5, 32))

    def test_a_cells_weights_are_read_past_its_other_blocks(self):
        texels = np.zeros((73, 73, 4), dtype=np.uint8)
        texels[4 + 4 * 3, 4 + 4 * 5, 0] = 255  # row 3 (z), column 5 (x)
        texels[4 + 4 * 3, 4 + 4 * 6, 1] = 255  # another channel
        texels[0, 0, 0] = 255                  # the border
        payload = cell()[8:] + bytes(_BLOCKS[2]) + bytes(_BLOCKS[25]) + texels.tobytes() + bytes(_BLOCKS[27])
        data = struct.pack("<II", 4 + len(payload), 1 | 1 << 2 | 1 << 25 | 1 << 26 | 1 << 27) + payload
        (index, raw, weights), (_, _, none) = cells(area(data, cell()))
        self.assertEqual((index, raw.shape, weights.sum(), weights[3, 5], none), (0, (17, 17), 1, 1, None))
        short = struct.pack("<II", 4 + 722, 1 | 1 << 26) + cell()[8:]
        with self.assertRaises(ValueError):
            list(cells(area(short)))

    @unittest.skipUnless(os.environ.get("WILDSTAR_CLIENT_INDEX"), "needs build 16042")
    def test_installed_eastern_terrain_in_an_asymmetric_tile(self):
        from exolab import unpack

        index = Path(os.environ["WILDSTAR_CLIENT_INDEX"])
        entry = next(e for e in unpack.Index(index).entries
                     if e.path.lower() == "map/eastern/eastern.3b48.area")
        with closing(unpack.ArchiveData(unpack.archive_path_for(index))) as archive:
            data = b"".join(unpack.file_data(archive, entry))
        lower, upper = (4288, -740, -2528), (4320, -720, -2496)
        triangles = faces(data, 0x48, 0x3B, lower, upper)
        scene = Scene(triangles, np.full(len(triangles), -1), lower, upper)
        # Check the outdoor floor alone, independent of any props above it.
        self.assertEqual(scene.check([(4292, -728, -2524), (4301, -728, -2520)]).status, "clear")
        self.assertEqual(faces(data, 0x3B, 0x48, lower, upper).shape, (0, 3, 3))
