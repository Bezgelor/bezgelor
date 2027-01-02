# Where the quest vehicles go (bez-2m8)

Every vehicle a 1-15 quest asks the player to ride is an EntityType 9 Taxi, whose client never
gets out by itself (docs/design/designed-values.md, "Boarding a world vehicle uses it"). Until
now the server seated the rider for 5 s and set them down where they got in. Retail flew them:
"Jump into the Stinger at Kriton's Command Post and travel to Tempest Refuge" (4767), "Ride the
Hoverbike to your destination" (6997, 7055), "Travel with the Greenbough Guardian to Woodhaven"
(6805), the tours of Thayd and Illium. This note is the search for their routes. The result is
`apps/bezgelor_data/priv/data/vehicle_routes.json`, written by `tools/vehicle_routes/generate.py`
(the rules are in its docstring; `--report` prints every candidate).

## What names a route: nothing

No client table links a vehicle or its quest to a path:

* **Creature2** has no spline or path field for these creatures (20169 "Q4767 Revenge From Above -
  cinematic vehicle - Bombing Vehicle", 30875, 31734, 34026, 34027, 69653-69655, 69795, 69796):
  `unitVehicleId`, an activate range, a `questAnimStateId`, no route.
* **Spline2** has three columns (ID, worldId, splineType); **Spline2Node** has positions, a
  facing, `eventId`, `frameTime` (cumulative distance, as on the taxi splines), `delay` and
  `fovy`. Nothing in either names a creature or a quest.
* **Spell4Effects**: the candidate spline ids below appear only as unrelated values (a spell id
  or a prerequisite id that happens to be equal), not as an effect's spline.
* **QuestDirection** entries are WorldLocation2 markers by zone, not paths.

The NexusForever captures (`entity_splines.json`) hold the splines creatures were seen on; none
of these vehicles is among them (they were spawned on demand in retail and never captured).

## What the geometry says: a spline that starts at the vehicle and ends where the quest goes

Of the 13,304 Spline2 rows, 224 are taxi routes' and 3,303 captured creatures'. Among the rest,
for each vehicle (its designed spawn, which stands on its objective's marker): a spline of the
same world whose first travelled node (ordinal 1) is within **30 m** of the vehicle, sideways,
and whose last travelled node is within **30 m** of a place the quest goes (its receiver
location, an objective's marker, or the receiver or an objective marker of the quest that
follows), at least 50 m long and without a camera field of view (`fovy`).

| Vehicle | Quest | Spline2 | From the vehicle | Its end | Length | Ride at 30 u/s |
|---|---|---|---|---|---|---|
| The Stinger 20169 | 4767 Pack Your Bags | 5470 | 5.0 m | 22.9 m from 4767's receiver (WL2 12912, Tempest Refuge) | 2,080 m, up to 73 m high | 69 s |
| Fire Suppressor 30875 | 6673 Firefighting | 9066 | 1.0 m | 4.8 m from 6805's first marker (WL2 24672, the Shrine of the Guardian) | 1,790 m, up to 170 m high, over Emberwood | 60 s (94 s in recordings: below) |
| Greenbough Guardian 31734, called to objective 11578's marker | 6805 Journey to Woodhaven | 9447 | 3.7 m | 0.1 m from objective 11579's marker (WL2 24596, Woodhaven) | 676 m | 23 s |
| Hoverbike 34026 | 6997 Wayfarer's Passage | 10208 | 13.7 m | 0.9 m from objective 12984's marker (WL2 26433, "your destination") | 1,235 m | 41 s |
| Hoverbike 34027 | 7055 Wayfarer's Passage | 10209 | 4.8 m | 0.6 m from objective 12986's marker (WL2 26432) | 448 m | 15 s |
| Jakke's Tour Grinder 69653 | 9898 Thayd Tour 1 | 22053 | 3.1 m | 6.1 m from 9898's receiver (WL2 49454, the second tour's Grinder) | 2,577 m, 63 s of stops at 7 nodes | 149 s |
| Beraxa's Tour Grinder 69654 | 9899 Thayd Tour 2 | 22091 | 0.9 m | 4.4 m from 9899's receiver (WL2 49462, the third tour's Grinder) | 1,979 m, 62 s at 8 stops | 128 s |
| Darak's Tour Grinder 69655 | 9900 Thayd Tour 3 | 22092 | 1.4 m | 8.5 m from 4964's receiver (WL2 14282, Sergeant Renzig at the Galeras landing zone) | 1,784 m, 63 s at 6 stops | 122 s |
| Vector's Tour Hot Rod 69795 | 9903 Illium Tour 2 | 22114 | 1.7 m | 5.6 m from 9903's receiver (WL2 49501, the third tour's Hot Rod) | 1,918 m, 43 s at 5 stops | 107 s |
| Crydax's Tour Hot Rod 69796 | 9904 Illium Tour 3 | 22115 | 1.0 m | 10.5 m from 9905's marker (WL2 49602, "Take the Hot Rod to Hycrest", the Illium gate) | 2,034 m, 60 s at 6 stops | 128 s |

The end range is **40 m** since 2026-12-15: three vehicles of later quests have an unused spline from their own
spot that ends by the receiver's camp and not on the receiver: 29977 (6562, 9513, 39.0 m), 25119 (5529, 10591, 38.1 m)
and 25120 (5716, 10590, 31.7 m). No other vehicle's route changes.

An end in the receiver's own WorldZone counts since 2026-12-28, where none ends within the range: the Stinger 18515 (4930,
"Getting Out Alive") has 4758, 1.4 m from it, 766 m, ending in Skywatch 104 m from the receiver. Two recordings show the ride
(docs/design/designed-values.md, "Getting Out Alive"). Two more unused splines start 15 and 16 m from
it and end 28 and 44 m from its end, 10717 and 10715, with times of their own (53.9 and 52.9 s): they fit the two Stingers
that fly along on the recordings.

Every one is found; none needs the designed fallback. What makes these readings strong:

* **One spline each, from the vehicle's own spot.** Only the Stinger has rivals: 4923 (starts
  24.6 m away, 4,007 m, looping back on itself) and 5462 (29.5 m away, 1,310 m, lower). 5470
  starts 5 m from the Stinger, carries the most node events (1, 5, 6, 7, 8: a bombing run's
  drops, "Revenge From Above"?) and stays nearest the cinematic camera spline beside it (6560,
  `fovy` 0.8727 = 50 degrees on all 277 nodes, a 46 s shot from the Stinger to the refuge): a
  mean of 46 m from the camera against 59 m (4923) and 104 m (5462).
* **Chains.** 9066 (the Fire Suppressor) ends 12 m from where 9447 (the Greenbough Guardian)
  starts: 6673 hands over to 6805 at the Shrine of the Guardian, and 9447 ends on the marker
  of 6805's last step at Woodhaven. The Thayd tours 22053 -> 22091 -> 22092
  and the Illium tours 22113 -> 22114 -> 22115 are consecutive rows, each starting within 10 m
  of the previous one's end. 22113 (Illium Tour 1, 9902, Aexa's Hot Rod 69791) starts at 9904's
  receiver; that vehicle had no spawn (18912's TargetGroup 12582 holds the tour's sights, not the
  Hot Rod its text names). Since bez-yvb the designed spawns place it at 18912's marker, and 22113
  starts 3.4 m from it and ends 7.8 m from 9902's receiver: 2,191 m (derived).
* **The third tours leave town.** 22092 ends at the Galeras landing zone beside Sergeant Renzig,
  who receives the next quest (4964 "Galeras Deployment"); 22115 ends at the Illium gate, the
  marker of 9905 "Auroria Deployment"'s "Take the Hot Rod to Hycrest".
* **The Fire Suppressor's spline is the firefight.** 9066 climbs to 170 m over Emberwood and
  passes within 17 m of objective 10462's marker 23819 and 47 m of 23818, with node event 3 at
  16 of its 40 nodes, before it comes back to the shrine. Two recordings of the ride (2026-12-29,
  docs/design/designed-values.md, "Firefighting") say what the events are: at the four nodes with event 1 the
  vehicle overheats, and at ten of those with event 3 a group of the quest's fires, which it passes, goes out.
* **The tours stop.** Their nodes carry delays (5 to 8 stops, 43-63 s in all) and node events
  1 to 9: the guide's lines at each sight ("What the tours say", below).

The hoverbike 34026 has a second spline from its spot, 20065 (8 m away), which ends at the
other hoverbike (34027) instead of the destination; the end rule leaves it out.

## What the tours say (2026-12-15)

The client does not play the node events: a player on the first tour of Illium saw no text (issue
1144). LocalizedText holds the guides' lines (650145 to 657167), and nothing refers to them: no
CommunicatorMessages row, spell or gossip entry, so the server's script sent them. Each line was
matched to a numbered node by what it describes (`LINES` in `tools/vehicle_routes/generate.py`, the
route's `lines`):

* **What stands there.** Examples from 22113: event 1 ("the taxi here in Spaceport Alpha") is 9 m
  from the Illium Taxi Kiosk, 3 (bank, auctioneer, commodities broker) 11 m from all of them, 7 (the
  mount vendor) among the three importers, 9 (the transmat terminal) 19 m from it. "On your left is a
  mailbox" (22053, event 2) has the mailbox 26 m ahead and 28 m to the left.
* **The zone.** The WorldZone at the node is the one the line names (the Court of Judgment, Shindig
  Hollow, the Lair of the Black Hoods, Conqueror's Square, Fate's Landing), and "We are passing
  through the Parade Grounds" is 5 m from their edge.
* **The wait.** The 13 nodes that wait 12 to 20 s are the ones with two lines; the 21 that wait 5 to
  8 s have one.

Two nodes have no line that fits: 22114's event 6 and 22115's event 7, where the vehicle does not
stop. 650725 ("Only the most important Exile heroes are invited in there") has no node of its own and
is not used.

The sights of TargetGroups 12558 and 12582 (the holograms, icons and spotlights of each stop) are not
shown: no table places them.

## Two rides of no quest (2026-12-30)

The Thermock Hoverbike Taxi (54751) is named by no quest. Its twin, the three Thermock Hoverbikes 20136, asks a yes/no
question (Spell4 61176, ClientSideInteraction 1019, text 524555) that names the Gas 'n' Guzzle, WorldZone 1092. So the
question gives the goal that a quest's receiver gives elsewhere: Spline2 5457 starts 6 to 7 m from the bikes and ends
8.6 m from a unit standing in that zone, 1271 m of travel. Players' sightings of the ridden vehicle (Datacube creature
1124) lie on it: eight on the road, 0.1 to 0.6 m from the curve. Spline2 6019 leads the other way, and no unit was found
that uses it.

The Exile Hoverbike 60248 is the only other one: its description names quest 6659, which has no objectives. Its twin 60247 outside Woodhaven asks Spell4 70672 (text 573453), which names Grimveil Enclave,
WorldZone 1577. Spline2 20065 starts 5.2 m from it and ends 5.3 m from a unit standing there, 806 m of travel.

## Where the rider gets off

At the spline's last travelled node, which for most is on the ground (within 3 m of the units
standing beside it: the terrain heights agree within 1.5 m). Two exceptions:

* the Stinger's end (-882.3) is 7 m above the terrain (-889.3) but level with Flight Master
  Jacob (-883.1) on Tempest Refuge's platform: it stays;
* the Fire Suppressor's end hovers 8.6 m above the units standing at the Shrine of the Guardian and 8.3 m
  above the terrain there: the rider is set down on the terrain (-878.8). At the units' height (-879.1)
  they stood in the ground.

## The speed, and the ground (2026-10-22)

Spline2 has no speed, nor does UnitVehicle (seats, postures, sounds, water effects) or Creature2.
The vehicles' models do: Creature2ModelInfo has a walk and a run speed per medium (`walkLand`,
`runLand`, `runAir`, `runHover`, `runWater`), the speeds the creature chase already uses
(`runLand`). Creature2OverrideProperties gives the tour vehicles no MoveSpeedMultiplier (100), only
JumpHeight 3.4 (129) and GravityMultiplier 0.85 (130): units that drive on the ground and fall.

| Model | Vehicles | runLand | runAir | Route above the terrain (median) |
|---|---|---|---|---|
| 3502 PRP_attackship_defiance | the Stinger | 10 | 30 | 69.6 m (5470) |
| 4518 PRP_Elevator_FloatingPlatform | the Fire Suppressor | 10 | 30 | 61.5 m (9066) |
| 831 WitchGiant | the Greenbough Guardian | 10 | 30 | 0.3 m (9447) |
| 1913 Mount_DefianceSpeeder | the hoverbikes, the tour Grinders and Hot Rods | 16 | 12 | 0.0 m (10208, 10209, 22053, 22091, 22092, 22113-22115) |

So a route flies at its model's `runAir` when it is in the air and drives at its `runLand` on the
ground (`tools/vehicle_routes/generate.py`, `speed`, `ground`): the Stinger and the Fire Suppressor
stay at 30 u/s (the Stinger's camera shot, 1,521 m in 46 s, is 33 u/s; recordings have the Fire Suppressor at
19.7 u/s since 2026-12-29, 94 s for the ride), the Greenbough Guardian
walks at 10, and the hoverbikes and tours drive at 16 (a 2,577 m tour of Thayd in 161 s plus its
63 s of stops, where 30 u/s took 86 s).

The ground routes need no terrain following: their nodes were laid on the ground. Where the terrain
file knows the ground the nodes are within 0.1 m of it; elsewhere they run through what the height map
does not have (Thayd's 22053 dives through a tunnel up to 476 m under the height map, 22091 crosses
bridges 31 to 55 m above it). Snapping them to the terrain would put the tour on the mountain above its
tunnel, so the vehicle keeps the spline's heights.

## Not settled

* **The speed** is the model's run speed: retail may have driven a tour slower (its walk speed is 3)
  or at a speed of its own script. The one ride in the air that is measured, the Stinger's to Skywatch (18515, model
  3502), took 51.5 s: 15 u/s, half the model's runAir. Rides on the ground are measured as well: the Caravan Kurg (34531) went
  at 15 u/s, where its model's runLand is 10, and Krag's Hoverbike (25119, model 1913) and Kezzia's Mount (25120, model
  902) both went at 30 u/s, where theirs are 16 and 12.
* **The node events** (`eventId`) of the other vehicles' splines (the Stinger's 5470, the Fire
  Suppressor's 9066) are not read; nothing here sends them.
* **Who sees it.** The server flies a copy of the vehicle that everyone sees, and the parked
  vehicle stays for the others; retail may have phased it.

A recording of any of these rides would settle all three.
