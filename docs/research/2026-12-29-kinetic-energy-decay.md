# How a Warrior's Kinetic Energy runs down

GitHub #4163 (a player's report) and #3180. The client's tables have no rate: its texts say that Kinetic Energy "decays
over time" (500714) and "does not decay during Overdrive" (479569), and UnitProperty2 117 scales the decay. The retail
rule is in the combat logs on wildstarlogs.com.

## Source

Each event of a retail log carries the resources of its source and target, among them `classResource` and
`maxClassResource` (1000 for a Warrior), with a time in milliseconds. A gain is a `resourcechange` event of type 2 with
the amount offered, also when the Warrior is already at 1000. 1,151 downloaded raid and dungeon fights hold 884
Warriors' series (some fights were logged by more than one player, so they are not all independent).

Augmented Blade and Power Link drain Kinetic Energy by a clock of their own (5 for each stack, 40 at eight). Warriors
who show other steps than the ones below are left out of the counts of the first step and of spending.

## What the logs show

| Question | Result |
|---|---|
| Step | 40 at 800 or more, 30 below. Of 539 runs from 1000 down to 400 or less without a gain between, 495 hold only values of the path 1000, 960, 920, 880, 840, 800, 760, 730, 700 ... 10, 0; 139 (the ones with few samples) would also fit 30 throughout. 1000, 920, 800, 700 in one run cannot be steps of 30. The step at exactly 800 is 40 (760 follows, not 770) |
| Period | 250 ms (fitted per run: median 252, 80 % between 246 and 256) |
| First step | 1.5 s after the last gain (seen 1.49 to 1.68 s after the gain's event in 80 % of 160 runs, median 1.59) |
| A gain at 1000 | Restarts the wait. Of 109 first steps after such a gain none came before 1.3 s, and Warriors stay at 1000 for as long as they build |
| Spending | Does not restart it: in 25 of 25 cases of an ability spending 100 or more once the drain had begun, the next step came within 249 ms |
| Overdrive | Holds it (1000 for 8 s without a gain). When it ends the drain goes on with the next step, not after a new wait: 1000 to 960 after 91 ms, 201 to 171 after 246 ms, 281 to 251 after 264 ms, with the last gain 8 to 15 s back |
| Decay modifiers | Steps of 32 and 24 (times 0.8), 36 and 27 (times 0.9): the factor applies to both steps |
| A hit without damage | A builder's hit logged with an amount of 0 (hit type 9) comes with its gain as often as one that did damage (24 of 34, against about two thirds) |

Runs to look at: <https://www.wildstarlogs.com/reports/QrZd6nHVvK3LBNRt> fight 4 (three gains at 1000, then 920, 800, 700,
610, 550, 520, 400, 310, 280, 100, 70, 0), <https://www.wildstarlogs.com/reports/fCcMh4B6QjRAW1xk> fight 12,
<https://www.wildstarlogs.com/reports/16kz8dDrhaJjy3YG> fight 63.

## What it does not show

* Whether a builder that hits nobody gives anything: the tooltips say "if an enemy is struck", and we follow them.
* What death does to Kinetic Energy.

The player who reported it confirms the 1.5 s, the restart by every gain and 30 every 0.25 s, and does not know whether
the drain was faster at 800 or more. The 40 there rests on the logs alone.
