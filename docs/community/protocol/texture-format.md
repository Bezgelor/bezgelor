# WildStar client texture format

*A Bezgelor community resource.* The client's pictures (icons, skins, armor, terrain, the sky) are `.tex` files in
`ClientData.archive`: 74,555 of them, about 59 % compressed (in a random sample of 11,866). This page describes the format as it was found by reading the files of a retail
client (1.7.8.16042). It is the format [`tools/archive/textures.py`](../../../tools/archive/README.md) implements. The last
sections say how it was checked and what is not known. Earlier public work on these files, such as the NexusVault tools,
helped to know what to look for; each point was checked against the real files.

All numbers are little-endian.

## Header (112 bytes)

```
0x00  4 bytes   "XFG\0"
0x04  u32       version, 3 in every file
0x08  u32       width
0x0C  u32       height
0x10  u32       depth (16 in the colour tables of the sky, else 1)
0x14  u32       sides (6 in a cube map, else 1)
0x18  u32       number of levels (mipmaps)
0x1C  u32       format, see below
0x20  u32       1 when compressed, else 0
0x24  u32       kind of compression: 0, 1 or 2
0x28  4 x 3     for each of four layers: u8 quality, u8 replaced (0 or 1), u8 value
0x34  u32       number of level sizes: the number of levels when compressed, else 0
0x38  13 x u32  the size in bytes of each level when compressed, the smallest level first
0x6C  u32       zero
```

The levels follow at 0x70, the smallest first. A level of a cube map holds its six sides one after the other, and a level
with depth its slices.

## Plain formats

| Format | Pixels |
|---|---|
| 0 | four bytes: blue, green, red, alpha (unless the texture is compressed) |
| 1 | four bytes: blue, green, red, unused |
| 5 | 16 bits: blue, green, red, alpha, four bits each from the lowest (weights of paint layers; they add up to 15) |
| 6 | one byte of grey; a row is padded to a multiple of four bytes |
| 13 | DXT1 |
| 14 | DXT3 (no file seen; read by its number, between its neighbours) |
| 15 | DXT5 |

## Compressed textures

A compressed texture is format 0. Each level is the baseline scheme of JPEG (ITU-T T.81) without its markers: blocks of
8 by 8 samples, the discrete cosine transform, the zigzag order, and the example Huffman tables of Annex K. The bits of a
byte are read from the highest, and there is no stuffing after 0xFF. A level ends at a multiple of 16 bytes.

The picture is cut into units, row by row. Each unit holds the blocks of its four layers in order:

| Kind | Unit | Blocks of layers 0, 1, 2, 3 | Tables | Layers | Used for |
|---|---|---|---|---|---|
| 0 | 16 x 16 | 4, 1, 1, 4 | luma, colour, colour, luma | luma, orange, green, alpha; the two colours at half the size | icons |
| 1 | 8 x 8 | 1, 1, 1, 1 | all luma | four channels as they are | normal maps |
| 2 | 8 x 8 | 1, 1, 1, 1 | luma, colour, colour, luma | luma, orange, green, alpha | skins, armor |

* The first coefficient of a block is stored as the difference from the layer's last block.
* **Quantisation.** A step is the value of the Annex K table times `(200 - 2 * quality) / 100`, **not rounded**. Files have
  quality 75 (kind 0), 92, 92, 75, 75 (kind 1) and 85 (kind 2).
* **A replaced layer** has no blocks in the data. Each of its samples is the layer's value (most often alpha 255).
* Luma, alpha, and every channel of kind 1 are stored less 128. The two colour layers are signed.
* **Colour** (YCoCg), with `>>` a shift that rounds down:

```
t     = luma - (green >> 1)
G     = t + green
B     = t - (orange >> 1)
R     = B + orange
```

## How it was checked

* With any other choice of Huffman tables most levels break off or end in the wrong place. With these, all 4,427 levels tried
  end within the last 16 bytes of their size.
* The quantisation: a black block has first coefficient -400 at quality 92 and -213 at quality 85. That is -1024 divided by
  2.56 and by 4.8. Rounded steps (3 and 5) would give -341 and -205.
* The colours: `UI/IconHD` has 2,011 icons of `UI/Icon` once more, many uncompressed. Where both are the same picture, the
  decoded icon is within one or two of 255 of its plain copy.
* The cube maps: a level halved is the next smaller one only if the levels come first and the sides second.
* 11,866 textures taken at random were read, at the largest level of up to 64 pixels. Four of them were of format 5, which
  was added after that.

## Not known

* Whether layers 0 and 2 of kind 1 are red and blue or blue and red. Layers 0 and 1 have the higher quality, as the two
  directions of a normal map would, so they are read as red and green.
* What qualities below 50 would mean. No file seen has one.
