# NexusForever spawn import

`apps/bezgelor_data/priv/data/creature_spawns.json` is the captured world data
of the server: every NPC, mob, world object and gathering node that NexusForever
recorded from retail WildStar. One command rebuilds the committed file from the
committed SQL:

```bash
python3 -I tools/spawn_importer/build_spawns.py --out /tmp/creature_spawns.json
```

By default `--out` is the committed file itself, and `--check` compares the
result with it and exits 1 on any difference:

```bash
python3 -I tools/spawn_importer/build_spawns.py          # refresh the committed file
python3 -I tools/spawn_importer/build_spawns.py --check  # gate: identical or not
```

Two runs over the same SQL give byte-identical output. As of this writing the
build is byte-identical to the committed file: 13 worlds, 67,684 creature
spawns and 10,343 object spawns (29,504 before the duplicate rule, step 5).

## Worlds with no capture: Farside, Northern Wastes, Star-Comm Basin, Crimson Badlands

NexusForever has no capture of Farside (world 1421), the Northern Wastes (world 1658), Star-Comm Basin
(world 2979) or the Crimson Badlands (world 2997). Arcterra (world 3335) came after the archive and has no
sightings in it. Their
spawns are in
`apps/bezgelor_data/priv/data/creature_spawns_jabbithole.json`, which
`jabbithole_spawns.py` writes from the Jabbithole archive's sightings (its docstring
gives the method and the check against Whitevale and Ellevar). The file is derived
data and says so (`provenance`, `basis`). The server reads it after
`creature_spawns.json` and adds each world that file does not hold, so the captured
file and `build_spawns.py` are not involved. One run places one world (`--world`,
`--zone-name`; Farside by default) and keeps the file's other worlds.

The archive keys a creature by name, so one of two units with the same name had the sightings of both. Step 5 gives
a quest's unit that stood nowhere its own back (`share_sightings`). Farside has one half for each side and many units twice, once
for each: there the client's tables say whose a unit is and where its places are, and each has the sightings nearest to its own
(`share_twins`). Step 6 puts back places of objects a quest,
path mission or challenge uses that step 2 had merged with a neighbour (`add_close_units`, from a list of 440 places of 52 objects;
the docstring names those looked at and left out). Step 7 corrects names that several units share (`right_rows`).
Step 8 leaves out the creatures at places where recordings show nobody (`clear_places`). Step 10 places units the extract
has no Creature2 row for because the client's name carries its plural (`add_plural_names`, `PLURAL_NAMES`).
Step 11 thins out units that shared their places and got a spawn each, and puts those that stay on their spots
(`share_places`, `SHARED_PLACES`). Step 12, which runs before step 5, leaves out what an ability makes for a while: tether
anchors, mines, vortexes, and the plants a harvest brings out now and then (`leave_out_transients`). Step 13 leaves out the
units of the Beryl Forest that the minimaps of four recordings do not show (`leave_out_unseen`, `UNSEEN`).
`--share-only` runs step 12 and steps 5 to 8, 10, 11 and 13 on the file as it is.

The archive's heights are whole metres too, so a creature is up to half a metre off its floor. `floor_heights.py` (step 9) puts
those within 0.6 m of the terrain, or 0.5 m of a building's or a prop's floor, on it, and leaves alone what hovers, floats or swims and every unit
another file or a test names by its exact place. It needs the client's files and changes nothing the second time. The importer itself gives
nine units of Farside's Dominion it does not reach their floor (`SUNK`, `raise_sunk`).

Step 13 also leaves out the attackers of Farside's defence fights, which the archive saw while somebody fought there and which
come with the fight (`HOLDOUT_ATTACKERS`): each row names its mission or quest and the recording, or the client's text, it rests on.

## Credit

The rows are [NexusForever](https://github.com/NexusForever/NexusForever)'s
captures of the retail game, from the
[NexusForever.WorldDatabase](https://github.com/NexusForever/NexusForever.WorldDatabase)
repository (AGPL-3.0, the same licence as this repository); the underlying game
content is Carbine's. The committed SQL under `nexusforever_sql/` is the
`7397e7f` revision the file header names. Bezgelor converts those captures into
the JSON the server loads; the conversion, not the data, is ours.

## Where the SQL comes from

The tool reads the committed `nexusforever_sql/` (revision 7397e7f). `--nf-dir DIR` reads the WorldDatabase
`.sql` files under DIR instead, for a re-import from a newer revision (only when given: a checkout found through
the environment could be at another revision). `nexusforever_converter.py download`
fetches a fresh copy into an output directory of your choice.

## What each step does, in order

The file was built by hand over several commits; the tool performs those steps in
the order they happened. Every step is a rule here or a committed overlay.

1. **Creature merge** (`nexusforever_converter.py merge`). Every `entity` row
   whose type is a unit model (NonPlayer 0, Simple 10, AiTurret 13,
   SimpleCollidable 32) becomes a creature spawn, with its spline, stat
   overrides, factions and `QuestChecklistIdx`; the world of each SQL file is
   `SET @WORLD`. Zones that share a world id (a continent's zones) are merged,
   the world taking the first zone's name and a `(+N more)` count. This is the
   67,684 creature spawns the data map already found reproducible (commit
   cff4c84e uses the patrols it carries).
2. **Legacy object import.** Every `entity` row of a type other than NonPlayer
   (0) with a creature id becomes an object spawn, so the Simple, AiTurret and
   SimpleCollidable rows the merge already took come out twice (step 5 drops
   the second copy). This is `extract_spawns.py` (commit 843a6d81, since deleted
   from the tree), restored here as `legacy_objects`. It is what produced the
   29,504 object spawns, and the 5,015 HarvestUnit (type 5) nodes among them: the
   `resource_spawns` block of commit 9055054c was dropped at the next
   regeneration and the nodes stayed as objects (the "the real gathering nodes
   are the HarvestUnit object spawns" note in commit 4308fc28). The import skips
   `Instance/Tutorial`: the New Player Experience capture arrived after it
   (commit a4a1c176) and is imported as creature spawns, so its objects are not
   duplicated. See `resource_spawns` below.
3. **Placeholder worlds** (`overlay.json`). Worlds 1537 and 1634 exist only in
   the committed file. Commit 231eb02d added them (with invented spawns);
   commit a4a1c176 left them as empty zones so the server still starts the two
   Arkship tutorials. The overlay holds them verbatim, key order included.
4. **Active props** (`add_active_props.py patch`). Some units replace a prop of
   the client's world (mailboxes, terminals, doors); the capture's
   `ActivePropId` tells the server which, and `ServerEntityCreate`'s
   WorldPlacement needs it or the prop and the unit are drawn on top of each
   other (commit cb54ae62). The patch matches each spawn to its SQL entity by
   world, creature, entity type and position and appends `active_prop_id` after
   the other keys.
5. **Duplicates** (`drop_duplicate_objects`). An object spawn with the same
   creature, position and rotation as a creature spawn of its world is the same
   SQL entity written by both steps 1 and 2, and is dropped: 19,161 rows (every
   type 10, 13 and 32 object: world 22 6,526, 51 6,731, 426 167, 870 185, 990
   232, 1061 4,717, 1387 446, 3404 157), among them the seven Firestorm
   Flingatrons (30840) of "Call a Greenbough Guardian" in Point Firestorm, which
   were each in the file twice. The zone already spawned only the creature row
   (`BezgelorWorld.Zone.Creatures` skips an object spawn at a creature spawn's
   place), so this changes no unit in the world; tools that read both lists
   (`tools/designed_spawns/generate.py`, the day-one test knowledge) no longer
   count those units twice.

## `resource_spawns` is empty on purpose

Committing to the SQL does not give a `resource_spawns` block. Commit 9055054c
wrote the 5,015 HarvestUnit captures there with `node_type_id`, `source_zone`
and a 60 s respawn of their own; the next regeneration (231eb02d) dropped the
block, and a4a1c176 says the resource/object spawns are "left unchanged until
their entity models exist". They never came back: the HarvestUnit rows are the
entity-type-5 object spawns step 2 writes, and commit 4308fc28 later gave that
HarvestUnit object model its reader. `build_spawns.py` therefore writes
`"resource_spawns": []` and keeps the nodes in `object_spawns`, matching the
committed file. `harvest_spawns.json`, the other file 9055054c added, was
removed in 4308fc28.

## Output format

`json.dumps(..., indent=2)` with no trailing newline, exactly what the committed
file holds. `--check` reports `identical`, `missing`, or `differs` with a
structural diff (records added, removed and changed per world and kind) when the
bytes differ but the records do not.

## Tests

```bash
python3 -I -m unittest discover -s tools/spawn_importer -p 'test_*.py'
```

They build from small synthetic SQL files on a temporary directory and need no
NexusForever checkout.
