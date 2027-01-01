# Abilities and AMPs, levels 31 to 50

What a character of each class gains from level 31 to 50, and how much of the whole level 50 kit the server runs. It
follows `docs/design/abilities-amps-26-30.md`.

## Summary

* **No level from 31 to 50 brings an ability by itself.** `SpellLevel` has no row for any class from level 26 to 49, and
  at level 50 only two abilities per class that ask for the Primal Matrix. A character of level 31 and more has the
  abilities of level 25.
* **What the levels bring** is one point of AMP power and one ability tier point each, and the last three tier indexes.
* **The third AMP ability fits at level 42.** The three AMPs that give an ability cost 39 power with what opens their
  rings, which is the power of level 42.
* **The server runs at least one effect of every ability and of every AMP of the six classes.** 12 of the 384 ability and
  tier pairs, and one of the 522 AMPs, have an effect that is left out.
* **The two Primal Matrix abilities of each class are never given to a character**, because the board is not built (#3273).

| Level | AMP power | Tier points | Opens |
|---|---|---|---|
| 31 | 28 | 22 | |
| 35 | 32 | 26 | tier index 7 |
| 40 | 37 | 31 | tier index 8 |
| 42 | 39 | 33 | all three AMP abilities at once |
| 45 | 42 | 36 | tier index 9, the highest |
| 50 | 47 | 41 | |

## Coverage per class

An ability counts twice, at tier index 1 and at 9. "Complete" means that every effect row the spell leads to is run; it
does not mean that the numbers are right. The figure is in `docs/community/test-reports/class-kits.json`.

| Class | Abilities x 2 | AMPs | Act | Complete | Coverage |
|---|---|---|---|---|---|
| Warrior | 64 | 87 | 151 | 151 | 100% |
| Engineer | 64 | 87 | 151 | 149 | 98.7% |
| Esper | 64 | 87 | 151 | 145 | 96% |
| Medic | 64 | 87 | 151 | 147 | 97.4% |
| Stalker | 64 | 87 | 151 | 151 | 100% |
| Spellslinger | 64 | 87 | 151 | 150 | 99.3% |

## Findings

### Never given to a character

Atomic Slash (87964) and Rive (88012), Electro-Drill (87977) and Portable Black Hole (88033), Locus of Power (87947) and
Epiphany (88558), Nerve Induction (88169) and Fusion Probe (88568), Maelstrom (88168) and Nano Spike (88219), Magnum
(88040) and Sigil of Recovery (88020). Their `SpellLevel` rows ask for fields of the Primal Matrix (prerequisite types
292 and 11).

### Effects that are left out

| Effect type | Rows | Where |
|---|---|---|
| 24 ForcedAction | 149361 | Spellslinger AMP 279, Shock & Awe: its buff 61345 (5 s, one use, spell group 333) |
| 55 ModifySpell | 228666 | Esper, Reverie, Mental Boon and Mending Banner lead to 87375, a rune set's spell (group 634) |
| 55 ModifySpell | 231994 | Medic, Fusion Probe: the marker 88570 (group 784) |
| 142 | 230482, 230750 | Engineer, Portable Black Hole: its field (88034, 88150) |
| 148 | 228254, 228261 | Medic, Barrier: 41369, 60238 (5 s) |

The first is the one a player can notice: Shock & Awe puts its Empower on, but the certain critical hit it stands for is
not applied. The other rows stand beside effects of the same ability that do run.

### AMPs that do nothing

None of the 522 AMPs of a class. 23 of them are only a marker on the player: for each one, the effect rows of another
spell or the server's own code ask for it. That was looked up once in the tables and is not part of the test.

The client's table has 374 more that belong to no class: 126 of them have no spell, and
11 have one of which nothing runs (121, 211 to 213, 513, 514, 535, 612 and 913 to 915). All but four have an empty title;
several are marked as deleted or deprecated in the client's own descriptions. Of the four with a title, Emergency
Response (680) and "???" (733) have no spell.

`test/ability/amp_coverage_test.exs` keeps the list of AMPs whose procs nothing sets off; all are of no class too.

## Tests

* `apps/bezgelor_world/test/ability/amps_abilities_31_50_data_test.exs`: power, points, tier indexes, the abilities per
  level, the third AMP ability.
* `apps/bezgelor_world/test/ability/class_kit_coverage_test.exs`: the figure above, and that nothing in the kit is idle.
* `apps/bezgelor_world/test/combat/class_kits_50_test.exs` (tag `:sweep`, about 20 minutes): every ability at both tiers is cast
  in a zone and has to start, and every AMP that asks for nothing has to be on the player. It prints the casts of which
  nothing was seen.

## Not checked

* The live sweep has not run yet, so the findings above come from the tables and the code alone.
* Whether the numbers of an effect are right.
* Abilities and AMPs in a running client at these levels.
