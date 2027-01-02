"""Tests for textures.py.

    python3 -I -m unittest discover -s tools/archive

The textures used here are built in the tests from the format described in
docs/community/protocol/texture-format.md, so no client is needed. Two more tests read a real client
when WILDSTAR_CLIENT_DIR points at the directory that holds ClientData.index (the "Patch" folder of
your install).
"""

import io
import os
import random
import struct
import sys
import tempfile
import unittest
import zlib
from contextlib import redirect_stderr, redirect_stdout

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import textures as T  # noqa: E402
import unpack  # noqa: E402

CLIENT = os.environ.get("WILDSTAR_CLIENT_DIR")


def texture(w, h, levels, fmt=T.RGBA, kind=None, layers=((75, 0, 0),) * 4, depth=1, sides=1):
    """A .tex file of these levels, the smallest first."""
    sizes = [len(level) for level in levels] if kind is not None else []
    head = struct.pack("<4s9I", T.MAGIC, 3, w, h, depth, sides, len(levels), fmt, int(kind is not None), kind or 0)
    head += bytes(v for layer in layers for v in layer) + struct.pack("<I", len(sizes))
    head += struct.pack("<13I", *(sizes + [0] * (13 - len(sizes))))
    return head.ljust(T.HEADER_SIZE, b"\0") + b"".join(levels)


def code_of(table, value):
    counts, values = table
    code = at = 0
    for length, count in enumerate(counts, 1):
        for _ in range(count):
            if values[at] == value:
                return format(code, "0%db" % length)
            code, at = code + 1, at + 1
        code <<= 1
    raise AssertionError("no code for %d" % value)


def number(v):
    return "" if v == 0 else format(v if v > 0 else v + (1 << v_length(v)) - 1, "0%db" % v_length(v))


def v_length(v):
    return abs(v).bit_length()


def block(table, first, *others):
    """The bits of a block: the step of its first coefficient, then (zeros before, value) of the others."""
    bits = code_of(T.DC[table], v_length(first)) + number(first)
    for run, v in others:
        bits += code_of(T.AC[table], run << 4 | v_length(v)) + number(v)
    return bits + code_of(T.AC[table], 0)


def packed(*blocks):
    bits = "".join(blocks)
    bits += "1" * (-len(bits) % 128)
    return int(bits, 2).to_bytes(len(bits) // 8, "big")


def pixel(image, x, y):
    w, _, rgba = image
    return tuple(rgba[4 * (y * w + x) : 4 * (y * w + x) + 4])


class Compressed(unittest.TestCase):
    def test_colour_at_half_size(self):
        # Quality 75: a step of the first coefficient is 8 in luma (one grey level) and 8.5 in colour.
        # The second luma block is 20 brighter than the first; the next two add nothing.
        data = packed(
            block(T.LUMA, 10), block(T.LUMA, 20), block(T.LUMA, 0), block(T.LUMA, 0),
            block(T.CHROMA, 64), block(T.CHROMA, 0),
            block(T.LUMA, 127), block(T.LUMA, 0), block(T.LUMA, 0), block(T.LUMA, 0),
        )
        image = T.Texture(texture(16, 16, [data], kind=0)).image()
        # Luma 138, orange 68, green 0: blue is 34 below the luma, red 34 above it.
        self.assertEqual(pixel(image, 0, 0), (172, 138, 104, 255))
        self.assertEqual(pixel(image, 8, 0), (192, 158, 124, 255))
        self.assertEqual(pixel(image, 0, 8), (192, 158, 124, 255))

    def test_black_is_black_at_each_quality(self):
        # What the client's own files hold for a black block. A step rounded to a whole number would
        # not give 0 for both.
        for quality, first in ((92, -400), (85, -213), (75, -128)):
            layers = ((quality, 0, 0),) + ((quality, 1, 0),) * 2 + ((quality, 1, 255),)
            data = packed(block(T.LUMA, first))
            image = T.Texture(texture(8, 8, [data], kind=1, layers=layers)).image()
            self.assertEqual(pixel(image, 3, 3), (0, 0, 0, 255))
            # One step less is not black any more, or the step is below one grey level.
            image = T.Texture(texture(8, 8, [packed(block(T.LUMA, first + 4))], kind=1, layers=layers)).image()
            self.assertGreater(pixel(image, 3, 3)[0], 0)

    def test_channels_as_they_are_and_a_replaced_layer(self):
        layers = ((75, 0, 0), (75, 0, 0), (75, 0, 0), (75, 1, 200))
        data = packed(block(T.LUMA, 1), block(T.LUMA, 2), block(T.LUMA, -3))
        image = T.Texture(texture(8, 8, [data], kind=1, layers=layers)).image()
        self.assertEqual(pixel(image, 5, 5), (129, 130, 125, 200))

    def test_the_other_coefficients(self):
        # The first after the DC runs along x, the second along y (the zigzag order).
        layers = ((75, 0, 0),) + ((75, 1, 0),) * 3
        across = T.Texture(texture(8, 8, [packed(block(T.LUMA, 0, (0, 20)))], kind=1, layers=layers)).image()
        down = T.Texture(texture(8, 8, [packed(block(T.LUMA, 0, (1, 20)))], kind=1, layers=layers)).image()
        row = [pixel(across, x, 0)[0] for x in range(8)]
        self.assertEqual(row, sorted(row, reverse=True))
        self.assertGreater(row[0] - row[7], 30)
        self.assertEqual([pixel(across, x, 7)[0] for x in range(8)], row)
        column = [pixel(down, 0, y)[0] for y in range(8)]
        self.assertEqual(column, sorted(column, reverse=True))
        self.assertEqual(len({pixel(down, x, 0)[0] for x in range(8)}), 1)

    def test_the_largest_level_is_the_last(self):
        layers = ((75, 0, 0),) + ((75, 1, 0),) * 3
        small, large = packed(block(T.LUMA, -28)), packed(block(T.LUMA, 72))
        t = T.Texture(texture(8, 8, [small, large], kind=1, layers=layers))
        self.assertEqual(t.image()[:2], (8, 8))
        self.assertEqual(pixel(t.image(), 0, 0)[0], 200)
        self.assertEqual(t.image(0)[:2], (4, 4))
        self.assertEqual(pixel(t.image(0), 0, 0)[0], 100)

    def test_data_that_ends_early_is_refused(self):
        data = packed(*[block(T.LUMA, 1)] * 4)
        t = T.Texture(texture(64, 64, [data], kind=1))
        with self.assertRaises(T.TextureError):
            t.image()

    def test_what_no_file_has_is_refused(self):
        data = packed(*[block(T.LUMA, 1)] * 4)
        with self.assertRaises(T.TextureError):
            T.Texture(texture(8, 8, [data], kind=3))
        with self.assertRaises(T.TextureError):
            T.Texture(texture(8, 8, [data], kind=1, layers=((30, 0, 0),) * 4)).image()


class Plain(unittest.TestCase):
    def test_rgba_is_stored_blue_first(self):
        data = bytes([1, 2, 3, 4])
        self.assertEqual(pixel(T.Texture(texture(1, 1, [data], T.RGBA)).image(), 0, 0), (3, 2, 1, 4))
        self.assertEqual(pixel(T.Texture(texture(1, 1, [data], T.RGBX)).image(), 0, 0), (3, 2, 1, 255))

    def test_four_bits_a_channel(self):
        image = T.Texture(texture(1, 1, [struct.pack("<H", 0x4F21)], T.RGBA4)).image()
        self.assertEqual(pixel(image, 0, 0), (15 * 17, 2 * 17, 1 * 17, 4 * 17))

    def test_a_grey_row_is_padded_to_four_bytes(self):
        t = T.Texture(texture(5, 2, [bytes([1, 2, 3, 4, 5, 0, 0, 0, 6, 7, 8, 9, 10, 0, 0, 0])], T.L8))
        self.assertEqual(pixel(t.image(), 4, 0), (5, 5, 5, 255))
        self.assertEqual(pixel(t.image(), 0, 1), (6, 6, 6, 255))

    def test_dxt1(self):
        red, blue = 0xF800, 0x001F
        image = T.Texture(texture(4, 4, [struct.pack("<HHI", red, blue, 0b11100100)], T.DXT1)).image()
        self.assertEqual([pixel(image, x, 0) for x in range(4)],
                         [(255, 0, 0, 255), (0, 0, 255, 255), (170, 0, 85, 255), (85, 0, 170, 255)])
        image = T.Texture(texture(4, 4, [struct.pack("<HHI", blue, red, 0b11100100)], T.DXT1)).image()
        self.assertEqual(pixel(image, 3, 0), (0, 0, 0, 0))

    def test_dxt3_and_dxt5_alpha(self):
        colour = struct.pack("<HHI", 0xFFFF, 0, 0)
        image = T.Texture(texture(4, 4, [bytes([0x80]) + bytes(7) + colour], T.DXT3)).image()
        self.assertEqual([pixel(image, x, 0)[3] for x in range(2)], [0, 136])
        image = T.Texture(texture(4, 4, [bytes([210, 0, 0b01010001]) + bytes(5) + colour], T.DXT5)).image()
        self.assertEqual([pixel(image, x, 0)[3] for x in range(3)], [0, 180, 0])

    def test_sides_and_slices_stand_below_each_other(self):
        # Of a cube map each level has its six sides.
        small = b"".join(bytes([10 + i] * 4) for i in range(6))
        large = b"".join(bytes([20 + i] * 16) for i in range(6))
        t = T.Texture(texture(2, 2, [small, large], T.RGBA, sides=6))
        self.assertEqual(t.image()[:2], (2, 12))
        self.assertEqual(pixel(t.image(), 0, 10)[0], 25)
        self.assertEqual(pixel(t.image(0), 0, 5)[0], 15)
        t = T.Texture(texture(1, 1, [bytes([1] * 4 + [2] * 4)], T.RGBA, depth=2))
        self.assertEqual(pixel(t.image(), 0, 1)[0], 2)

    def test_other_files_are_refused(self):
        good = texture(1, 1, [bytes(4)], T.RGBA)
        for bad in (b"", b"PNG", good[:-1], good + b"\0", good[:4] + b"\4" + good[5:], texture(1, 1, [bytes(4)], 9)):
            with self.assertRaises(T.TextureError):
                T.Texture(bad)


class CommandLine(unittest.TestCase):
    def run_main(self, *args):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = T.main(list(args))
        return code, out.getvalue(), err.getvalue()

    def test_a_folder_becomes_pictures(self):
        with tempfile.TemporaryDirectory() as tmp:
            src, out = os.path.join(tmp, "in"), os.path.join(tmp, "out")
            os.makedirs(os.path.join(src, "a"))
            with open(os.path.join(src, "a", "one.tex"), "wb") as f:
                f.write(texture(1, 1, [bytes([1, 2, 3, 4])], T.RGBA))
            code, text, _ = self.run_main("info", src)
            self.assertEqual(code, 0)
            self.assertIn("one.tex: 1 x 1, 1 levels, RGBA", text)
            self.assertEqual(self.run_main("convert", src, out)[0], 0)
            with open(os.path.join(out, "a", "one.png"), "rb") as f:
                data = f.read()
            self.assertTrue(data.startswith(b"\x89PNG\r\n\x1a\n"))
            at = data.index(b"IDAT")
            size = struct.unpack(">I", data[at - 4 : at])[0]
            self.assertEqual(zlib.decompress(data[at + 4 : at + 4 + size]), bytes([0, 3, 2, 1, 4]))

    def test_a_file_that_is_no_texture_is_named(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "bad.tex")
            with open(path, "wb") as f:
                f.write(b"nothing")
            code, _, err = self.run_main("convert", path, tmp)
            self.assertEqual(code, 1)
            self.assertIn("bad.tex: not a texture file", err)


@unittest.skipUnless(CLIENT, "WILDSTAR_CLIENT_DIR is not set")
class RealClient(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        index = os.path.join(CLIENT, "ClientData.index")
        cls.entries = {e.path: e for e in unpack.Index(index).entries if e.path.lower().endswith(".tex")}
        cls.archive = unpack.ArchiveData(unpack.archive_path_for(index))

    @classmethod
    def tearDownClass(cls):
        cls.archive.close()

    def read(self, path):
        return T.Texture(b"".join(unpack.file_data(self.archive, self.entries[path])))

    def test_a_compressed_icon_is_the_picture_of_its_plain_copy(self):
        for name in ("Nail_00", "Screw_00", "Metal_Frame_00"):
            path = "UI/%s/Skill/Tradeskill/Tradeskill_Additives_Architect/" + name + ".tex"
            plain, icon = self.read(path % "IconHD"), self.read(path % "Icon")
            self.assertFalse(plain.compressed)
            self.assertTrue(icon.compressed)
            a, b = plain.image(), icon.image()
            self.assertEqual(a[:2], b[:2])
            seen = [i for i in range(0, len(b[2]), 4) if b[2][i + 3] > 200]
            off = sum(abs(a[2][i + c] - b[2][i + c]) for i in seen for c in range(3)) / (3 * len(seen))
            self.assertLess(off, 2.0, name)

    def test_a_sample_of_all_textures_is_read(self):
        paths = random.Random(44).sample(sorted(p for p, e in self.entries.items() if e.size < 400000), 300)
        for path in paths:
            with self.subTest(path):
                t = self.read(path)
                small = max(i for i in range(t.levels) if i == 0 or max(t.size(i)[:2]) <= 64)
                if max(t.size(small)[:2]) <= 256:
                    t.image(small)


if __name__ == "__main__":
    unittest.main()
