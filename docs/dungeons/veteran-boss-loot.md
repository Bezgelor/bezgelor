# Veteran dungeons: which boss gives which item

The items of its own that each boss and miniboss of a veteran dungeon gives (issue 3782), one to each player who took
part in the fight, for their class, at item level 80. 397 items in seven dungeons. The rules (the level, the chances, who gets what) and their sources
are in [designed-values.md](../design/designed-values.md), "Loot"; the lists the server uses are in
`BezgelorData.DungeonLoot`.

**This page is written by hand.** Change it with the lists: `apps/bezgelor_data/test/dungeon_loot_test.exs` compares the
two and fails when they differ.

Not here: money, materials, signs and decor, which the group shares.

## How sure each line is

| Basis | Meaning | Label of [README.md](README.md) | Items |
|---|---|---|---|
| seen | A recording of the original game shows this boss giving this item. The links go to the moment | reference | 75 |
| name | The item has the boss's name, or a word (Windblown, drinks, slime) that recordings show to be that boss's | derived, from the names in the client | 278 |
| choice | Neither: nobody has seen it, and the boss is our choice | guess | 44 |

That an item belongs to its dungeon is surer than its boss: weapons and armor have the dungeon's item source in the
client, shields and accessories are in the players' spreadsheet.

A recording that shows a "choice" item, or puts another one on a different boss, settles it: change the list, this page and
the test of the recordings.

## The medal

A finished dungeon also gives the group gear to roll for: one piece for bronze, two for silver, three for gold, from the
whole dungeon's list. Gold gives the dungeon's AMP power or ability tier point too, but in the two Protogames dungeons
and Coldblood Citadel. Nine recordings, all of Prime runs:

| Medal | Dungeon | Gear the group rolled for | Recording |
|---|---|---|---|
| Bronze | Stormtalon's Lair | Breeze-Bound Alleviator | [20:33](https://youtu.be/GM3W7V9uvzM?t=1233) |
| Bronze | Stormtalon's Lair | Flexipants of the Overseer | [1:12:31](https://youtu.be/gPLIA-xDE0k?t=4351) |
| Bronze | Coldblood Citadel | Soulrot Detector | [39:17](https://youtu.be/gPLIA-xDE0k?t=2357) |
| Silver | Skullcano | Quartermaster's Subcutaneous Grid, Redmoon's Regulator | [33:44](https://youtu.be/LCU7GVBm1R0?t=2024) |
| Silver | Coldblood Citadel | Arterial Flow Regulator, Soulfrost Emitter (purple) | [24:19](https://youtu.be/gQBavkS0h4w?t=1459) |
| Silver | Stormtalon's Lair | Polygrip of the Overseer, Stormtalon's Legwraps (purple) | [20:43](https://youtu.be/pcXaH13diDs?t=1243) |
| Silver | Ruins of Kel Voreth | Grond's Loose Screw (purple), Forgemaster's Glaive | [38:08](https://youtu.be/XyrFcrqm9V4?t=2288) |
| Gold | Stormtalon's Lair | Polygrip of the Overseer twice, Invoker's Ammo Counter, and the Stormtalon AMP Power Upgrade | [20:01](https://youtu.be/sce6ZV82HG8?t=1201) |
| Gold | Ruins of Kel Voreth | Slavemaster's Façade, Semi-Lethal Rotdriver, Antithesis of the Corpsemaker, and the Kel Voreth AMP Power Upgrade | [31:13](https://youtu.be/xEHtHqrTjVE?t=1873) |

## Stormtalon's Lair

World 382, 57 items.

### Blade-Wind the Invoker (33405)

Recordings: [8:10](https://youtu.be/GM3W7V9uvzM?t=490), [57:12](https://youtu.be/gPLIA-xDE0k?t=3432).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91421 | Invoker's Chestwrap | Light armor, chest | Esper, Spellslinger | name |
| 91446 | Invoker's Goggles | Light armor, head | Esper, Spellslinger | seen |
| 91502 | Invoker's Armorjacket | Medium armor, chest | Medic, Stalker | name |
| 91520 | Invoker's Flakpants | Medium armor, legs | Medic, Stalker | name |
| 91526 | Invoker's Rebreather | Medium armor, head | Medic, Stalker | seen |
| 91553 | Invoker's Pauldrons | Medium armor, shoulder | Medic, Stalker | name |
| 91618 | Invoker's Greaves | Heavy armor, legs | Warrior, Engineer | name |
| 91622 | Invoker's Bassinet | Heavy armor, head | Warrior, Engineer | seen |
| 91667 | Invoker's Vambraces | Heavy armor, hands | Warrior, Engineer | seen |
| 91793 | Invoker's Ammo Counter | Support System | Everyone | name |
| 91802 | Invoker's Power Gauge | Support System | Everyone | name |

### Aethros (32703)

Recordings: [12:39](https://youtu.be/GM3W7V9uvzM?t=759), [13:50](https://youtu.be/pcXaH13diDs?t=830).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91468 | Windblown Sneakers | Light armor, feet | Esper, Spellslinger | name |
| 91472 | Windblown Slippers | Light armor, feet | Esper, Spellslinger | seen |
| 91521 | Windblown Thighplates | Medium armor, legs | Medic, Stalker | name |
| 91543 | Windblown Chargers | Medium armor, shoulder | Medic, Stalker | name |
| 91559 | Windblown Guards | Medium armor, shoulder | Medic, Stalker | name |
| 91587 | Windblown Gauntlets | Medium armor, hands | Medic, Stalker | name |
| 91607 | Windblown Cuirass | Heavy armor, chest | Warrior, Engineer | name |
| 91625 | Windblown Brain-Bucket | Heavy armor, head | Warrior, Engineer | name |
| 91654 | Windblown Stompers | Heavy armor, feet | Warrior, Engineer | name |
| 91754 | Windblown Savatron | Gadget | Everyone | seen |
| 91784 | Windblown Counterweight | Weapon Attachment | Everyone | name |

### Overseer Drift-Catcher (33362)

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91430 | Breeches of the Overseer | Light armor, legs | Esper, Spellslinger | name |
| 91434 | Overpants of the Overseer | Light armor, legs | Esper, Spellslinger | name |
| 91517 | Flexipants of the Overseer | Medium armor, legs | Medic, Stalker | name |
| 91573 | Polyboots of the Overseer | Medium armor, feet | Medic, Stalker | name |
| 91576 | Stompers of the Overseer | Medium armor, feet | Medic, Stalker | name |
| 91580 | Vambraces of the Overseer | Medium armor, hands | Medic, Stalker | name |
| 91641 | Shoulderbrace of the Overseer | Heavy armor, shoulder | Warrior, Engineer | name |
| 91649 | Bootplates of the Overseer | Heavy armor, feet | Warrior, Engineer | name |
| 91652 | Sabatons of the Overseer | Heavy armor, feet | Warrior, Engineer | name |
| 91745 | Deflector of the Overseer | Energy Shield | Everyone | name |
| 91780 | Polygrip of the Overseer | Weapon Attachment | Everyone | name |

### Arcanist Breeze-Binder (34711)

Recordings: [14:00](https://youtu.be/GM3W7V9uvzM?t=840), [17:56](https://youtu.be/pcXaH13diDs?t=1076).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91429 | Breeze-Bound Slacks | Light armor, legs | Esper, Spellslinger | seen |
| 91487 | Breeze-Bound Cuffs | Light armor, hands | Esper, Spellslinger | name |
| 91510 | Breeze-Bound Pantaloons | Medium armor, legs | Medic, Stalker | seen |
| 91550 | Breeze-Bound Shoulderpads | Medium armor, shoulder | Medic, Stalker | seen |
| 91556 | Breeze-Bound Spaulders | Medium armor, shoulder | Medic, Stalker | name |
| 91657 | Breeze-Bound Bracers | Heavy armor, hands | Warrior, Engineer | seen |
| 91666 | Breeze-Bound Wristguards | Heavy armor, hands | Warrior, Engineer | name |
| 91781 | Breeze-Bound Alleviator | Weapon Attachment | Everyone | seen |
| 91787 | Breeze-Bound Anatomizer | Weapon Attachment | Everyone | seen |
| 91795 | Breeze-Bound Coagulator | Support System | Everyone | name |

### Stormtalon (33406)

Recordings: [20:33](https://youtu.be/GM3W7V9uvzM?t=1233), [20:31](https://youtu.be/pcXaH13diDs?t=1231), [72:30](https://youtu.be/gPLIA-xDE0k?t=4350).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91669 | Stormtalon's Autoguns | Pistols | Spellslinger | name |
| 91697 | Stormtalon's Claws | Claws | Stalker | seen |
| 91729 | Stormtalon's Scattergun | Heavy Gun | Engineer | name |
| 91917 | Stormtalon's Fanblade | Psyblade | Esper | name |
| 91925 | Stormtalon's Storm-Sword | Greatsword | Warrior | name |
| 91930 | Stormtalon's Shockers | Resonators | Medic | name |
| 91428 | Stormtalon's Legwraps | Light armor, legs | Esper, Spellslinger | name |
| 91488 | Stormtalon's Chestguard | Medium armor, chest | Medic, Stalker | name |
| 91592 | Stormtalon's Greaves | Medium armor, hands | Medic, Stalker | name |
| 91604 | Stormtalon's Bulwark | Heavy armor, chest | Warrior, Engineer | name |
| 91645 | Stormtalon's Stormboots | Heavy armor, feet | Warrior, Engineer | name |
| 91762 | Stormtalon's Isoscelator | Gadget | Everyone | name |
| 91786 | Stormtalon's Foe- Tracker | Weapon Attachment | Everyone | seen |
| 91826 | Stormtalon's Energizer | Implant | Everyone | seen |

## Ruins of Kel Voreth

World 1336, 39 items.

### Grond the Corpsemaker (32535)

Recordings: [5:06](https://youtu.be/XyrFcrqm9V4?t=306), [4:31](https://youtu.be/h3EhhZwpsC8?t=271).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91433 | Corpsemaker's Pantaloons | Light armor, legs | Esper, Spellslinger | seen |
| 91474 | Corpsemaker's Gaiters | Light armor, feet | Esper, Spellslinger | name |
| 91525 | Corpsemaker's Air Purifier | Medium armor, head | Medic, Stalker | name |
| 91534 | Corpsemaker's Filtration Unit | Medium armor, head | Medic, Stalker | seen |
| 91887 | Grond's Wristplates | Medium armor, hands | Medic, Stalker | name |
| 91602 | Grond's Strappy Breastplate | Heavy armor, chest | Warrior, Engineer | name |
| 91608 | Grond's Exoweave Pants | Heavy armor, legs | Warrior, Engineer | name |
| 91744 | Antithesis of the Corpsemaker | Energy Shield | Everyone | name |
| 91804 | Instant Corpsemaker | Support System | Everyone | seen |
| 91825 | Grond's Loose Screw | Implant | Everyone | seen |

### Darkwitch Gurka (33050)

Recordings: [10:21](https://youtu.be/XyrFcrqm9V4?t=621), [32:42](https://youtu.be/h3EhhZwpsC8?t=1962).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91422 | Darkwitch Vestments | Light armor, chest | Esper, Spellslinger | seen |
| 91432 | Darkwitch Legwraps | Light armor, legs | Esper, Spellslinger | seen |
| 91539 | Filter of the Darkwitch | Medium armor, head | Medic, Stalker | seen |
| 91565 | Darkwitch Bloodboots | Medium armor, feet | Medic, Stalker | name |
| 91585 | Darkwitch Cuffs | Medium armor, hands | Medic, Stalker | seen |
| 91611 | Gurka's Warpants | Heavy armor, legs | Warrior, Engineer | name |
| 91619 | Gurka's Battlepants | Heavy armor, legs | Warrior, Engineer | name |
| 91748 | Darkwitch Barrier | Energy Shield | Everyone | seen |
| 91755 | Gurka's Acid Applicator | Gadget | Everyone | seen |
| 91789 | Dried Darkwitch Ears | Weapon Attachment | Everyone | seen |
| 91792 | Semi-Lethal Rotdriver | Weapon Attachment | Everyone | choice |

### Slavemaster Drokk (32539)

Recordings: [25:42](https://youtu.be/XyrFcrqm9V4?t=1542), [28:57](https://youtu.be/h3EhhZwpsC8?t=1737).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91449 | Slavemaster's Façade | Light armor, head | Esper, Spellslinger | seen |
| 91538 | Slavemaster's Fume Blocker | Medium armor, head | Medic, Stalker | seen |
| 91570 | Drokk's Captive Kickers | Medium armor, feet | Medic, Stalker | name |
| 91627 | Prisoner's Blast Shield | Heavy armor, head | Warrior, Engineer | choice |
| 91758 | Chains of the Bound | Gadget | Everyone | seen |
| 91796 | Captive Locator Beacon | Support System | Everyone | choice |
| 91966 | Slavemaster's Hourglass | Gadget | Everyone | name |

### Forgemaster Trogun (32533)

Recordings: [37:51](https://youtu.be/XyrFcrqm9V4?t=2271).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91676 | Pumera-Print Pistols | Pistols | Spellslinger | choice |
| 91692 | Hand-Forged Stilettos | Claws | Stalker | choice |
| 91709 | Forgemaster's Test Blade | Greatsword | Warrior | name |
| 91719 | Trogun's Electroplaters | Resonators | Medic | name |
| 91732 | Serpentfire Assault Cannon | Heavy Gun | Engineer | choice |
| 91920 | Forgemaster's Glaive | Psyblade | Esper | name |
| 91444 | Mask of the Forgemaster | Light armor, head | Esper, Spellslinger | seen |
| 91514 | Thighplates of the Forge | Medium armor, legs | Medic, Stalker | choice |
| 91743 | Ablative Energy Heat Shield | Energy Shield | Everyone | seen |
| 91770 | Telekinetic Forge Pincers | Gadget | Everyone | choice |
| 91818 | Retrofitted Cyberfolicle | Implant | Everyone | seen |

## Skullcano

World 1263, 57 items.

### Thunderfoot (24893)

Recordings: [7:18](https://youtu.be/LCU7GVBm1R0?t=438).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91440 | Thundering Hat | Light armor, head | Esper, Spellslinger | name |
| 91471 | Thundering Slippers | Light armor, feet | Esper, Spellslinger | name |
| 91494 | Thundering Cuirass | Medium armor, chest | Medic, Stalker | seen |
| 91503 | Thundering Brigandine | Medium armor, chest | Medic, Stalker | name |
| 91508 | Thundering Pantaloons | Medium armor, legs | Medic, Stalker | name |
| 91661 | Thundering Armguards | Heavy armor, hands | Warrior, Engineer | name |
| 91664 | Thundering Bracers | Heavy armor, hands | Warrior, Engineer | name |
| 91772 | Thundering Insulator | Gadget | Everyone | name |
| 91815 | Thundering Lightwire | Implant | Everyone | seen |
| 91821 | Thundering Adrenabooster | Implant | Everyone | name |

### Bosun Octog (24894)

Recordings: [15:48](https://youtu.be/LCU7GVBm1R0?t=948).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91426 | Scabbo's Vest | Light armor, chest | Esper, Spellslinger | name |
| 91465 | Scabbo's Open-Toed Shoes | Light armor, feet | Esper, Spellslinger | name |
| 91506 | Scabbo's Breeches | Medium armor, legs | Medic, Stalker | name |
| 91552 | Scabbo's Wingplates | Medium armor, shoulder | Medic, Stalker | name |
| 91558 | Scabbo's Shoulders | Medium armor, shoulder | Medic, Stalker | name |
| 91594 | Scabbo's Greaves | Medium armor, hands | Medic, Stalker | name |
| 91628 | Scabbo's Heavy Helmet | Heavy armor, head | Warrior, Engineer | name |
| 91635 | Scabbo's Billguards | Heavy armor, shoulder | Warrior, Engineer | name |
| 91663 | Scabbo's Perchlets | Heavy armor, hands | Warrior, Engineer | name |
| 91741 | Scabbo's Shield-Cage | Energy Shield | Everyone | seen |
| 91768 | Scabbo's Wishbone | Gadget | Everyone | name |

### Quartermaster Gruh'ar (24896)

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91419 | Quartermaster's Tunic | Light armor, chest | Esper, Spellslinger | name |
| 91427 | Quartermaster's Wrap | Light armor, chest | Esper, Spellslinger | name |
| 91545 | Quartermaster's Chevrons | Medium armor, shoulder | Medic, Stalker | name |
| 91555 | Quartermaster's Epaulets | Medium armor, shoulder | Medic, Stalker | name |
| 91569 | Quartermaster's Shoes | Medium armor, feet | Medic, Stalker | name |
| 91577 | Quartermaster's Booties | Medium armor, feet | Medic, Stalker | name |
| 91597 | Quartermaster's Chestplate | Heavy armor, chest | Warrior, Engineer | name |
| 91640 | Quartermaster's Pauldrons | Heavy armor, shoulder | Warrior, Engineer | name |
| 91655 | Quartermaster's Neckstompers | Heavy armor, feet | Warrior, Engineer | name |
| 91814 | Quartermaster's Neural Bridge | Implant | Everyone | name |
| 91822 | Quartermaster's Subcutaneous Grid | Implant | Everyone | name |

### Mordechai Redmoon (24895)

Recordings: [33:35](https://youtu.be/LCU7GVBm1R0?t=2015).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91679 | Redmoon's Flintlocks | Pistols | Spellslinger | seen |
| 91690 | Redmoon's Chuck 'n Cut | Psyblade | Esper | name |
| 91700 | Redmoon's Rippers | Claws | Stalker | name |
| 91712 | Redmoon's Reaver-Cleaver | Greatsword | Warrior | name |
| 91725 | Redmoon's Resonators | Resonators | Medic | name |
| 91739 | Redmoon's Rend-Cannon | Heavy Gun | Engineer | name |
| 91456 | Redmoon's Mantle | Light armor, shoulder | Esper, Spellslinger | name |
| 91501 | Redmoon's Peacoat | Medium armor, chest | Medic, Stalker | name |
| 91581 | Redmoon's Clutches | Medium armor, hands | Medic, Stalker | name |
| 91612 | Redmoon's Legplates | Heavy armor, legs | Warrior, Engineer | name |
| 91638 | Redmoon's Shouldergear | Heavy armor, shoulder | Warrior, Engineer | name |
| 91776 | Redmoon's Randomizer | Weapon Attachment | Everyone | seen |
| 91800 | Redmoon's Regulator | Support System | Everyone | name |

### Stew-Shaman Tugga (24898)

His name, and everything of a kitchen.

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91453 | Grease-Stained Shroud | Light armor, shoulder | Esper, Spellslinger | choice |
| 91466 | Overcooked Sneakers | Light armor, feet | Esper, Spellslinger | choice |
| 91528 | Undercooked Helmet | Medium armor, head | Medic, Stalker | choice |
| 91541 | Sauce-Spattered Face Shield | Medium armor, head | Medic, Stalker | choice |
| 91572 | Greasy Boots | Medium armor, feet | Medic, Stalker | choice |
| 91578 | Charred Oven Mitts | Medium armor, hands | Medic, Stalker | choice |
| 91599 | Stewed Carapace | Heavy armor, chest | Warrior, Engineer | choice |
| 91603 | Appetizing Flak Vest | Heavy armor, chest | Warrior, Engineer | choice |
| 91633 | Tugga's Fry Pans | Heavy armor, shoulder | Warrior, Engineer | name |
| 91665 | Salt-Cured Bracers | Heavy armor, hands | Warrior, Engineer | choice |
| 91765 | Tugga's Stew Thermometer | Gadget | Everyone | name |
| 91817 | Internal Lopp Baster | Implant | Everyone | choice |

## Sanctuary of the Swordmaiden

World 1271, 128 items.

### Deadringer Shallaos (28599)

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91480 | Deadringer's Grips | Light armor, hands | Esper, Spellslinger | name |
| 91843 | Deadringer's Shroud | Light armor, shoulder | Esper, Spellslinger | name |
| 91489 | Deadringer's Armor Jacket | Medium armor, chest | Medic, Stalker | name |
| 91500 | Deadringer's Greatcoat | Medium armor, chest | Medic, Stalker | name |
| 91588 | Deadringer's Bracers | Medium armor, hands | Medic, Stalker | name |
| 91875 | Deadringer's Pauldron | Medium armor, shoulder | Medic, Stalker | name |
| 91616 | Deadringer's Warpants | Heavy armor, legs | Warrior, Engineer | name |
| 91629 | Deadringer's Warhelm | Heavy armor, head | Warrior, Engineer | name |
| 91646 | Deadringer's Warboots | Heavy armor, feet | Warrior, Engineer | name |
| 91746 | Deadringer's Interdictor | Energy Shield | Everyone | name |
| 91778 | Deadringer's Spirit Bells | Weapon Attachment | Everyone | name |

### Corrupted Edgesmith Torian (28986)

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91417 | Edgesmith's Vestments | Light armor, chest | Esper, Spellslinger | name |
| 91425 | Edgesmith's Tunic | Light armor, chest | Esper, Spellslinger | name |
| 91437 | Edgesmith's Leg Wraps | Light armor, legs | Esper, Spellslinger | name |
| 91441 | Edgesmith's Guise | Light armor, head | Esper, Spellslinger | name |
| 91524 | Edgesmith's Headpiece | Medium armor, head | Medic, Stalker | name |
| 91530 | Edgesmith's Visage | Medium armor, head | Medic, Stalker | name |
| 91551 | Edgesmith's Spaulder | Medium armor, shoulder | Medic, Stalker | name |
| 91564 | Edgesmith's Polyboots | Medium armor, feet | Medic, Stalker | name |
| 91601 | Edgesmith's Hauberk | Heavy armor, chest | Warrior, Engineer | name |
| 91620 | Edgesmith's Helm | Heavy armor, head | Warrior, Engineer | name |
| 91827 | Edgesmith's Overclocker | Implant | Everyone | name |

### Corrupted Lifecaller Khalee (28993)

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91436 | Life-Caller's Flexipants | Light armor, legs | Esper, Spellslinger | name |
| 91483 | Life-Caller's Bindings | Light armor, hands | Esper, Spellslinger | name |
| 91513 | Life-Caller's Overpants | Medium armor, legs | Medic, Stalker | name |
| 91568 | Life-Caller's Cleats | Medium armor, feet | Medic, Stalker | name |
| 91651 | Life-Caller's Treads | Heavy armor, feet | Warrior, Engineer | name |
| 91756 | Life-Caller's Death-Widget | Gadget | Everyone | name |
| 91769 | Life-Caller's Crushing Appliance | Gadget | Everyone | name |
| 91794 | Life-Caller's Weapon Brace | Support System | Everyone | name |

### Corrupted Deathbringer Dareia (28996)

Recordings: [17:46](https://youtu.be/aakTEURW1Tg?t=1066).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91423 | Deathbringer's Chestwrap | Light armor, chest | Esper, Spellslinger | name |
| 91431 | Deathbringer's Breeches | Light armor, legs | Esper, Spellslinger | seen |
| 91445 | Deathbringer's Tiara | Light armor, head | Esper, Spellslinger | name |
| 91505 | Deathbringer's Overvest | Medium armor, chest | Medic, Stalker | name |
| 91547 | Deathbringer's Pauldron | Medium armor, shoulder | Medic, Stalker | name |
| 91582 | Deathbringer's Gauntlets | Medium armor, hands | Medic, Stalker | name |
| 91586 | Deathbringer's Medigloves | Medium armor, hands | Medic, Stalker | name |
| 91610 | Deathbringer's Greaves | Heavy armor, legs | Warrior, Engineer | name |
| 91650 | Deathbringer's Sabatons | Heavy armor, feet | Warrior, Engineer | name |
| 91660 | Deathbringer's Deathgrips | Heavy armor, hands | Warrior, Engineer | name |
| 91766 | Deathbringer's Extender | Gadget | Everyone | seen |
| 91808 | Deathbringer's Bloodfilter | Support System | Everyone | name |

### Hammerfist Moldjaw (41220)

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91457 | Hammerfist's Moldy Amice | Light armor, shoulder | Esper, Spellslinger | name |
| 91476 | Hammerfist's Moldy Gloves | Light armor, hands | Esper, Spellslinger | name |
| 91484 | Hammerfist's Moldy Mitts | Light armor, hands | Esper, Spellslinger | name |
| 91511 | Hammerfist's Moldy Omnipants | Medium armor, legs | Medic, Stalker | name |
| 91527 | Hammerfist's Moldy Battlemask | Medium armor, head | Medic, Stalker | name |
| 91540 | Hammerfist's Moldy Visor | Medium armor, head | Medic, Stalker | name |
| 91571 | Hammerfist's Moldy Gravboots | Medium armor, feet | Medic, Stalker | name |
| 91606 | Hammerfist's Moldy Omnivest | Heavy armor, chest | Warrior, Engineer | name |
| 91647 | Hammerfist's Moldy Sabatons | Heavy armor, feet | Warrior, Engineer | name |
| 91658 | Hammerfist's Moldy Omnigauntlets | Heavy armor, hands | Warrior, Engineer | name |
| 91774 | Hammerfist's Moldy Fulcrum | Gadget | Everyone | name |
| 91783 | Hammerfist's Moldy Counterweight | Weapon Attachment | Everyone | name |

### Lifeweaver Guardian (28775)

Recordings: [21:42](https://youtu.be/aakTEURW1Tg?t=1302).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91450 | Life-Weaver's Crown | Light armor, head | Esper, Spellslinger | name |
| 91452 | Life-Weaver's Shoulders | Light armor, shoulder | Esper, Spellslinger | seen |
| 91462 | Life-Weaver's Shroud | Light armor, shoulder | Esper, Spellslinger | name |
| 91518 | Life-Weaver's Leggings | Medium armor, legs | Medic, Stalker | seen |
| 91531 | Life-Weaver's Façade | Medium armor, head | Medic, Stalker | name |
| 91560 | Life-Weaver's Trompers | Medium armor, feet | Medic, Stalker | name |
| 91589 | Life-Weaver's Grapples | Medium armor, hands | Medic, Stalker | name |
| 91613 | Life-Weaver's Greaves | Heavy armor, legs | Warrior, Engineer | name |
| 91615 | Life-Weaver's Leg Plates | Heavy armor, legs | Warrior, Engineer | name |
| 91757 | Life-Weaver's War Drum | Gadget | Everyone | name |
| 91771 | Life-Weaver's Multitool | Gadget | Everyone | name |

### Flame-Crazed Demon (29255)

Recordings: [11:34](https://youtu.be/aakTEURW1Tg?t=694).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91467 | Flaming Dodgers | Light armor, feet | Esper, Spellslinger | name |
| 91475 | Flaming Dancers | Light armor, feet | Esper, Spellslinger | name |
| 91486 | Flaming Polygloves | Light armor, hands | Esper, Spellslinger | seen |
| 91512 | Flaming Flexipants | Medium armor, legs | Medic, Stalker | name |
| 91554 | Flaming Shouldergear | Medium armor, shoulder | Medic, Stalker | name |
| 91562 | Flaming Kicks | Medium armor, feet | Medic, Stalker | name |
| 91566 | Flaming Steps | Medium armor, feet | Medic, Stalker | name |
| 91623 | Flaming Helmet | Heavy armor, head | Warrior, Engineer | name |
| 91740 | Immolation Grid | Energy Shield | Everyone | choice |
| 91824 | Flame-Resistant Grafts | Implant | Everyone | seen |

### Elder Moldwood Ravager (29199)

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91447 | Moldwood Chaplet | Light armor, head | Esper, Spellslinger | name |
| 91455 | Moldwood Amice | Light armor, shoulder | Esper, Spellslinger | name |
| 91463 | Moldwood Shoulderpads | Light armor, shoulder | Esper, Spellslinger | name |
| 91515 | Moldwood Overpants | Medium armor, legs | Medic, Stalker | name |
| 91544 | Moldwood Battleguard | Medium armor, shoulder | Medic, Stalker | name |
| 91548 | Moldwood Mediguard | Medium armor, shoulder | Medic, Stalker | name |
| 91659 | Moldwood Sap Gloves | Heavy armor, hands | Warrior, Engineer | name |
| 91809 | Moldwood Equalizer | Support System | Everyone | name |
| 91816 | Moldwood Immune Booster | Implant | Everyone | name |

### Ondu Lifeweaver (28720)

Recordings: [24:59](https://youtu.be/aakTEURW1Tg?t=1499).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91841 | Contaminated Shroud | Light armor, shoulder | Esper, Spellslinger | seen |
| 91848 | Contaminated Sandals | Light armor, feet | Esper, Spellslinger | name |
| 91853 | Contaminated Harness | Medium armor, chest | Medic, Stalker | seen |
| 91869 | Contaminated Faceguard | Medium armor, head | Medic, Stalker | name |
| 91873 | Contaminated Pauldron | Medium armor, shoulder | Medic, Stalker | name |
| 91893 | Contaminated Battle-Greaves | Heavy armor, legs | Warrior, Engineer | name |
| 91907 | Contaminated Blade-Snappers | Heavy armor, feet | Warrior, Engineer | name |
| 91937 | Contaminated Serration | Weapon Attachment | Everyone | seen |
| 91942 | Contaminated Crossguard | Weapon Attachment | Everyone | name |

### Moldwood Overlord Skash (28728)

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91837 | Overlord's Headband | Light armor, head | Esper, Spellslinger | name |
| 91839 | Overlord's Guise | Light armor, head | Esper, Spellslinger | name |
| 91845 | Overlord's Foot Pads | Light armor, feet | Esper, Spellslinger | name |
| 91857 | Overlord's Carapace | Medium armor, chest | Medic, Stalker | name |
| 91859 | Overlord's Flexipants | Medium armor, legs | Medic, Stalker | name |
| 91880 | Overlord's Overboots | Medium armor, feet | Medic, Stalker | name |
| 91884 | Overlord's Stranglers | Medium armor, hands | Medic, Stalker | name |
| 91894 | Overlord's Greaves | Heavy armor, legs | Warrior, Engineer | name |
| 91906 | Overlord's Crushers | Heavy armor, feet | Warrior, Engineer | name |
| 91908 | Overlord's Clawboots | Heavy armor, feet | Warrior, Engineer | name |
| 91940 | Overlord's Putrid Dice | Weapon Attachment | Everyone | name |
| 91947 | Overlord's Rot Regulator | Support System | Everyone | name |

### Rayna Darkspeaker (28732)

Recordings: [16:05](https://youtu.be/aakTEURW1Tg?t=965).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91469 | Darkspeaker's Striders | Light armor, feet | Esper, Spellslinger | name |
| 91509 | Darkspeaker's Leg Wraps | Medium armor, legs | Medic, Stalker | seen |
| 91881 | Darkspeaker's Darkboots | Medium armor, feet | Medic, Stalker | name |
| 91621 | Darkspeaker's Armet | Heavy armor, head | Warrior, Engineer | name |
| 91891 | Darkspeaker's Warding | Heavy armor, chest | Warrior, Engineer | name |
| 91801 | Darkspeaker's Umbral Absorber | Support System | Everyone | seen |
| 91965 | Darkspeaker's Handbook | Gadget | Everyone | seen |

### Spiritmother Selene the Corrupted (28736)

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91691 | Selene's Septic Psyblade | Psyblade | Esper | name |
| 91703 | Razors of the Corrupted | Claws | Stalker | choice |
| 91707 | Corrupt Greatblade | Greatsword | Warrior | choice |
| 91726 | Resonators of Ruin | Resonators | Medic | choice |
| 91915 | Selene's Pestilent Pistols | Pistols | Spellslinger | name |
| 91933 | Festering Flak Cannon | Heavy Gun | Engineer | choice |
| 91834 | Spiritmother's Breeches | Light armor, legs | Esper, Spellslinger | name |
| 91842 | Spiritmother's Amice | Light armor, shoulder | Esper, Spellslinger | name |
| 91854 | Spiritmother's Jerkin | Medium armor, chest | Medic, Stalker | name |
| 91871 | Spiritmother's Pauldron | Medium armor, shoulder | Medic, Stalker | name |
| 91882 | Spiritmother's Treads | Medium armor, feet | Medic, Stalker | name |
| 91632 | Spiritmother's Deflectors | Heavy armor, shoulder | Warrior, Engineer | name |
| 91904 | Spiritmother's Warguards | Heavy armor, shoulder | Warrior, Engineer | name |
| 91912 | Spiritmother's Wargrips | Heavy armor, hands | Warrior, Engineer | name |
| 91939 | Biophage Immolator | Weapon Attachment | Everyone | choice |
| 91945 | Antiseptic Reservoir | Support System | Everyone | choice |

## Protogames Academy

World 3173, 31 items.

### Iruki Boldbeard (71538)

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91418 | Boldbeard's Doublet | Light armor, chest | Esper, Spellslinger | name |
| 91461 | Boldbeard's Epaulets | Light armor, shoulder | Esper, Spellslinger | name |
| 91493 | Boldbeard's Coat | Medium armor, chest | Medic, Stalker | name |
| 91499 | Boldbeard's Frock | Medium armor, chest | Medic, Stalker | name |
| 91557 | Boldbeard's Battleguards | Medium armor, shoulder | Medic, Stalker | name |
| 91624 | Boldbeard's Battlemask | Heavy armor, head | Warrior, Engineer | name |
| 91662 | Boldbeard's Battlegloves | Heavy armor, hands | Warrior, Engineer | name |
| 91810 | Boldbeard's Back-Up | Support System | Everyone | name |
| 91811 | Boldbeard's Mem-Boost | Implant | Everyone | name |
| 91820 | Boldbeard's Bolsterchip | Implant | Everyone | name |

### Invulnotron, Super-Invulnotron (71082, 71209)

Two fights, with the same list.

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91473 | Invulnotronic Slippers | Light armor, feet | Esper, Spellslinger | name |
| 91478 | Invulnotronic Gloves | Light armor, hands | Esper, Spellslinger | name |
| 91533 | Invulnotronic Headpiece | Medium armor, head | Medic, Stalker | name |
| 91579 | Invulnotronic Gauntlets | Medium armor, hands | Medic, Stalker | name |
| 91598 | Invulnotronic Cuirass | Heavy armor, chest | Warrior, Engineer | name |
| 91742 | Invulnotronic Defense Field | Energy Shield | Everyone | name |
| 91763 | Invulnotronic Inventotron | Gadget | Everyone | name |
| 91805 | Invulnotronic Body Booster | Support System | Everyone | name |

### Wrathbone (71226)

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91670 | Inedible Blasters | Pistols | Spellslinger | choice |
| 91685 | Mangled Psyblade | Psyblade | Esper | choice |
| 91698 | Saliva-Covered Razors | Claws | Stalker | choice |
| 91708 | Wrathbone's Toothpick | Greatsword | Warrior | name |
| 91733 | Ingested Blastcannon | Heavy Gun | Engineer | choice |
| 91931 | Macerated Resonators | Resonators | Medic | choice |
| 91448 | Slighty-Chewed Goggles | Light armor, head | Esper, Spellslinger | choice |
| 91522 | Partially-Eaten Flak Pants | Medium armor, legs | Medic, Stalker | choice |
| 91542 | Half-Digested Spaulders | Medium armor, shoulder | Medic, Stalker | choice |
| 91626 | Blood-Stained Helmet | Heavy armor, head | Warrior, Engineer | choice |
| 91653 | Heavily-Gnawed Combat Boots | Heavy armor, feet | Warrior, Engineer | choice |
| 91799 | Digested Med Module | Support System | Everyone | choice |
| 91813 | Regurgitated Speed Module | Implant | Everyone | choice |

### Any item of the dungeon: Gromka the Flamewitch, Seek-N-Slaughter, Icebox Mk. 2 (71319, 71203, 71205)

No item has a name that fits these bosses, so each gives any of the items above (choice).

## Ultimate Protogames

World 2980, 34 items.

### Bev-O-Rage (61463)

Recordings: [19:48](https://youtu.be/-dJRasvDuAU?t=1188).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91439 | Soda-Stained Slacks | Light armor, legs | Esper, Spellslinger | name |
| 91829 | Pre-Sweetened Polo | Light armor, chest | Esper, Spellslinger | name |
| 91865 | Original Forumla Faceguard | Medium armor, head | Medic, Stalker | choice |
| 91870 | Refreshing Refractor | Medium armor, head | Medic, Stalker | seen |
| 91879 | Caffeinated Kickers | Medium armor, feet | Medic, Stalker | seen |
| 91630 | Thirst-Quenching Protohelm | Heavy armor, head | Warrior, Engineer | name |
| 91889 | Cola-Bean Breastplate | Heavy armor, chest | Warrior, Engineer | name |
| 91767 | Carbonated Corevalve | Gadget | Everyone | seen |

### Slimy Feast (61468)

Recordings: [11:24](https://youtu.be/-dJRasvDuAU?t=684), [79:48](https://youtu.be/gPLIA-xDE0k?t=4788).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91838 | Sticky Workcap | Light armor, head | Esper, Spellslinger | name |
| 91852 | Gluey Grippers | Light armor, hands | Esper, Spellslinger | name |
| 91858 | Phlegmy Flexisuit | Medium armor, chest | Medic, Stalker | name |
| 91862 | Slimy Sugarpants | Medium armor, legs | Medic, Stalker | name |
| 91877 | Oozing Overboots | Medium armor, feet | Medic, Stalker | name |
| 91888 | Viscous Vanguards | Medium armor, hands | Medic, Stalker | name |
| 91895 | Muculent Mechpants | Heavy armor, legs | Warrior, Engineer | seen |
| 91910 | Snotty Stranglers | Heavy armor, hands | Warrior, Engineer | name |
| 91911 | Seeping Sapgloves | Heavy armor, hands | Warrior, Engineer | name |
| 91949 | Nauseating Nasal Filters | Implant | Everyone | seen |
| 91951 | Gooey Gigatizer | Implant | Everyone | seen |

### Hut-Hut (61417)

Recordings: [92:40](https://youtu.be/gPLIA-xDE0k?t=5560).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91672 | Protostar's Gorgo-Guns | Pistols | Spellslinger | name |
| 91682 | Protostar's Psy-Slasher | Psyblade | Esper | name |
| 91693 | Protostar's Climbing Claws | Claws | Stalker | name |
| 91714 | Protostar's Giga-Shock Sword | Greatsword | Warrior | name |
| 91716 | Protostar's Electro-Enders | Resonators | Medic | name |
| 91734 | Protostar's Maxi-Autocannon | Heavy Gun | Engineer | name |
| 91847 | Supervisor's Wingtips | Light armor, feet | Esper, Spellslinger | name |
| 91851 | Middle-Manager's Mittens | Light armor, hands | Esper, Spellslinger | seen |
| 91575 | Certified Accountant's Sabatons | Medium armor, feet | Medic, Stalker | name |
| 91856 | Supply Manager's Metavest | Medium armor, chest | Medic, Stalker | name |
| 91861 | Quality Controller's Workpants | Medium armor, legs | Medic, Stalker | name |
| 91898 | Senior Executive's Protohelm | Heavy armor, head | Warrior, Engineer | seen |
| 91788 | Protostar's Molecular Scissors | Weapon Attachment | Everyone | name |
| 91938 | Protostar's Staple Applicator | Weapon Attachment | Everyone | name |
| 91954 | Tank Implant 8 | Implant | Everyone | choice |

### Any item of the dungeon: Elemental Master, Gatekeeper, Warden, Mondo's Monstrosity, Bubbles, Ruffles (63319, 62428, 62324, 62575, 62010, 65794)

No item has a name that fits these bosses, so each gives any of the items above (choice). They are the bosses of the event rooms; what they give goes straight to the bags, or the mail.

The Incinerator (62902) gives nothing so far, nor do the Grimvoid Brawlers (61822), who come by the dozen.

## Coldblood Citadel

World 3522, 51 items. The server does not have this dungeon yet: its creature ids are the client's, and the lists were never tried.

### Hailstone Gatecrasher (75508)

Recordings: [5:15](https://youtu.be/gQBavkS0h4w?t=315), [8:02](https://youtu.be/gPLIA-xDE0k?t=482).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91833 | Hailstone Trousers | Light armor, legs | Esper, Spellslinger | name |
| 91835 | Hailstone Pantaloons | Light armor, legs | Esper, Spellslinger | seen |
| 91844 | Hailstone Epaulet | Light armor, shoulder | Esper, Spellslinger | seen |
| 91595 | Hailstone Chokers | Medium armor, hands | Medic, Stalker | name |
| 91874 | Hailstone Guardplates | Medium armor, shoulder | Medic, Stalker | seen |
| 91878 | Hailstone Snowboots | Medium armor, feet | Medic, Stalker | seen |
| 91886 | Hailstone Chillgloves | Medium armor, hands | Medic, Stalker | name |
| 91605 | Hailstone Cuirass | Heavy armor, chest | Warrior, Engineer | name |
| 91890 | Hailstone Heartplate | Heavy armor, chest | Warrior, Engineer | seen |
| 91900 | Hailstone Helm | Heavy armor, head | Warrior, Engineer | name |
| 91950 | Arterial Flow Regulator | Implant | Everyone | seen |
| 91953 | Parabolic Bioradiator | Implant | Everyone | choice |

### Kherax the Soulrotten (75509)

Recordings: [8:06](https://youtu.be/gQBavkS0h4w?t=486), [10:12](https://youtu.be/gPLIA-xDE0k?t=612).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91831 | Soulrotten Chestwrap | Light armor, chest | Esper, Spellslinger | name |
| 91840 | Soulrotten Faceguard | Light armor, head | Esper, Spellslinger | seen |
| 91850 | Soulrotten Gun Gloves | Light armor, hands | Esper, Spellslinger | name |
| 91567 | Soulrot Stompers | Medium armor, feet | Medic, Stalker | name |
| 91574 | Soulrot Sabatons | Medium armor, feet | Medic, Stalker | name |
| 91855 | Soulrotten Brigandine | Medium armor, chest | Medic, Stalker | name |
| 91863 | Soulrotten Thighwarmers | Medium armor, legs | Medic, Stalker | seen |
| 91883 | Soulrotten Gauntlets | Medium armor, hands | Medic, Stalker | name |
| 91885 | Soulrotten Stranglers | Medium armor, hands | Medic, Stalker | seen |
| 91892 | Soulrotten Battleplate | Heavy armor, chest | Warrior, Engineer | name |
| 91897 | Soulrotten Headgear | Heavy armor, head | Warrior, Engineer | seen |
| 91944 | Soulrot Detector | Support System | Everyone | name |
| 91948 | Soulrot Filtration Membrane | Support System | Everyone | name |

### Darksister Golag, Darksister Katla, Darksister Ulfrid (75472, 75473, 75474)

One fight, paid once, with the last of them to die.

Recordings: [17:46](https://youtu.be/gQBavkS0h4w?t=1066), [30:12](https://youtu.be/gPLIA-xDE0k?t=1812).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91443 | Katla's Bloody Armet | Light armor, head | Esper, Spellslinger | seen |
| 91459 | Katla's Bloody Shroud | Light armor, shoulder | Esper, Spellslinger | name |
| 91849 | Katla's Bloody Bindings | Light armor, hands | Esper, Spellslinger | seen |
| 91519 | Ulfrid's Rotten Leggings | Medium armor, legs | Medic, Stalker | name |
| 91860 | Ulfrid's Rotten Wraps | Medium armor, legs | Medic, Stalker | name |
| 91868 | Ulfrid's Rotten Visor | Medium armor, head | Medic, Stalker | name |
| 91872 | Ulfrid's Rotten Deflectors | Medium armor, shoulder | Medic, Stalker | seen |
| 91896 | Golag's Frosted Legplates | Heavy armor, legs | Warrior, Engineer | name |
| 91901 | Golag's Frosted Spaulders | Heavy armor, shoulder | Warrior, Engineer | name |
| 91909 | Golag's Frosted Gauntlets | Heavy armor, hands | Warrior, Engineer | name |
| 91952 | Iceblood Antifreeze | Implant | Everyone | choice |

### Harizog Coldblood (75459)

Recordings: [24:03](https://youtu.be/gQBavkS0h4w?t=1443), [39:17](https://youtu.be/gPLIA-xDE0k?t=2357).

| Item | Name | Kind | For | Basis |
|---|---|---|---|---|
| 91677 | High-Caliber Peacebreakers | Pistols | Spellslinger | choice |
| 91686 | Mind-Flayer Psyblade | Psyblade | Esper | seen |
| 91713 | Coldblood's Iceblade | Greatsword | Warrior | name |
| 91718 | Soul Defrosters | Resonators | Medic | choice |
| 91737 | Obliterator Autocannon | Heavy Gun | Engineer | choice |
| 91921 | Exanite Pain-Barbs | Claws | Stalker | seen |
| 91464 | Soulfrost Striders | Light armor, feet | Esper, Spellslinger | seen |
| 91830 | Soulfrost Shirt | Light armor, chest | Esper, Spellslinger | name |
| 91836 | Soulfrost Snowpants | Light armor, legs | Esper, Spellslinger | name |
| 91498 | Soulfrost Surcoat | Medium armor, chest | Medic, Stalker | name |
| 91866 | Soulfrost Skullcap | Medium armor, head | Medic, Stalker | name |
| 91609 | Harizog's Legplates | Heavy armor, legs | Warrior, Engineer | name |
| 91902 | Harizog's Battleguards | Heavy armor, shoulder | Warrior, Engineer | name |
| 91751 | Impact Disruptor A-21 | Energy Shield | Everyone | seen |
| 91941 | Soulfrost Emitter | Weapon Attachment | Everyone | seen |
