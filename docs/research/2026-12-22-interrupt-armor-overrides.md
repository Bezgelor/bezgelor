# Interrupt armor: the creature's own value

`Creature2OverrideProperties` gives 1,190 creatures their own InterruptArmor_Threshold (property 44): 499 have -1 (can't be
interrupted), 201 have 0, the rest 1 or more. Our server read none of them and used
CreatureLevel x Creature2ArcheType x Creature2Difficulty x Creature2Tier for every creature. For 1,049 of the 1,183 that are
in Creature2 the two differ: raid and world bosses had 12 points instead of -1.

## Which one retail used

**Jabbithole archive** (client add-on uploads, 2014 to 2016; it lists the interrupt armor per creature). Entries are matched to
Creature2 by name, level and maximum health, because their ids are not Creature2 ids. Of the entries whose creatures all have
an own value, and for which the archive recorded combat stats (an assault power above 0):

| | Entries | Own value is the one listed | The rows' value is |
|---|---|---|---|
| Creatures with an own value | 439 | 402 (92%) | 72 (16%) |
| of these, own value -1 and listed as -1 | 144 | | |
| Creatures without one | 7,750 | | 7,632 (98%) |

90 more entries have no recorded assault power; 14 of them list the own value and 34 the rows'. They mostly list 0 for
everything, so they are left out as not recorded.

The 37 that disagree are mostly one of two kinds: a creature with an own 1 that the archive lists with the rows' 2 (Jarak,
Darkwitch Gurka, Overseer Drift-Catcher), which could be an older build, and a creature with -1 listed with a small number (Agent
Vadim, Mordechai Redmoon, Dreadphage Ohmna), as in a phase where it can be interrupted. Neither is proven.

**Retail captures** (NexusForever world database, final live era, stat 21). 47 captured spawns belong to a creature with an own
value:

* 29 with an own value of 0 or more: all 29 were captured with exactly that value.
* 18 with -1: all were captured with 0. The archive lists twelve of these spawns' creatures with -1: Buzzbing Hive, the Clones of Stormtalon,
  of the Darkspeaker, of the Bosun and of the Forgemaster, Koral the Defiler, Access Guardian Y-83 (the Bosun and Koral have a second
  entry with 0, without combat stats). The other six are raid holo-targets, which it doesn't have. We read the captured 0 as the points the unit had and -1 as its maximum, which
  the client takes from the same table. This is a reading, not a measurement.

## The rule

1. An instance encounter whose data states an armor: its script decides, as before.
2. An own value below 0: the creature can't be interrupted, also where the spawn was captured with 0.
3. A captured value.
4. The own value, 0 included.
5. Without one, the rows' value for a creature with a difficulty.

Scripts that open an interrupt window set the armor for its length and put -1 back afterwards (`:set_interrupt_armor`). They
work as before. Of the encounter modules that react to an interrupt (`on_interrupted`), none depends on a creature that was
interruptible only because its own -1 was ignored.

## Recharge

RechargeTime (45) and RechargeCount (46) are read the same way: the creature's own value (364 and 712 creatures) or the rows', which
give 3 or 5 s and as many points as the creature has armor. Of 411 creatures with an own threshold above 0 and an own
count, 367 get everything back at once. Examples: Kythria 3 points after 10 s, Gorganus Rex 2 of 12 every 3 s.

The two properties have only the client tables as a source. Open: when the timer starts (we count from the last point taken),
what a count of 0 means (Cuboar 62218, Malfunctioning Gear 55066; we give back 1 point), and Greenbough Guardian (30831), whose own time
is 5 ms, which looks like 5 s typed in the wrong unit and is used as it stands.
