# Explorer cartography and power maps: the mission is its zone map, or a unit to follow (design note)

Status: **cartography changed**: a Cartography (ExploreZone 16) mission completes when its zone map is fully
revealed. **Power maps (18), the TRACKING missions, can be played** where `path_tracking.json` has a
row. The day-one bot does not follow a traveler yet and reports every power map as
`path_mission_unsupported`.

## Cartography (16): the mission is the zone map its objectId names

The rule before this change completed the mission when 75% of the episode zone's subzones had been entered. It
looked up the reported WorldZone in the direct children of the episode's zone, so 12 of the 20 missions could not
be walked (Galeras, 1783: 1 of 6 subzones has a place that reports it), and nothing in the client counts subzones.

What the client counts (build 1.7.8.16042, read in the client's code):

* `GetNumCompleted` (`0x14056d0d0`), type 16: 100 when the mission is complete; otherwise it looks up the map-zone
  entry of the mission's objectId (`0x140448420`, a search in the client's map-zone manager) and returns the entry's
  revealed hexes × 100 / its hexes.
* The entry's counts come from ServerZoneMap (0x01B4, handled at `0x1407131b0`): a bitmap whose size is not
  ceil(w·h/8) for the map's hex rectangle is dropped; otherwise it is copied and counted again (`0x140713400`). The
  hexes counted are those of the rectangle whose MapZoneHex flags have bit 1 clear; a hex is revealed by its bit, by
  flags bit 2, or on the parent map. The bit index (`0x140712ef0`) is (y − minY)·w + (x − minX), the one the
  server's `ZoneMap.bitmap/2` writes.
* All 20 cartography rows name the MapZone of their episode's zone (2206 and 2381 share MapZone 53). Counting as
  the client does, from its own tables, with every hex group revealed gives 100% on 18 of the 19 maps.

The server's rule follows: the mission completes when the map is fully revealed (every hex group,
`Lore.ZoneMap.complete?/2`), the moment the client's tracker reaches 100%. The progress tracker, which holds the
zone map, tells the zone `{:zone_map_complete, map}` when the map becomes complete and again at each zone entry
into a zone of that map; `PathHooks.map_completed/4` completes the open cartography missions of that map
(`Explorer.map_zone/1`). The client sends ClientPathExplorerProgressReport for areas, vistas and scout caches (types 3,
15 and 27: `0x56fc9c`, `0x57017e`) and none for a cartography mission, so the server takes none for it.

The tracker on the screen does not follow the map by itself. `PathTracker.lua` lists a cartography mission for its
fast timer but does not start that timer, so its row is drawn again only at a mission event, while the path log reads
the count each time it is opened. So at each reveal, and at each zone entry, the progress tracker also tells the zone
`{:zone_map_revealed, map, groups}`, and `PathHooks.map_revealed/5` sends a ServerPathMissionUpdate for the open
missions of that map, after the map. The client drops an update that has the numbers it holds (`0x14079d700`), so the
objective number is the count of revealed hex groups, which grows with each reveal. The client does not read that
number for this type. It is sent only, not saved.

Known limits:

* Halon Ring (2414, MapZone 48) has no hex groups: there is nothing to reveal and the client reads 0%. Entering a
  subzone of its episode's zone (2047, whose one subzone is 2048) completes the mission, as it did before
  (`Explorer.explored_by_entering?/2`, designed). What retail did with it is not known.
* That retail completed the mission at the full map is inferred from the tracker; no capture shows it.

The day-one bot walks, for each group not revealed yet, to a spawn of the world that stands within a hex of it, or
to the group's hex nearest a spawn (`DayOne.ExplorerPlan.cartography_plan/3`), until the map is complete. In the
end-to-end test it completes mission 1674 (MapZone 27, 39 groups) in about nine minutes.

## Power maps (18): a unit to follow

### What the client does (build 16042)

The mission's object holds the unit to follow, a counter and two flags, "waiting" and "ready". All seven messages name
the PathExplorerPowerMap row, the mission's `objectId` (1173: 9): the client looks for a mission of type 18 with it
(`0x1404804a0`) and ignores a message that names the mission instead.

| Message | Handler | What it does |
|---|---|---|
| Entered (0x00F6) | `0x1405725f0` | ready: the window shows `localizedTextIdInfo` and a Start button |
| Exited (0x00F7) | `0x140572670` | not ready: the window closes |
| Progress (0x00F9, from the client) | `0x14056fedf` | sent by the Start button and by the path action key while ready: the player asks to start. It is no report of a cloud |
| Started (0x00F5) | `0x140572360` | names the unit; the window shows its distance on a bar of `distanceThreshold` (`0x14056b7b0`) |
| PathMissionAdvanced (0x00F4) | `0x140572430` | adds one to the counter, which is shown where `collectQuantity` is over 0 |
| Waiting (0x00FA) | `0x1405724b0` | the window counts down `victoryPauseMS`, or GameFormula 496 where that is 0 |
| Failed (0x00F8) | `0x140572550` | clears the unit, the counter and "waiting", and says that the mission failed |

All of them are ignored when the mission is not one of the current episode's. So a run that ends because the player gets
another episode or path is told as Failed before that change is (`Zone.PlayerPaths`); a change of the world closes the
window by itself.

No message marks a victory: the window closes when the mission is complete. The effect at `worldLocation2IdVisual` is
the client's own (`0x14056b870`): it stands there while no run is on and the player is within 100 m (GameFormula 532).

### Where the way is

Each of the 25 missions has a Spline2 of its world that begins at `worldLocation2Id00`. The nodes can carry an
event (`eventId`), and `delay` says where the traveler pauses. `clouds` in `path_tracking.json` says at which events a
cloud is left (1173: event 1, nodes 11 and 24, before the two long leaps); 1856's event 2 leaves none. For most
missions Creature2 and Spell4 have rows named after the mission for the clouds and for the spells that touching one
gives; no row has the number of 3265, which begins at the same place as 3255. No table has the speed.

| Mission | Spline2 | Mission | Spline2 | Mission | Spline2 |
|---|---|---|---|---|---|
| 1097 | 6899 | 1600 | 15184 | 2284 | 15589 |
| 1124 | 6906 | 1613 | 8083 | 2301 | 11913 |
| 1168 | 6923 | 1678 | 8426 | 2307 | 11916 |
| 1173 | 9754 | 1690 | 9033 | 2315 | 13584 or 11924 |
| 1317 | 7400 | 1856 | 13868 | 3145 | 16774 |
| 1332 | 11925 | 1963 | 10669 | 3163 | 18949 |
| 1363 | 9882 | 1977 | 11003 | 3255, 3265 | 19300 |
| 1508 | 7877 | 2099 | 11111 | | |
| | | 2269 | 13402 | | |

The nodes' `frameTime` counts the metres of the way (and the delays, in seconds), but for 6906 of 1124: 8.7 for
414 m. That way is timed by its length.

### The units at the start and the end

Creature2 has units for the time before, during and after a run. Their visibility prerequisites read the state of the
mission (PathMissionState, 155: 2 open, 3 running, 4 done, `0x14056b410`), some also the path or the faction, and
`Zone.VisibilityGates` applies them.

| Mission | At the start, until the run | At the end |
|---|---|---|
| 1097, 1124 | 60217, 60207 (always but during a run) | |
| 1508, 1613 | 41065, 49420 | |
| 1690 | 46973, circling on Spline2 14196 | 47010, and two 47023 on 14197 and 14198; during a run and once done |
| 1963, 2099 | 35383, 36955 | 42900, 43605, once done |
| 3145 | 52537 | 52605, once done |
| 3163 | 56290 | 56306 or 56375 by faction, on 18987 and 18988, once done |
| 3255 (no row) | 56754 | |

Not placed, because no table says where they stand: the scientists, the tables, the consoles and
the other equipment at the end of 3163 (56305, 56374, 56396 to 56400, 56412, 56414, 56416, 56420, 56424, 56426, 56427,
63394). A construct for the start of 1856 (45865) is not placed either: the
recording shows the start without one.

### What recordings show

Nine recordings show 1097, 1317, 1332, 1690, 1856, 1977 and 3145 (their addresses are in `path_tracking.json`). The traveler stands for some 2.7 s after Start, that of 3145 for 3.9 s. Clouds
count beyond what is needed (9 of 5). At the end of its way the traveler waits, and the mission is done when the player
comes near with the clouds it needs: 1856 was done at 15 m
in the window, right under the traveler, 1317 at 15 m as its player fell under it, 1977 at some 9 m, while 1097 showed the
wait at 13 and at 8 m, and 1690 was done just after its
label showed 8 m. The window counts the height; a distance of some 7 m on the map fits all of them. No recording shows a failed run, two Explorers
at once, or mission 1173.

The designed values are in [designed-values.md](designed-values.md), "Tracking missions". The other nine missions have no
row: they offer no Start. What is missing: for 1363, the platforms of its hidden path (26747), without which a
player reaches two of the five clouds it needs; for 2315, which of its two ways is the one (both begin and
end within 2 m of each other, carry the same kinds of events and keep to the client's ground); for 1678, 2269, 2284, 2301, 2307 and 3255, the cast or the clouds (3265 is a test).
