# Kill experience: the creature's own XpMultiplier

`Creature2OverrideProperties` gives 680 creatures of Creature2 their own XpMultiplier (UnitProperty2 131). Our server read it
for Combat challenges only; kill experience, quest kill objectives and quest item drops used
Creature2ArcheType x Creature2Difficulty x Creature2Tier. 641 of the 680 are below that product, 39 above, 3 are 0.

| Who | Own value | From archetype, difficulty and tier |
|---|---|---|
| Named quest bosses of the open world, Superiors (nearly all of the 114 creatures in our world spawns) | 0.4 | 1.75 |
| Hagus the Colossus, Prime | 1.65 | 3.2 |
| Creatures of adventures (Crimelords of Whitevale, the Siege of Tempest Refuge, Hycrest) and other instances | 0.05 to 0.7 of the product | up to 25 |
| Creatures of archetype 27 (Fragment Zero's Brawlers and Fighters among them) | 0.015 to 0.12 | 0 |

## The recording

Menelamdir, "WildStar Part 3 - Revenge Served Cold" (November 2018, Exile, Camp Icefury in Northern Wilds). The chat's Loot
channel writes the experience of each kill, the target frame gives name and level. The player is level 8, so every row is
two levels below the player:

| Creature | Level | Difficulty | XpMultiplier | Chat | Per 1.0 |
|---|---|---|---|---|---|
| [Dominion Swordsman](https://www.youtube.com/watch?v=oHHbHPAMOIE&t=914) (11951) | 6 | Challenger | 1.0 | 120 | 120 |
| [Dominion Blasterbot](https://www.youtube.com/watch?v=oHHbHPAMOIE&t=844) (12525) | 6 | Challenger | 1.0 | 120 | 120 |
| [Dominion Ultrabot](https://www.youtube.com/watch?v=oHHbHPAMOIE&t=1035) (12526) | 6 | Superior | own 0.4 (1.75 without) | 48 | 120 |

0.4 x 120 = 48 exactly. The Superior's 1.75 would be 210. Player and creature levels are the same in all three rows, so the
level difference cancels out.

A second recording shows the same value used elsewhere: a Vishal-Dagh Alpha, a Superior with 0.4 of its own, weighed 0.4 in the
challenge Bleeder of the Pack (https://www.youtube.com/watch?v=bMhf3yv4yYI&t=1655).

## What follows it

- Kill experience: measured above, in the open world. No recording shows a kill in an adventure, so there the product of archetype,
  difficulty and tier still counts (`KillExperience.for_kill/4`).
- Combat challenges: measured before, unchanged.
- Quest kill objectives: not measured with such a creature. A Carbine developer said in 2014 that quest credit "is directly tied to
  the amount of XP you earned killing it" (2026-10-12-quest-audit.md, B13).
- Quest item drops: our own rule (the XpMultiplier rounded, at least 1), which now rounds the creature's own value.

## The base

The recording pays twice the plain award: "Final Farewell" gives 152 where the table and older recordings have 76, and the
Signature bonus, a quarter of the plain award, is an eighth of what the chat shows (15 of 120, 38 of 304). So a Challenger of
level 6 is worth 60 to a player two levels above it. The first rule, 1% of the player's level and 60% for two levels below, gave
29 there.

The rule used since (`KillExperience`: a base for each creature level and a multiplier for each level difference, from network
sniffs) gives 86 x 0.7 = 60, and 86 x 0.4 x 0.7 = 24 for the Ultrabot: the recording's 120 and 48. The two sources are
independent.
