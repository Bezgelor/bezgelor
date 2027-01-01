# Placement check

Checks the units the project places itself against the client's own floors, walls and props. For each unit it
reports whether the unit floats over its floor, is sunk into it, stands inside a prop or has no surface under it,
and gives the nearest spot where a player can stand. Run it after every change that places units. See
[When to run it](#when-to-run-it).

## Run it

1. Use Python 3.11 or newer with NumPy (`tools/traversal/requirements.txt`), and have `elixir` on your path (with
   mise: `eval "$(mise env -s bash)"`). `ELIXIR` names another command; `--no-scripts` runs the check without it and
   leaves out the units that code places.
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

The check needs the client files and the creature tables extracted from them (`tools/extract`), so it cannot run
in the checks on GitHub. Keep the client files and the reports out of Git.

### Where the project runs it

The project's shared test machine does not hold the client archive (`ClientData.archive`, about 13 GB), so the
check runs on the machine that does: one process (`--jobs 1`) at low priority (`nice -n 15`), the check only and
no server or `mix` test. The unit tests and the control-point test run there too, from the same checkout.
Everything else runs on the shared test machine.

## Walk an instance's rooms

`room_walk.py` asks a different question: can a group get from where it starts to its bosses? It walks each room of
an instance; one without rooms it walks from its start to the first boss, and from each boss to the next. It reports
the start's height over the floor, whether a player can leave the start, and whether a walking body reaches each boss.
A door of the map counts as shut unless a unit of the instance document is bound to it (`active_prop_id`), as in the
client.

```sh
python3 -I tools/placement_check/room_walk.py ultimate-protogames
python3 -I tools/placement_check/room_walk.py ultimate-protogames --room bev_o_rage --json .tmp/walk.json
```

The walk knows no jump, lift or teleporter: outside instances with rooms, "NO WAY" is a question to look into, not a
verdict. One room takes up to three minutes and about 600 MB. Exit 0 means that every goal is reached.

## Walk from where a door sets a player down

`landing_walk.py` asks of each destination of `objective_teleports.json`: can a player walk from there into the void?
A zone's exit marker can lie outside its door, where the floor ends over nothing; the Enigma Chamber's two do, and
players whom the door in Illium set down on the Reception's fell out of the world. Run it for a row you add or change, and for the whole table after a
batch of them.

```sh
python3 -I tools/placement_check/landing_walk.py --creature 62188
python3 -I tools/placement_check/landing_walk.py --all --jobs 3
```

* `void`: a walk that stays within 23 m of the landing ends in the void, and the player sees the void from where they
  are set down; or the landing has no floor at all. Correct the row.
* `open`: such a walk under the open sky, where terrain often has a hole at the mouth of a cave. Look at it in the
  client.
* `unread`: a piece of the map there could not be read, which looks like the void. Look at it in the client.
* `closed`: none of these.

A unit of the table that `creature_spawns.json`, `designed_spawns.json` or `designed_scenery.json` places counts as a
shut door, a lever or a console too; a landing that only such a unit closes is printed with its id. Exit 0 means that no
landing is `void` or `unread`.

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
* `crashed_ships.json`
* every event of `designed_live_event_spawns.json`
* the new positions in `designed_spawn_moves.json`
* every unit with a creature and a position in `instances/*.json`, such as spawns, doors, entrances and totems

and, from Elixir code (see [Units that code places](#units-that-code-places)):

* every `{:spawn, creature, position, opts}` of a zone script whose position the source states
* the units of the housing plugs (`@layouts` of `BezgelorWorld.Housing.PlugChallenges`, `@prop_units` of
  `BezgelorWorld.Housing.Plugs`), and the units a plug's script places on its plot

It does not check the captured world (`creature_spawns.json`) or the client's own rows. It reads the captured units
only for the map prop they are bound to: an instance's `entrances` name such a unit by creature and position.

For each unit it reads the scene around the unit from the client archive, using the readers of
`tools/traversal`. The scene holds the terrain, the collision mesh of every placed prop and every sector of
every placed building. For an event's units it also holds the event's decoration (below). Doors are left out, because their open and shut states differ. Nothing is extracted or
written except the report.

| Verdict | Meaning |
|---|---|
| fine | The unit stands within 1.0 m above or 0.4 m below the highest surface under it, or up to 2.0 m above the terrain; or it is bound to a map prop (`active_prop_id`) or set into one (`in_prop`) and stands within 0.1 m of that prop's own origin: the client itself puts the model there. |
| floating | The unit is more than 1.0 m above that surface (2.0 m when the surface is the terrain). A unit whose height comes from retail counts as fine up to 3.5 m: its place is `reference`, it is sent at its own height (`keep_height`), and it has no `height` entry, which marks a height the project worked out. |
| sunk | The unit is more than 0.4 m below that surface; or has no floor under it and a surface lies within 1.5 m over its head; or lies up to 10 m under the terrain with no floor under it, or with a floor that is further away than the terrain. |
| inside a prop | The unit is inside a prop at least 0.6 m thick, and no free spot lies within 0.35 m. The prop a unit is bound to (`active_prop_id`) is left out: the client draws the unit in its place. So is the prop an instance's unit is set into (`in_prop`), such as a forge in its frame. |
| inside a collision volume | As inside a prop, but every such prop is one of the client's invisible blocking volumes (`collision_cube_*`, `collision_sphere_*` and the like). The unit is visible, but a player cannot stand where it stands. |
| no surface | Nothing is under the unit. Where a heightmap point has no triangle but a standing spot lies within 1.7 m, the unit counts as fine. |
| unknown | The archive could not be read there, or the client has no map of the world. A new unknown unit counts as a finding. |

A free standing spot is a surface of at most 45 degrees, not inside a prop, with 1.8 m of headroom, within
6 m of the unit.

The client lowers a unit onto the terrain under it, by at most 2.0 m (the client's own limit,
`docs/research/2026-10-09-client-error-logs.md`), so a unit up to 2.0 m above the terrain counts as fine.
This does not hold for a unit sent at its own height (`keep_height`, or a museum's `display`), nor above a
prop or a building's floor (when the terrain lies just under such a floor, the client can still draw the unit
sunk into it: the check does not see that), nor for a unit that hovers, swims or is tipped over. Where a piece of the
scene could not be read and may reach the unit, such a unit is unknown, as the missing piece may be its floor. The client also draws a unit
less than 2 m under the terrain on the ground; the check still reports it as sunk, because the server has it there.

A unit is counted but not judged when it is drawn in place of a prop of the client's own map
(its own `active_prop_id`; the report still gives its verdict), or when its Creature2 description says it is invisible, a trigger, a light, a
sign, an arrow, a marker, a barrier, a hologram projector, flying or hovering.

### Units that code places

`script_units.exs` reads the source with Elixir's own parser. It compiles nothing and runs no script. It works out an
expression made of literals, module attributes, loops over them and the module's own functions, so a position in a table, a
loop or a helper counts as stated. A lookup in such a table with a key that is only known while the server runs gives each row of
the table. Where a script picks one of several creatures, the unit has no creature in the report.

`script_units.py` finds the world: the map a script is bound to, the world of its public event, or the world in which the
creature it is bound to stands. A unit of a housing plug is judged in the plug's own map, at its offset from the middle and
the ground of the plug's cell, because every plot shows that cell as it is. A unit drawn as the invisible man is counted
but not judged: the cell draws the thing itself.

A place that is only known while the server runs cannot be checked: beside a player, at another unit, on a platform, or from a
row of a data file (the data file's own units are checked as such). The report counts these lines, and `not_seen` in
`report.json` lists them. To have a unit checked, give it its position in a module attribute of its script.

### The decoration of an event

During an event the client can lay another map (a plug) on a part of a capital (a socket), and the server moves or
drops the units in it. The rows are in `designed_live_event_plugs.json`. The check judges the units of an event as
they stand with that decoration:

* Units in a socket's `moves` are judged at their new place, and those in `gone` are left out.
* The ground of the socket is the city's and the plug's, mixed by the weight the plug map holds for each point, as
  the client mixes them. Near the socket's edge the city's ground usually counts alone.
* The plug's props stand there, and the city's props that are marked to give way to a plug do not.

Units that are not of the event are judged without decoration, and the captured units of a city are not judged at all.

## Control points

`controls.json` lists positions of our own units with the verdict the check must give for each. In every world
the check covers, the control points of that world run first. If any comes out differently, the world is
reported as not trusted and none of its units are judged. The report lists which worlds were checked against
control points and which were not.

The file holds only positions from our own data and the expected verdicts. It holds no number read from the
client's map files. To add a control point, take a unit whose verdict is known, for example from a position
that was fixed after a report from a test, and add both its old and its new position. A control point with an `event`
is judged with that event's decoration.

## Limits

* A free spot shows where a player can stand, not that a player can walk there. `tools/traversal/world_trace.py`
  checks a walk.
* Units meant to float, such as a balloon or a flying creature, are reported as floating unless their
  description says so or their creature is listed in `IN_THE_AIR` (`placement_check.py`) with the reason.
* The check sees the client's props, not our units: a present that lies on another present shows as floating.
* A building placed without a dressing is read as its walls and floors only. If something furnishes it, a unit inside
  that furniture counts as fine.
* A unit counts as inside a prop when a ray straight up and a ray straight down both cross the prop's surface
  an odd number of times. A prop with an open collision mesh, or one made of separate sheets (a roof above and a
  floor below), can still give a wrong answer; the report names the prop so that it can be looked at.
* The scene of a unit reaches 40 m above and below the units it holds, so a prop whose only face above the unit is
  further away is not seen.
* Several worlds share a map. The check reads the map of the unit's world.
* A unit whose place a script works out while it runs is not checked; the report counts those lines (see
  [Units that code places](#units-that-code-places)). `settler_structures.json` holds creature ids and no positions: a
  settler's improvement stands at its captured or designed site, and only that site is checked.
* A unit placed by a script can be meant to hang in the air for a moment, such as a falling pod. It is listed in
  `baseline.json` like any other known finding.

## Tests

```sh
python3 -I -m unittest discover -s tools/placement_check -v
```

Without `WILDSTAR_CLIENT_INDEX`, the control-point test is skipped; without `elixir`, the tests that read a script's source.
