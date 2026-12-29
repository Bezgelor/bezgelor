# Holotable: 1.0 specification

> *“Little thing called cartography, people. Look into it.”* - A holographic cab driver

## What it is for

Configuring instances on a map. Holotable is a page on the portal that shows the game's own map of each instance
with everything the server currently places there. You move, add, change or remove those placements, say what you
saw and where you saw it, and get a **change file**. The change file goes into the repository by pull request.
Once merged, the server reads it.

Nothing is written to a database. The page never changes a running server.

Planning a run through an instance may come later; 1.0 is not built for it.

## Scope

1.0 covers the dungeons, raids, adventures and expeditions that have a file in
`apps/bezgelor_data/priv/data/instances/` (24 today, 97 map levels).

In 1.0:

1. Instance list and one map page per instance, with a level selector, pan and zoom.
2. The current configuration as a layer: spawns and doors (with how sure we are of each) and event objectives
   (with their text).
3. Changes: add, move, turn, edit and remove spawns and doors; confirm that something stands where the server
   puts it; pin a note to a place, an event or an objective.
4. A video beside the map, with each change able to carry the video time it was seen at.
5. Drafts kept in the browser; download and load as a file; propose on GitHub.
6. A check that validates change files and writes the summary a reviewer reads.
7. The server reading merged change files.

Later:

* The in-game add-on ("place what I'm looking at", with the real height and facing). The file format is made
  for it.
* Planning a run: routes, drawing, pull order, sharing a plan.
* Encounter and event scripting (timers, phases, abilities).
* Editing on a phone (viewing works). Open-world zones, battlegrounds and arenas.
* Reading video automatically; uploading video files.

## Who can do what

Pages, page data and map images need a signed-in account with a verified email. A signed-out visitor is sent to
sign-in. Anyone signed in can view, edit a draft and download it. What reaches the server is decided where the
pull request is reviewed.

## Maps

### Source

Each map level is the client file `UI/Maps/<folder>/UI_CRB_Revealed.tex`, where `<folder>` comes from `MapZone`,
joined to an instance's world by `MapZoneWorldJoin`. All 97 levels have this file: 2048 by 2048, DXT1, with or
without smaller copies after a 112-byte header.

`tools/extract/extract_maps.py` writes `<data>/maps/<folder>.png`; the bounds come from the tables the server
already loads. Standard library only, like the other extractors. The images are the game's: they are never
committed, and a test fails if an image appears under the committed data directory. The portal serves them from
`BEZGELOR_DATA_DIR`. A server without them shows a plain grid and says the maps have not been extracted;
everything else works.

### Coordinates

World position `(x, y, z)` has `y` up. For a level with `MapZone` fields `hexMinX`, `hexLimX`, `hexMinY`,
`hexLimY`:

```
x0 = hexMinX * 48 - 32768            x1 = (hexLimX + 1) * 48 - 32768
z0 = (hexMinY - 0.5) * H - 32768     z1 = (hexLimY + 0.5) * H - 32768      H = 32 * sqrt(3)
cx = (x0 + x1) / 2    cz = (z0 + z1) / 2    side = max(x1 - x0, z1 - z0)
u  = 0.5 + (x - cx) / side           v  = 0.5 + (z - cz) / side
```

`u` runs left to right and `v` top to bottom across the square image, from 0 to 1.

Evidence so far: server spawns drawn with this rule sit on the matching rooms in Stormtalon's Lair, Skullcano
(island and molten cavern), Ruins of Kel Voreth and Sanctuary of the Swordmaiden. That is a check by eye against
positions that are partly our own placements. The error in metres has not been measured; milestone 0 does that.

### Levels

A change records the level it was made on. For existing spawns, the level is that of the nearest client
`WorldLocation2` within 100 m (heights counted twice) whose world zone belongs to a level. Locations have a
height, so a cave under another level is told apart. The client's hex groups are absent for most instance maps,
and the terrain's zone ids cannot see under the ground, so neither is used. A spawn near no such location is
shown on the main level and marked "level unknown" (135 of the current 3,778); if that proves to matter, a small
hand-kept file of boxes can place them.

### Height

The server needs `y`, and a click on a flat map gives only `x` and `z`. A new or moved thing takes `y` from the
nearest known position on the same level within 30 m: what the instance places, or a client `WorldLocation2`
(`height_source: "nearby"`, with the distance in `height_from_m`). A borrow from more than 10 m away is flagged
on the page and in the summary. A height can also be typed, for example from a position read in game
(`"typed"`). With neither, the change is kept in the file but cannot be applied, and the page says so. A height
is never invented.

How much this covers, measured on 2026-11-30 over the instances' map art (an estimate from the images, with 25 of
the levels' drawings left out as unreadable): 14% of it is within 30 m of something already placed, 27% with
client locations added. Between neighbouring client locations, a height borrowed from within 30 m is within 3 m
of the truth about three times in four; from within 10 m, five times in six. The terrain files agree with only
about half of the client's locations inside instances, so they are not used.

## The change file

One file per proposal: `apps/bezgelor_data/priv/data/instances/holotable/<slug>/<date>-<code>.json`. Files are
only added, so two proposals never collide in Git, and regenerating an instance file does not lose them.

```json
{
  "format": "bezgelor.holotable",
  "version": 1,
  "instance": "skullcano",
  "title": "Totems at the Tugga pull",
  "videos": [{"id": "v1", "url": "https://www.youtube.com/watch?v=..."}],
  "changes": [
    {"op": "add", "kind": "spawn", "id": "ht-7k2q9m-1", "map_zone_id": 20,
     "set": {"creature_id": {"normal": 32664, "veteran": 38592}, "position": [512.0, -978.9, -371.5],
             "yaw": 90.0, "role": "trash", "encounter": "tugga"},
     "evidence": {"seen": "reference", "video": "v1", "seconds": 214, "layer_hidden": true,
                  "height_source": "nearby", "note": "two totems, one each side"}},
    {"op": "update", "kind": "spawn", "id": "sk-tugga",
     "was": {"position": [508.51, -978.86, -367.9]}, "set": {"position": [505.0, -978.86, -366.0]},
     "evidence": {"seen": "reference", "video": "v1", "seconds": 220, "layer_hidden": false,
                  "height_source": "nearby"}}
  ]
}
```

| `op` | Means | Effect on the server |
|---|---|---|
| `add` | something new stands here | added |
| `update` | change the listed fields; `was` holds their old values | changed |
| `remove` | it should not be there; `was` holds what it was | removed |
| `confirm` | it does stand where the server puts it | none; kept as evidence |
| `note` | words pinned to a place, event or objective | none |

`kind` is `spawn` or `door` (`note` needs none). A spawn is named by its `id`; a door has none, so `was` names it
by `creature_id` and `position`. `map_zone_id` is the level the change was made on. The fields are those of the
instance files. Ids and numbers only:
no client text is stored. `seen` is `reference` (seen in a recording or in the retail game, cited), `derived`
(worked out from data we hold, such as a corridor's centre line or a floor) or `guess`; it becomes the entry's
`provenance`, and the video link, time and note become its `basis`. A `reference` change needs a video link or a
note naming the source; a `derived` change needs a note saying what it was worked out from.

### Evidence that does not echo us

The map shows where the server puts things today, and a person who sees a dot tends to agree with it. So each
change records whether the server layer was hidden when it was placed (`layer_hidden`). The summary counts a
placement that lands on an existing one as **independent** only when the layer was hidden, and compares positions
flat: a height borrowed from nearby never counts as agreement. "It is right" on the page selects something shown,
so its `confirm` is never independent. The flag says the layer was off at that moment; it cannot know what the
person saw earlier.

### How the server applies files

`BezgelorData.Instances` reads an instance file, then applies its change files in name order. A change whose
`was` no longer matches, or whose target is gone, is skipped and logged; it never overwrites silently. The check
below fails on exactly those, so they are caught in the pull request. `Instances.reload/0` picks up new files
without a restart.

## Video

YouTube links play in the page. The player is loaded only after "Load video". "Mark at current time" starts a
change carrying that time; clicking a change's time seeks to it. Any other `https` link is stored and shown as a
link, with the time typed by hand.

## Proposing a change

The page offers:

* **Download** the change file (also how a draft is moved between machines or sent to someone).
* **Propose on GitHub:** opens GitHub's own new-file page for the right path, with the file filled in, so the
  person's own GitHub account makes the branch and pull request. A file too long for a link is copied and pasted
  there instead. The portal holds no GitHub credential. Filling in the content through the link is GitHub
  behaviour we rely on but its documentation names only the file name, so the page always offers a copy button
  and the download as well.

Pull requests go to `github.com/Bezgelor/bezgelor`.

## Check

`mix bezgelor.holotable.check [files]` (all committed files by default; the test suite also checks every committed
file) fails on: a
wrong format or version, a field the kind does not have, an unknown target, a `was` that no longer matches, a
creature id that does not exist (when client tables are present), a position outside every level of the
instance, a missing height, or a `reference` change with no source. It writes a Markdown summary: what is added,
moved (how far), removed, confirmed and noted, each with its source link, and which are independent.

## Limits

1,000 changes and 256 KiB per file, 500 characters per note. Notes and titles are shown as plain text; links are
accepted only if they are `https`. Limits, colours, icons and the 30 m height radius are data
(`apps/bezgelor_data/priv/data/designed_holotable.json`).

## Pages

| Path | What |
|---|---|
| `/holotable` | the instances, and drafts kept in this browser |
| `/holotable/:instance` | the map and editor |

Before release: a help guide, a News note, and a line on the Privacy page that loading a video contacts YouTube.

LiveView renders the markers over the image; one JavaScript hook pans and zooms. No new dependencies, no new
tables. A help guide
explains the page, and the release gets a News note.

## Acceptance

1.0 is done when every line below passes. Automated unless marked.

| Id | Requirement |
|---|---|
| A1 | The extractor turns all 97 levels into 2048 px images from a client install |
| A2 | Image to world and back returns the starting position within 0.1 m on every level |
| A3 | (in game) On three instances, five named spots each: the pin is within 10 m of where the tester stands |
| A4 | Every spawn of the 24 instances appears on a level or under "level unknown"; the count matches the files |
| A5 | Without extracted maps every page still renders and says why the map is missing |
| A6 | No image file under the committed data directory; the publish gates pass |
| B1 | Each `op` and `kind` can be made, edited and undone, and a draft survives a reload |
| B2 | Download then load gives an identical file |
| B3 | Pages, data and every map image refuse a signed-out or unverified visitor |
| B4 | A fixture with each check failure is refused with a message naming it; a good fixture passes |
| B5 | The server spawns an added creature, moves a moved one and omits a removed one; a stale change is skipped and logged |
| B6 | Script in a title, note or link is shown as text or refused |
| C1 | The summary marks a placement independent only when the layer was hidden |
| C2 | The largest instance's page data builds within 200 ms and is under 500 KiB, enforced by a test |
| D1 | (browser) On the test server: pick, change from a video, download, propose, check, apply, see it spawn |

## Milestones

| | Delivers | Ends when |
|---|---|---|
| 0 | Map extractor, coordinates, level rule | A1, A2, A3 |
| 1 | Read-only maps with the current configuration | A4, A5, A6, B3, C2 |
| 2 | Editing, change files, check, server applies them | B1, B2, B4, B5, B6, C1 |
| 3 | Video and "Propose on GitHub" | D1 |

Deploying needs the extracted images copied to the server (about 130 MB).
