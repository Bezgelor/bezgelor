# Live events and the SuperMall-in-the-Sky

## The switch

A live event (a holiday) is a row of `apps/bezgelor_data/priv/data/designed_live_events.json`: an id, the client's LiveEvent
and PublicEvent rows, the worlds only it opens, its quest categories, and vendor and store tags (none read yet). Its
open-world units are in `designed_live_event_spawns.json`, and the decoration it shows in the capitals in
`designed_live_event_plugs.json` (The city plugs, below). `BezgelorWorld.LiveEvents.active?/1` answers whether it is on,
and everything of an event asks it.

| Layer | Set by | Lasts |
|---|---|---|
| Calendar | the date rules below | the dates |
| Configuration | `config :bezgelor_world, :live_events`, `LIVE_EVENTS=winterfest` in a release; none by default | the configuration |
| GM override | `/c holiday <id> on`, `off` or `auto` (permission `events.manage`) | until the server restarts |

A change applies at once. The open worlds put up or take down the event's units (all but the characters that take in a
quest, see "After the end") and plugs; players are sent
ServerPublicEventTriggerUiUpdates (also at login); the instances of a closed event's worlds send their players back to
where they came from, and a character that logged out inside one logs in at that place.

## An event's quests

A quest of an event is offered only while the event is on (`BezgelorWorld.Quest.LiveEventGivers`). A quest belongs to an
event when the event names it (`quest_ids`), when a unit the event puts up gives it, when Quest2 `questCategoryId` is one of
the event's (`quest_category_ids`), or when a step needs a decoration that only the event unlocks.

| Event | Quests | Offered here without the event before this rule |
|---|---|---|
| `shades_eve` | 26: category 68, and "Trick or Treat" (9732, 9772) | 9586, 9588, 9590, 9592, 9645, 9686, 9688, 9705, 9744, 9772 in Thayd; 9587 and 9687 in Illium |
| `winterfest` | 20: category 69 without the SuperMall's two, and "Commercial Caroling" (10459, 10460) | none by a giver; 9752 to 9757 could be taken by a client that asked for them |
| `supermall` | 9829, 9830 | none |
| `starfall`, `hoverboard_zprix`, `residence_renovation` | 12, 3 and 14 | none: no giver stands, or the client's own prerequisite holds them back |

While the event is off its quests are refused by a giver, a share, a communicator call, the client's task list and a push by
the server. A giver that stands all year is out of view then, because the client draws the offer mark by itself. A player
who holds a quest keeps it. Where the giver stands all year (Shade's Eve), the holder still sees it and can hand the quest
in. Where the event puts the giver up, it leaves with the event, except for a player who has a finished quest to hand in
to it ("After the end"): the 14 Winterfest quests that have a giver here (9758, 9759, 10034, 10035, 10414 to 10418, 10432,
10447, 10448, 10459, 10460) and the SuperMall's two (9829, 9830). `/c quest add` is a tester command and still
gives any quest. When an event starts or ends, the players in the world see the givers come or go at once.

Shade's Eve's crowd in Thayd (317 people of the captured world: the Hooligans and their victims, the Revelers, the pilgrims, the
angel troupe, the dancers at the effigy) follows the same rule by the event's `crowd` list: creature ids, and the quests whose
holders see them all year.

Starfall, the zPrix and Residence Renovation are switches for their quests only and have no dates. Shade's Eve has dates (below) and
switches its quests, its crowd in Thayd, its skies in Thayd and Illium, the client's decoration of Shindig Hollow ("The city plugs"),
and the decor, FABkits and remodel options sold during it.
None of the four has vendors or stages that come with it, and of units only Shade's Eve has two, the gates of that decoration; what the captured Thayd holds of Shade's Eve besides the givers and
the crowd (Peddler Cal, Effigy Engineer Barney, the effigies, candles and other objects) stands all year.

## The calendar

`BezgelorWorld.LiveEvents.Calendar` reads `apps/bezgelor_data/priv/data/designed_event_calendar.json`, or the file
`LIVE_EVENT_CALENDAR` names (`off` for none). It checks as the server starts and every minute, so an event begins and
ends within a minute of its time, with no restart.

| Field of a rule | Meaning |
|---|---|
| `event` | an id of `designed_live_events.json` |
| `start`, `end` | the first and last day, both counted: `MM-DD` when yearly (the span may cross the new year), else `YYYY-MM-DD` |
| `yearly` | the rule repeats every year |
| `utc_offset_hours` | midnight at this offset bounds the days; 0 when absent |

| Event | Dates | |
|---|---|---|
| Winterfest | 16 December to 1 January, every year, midnight Pacific (UTC-8) | a chosen date: the 2015 retail run |
| Shade's Eve | 19 October to 2 November, every year, midnight Pacific (two rules, UTC-7 and, for the last day, UTC-8) | a chosen date: the 2015 retail run |

An event is on when the calendar or the configuration has it, unless a GM override says otherwise. The client holds no
retail calendar, so every date is chosen.

What an operator needs to know:

* The offset is fixed, not a time zone. Winterfest's -8 is Pacific Standard Time, which holds from November to March,
  so daylight saving cannot move its two edges (08:00 UTC on 16 December and on 2 January). A rule that crosses a
  change of clocks would be an hour out on one side. Shade's Eve crosses it in some years: it opens at 07:00 UTC on 19 October
  and closes at 08:00 UTC on 3 November, which is midnight, or 01:00 in a year whose clocks change after 2 November.
* The rules are read once, when the server starts. A rule that cannot be read is logged and left out; a calendar file
  that cannot be read leaves no rules, and no event comes on by date (it is logged as `calendar ... not read`).
* The clock is the host's UTC clock. A check that fails is logged and the next one runs a minute later.
* When an event closes, everyone inside its world is sent back where they came from, the units go from the cities and
  the way in is refused. The characters that take in a quest stay for the players who have it finished ("After the end").
* `/c holiday <id> on|off|auto` is kept in memory: a restart forgets it, and the calendar decides again. To keep an event
  closed over a restart inside its dates, start the server with `LIVE_EVENT_CALENDAR=off` (and without `LIVE_EVENTS`).
  To keep it open whatever the date, `LIVE_EVENTS=winterfest` (it then also stays open after 1 January until removed).

## After the end

A quest finished while the event was on can be handed in after it, with no time limit. When an event is off, those of its
open-world units whose creature takes in a quest (Creature2 `questIdReceive`) stay at their places, and only a player who
has such a quest finished and not handed in (Achieved) sees them. For everyone else they are not there: the zone does not
send them, and a request that names one (target, talk, shop, use, emote, hand-in) is not answered. A quest still in
progress does not show them; they appear when it is finished, and they leave again with the hand-in. All other units of the
event go.

A character that takes in a quest comes back 30 seconds after it is killed, during the event and after it: four of them
(68648, 68652, 72416, 72518) can be attacked by the other faction.

They stand on the city's floor, at their own places: the decoration goes with the event, and none of them stands on a place
that only a plug makes ("The city plugs").

They give nothing new: a quest of an event that is off is refused (`BezgelorWorld.Quest.LiveEventGivers`), also when the
same character gives another quest than the finished one. When the event returns the same units stand on, seen by all.

The rule is read from the data and holds for every event whose units are in `designed_live_event_spawns.json`: today the
14 quests of Winterfest with a giver here and the SuperMall's two, which Papa Phineas takes in in the cities, outside the
mall (the client's receiver markers are WorldLocation2 49200 in Illium and 49202 in Thayd). Where:
`BezgelorWorld.Zone.LiveEventHooks.hand_in_defs/1` (which units stay) and
`BezgelorWorld.Zone.VisibilityGates.hand_in_hidden/2` (who sees them). The rule is ours: how retail treated a finished
holiday quest after the holiday is not known (docs/design/designed-values.md).

## Winterfest

| | |
|---|---|
| Client rows | LiveEvent 14, PublicEvent 671 (the holiday), World 3094 `Map\ProtostarWinterfest` |
| Skies | Thayd and Illium have their Winterfest sky (Spell4 83708, 83709) while the event is on; the server puts the aura on whoever is in the city (`Zone.LiveEventAuras`; designed-values, "Live event world auras") |
| Cities | Papa Phineas (68648, 68652) and the SuperMall Teleporter (68653, 68654) in Illium's Parade Grounds and Thayd's Shindig Hollow, at WorldLocation2 49200 to 49203 |
| The mall | a private expedition for one to five players, level 10 and up (InstancePortal 181), entered by the teleporter, no group finder queue (`instances/protostar-supermall.json`) |
| Way out | the Mall Exit Portal (68926, InstancePortal 182); `/c leave` works too |
| Standing cast | greeter, Papa Phineas' hologram, shoppers, two gather markers: designed positions |
| The run | public event 679, started by entering the mall: the gather at the greeter, the finished stations in a drawn order (four today), the Main Event; the units of a station that is not finished are not placed |
| Arrival | Phineas Rotostar's welcome (the ProtostarHolidayIntro cinematic, 39.1 s) plays when a player arrives |
| Leaving | the Mall Exit Portal ends the run when the last player is out; the next arrival starts a fresh one |
| The vendor | the Holiday Merchandise Salesbot (72585) beside Papa Phineas in both capitals, selling 69 holiday goods for ColdCash |

Terrain: `tools/terrain/extract_terrain.py` includes the maps of the events' own worlds. A server needs
`ProtostarWinterfest.bzt` and `.bzz` beside its other terrain files. Upper floors of the mall are partly props, which
are not in these files.

ColdCash is CurrencyType 9, a character currency capped at the client's 5,000 (`character_currencies.cold_cash`),
sent with the character's money at login and with each change. `/c currency character add coldcash <amount>` grants
it for testing.

Quests: "To the Lofty Outlet" (9829 Dominion, 9830 Exile; level 10, daily) is given and received by Papa Phineas in
the capital. Its first step is entering the Grand Entrance; the second, "see all there is to see", counts at Papa
Phineas' hologram in the mall (designed). It pays 50 ColdCash.

Daily rotation: the client's periodic sets 71 and 72 rotate the holiday dailies three a day for each faction
(`Quest.HolidayDailies`, the day changes at the daily reset, 10:00 UTC; the draw is a function of the date).

The 12 city dailies (quest category 69) are given, done and handed in in Illium's Parade Grounds and Thayd's
Shindig Hollow and the districts around them, and their givers, receivers and the units their steps use are in
`designed_live_event_spawns.json` under `events.winterfest.spawns` (`BezgelorWorld.LiveEvents`), so they stand only
while the event is on, but for a finished quest's hand-in ("After the end"). A step that counts more than the client's TargetGroup holds is topped up to its count on its
own markers (`tools/designed_spawns/live_event_top_ups.py`; docs/design/designed-values.md, "A live event's
activation step is topped up to its `count`"). Dicey Deliveries is done that way: its two eight-delivery steps have
eight package recipients standing, two on each of their markers. The other dailies' steps are topped up by the same
command once their own work lands: the event's document names the quests it has been topped up for
(`top_up_quests`), which is the command's default. Each pair is Dominion/Exile:

| Quest | | What the player does |
|---|---|---|
| Dicey Deliveries | 9759 / 9758 | Outfits in the Delivery Worker's Uniform, then delivers packages to the package recipients |
| Snowblower Stoppage | 10034 / 10035 | Equips the Snowblower Power Suit and jumpstarts the stalled Snowblowers |
| Plushie Panic | 10414 / 10415 | Catches the Runaway Plushies |
| Consumerism Converts | 10416 / 10417 | Converts the Vigilant Proselytizer / the Concerned Wood Watcher |
| Rising Returns | 10418 / 10432 | Gathers the Failed Deliveries |
| Skinflint Savings | 10447 / 10448 | Performs `/makeitrain` on the Hesitant Customers |

### The vendor

The Holiday Merchandise Salesbot (Creature2 72585) is Winterfest's shop for ColdCash. It stands 3 metres to the side
of Papa Phineas in Illium (world 22) and Thayd (world 51), at the same height (in Illium 0.12 m higher, on the disc of the plaza's plug) and facing the same way, and it is in
`designed_live_event_spawns.json` under `events.winterfest.spawns`, so it comes and goes with the event like the
quest givers and the mall teleporters. The place is designed: no source records where the retail vendor stood.

It sells the 67 holiday goods whose Item2VendorPrice names ColdCash (CurrencyType 9) as their buy currency, at the
client's prices: 1 ColdCash for the Winterfest Cider (85114), 5 to 100 for the rest, in steps of 5, 10, 20, 25, 30,
50, 75 and 100. The stock and the prices are in the vendor's `designed_vendor_stock.json` addition, and the prices
are the client's, so a purchase charges ColdCash through the ordinary vendor path and a character without enough is
refused. Two more Winterfest goods carry no client buy price and are sold at our own prices, ahead of the 67: the
Proto-Present Turret (85109) for 5 ColdCash and the Orbitron (Snow-Sphere) ground mount (85293) for 100 (`prices` in
the same file). The Sky Remodel (85125) is not sold: it is held off sale until using it is shown to change the plot's sky end to end
(its only effect is the achievement 6873 that using it completes, which unlocks sky 205; see the Sky Remodel note in
designed-values). The second Orbitron (92114) is not sold either. The shop has no source for its contents either: what retail put on it is not in any table, so the list is
the priced goods of the holiday and those, 69 goods in all.

The run: entering the mall starts public event 679, whose first step gathers the group at the greeter's
marker (WorldLocation2 49197). Each run draws its stations from the finished ones (`run.finished` in the 679
entry: the Bargain Basement, the Ferris Wheel Heights, the Shop 'Til You Drop and the Doorbuster today), up to
five, and then plays the Main Event in the showroom (a gather and
three stages: the Proto-Turrets, the Hyper-Bots and the Proto-Probe). Each station has the units it counts and
the optional bonus it opens (`public_event_definitions.json`); the instance document
(`instances/protostar-supermall.json`) places the units the run relies on, and the Main Event's stage data
(`designed_live_event_stages.json`) places the turrets again for every run and spawns the bots and the probe as
their stages open. A completed run pays by its medal at its end, on every run, to the members present: 30 ColdCash
for gold, 20 for silver, 10 for bronze, with an OmniBit and a bag. Only members who are in the mall at the end are
paid: whoever left before gets nothing for the run. The medal follows the points of the objectives won,
against thresholds worked out for the run (see designed-values.md). A player who stays in the mall after a
finished run starts the next one by leaving and entering again: only an arrival starts a run. Until then the client's
tracker keeps the finished run's line, and the button on that line shows the medal; no window opens by itself (the
event is a WorldEvent, `PublicEventStats.lua`). The stations' own abilities and scripts beyond
what the events already hold are not built for the stations that are not yet finished.
Once the time of the Bargain Basement, the Doorbuster or the Ferris Wheel Heights' nests is over and the station's
step is still open, the plushies, presents or slanks that are gone come back every 30 s (our choice), so the run can
always be finished.

City flavour: the Protostar Cheer Coordinator (Creature2 67507) stands in both capitals while the event is on,
from the contributor data of PR #408 (Quantica) (`designed_live_event_spawns.json`, `events.winterfest.spawns`,
provenance derived, source unconfirmed). Its two units are the whole of that data our file did not already place:
the contributor's other 41 creature ids are the 12 dailies' givers, receivers and targets, which stand here from
the client's own rows, and they are not copied.

"Commercial Caroling" (10459 Dominion, 10460 Exile; level 15, daily) is given and received by the Protostar Cheer
Coordinator (67507), who stands in both capitals while the event is on (see City flavour above). Its one step sends the player to sing at the Protostar Caroling Microphone (item 85112,
HousingDecorInfo 2464) at six different players' houses; the reading and what is not verified are in
[designed-values](designed-values.md), "Winterfest's Commercial Caroling". It pays 25 ColdCash. While Winterfest is on, every
home has a microphone of the event by its entrance, seen only by a visitor with the step open (designed; `Zone.HousingMicrophone`).

Not built: the stations' own events beyond the run's steps. The city decoration: 30 of the contributor's ids (PR #408, Quantica)
have their captured places in Illium and Thayd while Winterfest is on (`designed_live_event_spawns.json`, reference data; the
places and their areas are in designed-values, "City decoration from PR #408"). Snowblower 70903 has both: the captured
machines hang over the street, and one of ours stands on the ground at each marker until the suit's Jet Boost lifts players.
The machines follow the event and not the decoration, so 22 of the 25, all 15 of Illium among them, hang in a district whose
decoration is not shown.
Effects and emote loops the client draws without a unit are still unknown to us, except where a
unit's own idle emote is in the client rows. The props are in the client: see The city plugs below. Performance: Winterfest
adds 305 units to Illium, 13 of which stand aside while the plug of the arrival plaza is up, and 216 to Thayd; the zone's creature
tick looks only at those that can act. For the 58 units of the crowd the tick was timed on a
machine with four cores, with none, 10 and 30 simulated players in each capital, one run each with the crowd and without it: no
rise that stands out from the scatter between runs. The crowd sends 24 to 26 messages a second to 10 players, 69 to 78 to 30. The other
units' share was not timed.

## The city plugs

The client holds the holiday decoration of the two capitals outside the city's maps. `Map\Eastern51Plugs` (Thayd, world 51) and
`Map\Western22Plugs` (Illium, world 22) are maps of rectangles; each rectangle is a World row of type 4 (a **plug**) and holds one
district's Winterfest or Shade's Eve props and the ground they stand on. The city has a WorldSocket row (a **socket**) of the
same size for each district. Neither city map holds a Winterfest prop itself.

The server shows a district's decoration by sending a plug entity: ServerEntityCreate, entity type 15, with the socket (14 bits), the
plug's World (15 bits) and flags (6 bits). It is the message that puts a housing plug on a plot. ServerEntityDestroy takes it away
again and the client restores the city.

| Flag | What the client takes from the plug |
|---|---|
| 1 | the height of the ground, by the plug's own weights at its edges |
| 2 | the ground's textures |
| 8 | the zone bounds |
| 16 | the props; it also hides the props of the city that are marked for it (about one in seven inside the sockets) |

No reader of 4 and 32 was found. 63 is what a housing plug is sent with; 62 leaves the ground as it is.

Four districts are decorated for Winterfest (a fifth, for Shade's Eve, is below):

| Socket | Flags | Why |
|---|---|---|
| 1968 (Thayd) | 62 | on the city's ground one prop hangs in sight, a nutcracker, by 0.4 m |
| 2293 (Illium, the arrival plaza) | 63 | on the city's ground 51 props would hang in sight, up to 19 m; on the plug's one does, by 1.1 m |
| 2296 (Illium) | 63 | on the city's ground 41 would, up to 5.6 m; on the plug's none that should stand does |
| 2298 (Illium) | 63 | on the city's ground 7 would, up to 4.5 m; on the plug's none that should stand does |

Some props hang in the client's own map, with 62 as with 63: in 2296 a ring of string lights, a wreath 12.6 m over the plaza and a
snowblower, in 2298 a harvester with presents over a wall pillar, which a film of retail shows at that place.

At the edges of a raised district the plug's ground meets the city's to the centimetre. Inside, it lies up to 18.7 m over it. **The
server keeps the city's heights.** Players and mounts are placed by their own client, so they walk on the raised ground; what the
server moves or reckons by itself does not know it:

- A combat pet walks straight to its owner's side when it is more than 5 m away, height counted, and comes to the owner's height. Nearer than that it stays where it is, so after a small drop it hangs in the air until the owner walks on.
- A chase goes in straight legs to the height the target reports.
- A sight line is checked against the city's ground: a hill of the plug hides nobody.
- A unit that walks keeps the city's height. None does so where it shows: no walking path in the three districts crosses raised ground, and no unit there strolls while it rests.

| | |
|---|---|
| The rows | `designed_live_event_plugs.json`: event, world, socket, plug, flags, the socket's rectangle, provenance and basis. A row that misses a value is refused and logged; there is no default |
| Who switches them | the live event and nothing else (`LiveEvents.active?/1`). `/c holiday winterfest off` takes them away at once, with no restart |
| Who gets them | a player in the open world, at its map entry (login, teleport), before the client says it has loaded; one inside when the event goes on; one who comes within 1,536 m, once a second. Never a player of another world or of an instance |
| Sent as the player leaves | a plug's create that waits in the connection while a teleport is handled is dropped (`BezgelorProtocol.Connection`): it is the left map's, and the map entry brings the new one's |
| How long | until the event ends or the player leaves the world: a player who walks off and back does not load them again |
| Code | `BezgelorWorld.LiveEvents.Plugs` (rows, packets, map entry), `BezgelorWorld.Zone.LiveEventPlugs` (who has which), `BezgelorWorld.LiveEvents.SafeSpots` |

Three things belong to a plug's row and hold only while the plug is there:

- **`units`**: units of the event's own rows that the plug's props get in the way of, each named by creature and place, with the
  place it has instead (`to`) or `gone` (`Plugs.place/2`). The rows of `designed_live_event_spawns.json` stay as they are, so a plug's
  row taken out of the list leaves every unit where it was. The plug of Papa Phineas's plaza in Illium (2293) takes the place of the
  twelve trial decorations round him.
- **`world_units`**: units of the world itself, which stand there all year, each named by creature and place (after the moves of
  `designed_spawn_moves.json`), with the place it has on the plug's ground (`to`) and, where it turns, its `rotation` (`Plugs.stand/2`).
  The zone puts the same unit up again there, with its id, as the event begins, and at its own place as it ends
  (`BezgelorWorld.Zone.LiveEventHooks`). The plug is sent before the units on it.
- **Safe spots** (`designed_live_event_safe_spots.json`, by socket): the places of the plain city where somebody can stand
  and that the plug fills, snow beds above all, covers with its ground or walls in, each with the nearest free place (within 60 m, else
  the capital's arrival point). Who logs in on one, or arrives there from elsewhere, comes in at the free place;
  who stands on one when the event begins is moved there by a full world change (ServerChangeWorld), as at a login, whose map entry brings the plugs
  (`BezgelorWorld.LiveEvents.SafeSpots`). A place that is not listed moves nobody. A GM's teleport goes where it says. A
  wrong entry is left out and logged, a line for each; the rest of the list holds. Somebody dead or on a
  taxi cannot be moved: a dead player is once it lives again there. The in-place move of a teleport within a world is not used: right
  after a wake it crashed the client (`BezgelorWorld.Zone.DeathHooks`), and this move can follow a wake or a loading screen.

**When a plug goes**, its ground and its props go from under whoever stands on them, and a client can leave its player hanging in the
air there (seen on the snow of 2293 on a test server, 2026-12-22; not looked at on a prop, and taken to be the same). So the server takes everybody who is on such a place to the city's
floor by the same full world change. `designed_live_event_after_spots.json` lists the places, by socket and in cells of 0.5 m, each with
the nearest place on the city's floor: half of them lead 2.9 m to the side or less, a fifth 1.4 m or less, nine in ten 7.8 m or less, the farthest 28 m.

- **Listed** is where a player can stand with the decoration, on foot or by a jump, and the plain city has no floor within 0.3 m of that height: the plug's
  ground, its props with flags 62 as with 63, and those over the edge of a rectangle. So are the few places inside a prop of the city that the plug hides:
  58 m2 of rubble in 1968 and 43 m2 in 2293, under 2 m2 in 2296 and none in 2298. That a player can jump up 2 m is an assumption; a prop that takes a higher jump is not
  listed, and `/c stuck` is the way off it.
- **The list alone decides**, as the plug goes and later. In the plain city there is hardly anywhere to stand on a listed place, so it may count all year: 5 m2 of the
  346,400 m2 of the main walk are listed, at edges. From most of them the way is short; the edge near (-3547, -860, -1086) in 2293 leads 28 m across and 21 m down. Who is on no
  listed place is not touched, on a stair, a roof or a paved floor of the city as little as on its ground: no move, no lost cast, mount or buff.
- **Coming in later** (a login, a teleport, the way back from an instance) onto a listed place whose plug is not there leads to the same spot
  (`SafeSpots.arrival/1`). Only the place and what is up now decide; nothing is remembered, so a restart in between changes nothing. A GM's teleport goes where it says.
- **Left out** is 3 % (520 of 18,360 m2) of the decoration's walkable floor that has none of the city under it: places that share a cell with a floor of the city at their own height, all
  within a metre of it. Straight down from half of them the next surface is less than 0.4 m away; it is more than 3 m away under 8 m2 (the farthest 26 m, in
  2293), and under 20 m2, in 2293 and 2296, there is none. Who is there is one step from the city's floor, and `/c stuck` is the way out.
- **It belongs to exact rows.** Each socket names the plug and the flags it was made for. A socket whose row in `designed_live_event_plugs.json` has another
  plug or other flags, a row without its places and places without a row move nobody, and the log says so once, a line for each; a test fails on such a file. So a row that is
  taken out after its event takes its places with it, and who logged out on them then comes in up there again. The rows and this list therefore stay in later releases
  too: somebody may log in again weeks after the event.
- **A gap is left** when the event ends while somebody is coming in, after `SafeSpots.arrival/1` has looked at the place and before the map entry has sent the plugs: that
  player is not moved, and may hang in the air until the next login.

The dead are moved once they live again there; somebody who is elsewhere by then,
and somebody whose ground is back because the event began again, are not. A taxi's rider over the district is not moved, in flight or
after its landing: it is set down on a floor of the city. A fall meanwhile costs no health: for five seconds none counts
for whoever was on a listed place or in the rectangle of a plug with its own ground (`BezgelorWorld.Zone.FallDamage.exempt/3`).

**How the list was measured.** No script in this repository makes it; these are the steps, for whoever changes a row.

1. Read the collision shapes of the whole capital from the client archive as `tools/placement_check/geometry.py` does (terrain, props, building layouts),
   once plain and once with the plugs as the rows have them: with flag 16 the plug's props are added, moved by the socket's place and average height (WorldSocket) less the plug's (World), and
   the city's own props that are marked to give way there are left out; with flag 1 the plug's ground takes the place of the city's by the plug's blend mask.
2. In both, put a grid of 0.5 m over the floor: a node is a surface of at most 50 degrees with 1.8 m of room over it. Nodes side by side are joined when they differ by at
   most 1 m in height and nothing solid is between them 0.95 m up. The main walk is what is joined to the capital's arrival point.
3. Take the decorated nodes of the main walk, and those reached from it by jumps of up to 2 m and drops of up to 4 m, within 16 m of the row's rectangle. List those
   without a plain node within 0.3 m of their height in the same column, and those inside a prop of the plain city.
4. Join them to cells of 0.5 m, from 0.4 m under the lowest node of a cell to 0.8 m over the highest, never nearer than 0.3 m to a plain floor at any of the
   cell's corners. A cell with a plain floor at a corner at that height stays out, but for the 406 from whose edge it is more than 3 m down, where none of 64 points has a plain floor and no spot of step 5 is within 0.8 m.
5. Give each cell the nearest spot of the plain main walk (the difference in height counts three tenths): flat within 0.35 m to 1 m on every side, nothing solid within 0.45 m, itself not listed.
6. Check: no spot and no unit of the plain city is on a listed place. Of 346,400 m2 of the plain cities' main walk, sampled beside each node, 5 m2 are; they are edges.

Fourteen districts wait for one of two things. A prop of the plug hangs in sight over the city's ground (its own ground buries units
there, or has not been worked through); or the city's rubble, which the plug hides, comes back when the event ends and shuts players
in, who need a list of places after the plug then, as the four have:

| Socket | Props in sight that would hang at 62 | Shut in after the event, of the walkable floor |
|---|---|---|
| 1967 (Thayd) | 13, up to 4.5 m | under 1 % |
| 1969 (Thayd) | 9, up to 3.7 m | 4.4 % |
| 1970 (Thayd) | 1, 0.6 m | 6.8 % |
| 1971 (Thayd) | 2, up to 2.2 m | under 1 % |
| 1978 (Thayd) | none | 2.8 % |
| 2286 (Illium) | 22, up to 5.3 m | under 1 % |
| 2287 (Illium) | 53, up to 6.7 m | under 1 % |
| 2288 (Illium) | 41, up to 3.9 m | under 1 % |
| 2289 (Illium) | 75, up to 2.0 m | under 1 % |
| 2290 (Illium) | 35, up to 6.6 m | under 1 % |
| 2292 (Illium) | 11, up to 2.0 m | under 1 % |
| 2295 (Illium) | 26, up to 20.4 m | under 1 % |
| 2300 (Illium) | 18, up to 5.2 m | under 1 % |
| 2301 (Illium) | 5, up to 1.6 m | 2.3 % |

Nine more have none yet because it would bury people who give a service or a quest, and they must stand elsewhere first:

| Socket | In the way |
|---|---|
| 1972 (Thayd) | quest units 19197, 19199, 19201, 52611 |
| 1973 (Thayd) | quest giver 44963 |
| 1975 (Thayd) | quest and mission units, inside snow rocks |
| 1977 (Thayd) | realm bank 75889, event units 67660 and 72257, Snowtron's snowmen |
| 2294 (Illium) | pet vendor 71166 and its pet 71167 |
| 2297 (Illium) | personal bank 59243, guild bank 59250 |
| 2299 (Illium) | guild bank 59250, realm bank 75889, event units 72379 and 72389 |
| 2302 (Illium) | 71196, event unit 72231 (twice) |
| 2303 (Illium) | quest and mission units, inside snow rocks |

Thayd's 1976 (Shindig Hollow) has no Winterfest plug yet either: it fits only with its own ground (63), which raises the floor under
players and units.

**Shade's Eve** has the client's plug 3114 on that socket, Shindig Hollow, with flags 63: the boardwalk, the stalls, the plaza
round the effigy and the wall with its two gates.

- **The units.** The plaza's people were captured on that boardwalk. Outside the festival it is not there, so they stand on the city's floor
  then, 0.7 to 8.1 m lower (`designed_spawn_moves.json`), and `world_units` has 18 units at their places on it during it. The
  three who were turned round for the plain plaza face the stalls again. Those inside the hill of the plain city (the effigies and the
  dancers' ring, the Maskmaker) stay where the capture has them.
- **The gates.** The wall has two, and the client keeps the prop of a door shut until a unit bound to it says that it is open. Shut,
  they cut the plaza off: 11,779 m2 of walkable floor with no way in on foot. The captures hold no such unit, so two doors of our own stand open
  there (`events.shades_eve.spawns`). Open, all of it hangs together: 44,268 m2, against 42,664 m2 in the plain city.
- **The two lists** were made by the steps below. Of 14,693 m2 of the plain main walk there, 3,513 are filled, covered or walled in; 180
  of these are not listed, 20 of them more than 1.5 m from a free place. No festival floor is in a listed band. After the event the
  places of the hollow's upper edge lead to the hill over it where the main walk is more than 30 m off; from there the way down is by steps and
  drops of up to 6 m. Left out for want of a spot within 31.5 m are 17 m2 behind the hollow, near (3637, -831, -1685): `/c stuck`.
- **Not done yet.** The other districts: the client has a Shade's Eve plug for each (3115 to 3124 for Thayd, 3136 to 3153 for Illium). Five
  Winterfest units that stay after their event for a player with a finished quest (72264, 72335, 72417, 72518, 67507) are under the boardwalk
  during Shade's Eve. Nobody has looked at the gates in a client yet.

A plug lies on its socket by the two rows: city x = plug x + (socket `bounds0` - plug `chunkBounds00`) * 32, z alike with `bounds1`,
and y = plug y + (socket `averageHeight` - plug `plugAverageHeight`) / 8. The capture of the Shade's Eve Effigy in Thayd (creature
65980, socket 1976, prop 6165219) stands where this rule puts that prop of plug 3114, to the centimetre, so retail used the
plugs. Of the captured units of that socket, 16 stand in the air of the plain city and on a prop of plug 3114, and six more only
when the plug's ground is taken as well: without it the hill covers them. So the Shade's Eve plug came with flags 1 and
16 at least. No capture says which flags the Winterfest plugs came with.

The client looks both rows up. A socket or plug it does not know is logged and the entity is not made; a second plug for a
socket that has one is ignored. ServerChangeWorld drops every unit, and so every plug.

## Virtual item objectives (types 22, 28 and 2)

A public event objective can count items that are not in a player's bags. The client table names
three such types and, until now, nothing on the server counted any of them:

| Type | Engine name | `objectId` is | What counts |
|---|---|---|---|
| 22 | `:virtual_collect` | a VirtualItem id (`virtual_items.json`; the objective texts print it as `$(vitem=N)`) | a pickup of that item |
| 28 | `:virtual_item_deposit` | a PublicEventVirtualItemDepot id (`public_event_virtual_item_depots.json`) | a deposit at that depot, of the depot's items the player held |
| 2 | `:collect_item` | a TargetGroup id (all three non-zero rows of the client table; none is an Item2 id) | an item looted off a creature of that group |

**Where an item comes from.** No client table links a creature to a VirtualItem: the objective's
`targetGroupIdRewardPane` (expanded to the creatures of the group) is the only place the designers
recorded it, and where the group names none the creatures the objective's text names
(`$m(creature=N)`, `$(creature=N)`) are taken. A deposit's depot creature does not yield its own
items; it takes them. `BezgelorData.PublicEvents.virtual_source_units/1` and
`BezgelorWorld.PublicEvent.relied_units/1` are that reading, and a test holds every unit they rely
on to the spawn and instance data (a unit the world places nowhere makes the objective
unfinishable; the ones no document here places are listed in the test with the document that will).

**How the pickup reaches the client.** There is no packet of its own: the client's message table has
no virtual item message beside the loot ones, and the item arrives as a loot pinata
(LootItemType VirtualItem, the default pinata creature) which the corpse "explodes"; looting it
(`ClientLootItem`/`ClientLootVacuum`) is the progress and the only message that carries the item's
id. The pinata's flight and burst are the client's own loot animation; the tables give the virtual
item a name, an icon and a quality, and no sound, animation or effect of its own was found for
either a pickup or a deposit — nothing to send beyond the loot grant that is already sent.

**The flow.** `Zone.Loot.killed/4` and `Zone.Instance.virtual_item_drops/3` ask the running events
what a unit yields (`Zone.PublicEvents.virtual_yields/3`), drop it as the player's own pinata, and
`Zone.Loot`'s `deliver/4` on the pickup credits `{:virtual_item, item, count}` for every running
event (`Zone.PublicEvents.virtual_picked_up/5`). A depot creature, used either way —
`ClientActivateUnit` or `ClientEntityInteraction` — credits `{:virtual_deposit, depot}`
(`Zone.PublicEvents.virtual_deposited/4`). `PublicEvent.credit/6` holds the pickup in the event's
`virtual_items` (per player, per item) and takes a deposit out of it; the objective's status carries
the depot's items and what the event has been given (client data type 3, VirtualItemDepot). The hold
belongs to the event: it is cleared when the event finishes or resets.

**What is chosen, not derived.** Which unit yields a deposit's items, that a deposit takes the whole
held amount (a surplus past the objective's count is lost), that the hold is not kept across a
logout, and that a pickup sends the members nothing (it moves no count) are our readings; they,
with their bases, are in `docs/design/designed-values.md` under Public events. The
registry's rows are `public_event_objectives.json` `values[2]`, `values[22]` and `values[28]`.

## Not Winterfest

The Galactic Shoppers and Galactic Browsers of Thayd (Creature2 47757 to 47770 and 47784 to 47787) are the targets of
the Thayd challenge "Fortune's Advertising" (ClientChallenge 1003, TargetGroup 7992), not holiday units. They stay
in the world all year.
