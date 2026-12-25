# The Biome plugs' portals, and three plugs with a room under the plot

Two gaps of the housing plugs. Every Biome plug on sale is made after a place, and its description or the
portal's own text promises a portal there; no portal stood on any of them. Three other plugs draw a door, a hatch
or a teleporter, and the room behind it could not be entered. This note says what each held in the original game,
where that comes from and what the server does now. The values chosen are also in
`docs/design/designed-values.md` (Housing plugs, and Transport ships).

## The portals

There are 17 Biome plugs on sale (the eighteenth, Murkmire 355, is internal). The client has a Creature2 "... Portal"
for each, one for each faction where both go to the place, and one for both at Malgrave, Everstar Grove, Star-Comm
Basin and Halon Ring. The client's plug pictures show no portal.

That they led to the place itself comes from three sources that agree:

* the portals' InstancePortal rows, whose text is "Portal to" the place, and the level each asks for;
* the Halon Ring plug's description, which tells the buyer to take a portal directly to Halon Ring;
* a player's column of the time, which describes the biome plugs as shortcuts to their zones
  ([Massively Overpowered, 2015-10-28](https://massivelyop.com/2015/10/28/choose-my-adventure-settling-the-homestead-in-wildstar/)).

### Where they land

No table names a destination: the rows give no map and the units' activate spells have an Activate effect only, as
the capitals' ships. One rule covers all of them. **A portal lands where the game already sends a player of that
faction on the trip to that place:**

1. the arrival of the capital's ship there;
2. where no ship goes, the arrival of the client's own travel spell to the zone;
3. where there is neither, the place the zone's job posting or travel quest sends the player to.

| Plug | Portal (Creature2) | Level | Lands | From |
|---|---|---|---|---|
| Algoroc (380) | 56525 Exile | 14 | Tremor Ridge, WorldLocation2 4497 | 2: Spell4 39097; quest 9452 names it too |
| Celestion (361) | 56526 Exile | 14 | Woodhaven, 24961 | 2: Spell4 39103 |
| Deradune (359) | 56527 Dominion | 14 | Bloodfire Village, 20092 | 2: Spell4 39106; quest 9453 names it too |
| Ellevar (354) | 56528 Dominion | 14 | Eastern Highlands, 24957 | 2: Spell4 39105 |
| Auroria (363) | 56531 Dominion | 14 | Hycrest, 24603 | 2: Spell4 35615; quest 9455 names it too |
| Galeras (360) | 56530 Exile | 14 | Tempest Refuge, 15422 | 3: quest 4767 (guess) |
| Whitevale (362) | 56534 Exile, 56624 Dominion | 22 | as ships 67490 and 67494 | 1 |
| Farside (507) | 56536 Exile, 56625 Dominion | 29 | as ships 67487 and 67492 | 1 |
| Wilderrun (509) | 56537 Exile, 56626 Dominion | 35 | as ships 47459 and 47505 | 1 |
| Malgrave (382) | 56535 both | 41 | as ship 51207 (Exile) or 51202 (Dominion) | 1 |
| Grimvault (508) | 56539 Exile, 56627 Dominion | 45 | as ships 67488 and 67493 | 1 |
| Northern Wilds (383) | 56516 Exile, 56623 Dominion | 50 | Northern Wastes, as ships 67489 and 67501 | 1 |
| Crimson Isle (364) | 56500 Exile, 56631 Dominion | 50 | Crimson Badlands, as ships 67480 and 67491 | 1 |
| Arcterra (546) | 72070 Exile, 72071 Dominion | 50 | as ships 70782 and 70783 | 1 |
| Halon Ring (358) | 73407 both | 50 | Goldenhand's Claim, Graylight, 37950 | 3: Spell4 45250, quests 9775 and 9776 (guess) |
| Levian Bay (381) | 68017 both | 50 | Star-Comm Basin, the Auxiliary Control Hub | 3: quests 9594 and 9595 (guess) |
| Everstar Grove (506) | 56515 both | 50 | the arrival of a new character there, 37015 | the way the entries for the other starting zones are found |

The three starting-zone plugs Northern Wilds, Crimson Isle and Levian Bay name portals to the level 50 zones made
from those places (their portals' texts say so). The Everstar Grove one names Everstar Grove itself.

The marker of the Star-Comm Basin quests (44371) lies 8 m under the platform of the camp, so the arrival is a place
on the platform above it, beside the camp's vendors.

The ground is there at every arrival. The places the ships go to have a ship home; from the others the player leaves
by recall or taxi.

### Where they stand

Jabbithole's pages for the portals carry the places its users' addon recorded, in whole metres in the world. Every
one shows two places 64 m apart: the two 1x2 plots, whose centres are (1424, 1408) and (1424, 1472). The offsets
from the centre are equal on both, to the metre.

| Portal | Recorded from the plot's centre | Page (archived) |
|---|---|---|
| Algoroc | x 8, z 22 | `20170915141552` `algoroc-portal-60` |
| Auroria | x -4, z 20 | `20150416164108` `auroria-portal-60` |
| Celestion | x 11, z -14 | `20170915140624` `celestion-portal-60` |
| Crimson Badlands (Crimson Isle) | x -1, z -14 | `20170915142908` `crimson-badlands-portal-60` |
| Deradune | x 4, z 6 | `20170915141941` `deradune-portal-60` |
| Ellevar | x -2, z 9 | `20170915141013` `ellevar-portal-60` |
| Farside | x 6, z -7 to -6 | `20170915175757` `farside-portal-60` |
| Galeras | x -3, z 18 | `20150416182828` `galeras-portal-60` |
| Grimvault | x 6 and 8, z 9 | `20170915134817` `grimvault-portal-60` |
| Malgrave | x 9, z 27 | `20170915203847` `malgrave-portal-60` |
| Northern Wastes (Northern Wilds) | x 10, z -16 | `20170915141908` `northern-wastes-portal-60` |
| Star-Comm Basin (Levian Bay) | x 0, z 9 | `20170915135720` `star-comm-basin-portal-60` |
| Whitevale | x 8 to 9, z -18 | `20170915173259` `whitevale-portal-60` |
| Wilderrun | x 10, z -16 | `20150416185137` `wilderrun-portal-60` |

The pages are `web.archive.org/web/<time>/http://www.jabbithole.com/npcs/<page>`. Five of the spots fall on the flat
top of a rock or a ledge of the plug's cell, which the records could not do by chance: Algoroc's is 4.4 m up,
Crimson Isle's 3.3 m, Malgrave's 1.7 m, Deradune's 1.6 m and Farside's 0.8 m.

There is no record for Everstar Grove, Halon Ring and Arcterra. Theirs is open ground of the cell, chosen.

Most Biome plugs draw their place at facing 2 (east) only, the facing a plug is built at. The other three draw a
building site or a sign, and hold no portal.

## The rooms

The cells of the Protostar Mini-House (545), the Underground Casino (561) and the Ominous Cellar (564) draw a full
room about 335 m under the plot, with a floor, walls and furniture. Before this change no unit took a player there:
the three could not be entered. The client's Creature2 table has a pair of units for each, one for each side:

| Plug | World | Outside | In the room |
|---|---|---|---|
| Protostar Mini-House (545), 1x2 | 3240 | 72032 "Door", before the house's door | 72033, before the room's door |
| Ominous Cellar (564), 1x1 | 3512 | 75513 "Cellar Door", at the hatch | 75514 "Back to Surface", at the head of the stairs |
| Underground Casino (561), 1x1 | 3516 | 75294, on the shed's teleporter | 75295, on the casino's teleporter |

All six are used through the plain Activate spell, and nothing in the client's data says where they lead. The places
are those of the props in the cell. A client offers a unit only when the camera sees it, so each unit stands in front
of its door or hatch, or on top of its teleporter, and is drawn as the invisible man.

A player who uses one arrives beside the other, looking away from it. The cellar is the exception: its way out is at
the head of the stairs, and the player who comes in arrives at their foot.

## What is not known

* The portals' landings: the rule is ours. The arrivals it picks are the game's own.
* Whether the portals asked for the level by hiding, by staying dark or by refusing. The server refuses, with the
  message of an instance portal used too early.
* Who may enter a room. Anyone on the plot may.
