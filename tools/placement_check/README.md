# Placement check

Checks the units the project places itself against the client's own floors, walls and props. For each unit it
reports whether the unit floats over its floor, is sunk into it, stands inside a prop or has no surface under it,
and gives the nearest spot where a player can stand. Run it after every change that places units. See
[When to run it](#when-to-run-it).

## Run it

1. Use Python 3.11 or newer with NumPy (`tools/traversal/requirements.txt`).
2. Point `WILDSTAR_CLIENT_INDEX` at the `ClientData.index` of your own build 16042 client. The matching
   `ClientData.archive` must be beside it.
3. Check one world, several worlds, or all of them:

   ```sh
   export WILDSTAR_CLIENT_INDEX="$XDG_DATA_HOME/bezgelor/client/Patch/ClientData.index"
   python3 -I tools/placement_check/placement_check.py --world 51 --out .tmp/placement
   python3 -I tools/placement_check/placement_check.py --all --jobs 6 --out .tmp/placement
   python3 -I tools/placement_check/placement_check.py --changed-since origin/main --out .tmp/placement
   ```

4. Read `report.md` in the `--out` directory. `report.json` holds every unit with its verdict.

Exit 0 means no new finding. Exit 1 means at least one unit is wrong, or could not be read, and is not listed in
`baseline.json`. Exit 2 means a control point failed. A command-line error also ends the run before it starts.

`--changed-since REF` checks only the units that were added, moved, bound to another prop or given another standing of their height since commit `REF`. One world takes about
two minutes for 1,400 units. `--jobs N` checks N worlds at once, each in its own process of about 500 MB.

The check needs the client files, so it cannot run on CircleCI. Keep the client files and the reports out of
Git.

### Where the project runs it

The project's shared test machine does not hold the client archive (`ClientData.archive`, about 13 GB), so the
check runs on the machine that does: one process (`--jobs 1`) at low priority (`nice -n 15`), the check only and
no server or `mix` test. The unit tests and the control-point test run there too, from the same checkout.
Everything else runs on the shared test machine.

## When to run it

Run it after every merge that adds or moves units, such as a daily batch or a content pull request. Use
`--changed-since` with the commit the batch started from. Treat a new finding like a failing test: correct the
unit's position, or record why it is meant to stand there.

## Known findings

`baseline.json` lists the findings that are already known, each by the unit's source file, world, creature,
position and verdict. A unit that could not be read is a finding with the verdict `unknown`, so a new one fails the
check; a unit whose scene becomes unreadable loses its old entry and shows as a new `unknown` one. A finding
listed there does not fail the check; the report still lists it, and its "New findings" section lists only the
others. The file holds only our own data and the verdicts, no number read from the client's map files.

After a unit is fixed, or after a reviewed batch of findings is accepted, write the baseline again for the
worlds concerned. It replaces the entries of those worlds only:

```sh
python3 -I tools/placement_check/placement_check.py --world 51 --write-baseline --out .tmp/placement
```

`--write-baseline` needs whole worlds (`--world` or `--all`). It leaves the entries of a world whose control point
failed as they are, because that world is not judged.

## What it checks

It reads these units:

* `designed_spawns.json`
* `designed_scenery.json`
* every event of `designed_live_event_spawns.json`
* the new positions in `designed_spawn_moves.json`
* every unit with a creature and a position in `instances/*.json`, such as spawns, doors, entrances and totems

It does not check the captured world (`creature_spawns.json`) or the client's own rows. It reads the captured units
only for the map prop they are bound to: an instance's `entrances` name such a unit by creature and position.

For each unit it reads the scene around the unit from the client archive, using the readers of
`tools/traversal`. The scene holds the terrain, the collision mesh of every placed prop and every sector of
every placed building. Doors are left out, because their open and shut states differ. Nothing is extracted or
written except the report.

| Verdict | Meaning |
|---|---|
| fine | The unit stands within 1.0 m above or 0.4 m below the highest surface under it, or it is bound to a map prop (`active_prop_id`) or set into one (`in_prop`) and stands within 0.1 m of that prop's own origin: the client itself puts the model there. |
| floating | The unit is more than 1.0 m above that surface. A unit whose height comes from retail counts as fine up to 3.5 m: its place is `reference`, it is sent at its own height (`keep_height`), and it has no `height` entry, which marks a height the project worked out. |
| sunk | The unit is more than 0.4 m below that surface, or has no floor under it and a surface lies within 1.5 m over its head. |
| inside a prop | The unit is inside a prop at least 0.6 m thick, and no free spot lies within 0.35 m. The prop a unit is bound to (`active_prop_id`) is left out: the client draws the unit in its place. So is the prop an instance's unit is set into (`in_prop`), such as a forge in its frame. |
| inside a collision volume | As inside a prop, but every such prop is one of the client's invisible blocking volumes (`collision_cube_*`, `collision_sphere_*` and the like). The unit is visible, but a player cannot stand where it stands. |
| no surface | Nothing is under the unit. Where a heightmap point has no triangle but a standing spot lies within 1.7 m, the unit counts as fine. |
| unknown | The archive could not be read there, or the client has no map of the world. A new unknown unit counts as a finding. |

A free standing spot is a surface of at most 45 degrees, not inside a prop, with 1.8 m of headroom, within
6 m of the unit.

A unit is counted but not judged when its Creature2 description says it is invisible, a trigger, a light, a
sign, an arrow, a marker, a barrier, a hologram projector, flying or hovering.

## Control points

`controls.json` lists positions of our own units with the verdict the check must give for each. In every world
the check covers, the control points of that world run first. If any comes out differently, the world is
reported as not trusted and none of its units are judged. The report lists which worlds were checked against
control points and which were not.

The file holds only positions from our own data and the expected verdicts. It holds no number read from the
client's map files. To add a control point, take a unit whose verdict is known, for example from a position
that was fixed after a report from a test, and add both its old and its new position.

## Limits

* A free spot shows where a player can stand, not that a player can walk there. `tools/traversal/world_trace.py`
  checks a walk.
* Units meant to float, such as a balloon or a flying creature, are reported as floating unless their
  description says so.
* A unit counts as inside a prop when a ray straight up and a ray straight down both cross the prop's surface
  an odd number of times. A prop with an open collision mesh, or one made of separate sheets (a roof above and a
  floor below), can still give a wrong answer; the report names the prop so that it can be looked at.
* The scene of a unit reaches 40 m above and below the units it holds, so a prop whose only face above the unit is
  further away is not seen.
* Several worlds share a map. The check reads the map of the unit's world.
* Units that a script places, rather than a spawn table, are not checked: a quest giver set by a quest script, and
  the housing challenge units, whose positions are relative to a plot. `settler_structures.json` holds creature
  ids and no positions, so it adds nothing to the check. This gap is tracked in
  [issue 2999](https://github.com/jrimmer/bezgelor/issues/2999).

## Tests

```sh
python3 -I -m unittest discover -s tools/placement_check -v
```

Without `WILDSTAR_CLIENT_INDEX`, only the control-point test is skipped.
