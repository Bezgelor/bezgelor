# Three housing plugs with units of their own, and the Holo-Targets (#1020, #2557)

Three sold plugs drew their buildings and nothing else: the Vending Machine sold nothing, the Storage Unit opened
nothing and the Training Grounds had nothing to train on. The Holo-Target decor could be placed and not attacked.
This note records what each held in the original game, where that comes from and what the server does now. The
values chosen are also in `docs/design/designed-values.md` (Housing, and Combat: creatures).

## Where the units stood

Jabbithole's NPC pages for the housing zone ("Housing Skymap") carry the places its users' addon recorded, as
whole metres in the world. The 1x1 plots are 32 m squares whose centres are known (`Housing.Plugs.anchor/3`), so a
record minus its plot's centre is a place on the plug, to the metre. Every unit below falls on a prop of its plug's
cell that fits it, which the records could not do by chance.

| Plug | World | Unit (Creature2) | Recorded, from the plot's centre | What the cell draws there |
|---|---|---|---|---|
| Vending Machine (206) | 1780 | Snack-O-Matic 3000 (39021) | x 0 to 1, z 4 to 5 | The vending machine, at (0.2, 4.3) |
| Storage Unit (351) | 1975 | Private Storage (42328) | x -5 to -4, z -1 to 0 | The middle of the closed round vault, 13 m across |
| Storage Unit (351) | 1975 | Antsy Insecurity Turret (42351) | x 10 to 11, z 1 to 2 | A tripod gun, at (10.6, 1.8) |
| Training Grounds (91) | 1359 | Target Dummy (50715) | x -7 to -6, z 6 to 7 | The raised boards behind the sandbags, 0.81 m up |

Each plug draws the same world at its four facings.

The machine's and the vault's records are inside the props that draw them, and a client does not offer to use a unit
it cannot see from the camera. In a client the machine could be used only with the camera low, and the bank not at
all. So the two stand in front of what draws them: the machine's unit half a metre before its front, the bank's
beside the vault's door, next to the panels on its right.

Pages, all archived on 2014-06-26 (`web.archive.org/web/<time>/http://www.jabbithole.com/npcs/<page>`):
`20140626001122` `snack-o-matic-3000-60`, `20140626113939` `private-storage-60`, `20140626105242`
`antsy-insecurity-turret-60`, `20140626110828` `target-dummy-60`.

## The units

| Unit | What the client's tables say |
|---|---|
| Snack-O-Matic 3000 | CreationTypeEnum 0, Friendly To All (219), level 42. Its stock of 14 foods and medicines is already in `vendor_stock.json`, from its archived page |
| Private Storage | CreationTypeEnum 10, `activationFlags` 1 (a banker): using it opens the character's bank |
| Antsy Insecurity Turret | CreationTypeEnum 0, Friendly To All, level 50; its gossip set holds eight lines |
| Target Dummy | CreationTypeEnum 0, faction 1277 ("Neutral to Players, Friendly to NPCs"), levels 6 to 50, about 100 million health. The archived page gives 10,010,079 for June 2014 |

The displays of the first three (21555, 21526, 21529) are the invisible man: the cell draws the machine, the vault
and the gun. The bank's (21526) is twice the usual size, which put its icon above the vault's roof; it is sent as the
plain invisible man (21780), and the icon hangs at a person's height. The turret's unit stands 1 m up, so its name is
over the gun. The Target Dummy has a model of its own, the same as the Holo-Targets'.

## The Holo-Targets (#2557)

HousingDecorInfo 1778, 1779, 1781, 1782 and 1783 name Creature2 65803 to 65807 as their active prop. The server
sent every active prop as Friendly To All, and a player cannot attack a friendly unit. Of the 537 active props, 531
are Friendly To All in their own row, one names no faction, and the five Holo-Targets have faction 1277, as the
Holo-Targets captured in the capitals do. They are now sent with their own faction.

Two more things kept a placed one from being hit, or from looking right. Both held for all usable decor:

* **The unit stood somewhere else.** A decor's position is in the residence's own axes. The unit was placed at
  `{1472 + x, y, 1440 + z}`; the decor is drawn at `{1472 + z, y - 715, 1440 - x}`, a quarter turn round
  (`Housing.Rules.world_place/3`). The units of all 684 usable decor were some 715 m up in the air. Decor on the
  house's plot, which includes everything inside the house, is in the axes of the house's building, up to 10 m from
  the middle of the plot and in two houses not turned (`Housing.Rules.decor_axes/2`, read from the client and its
  maps; not yet looked at in a client).
* **Decor and unit are both drawn.** The client draws the decor's own model and its unit's over it. For 344 usable
  decor (people, animals, mannequins) the decor's own model is an invisible box, and the unit is what is seen. For
  most of the others the unit's model is another thing: every chair's is the same leaf chair, every lamp's the same
  candle. Those units are now sent invisible. For the Holo-Targets both have the same model, and only the unit's is
  the hologram, so there the decor is sent at a hundredth of its size, and the size the owner chose is kept.

While a Holo-Target is held from the crate, the client draws its own preview: the cloth dummy.

## What a dummy does

It takes hits, its attacker is in combat with it, and it does nothing back: no attack, no chase, no turning. When it
has not been hit for the server's threat timeout (10 s) it lets go and is at full health again, as any creature
that leaves a fight. It gives no loot and no experience, and a destroyed one stands again after 10 s. It is sent no
stance when the fight ends: the default stance of this model is the broken dummy, lying on the ground.

## Tested in a client

The machine's shop, the bank with its icon, the fight with both dummies and what is left of them after it, and a
Holo-Target stored, placed again and moved. Not looked at: the turret's lines and the machine's repair tab.

## Not known

* The level of the Target Dummy on a player's plot. Its row allows 6 to 50; the archived page lists one record. The
  server gives it the home owner's level.
* Whether the original dummy's health came back at once, and after how long.
* The height of the units: the records hold no height. The dummy stands on its boards; the others are at a height
  that shows their icon or name well.
* How the original game kept a Holo-Target's decor from being seen.

# The Firework Launcher and the Large Training Grounds

The Firework Launcher (159) and the Large Training Grounds (272) drew a lever and a computer that did nothing.

## Where their units stood

The 1x1 plots' centres are as above; the two 1x2 plots, 32 m by 64 m, have theirs at (1424, 1408) and (1424, 1472).
A cell's heights are taken from its World row's `plugAverageHeight`, which the plot's ground (its WorldSocket's
`averageHeight`) meets: for the Firework Launcher's cell that is a metre under the ground at its middle.

| Plug | World | Unit (Creature2) | Recorded, from the plot's centre | What the cell draws there |
|---|---|---|---|---|
| Firework Launcher (159) | 1732 | The Launcher (56345) | x 5 to 6, z -5 to -4 | A ship's lever, at (5.0, -5.0) |
| Large Training Grounds (272) | 1907 | Super Duper Computer (39214) | x 0 to 1, z -26 to -25 | A monitoring station 5 m wide, at (0.6, -26.0) |
| Large Training Grounds (272) | 1907 | SDC-AI (39274) | x 8 to 9, z -23 to -22 | One of the platform's four holostations, at (8.8, -22.0) |
| Large Training Grounds (272) | 1907 | Workbench (46239) | x 7 to 8, z 12 to 13 | The armoury's table, at (7.5, 12.6) |
| Large Training Grounds (272) | 1907 | Weak and Formidable Target Dummy | x -9 to -6, z 13 to 19 | A pit in the ground, 0.75 m deep, on the west side of the armoury |
| Large Training Grounds (272) | 1907 | Raid Target Dummy | x 8 to 9, z 24 to 25 | A second pit, on the east side |

Pages: `20140626121309` `firework-launcher-60`, `20150416112716` `super-duper-computer-60`, `20150416111142`
`sdc-ai-60`, `20150416101452` `workbench-60`, `20150416095702` `weak-target-dummy-60`, `20150416130946`
`formidable-target-dummy-60`, `20150416121102` `raid-target-dummy-60`. The Large Training Grounds have a cell of
their own at one facing only (2); the others name worlds that hold none.

The Weak, Formidable and Raid dummies of 2015 are older than the Holo-Targets the final client's workbench names.
The five Launchers (56337 to 56340, 56343) have no recorded place. The cell has five groups of ground flares: three
on small cannon carriages, one on the boards in the middle and one along the walkway to the lever.

## What their spells say

* **The lever** is used with Spell4 62912, "Housing - Activate Fireworks Launcher": 5 m, and 25 s for both its
  cooldown and its lasting effect. The show is a signal to the original server. The client has four firework spells
  (77572 to 77575: orange, blue, green, red, 6.7 s each) and a sky show of 25 s named for housing (VisualEffect
  31388, `Sky_Housing_Fireworks_ORE_000`); no table names either for the launchers.
* **The computer** (Spell4 41371) shows ActionBarShortcutSet 373: Easy, Normal, Hard and Elite (41361 to 41364),
  10 s apart, and Deactivate (42869). Twelve Creature2 rows, "Training Area - D2" to "D5", are three holograms for
  each difficulty. "Just press one of these buttons and terrifying holograms will attempt to eviscerate you!", the
  SDC-AI says.
* **The workbench** (Spell4 45094) shows two bars. ActionBarShortcutSet 419 sets up one of six dummies ("a simulated
  Veteran Adventure boss dummy" and so on up to Robomination). Set 1658 holds the raid's buffs (83730, which puts
  seven auras on the player), the raid's debuffs on the dummies (83738; Spell4 83721 lists the ten) and Cancel
  (45359, which takes the bars away).

## Not known about them

* Which launcher stood on which flares, what each fired and in what order.
* How many holograms came at once, where they appeared, whether they came in waves and what they gave.
* Where each Holo-Target of the workbench stood, and when it went.
* Whether the raid's buffs ended by themselves: their rows have no duration.

# The holograms and the Tiki Lounge

The Dominion Hologram (314, world 1925), the Exile Hologram (392, world 2174) and the Tiki Lounge (377, world 1959)
drew their stands, bar and tables with nobody there. All three have the same cell at every facing.

## Where their units stood

| Plug | Unit (Creature2) | Recorded, from the plot's centre |
|---|---|---|
| Dominion Hologram | Hologram Projector (40227) and Hologram | x -6 to -5, z 0 to 1: the pedestal at the top of the ramp |
| Exile Hologram | Hologram Projector (50333) and Hologram | x -3 to -2, z 0 to 1: the holostation at the top of the ramp |
| Tiki Lounge | Service Bell (45840) | x 1 to 2, z 0 to 1: the counter |
| Tiki Lounge | Lounge Events (45957) | x 6 to 7, z -5 to -4: the wooden sign |
| Tiki Lounge | Mojo (45765), Lana (45888), Biff (45891) | x -1 to 1, z -2 to 0: behind the bar |
| Tiki Lounge | Thunkit (46029) | x 1 to 2, z 1 to 3: before the bar |
| Tiki Lounge | Grulgg (46030), Cap'n Ikati (46031), Ranfo (46034), Blimmu (46037) | (0, 7), (-3, 5), (-6, 3), (4, 5): one at each table |
| Tiki Lounge | Pika, Maya, Kaila, Zuva (45962, 45963, 45965, 45966) | (4, 4), (-3, 5), (0, 6), (-6, 1): the far side of a table |
| Tiki Lounge | Aki, Panki, Beni, Niki (45968, 45969, 45970, 45974) | (0, 4), (-4, 0), (2, 3), (-3, 3): the near side of the same tables |
| Tiki Lounge | Coconut Cocktail (46168), Lopp Sweetwine (46174), Aged Brew (46177) | five, four and seven places on the counter and the tables |

The bell and the board stand on the ground a step in front of these places: neither could be used in the client where
it was recorded, on the counter and at the sign. The board's use has no range of its own (Creature2
`activateSpellMaxRange` 0); why the bell could not be used is not known.

A pair in brackets is the metre from there to the next. Pages: `hologram-60`, `hologram-projector-60` and one for
each name of the lounge.

## What the client's tables say

* **The Hologram** has two rows, 40229 and 59933. Their display groups (28285, 28293) hold 45 and 42 people in
  different clothes, and their action sets draw them as holograms.
* **The bell** (Spell4 44781) shows ActionBarShortcutSet 417: Mojo, Lana, Biff and Cancel. **The board** (44851) shows
  418: Speed Dating, Trivia, an end to the event and Cancel. Each button is a signal to the original server, 10 s
  apart.
* **The lines** of the bartenders (texts 425251 to 425298), of the trivia night (423536 to 423585) and of the
  daters (423859 to 424003) are in the client. The trivia night has three questions with two or three answers each,
  and Thunkit's four congratulations name a Krogg, an Eeklu, an Ekose and a Grumpel, one for each guest.
* **The drinks** are used with a two second Activate (47201). Three spells are named for the lounge: Packs a Punch
  (45013), Blackout (45014) and Disorient (45015), 8 s each.

## Not known about them

* What a use of the projector did.
* Which line followed which, and how long an evening lasted. No line for Kaila, Zuva or Pika at the dating is known;
  Maya and Zuva are named by the boys beside them.
* Which drink had which of the three effects, and whether a drink was used up.

# The Hobo Train

The Hobo Train (304, a 1x2 plot, world 1837) drew its train, its fires and its bedrolls with nobody there. The
Enhanced Hobo Train (528) is another plug, with a challenge.

## Where its units stood

| Unit (Creature2) | Recorded, from the plot's centre |
|---|---|
| Hubcap Willie (48764) | x -1 to 0, z 8 to 9: in the train |
| Traintrack Tezza (48770) | x -1 to 0, z 2 to 3: in the train |
| Rambler Rusty (48781) | x -1 to 0, z 3 to 4: in the train |
| Itchy (48767) and Musty (48769) | x 1 to 2, z -9 to -8, both |
| Dusty Belongings (48854) | x 0 to 1, z 17 to 18: the end of the train |
| Opened Container (48777) | twelve places on each of the two plots, in and beside the train |
| Smelly, Unstable, Odd and Aggressive Hobo (48773 to 48776) | dozens of places all over the plot: they walked about |

Pages: `hubcap-willie-60`, `traintrack-tezza-60`, `rambler-rusty-60`, `itchy-60`, `musty-60`, `dusty-belongings-60`,
`opened-container-60`, and one for each of the four.

## What the client's tables say

* **Blind Drunk** (Spell4 47135) blinds for 4 s, one second after its cast. The container holds "Unidentified
  Liquor".
* **Hobo Disguise** (47021) reads "Pretending to be a hobo."
* **The lines** of Hubcap Willie (texts 446760 to 446765) and of the drunk hobos (443028 to 443033).

## Not known about it

* That the container casts Blind Drunk and the belongings the disguise: neither unit names a spell of its own.
* The paths of the four that walked, and when anybody spoke.
* What Tezza, Rusty, Itchy and Musty said, if they did.

# The Rocket Platform

The Rocket Platform (548, a 1x2 plot, world 3440) drew a landing pad, a shaft and a deck 24 m up, with no way up.

## What the client's tables say

* **The elevator** is Creature2 72936, "Housing - 1x2 Rocket Platform - Rocket Platform Elevator - WK", a Platform
  unit (CreationTypeEnum 11) with the Explorer's platform as its model at 0.3 of its size: 4.7 m by 4.6 m.
* **Its path** is Spline2 22719, the only one of world 3440: straight up from -21263.75 -1019.95 -21229.64 to
  y -999.5, timed by its nodes at 8.18 s. The cell's centre is at -21264 -21248 and its ground at -1024, so on a plot
  the path starts 0.25 m, 4.05 m and 18.36 m from the centre and ends 24.5 m up; the deck beside the shaft is
  24.1 to 24.3 m up.

## Not known about it

* What made it go. The cell draws a control panel at each end (3.4 4.4 15.2 and 3.2 25.8 14.7), and no fan page of a
  panel or of the elevator is archived.

# The Ferris Wheel

The Ferris Wheel (312, a 1x2 plot, world 1918) drew a wheel that stood still, without cars.

## What the client's tables and models say

* **The wheel** is Creature2 62394, "Ferris Wheel - 1x2 Ferris Wheel - Housing", with the model the cell draws
  (PRP_FerrisWheel_000). The model has a still pose (AP_State0_Idle) and a turn (AP_State1_Idle): once round in 40 s,
  the foot of the wheel going towards +z. The wheel a cell draws does not turn by itself. The unit is bound to it as a
  door is to a map's (`active_prop_id`), with the plot's world socket (`socket_id`): the client then knows which
  prop is meant, and the drawn wheel takes the unit's state.
* **The cars** are Creature2 41286, "Housing - 1x2 Ferris Wheel - Ferris Wheel Car - JAP", Platform units
  (CreationTypeEnum 11): players ride them.
* **Their path** is Spline2 12934, the only one of world 1918: a circle 46 m across about the wheel's hub, from its lowest
  point towards +z and round again, timed by its nodes at 39.96 s. The rim has twelve mounts, 30 degrees apart, one of
  them at the lowest point in the still pose.

## Not known about it

* How many cars there were, and whether the lever the cell draws (3.3 0.2 4.3) stopped it. No fan page of the wheel or
  its cars is archived.

# The Containment Unit

The Containment Unit (525, a 1x1 plot, world 3113) drew a machine and four glass cylinders, all empty. The client's text for
it is "Store the shades found in haunted decor".

## What the client's tables say

* **Haunted decor.** The Jack Shade Effigy (decor 1750) and the two Shade's Eve Masks (1805, 1806) carry the unit Haunted
  Decor (Creature2 66004), "Cleansing" for 1 s; Spell4 75495 "Haunted" is what is seen on it.
* **The Shade Trap** (decor 1807, unit 66014) pulls the haunting out of up to 10 haunted decor or loose spirits within 10 m
  (75511) and is then full (75520). Collecting it (75521, 2 s) puts Ghastly Distraction (75581) on the player: disoriented for
  18 s, "Use the Containment Unit landscape enhancement to capture the spirits before they escape."
* **The unit** (66057, 1 s) ends the distraction (75718) and gives Spirit Form (75582, 5 min).
* **Four spirits**, Shadeling, Will o' Whim, Spooker and Ghastly Skeleton: each with a loose unit, a spell for who carries
  it, a captured unit, and an achievement without a name (5579, 5582 to 5584) as the captured unit's visibility
  prerequisite. The four are the steps of "Geist Muster" (5585).

## Not known about it

* Where its units stood, which spirit came when, and how soon a decor was haunted again. No fan page of the unit, the
  trap or the spirits is archived.

# The Corrupted Laboratory

The Corrupted Laboratory (516, a 1x2 plot, world 3039) drew two towers, a panel, tubes and buttons that did nothing. Its
quest is "Batteries Not Included" (9585, level 50), which its Control Panel gives and takes.

## Where its units stood

Recorded to the metre, from the plot's centre: the Control Panel (63077) at -4 0; the three Tech Tubes (63385) at x -6, z 10 to
15; the three Bio Tubes (63384) at x -6, z -14 to -9; the four Emergency Reset Controls (63434, 63436, 63437, 63443) at the four
buttons the cell draws, two on the ground and two on the towers. The order comes from a
player's comment on the quest's archived page (2015): the upper right one first, then the lower left, the lower right and
the upper left.

## What the client's tables say

* **Who sees what.** The panel shows before the quest and once it is ready to hand in, a tube while its step is active and its
  own bit of the checklist is not set, the controls and the Visage of the Entity (63387) in the last step, the light of the Grav Lift
  (63784) once the quest is completed, and what is in a filled tube (63696, 63775 to 63779) by an achievement
  without a name each (5452 to 5457).
* **The platforms** 63426 and 63537 have two paths each (Spline2 20585 to 20588), round the right tower and up to its top.
* **The codes** of the second step are in the keypads (ClientSideInteraction), and the client's texts give all three: 6736
  for Tech-Cache Alpha is "TRANSMIT: NQEN" on a telephone's keys; 1206 for the Teleport Console is "TRANSMIT: SPECTRAL SUM",
  four greens whose twelve colour values add up to it; 2592 for Tech-Cache Omega is "TRANSMIT: SEQUENCE PROGRESSIVE CRYSTAL
  CODED", with four crystals named 2, 12, 72 and 432, each six times the one before. The Adventurer's Notes tell of a
  console and the first of its four digits.
* **The clues' units** are three Code Fragments (63737, 63740, 63741), the notes (63739), an Explorer Corpse (63747) and the
  crystals (63663, 63664, 63665, 63736), all shown only on that step. The client's map has four crystals alike round
  Tech-Cache Omega.
* **The Teleport Console** (63668) to Tech-Cache Mu is in no capture; the one that leads back (63679) is. The client's map has
  an Eldan teleporter pad where that one sets a player down.

## Not known about it

* What the Grav Lift did and where it stood, and how high the Visage floated.
* Where the clues stood, which fragment had which line and how it was shown: no capture and no archived page has them. They
  stand beside what they open.
