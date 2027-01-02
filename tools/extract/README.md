# Extracting the game data from your own client

Bezgelor does not ship any WildStar data. Everything it loads from the client (creatures, items, spells,
zones, text, ...) has to be taken out of your own copy of the game. One command does all of it:

```bash
python3 -I tools/extract/extract_all.py --client-dir "<your install>/Patch" --out "$XDG_DATA_HOME/bezgelor/data"
```

Add `--terrain` to write the terrain heights and zone maps too, and `--keep-unpacked` to keep the unpacked tables
for the generators in `tools/` (see below). Neither changes the tables written to `--out`.

If the tables are already unpacked, point at them instead (both paths are arguments; nothing here is
hard-coded):

```bash
python3 -I tools/extract/extract_all.py --db-dir <unpacked>/DB --lang-file <unpacked>/en-US.bin --out DIR
```

## What you need

* Your own WildStar client installation. The `Patch` folder holds `ClientData.index`/`.archive`
  (the tables) and `ClientDataEN.index`/`.archive` (the English text). We do not provide these.
* Python 3.8 or newer. Only the standard library is used.

The output tables and text are the game's, so keep the result to yourself as you keep the client.

## Step 0, when you pass `--client-dir`: unpack the archives

With `--client-dir` the command first runs `tools/archive/unpack.py` into a temporary directory, then
runs the extractors on that, and removes the directory at the end. `--keep-unpacked` keeps the unpacked
`DB/*.tbl` and `lang/en-US.bin` instead, in `$WILDSTAR_DATA` (default `$XDG_DATA_HOME/bezgelor/client-data`),
where the generators and tool tests in `tools/` read them; `--keep-unpacked DIR` names another directory.

The command looks for `ClientData.index` and `ClientDataEN.index` next to each other; the matching
`.archive` files must be beside them. If `ClientDataEN` is missing it says so and
stops, because it cannot build `texts.json`; unpack the language archive or pass `--lang-file`.

You can also unpack separately and then use `--db-dir`/`--lang-file`:

```bash
python3 tools/archive/unpack.py extract "<install>/Patch/ClientData.index"   'DB/*.tbl' out/DB   --flat
python3 tools/archive/unpack.py extract "<install>/Patch/ClientDataEN.index" 'en-US.bin' out/lang --flat
```

## What the command does

It runs these producers in order, into `--out`:

1. `tools/tbl_extractor/language_extractor.py` writes `texts.json`. It runs first because two table
   joins look English names up in it.
2. `tools/tbl_extractor/extract_game_data.py` writes the 175 transformed tables and the 28 raw
   dumps (Creature2 and Spline2Node are split into four parts each, as the server expects).
3. `tools/tbl_extractor/item_special.py` writes `ItemSpecial.json` and `item_specials.json`.
   With `--client-dir`, `tools/tbl_extractor/model_events.py` then writes `ModelEvents.json`: the time
   each creature's and character's spell animation takes to reach its Hit, read from the models in
   `ClientData.archive` (the server lands a swing's damage then), which spell animations each has, and which
   kind of weapon each ItemDisplay is (what a creature holds, and so strikes with). Without it the step
   is skipped.
4. `tools/terrain/extract_terrain.py` writes the terrain height files, but only when you pass
   `--terrain`. Those go to their own directory (see below), not into `--out`.

Finally it writes `manifest.json` in `--out`: for every file it lists the name, its SHA-256 and size,
the producer that made it and the client table it came from. The server does not read this file; it
is there so you can tell one extraction from another.

If you pass `--terrain`, terrain is written to `--terrain-out`, else to `BEZGELOR_TERRAIN_DIR`, else to
`$XDG_DATA_HOME/bezgelor/terrain`, the directory `BezgelorData.Terrain` and `BezgelorData.ZoneMap` read.
For each map it writes `<Map>.bzt` (heights) and `<Map>.bzz` (zones), reading the map's `.area` files
from `ClientData.archive` with `tools/archive/unpack.py` (`--terrain-areas DIR` reads already
extracted files instead). The maps are those with creature spawns in `creature_spawns.json` and those of
the live events' own worlds: Eastern, NewCentral, NewPlayerExperience, ProtostarWinterfest,
ShiphandHungerFromtheVoid and Western today, about 3,100 area files and two minutes in all.

To add another map, run the terrain extractor alone; `--zones-only` writes only its zone file:

```bash
python3 -I tools/terrain/extract_terrain.py --patch "<your install>/Patch" \
    --maps DominionArkShipTutorial,ExileArkShipTutorial --zones-only
```

Without `--patch` it reads `$WILDSTAR_PATCH`, else `$XDG_DATA_HOME/bezgelor/client/Patch`.

## Floors of buildings

The terrain files hold the ground only. `tools/terrain/extract_floors.py` adds the floors of buildings, platforms and
bridges and the tops of props, one `<Map>.bzf` per map beside the terrain files. The server uses them for dead flying
creatures, which come to rest on the floor under them. Without these files
the server has only the terrain files: a flyer killed over a building can fall through its floor, and on a map without a
terrain file it stays in the air. Nothing else reads the floors files. They are optional.

1. Extract the tables first (above): the command reads `World.json` and the creatures from `BEZGELOR_DATA_DIR`. Make
   the terrain files too (`--terrain`).
2. Install NumPy for Python 3.11 or newer, in an environment of its own:

   ```bash
   python3 -m venv .tmp/floors
   .tmp/floors/bin/python -m pip install -r tools/traversal/requirements.txt
   ```

3. Run the command from the repository root. The client must be build 16042, the last one:

   ```bash
   .tmp/floors/bin/python -I tools/terrain/extract_floors.py --patch "<your install>/Patch"
   ```

   It writes to `BEZGELOR_TERRAIN_DIR`, else to `$XDG_DATA_HOME/bezgelor/terrain`, where the server reads
   (`--out` names another directory). It takes about half an hour, 1.5 GB of memory
   and 177 MB of disk for 44 maps. `--jobs 4` reads four areas at once, each in a process of its own with as much memory.
4. The last line must end in `all ok`, and the command exits 0. It has then read every file back
   and, for the three large maps (Eastern, Western, NewCentral), compared it with the captured creatures that stand on
   buildings; the other maps have too few of them. `--check` repeats that at any time, in a few
   seconds.
5. Restart nothing: the server opens the file at each lookup. For a server elsewhere, copy the terrain directory as in
   [docs/deploy/README.md](../../docs/deploy/README.md#game-data).

A run that was stopped goes on where it was when the same command is given again. A map with an area that could not be
read is not written; the command names the area and exits 1, and the next run tries it again.

Run it again after units were placed in a part of the world that had none. It reads only the places the files do
not have, so it ends within a minute when there is nothing new. To make a map anew, delete its `.bzf` file and, if
there is one, its `.work-floors-v1-<Map>` folder.

## Where the output goes, and how the server finds it

The default `--out` is `$XDG_DATA_HOME/bezgelor/data` (`~/.local/share/bezgelor/data` when
`XDG_DATA_HOME` is not set).

The server reads `BEZGELOR_DATA_DIR` first (default: the same `$XDG_DATA_HOME/bezgelor/data`) and the
committed `apps/bezgelor_data/priv/data` second (`BezgelorData.DataDir`), so a default extraction is found
without further setup. To refresh the committed directory instead, use `--out` to it:

```bash
python3 -I tools/extract/extract_all.py --db-dir <DB> --lang-file <en-US.bin> --out apps/bezgelor_data/priv/data
```

## Instance maps (Holotable)

```bash
python3 -I tools/extract/extract_maps.py --client-dir "<your install>/Patch"
```

Writes one PNG per map level of the instances (97, about 130 MB in all; under a minute) to `maps/` under the data directory, where
`BezgelorData.InstanceMaps` reads them (`--out` names another directory, outside the repository). It takes the
levels from `MapZone.json` and `MapZoneWorldJoin.json`, so run the extraction above first on a checkout without
them. The images are the game's, so keep them to yourself as you keep the client.

## Checking an extraction

`--check DIR` compares a fresh extraction with an existing data directory and prints one line per
file: `identical`, `differs` (with a short reason), or `missing`. It exits 1 when anything differs or
is missing, so it works as a gate:

```bash
python3 -I tools/extract/extract_all.py --db-dir <DB> --lang-file <en-US.bin> --out /tmp/x \
    --check apps/bezgelor_data/priv/data
```

Two runs over the same client give identical output.

## Tables added after your extraction

An extraction made before the extractor listed a table lacks it. The tables the server cannot do
without are named in `BezgelorData.DataDir` (`missing_required/0`, today `PositionalRequirement.json`):
when one is absent the server logs an error naming it at start, and the client-data tests fail. Add a
single table to an existing data directory without redoing the rest:

```bash
python3 -I tools/tbl_extractor/extract_game_data.py --only PositionalRequirement.tbl \
    --texts <data>/texts.json <unpacked>/DB <data>
```

A server reads it at its next start; copy it to a server's data directory as in
[docs/deploy/README.md](../../docs/deploy/README.md#game-data).

### Upgrading to 1.2.14

Before starting the new release, add three tables to each server's extracted data directory.
The server can start without them. Without `ItemRandomStat.json`, dropped gear lacks secondary
stats. Without either `ResourceConversion.json` or `ResourceConversionGroup.json`, the Convert
button cannot complete exchanges.

From the 1.2.14 checkout, set `DB` to your unpacked client's DB directory and `DATA` to the
extracted data directory. Put both paths before `--only`, which consumes all following table names.

```bash
python3 -I tools/tbl_extractor/extract_game_data.py "$DB" "$DATA" \
    --only ItemRandomStat.tbl ResourceConversion.tbl ResourceConversionGroup.tbl
```

Check for `3 succeeded, 0 failed`. For client build 16042, the three JSON files contain 52, 90
and 64 rows respectively. Verify that the server account can read them in the directory it uses
at startup. After restarting, check the log for any of these names followed by
`is missing or empty`.

### Earlier changes

`Spell4Casting.json` of an extraction made before 2026-12-24 lacks 297 spells whose only mark is that their buff goes
with the player through a change of world. Without them such a buff ends at every change of world, and the server logs
a warning at start (`[CarriedBuffs]`). Write that one table again:

```bash
python3 -I tools/tbl_extractor/extract_game_data.py --only Spell4Casting \
    --texts <data>/texts.json <unpacked>/DB <data>
```

`ModelEvents.json` is read from the client's models, so `--only` does not write it. Without its `itemweapons` table
creatures fight as if they held nothing, and the server logs an error at start: run
`extract_all.py --client-dir <install>/Patch --out <data>` again, which writes the other tables too.

## Related

* [Unpacking your WildStar client](../archive/README.md) — the archive format and the unpacker.
* [WildStar data extraction tools](../tbl_extractor/README.md) — the table, language and transform
  tools this command drives.
* [NexusForever spawn import](../spawn_importer/README.md) — `creature_spawns.json`, the captured
  (NexusForever) world data, rebuilt by its own one command. Not part of this extraction.
* `apps/bezgelor_data/priv/provenance.json` and [docs/design/provenance.md](../../docs/design/provenance.md) —
  which committed files are extracted, captured, derived or designed. Captured (NexusForever) and designed data
  are not rebuilt by this command.
