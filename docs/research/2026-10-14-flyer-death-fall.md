# Dead flyers come down (terrain heights from the client's map files)

Client test 2026-10-14 (Exile, level 14, Galeras, 21:27 to 21:29 in
`logs/dev.log.1`): two Honeysting Strikers (Creature2 21644) were killed. They
dropped loot, but the corpses stayed in the air with no health until they
despawned. In retail a dying flyer fell to the ground.

## What we sent, what the client does with it

On a kill `Zone.Creatures.kill` sent ServerEntityHealthUpdate (0),
ServerEntityDeathState (dead) and, if the creature was moving or facing a
target, a stop where it was (SetStateDefault, SetMoveDefaults, SetPosition,
SetRotationDefaults). The position stayed the one it died at.

The client (decompiled, `$XDG_DATA_HOME/bezgelor/re/ghidra`):

* ServerEntityDeathState (0x088C) is handled at `0x1403db870`: find the unit,
  call `0x14045e740` (unit death), which calls `0x14045ec90`. That sets the
  dead flag (unit +0x250), clears its effects (`0x14045dd00`), refreshes its
  activations (`0x14046c300`) and, for the player, opens the death UI. Nothing
  touches movement, mode, state or position.
* The only ground correction is in the movement tick `0x1405b5070`: with
  state bit 0x100 (SetStateDefault in Walk mode) it lowers the drawn unit by
  at most 2 m onto the terrain (docs/research/2026-10-09-client-error-logs.md).
  It doesn't look at the dead flag.
* Create flag 0x40 (NexusForever's `IsHoveringUnit`, unit +0x1b0 in
  `0x140456960`) only skips a 1 s delay before the model's birth sequence
  (`0x140467f50`); 0x80 (`NoDeathDelay`) is unit +0x1b1. Neither moves a corpse.

So a unit that dies 15 m up is drawn 13 m up until it goes. NexusForever's
`UnitEntity.OnDeath` sends nothing about movement either. In retail the corpse
came down; we had no terrain at all.

## Terrain heights (new)

The client's map files hold the terrain: `Map/<Map>/<Map>.ZZXX.area`, one per
512 m area (ZZ, XX: grid z and x in hex, 64 = the world origin; the order was
settled against the spawn heights below), 16 x 16 cells of 32 m, each with
19 x 19 uint16 heights (17 x 17 vertices 2 m apart plus a border),
height = value / 8 - 2048. This is the format NexusForever's MapGenerator
reads (`NexusForever.IO.Area`), with our own small output file:

* `tools/terrain/extract_terrain.py` extracts the area files with the archive
  extractor (`$XDG_DATA_HOME/bezgelor/re/tools/archive_extractor`, read only) and
  writes one `<Map>.bzt` per map (128 x 128 grid index, 256 cell offsets per
  area, 578 bytes of heights per cell). Default: every map with captured
  spawns (Eastern 66 MB, Western 131 MB, NewCentral 97 MB,
  NewPlayerExperience 9 MB, ShiphandHungerFromtheVoid 4 MB; 85 s).
* The files are generated from a client installation and not committed.
  Directory: `config :bezgelor_data, :terrain_dir`, else
  `BEZGELOR_TERRAIN_DIR`, else `$XDG_DATA_HOME/bezgelor/terrain` (generated there on
  the host).
* `BezgelorData.Terrain.height_at(world_id, x, z)` reads three small blocks
  (no process, no memory held) and interpolates on the cell's triangles as
  NexusForever's `MapFileCell.GetTerrainHeight`. Without a file it returns nil
  and logs once per map.

**Check** (`tools/terrain/check_spawns.py <dir> <Map>`): captured spawns within
0.5 m of the terrain: Eastern 16,106 of 24,813, Western 15,274 of 22,773,
NewCentral 13,314 of 19,449. The rest fly, swim, stand on buildings, bridges or
props (not in the terrain), or are in caves (below it).

## Who is a flyer

No client table gives a creature a movement type. The Creature2 flags, against
the captured spawns of Eastern, Western and NewCentral (non-object creatures):

| Flags | more than 3 m above the terrain | on it (within 3 m) | below it |
|---|---|---|---|
| 0x20 (birds, insects: Razorbeaks, Feathersquall, Steamgliders) | 416 | 203 | 50 |
| 0x1000 (hovering: probes, gliders, Augmentors, Stingers) | 653 | 1,086 | 315 |
| 0x20 + 0x1000 (Honeystings, Buzzbings, Stormwings, Mossbeaks, Skytalons) | 990 | 353 | 47 |
| 0x200 (swimmers: Chaar, Shellarks, Piranhas) | 571 | 586 | 2 |
| none | 2,482 | 31,821 | 3,038 |

The airborne ones without a flag are mostly on structures (Soulcore and
Crimson units in buildings, Hijunga villagers in tree houses, Thayd citizens).

**Rule (designed):** a creature falls when its Creature2 flags have 0x20 or
0x1000, not 0x200, and it isn't an object (archetype 29: nests, crystals,
crates), and it died more than 2 m above the terrain. Ground creatures never
fall, so one killed on a bridge or an upper floor doesn't drop through it.

## The fix

`BezgelorWorld.Zone.CorpseFall` (pure) and one hook in `Zone.Creatures.kill`:

1. `landing/3`: for a flyer, the terrain height under where it died; more than
   2 m below: `{:fall, landing, ms}`, with ms = sqrt(2h / 9.8) s (at least
   250 ms).
2. One ServerEntityCommand: SetState 0x100 (the client's ground bit, so it
   settles on its own terrain at the end), SetMoveDefaults, SetRotation (its
   spawn facing, blended), SetPositionPath from where it died straight down,
   at h / time. Then the death state, as before.
3. The entity's position is the landing point at once: loot pinatas
   (`Loot.killed` uses the corpse's position), the loot range check, a player
   who comes into view later (ServerEntityCreate at the landing point) and the
   despawn all see the corpse on the ground.

Logging: `[CorpseFall]` debug line per fall; telemetry
`[:bezgelor, :corpse_fall, :fall]` (drop, ms; creature_id, world_id).

**Tests:** `apps/bezgelor_data/test/terrain_test.exs` (the file layout, the
interpolation, missing files; against the generated Eastern terrain when it
exists), `apps/bezgelor_world/test/bezgelor_world/zone/corpse_fall_test.exs`
(the rule, the fall, a Honeysting Striker spawn of Galeras killed 15 m above a
test terrain: the fall packet byte for byte, the corpse on the ground; 1 m up:
no fall; the oracle accepts the fall and the death state, and refuses them cut
short).

## Open questions (client test)

* Does the corpse animate well on the way down (the death animation plays while
  the path runs)? The fall is a straight path at constant speed, not
  accelerating (we have no keyed position command yet).
* Low hoverers: many Honeystings are captured 0.1 to 2 m above the terrain
  (their model hovers above its origin). Those don't fall (the client's own
  ground correction covers 2 m); their death animation should lower the model.
  If a corpse still floats a metre or two up, the death animation isn't doing
  it and we need another look.
* Where does a flyer killed over a building come to rest? Answered 2026-12-23:
  see "Floors of buildings" below.
* Swimmers stay where they die (designed; retail behaviour not known).

## Client test checklist (#405)

1. Teleport to the Honeystings of Galeras (world 51):
   `!teleport coordinates 4556 -858 -2201 51`.
2. Kill a Honeysting Striker (or a Honeysting Hivebomber) while it is in the
   air. It should drop straight down to the ground as it dies (about 1 to 2 s
   from 10 to 20 m), and lie there.
3. Its loot should be on the ground next to the corpse; pick it up.
4. Click the corpse (select it): it should be selectable where it lies.
5. Kill a ground creature nearby: nothing changes for it.
6. Optional: kill a Pollinating Buzzbing (they fly 10 to 50 m up, e.g. around
   `!teleport coordinates 4540 -860 -2130 51`); it should fall the whole way.

## Floors of buildings (2026-12-23)

**Retail.** A Wired Buzzard (51528) killed in the station of "We Built This Sentry" lies on the station's floor for six
seconds and fades (https://www.youtube.com/watch?v=Bfzosh-Ny0w&t=855, 14:15 to 14:21). The terrain is 105 m below. Over
open ground King Honeygrave (29688, 0x1000) lies on the terrain about a second after his death
(https://www.youtube.com/watch?v=Ta8Te4EOONU&t=168). Neither shows whether the server moved the unit or its death
animation did.

**How many places.** Of 4,486 flyers of the capture and of the project's data files on the six maps with a terrain file,
1,195 are more than 2 m over the terrain with a surface of the client's map in between. It counts places, not deaths,
and some of these units cannot be killed.

**Rule.** The corpse comes to rest on the highest surface at or under the place of death; the terrain is one of the
surfaces. Terrain up to 5 m over that place is its ground as well, and the corpse stays. Heights known without the
client's map do not answer it: the height of the nearest ground creature does not give the floor at nine places of ten,
and the flyer's own spawn height is within 2 m of it for 71 % of them, but for none of the 1,154 flyers in open air.

**The heights.** `tools/terrain/extract_floors.py` reads the collision meshes of all placed props and building sectors
and keeps the heights of the faces that look up at the middle of each 1 m square, floors above one another included
(`<Map>.bzf`, beside the `.bzt` files; the layout is in the script). `BezgelorData.Floors` looks a point up when a flyer
dies. On a sample (84 squares of 128 m drawn at random from the 2,902 round the flyers, 60 random points in each, a
corpse 1 m over a random surface there; the script is not in the repository) the kept height was within 1 m of the mesh
at 94 % of the points with one surface and at 92 % of those with several; with squares of 2 m, at 91 % and 85 %. The
rest are edges and steep rocks.

**Not covered.** The decoration of a live event, props the server spawns as units, and places with no unit or captured
flyer's patrol within 64 m: the corpse falls to the next surface the files know. Doors and the client's invisible
blocking volumes are left out. No recording shows a flyer that died over a steep rock or a spire; it lies on it here.
Beside a ramp or stairs the floor can be more than 0.6 m over a flyer that fights at its target's height; the corpse
then falls past it.

**Client test (2026-12-23).** A Wired Buzzard killed 8 m over the station's floor falls to it and lies there, as in the
recording; a Reprogrammed Augmentor (25997) lies on the platform of Augment Facility X426; a Honeysting Striker killed 9 m
over the open ground of Galeras falls to the ground as before. On a floor 1.6 m over the terrain (world 51, 4587.4, -1107.9,
-3688.3) the state bit 0x100 made the client draw the corpse on the terrain, with only its top above the floor. The fall to a
floor is therefore sent with state 0, and the whole corpse then lies on it.
