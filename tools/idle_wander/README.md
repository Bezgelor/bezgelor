# Where idle creatures may walk

`choose.py` says which creatures walk about and how far, `generate.py` looks for their ways in the client's own floors, walls, props
and water and writes `apps/bezgelor_data/priv/data/idle_wander.json`; `stands.json` lists those that stay, each with its reason.
How to run it is at the top of `generate.py`; what is chosen and why is in `docs/design/designed-values.md`.

## Whole streets

A few people walk a whole street instead of their circle. `streets.json` says who and by which rough points; a person draws those.
`streets.py` looks for the way, rather on the road than beside it, and writes `apps/bezgelor_data/priv/data/street_walks.json`. To add one: pick
somebody who walks about already (a row of `idle_wander.json`; nobody who sells, gives quests or guards), draw one or two ends within 150 m, run
`streets.py --only CREATURE`, then `--check`. Its tests are in `test_streets.py`.

**Where the roads are.** A cell of an area file (32 m) names up to four layers of ground paint, the field with flag `0x2` (rows of `WorldLayer`, whose
`Description` says what it looks like: a road is a layer with road, path, cobble, street, pave or trail in it). The field with flag `0x20000` (2312
bytes) is a picture of how much of each layer lies where: DXT1, 68 by 68 dots of half a metre with a border of two. Red, green and blue are the first three layers,
and what they leave is the fourth. Found by comparing the borders of neighboring cells in three worlds: only read so does the paint go on from one to the next.

## The sea

Lakes and rivers are in the map files as surfaces (the `WAtG` chunks of an area file). **The sea is not.** The client has it in its code:

- **Its surface is at y = -1000**, the same on every map that has one. A point of a cell in the sea that is lower than that is under water.
- **A cell is in the sea unless it says no.** The say is one byte, the field with flag `0x00200000` (number 21) of a cell. A cell without
  the field gets the client's default for it, 1: in the sea. In the 46 areas
  round the sea creatures the byte is never anything but 0 where it is there, nearly always on land above -1000. The few cells with a 0 that lie
  lower are dry.
- **Maps with a sea** have a small file `Map/<Map>/<Map>.map` that names the sea's kind of water (`OceanWaterTypeId`). It gives no height.
  Among them are Western (worlds 22 and 1387), Eastern (51) and NewCentral (1061).

Read in the client, build 16042, by RVA: the defaults of the cell's fields at `0xc38660` (number 21 is the byte 1), where a missing field takes its
default at `0x2e5c98`, where a cell keeps the byte at `0x37cbf0`, and the question for the water at a point at `0x388497` to `0x3884dc`.

`extract_terrain.py` reads the byte (`parse_area(..., sea=)`, `SEA`, `SEA_LEVEL`). Here only the sea creatures (`choose.FISH`) are asked with it
(`generate.Sea`): they were captured 2 to 51 m under it, all in cells of the sea. Others that swim, and land animals low on a
beach, are still asked without it, and the server's own water files (`.bzw`) don't have it either.
