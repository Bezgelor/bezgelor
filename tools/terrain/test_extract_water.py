#!/usr/bin/env python3
"""Tests of the water surfaces of tools/terrain/extract_terrain.py, on an area file made here.

    python3 -I tools/terrain/test_extract_water.py
"""
import os
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import extract_terrain as terrain  # noqa: E402

# A 32 m square of water at y = -810, as two triangles.
SQUARE = [(0.0, -810.0, 0.0), (32.0, -810.0, 0.0), (0.0, -810.0, 32.0), (32.0, -810.0, 32.0)]
INDEXES = [0, 1, 2, 1, 3, 2]


def surface(vertices, indexes):
    out = struct.pack('<16I', *range(16)) + struct.pack('<4I', len(indexes), len(vertices), 0, 0)
    out += struct.pack('<%dI' % len(indexes), *indexes)
    for vertex in vertices:
        out += struct.pack('<3f', *vertex) + bytes(60)
    return out


def chunk(*surfaces):
    return struct.pack('<I', len(surfaces)) + b''.join(surfaces)


def area(water):
    """An area of two cells: one with a heightmap and no water, one (index 1) with water only."""
    def cell(flags, data, subs=b''):
        body = struct.pack('<I', flags) + data + subs
        return struct.pack('<I', len(body)) + body

    subs = struct.pack('<II', 0x63757244, 4) + bytes(4) + struct.pack('<II', terrain.WATG, len(water)) + water
    cells = cell(1, bytes(722)) + cell(2, bytes(16), subs)
    return struct.pack('<II', 0x61726561, 0) + struct.pack('<II', terrain.CHNK, len(cells)) + cells


class Water(unittest.TestCase):
    def test_a_cell_s_surfaces_are_joined(self):
        low = [(x, y - 5, z) for x, y, z in SQUARE]
        water = {}
        terrain.parse_area(area(chunk(surface(SQUARE, INDEXES), surface(low, INDEXES))), None, water)
        self.assertEqual(water, {1: (SQUARE + low, INDEXES + [i + 4 for i in INDEXES])})

    def test_a_chunk_of_another_shape_is_refused(self):
        with self.assertRaises(ValueError):
            terrain.parse_water(chunk(surface(SQUARE, INDEXES)) + bytes(4))

    def test_a_cell_is_in_the_sea_unless_it_says_no(self):
        # (its byte follows the heightmap and a field of 16 bytes)
        def cell(flags, data):
            body = struct.pack('<I', flags) + data
            return struct.pack('<I', len(body)) + body
        cells = cell(1, bytes(722)) + cell(terrain.SEA | 1, bytes(722) + b'\0') + cell(terrain.SEA | 3, bytes(722 + 16) + b'\1')
        sea = set()
        terrain.parse_area(struct.pack('<4I', 0x61726561, 0, terrain.CHNK, len(cells)) + cells, sea=sea)
        self.assertEqual(sea, {0, 2})

    def test_the_file(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, 'Test.bzw')
            terrain.write_water(path, {(64, 64): {1: (SQUARE, INDEXES)}})
            with open(path, 'rb') as f:
                data = f.read()
        self.assertEqual(data[:8], b'BZWT' + struct.pack('<I', 1))
        grid, = struct.unpack_from('<I', data, 8 + (64 * 128 + 64) * 4)
        cell, = struct.unpack_from('<I', data, grid + 4)
        self.assertEqual(struct.unpack_from('<2H', data, cell), (4, 2))
        self.assertEqual(struct.unpack_from('<12f', data, cell + 4), tuple(v for p in SQUARE for v in p))
        self.assertEqual(struct.unpack_from('<6H', data, cell + 52), tuple(INDEXES))
        self.assertEqual(len(data), cell + 64)


if __name__ == '__main__':
    unittest.main()
