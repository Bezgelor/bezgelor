# Explorer cartography and power maps: the mission is its zone map, orbs nothing models (design note)

Status: **cartography changed**: a Cartography (ExploreZone 16) mission completes when its zone map is fully
revealed. **Power maps not changed**: the day-one bot reports every power map (18) as `path_mission_unsupported`
with "server gap" in the detail. Evidence for the power maps: the first path-interleave run of the Exile Medic
Explorer lane, levels 15 to 22 (episodes 49 and 120): power maps 1097, 1124 and 1317, all unsupported.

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

Known limits:

* Halon Ring (2414, MapZone 48) has no hex groups: there is nothing to reveal and the client reads 0%. Entering a
  subzone of its episode's zone (2047, whose one subzone is 2048) completes the mission, as it did before
  (`Explorer.explored_by_entering?/2`, designed). What retail did with it is not known.
* That retail completed the mission at the full map is inferred from the tracker; no capture shows it.

The day-one bot walks, for each group not revealed yet, to a spawn of the world that stands within a hex of it, or
to the group's hex nearest a spawn (`DayOne.ExplorerPlan.cartography_plan/3`), until the map is complete. In the
end-to-end test it completes mission 1674 (MapZone 27, 39 groups) in about nine minutes.

## Power maps (18): the orbs are not modelled

`PathHooks.power_map_progress/4` adds one to the mission for every ClientPathExplorerPowerMapProgress of an open power map, with
no check of any orb ("no server check of the orb", designed-values.md). Nothing in the server or the data says where an orb is:

* `PathExplorerPowerMap` has `collectQuantity` (0 in 6 of 27 rows, among them row 15 of mission 1317), `distanceThreshold`, a text, an
  inactive effect and `worldLocation2IdVisual` (a place, 0 in 12 of 27 rows and in the three of this run). No orb creatures, no orb places.
* The client's power map UI runs on ServerPathExplorerPowerMapStarted / Waiting / Exited / Failed (the Lua `PathExplorerContent`
  events); the server sends none of them, so a client has no power map to play.
* A bot that sent N progress messages would finish the mission with nothing in the world behind it, so it sends none.

What a real implementation needs: where the orbs spawn (the row's visual place and threshold are the only candidates) and the
Started / Waiting messages that make the client show and race them. Both need the client data to say; neither is invented here.
