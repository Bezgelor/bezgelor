# Housing plug challenges, 2026-12-19

Twenty-eight housing plugs have a challenge (26 of them say so in their tooltip: "Place this plug to attempt the
... challenge"). This note
collects what the client tables say about them and what retail sources show of how each one was played,
for GitHub issue 1020 (housing plots and decor are inert), and what the server does with them.

## What the client tables give

* **34 Challenge rows** in WorldZone 1630 (Housing, the parent of Skymap 1136), each with
  `worldZoneIdRestriction` 1630 and a `triggerVolume2IdRestriction` (TriggerVolume2 is a server table the
  client does not have). 30 of them belong to 29 plugs: Blasted Landscape has two, 985 for the Dominion and
  987 for the Exiles. The Price of Clean Energy (1114) is the Power Generator's, which only its units' rows say
  ([its own note](2026-12-24-housing-scenery-plugs.md)). Two have a name and no plug (Eviction Day 1117,
  Exploding Jabbits 1137) and two have no name at all (741, 744).
* **Plug and challenge** name each other: the plug's tooltip (HousingPlugItem `localizedTextIdTooltip`)
  quotes the challenge's name in double quotes, and otherwise the challenge's `localizedTextIdLocation` is
  the plug's name ("Prospector Plot", "The Moonshiner Cabin"; the two Trench Battlefields, whose tooltips
  name no challenge, are linked this way).
* **The plug's units** are Creature2 rows whose description names the plug ("Housing - 1x2 Prospector Plug -
  Gold Nugget"), with their activation spell, cast time, range and the text of the cast bar.
* **Where they stand** is not in the client: every plug world (`worldIdPlug00..03`) uses the map
  `Map\HousingPlugs00`, one plug per 32 m cell, and its area files place only the plug's scenery (props).
  The units are server spawns. The captured world data and the Jabbithole spawn archive have none of them.

## Rules common to all of them

| Rule | Value | Source |
|---|---|---|
| Cooldown after a completion | 30 minutes; a failed attempt can be retried at once | Jabbithole comment on Intercept the Ikthians (Drop 6): "You can successfully complete it once every 30 minutes, and you may try again immediately if you fail." Aggronaut, 2014-06-11: "Most of the housing challenges can be completed every 30 minutes". |
| Reward | Reward-track points (100 for Intercept the Ikthians, 125 for This Ain't No Bathtub Hooch!), then the Bronze reward choice | Jabbithole comment (Intercept); the wiki page of the Hooch challenge (search summary); both recordings below end on "You reached the Bronze tier! Select your desired reward ..." |

## Recordings

### Gold Grab (963), Prospector Plot (283)

Recording: "WildStar Grab Gold Challenge From Prospector Plot FABkit", ZaFrostPet, 2014-08-22,
https://www.youtube.com/watch?v=K3SZCf8Tfbw (2:10). A second one: "WildStar - Challenge: The Gold Grab [HD]",
2014-02-09, https://www.youtube.com/watch?v=0xpbVjRAfcU.

* 0:00-0:02: the player uses the **Detonator** (Creature2 45594), at the foot of the waterfall on the river
  bank, beside the beached boat. The cast bar reads "Detonating Mining Charges" (its
  `localizedTextIdActivateSpellText` 420085, cast time 1,500 ms).
* 0:03: the challenge runs, **2:15** on the clock (2:14 at 0:03.5), 0/25.
* Throughout: red circular telegraphs cover the whole plot, many at once; one explodes somewhere every half
  second to a second. A player caught in one takes damage (2,500 at level 50) or deflects it.
* Where a charge exploded, a **Gold Nugget** (45591) lies on the ground. Walking over it picks it up: the
  count goes up by one (1/25 at 0:12 ... 8/25 at 0:33 ... 24/25 at 1:42).
* 1:43: "Gold Grab Complete!" with 0:33 left, then the Bronze reward choice.

The client gives the explosions whole. Spell4 44600 "Spell Dynamite Explosions" is a channel (cast method 1) of
10 s that pulses every 1,000 ms; each pulse runs four ProxyRandomExclusive rows (effect type 96) at 0, 300, 600 and
900 ms, each picking one of five explosions (44623 and 44626-44629; 44671-44675; 44676-44680; 44683-44687). An
explosion is a Multiphase spell (cast method 8) whose damage phase comes 2,000 ms after its start; its telegraph is
a circle of radius 3 m offset 2 to 12 m from the caster, one quarter of the plot for each row. It deals damage and
a 1,500 ms CCStateSet. The caster is the **Mine Spot** (45802), an invisible unit of faction 218. The Gold Nugget
(45591) has no activate spell: it is picked up by touch. Gold Grab's own `target` (798) names an unrelated target
group, so it says nothing about what counts. The plug world's cell (World 1924, `chunkBounds`) is 32 x 64 m, the
same as a 1x2 residence plot.

### This Ain't No Bathtub Hooch! (649), Moonshiner Cabin (261)

Recording: "How To - This Ain't No Bathtub Hooch! Challenge [Wildstar Housing - Moonshiner Cabin]",
NERF HOUSING!, 2014-07-12, https://www.youtube.com/watch?v=Muo5AfTNnHs (1:57).

* 0:07: the player jumps into the **vat of grapes**; the challenge starts with **1:00** on the clock
  (0:58 and 2/27 at 0:09). The wiki page: "started automatically by jumping on vat of grapes".
* 0:09-0:27: each jump in the vat counts one, to **20/27**.
* 0:30: the **Spigot** (39144, "Collect Juice", 1,000 ms) on the side of the vat: 21/27. The Datachron says
  "Collect the juice in a bucket!" (text 360816).
* 0:33: the **Collection Bucket** (48559, "Collecting Juice", 2,000 ms) under the spigot: 22/27; "Bring the
  Juice to the still!" (441820).
* 0:39: the **Still** (39158, "Filling the Still", spell 41309): 23/27; "Stoke the fire to keep it hot!" (441821).
* 0:45: the **Oven** (48562, the red tank left of the still, "Moderating the Heat", spell 46906), a bar on which
  F must be pressed in the marked segment: 24/27; "Release some pressure to prevent explosions!" (441846).
* 0:48: the **Pressure Gauge** (48563, the tank on the right, "Releasing Pressure", spell 46905), "Press and hold
  key": 25/27; "Stoke the fire to keep it hot!" again.
* 0:51: Oven: 26/27; "Add more juice to the still!" (441850). 0:54: Still: 27/27.
* 0:57: "This Ain't No Bathtub Hooch! Complete!" with about 0:10 left, then the Bronze reward choice.

The wiki page agrees: "jump on the grapes 20 times, use the spout on the vat, and then use the bucket beneath
it", then at the still "hold use, tap use rapidly, and hit use when cursor over highlighted segment of a bar",
"always starts with the tap rapidly type and then switches randomly between the 3 types"; one minute; 125 points.

The client has the units and the Datachron lines: the Spigot (39144, activate 1817, 1,000 ms, 5 m), the Collection
Bucket (48559, activate 1589, 2,000 ms, 3 m), the Still (39158, 41309 "Filling the Still CSI"), the Oven (48562,
46906 "Stoking the Fire CSI"), the Pressure Gauge (48563, 46905 "Releasing Pressure CSI") and an invisible marker
(49012) at the vat. Texts 360816 "Collect the juice in a bucket!", 441820 "Bring the Juice to the still!", 441821
"Stoke the fire to keep it hot!", 441846 "Release some pressure to prevent explosions!" and 441850 "Add more juice
to the still!" have three variants each (441855, 441968, 441977; 441848, 441969, 441972; 441856, 441974, 441975).
Two more lines fit the first steps: 626208 "Stomp grapes into juice." and 626205 "Drain the juice by using the spigot
outside the tub!". No client table names them, as none names the others, and the notes above have no line at
those steps. Their ids are far above the others', so they were probably added later than the recording of 2014.
The vat itself is scenery: nothing in the client counts a jump.

### Rider on the Storm (631) and Grounding the Storm (743): the client tables

**Whirlwind (plug 212, world 1786 at every facing).** The cell's props are grass and bushes only, the nearest 3.6 m
from its centre: the funnel and the crystals are units. Creature2 37662 "Malgrave Dustwind" ("Housing 1x1
Whirlwind Plug", model Wind_DustDevil_4mR at scale 2, visibility prerequisite 5353) is the funnel; 37718
"Air-Infused Crystal" (PRP_Floating_EldanPowerCrystal_001, modelScale 0.9) the crystal. Neither has a spell, and
no Spell4 row names the Whirlwind or its challenge, so the server chose when the funnel lifts. The nearest kin is
Malgrave's Tanglewind Dust Devil (36581, the same visibility prerequisite): its polling spell 39911 ("Dramatically
increase the height and duration of your jump", 7 m range) casts Dust Devil Swoop (39913) every 1.5 s. Swoop's
telegraph is a 5 m circle (TelegraphDamage 10838). Its ForcedMove row is a kind 11 launch with a 40 m arc, the
row the trampolines and jump pads use, which the player's own client turns into the jump. Its other rows set
GravityMultiplier 0.5 and MoveSpeedMultiplier 2.0 for 7 s. Under the half gravity the launch rises 80 m, as the
Thayd vista trampolines' 15 m arc rises 30 m. Galeras' Cyclone Elevator (41909 to 41911) lifts the same way, with
a no-falling-damage aura. Challenge 631 has no flags: no start place, no automatic start.

The models' header bounds give their sizes. The funnel's Wind_DustDevil_4mR is 24.3 m tall, 48.6 m at its scale
of 2. The crystal's model is drawn 2.71 to 7.09 m above its origin, 2.4 to 6.4 m at its scale of 0.9: a player
reaches for it about 4.4 m above the unit's position.

**Weather Control Station (plug 349, world 1950 at every facing).** The cell stacks a Defiance tower, a Freebot
Code Transmitter, scaffolding and a Protostar solar generator to a round platform whose floor (the top of the
generator's collision mesh) is 44.5 to 45.1 m above the cell's ground and 12 m or more across. On its middle
stands the prop PRP_DefianceMilitary_PerimeterFence_000 (2542748) at (3.9, 46.0, 1.7), whose collision mesh rises
from the floor to 58.9 m: it is the model of the Electrostatic Container (42307, "CH743 - Electrostatic Container
(Challenge Target)"), so the container stands on it. The Code Transmitter's steps are 3.6 to 3.8 m apart.

* The container's activate spells are Discharging 42765 ("Challenge Active", behind prerequisite 16614: challenge
  743) and 42751 ("Challenge Start"), both ClientSideInteraction 58 (rapid tap: threshold 1200, 15 s, +300 a
  press, decay 1200), 8 m range. 42765 also removes "Charged" (42763, "Electrically Charged.") from the container.
* Lightning Strike 42764 (3 s cast) and 42778 ("Faster", 2 s): cast group TargetGroup 5526, the Lightning Strike
  unit (42365, InvisibleMan); a 3 m circle around the caster (TelegraphDamage 8958 and 8959), up to 20 targets
  within 5 m of the player factions; Damage, a 2 s CCStateSet and a FacilityModification at 4 s.
* Electric Knockback (45363) is a ForcedMove only. Weatherman Utility Boost (42750, "CH743", "Allows you to reach
  higher locations to repair systems at difficult to reach heights. Reduces falling damage.") sets JumpHeight 4.0
  (2.5 by default), FallingDamageMultiplier 0 and FrictionMax 2.0 until removed.
* 743 is time-tiered with a first tier of 0 and no count. Of the 61 such challenges it is the only one to survive;
  the others are races that complete at their indicator.

### When Cubigs Fly (990) and Ice Anomalies (747): the client tables

**Cubig Feeder (plug 141, world 605 at every facing).** The cell holds one prop, the feeder
(PRP_Feeder_ProtostarCubig_000), 1.0 m east of its centre. The Cubig Feeder unit (45419,
PRP_Feeder_ProtostarCubig_001, "Feeding Cubigs") is used with Spell4 44459, ClientSideInteraction 806 (type 3:
timed presses over 4.5 s), the "Click the key at the precise times" prompt of the recording. Its own model,
PRP_Feeder_ProtostarCubig_001 (Creature2DisplayInfo 22281), is the feeder's body and legs without the arms: it shares
1155 of its 1167 collision points with the cell's prop at the same origin. The prop (1101344) is not turned in the
cell, and its tank, legs and plate keep a standing player 2.0 to 2.1 m from its centre on most sides (3.0 to 3.4 m
where the arms reach down). A unit there, drawn with its own model over the prop's, could not be used in the
client: every press of F, from every side, was refused with "Your target must be within line of sight", and no
request reached the server. The unit stands beside the feeder instead, drawn as the invisible man (21780), as the
house's exit pad is. The other units have no place in the client:

* the Bigpig (45439, the Cubig model at modelScale 2.0, cast text "Bouncing", no spell) and the invisible Bigpig
  Spawnpoint (47863);
* the Flying Cubig (47901) and the Golden Cubig (50295), both the Cubig model with the cast text "Bouncing"; the
  Golden Cubig has an attached visual group of its own (10425).
* Cubig Bounce (44465, "Bounce off a cubig!") and Flying Cubig Bounce (46285) have the same rows: a kind 11
  ForcedMove with a 33 m arc, GravityMultiplier 0.8, MoveSpeedMultiplier 2.0 and SlowFallMultiplier 0.2 for 3 s,
  and Safe Fall (41888, FallingDamageMultiplier 0 for 32 s) by proxy. Under GravityMultiplier 0.8 the launch rises
  41.25 m. Their visual group (9037) is a column of wind on the target with the sound of a landing jump.
* Flying Cubig Death (46286) damages its caster and despawns it 100 ms after its cast. Bigpig Knockback (44551) is
  an 8 m ForcedMove on up to 40 targets in a 6 m circle. No table says when either was cast.
* By the Cubig model's header bounds its body is drawn 1.1 m above its origin; the Bigpig, at scale 2.0, is 4.4 m
  wide, 8.3 m long and about 4.8 m tall.

**Ice Pond (plug 366, 1x2).** Facing 2 draws the pond (world 1966); facings 0, 1 and 3 name worlds 1877 and 1700,
whose cells hold a build animation or an under-construction sign. The cell's terrain has an ice layer (WorldLayer
1234, HousingPlug_NorthernWilds_Ice_Aerated) along an S-shaped stream of about 551 m2, with a matching depression
of 0.1 to 0.4 m in its heights. The units:

* the Anomaly Scanner (42370, PRP_ControlPanel_ShipHand_MonitorOcular_000, "Scanning"), used with Activate Ice
  Anomaly Detector (42773, 2 s, 5 m); prerequisite 20625 (challenge 747 neither on cooldown nor running) chooses
  its animation;
* the Ice Anomaly (42327), whose model is the effect Snow_Magic_BLU, drawn at its unit at modelScale 1.2. Its
  visibility prerequisite (16623) is challenge 747 running: only a player who runs the challenge sees it.
* Slippery Ice (42748, "1966 - 1x2 Housing Plug - Ice Pond - Slippery Ice Effect", "The ice is slippery!") sets
  FrictionMax 0.1. No table says where or when it applies.
* No row of the pond gives the anomaly a spell. The client's "Ice Anomaly Blast" (41451, a Halon Ring mission's,
  for its Nitrofen Ice Deposits) plays a burst of snow (Burrow_Dig_SNW) on its target for 2.5 s.

**The recordings.** In the Cubig Feeder's (https://www.youtube.com/watch?v=dU24UPi9FA0) a large dark body lies
beside the feeder after the prompt (0:30.3), the player shoots straight up from the feeder (0:30.8) and stays in
the air above the plot for a minute, bouncing; the count rises by one at most touches and by three three times; at
the first step of three (0:43.3) the player touches a Cubig with gold sparkles right above the feeder. In the Ice
Pond's (https://www.youtube.com/watch?v=5H5yGgSwv_Y) the scanner stands on the grass of the west bank between a
snow boulder and the ice. A player a few metres off the ice, on the grass of the plot, has the tracker turn into
a red 10 s countdown (0:08.5; the challenge's area text is "Return to the Ice Pond to complete the challenge.").
The lights stay still, low over the ice, one at a time, and a white burst of snow plays around the player at each
one taken (0:16.6, 0:22).

### Cracking the Code (632), Shiny Vind Chase (740) and That's the Spirit! (636): the client tables

**Eldan Excavation (plug 306, 1x2).** Facing 2 draws the excavation (world 1882); facings 0, 1 and 3 name world
1700 (an under-construction sign). Its four units are InvisibleMan in the client data, each used through a
client-side interaction within 5 m, with the cast text the recording shows:

* the Decryption Machine (37741, Spell4 40669, "Deciphering the Eldan Data"), a memory game ("Memorize and repeat
  the pattern shown.", text 206334);
* the Curious Power Module (37742, 40668, "Overloading the Curious Power Module"), a two-mark timing bar;
* the Eldan Fragments (37740, 40667, "Examining the Eldan Fragments"), press and hold for 2 s;
* the Ancient Eldan Statue (37743, 40671, "Inspecting the Ancient Eldan Statue"), rapid tap.

The four hints of the recording are texts of the client: "Decipher the Eldan Data at the Decryption Machine!"
(374633), "Overload the Curious Power Module!" (374583), "Examine the Eldan Fragments!" (374590) and "Inspect the
Ancient Eldan Statue!" (374629). The four units can be used only while the challenge runs: each carries an
animation prerequisite (14687, challenge 632 active), and the client offers no interaction on them otherwise. The
Research Desk (41266, an invisible unit, "Analyzing Research Notes", 1.5 s, 5 m) carries the opposite prerequisite
(16340: challenge 632 neither active nor on its cooldown), so it is the unit that starts the challenge; in the client
test of 2026-12-20 no unit of the four could be used before the start. No row says in what order the units are
named. The cell's props draw the objects of the recording: a bot reprogrammer under a small green powerfield sphere
at the north end of a plank deck, a large Eldan panel lying at the deck's edge, a glowing pod at the bottom of a
crater west of the deck, and a kneeling Eldan statue in a crater beside a Defiance generator. The desk and a
powerfield (37768) of the plug are not seen in the recording.

**Lopp Party (plug 344, 1x2).** Facing 2 draws the party (world 1961); facings 0, 1 and 3 name worlds 1877 and
1700. The Celebratory Incense (42280) is drawn as the Lopp carrot hookah, a model the cell's props also place
three times (5.3 m high, one among the benches at the north end under the lanterns). Its activate spell, Celebratory
Incense (42746, "Inhaling", 1 s, 5 m), puts on its user for 45 s: Disorient (CCState 11), GravityMultiplier 0.35
and JumpHeight 2.15 (UnitPropertyModifier), and a phase change. The Shiny Vind (42278) is the Vind model at
modelScale 0.75 (about 0.8 m tall). The hint of the recording is text 389725; the Lopp lines heard in the
recordings are texts 389397 to 389426.

**The Bone Pit (plug 128, 1x1, world 1701 at every facing).** The cell is a pit about 16 m across and 4 m deep, a
camp of crates, a chair and a tent on its west rim. The units:

* the Spirit Zapper (37881, a two-handed bazooka model lying on the ground, "Use Spirit Zapper"): no activate spell;
* the Spirit of the Darned (37810, a wind elemental at modelScale 0.7, Fodder, with an attached visual);
* three Spirit Trappers (37868, 37873 and 37874, "Ghost Trap 1" to "3", a geothermal monitoring station at
  modelScale 0.5);
* Spirit Zapper (40716): castMethod 8 (a channel), 6 s with a pulse each second, 17 m, a 6 s recharge, its cast
  group the spirits (TargetGroup 4674); a RavelSignal on the target (a signal to the server's script) and a
  DisguiseOutfit on the caster for 6.5 s (the same rifle as below); its beam is a client missile
  (Spell4ClientMissile 5216, the laser pickaxe beam, 6 s) drawn from the caster's tool slot; not interrupted by
  movement; its caster text "Spirit Zapper locked on! Pull the Spirit into a Spirit Trapper!";
* Spirit Zapper Equipped (46317): a DisguiseOutfit with no end, "Pull Spirits into Spirit Trappers!". Its outfit
  is empty; its second field names an item display (2332, a two-handed rifle), which the client draws in the
  primary weapon slot. Every DisguiseOutfit effect of the client that fills that field names a weapon display;
* C636 Advance Challenge (40883): one effect on its caster, nothing more.

The challenge is an Ability challenge whose target is Spirit Zapper (40716): the tracker's ability button of the
recording. No client table gives the player that spell. The banner of the recording, "Use the Spirit Zapper to
drag Spirits into active Spirit Trappers... for Science!" (text 438730), is named by no client table: the server
sent it.

### Medic! (1073), Intercept the Ikthians (745), Dump Diving (739) and Evasive Maneuvers (974): the client tables

**Medical Station (plug 181, world 1755 at every facing).** The cell holds five beds: three medical cots side by side
in a ward east of the centre, one alone in the west quadrant (inclined) and a stretcher south-east of the centre. The
client has five Invisible Spawn Points for the station (56195 to 56199) and three patients, Lightly (56192),
Seriously (56193) and Critically (56194) Wounded Patient. Their activate spells are client-side interactions:
"Bandaging Wound" (62679) and "Stopping the Bleeding" (62680) a rapid tap, "Performing Major Surgery" (62681) two
presses at the precise times, the marker going out and back. The patients' animation prerequisite (26097) reads
"challenge 1073 not on its cooldown" (see the open questions). Each kind has its own lines of pain, a dying line and
thank-you lines in the client's texts, the lines the recordings' chat shows.

**Flying Saucer (plug 357, world 1951 at every facing).** The cell is a pen of trampled hay inside a ring of rope
fences, a shack, a bench and hay bales. The client gives the plug one unit, the Invisible Signal Point (51066), and
the abduction's units: the Ikthian Flying Saucer (42304), the Ikthian Abduction Beam (42401), the Domesticated Roan
(42310), Cubig (42308) and Jabbit (42306). Ikthian Abduction Interrupt (42757) plays a large white hit on its target
(VisualEffect 13884). The hint is text 404792 ("Break the beams once to release a jabbit, twice to release a cubig,
and three times to release a roan."). No spell of the client breaks a beam: the break is the server's.

**Garbage Dump (plug 345, 1x2).** Facing 2 draws the dump (world 1963). Its mound fills the middle of the cell, a
ship's engine standing on its top as a chimney 27.5 m up. The client has seven piles ("The Pile!", 42276, 42371,
42372, 42374 to 42377), each a vehicle of one seat (UnitVehicle 463) whose use spell (1817, 5 m) reads "Enter The
Pile!". Six can be used while Dump Diving runs and the player is out of combat and not being thrown (their animation
prerequisites, 16624 and the like, and 40658); the seventh (42374, Med 1) has a prerequisite that never holds. The
search minigames are Search for Treasure spells (42745, 42779, 42780 and 42784, "Click the key at the precise
times"), harder the higher the pile. The Garbage Pile Knockback (42759) is a 15 m push in 0.5 s. The finds are the
Small, normal, Large and Massive Slime Covered Treasures (42349, 42414, 42415, 42416) and four Stinky monsters
(42322, 42400, 42413, 42417), all in the challenge's reward pane (TargetGroup 5538); their Decomposing spell
(84373) ends them.

**Protostar Hazard Training Course (plug 375, world 1970 at every facing).** The cell's Training Platform floats 12.7
m up: an octagon with a raised round pad in its middle and a square at each end. The Training Console (47070,
"Initializing Training Sequence", 40139, 2.5 s, 1.5 m; prerequisite 19225: challenge 974 neither active nor on its
cooldown) and the Protostar Grav Lift (46991) are the plug's units; the hazards' casters are the Proto Hazard Center
Caster (47041), the Proto Hazard Side Caster (47073), the Plasma Barrage Target (46992) and the Prism Laser Target
(47029). The hazards are the spells named "Housing - 1x2 Proto Hazard" (Spell4 45614 to 48648): the Cross CCW, Cross
CW and Half Cross (14 phases, a ForcedMove that turns the caster 0.5 rad a second for 6 s), Plasma Barrage, the Gas
Expand and Gas Field spells, Wave 02 (46069: 14 phases, each a Proxy of one lightning bar per axis or two), the bars
themselves (3x3 cells, 12 m long), Prism Laser Warning and Impact, Knock Spiral Away and Towards, and the Training
Dome (45777). Every hazard spell carries a RavelSignal (15625) in the phase that hurts. The challenge's row names the
platform's trigger volume ("Return to the Training Platform to complete the challenge!", text 431492), its count is
7 ("Get hit by fewer than 7 hazards"), and "You've been hit!" is text 626495. The console's countdown lines of the
recordings are not in the client's texts: the server sent them.

### Heart and Souls (742), Steamglider Flurry (989) and Eggbeater (681): the client tables

**Spooky Graveyard (plug 348, 1x2).** Facing 2 draws the graveyard (world 1965): a hill of graves at the north end, a
row along the east edge and a hollow at the south end under the crypt, a tall monument (PRP_GraveStone_GenericCross,
21 m high). The client's units are Call to the Spirits! (46384, "Calling the Spirits"; prerequisite 18781: challenge
742 neither active nor on its cooldown), the gravestones Grimy (46349), Opulent (46361), Plain (46501) and Imposing
(46503), and the Loosely Packed Dirt (46370 to 46373), all drawn as the invisible man: the scenery draws what they
stand for. A gravestone's use needs 742 active and the player under Grave Activate Tag (55714, prerequisite 23115); a
patch's, 742 active and Dirt Activate Tag (55716, prerequisite 23116). The dig is "Digging for artifacts" (45245), a
rapid-tap client-side interaction. The spirits are the Restless Girl (46374), Boy (46380), Aurin (46379) and Cassian
(46375); the items Decrepit Bones (46337), Forgotten Plushie (46338), Sorrowful Letter (46339) and Aged Dominion
Pistols (46340); the Lost Draken (46655) and Lost Granok (46376) are of level 6 to 50 and attack in melee. The
challenge's reward pane (TargetGroup 6471) is the four patches. Each spirit's requests, thanks, refusals and cry, the
Lost Souls' barks, the Datachron line (428318) and the Cassian's second line (517687) are in the client's texts.

**Anti-Air Defense Tower (plug 193, world 1767 at every facing).** The tower (PRP_Building_SniperTower_Generic_000)
stands in a hollow 3.1 m deep; its round platform's floor is 23.7 m up, with two rocket launcher props on its rim. The
units are the Rocket Launcher (49724, "Equipping Rocket Launcher"; prerequisite 20361: 989 neither active nor on its
cooldown), the AntiAirTeleporter (49790) and its Teleport Destination (49791), the Ivory Glider (49701) and Cerulean
Glider (49702), both flying units of level 50, and a Tornado (49756). Rocket Launcher Equipped (47730) is a
DisguiseOutfit with the launcher in the weapon's place. The challenge is an Ability challenge whose target is Target
Painting (77109): a 3 s cast with a 45 m cone (TelegraphDamage 14246) whose phases cast seven Rocket Barrages, each a
Sidewinder Missile that takes 40% of an Ivory Glider's health and 20% of those beside it, 10% and 5% of a Cerulean
Glider's. ActionBarShortcutSet 448 holds that one spell; no spell row shows the set. The goal is 30 and the reward
pane (TargetGroup 7037) the two gliders.

**The Webbed Wood (plug 271, 1x2).** Facing 2 draws it (world 1910): a path runs the plot's length between twisted
trees, from lampposts and a warning sign at the south end to webs, the nest's eggs and pumpkins at the north end. The
plug's unit is an Invisible Spawn Point (49421). Anachronondax (39823, level 6 to 99) has only Pinch and Slice; the
spider template's Venomous Mandible (55326 to 55328; 55328 a 2 s cast with a rectangle 8 m wide and 8 m long in front)
is not hers in the tables. The Spider Egg (39835, level 1) is hostile, the Tainted Spider Egg (46800) neutral;
Anachronondax's Brood (46812, level 6 to 50) and Squished Spider Entrails (46804) are the Tainted egg's. "Slowed by
sticky spider entrails!" (45479) is a Snare for 8 s on the primary target of a spell "for yourself or an ally"; a
second row of the same name (46021) lasts 12 s. The challenge's row has no target and no reward pane; its goal is 15.

### Top of the World (753), Stomping Grounds (988) and Give 'Em the Boot (1096): the client tables

**Shardspire Canyon (plug 353, 1x2).** Facing 2 draws it (world 1969): stepped rocks and floating loftite climb about
160 m to a summit at the north end, where the cell has a vind plushie of its own (PRP_Plushie_Vind_000). The units are
the Plushie (42406) and the Vind Plushie (42407), and six Loftite Platforms (42312, 42315, 42316, 42318, 42319, 42321)
with no text or spell that says what they did. The Plushie's AnimState prerequisite (16648) holds while 753 is neither
active nor on its cooldown, the Vind Plushie's (16649) while it is active. The challenge's reward pane (TargetGroup
5532) is the Vind Plushie, its goal 0 (no count). Altered Gravity (42775), named by a text of the plug's own block,
raises the jump height, lowers gravity and takes the damage of a fall away, with no end of its own.

**Magma Flow (plug 379, 1x2, world 1968 at every facing).** A lava stream runs the plot's length. The units are the
Crazed Fire Elemental (49011), ten Fire Patches (49056, 49078 to 49081, 49083 to 49087), ten Fire Spawn Points (49064 to
49072, 49077) and the Primal Blaze (49180, level 15 to 50, hostile). Light Fire (47227) has no effect row. The
elemental's lines are texts 444875 to 444878 and 444881. The goal is 25.

**Strain Maw (plug 515, 1x1, world 3036 at every facing).** A pit about 10 m deep with a mouth at its bottom. The units
are The Maw (62586, invisible), the Box of Sweet Kicks (62670, "Putting On the Kicks", 2 s, 1.5 m), the Slippery Jabbit
(61614), the Grody Peeper (61615) and the Grody Licker (61616); all but the box are seen while 1096 is active
(prerequisite 37913). The challenge is an Ability challenge whose target is the kick (72335): a 60 degree cone from
1.5 to 8.5 m that throws its targets 11 m away in 1.5 s, stuns the two corrupted ones for 1.75 s and takes the full
health of a Slippery Jabbit. These Kicks (72268) is an aura with no effect of its own. No ActionBarShortcutSet holds
the kick; set 1532 is one button with another (71680, "Cosmic Kick"). The Maw's channel (72347) pulls the jabbits near it
down and takes their health, and 5% of a player's every 0.9 s. The goal is 20, and the objective "Kick Corrupted Jabbits
into the maw without killing all the Slippery Jabbits". Banner texts: 611546 to 611549, 587363 and 587367.

### Tower Defender (971) and Making It Snow (1119): the client tables

* **Tower Defender** has 5 to reach. The Book of Elements (47716, a 2.5 s use at 1.5 m) can be used while 971 is not
  active and not on cooldown. Spell4 45410 shows ActionBarShortcutSet 427: Orbital Strike (45405, 3 m, 5 targets, 1.5 s
  cooldown) and the Frost, Flame and Lightning Towers (45452, 45459, 45460: 21 s, 5 m, a pulse every 1.0, 0.5 and
  1.75 s, one shared cooldown of 7.5 s). Their damage is a share of the target's maximum health, one row for each kind
  of Osun, told apart by the rows' target prerequisites (26687, 26688, 30005):

  | Power | Acolyte (46782) | Hammerlord (46783) | Warhound (46784) |
  |---|---|---|---|
  | Orbital Strike | 6% | 8% | 4% |
  | Frost Tower, a pulse | 10%, Snare 50% | 4.5%, Snare 20% | 34%, Snare 70% |
  | Flame Tower, a pulse | 34% | 10% | 15% |
  | Lightning Tower, a pulse | 13.5% | 52.5% | 25% |

  The TD Portal (46760) is seen only while 971 is active. Texts: 429778 at the start, 430284 when an Osun escapes, 430030
  when too many have.
* **Making It Snow** has 3 to reach. The Protostar Ice Crystal Translocator (68906, a 1 s use at 2 m) is seen only while
  1119 is not active and gives 77840, whose bar (1592) has Vacuum Snow (77845: 7 m, 60 degrees, a quarter of the health
  of up to 3 piles a second) and Blow Snow (77846: 9 m, 30 degrees). Blow Snow asks for Snow Storage (77849: 5 stacks at
  most, 15 s) to start and to go on (prerequisite 36427), and "Consumes one stack per second". Inflate (77847) makes the
  Enhanced Snowfield (68827) 1.334 times larger for 60 s, 10 stacks at most: "At 10 stacks the Enhanced Snowfield may be
  detonated to create snowfall". The Detonator (68837) is a 0.5 s use at 2 m; Explode is 77923.

### Blasted Landscape Onslaught! (985, 987) and Trench Battlefield (746, 978): the client tables

* **Blasted Landscape Onslaught!** has 6 to reach. The Exile Beacon (40309) is seen by Exiles (prerequisite 19) and the
  Dominion Beacon (40307) by Dominion players (18); their icon over the unit asks that 985 or 987 is not on cooldown
  (19688, 19923). The event of 2014 is still there: PublicEvent 596 and 598, 6 to reach in 240 000 ms. The invaders are
  level 14 to 99, of Faction2 218. The challenges' target group, 5597, is Trench Battlefield's and holds none of them.
* **Trench Battlefield** has 15 to reach in the target group 5597: a Trench Yeti (42335 on the Dominion plug, 47121 on
  the Exile one) or an Explosive Mammodin (42385), level 41 to 61. The Start Control (42357, 47122) is a 1 s use at 5 m,
  a Turret (46530, 47124) a 3 s use at 5 m, an Explosive (46421, 47123) a rapid-tap window (Spell4 45242,
  ClientSideInteraction 856, 10 s) at 4 m. The challenges' start locations (WorldLocation2 34374, 38536) are at the
  big cannon, the Dominion one inside its base. A turret's shot is Blast (42807: 1 s, 30 m); an invader leaves with Teleport Out (45792, 1.5 s). Texts:
  437548 at the start, 437590 all turrets active, 437543 all turrets down, 437578 an explosive placed, 437727 one
  disarmed, 437570 the trench about to be overrun, 437581 overrun.
* The beacons' Creature2 rows have a `prerequisiteIdAnimState`, as other units with an icon over them do; the Start
  Controls, the Turrets and the Explosives have none, and the client shows them only the use prompt.
* The cells draw three turrets (`PRP_Turret_ImperiumMilitary_000`, the Turret unit's own model, on the Dominion plug;
  `PRP_Turret_DefianceTripod_000` on the Exile one) and two explosives.

### Super Brawl! (1132), Boxing Gym (521): two recordings of its event

The gym opened with a public event on the test server (PublicEvent 645: 15:00, twelve objectives), and the challenge came
later: its texts (687000) lie among Arcterra's. Its target group, 13008, holds the event's two last opponents, Gorganus Rex
(65163) and Golrath the Unforgettable (65149). No recording of the challenge itself was found. Run A is
https://www.youtube.com/watch?v=BfLi7E_T30g, run B https://www.youtube.com/watch?v=fUmGvAravgM; a tour of the gym is
https://www.youtube.com/watch?v=MFS-a5UNBf4.

| Round | Run A | Run B |
|---|---|---|
| 1 | Big Boss Badpaddles | The Mindquaker |
| 2 | Jabbit Punch | Mistress Crucifex |
| 3 | Razorella | Razorella |
| 4 | Swordsister Mercy | Elda and Rudo |
| 5 | Jabbit Punch | Jabbit Punch |
| 6 | Deathbringer Hope | Deathbringer Hope |
| 7 | The Heartbreaker and Jabbit Punch | The Heartbreaker and Jabbit Punch |
| 8 | Razorella and Mistress Crucifex | Jabbit Punch and Mistress Crucifex |
| 9 | Razorella and Badpaddles | Razorella and Badpaddles |
| 10 | Mercy and The Heartbreaker | Mercy and Badpaddles |
| 11 | Razorella, Elda and Rudo | Razorella, Elda and Rudo |
| 12 | Golrath the Unforgettable | Gorganus Rex |

* The clock starts at 15:00 and the first round when the player gets into the ring. The next round comes 3 to 6 s after
  the last knock-out. Run A was won with 9:55 left, run B with about 9:40.
* The opponents arrive in a beam of green light. P.A.P.P.I. announces each round in a communicator box and praises a
  knock-out now and then ("Ya got potential, kid!").
* The Health Powerup is the letters "HP", some 1.2 m high, floating over the head of the player who walks under them,
  their middle about 2 m above the floor (run A, 2:58 to 3:02).
* The archived pages also list Broxx Spinesnapper, Freebot SMASH! and Murghderer, whom neither run shows.
* The patch notes of 2015-09-29 say that the gym's plug was "revamped", without a detail.

### Climbing the Pyre (1116), Ice-Shaper's Prize (1135) and Squirg Run (1136): the client tables

* **Climbing the Pyre** (Shade's Pyre, 527) has no target and no count, as Top of the World. One player's account is known
  (the official forum's "Focus Test: Shade's Eve", 2015-08-27, archived): it is a jumping course up the pyre, the first
  jumps are close to its base, and the Garbage Dump's challenge on the next plot started by itself and ended it. The pyre is
  about 78 m high, with ledges 1 to 2.5 m apart all the way and a skeleton on its top.
* **Ice-Shaper's Prize** (Ice-Shaper's Lair, 551) has 15 to reach. Ice-Shaper (73005), Ice-Shaper's Squall (73006, the
  cyclone) and Ice-Shaper's Prize (73007, the snow) are its units. Summon Snow (83904, 1.5 s) takes two targets at random
  within 60 m; Snow Melt (83920) shrinks a formation to a fifth in 7 s, after half a second; Snow Blast (83902) throws a
  player 20 to 35 m away from the cyclone, up an arc of 55 m, and for 5 s a fall does no harm. The three pinnacles are about
  46 m (north), 37 m (south-west) and 22 m (south-east) high.
* **Squirg Run** (Zombie Playground, 560) has no count. The Shady Skull (75266) starts it. Zombies are weak to fire (75247),
  water (75263), lightning (75264) or acid (75265). Four auras (87320 to 87323) last 30 s, reach 3 m, and take each other's
  place; four invisible units (75289 to 75292) show each aura's globe. The cell draws a machine and a light for each element,
  one to a corner. A hazard (75246) blinds whoever is within 5 m and takes the element away (87325, which has no duration).
  87368 takes everyone out of the arena to the residence's landing pad (WorldLocation2 17419). The hint (759913) says that
  the stations help to clear the zombies. The Zombie Playground Roof (75288), a force field, is a unit of the plug too.

### Other recordings

Frames of these public recordings were read one to six times a second around each event. Times are video times.

| Challenge | Recording | Start | Clock, goal | What counts |
|---|---|---|---|---|
| When Cubigs Fly (990) | NERF HOUSING!, 2014-08-05, https://www.youtube.com/watch?v=dU24UPi9FA0 | Use the Cubig Feeder (45419) and pass its prompt "Click the key at the precise times" (two F marks per sweep, six presses) | 1:39, 25 | Touching Cubigs in the air while bouncing off the Bigpig by the feeder; most +1, three +3 (the Golden Cubig, 50295, inferred). Complete with 0:35 left. |
| That's the Spirit! (636) | NERF HOUSING!, 2014-08-12, https://www.youtube.com/watch?v=NpK5tG5wovs | Use the Spirit Zapper (37881) by the pit; banner "Use the Spirit Zapper to drag Spirits into active Spirit Trappers... for Science!" | 3:00, 20 | A Spirit of the Darned dragged by a 6 s "Spirit Zapper" channel, the player walking, into a glowing Spirit Trapper; the trapper then goes dark ("You cannot do that yet"). |
| Heart and Souls (742) | NERF HOUSING!, 2014-08-06, https://www.youtube.com/watch?v=rDHjOxNnYDQ (interface hidden); Watch WildStar, 2014-06-16, https://www.youtube.com/watch?v=lTtF3aFp36I; MoebiusGaming, 2014-06-19, https://www.youtube.com/watch?v=2zxm1r4E-Tw; SelvonPlays, 2014-05-06, https://www.youtube.com/watch?v=SFJ4SsSf_Mk; Socially Awkward, 2014-06-23, https://www.youtube.com/watch?v=dm-EUF4kzQA; ZaFrostPet, 2014-07-28, https://www.youtube.com/watch?v=uu4_RdR7NOs | Use the crypt ("Call To The Spirits!", "Calling the Spirits" about 2 s); the Datachron: "Wake a restless soul from their gravestone and help them find their lost possessions so they can cross over to the afterlife!" | 5:00, 8 | A gravestone's use ("Waking Restless Spirits", about 2 s) raises a ghost at it, 1 to 1.5 s later, asking for one item: the Restless Girl her plushie, the Boy his bones, the Aurin her letter, the Cassian his pistols; never the same kind twice in a row; it follows the player. The gravestones glow while one can be woken. Digging the orange patches ("Loosely Packed Dirt", "Rapidly tap key") turns up an item floating over the patch, or a hostile Lost Draken or Lost Granok (one race a run, level 6); a wrong item gets a refusal, the right one or the hostile's death the thanks, +1. The spirit then stands in a gold sphere for 6 to 7 s. Eight thanks in 2:31 to 3:02. |
| Grounding the Storm (743) | NERF HOUSING!, 2014-07-14, https://www.youtube.com/watch?v=osghgJl9pi8 | Use the Electrostatic Container (42307, "Discharge Electrostatic Container") | 2:00, no count | Hint: "The container will overload upon receiving 6 consecutive lightning strikes." Red wedge telegraphs precede each strike; a discharge opens a "Rapidly tap key" prompt. The first attempt failed after 23 s ("You failed to protect the Electrostatic Container!", the player thrown off the platform, Retry); the second completed at 0:00. |
| Cracking the Code (632) | NERF HOUSING!, 2014-07-12, https://www.youtube.com/watch?v=SIztgg0o1S8 | Not seen | 1:40, 20 | A hint box names one of four objects at a time, never the same twice: the Decryption Machine (37741, a memory panel, "Memorize and repeat the pattern shown.", +3), the Curious Power Module (37742, a two-mark timing bar, +2), the Eldan Fragments (37740, "Press and hold key", +1), the Ancient Eldan Statue (37743, "Rapidly tap key", +1). |
| Rider on the Storm (631) | Watch WildStar, 2014-06-16, https://www.youtube.com/watch?v=qLDiqZi7sx8 | Walk into the foot of the tornado on foot (mounted, it only lifted the player briefly) | 1:00 (inferred), 18 | Crystals touched in the air, no key; the player can fall back into the funnel and be lifted again. Complete with about 0:15 left. On cooldown the tornado still lifts the player. |
| Ice Anomalies (747) | ZaFrostPet, 2014-06-30, https://www.youtube.com/watch?v=5H5yGgSwv_Y | Use the Anomaly Scanner (42370, "Scanning") | 1:00 (inferred), 10 | Small white lights (Ice Anomaly, 42327) appear one at a time over the ice; running into one bursts it. Stepping off the ice turned the tracker into a red 10 s countdown. |
| Shiny Vind Chase (740) | ZaFrostPet, 2014-06-30, https://www.youtube.com/watch?v=N8713RV_bZI, and NERF HOUSING!, 2014-07-26, https://www.youtube.com/watch?v=upEZfzBTcio | Use the Celebratory Incense (42280, "Inhaling"), which puts Disorient on the player; hint "Inhaling the festive incense reveals the presence of shiny vind and makes you feel disoriented and light-headed." | 1:15 (inferred), 15 | Shiny Vind (42278) scattered over the party grounds, at and above the ground; touching one gathers it. |
| Steamglider Flurry (989) | NERF HOUSING!, 2014-07-21, https://www.youtube.com/watch?v=WhhWBydbf00; Ricardo Moreno, 2014-06-23, https://www.youtube.com/watch?v=n03Rl-7Xt8g; ZaFrostPet, 2014-06-30, https://www.youtube.com/watch?v=Ykx7O7_QlSk and https://www.youtube.com/watch?v=ypaC5jsWmbk; Socially Awkward, 2014-06-23, https://www.youtube.com/watch?v=XSFr04QWbmY | A glowing pad at the tower's foot takes the player to the platform about 1 s after they step on it, with no cast; a Rocket Launcher on the platform's rim ("Equipping Rocket Launcher", 1 to 1.5 s) starts it and puts the launcher on the player's shoulder | 3:00, 40 in 2014 | Ivory Gliders in loose packs all round the tower, above and below the platform, shot with "Rocket Barrage" (about 1.5 s) at the selected glider from a button under the tracker's count; its splash counts several at once. Cerulean Gliders, larger, come about 45 s into the run, fight the player beside the platform and count one. The end takes the launcher back; the gliders stay. |
| Medic! (1073) | ZaFrostPet, 2014-07-07, https://www.youtube.com/watch?v=uLJJd3rLL8w; Wildstar Guilds, 2014-06-28, https://www.youtube.com/watch?v=5K8TBu9XcFQ; NERF HOUSING!, 2014-07-12, https://www.youtube.com/watch?v=dN_mDmGuYi8; MoebiusGaming, 2014-06-16, https://www.youtube.com/watch?v=riCsIT0bX3I; an overview: ZaFrostPet, 2014-07-07, https://www.youtube.com/watch?v=X7atSZ5L7Is | The first treatment ("Talk to ... Wounded Patient") | 1:40, 20 | Each treatment +1, whatever the patient. Patients lie on the five beds before the start, talk, and come back to an emptied bed 1 to 4 s later (once about 30 s); a treated one stands up, thanks the player and fades away 1 to 5 s later; an untreated Critically Wounded Patient says "I can't..." and fades away 24 s after it came. An add-on in two runs printed the minigames: about seven taps; two marks at 25 and 75 of 100, a window of 12, two swings. |
| Intercept the Ikthians (745) | Wildstar Academy, 2014-08-22, https://www.youtube.com/watch?v=LsEXp047m4Q; ZaFrostPet, 2014-06-27, https://www.youtube.com/watch?v=WuimjNh_B9g; Stumbleina, 2014-06-28, https://www.youtube.com/watch?v=QRuUS29r4E4 (narrated); Socially Awkward, 2014-06-23, https://www.youtube.com/watch?v=XZw4D7tTKhU | Being in a beam (one run began under a beam forming over the player and an animal) | 1:30, 15 | A released animal +1. Saucers over the pen, three to six at once, each beaming an animal up slowly; the player jumps through the beam at the animal, with a large white flash; a Jabbit is released by one break, a Cubig by two, a Roan by three ("stand on top of the animal and jump vertically when I see the beam of light appear"). 15 in 64 to 74 s. |
| Dump Diving (739) | Socially Awkward, 2014-06-23, https://www.youtube.com/watch?v=EHPiBMeXbWU; ZaFrostPet, 2014-06-30, https://www.youtube.com/watch?v=9dVmcYGi5aw; NERF HOUSING!, 2014-07-27, https://www.youtube.com/watch?v=sxfpnrWXzpg (narrated); a tour: ZaFrostPet, 2014-06-30, https://www.youtube.com/watch?v=HlvTb-bKZmQ | The first dive ("Enter The Pile!"); the clock appears as its minigame opens | 4:10, 50 | The player climbs the mound, enters a pile, passes "Click the key at the precise times" and is thrown out, slimed, onto the grass at the mound's foot, the same spot for every dive from one pile, next to a Slime Covered Treasure; killing it counts: Massive (the chimney's top) +10, Large (the upper piles) +7, Small (the foot) +1. 21 dives, no failure. |
| Evasive Maneuvers (974) | ZaFrostPet, 2014-07-28, https://www.youtube.com/watch?v=vHkNZORrabw; NERF HOUSING!, 2014-07-13, https://www.youtube.com/watch?v=5UbuACA9x94 (narrated); Kelzam, 2014-12-11, https://www.youtube.com/watch?v=AOHOVccGseA; Mornie, recorded 2014-07-30, https://www.youtube.com/watch?v=N0ng_G0hqaY; Hydra Vaskas, 2014-06-15, https://www.youtube.com/watch?v=-lYjW0kD9DE | The console's use; "Training Sequence initialized. Please proceed to the central platform to begin.", then "... in 10 seconds" and "... in 5 seconds" | 3:20, 6 hits fail it in 2014 | The same hazards in the same order and on the same seconds in every run: plasma under the player, a turning burning cross, a half cross with plasma, gas over the octagon, lightning bars over the end squares (discharges 48 to 76 s after the start), gas over the end squares, random circles, prism lasers, random circles, six orbs spiralling out and back, plasma, random circles; "Complete!" with 10 s left; each hit "You've been hit!". The grav lift throws the player up onto the platform. |
| Eggbeater (681) | ZaFrostPet, 2014-07-07, https://www.youtube.com/watch?v=6OsHS19R4Ac; Stumbleina, 2014-06-22, https://www.youtube.com/watch?v=lcCdzmchJis (narrated); NERF HOUSING!, 2014-07-23, https://www.youtube.com/watch?v=d10VPLElvtA; Socially Awkward, 2014-06-23, https://www.youtube.com/watch?v=-QcL7qEHJOY | The first Spider Egg broken (the tracker appears at 1/15), or Start in the Codex | 5:00, 15 | Anachronondax (level 6, 1.3k health) waits at the far end of the path and fights with Pinch, Slice and Venomous Mandible (2 s, about every 13 s); while she fights she lays eggs at her feet with no cast: Spider Eggs (one hit, +1) and neutral Tainted Spider Eggs, which count nothing. Her Venomous Mandible broke a Tainted egg and Anachronondax's Brood came out; another left Squished Spider Entrails, which snared the player. She fights on after completion. 15 eggs in 2:24 to 3:32. |
| Top of the World (753) | Stumbleina, 2014-06-21, https://www.youtube.com/watch?v=MvYhD3p_NAI; https://www.youtube.com/watch?v=c0q1pIr_2PQ; ZaFrostPet, https://www.youtube.com/watch?v=08xcZn-64XM | "Talk to Plushie", at the foot of the rocks at the north end | 1:20, no count | The player, lit by a blue glow, jumps up the rocks in high, slow leaps to the plushie on the summit; "Complete!" there with 0:06 left. Out of time: "You have run out of time to complete this challenge." |
| Stomping Grounds (988) | https://www.youtube.com/watch?v=wg1PnfMdeTQ | Stepping on the first fire (the tracker appears at 2:59 and 1/25) | 3:00, 25 | Fires on the grass at the lava's edges, by logs, stumps and bushes: a player who steps on one puts it out, +1. The Crazed Fire Elemental over the lava lights them again and speaks ("The flames will ravage this land!", "Be cleansed in eternal fire!"). Primal Blazes attack from the second fire on, about one every 9 s, and count nothing. 8 fires at 2:29, 17 at 1:52, 24 at 1:16. |
| Give 'Em the Boot (1096) | ZaFrostPet, 2014-07-10, https://www.youtube.com/watch?v=quS5GF0TAUI | Use the Box of Sweet Kicks beside the maw | 2:45, 6 in 2014 | Four banners, about a second apart: "Kick the corrupted jabbits into the maw!", "You know you want to...", "...but not the normal jabbits.", "That would be mean." A bar with three kicks. Six waves, each +1, with the banners "Kick the corrupted jabbits into the maw!", "Kick the chasing jabbits into the maw!" and "Kick all 12 corrupted jabbits into the maw!" twice in turn. |
| Tower Defender (971) | https://www.youtube.com/watch?v=_PpvJmkbHUY; https://www.youtube.com/watch?v=MB_pkF-I9nw | Use the Book of Elements by the southern forge | 4:15 (4:14 on the first frame), 5 | Osun walk from three portals, one to the north-west and two to the east, up the foundry's ramps. The count rises by the clock, the same in both runs: 1/5 with 3:24 left, 2/5 with 2:39, 3/5 with 1:54, 4/5 with 1:09, "Complete!" at 0:00. "Warning: the Osun are escaping!" three times in the first run, which completed. Acolytes and Warhounds first, Hammerlords from about 2:48 left. Some towers' damage is lower than this client's (a Flame Tower about 4% of an Acolyte). |
| Making It Snow (1119) | https://www.youtube.com/watch?v=TelxURzP04k | Pick up the Ice Crystal Translocator by a fir | 2:45, 3 | Snow vacuumed from piles in groups, blown at one ball in the middle, which grows to about 3 m in radius; the Detonator, by the same fir, explodes it, +1, and more snow falls after each. The three in 54, 64 and 43 s. Red snowblowers walk about. |
| Blasted Landscape Onslaught! (987; 985) | https://www.youtube.com/watch?v=IkxpF_gFRaQ (a Dominion player); https://www.youtube.com/watch?v=u2x1Li9m-UQ (an Exile one) | Use the beacon of the own faction by the ruin's north wall | 4:00, 6 | Waves: each counts when all of it is dead. The first comes 8 s after the start, the next 7 to 9 s after a wave ends. The invaders arrive in blue beams about the player, level 14 with level 50 players: a Sergeant or a Commander with one or two soldiers, then a Warbot of the player's own faction. |

A recording titled as a challenge of the Strain Maw shows no run, only the Maw (62586) dealing periodic damage, "Touch of
the Maw", to a player standing on it. No recording was found for the two
Trench Battlefields, Climbing the Pyre, Ice-Shaper's Prize or Squirg Run, by the challenge's, the plug's or the season's name
in English, German, French and Spanish. Super Brawl! is recorded as the public event the gym had before (above).

Common to the recordings: the challenge tracker shows the clock and the count ("-/-" when there is none); a run ends
"Complete!" with "Loot Rewards" and "On Cooldown", or "Failed!" with a reason and "Retry"; the Codex lists the
unclaimed reward with a countdown of about 30 minutes; the plug's scenery keeps working while the challenge is on
cooldown.

## Player descriptions of the others (Jabbithole comments, archived)

| Challenge | Plug | Time | What the players wrote |
|---|---|---|---|
| When Cubigs Fly (990) | Cubig Feeder (141) | 1:39 | Activate the glowing Cubig Feeder by pressing F at the right moment six times; a large bouncing Bigpig spawns; touching it launches the player among floating spinning Cubigs in four tiers, a Golden Cubig at the top; each Cubig 1 point, the Golden one 3. |
| Medic! (1073) | Medical Station (181) | 1:40, 1:55 from Drop 3 | Lightly and Seriously Wounded Patients: tap F rapidly; Critically Wounded: hit F at the precise time; five beds; the patients respawn. |
| Dump Diving (739) | Garbage Dump (345) | 3:49 | Usable objects on the pile give an F-timing interaction; success throws the player back and a Slime Covered Treasure spawns at the player's feet (bigger the higher the object: 10 treasures at the chimney on top, 2 at the pipe at the bottom); kill it and loot the treasures; a failure spawns a Stinky Canimid that drops treasures too. |
| Heart and Souls (742) | Spooky Graveyard (348) | 4:59 | Use the main glowing tombstone; the lesser tombstones become usable; each brings a spirit asking for an item; tap the Loosely Packed Dirt to reveal items until its item appears, or a Lost Draken spawns whose kill gives the item. |
| Intercept the Ikthians (745) | Flying Saucer (357) | 1:30 | Roans, Cubigs and Jabbits keep appearing; Ikthian ships beam them up; jump through the beam above an animal: a Jabbit takes one interception, a Cubig two, a Roan three; the player must be in the air; mounts allowed. |
| Eggbeater (681) | The Webbed Wood (271) | | Anachronondax lays Tainted Eggs (they do not count and spawn an enemy) and Spider Eggs (they count); she must not die first; she can be kited across the plot. |
| Grounding the Storm (743) | Weather Control Station (349) | 2:00 | Use the central pillar (the Electrostatic Container) before it is struck six times: a press-and-hold interaction; otherwise the player is knocked off. |
| Evasive Maneuvers (974) | Protostar Hazard Training Course (375) | | Hostile telegraphs in a rectangle with two small squares at its ends; six hits or more fail it (launch; the client's count is now 7). |
| Steamglider Flurry (989) | Anti-Air Defense Tower (193) | | A rocket launcher aimed by its telegraph; the large gliders take seven or eight rockets (launch; the client's count is now 30, it was 40). |

The other challenges have only their objective text in these sources.

## What the server does

The rules and numbers are in docs/design/designed-values.md, Housing.

* A housing challenge belongs to its plug (the link above) and its area is the plot the plug stands on
  (`Housing.PlugChallenges`, `Zone.HousingPlugs`). It is unlocked when the player walks onto that plot, starts
  there, and fails 10 s after the player leaves it. Entering a residence unlocks none of them. A challenge with
  no plug is unlocked nowhere.
* The plug's units are spawned on the plot when the plug is finished, and removed with it. Their offsets from the
  plug cell's centre are read from the plug's scenery and the recordings.
* The challenges below are played as the recordings show, and where there is none, as the client tables let one infer.
  Every challenge that belongs to a plug has its units.
* Gold Grab and This Ain't No Bathtub Hooch!: as the recordings show (designed-values.md).
* Rider on the Storm: a player who walks into the funnel's foot is cast Dust Devil Swoop, and the client's own
  launch throws the player about 80 m up, over the 48.6 m funnel. The player steers down in low gravity past
  24 crystals around the funnel's upper half. A crystal counts when the player touches its model, also between
  two position updates. The first crystal touched starts the challenge, and each counts one. A taken crystal
  leaves the taker's sight for 30 s and plays the glow and sound of Algoroc's Loftite crystals for them.
* Grounding the Storm: the container's use starts it; lightning strikes the platform every 4 s; a discharge resets
  the container's count, the sixth strike in a row fails the challenge and throws the player off, and surviving
  completes it. A player on the plot has the Weatherman Utility Boost to climb the station.
* When Cubigs Fly: the feeder's prompt, passed, starts the challenge, and the Bigpig comes to its spawn point 7 m
  west of the feeder. A player who touches the Bigpig is cast Cubig Bounce, and the client's own launch throws the
  player about 41 m up, past four tiers of four Flying Cubigs over the Bigpig (9 to 33 m up), toward the Golden
  Cubig above them (45 m), which only a Cubig's bounce reaches. A Cubig touched counts one (the Golden Cubig
  three), bounces the player on with Flying Cubig Bounce and leaves that player's sight for 10 s. The Bigpig goes
  when no player on the plot runs the challenge.
* Ice Anomalies: the scanner's use starts it. An anomaly appears 1.2 m over the ice for the player who runs it, and
  only that player sees it. Running into it counts one and plays a burst of snow on the player, and the next one
  appears elsewhere on the ice, at least 8 m away. The ice is slippery (Slippery Ice) for any player on it. The
  challenge's area is the ice and the ground about the scanner, so a player who leaves the ice for the grass is
  warned and fails after 10 s, as in the recording.
* Cracking the Code: the use of the Research Desk starts it, and the Datachron names the Decryption Machine. The
  desk stands on the deck in front of the crates with books beside the machine, so a player at the machine reaches
  both. The code goes in rounds, the machine first and then the other three in a random order; the Datachron names
  the unit it waits for, said by that unit. A use counts its points (3, 2, 1, 1) only when it is that unit; a use
  out of turn counts nothing and the Datachron names the awaited unit again.
* Shiny Vind Chase: the incense's use starts it and puts its spell on the player. 22 Shiny Vind appear for that
  player alone, on the dance floor, on the grass around it and among the lantern strings, and are seen only while
  the spell is on the player; using the incense again brings it back. A vind run or jumped into with the spell on
  counts one and is gone.
* That's the Spirit!: the zapper's use starts it, puts the gun in the player's hands (in place of the player's
  weapon, and with the gathering tool not shown while it is held, so the zapper's beam is drawn) and shows the
  banner. The trappers stand lit (their model's second state); a dark one goes back to its
  first state and returns when lit again. Five
  spirits drift about the pit. A running player who selects a spirit within 17 m casts the Spirit Zapper at it
  and drags it for 6 s, the spirit following 2 m behind; brought within 3.5 m of a trapper that is not dark, it is
  taken and counts one, and the trapper is dark for 15 s. A new spirit appears in the pit 5 s later.
* Medic!: patients lie on the five beds whether anybody plays or not, and talk. A treatment passed starts the
  challenge and counts one; the patient stands up, thanks the player and is gone, and the bed takes a new patient a
  few seconds later. A patient nobody treats says its dying line and is gone; a failed minigame has it moan, and it
  can be treated again.
* Intercept the Ikthians: animals graze in the pen and saucers beam them up, whether anybody plays or not. A player
  under a beam starts the challenge; a player in the air in a beam, at the animal, breaks it with a white flash. A
  Jabbit is released by one break, a Cubig by two, a Roan by three; a released animal drops out of its beam, counts
  one for the player who broke it last, and the beam and the saucer go.
* Dump Diving: a player who comes to a pile starts the challenge, so that the client offers "Enter The Pile!". The
  pile seats the player and opens its minigame; passed, the player is thrown onto the grass at the mound's foot next
  to the pile's treasure, which counts 10, 7, 2 or 1 when killed; failed, a Stinky monster comes instead and counts
  one.
* Evasive Maneuvers: the grav lift throws a player up onto the platform. The console's use begins a 15 s countdown
  in the Datachron, with a dome over the pad; the players on the platform at the start take part. The hazards are the
  client's spells, cast on the seconds the recordings show by units of the client's tables on the pad and at the end
  squares; a cross's telegraphs turn with it. A hazard's hit is the spell's RavelSignal reaching the player (the gas,
  the prism lasers and the orbs are checked by the server); each says "You've been hit!" and counts one, the 7th
  fails the challenge, and a player still in at 190 s completes it. The area is the platform: a player who leaves it
  is warned and fails 10 s later. A player whose run has ended is taken down beside the console.
* Heart and Souls: the crypt's use starts it, the Datachron says what to do, and the gravestones can be used. A
  gravestone's use wakes one spirit, which appears at it, asks for its item and follows the player; six patches of
  dirt lie out on the plot while it is out, and the gravestones wait. A dig passed brings up a wrong item (the
  spirit turns it down), its own item, or a Lost Soul at the player's level; the item, or the Lost Soul's death,
  earns the thanks, which counts one. The spirit then stays a few seconds and goes, and the gravestones can be used
  again. A dig counts nothing by itself.
* Steamglider Flurry: the pad at the tower's foot takes a player who stands on it to the platform a second later. A
  launcher's use starts the challenge and puts the launcher on the player, with a one-button bar for Target Painting;
  the end of the run takes both back. Nine Ivory Gliders fly circles round the tower in three packs, above and below
  the platform, and one shot down is replaced a few seconds later; from 45 s two Cerulean Gliders come and attack. A
  glider shot down counts one for the player who shot it down. The gliders leave 30 s after the last run.
* Eggbeater: Anachronondax waits at the far end of the path for a player on the plot, at that player's level. While
  she fights she lays a Spider Egg or a Tainted Spider Egg at her feet every few seconds and casts Venomous Mandible
  every 13 s, whose rectangle breaks the eggs in it. The first Spider Egg a player breaks starts the challenge and
  each counts one. A Tainted egg broken gives her Brood, which attacks, or a pool of entrails that snares a player
  in it. Her death fails the runs on the plot, and she is back 30 s later.
* Top of the World: every player on the plot is under Altered Gravity. The Plushie at the foot of the rocks starts the
  challenge, the Vind Plushie at the summit completes it for a player who runs it.
* Stomping Grounds: ten fires burn on the grass beside the lava. A player who steps on one puts it out, which starts
  the challenge and counts one; the elemental lights a fire that is out again after a few seconds, with a line now and
  then. From the second fire of a run on a Primal Blaze comes at the player every 9 s, at most four at once; they go
  when nobody on the plot runs the challenge.
* Give 'Em the Boot: the box starts it, shows the four banners and gives the player the kicks and a one-button bar with
  the kick. Five Slippery Jabbits and the corrupted ones come: four Grody Peepers that wander round the maw, then
  four Grody Lickers that chase the player, then twelve of both, and round again. A corrupted jabbit kicked into the
  maw is swallowed and counts one for its kicker; a kick that hits a Slippery Jabbit kills it, and the run fails with
  the last of them. A kick counts nothing by itself. The end of the run takes the kicks, the bar and the jabbits.
* Tower Defender: the book starts it, gives the player the bar of four powers and opens the three portals. Osun walk
  up the ramps to the top, whatever hits them, slower in a Frost Tower's reach. The count rises by the run's clock and
  the run completes as its time ends, not with the last Osun: in _PpvJmkbHUY the last one dies with 0:07 left, no
  other comes, and the count stays at 4/5 until 0:00. An Osun at the top is gone with the warning banner, and the fourth fails the run.
  The end of the run takes the bar, the portals and the Osun. The Osun give no experience and no loot.
* Making It Snow: the Translocator starts it and gives the player the bar of Vacuum Snow and Blow Snow. A pile vacuumed
  up is one Snow Storage, is gone at once, and comes back 8 s later; Blow Snow uses one a second on the ball and stops with the last. The
  Detonator, offered only while the ball is full, explodes it, which counts one; another ball lies there 4 s later, and the snow falls thicker.
* Blasted Landscape Onslaught!: the beacon starts it. Six waves arrive in beams of light and attack; a wave counts when
  all of it is dead, and the next comes 8 s later. The sixth is a Warbot of the player's own faction, as recorded.
* Trench Battlefield: the Start Control starts it. Invaders walk from the north, each past one of the three turrets, into
  the trench. A yeti a player hits fights them and sets out again afterwards; at an active turret it stops and strikes it
  until it is out. A mammodin goes on whatever hits it, and blows up beside an active turret. A turret the player
  activates shoots a beam from its muzzle at the nearest invader in front of it and offers no use until it is knocked out. An explosive that is not disarmed in 20 s counts as an invader
  through, and the fifth through fails the run. Everything but the units, the goal, the lines and the places the client
  gives is a guess (docs/design/designed-values.md).
* Super Brawl!: P.A.P.P.I. starts it, and the event's twelve rounds come for a player who is in the ring, the last against
  Golrath or Gorganus Rex. The ropes throw back who touches them and leave an opponent open to more damage. A Health
  Powerup heals a hurt player and is back after a while.
* Climbing the Pyre: the first big ledge starts it and the skeleton at the top completes it.
* Ice-Shaper's Prize: Ice-Shaper summons two snow formations every 4 s while a player is on the plot. The first one a
  player gets starts the challenge and counts one. A cyclone throws a player onto the pinnacle behind them.
* Squirg Run: the Shady Skull starts it. 20 zombies come through the gates; the element a player takes at a station kills
  the zombies weak to it about the player, a hazard blinds and takes the element, and the last zombie down completes it. The
  end of a run takes the players on the plot to the landing pad.
* A plug whose unit lays out others as it loads (the Snowfield's Detonator its piles) was sometimes recorded by the wrong
  unit, and the rest stayed when the plug was replaced. The unit asked for is now the one recorded.
* A tower is the unit its spell's base names (`creature2IdPositionalAoe`: Frost 46712, Flame 46778, Lightning 46779),
  an ordinary creature whose model is the ice, the fire or the discharge the player sees, twice its size for the first
  two; the spells have no visual of their own at the point. It stands where it was aimed for the 21 s of its cast.
  A second tower of the same kind can be placed once the shared 7.5 s are over, while the first still stands: one of
  the recordings (MB_pkF-I9nw, 0:25) shows two fires on the ramps at once.
* The bars of both take the action bar's place while the challenge runs, as in the recordings of both (four powers and
  two in the middle of the bar, on keys 1 to 4). Their ActionBarSet rows (45410, 77840) have slot word 1, as 96 rows
  do: forms, suits, vehicles and carried things. The stock ActionBarFrame draws such a bar in the VehicleBar slot (0),
  for up to six buttons, and none of the 96 rows' sets has more. The server sent them in slot 1, which the stock
  ActionBarShortcut leaves to the Engineer's bots, so a player without a bot saw no bar.
* The player's weapon is not drawn while Tower Defender runs. The bar's spell (45410) has one visual, VisualEffect 6589,
  which 133 spells share: 42210 "Illium_SoldierMesshall_HideWeapons", a disarm test and many things carried by hand.
  Those that show something in its place name its model in a second visual or in a DisguiseOutfit; 45410 has neither,
  nor have the four powers, so the hands stay empty. The player in MB_pkF-I9nw has nothing in hand during the run.

## Tested in the client (2026-12-19)

* Walking onto each of four 1x1 plots (Cubig Feeder, Whirlwind, Weather Control Station, Bone Pit) unlocked its
  own challenge and no other; entering the residence unlocked none.
* Gold Grab and This Ain't No Bathtub Hooch! were played to completion, the latter in 55 of its 60 seconds.
* The Whirlwind's first version lifted the player 20 m with a server move. The player stopped below half the
  funnel's height, and crystals the player touched did not count, because the range was measured at the unit,
  4.4 m under the crystal's model, once every 250 ms. The client's own launch and the touch at the model replaced
  both.
* The second version threw the player above the funnel and let them steer through the crystals; each crystal
  taken counted once and left the player's sight. A player who played the game remembered a shard's sound, like
  that of Algoroc's Loftite crystals, when a crystal was taken. No client table gives the crystal a spell or a
  sound. Spell4VisualGroup 4484 holds the sound Play_Potent_Loftite_Aura of the Loftite crystals a player jumps
  through in Algoroc (40401 "Crystal Jump Through", 29931) and of the Weather Control Station's boost (42750); the
  player recognised it as the sound remembered. A taken crystal now plays it: 29931 cast for its visuals alone,
  with the player listed as the cast's target and no effect, since the client plays a spell's target visuals only
  on a unit its Go lists (a first try that listed nobody played nothing).

## Tested in the client (2026-12-20)

* Shiny Vind Chase played as described: the incense showed the vinds and each vind touched counted.
* Cracking the Code could not be started at first: none of its four units offered a use before the start. With
  the Research Desk as the start it played; the desk's first place, 11.5 m from the machine, cost time, and it now
  stands by the machine.
* That's the Spirit! played; the player's sword stayed in hand until the zapper's DisguiseOutfit was read for its
  weapon, and the trappers did not look lit in their first state. The zapper's beam was not drawn while the
  character had a gathering tool equipped (a Laser Chainsaw), and was drawn once the tool was taken off: the beam
  starts from the WeaponTool slot. The tool is now not shown while the zapper is held.
* Medic!, Intercept the Ikthians and Evasive Maneuvers played as described; Evasive Maneuvers was completed.
* Dump Diving: the piles offered "Enter The Pile!" once the challenge ran, and each minigame passed threw the player
  out beside the pile's treasure; killing it counted. The treasure, a flat slime model, is hard to see in the tall
  grass at the mound's foot; its selection ring and nameplate show where it is. A failed minigame was not tried.

## Tested in the client (2026-12-22)

* Top of the World was completed: the Plushie at the foot started it, the rocks can be climbed without the Loftite
  Platforms, and the Vind Plushie at the summit offered its use and completed the challenge 42 s after the start.
* Stomping Grounds: the first fire stepped on started it, fires went out as they were stepped on (11 in 41 s, one of
  them lit again by the elemental and put out twice). The goal was not reached: the test character, poorly equipped,
  died to the Primal Blazes.
* Give 'Em the Boot: the box gave the kick's bar and its button kicked; jabbits kicked into the maw were swallowed and
  the second wave came after the first. A run in which every Slippery Jabbit was kicked ended. The last wave and the
  goal were not reached.
* Tower Defender was completed: the book gave the bar of four powers, the portals opened, the count stood at 4/5 until
  the clock ran out and the run completed then. The towers were seen once their units were ordinary creatures, and the
  player's sword was not drawn during the run.
* Making It Snow was completed: the device gave its bar, the piles shrank and were gone, the ball grew with each breath
  blown at it, and the Detonator exploded it three times. In the first runs the ball was drawn smaller with each breath
  (9 stacks of 10 on the server) and the piles grew back between two pulses. Each new stack of a size (Spell4Effects 18)
  takes the place of the last cast, and the client took the size of all its stacks off for a size it drew once. A
  stacked size is now set back to one stack before its cast is removed, and the challenge sends the ball's and the
  piles' size itself.
* Blasted Landscape Onslaught! (985) was completed by an Exile: one beacon was shown, the invaders came in beams of
  light, and the sixth wave completed it 1:06 after the start. The Dominion beacon's run (987) was not tried.
* Trench Battlefield was played on both plugs, for up to a minute and a half at a time: the Start Control starts it, the
  turrets can be reached, activated and shoot, yetis strike them, and an Explosive can be disarmed. No run was played to
  its end, won or lost. The Dominion Start Control first stood at its start location and was half inside the cannon's
  base; it is now in front of it.

## Tested in the client (2026-12-23)

* Super Brawl! was completed in about two minutes. The Health Powerup's letters were half in the floor at first; they
  now float over the player's head, as recorded.
* Climbing the Pyre: the first big ledge started it, and the run failed when the player had been off the plot for 10 s. The
  top was not reached in the client, so the completion there is covered by a test only.
* Ice-Shaper's Prize was completed 69 s after the start, with the cyclones.
* Squirg Run was completed, and the player taken to the landing pad. In its first version nothing showed where the elements are, and a player who had stepped in a hazard
  stayed blind; the globes at the stations and the sight that comes back outside the circle are the answer to both.
* The Shade's Pyre in place of the Protostar Snowfield left the snow piles and the Snowblowers on the plot; they now go.
* Two players on one plot were not tried.

## Known differences and open questions

* The four explosions of a Gold Grab pulse go off together: the server does not yet apply a ProxyRandomExclusive
  row's `delayTime` (0, 300, 600 and 900 ms), which spreads them over the second in the client data.
* The unit offsets are read from the scenery and checked in the client for the Detonator, the vat, the Spigot and
  the Collection Bucket. The Still stands at the fireplace's door; the Oven and the Pressure Gauge stand on the
  tanks on its left and right as the recording shows them (0:45, 0:48), with east +x and north -z (the client's
  WorldZones named East, West, North and South lie that way); at 0:48 the selected Oven's ring lies at its tank's
  foot on the deck, so the units stand on the deck. In the recording the player points the mouse at a
  tank or the door (the cursor becomes the cog) to use it. The use key acts on the selected unit while it is in
  reach, and the Oven's and the Gauge's uses reach 10 m (the Still's 3 m, Spell4 41309), so a player who used the
  Oven and then presses the key at the door uses the Oven again; a test in the client showed exactly that. A
  use out of turn counts nothing and has the Datachron say the awaited step again. The still, the oven and the gauge
  are invisible units in the client data (InvisibleMan), so they show only the cog and the selection ring, no
  outline, as in the recording.
* The recording shows each Datachron line in a box on screen as well as in the chat. What drew the box is not
  known; here the lines are in the chat, with the unit to use as the line's unit.
* An unlocked challenge only enters the client's challenge log: the client shows no alert for it, and its tracker
  lists a housing challenge only while it runs (the Gold Grab recording lists none before the Detonator is used).
* The Moonshiner Cabin is drawn only at facing 2 (world 1906). Its other facings name world 1700, whose cell in
  `HousingPlugs00` holds only an under-construction sign and a build animation, so the server places its units at
  facing 2 only.
* The Detonator's activation has prerequisite 9670 (type 149, "State" in the semantic registry, equal to 0),
  which the server does not evaluate; the client offers its F key on our server all the same.
* What Gold Grab's explosions do to a player (damage and a 1.5 s crowd control in the client data) is not yet
  checked against the recording's numbers.
* Dust Devil Swoop's low gravity lasts 7 s, after which the launched player falls at the normal rate; in the
  recording the player hangs in the air for 20 s and more. Whether a mounted player is launched the same
  as one on foot is not checked (in the recording, only briefly, and dismounted). The crystals' places and
  number, whether they came back during a run, and the sound a taken one made in retail, are not known.
* Grounding the Storm's strikes are 3 m circles around eight points of the platform, where the recording shows
  red wedges of its floor. The "You cannot do that yet" seen at a second discharge (a cooldown, inference) is not
  built. Whether a strike can hit the player, and what the recording's 9640 over the thrown player was, are not
  known; here the strikes hurt players in their circles, as their spell does, and the throw does no damage.
* The Bigpig's spawn point, the Cubigs' places and number, and the time a taken Cubig stays away are guesses.
  Whether the Bigpig moved (a player wrote of "a large bouncing Bigpig"), whether it knocked players back (Bigpig
  Knockback, 44551), and whether a taken Cubig died for every player (Flying Cubig Death, 46286) are not known. Here
  the Bigpig lies still, knocks nobody back and bounces any player who touches it, and a taken Cubig stays for the
  other players.
* The ice is described by 22 discs that cover 96% of its terrain layer and 40 m2 of the bank beside it. Where the
  anomalies appeared is not known beyond "over the ice"; here they appear at the discs' centres, at random, at
  least 8 m from the last. The snow burst is borrowed from the Halon Ring's Ice Anomaly Blast. Slippery Ice applies
  to any player on the ice, running the challenge or not; no table says when retail applied it.
* What started Cracking the Code is not seen in the recording (the interface returns with the machine's window open
  and the challenge running, the clock still at its full 1:40); here the Research Desk starts it, as its
  prerequisite says, and it stands within reach of the machine for that reason; its spot is a guess. The rounds (the
  machine first) fit the recorded order but are a rule of ours; what a failed interaction or a unit used out of turn
  did in retail is not known. The units stand on the tops of their props' collision meshes, not yet checked in the
  client.
* The Shiny Vind's places and number are guesses; whether a vind moved, came back during a run, or was seen
  without the incense's spell is not known. The incense's phase change is not built (the server has no phases):
  here the vinds are shown and hidden with the spell instead. How high the incense's jump reaches in the client
  (the high vinds are 4.5 to 5.5 m up) is not yet checked.
* That's the Spirit!'s ability button is not shown, since the shortcut that names a challenge's ability was
  withdrawn; selecting a spirit zaps it instead. A dark trapper shows its model's first state and a lit one its
  second; that the second is the lit dish is a guess, since a trapper left in its first state did not look lit in
  the client (2026-12-20). "You cannot do that yet" is not shown at a dark one. The trappers' places, the spirits'
  number, the dark time and the respawn are guesses. The banner is an Urgent story panel; that retail used the same
  window is an inference from its look.
* Medic!'s clock is 1:55: the recordings of 2014 show 1:40, and a player wrote that Drop 3 made it 1:55. What a
  failed minigame did, how long the lighter patients lived untreated, and how often each kind came are not known.
  The patients' prerequisite (26097) reads as "not on cooldown", which would keep a player from treating while the
  challenge is on cooldown; the recordings of 2014 show treatments after a completion. To be checked in the client.
* Intercept the Ikthians: the animals' places and number, how many saucers come at once and how often, and the
  saucers' height are read from the recordings, not from a source. Whether a mounted player could break a beam (a
  player wrote that mounts were allowed) is not checked.
* Dump Diving: the piles' places on the mound and the landing spots are guesses after the recordings. No recording
  shows the normal treasure (2, as a player wrote) or a failure (a Stinky monster, as a player wrote; its count of
  one is ours). Its piles carry a prerequisite of a type the server does not evaluate (83); the client offers the
  pile's use on our server all the same (2026-12-20).
* Evasive Maneuvers: the recordings of 2014 fail it at 6 hits ("Get hit by fewer than 6 hazards", 0/6); this client
  says 7, and 7 is used. Where the console and the grav lift stood is not known beyond "under the platform's edge".
  What the gas, the prism lasers and the orbs hurt, and how often they hit, are ours. The random circles fall at
  random in our runs; whether retail's were fixed is not known.
* Heart and Souls: which grave prop stands for which gravestone, the patches' places and number, how long an item
  floats and when the spirit goes are guesses after the recordings. The recordings name three gravestones (Imposing,
  Plain, Opulent) and show a fourth, unnamed; the Grimy one stands for it, and the client's Granok and Draken
  gravestones are not placed. The spirit's gold sphere is not shown: the spirit stands still and goes. The Lost Souls
  were of level 6 against players of level 19 to 50 and much harder against the latter; here they come at the
  player's level. Their rows' attacks are melee; the recordings show them shoot ("Plasma Shot", "Blast Shot"). That
  a second gravestone wakes no one while a spirit is out is inferred: no recording tries it.
* Steamglider Flurry: this client asks for 30 gliders and makes Target Painting a cone of rockets; the recordings of
  2014 ask for 40 and show one rocket at the selected glider, and the client is followed. Retail cast the ability
  from a button under the tracker's count; that button needs a shortcut this server does not send (it raised errors
  in the client's map and path windows), so the launcher's aura shows the client's one-button bar of Target Painting
  (ActionBarShortcutSet 448) instead. The packs' circles, heights and speed, the respawns, the Cerulean Gliders'
  number and the pad's reach are guesses. The Tornado (49756) is not placed: no source shows what it did.
* Eggbeater: her spot, her level (the recordings show level 6 against level 50 players, with her health scaled), her
  respawn, the egg kinds' shares, the Tainted egg's and the pool's lifetimes and the pool's reach are guesses. That
  her death fails the challenge comes from a player's comment; no recording shows it. A Spider Egg left alone never
  hatches here; no recording shows one left alone.
* Top of the World: where the six Loftite Platforms stood and what they did is not known; they are not placed. That
  Altered Gravity is on everyone on the plot, not only on a player who runs the challenge, is ours.
* Stomping Grounds: the fires' places, how long one stays out, how often the elemental lights one and speaks, and how
  many Primal Blazes come at once are guesses after the recording.
* Give 'Em the Boot: the recording of 2014 counts six waves and shows three kicks (Kickin' It, Give 'Em the Boot, Runt
  Punt); this client has one kick and a goal of 20 with the objective of kicking corrupted jabbits, and the client is
  followed: each jabbit counts. The waves' sizes (but the last one's 12), the jabbits' places, paces and pause, the five
  Slippery Jabbits and the failure when all are dead (from the objective) are ours. The bar's button is drawn as
  "Cosmic Kick", the kick of the client's set it borrows, and its cooldown sweep may not match. The Maw's channel, which
  would hurt a player in the pit ("Touch of the Maw"), is not cast.
* Tower Defender: how many Osun may escape is not known: a recorded run completed with three warnings, and the fourth
  fails it here. The make-up of the waves, except the last one's groups from 0:50 left on, and the portals'
  exact places are guesses after the recordings. The recordings of 2014 show less damage from some towers than this client's tables give, and the
  tables are followed. Whether the Osun gave experience is not seen.
* Making It Snow: the piles' number, places and return, the ball's place and the message that kept the Detonator from
  being offered are guesses. In TelxURzP04k its use appears between 1:08.5 and 1:08.8, in an unchanged view, as the
  ball takes its last breath of snow; here the Detonator is shown in use until then. The client grows the ball by Inflate's own effect; that ten stacks draw it as large as the
  recording shows is to be checked in the client.
* Blasted Landscape Onslaught!: the client has Invisible Spawn Points for the invaders, whose places are not known; the
  three spots here are ours.
* Trench Battlefield: no recording was found, so its clock, its pace, the invaders' ways, what knocks a turret out, what
  an explosive left alone does and when the trench is overrun are guesses. How an active turret looked is not
  known. The guns are scenery of the cell and do not turn to their target; a unit drawn as the gun over them showed twice
  in the client, and one bound to the prop was not drawn at all. The Start Control shows no icon over it, as its client row asks for none.
* Super Brawl!: the recordings are of the event, and what the challenge changed, if anything, is not known. The spots, the
  powerup's place and return and the rounds of the three opponents neither run shows are guesses.
* Climbing the Pyre: how it started, its clock, where it ended and whether the fires hurt are not known.
* Ice-Shaper's Prize: its clock, its start, how often snow came and where, and where the cyclones stood are not known. New snow
  can form where a player stands, and counts.
* Squirg Run: how many zombies came and how, its clock, when the way out was taken, where the hazards were, and whether an
  element killed the zombies of its own kind by nearness are not known. The Zombie Playground Roof (75288) is not placed: its
  height and tilt are not known.
* With more than one player on a plot, every housing challenge here is shared: the units are the plot's, not a
  player's, and a failure by the units (the last Slippery Jabbit, Anachronondax's death, the fourth Osun) is every
  run's on the plot. No recording read for this note shows two players running one together; it is a guess.

## Sources

* Jabbithole (archived copies): the challenge pages of 20 of the 27 and the plug pages of 25 plugs.
* The WildStar wiki page of This Ain't No Bathtub Hooch! (wildstaronline.fandom.com), through a search
  engine's summary: the site refuses automated reads.
* Living in WildStar (livinginwildstar.com): objectives and Bronze counts, which match the client.
* Aggronaut, "Super Grape Stomper", 2014-06-11: cooldown and the Moonshiner rewards.
* The recordings named above.
* The official forum (archived): "Focus Test: Shade's Eve" (thread 130610, 2015-08-27) and the patch notes of
  2015-09-29 (thread 132650).
* The client tables: Challenge, HousingPlugItem, World (`chunkBounds`, `plugAverageHeight`), WorldSocket,
  WorldLayer, Creature2, Creature2DisplayInfo, Spell4, Spell4Base, Spell4Effects, Spell4Telegraph, SpellPhase,
  Spell4Visual, Spell4VisualGroup, VisualEffect, TelegraphDamage, TargetGroup, Spell4AoeTargetConstraints,
  Prerequisite, UnitProperty2, ClientSideInteraction and the localized texts; the plug cells' props, terrain layers
  and heights in the area files of `Map\HousingPlugs00` and their collision meshes
  (`tools/research/npe/prop_bindings.py`, `tools/traversal/world_geometry.py`); the models' header bounds.
