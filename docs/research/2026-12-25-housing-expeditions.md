# Housing expeditions, 2026-12-25

Five plugs of a housing plot hold an entrance to a small dungeon for one to five players of whatever level (their tooltip, text 375437).
The plugs drew their caves, gates and ships and led nowhere (GitHub issue 152). This note records what the client, the archived
pages and players' accounts say about each run, what is our choice, and what nobody recorded. The chosen values are also in
`docs/design/designed-values.md` (Housing expeditions).

| Plug | Name | Level to build | Map | Public event | Objectives in the client |
|---|---|---|---|---|---|
| 503 | Creepy Cave | 50 | 1895 | 333 | 7 |
| 309 | Kel Voreth Underforge | 20 | 1892 | 319 | 9 |
| 310 | Abandoned Eldan Test Lab | 30 | 1894 | 330 | 12 |
| 504 | Mayday | 40 | 1901 | 337 | 14 |
| 341 | The Melting Pot | 20 | 1896 | 331 | 31 |

Two more are in the client and are not built here: Greylight Grapplefest (311, map 1898), which "never made it into the game" (a
player, 2016-02-08), and Spider Tomb (342, map 1899).

## Sources

- **The client's tables and texts**: the public events with their objectives and medals, WorldLocation2, the creatures and their
  spells, the communicator lines, story panels, achievements and reward items; the maps, for floors, walls and doors.
- **Datacube** (https://datacube.nexus), which publishes the database of Jabbithole's contributors, with thanks to both: where each
  unit was seen, in whole metres, which spells it was seen to use, and what the reward bags held. It keeps no times, no numbers at
  a time and no movements.
- **Jabbithole's event pages**, archived by the Internet Archive.
- **Players' videos.** Their descriptions, comments and the captions of three narrated runs were read. The pictures were not: no
  statement here comes from a video frame.
  Creepy Cave: https://www.youtube.com/watch?v=13IIwJwVFJE (2014-08-10).
  Test Lab: https://www.youtube.com/watch?v=w_vjEtsagkU (2014-07-24).
  Mayday: https://www.youtube.com/watch?v=fb5R_NkOjFc (2014-08-06).
  Underforge, descriptions and comments only: https://www.youtube.com/watch?v=d9pBpevaa38 (2014-05-04),
  https://www.youtube.com/watch?v=XgtKrADX79E (2014-06-09), https://www.youtube.com/watch?v=_9ci3Z6ajhY (2014-06-30).
  No video of The Melting Pot was found.
- **Players on Reddit**: threads 36qdiq (2015-05-21) and 3ohuvg (2015-10-13) on The Melting Pot, 29fkzt (2014-06-30) on Mayday,
  28pekm (2014-06-21) on the Test Lab.
- **Patch notes**: https://wildstar.fandom.com/wiki/Patch_07/31/2014 and https://wildstar.fandom.com/wiki/Patch_06/23/2015.

The five generators (`tools/research/housing_<name>.py`) write each value with its source and its status into the instance document
(`apps/bezgelor_data/priv/data/instances/housing-<name>.json`).

## What they have in common

- **Who comes in.** The owner, the group and visitors. "It's public, so if you just want to run them, have at it" (a player about
  the expeditions on their plot, 2016-02-07); "you can visit my public housing plot at any time. Bring your friends" (2015-05-21).
  No source names a rule about the visitor's rights on the plot, so there is none here.
- **Any level.** The creatures' rows run from level 14 to 50 (20 to 50 in The Melting Pot), so a run has a level of its own. Which
  player's it takes is not recorded.
- **By the group's size.** "Scale in difficulty depending on how many you take along" (Ten Ton Hammer, 2014-03-06). The numbers were
  not found.
- **No daily or weekly limit.** The Melting Pot "is instantly repeatable" (2015-10-13), "over 30 runs tonight" (2015-05-21). The limit
  was that on new instances: "you can only enter the instance 10 times per hour" (2015-05-21), which the server already had.
- **Renown.** "You will get 500 Renown for every Housing Expedition Run" (2015-10-13). One player had 441 from the Test Lab in 2014;
  the later number is used.
- **The reward bags** are Item2 31477 (Sinister, Creepy Cave), 31444 (Singed, Underforge), 31478 (Mossy, Test Lab) and 31476 (Frayed,
  Mayday). The Melting Pot has none: its silver medal gave a decor and a bag of dye, its gold one the recipe's Happy Skeech Meal too.
- **A finished run.** In the retail game the event could be played again without leaving, by one player going out and in. Here a run
  that has ended is over, and who enters next begins a new one.

## Creepy Cave

The order is that of Researcher Davon's lines (CommunicatorMessages 4748 to 4753, 4804, 4806, 5407 to 5409) and of the narrated run:
the flashlight, five fissures, the Shadow Dweller, his darkness with the walking circle of light and the four Corruption Totems, and
the Shadow Dweller again.

- The flashlight is the client's own (Spell4 50156, with 41029 and 41048): 150 s of light and a button to charge it. The narrator
  says two and a half minutes too.
- The 50 sightings of a Mysterious Fissure are spread over the whole cave, and the totems, nests and traps (Dark Totem, Shadow Peep Nest, Devourer Trap) were seen
  on the same spots. So a fissure becomes one of the three, as the narrator describes them: a cloud whose creatures cannot be killed
  inside it, one that blinds, one with a large creature.
- The 22 sightings of a Corruption Totem lie in four parts of the cave, and the narrator corrects a count of three to four on the
  tracker: one in each part.
- Not known: how many creatures come and how often, how strong the darkness is, the time limits of the medals.

## Kel Voreth Underforge

The order is that of the objectives: four Steelshapers and four hidden Living Fire Essences, Karg the Overseer, three Explosive Barrels in
45 s, and the escape alive in 180 s. All 61 units that stand from the start are at recorded sightings.

- Nobody recorded where an essence lay. They are in corners off the way through the map, one of several in each of four parts.
- "The exit at the end is pretty intense": the casters of fire and the lava geysers were recorded all along the way, and work during the
  escape here.
- The Frost, Flame and Lightning Towers of the client's rows were seen by nobody and are left out.
- Not known: how long an escape took, what the lava did, how many could be left behind.

## Abandoned Eldan Test Lab

"Three rooms, three phases", without a way to fail the first; three powers on the bar, a jumping puzzle of three levels, some packs and a
large boss. The Caretaker's lines (CommunicatorMessages 3851 to 3853, 4697, 4698, 5044, 5336 to 5339, 5350) name each step.

- The three powers are Spell4 45858's: Golden Spear for the large Holoturret, Heavenly Wind for three standard ones, Wave of Light for nine
  micro ones, then fifty of all three in 90 s, before they grow again. The field's places are among 417 sightings.
- Nobody recorded the platforms of the jumping room. The client has the creature of one that disappears, the room is a pit 37 m deep, and the
  terminal's location is in mid-air 25 m up on the far side. The way round the pit is ours, measured against a player's jump.
- The six Augmented Predecessors lie in three clouds of two kinds each, the "few packs" of the narrated run.
- The terminals to be used in an order, of two objectives (1233, 1271), are in no line, sighting or account: an earlier form of the event.
- Not known: how the turrets stood together, the platforms' timing, the time limits of the medals. One gold run took eight minutes.

## Mayday

Vyntus Veros's lines name each step: the console, his tools, the hall, the coolant tank and its filling, six Weapon Parts, the Power Core, the
Power Station, the defence of the South Bay for 120 s and the shot at the Artaxian Terror. Of the 38 units that stand from the start 37 are at
recorded sightings.

- A hydra that dies splits into three; frozen it does not (players, and the client's lines).
- The Artaxian Terror walks "a very large and more complex path", kills in one hit, and cannot be hurt. The circle of 14 m that the client draws
  round him is where he notices a player.
- The five places the last hydras come from are WorldLocation2 39131 to 39135, "Hydra Spawn Point". They came "faster and faster", 20 to 30 of
  them; the numbers in between are ours.
- Not known: the waves, how much Vyntus could take, which door opened when.

## The Melting Pot

The client says most of it: the nine recipes of seven ingredients (the story panels of the cook books), the heat's meter, the hungry Skeech, the
chef's line for each recipe and flavour, and two achievements. Players say the course: seven ingredients in their order for gold, any for silver
"before the heat reaches 70", the boss, the taste test, the loot.

- An ingredient comes out of the pot as a creature of its own race ("the mobs for Veggie Skeech seemed way easier").
- Stirring cools the pot (the patch notes of 2015-06-23 fixed a time in which it did not).
- The event's other objectives (1236 to 1255 and 1267 to 1270) are of an older form with elementals and Secret Spices that nobody recorded.
- The Carrot Sproutling pet dropped here in 2015 and no longer after 2015-09-29; it is left out.
- Not known: how fast the pot heated, what a stir took away, how many creatures came, how the Skeech behaved.

## What was checked, and what was not

- Every place was put on the map's own floor and joined to the way in over floor that can be walked. `tools/placement_check` has no new
  finding; 18 are in its baseline on purpose (vortexes that hang in their openings, the platforms in the air, the pot over the map's own).
- Tests play each run from the plot to the reward with one character, and its ways to fail.
- Not checked in a client: how the runs look, whether each window and circle appears, and how hard they are with real classes.
