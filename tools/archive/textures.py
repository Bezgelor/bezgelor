#!/usr/bin/env python3
"""Turn WildStar textures (.tex) into PNG files.

    python3 tools/archive/textures.py info FILE_OR_FOLDER...
    python3 tools/archive/textures.py convert FILE_OR_FOLDER... OUTDIR [--level N]

Take the .tex files out of your own client with unpack.py first. The format is written down in
docs/community/protocol/texture-format.md. Python 3, standard library only.
"""

import argparse
import math
import os
import struct
import sys
import zlib

MAGIC = b"XFG\0"
VERSION = 3
HEADER = struct.Struct("<4s9I12BI13I")  # 108 bytes, then four of padding
HEADER_SIZE = 112

RGBA, RGBX, RGBA4, L8, DXT1, DXT3, DXT5 = 0, 1, 5, 6, 13, 14, 15
FORMATS = {RGBA: "RGBA", RGBX: "RGBX", RGBA4: "RGBA4", L8: "L8", DXT1: "DXT1", DXT3: "DXT3", DXT5: "DXT5"}


class TextureError(Exception):
    pass


class Texture:
    """The header of a .tex file and its levels, the smallest first as in the file."""

    def __init__(self, data):
        if len(data) < HEADER_SIZE or data[:4] != MAGIC:
            raise TextureError("not a texture file")
        f = HEADER.unpack_from(data)
        version, self.width, self.height, self.depth, self.sides, self.levels = f[1:7]
        self.format, self.compressed, self.kind = f[7:10]
        if version != VERSION:
            raise TextureError("version %d, expected %d" % (version, VERSION))
        if not (self.width and self.height and self.depth and self.sides and 1 <= self.levels <= 16):
            raise TextureError("header without a size")
        # Per layer: quality, whether one value replaces the layer, that value.
        self.layers = [f[10 + 3 * i : 13 + 3 * i] for i in range(4)]
        self.data = data
        if self.compressed:
            if self.kind not in KINDS or self.format != RGBA:
                raise TextureError("compression %d of format %d is not known" % (self.kind, self.format))
            if self.depth != 1 or self.sides != 1 or f[22] != self.levels or self.levels > 13:
                raise TextureError("a compressed texture of a shape that is not known")
            self.level_sizes = list(f[23 : 23 + self.levels])
        elif self.format not in FORMATS:
            raise TextureError("format %d is not known" % self.format)
        else:
            self.level_sizes = [self._plain_size(i) for i in range(self.levels)]
        if HEADER_SIZE + sum(self.level_sizes) != len(data):
            raise TextureError("%d bytes, expected %d" % (len(data), HEADER_SIZE + sum(self.level_sizes)))

    def describe(self):
        name = "compressed, kind %d" % self.kind if self.compressed else FORMATS[self.format]
        shape = "".join([" x %d deep" % self.depth if self.depth > 1 else "", ", %d sides" % self.sides if self.sides > 1 else ""])
        return "%d x %d%s, %d levels, %s" % (self.width, self.height, shape, self.levels, name)

    def size(self, level):
        """(width, height, depth) of a level; level 0 is the smallest."""
        shift = self.levels - 1 - level
        return tuple(max(1, n >> shift) for n in (self.width, self.height, self.depth))

    def _plain_size(self, level):
        w, h, d = self.size(level)
        return plain_size(self.format, w, h) * d * self.sides

    def image(self, level=None):
        """(width, height, RGBA bytes) of a level, the largest by default; slices and sides stand below each other."""
        level = self.levels - 1 if level is None else level
        if not 0 <= level < self.levels:
            raise TextureError("level %d of %d" % (level, self.levels))
        w, h, d = self.size(level)
        start = HEADER_SIZE + sum(self.level_sizes[:level])
        data = self.data[start : start + self.level_sizes[level]]
        if self.compressed:
            return w, h, decode_layers(data, w, h, self.kind, self.layers)
        n = plain_size(self.format, w, h)
        pictures = [data[i : i + n] for i in range(0, len(data), n)]
        return w, h * d * self.sides, b"".join(decode_plain(p, w, h, self.format) for p in pictures)


def plain_size(fmt, w, h):
    if fmt in (RGBA, RGBX):
        return w * h * 4
    if fmt == RGBA4:
        return w * h * 2
    if fmt == L8:
        return (w + 3) // 4 * 4 * h  # a row is padded to four bytes
    return ((w + 3) // 4) * ((h + 3) // 4) * (8 if fmt == DXT1 else 16)


# -- plain formats -------------------------------------------------------------------


def decode_plain(data, w, h, fmt):
    if fmt in (RGBA, RGBX):
        out = bytearray(data)
        out[0::4], out[2::4] = data[2::4], data[0::4]  # stored as B, G, R, A
        if fmt == RGBX:
            out[3::4] = b"\xff" * (w * h)
        return bytes(out)
    if fmt == RGBA4:
        out = bytearray(w * h * 4)
        out[0::4] = bytes((v & 15) * 17 for v in data[1::2])
        out[1::4] = bytes((v >> 4) * 17 for v in data[0::2])
        out[2::4] = bytes((v & 15) * 17 for v in data[0::2])
        out[3::4] = bytes((v >> 4) * 17 for v in data[1::2])
        return bytes(out)
    if fmt == L8:
        stride = (w + 3) // 4 * 4
        grey = b"".join(data[y * stride : y * stride + w] for y in range(h))
        out = bytearray(b"\xff" * (w * h * 4))
        for channel in range(3):
            out[channel::4] = grey
        return bytes(out)
    return decode_dxt(data, w, h, fmt)


def _rgb565(v):
    r, g, b = v >> 11, v >> 5 & 63, v & 31
    return (r << 3 | r >> 2, g << 2 | g >> 4, b << 3 | b >> 2)


def _mix(a, b, wa, wb):
    return tuple((x * wa + y * wb) // (wa + wb) for x, y in zip(a, b))


def decode_dxt(data, w, h, fmt):
    out = bytearray(w * h * 4)
    step = 8 if fmt == DXT1 else 16
    pos = 0
    for y0 in range(0, h, 4):
        for x0 in range(0, w, 4):
            c0, c1, bits = struct.unpack_from("<HHI", data, pos + step - 8)
            a, b = _rgb565(c0), _rgb565(c1)
            if fmt != DXT1 or c0 > c1:
                colours = [a + (255,), b + (255,), _mix(a, b, 2, 1) + (255,), _mix(a, b, 1, 2) + (255,)]
            else:
                colours = [a + (255,), b + (255,), _mix(a, b, 1, 1) + (255,), (0, 0, 0, 0)]
            alpha = None
            if fmt == DXT3:
                v = int.from_bytes(data[pos : pos + 8], "little")
                alpha = [(v >> 4 * i & 15) * 17 for i in range(16)]
            elif fmt == DXT5:
                a0, a1 = data[pos], data[pos + 1]
                if a0 > a1:
                    steps = [a0, a1] + [((7 - i) * a0 + i * a1) // 7 for i in range(1, 7)]
                else:
                    steps = [a0, a1] + [((5 - i) * a0 + i * a1) // 5 for i in range(1, 5)] + [0, 255]
                v = int.from_bytes(data[pos + 2 : pos + 8], "little")
                alpha = [steps[v >> 3 * i & 7] for i in range(16)]
            pos += step
            for i in range(16):
                x, y = x0 + (i & 3), y0 + (i >> 2)
                if x < w and y < h:
                    c = colours[bits >> 2 * i & 3]
                    at = 4 * (y * w + x)
                    out[at : at + 4] = bytes(c if alpha is None else c[:3] + (alpha[i],))
    return bytes(out)


# -- compressed textures: the baseline scheme of JPEG (ITU-T T.81) without its markers ------

LUMA, CHROMA = 0, 1

# The example tables of T.81, Annex K: the count of codes of each length, and their values.
DC = (
    (bytes.fromhex("00010501010101010100000000000000"), bytes(range(12))),
    (bytes.fromhex("00030101010101010101010000000000"), bytes(range(12))),
)
AC = (
    (
        bytes.fromhex("0002010303020403050504040000017d"),
        bytes.fromhex(
            "01020300041105122131410613516107227114328191a1082342b1c11552d1f02433627282090a161718191a25262728292a3435"
            "363738393a434445464748494a535455565758595a636465666768696a737475767778797a838485868788898a92939495969798"
            "999aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4c5c6c7c8c9cad2d3d4d5d6d7d8d9dae1e2e3e4e5e6e7e8e9eaf1f2f3f4"
            "f5f6f7f8f9fa"
        ),
    ),
    (
        bytes.fromhex("00020102040403040705040400010277"),
        bytes.fromhex(
            "0001020311040521310612415107617113223281081442 91a1b1c109233352f0156272d10a162434e125f11718191a262728292a"
            "35363738393a434445464748494a535455565758595a636465666768696a737475767778797a82838485868788898a9293949596"
            "9798999aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4c5c6c7c8c9cad2d3d4d5d6d7d8d9dae2e3e4e5e6e7e8e9eaf2f3f4"
            "f5f6f7f8f9fa"
        ),
    ),
)
# The example quantisation tables of T.81, Annex K, row by row. A layer's quality scales them as in libjpeg, but
# without its rounding: a black block is -400 at quality 92 (16 * 0.16 = 2.56 a step), not -341 (a step of 3).
QUANT = (
    (16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55)
    + (14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62)
    + (18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92)
    + (49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99),
    (17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99)
    + (24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99)
    + (99,) * 32,
)
# Kind: pixels along a side of one unit, blocks of each layer in a unit, tables of each layer.
KINDS = {
    0: (16, (4, 1, 1, 4), (LUMA, CHROMA, CHROMA, LUMA)),  # colour at half the size
    1: (8, (1, 1, 1, 1), (LUMA, LUMA, LUMA, LUMA)),  # four channels as they are (normal maps)
    2: (8, (1, 1, 1, 1), (LUMA, CHROMA, CHROMA, LUMA)),  # colour at full size
}


def _zigzag():
    return sorted(range(64), key=lambda i: (i // 8 + i % 8, i // 8 if (i // 8 + i % 8) % 2 else i % 8))


ZIGZAG = _zigzag()
COS = [
    [(math.sqrt(0.5) if u == 0 else 1.0) * 0.5 * math.cos((2 * x + 1) * u * math.pi / 16) for x in range(8)]
    for u in range(8)
]


def _codes(table):
    """For each 16 bits that can come next: (length of the code, its value)."""
    counts, values = table
    codes, code, at = [None] * 65536, 0, 0
    for length, count in enumerate(counts, 1):
        for _ in range(count):
            first, span = code << 16 - length, 1 << 16 - length
            codes[first : first + span] = [(length, values[at])] * span
            code, at = code + 1, at + 1
        code <<= 1
    return codes


_CODES = {}


def codes(table):
    if table not in _CODES:
        _CODES[table] = (_codes(DC[table]), _codes(AC[table]))
    return _CODES[table]


def quantiser(table, quality):
    if not 50 <= quality < 100:
        raise TextureError("quality %d is not known" % quality)
    return [q * (200 - 2 * quality) / 100 for q in QUANT[table]]


class Bits:
    """The bits of a level, the highest of each byte first."""

    def __init__(self, data):
        self.data = data + bytes(8)
        self.size = 8 * len(data)
        self.at = 0

    def peek16(self):
        byte = self.at >> 3
        return int.from_bytes(self.data[byte : byte + 3], "big") >> 8 - (self.at & 7) & 0xFFFF

    def code(self, table):
        if self.at >= self.size:
            raise TextureError("the data ends before the picture")
        entry = table[self.peek16()]
        if entry is None:
            raise TextureError("a code that is not in the table")
        self.at += entry[0]
        return entry[1]

    def number(self, length):
        """A signed number of `length` bits: one that starts with 0 is negative."""
        if length == 0:
            return 0
        value = self.peek16() >> 16 - length
        self.at += length
        return value if value >> length - 1 else value - (1 << length) + 1


def _block(bits, dc, ac, quant, before):
    """One block: its first coefficient (what the next block adds to) and its 64 samples."""
    first = before + bits.number(bits.code(dc))
    rows = {0: [first * quant[0], 0, 0, 0, 0, 0, 0, 0]}
    k = 1
    while k < 64:
        v = bits.code(ac)
        run, length = v >> 4, v & 15
        if length == 0:
            if run != 15:
                break
            k += 16
            continue
        k += run
        if k > 63:
            raise TextureError("a block of more than 64 coefficients")
        i = ZIGZAG[k]
        rows.setdefault(i >> 3, [0] * 8)[i & 7] = bits.number(length) * quant[i]
        k += 1
    if len(rows) == 1 and not any(rows[0][1:]):
        return first, [rows[0][0] * 0.125] * 64
    half = []
    for v, row in rows.items():
        used = [(c, COS[u]) for u, c in enumerate(row) if c]
        half.append((COS[v], [sum(c * cos[x] for c, cos in used) for x in range(8)]))
    return first, [sum(cos[y] * line[x] for cos, line in half) for y in range(8) for x in range(8)]


def decode_layers(data, w, h, kind, layers):
    unit, counts, tables = KINDS[kind]
    across, down = -(-w // unit), -(-h // unit)
    planes = []
    for (quality, replaced, value), count, table in zip(layers, counts, tables):
        side = 16 if count == 4 else 8
        stride = across * side
        fill = value if replaced else 0
        planes.append((bytearray([fill]) * (stride * down * side), stride, side))
    signed = kind != 1
    colour = [[0] * len(planes[i][0]) if signed else planes[i][0] for i in (1, 2)]
    bits = Bits(data)
    work = []
    for i, ((quality, replaced, _value), count, table) in enumerate(zip(layers, counts, tables)):
        if not replaced:
            work.append((i, count, codes(table), quantiser(table, quality)))
    last = [0] * 4
    for uy in range(down):
        for ux in range(across):
            for i, count, (dc, ac), quant in work:
                _, stride, side = planes[i]
                is_colour = signed and i in (1, 2)
                plane = colour[i - 1] if is_colour else planes[i][0]
                for n in range(count):
                    last[i], samples = _block(bits, dc, ac, quant, last[i])
                    at = (uy * side + 8 * (n >> 1)) * stride + ux * side + 8 * (n & 1)
                    if is_colour:
                        samples = [round(s) for s in samples]
                    else:
                        samples = bytes([0 if s < -128 else 255 if s > 127 else round(s) + 128 for s in samples])
                    for y in range(8):
                        plane[at + y * stride : at + y * stride + 8] = samples[8 * y : 8 * y + 8]
    if bits.at > bits.size:
        raise TextureError("the data ends before the picture")
    return _pixels(w, h, planes, colour, signed)


def _pixels(w, h, planes, colour, signed):
    out = bytearray(w * h * 4)
    (luma, stride, side), (_, cstride, cside), _, (alpha, astride, _) = planes
    half = 1 if side != cside else 0
    at = 0
    for y in range(h):
        row, crow, arow = y * stride, (y >> half) * cstride, y * astride
        for x in range(w):
            a = luma[row + x]
            b, c = colour[0][crow + (x >> half)], colour[1][crow + (x >> half)]
            if signed:
                # YCoCg: luma, orange, green.
                t = a - (c >> 1)
                g = t + c
                blue = t - (b >> 1)
                a, b, c = blue + b, g, blue
                a = 0 if a < 0 else 255 if a > 255 else a
                b = 0 if b < 0 else 255 if b > 255 else b
                c = 0 if c < 0 else 255 if c > 255 else c
            out[at], out[at + 1], out[at + 2], out[at + 3] = a, b, c, alpha[arow + x]
            at += 4
    return bytes(out)


# -- PNG and the command line --------------------------------------------------------


def png(w, h, rgba):
    def chunk(name, body):
        return struct.pack(">I", len(body)) + name + body + struct.pack(">I", zlib.crc32(name + body))

    rows = b"".join(b"\0" + rgba[4 * w * y : 4 * w * (y + 1)] for y in range(h))
    head = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def texture_files(paths):
    """(file, its path under the folder it was found in) of each texture."""
    for path in paths:
        if os.path.isdir(path):
            for folder, _, names in os.walk(path):
                for name in sorted(names):
                    if name.lower().endswith(".tex"):
                        full = os.path.join(folder, name)
                        yield full, os.path.relpath(full, path)
        else:
            yield path, os.path.basename(path)


def cmd_info(args):
    return _each(args.paths, lambda texture, name: print("%s: %s" % (name, texture.describe())))


def cmd_convert(args):
    def write(texture, name):
        w, h, rgba = texture.image(None if args.level is None else texture.levels - 1 - args.level)
        out = os.path.join(args.outdir, os.path.splitext(name)[0] + ".png")
        os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
        with open(out, "wb") as f:
            f.write(png(w, h, rgba))

    return _each(args.paths, write)


def _each(paths, fn):
    done = failed = 0
    for full, name in texture_files(paths):
        try:
            with open(full, "rb") as f:
                fn(Texture(f.read()), name)
            done += 1
        except (TextureError, OSError) as err:
            failed += 1
            print("%s: %s" % (name, err), file=sys.stderr)
    print("%d textures, %d not read" % (done, failed))
    return 1 if failed or not done else 0


def main(argv=None):
    ap = argparse.ArgumentParser(description="Turn WildStar textures into PNG files.")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("info", help="print size, levels and format")
    p.add_argument("paths", nargs="+", metavar="FILE_OR_FOLDER")
    p.set_defaults(fn=cmd_info)
    p = sub.add_parser("convert", help="write a PNG for each texture")
    p.add_argument("paths", nargs="+", metavar="FILE_OR_FOLDER")
    p.add_argument("outdir")
    p.add_argument("--level", type=int, help="0 is the full size (default), 1 the half, and so on")
    p.set_defaults(fn=cmd_convert)
    args = ap.parse_args(argv)
    return args.fn(args)


if __name__ == "__main__":
    sys.exit(main())
