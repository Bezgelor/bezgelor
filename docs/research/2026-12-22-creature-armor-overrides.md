# Armor: the creature's own value

`Creature2OverrideProperties` gives 549 creatures of Creature2 their own Armor (property 42). Our server ignored it and used
CreatureLevel x Creature2ArcheType x Creature2Difficulty x Creature2Tier. Against that, 489 of the 549 mitigate less with
their own value, 47 more and 13 the same (more than one percentage point apart). 74 have 0.

They are mostly creatures of adventures and instances (Crimelords of Whitevale 88, the Malgrave Trail 70, the Siege of Tempest
Refuge 29, War of the Wilds 22). Seven of them are in the world spawns.

## Method

No archive lists a creature's armor, so it is measured from retail combat logs (https://www.wildstarlogs.com, the public damage
events). For every hit that is neither a crit nor a multi-hit we take the damage before shields and absorbs and fit

    log(damage) = player and ability + the player's buffs + creature

The creature part is the share of a hit that gets through, relative to the other creatures in the fit. The buff part matters: a
first fit without it (medians per player and ability) scattered creatures with equal armor by 15% and is not used.

704 reports were searched for creatures with an own armor. Three kinds appear: the Phageborn Plasma Leech and one Genetic
Mutation (Dreadphage Ohmna), the Weather Station (Maelstrom Authority) and the Ultimate Symbiote. No report holds an adventure.

## The table's armor

Creatures without an own value come out in the order the rows predict. One raid
([report](https://www.wildstarlogs.com/reports/mWFZzAg9xDKGBLqv)), Elder Phageborn Vilecaster set to 1:

| Creature | Row armor | Predicted | Measured |
|---|---|---|---|
| Elder Phageborn Vilecaster | 1850 | 1.00 | 1.00 |
| Phageborn Deathspeaker | 1850 | 1.00 | 0.97 |
| Phageborn Brute | 4163 | 0.84 | 0.88 |
| Phageborn Darkblade | 4163 | 0.84 | 0.83 |
| Genetic Symbiote | 5550 | 0.76 | 0.82 |

The prediction leaves out the players' armor pierce, which brings the creatures closer together.

## Own value 0

Dreadphage Ohmna, all in the same fight. The Tentacle of Ohmna has no own armor (row 4163, 28% mitigated); the Plasma Leech
(49695) has 0. Without the own value both would take the same.

| Fight | Hits on the Leech | Leech / Tentacle |
|---|---|---|
| [CQfV4hA2XNxDpB3H, fight 39](https://www.wildstarlogs.com/reports/CQfV4hA2XNxDpB3H#fight=39) | 607 | 1.39 |
| [Ca3rRKhV8vf7cbyF, fight 2](https://www.wildstarlogs.com/reports/Ca3rRKhV8vf7cbyF#fight=2) | 1,297 | 1.28 |
| [PgZpvBqdt1HTYbzD, fight 14](https://www.wildstarlogs.com/reports/PgZpvBqdt1HTYbzD#fight=14) | 692 | 1.25 |
| [aHCpzvWbyYXKwgBZ, fight 45](https://www.wildstarlogs.com/reports/aHCpzvWbyYXKwgBZ#fight=45) | 643 | 1.45 |
| [mcpNtkaL7nYd64X2, fight 54](https://www.wildstarlogs.com/reports/mcpNtkaL7nYd64X2#fight=54) | 588 | 1.27 |

Predicted: 1.39 with an own 0, 1.00 with the row.

The Genetic Mutations are the sharper test. Five Creature2 rows share the name. Four have no own armor; the Terminite (50843) has 0
and takes 1.2 times the damage by its own 159 to 161. Fitted one by one, the Mutations of a fight fall into two
groups (first three fights above): most at 0.60 to 0.78, and one to three at 0.93 to 1.00. The upper group takes about 1.5 times
the lower one (predicted 1.67) and 1.15 to 1.2 times the Plasma Leech (predicted 1.2). The log does not name the row, so that the upper
group is the Terminite is read from its two values.

The Weather Station (own 0) takes 1.20 to 1.41 times the damage of the Maelstrom Authority in seven fights, about what the Plasma Leech
takes against Ohmna (1.28 to 1.40). Nothing without an own armor to compare it with is in the fight, so it only fits, it proves nothing.

## The exception: Ultimate Symbiote

Its own armor is 3000 (21.5% mitigated), its row's 5550 (34.5%), the same as the Genetic Symbiote's in the same raid. With 3000 it would take
1.20 times the Genetic Symbiote's damage. Measured in seven raids:

| Report | Ultimate / Genetic Symbiote |
|---|---|
| [RdGm4XbT1PnKVvQf](https://www.wildstarlogs.com/reports/RdGm4XbT1PnKVvQf#fight=18) | 0.88 |
| [gXpRGKxw6THvmJ1n](https://www.wildstarlogs.com/reports/gXpRGKxw6THvmJ1n#fight=24) | 0.91 |
| [fmXd4DQ6VgTnBPHk](https://www.wildstarlogs.com/reports/fmXd4DQ6VgTnBPHk#fight=17) | 0.94 |
| [mWFZzAg9xDKGBLqv](https://www.wildstarlogs.com/reports/mWFZzAg9xDKGBLqv#fight=20) | 0.97 |
| [aHCpzvWbyYXKwgBZ](https://www.wildstarlogs.com/reports/aHCpzvWbyYXKwgBZ#fight=15) | 0.98 |
| [pWB492Q3NCHY8atb](https://www.wildstarlogs.com/reports/pWB492Q3NCHY8atb#fight=52) | 1.06 |
| [YJzAxLh2b4DmGM8q](https://www.wildstarlogs.com/reports/YJzAxLh2b4DmGM8q#fight=50) | 1.12 |

So it keeps the row's armor, and own values above 0 are held for every creature until a log shows one that is followed
(`CreatureProperties`, `honoured/1`). Why is not known: a buff in that fight could hide the difference. Its own health
(1,370,000) is the one the Jabbithole archive lists.

## What stays open

* It is the only creature with an own armor above 0 in the logs. For the other 474 only maximum health speaks, where the own
  value of the same table replaces the default as it stands. That was not enough to take them.
* Raid bosses took more than their row's armor (10407, 50%) predicts: Ohmna about as much as her Tentacles. Armor debuffs of the raid would
  explain it; not checked, nothing changed.
* The Terminite's damage taken (159 to 161, 18 creatures have own values) is not honoured yet.
