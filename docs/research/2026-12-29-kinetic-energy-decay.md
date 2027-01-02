# How a Warrior's Kinetic Energy runs down

GitHub #4163 (a player's report) and #3180. The client's tables have no rate: its texts say that Kinetic Energy "decays
over time" (500714) and "does not decay during Overdrive" (479569), and UnitProperty2 117 scales the decay. The retail
rule is in the combat logs on wildstarlogs.com.

## Source

Each event of a retail log carries the resources of its source and target, among them `classResource` and
`maxClassResource` (1000 for a Warrior), with a time in milliseconds. A gain is a `resourcechange` event of type 2 with
the amount offered, also when the Warrior is already at 1000.

1,151 downloaded raid and dungeon fights hold 884 Warriors' series. Fights logged by more than one player are counted
once: a series that shares at least three, and at least a fifth, of its runs of six gains (ability and energy, with four
different energies or more) with a longer one is left out. That takes out 143 and leaves 741.

Two things in the logs mislead:

* **Absorb events** (`applyabsorb`, `removeabsorb`) do not carry the real value. `removeabsorb` reads lower than the other
  events of the same millisecond, often by hundreds, and the next event has the old value again. They are left out
  everywhere below. They were nearly all of what looked like first steps sooner than 1.3 s after a gain, and like
  abilities that spend 200 or more.
* **Augmented Blade and Power Link** drain by a clock of their own (5 for each stack, 40 at eight). The 301 series with
  other small steps than 40 and 30 are left out of the count of the first step.

## What the logs show

| Question | Result |
|---|---|
| Step | 40 at 800 or more, 30 below. Of 799 runs that start at 1000 and reach 400 or less without a gain between, 481 fit 40 and 30 and rule out 30 throughout, 178 (few readings) fit both, none fits only 30 throughout, and 140 fit neither (decay modifiers, Augmented Blade). From exactly 800 the next value is 760 in 442 cases and 770 in 8, all 8 in series with a drain of their own |
| Period | 250 ms (fitted for 547 runs: median 252, 80 % between 247 and 256) |
| First step | 1.5 s after the last gain: of 175 first steps none came before 1.3 s, 150 came between 1.3 and 1.9 s (median 1.58), 25 later |
| A gain at 1000 | Restarts the wait: 103 of those 175 follow a gain at 1000, none before 1.3 s, 87 between 1.3 and 1.9 s |
| Overdrive | Holds it (1000 for 8 s without a gain). When it ends the drain goes on with the next step, not after a new wait: after 69 ends with the last gain more than 1.6 s back, the next lower reading came within 300 ms in 51, later in 12 (1.56 s at most) and not at all in the log in 6 |
| Decay modifiers | Steps of 32 and 24 (times 0.8), 36 and 27 (times 0.9): the factor applies to both steps |
| A hit without damage | A builder's hit logged with an amount of 0 (hit type 9) comes with its gain in 20 of 28 cases, one that did damage in 1,454 of 2,459 |
| Death | Empties it. Of 72 Warrior deaths, 37 with energy left have a reading 70 ms to 3 s later: all 37 are 0. Readings within 70 ms still show the old value (14 of 14) |

Runs to look at: <https://www.wildstarlogs.com/reports/QrZd6nHVvK3LBNRt> fight 4 (three gains at 1000, then 920, 800, 700,
610, 550, 520, 400, 310, 280, 100, 70, 0), <https://www.wildstarlogs.com/reports/fCcMh4B6QjRAW1xk> fight 12,
<https://www.wildstarlogs.com/reports/16kz8dDrhaJjy3YG> fight 63.

## What it does not show

* Whether a builder that hits nobody gives anything: the tooltips say "if an enemy is struck", and we follow them.
* A quick revival. No Warrior in the logs is back, with energy at the death that would not have drained by then, sooner
  than the 9.25 s 1000 takes to drain. That the energy is still 0 then is inferred.
* Whether a loss restarts the wait. An earlier version of this note said that spending does not, in 25 of 25 cases; those were
  `removeabsorb` readings, not abilities. Without them no reading drops by 200 or more within 0.5 s to one of 70 or more. The drains
  of Augmented Blade and Power Link point both ways. After the last of their small steps the next step of 40 or 30 came
  within 301 ms in 16 of 19 cases and after about 1.5 s in 3. But in 34 of 37 runs with 40 lost every 250 ms from the
  start, the loss did not grow to what both drains together would take once the 1.5 s were over. The server restarts
  nothing on a loss and adds the drains.

Other classes at death, in the same way (readings 70 ms to 3 s after a death with some left): Volatility 0 in 19 of 19,
Psi Points in 21 of 22, Actuators in 34 of 36, Suit Power in 56 of 58, Spell Power in 25 of 27; Focus is unchanged in all.
The server leaves these resources as they were.

The player who reported it confirms the 1.5 s, the restart by every gain and 30 every 0.25 s, and does not know whether
the drain was faster at 800 or more. The 40 there rests on the logs alone.
