# Nine housing plugs that were only scenery, and the Power Generator's challenge, 2026-12-24

Nine sold plugs drew their buildings and did nothing (GitHub issue 1020), and the Power Generator had no challenge,
though the client has one for it. This note records what the client and the archived pages say about each, and what is
our choice. The chosen values are also in `docs/design/designed-values.md` (Housing).

## Where the units stood

As for [the plugs before them](2026-12-23-housing-useful-plugs.md): the archived NPC pages carry places in whole metres,
and a record minus its plot's centre is a place in the plug's cell. Each falls on a prop that fits it.

| Plug | World | Unit (Creature2) | Recorded, from the plot's centre | What the cell draws there |
|---|---|---|---|---|
| Eldan Statue (90) | 1365 | The statue (25233) | x -1 to 0, z -1 to 0 | The robed statue |
| Warhorn (210) | 2185 | The horn (56144) | x 5 to 6, z 9 to 10 | The big horn |
| Low-Grav Pad (102) | 1476 | Center Pad (41177) | x -1 to 0, z 0 to 1 | The middle pad; three more about it for the Edge Pads (41178) |
| Outhouse (184) | 1758 | Musty Outhouse (50397) | x 5 to 6, z -7 to -6 | The outhouse with its door, the toilet (50185) inside |
| Granok Trailer (164) | 1737 | Door Knocker (56188) | x -2 to -1, z -3 to -2 | The knocker on the trailer's door |
| Darkspur Floor Piano (352) | 1947 | Octave levers (42378) | x 5, z -8, -1 and 7 | Three levers |
| | | Clear, Record, Play (42379 to 42381) | x -8, z 7, -1 and -8 | Three panels |
| Bot Workshop (266) | 1908 | Scrapyard Workbench (39333) | x 4 to 5, z -9 to -8 | The end of a workbench |
| Science Lab (192) | 1766 | Bubbling Liquid (56332) | x -1 to 0, z -1 to 0; x 5 to 6, z 3 to 4 | The two large beakers |

No page records a unit of the Pumera Matriarch Den (538), the Construct AI Station or the Power Generator.

A unit whose prop would hide it from the camera, or put it out of reach, stands before the prop as an invisible unit.
Units that move with their prop (pads, keys, levers, the outhouse's door) are bound to it.

## What each does

**Eldan Statue and Warhorn.** The client has a "Housing Statue Buff" and a "Housing Warhorn Buff" family, an hour each, in
one spell group, and offers neither unit to a player who holds one of the group, nor to anyone but the residence's owner and
those with a neighbour entry there, roommates among them; the server asks the same. A unit has to be sent with its plot's WorldSocket for that. A player's comment on the statue's archived
page says that it gives one of four buffs, that a buff can be cancelled to get another, that it does not stack with the
Warhorn and that everybody can use it with no cooldown. Our choice: which one comes is drawn at random.

**Low-Grav Pad.** The pads have no spell of their own to press. "Low Grav Pad - Housing Private Plug" (33816) raises the jump to
15 times and stays until something takes it off. Our choice: stepping on a pad gives it, and it goes off the plot.

**Outhouse.** The Musty Outhouse has the text "Accessing" and no activate spell; its model has a shut and an open door. In a
client there was nothing to press on it, only the seat behind the shut door, which could not be reached (2026-12-25). A
spell of the plug shows a bar with Flush Toilet, Use Spray and Cancel. Our choice: the client's "Door" of housing (70052)
before the door is what a player uses, a use does both, and the seat is there while the door is open.

**Granok Trailer.** The knocker plays a knock. No source says what followed. Our choice: a line of the client's from inside.

**Darkspur Floor Piano.** 13 keys, three octave levers and 37 notes a semitone apart: three octaves and a last C. The
names of the keys' models (left, centre, right, end) say which end is low. Our choice: how it is played, recorded and
played back.

**Pumera Matriarch Den.** The client has the meat, its carrying and feeding, six texts for the matriarch's health with no cub
to five of them, the ward and the lure with their questions, the journal and the achievement Den Mother. The
meat, the ward and the lure are for the residence's owner, so they are sent with the plot they belong to. Our choice: one
cub for each meal, new meat after a minute, no decay, and every place.

**Bot Workshop.** The workbench gives the Spiderbot Disguise. The station's interaction can succeed or fail, and the plug has a
friendly and a hostile construct. Our choice: the first is what success brings and the second what failure brings. The
disguise is one of the spells that show no buff icon; damage, a fight or five minutes end it. Our choice: a one-button bar
that casts the client's own "Housing - Remove Disguise" (77189).

**Science Lab.** Three "Lab Accident" transformations, five minutes each, that hold in the housing world alone. Our choice: a
drink draws one of them.

## The Price of Clean Energy (challenge 1114)

No plug's name or tooltip names this challenge; its units' rows do ("Housing Plug Challenge - Power Generator"). They
and the texts (629818 and those below) give the whole of it: bring temporal waste to an intake, in a suit, with goals of
30, 40 and 50.

* The Controls ask whether to flush the disposal (text 629950); a yes starts it (text 630074).
* The Quantum-Custodial Suit lasts a minute, gives a Jet Boost, and comes off unless its Charger renews it. It works
  fully only inside the Containment Field (text 629900), and leaves with the challenge.
* Contact with a Chronal Creepoid in the suit gives one stack of Temporal Waste, with a Spatial Sleazoid up to three; five
  is the most one carries (text 630396). Without the suit the contact costs 66% of the health.
* The Intake counts one for each stack of waste brought into it (text 629964). Losing the suit loses the waste.
* The four forks and the Big Fork change their look with the count (30, 35, 40, 45, 50), which the client does itself.

The cell (world 1920) draws the console of the Controls by the generator, and five code transmitters, four on the roof and a
larger one beside the generator: the forks. The rest (the places of the suit, the Charger, the Intake, the field and the
wasteoids, their number and pace, the clock) is ours.

## Not known

The nine plugs and the challenge were played in a client on 2026-12-25: the props of bound units stay drawn and move with
their units. What is still open:

* Which fork look means "reached".
* Whether the Containment Field held a player back in the original game.
* What the original did when a knock was answered, how the piano was recorded, and how a den lost its health, if it did.

## Sources

* Jabbithole (archived copies of 2014 and 2015): the plug pages with their comments, and the NPC pages' places.
* The client tables: HousingPlugItem, World, Creature2, Creature2DisplayInfo, Spell4 and its effects, ActionBarShortcutSet,
  Challenge, TargetGroup, Prerequisite, ClientSideInteraction, VisualEffect, Achievement, Datacube and the localized texts;
  the props of the cells of `Map\HousingPlugs00` and their models' bounds and animations.
