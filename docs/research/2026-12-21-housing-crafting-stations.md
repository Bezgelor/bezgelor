# Housing plugs that are crafting stations (#1020, report 1862)

Players reported that the Crafting Kiosk FABkit, once built, could not be used as a crafting station. This note
records what the client's data and recordings of the retail game say about the plug, and what the server does
now. The values chosen are also in `docs/design/designed-values.md` (Housing).

## The plugs

| Plug | HousingPlugItem | Worlds (facings 0-3) | Notes |
|---|---|---|---|
| Crafting Kiosk | 92, 1x1, sold (flags 4), type 1 | 1366 at every facing | Tooltip: "Finally! With this crafting table on your property, you can work in peace and quiet..."; one Money row of 10,000 copper |
| BBQ Pit | 93, 1x1, sold | 589 at every facing | BBQ Pit Tier One (5, internal) draws the same world |
| BBQ Pit, Tier Three, Tier Four | 59, 60, 61, internal (flags 2) | 713, 714, 715 | Never sold; not handled |
| Large Crafting Station | 228, 1x2, internal | 1877, 1877, 1700, 1700 | No tooltip; the worlds are the build animation and the under-construction sign that other unfinished 1x2 plugs name (Large BBQ Pit 224, Large Medical Station 260, Large Science Lab 269) |

A plug world is one 32 m cell of `Map\HousingPlugs00` (World `chunkBounds`), and its area files place only
props. World 1366's cell holds an awning (PRP_Canopy_AwningWoodPegs_Brown_001), under it the crafting table
PRP_Tradeskill_GenericTable_000 (prop 1222399, 2.09 m and 2.71 m from the cell's centre along x and z, on the
ground, yaw 0.491), a Settler vending machine (its own section below), bags and rocks. World 589's cell holds the grill
PRP_Marauder_BBQ_000 (prop 1100826, at 0.89 m and 2.73 m, yaw 1.842), chairs, a table and food. No unit is
placed by the cell: on our server the plot showed the table and nothing on it was a station.

## The station creatures

Creature2 rows with a `tradeSkillIdStation` (TradeskillCreatures) that draw the same table (display group 30579,
display 28076, PRP_Tradeskill_GenericTable_000):

| Creature2 | Description | tradeSkillIdStation | Activate spell |
|---|---|---|---|
| 21793 | Crafting Station - Exile - PHC | any (0xFFFFFFFF) | 1817 |
| 23172 | Crafting Station - Non-Hub - PHC | any | none |
| 40348, 40349 | Crafting Station - Settler - Dominion / Exile | any | 1817 |
| 59548 | Crafting Station - Dominion - RR | any | 1817 |

None of them names the kiosk. The grill has its own row: 6999 "Cooking Grill", described "crafting hobby
TSCooking Workbench (Housing) BBQ Pit", tradeSkillIdStation 2 (Cooking), the stove model the cities' cooking
stations use (display group 24546). NexusForever's captured world data places 21793, 59548 and 6999 as Simple
objects (entity type 10) in the capitals and hubs.

## How a station is found

The crafting check is the client's: the schematics window polls `CraftingLib.IsAtCraftingStation` every second
to enable its Craft buttons (stock `TradeskillSchematics.lua`), and the crafting grid draws a blocker when the
player is not at one (stock `CraftingGrid`). The client decides this from a station unit near the player. The
server checks the unit the client names in its craft message: a station creature that serves the schematic's
tradeskill, in the player's zone, within 20 m (`BezgelorWorld.Crafting`, `BezgelorWorld.Interaction`). Both need a
station unit on the plot.

## Recordings and archived pages

* ZaFrostPet, "WildStar Crafting Kiosk FABkit" (https://www.youtube.com/watch?v=2S0AV9WQWtU): a green "Crafting
  Station" nameplate stands over the kiosk's table. The description says "FABkit gives: Crafting Station".
* Socially Awkward, "Wildstar FABkit: Crafting Kiosk (Herstellungskiosk)"
  (https://www.youtube.com/watch?v=A9KE5v5m7a0): the cursor over the table names a "Crafting Station"; the
  player opens the Tradeskills window there.
* Jabbithole, Crafting Kiosk (archived 2014-08-03): 1x1, the tooltip; no comments. No page of the Large
  Crafting Station was archived.
* Jabbithole's spawn archive has no crafting station in the housing world.

## What the server does

A finished Crafting Kiosk stands Creature2 23172 on its table; a finished BBQ Pit (or Tier One) stands 6999 on
its grill. The unit is a Simple object (entity type 10) with no AI, drawn as the invisible man (Creature2DisplayInfo
21780) because the cell already draws the prop, at the prop's offset from the plot's socket centre, on the plot's
ground. The offset is not turned: both plugs draw the same world at every facing, and the cells are not turned for
the facing (as found for the plug challenges). The unit comes and goes with the plug, as the harvest plugs' nodes
do (`Zone.HousingPlugs.sync/1`). Neither plug has upkeep (`housingUpkeepTypeEnum` 0).

## The kiosk's vending machine

World 1366's cell also draws `prp_playerpaths_settler_vendingmachine_001` (prop 6133225, at 3.98 m and -2.79 m
from the cell's centre along x and z, three quarters of its size, its front towards the plot's middle). It is a
vendor of its own:

* Creature2 67549, "U-Craft Ultimate Vendbot - Tier 5 - Housing - MBC" (faction 219, NonPlayer), draws that model
  (display group 28391, display 25960), as the open world's vendbot of tier 5, 36133, does.
* Jabbithole has a page of it in the housing zone, "u-craft-ultimate-vendbot-60" (Housing Skymap, archived
  2017-09-02, last seen in Drop 5:
  https://web.archive.org/web/20170902121208/http://www.jabbithole.com/npcs/u-craft-ultimate-vendbot-60). All 36
  places it recorded are, less the centre of a 1x1 plot, 4, -3 (20 of them) or 3, -3 (16): the machine.
* The page lists the 116 items it sold, with their prices. 115 of them are on the page of 36133 too (121 items);
  "Crossed Wires, Loose Bolts: The Lovebot Chronicles Vol. 4" (42478) is on this one only. The server had a list
  chosen by the vendor's type here, which shared no item with the page.

A finished Crafting Kiosk therefore stands 67549 as well, 0.6 m before the machine's front, on the plot's ground,
drawn as the invisible man (21780), as the cell draws the machine. Inside the machine no camera sees the unit, and a
client offers only a unit its camera sees (as found for the Vending Machine,
[housing-useful-plugs](2026-12-23-housing-useful-plugs.md)). Its stock is the archived list and, as at the other vendbots,
the reagents and Weak power cores of `designed_vendor_stock.json`. 90 of the 116 items are retired in the client
(Item2 flag 0x4000: the old pelts, cloths, chunks, runes and power cores), which no vendor of ours offers, so the
window shows 26 of the list (gathering tools, design books, Eldan parts and Omni-Plasms) and the 30 additions.

## Client test

On a test server, with the Crafting Kiosk built on a 1x1 plot, the Tradeskills window's Craft button worked at the
table: a Technologist schematic (Yellowbell Serum) was crafted. With the BBQ Pit built in its place, a Cooking
schematic (Shellark Steak) was crafted at the grill, and the server refused a Technologist schematic there, as the
Cooking Grill serves Cooking only.

At the kiosk's vending machine the interact key opened the vendor's window and a purchase went through; one machine
was drawn, the table beside it still showed its "Crafting Station" name, and unplugging the kiosk and building it again
took the vendor away and brought it back. A right click on the machine did nothing: the machine is the cell's prop, and
the unit stands before it.

## Open questions

* Which creature retail placed on the kiosk. 23172 is the station row for places outside the capitals; 21793 would
  serve the same tradeskills. Both draw the same table.
* Whether retail's unit was drawn (on the table) or hidden. Ours is hidden, so the table is not drawn twice.
* The Customization Station (plug 522, sold, "A handy hovel for all of your appearance and runecrafting
  customization needs.") draws the model of the Runecrafting Station (49962,
  PRP_Tradeskill_Weaponsmith_CraftingStation_000) in its cell. No Creature2 row names it, and it is not handled
  here. (Handled since: [2026-12-25](2026-12-25-housing-party-plugs.md).)
