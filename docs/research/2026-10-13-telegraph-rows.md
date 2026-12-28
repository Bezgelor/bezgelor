# Telegraph rows: which rows hit (#286)

A spell often has several Spell4Telegraph rows. NexusForever adds one target per row and unit, so
the Esper's Telekinetic Strike (three rows of one shape) hit a lone creature three times per cast
(docs/research/2026-10-12-day-one.md, section (b)). The stop-gap merged rows of identical geometry
into one target. This note replaces it with a rule recovered from the client's own telegraph code
and checked against every multi-row spell in the tables.

## The rule

**In one execution (after the phase filter), if any row has `TelegraphDamageFlags` 0x40, those rows
are the hit areas and the other rows are decals. Without a 0x40 row every row is a hit area, and rows
of identical geometry are one target (the old stop-gap, now only for these).** A unit inside two
different hit areas is still selected twice, as in NexusForever.

Update (2026-12-13): a unit is now one target per execution however many hit areas hold it. A
foe inside both of Paralytic Surge's rows (2888, a square turned 45 degrees, and 2889, a cone,
neither hidden) took its damage and Stun twice and lost 2 interrupt armor at tier 1, where the
tooltip deals the damage once and destroys 1 (issue 1559, `test/combat/paralytic_surge_armor_test.exs`).

Code: `BezgelorWorld.Spell.TelegraphRows` (`hit_areas/1`, `merge_identical?/1`, `classify/1`),
called by `Caster.select_targets/4`. The telegraph positions sent in ServerSpellGo still list every
row (the client places the 0x4000 rows from them; see "Where the client places a drawn row" below
for the 0x1000 rows).

Status: probable (medium confidence). The client shows that 0x40 rows are never drawn, so they exist
for the server; what the server did with the drawn rows is not in the client.

## Evidence from the client (WildStar64.exe 1.7.8.16042)

`TelegraphDamage` rows are cached per spell at load (FUN_14055e180 adds each Spell4Telegraph row's
TelegraphDamage record to the spell's list at +0x60). The record keeps the file layout:
`telegraphDamageFlags` at +0x44, `targetTypeFlags` +0x48, `phaseFlags` +0x4C, `prerequisiteIdCaster`
+0x50, `displayFlags` +0x58, `displayGroup` +0x60.

| Function | What it does with the flags |
|---|---|
| FUN_140546e60 | Spawns the cast's telegraph decals: walks the spell's rows, asks FUN_140542d90, then places each by `targetTypeFlags` (0x1 caster, 0x2 or 0 target, 0x4 and 0x8 other placements), or from the positions the server sent when `telegraphDamageFlags` has 0x1000 or 0x4000; with 0x2000 the start and end times count from the start of the row's phase; 0x40000 ignores `displayGroup` |
| FUN_140542d90 | Spawn filter: **0 when `flags & 0x140`**; then `displayFlags` 0x4 in spell state 2, 0x8 in state 3; then `prerequisiteIdCaster` |
| FUN_1405ca010 | Targeting preview: draws a row when `(flags & 0x40) == 0` and `displayFlags & 0x1` |
| FUN_1405ca390 | Second targeting preview: `(flags & 0x40) == 0` and `displayFlags & 0x2` |
| FUN_14053a210 | Ground-placement preview: skips 0x40, draws only rows with 0x100 (the placement reticle) |
| FUN_14054b1b0 | Draws a placed telegraph: 0x100, 0x4000, 0x800000, 0x1000000 and 0x2000000 change its timing, fill and fade |
| FUN_14054d170, FUN_14054da10 | Size: unless 0x200, the drawn shape grows by the viewer's hit radius |
| FUN_14054cf70, FUN_14054abc0 | Whether to draw for this viewer: from the caster's relation (self, ally, enemy, harmless enemy) and the `spell.*TelegraphDisplay` options, not from a row bit |

A byte scan of the executable for direct tests of the field (`test`/`bt` on `[reg+0x44]`) finds bit
0x40 in exactly three functions (the two previews and the placement preview) and 0x140 in the spawn
filter. Bits 0x20, 0x80, 0x400, 0x800, 0x8000, 0x10000 and 0x20000 are never tested by the
telegraph code; they would be server-side, or unused.

So 0x40 means "never drawn". The ally/enemy question in the issue has a plain answer: rows have no
ally or enemy bit; the client colours and hides telegraphs by the caster's relation to the viewer.

Update (2026-12-26): the colour of some circles does not depend on the caster. FUN_14054cf70 first tests
bit 0x1 of the spell's Spell4Base `telegraphFlagsEnum` (copied by FUN_14055e180, kept on the telegraph at
+0x8c). Set (942 bases), the row decides for everybody: `telegraphSubtypeEnum` 1 and 3 are drawn green, 0
and 2 red. Clear, the caster's relation to the viewer counts as well: a friendly caster's circle has a
colour setting of its own. Bit 0x2 skips the finer display options for an enemy's telegraph. The Proximity
Mine Arming (72840: 1, row 12171 of subtype 1) is green whoever casts it.

### Where the client places a drawn row (2026-12-05)

FUN_140546e60 runs every frame while the spell lives and spawns each row once (spawned rows are
kept by row id at spell +0x240). The spell's state (+0x150) is 2 from its Start or ConfirmCast
(0x14053dd00) and 3 from its Go (0x14053e5a0), so `displayFlags` 0x4 draws while casting and 0x8
after the Go. Where a row goes:

* no 0x1000 or 0x4000: by `targetTypeFlags`, 0x1 on the caster (FUN_140549b90 with the caster's
  unit: it moves with them), 0x2 or 0 on the primary target, 0x4 on the target list;
* 0x1000 without 0x4000: at each InitialPosition (unit, TargetFlags, position, yaw, kept by unit at
  spell +0x350 by 0x14053d890; a Go replaces them) whose TargetFlags share a bit with the row's
  `targetTypeFlags` (TargetFlags 0x2 for a row with 0), fixed there (FUN_140549e10);
* 0x4000: at the TelegraphPositions entry for that row (+0x370).

The Esper's Telekinetic Strike (32893) draws 125 (0x620) on the caster and 133 (0x1220, the same
cone) at the caster's InitialPosition, both while casting. With the caster's InitialPosition in the
start flagged 0x1, a player who moved during the 1.25 s cast saw 133 stay where it began. The
start of a pressed Telekinetic Strike now flags the caster 0x2 only
(`Caster.start_initial_positions/2`); the Go's 0x3 draws 133 where the strike went off. Of the player cast-time spells, it is the only one with a 0x1000 row
beside a caster row of the same shape (a deprecated variant, 32894, aside).

## Evidence from the data

Tables: `TelegraphDamage.tbl` (12,085 rows) and `Spell4Telegraph.tbl` through `tools/tbl_extractor`
(the store's JSON matches the .tbl extraction exactly). 3,894 spells have several rows.

* 0x40 and 0x20 exclude each other: 3 of 12,085 rows have both. In spells with a 0x40 row, 77% of
  the other rows have 0x20 and none of the 0x40 rows. All but one of the 1,949 0x40 rows have
  `displayFlags` 0.
* Same area: 1,005 spells have hidden rows and drawn rows of identical geometry (Telekinetic Strike
  64 / 1568 / 4640, Mind Burst 64 / 9760, Hyper Wave 64 with two preview rows, Quick Strike).
* Larger or wider drawn area: 480 spells. Ice Field, Lightning Field, Grasping Roots, Lateral Slice
  and Trample have four to seven hidden segments, one per phase, under one long decal drawn in
  every phase; Rending Wave and Necrotic Wave draw 15 and 50 degree cones over 4 degree hidden cones.
  If the drawn rows hit too, the hidden rows would add nothing.
* Different shape: 244 spells (a decal circle beside hidden cones, a cross over rectangles).
* Per execution, not per spell: Trample's last phase (0x20) has only its impact circle, a row
  without 0x40, and its damage, crowd control and knockback rows run in that phase. Frenzied Rush's
  damage in phases 2-5 has only its drawn cone. A per-spell rule would make those effects hit nothing.
* 0x20 is not "display only": 1,076 spells have a single row and it has 0x20 (Stalker Tactical
  Strike 1056, Spellslinger True Shot 1568, Medic Vortex); those must hit.
* 0x100 rows are placement reticles: in spells with both, the 0x40 row is the hit (Anti-Grav 'Nades,
  Throw Red Ember Grenade); without a 0x40 row the reticle and its decal are one area (Artillery
  Pulse, Stun Grenade: the stop-gap). Esper Crush (29710) has a single 0x100 row and it is the hit.

### Generalisation

`apps/bezgelor_world/test/spell/telegraph_rows_test.exs` classifies every execution (each phase of a
multiphase spell, the single execution of the others) of every Spell4 with several rows:

| Executions | Count | |
|---|---:|---|
| decided by the 0x40 rule | 3,417 | hidden rows never repeat a geometry |
| all rows different areas, no 0x40 row | 3,516 | every row hits; nothing to decide |
| identical geometry without a 0x40 row | 820 | stop-gap |
| total | 7,753 | 89% without a special case |

Player abilities (Spell4Base `classIdPlayer` set): 1,796 by the flag, 468 distinct, 133 stop-gap.
Where the flag rule and the stop-gap differ (755 player executions), the stop-gap counted a drawn row
whose geometry differs a little from the hidden one as an extra hit. In the class kits (SpellLevel
abilities and the spells they proxy, levels 1-24):

| Class | Ability (level) | Hits per execution, stop-gap / rule |
|---|---|---|
| Engineer | Zap (1): decal drawn 1 unit ahead of the hidden row | 2 / 1 |
| Esper | Concentrated Blade (4): hidden row placed by `targetTypeFlags` 8, decal at the caster | 2 / 1 (its proxies) |
| Stalker | Pounce (7) | 2 / 1 |
| Engineer | Unsteady Miasma (7), Bio Shell (14), Unstable Anomaly (24) | 2 / 1 |
| Engineer | Bolt Caster (8): three drawn lanes, one hidden lane per phase | 3 / 1 per phase (9 / 3 per cast) |
| Esper | Projected Spirit (9), Pyrokinetic Flame (9) | 2 / 1 (Projected Spirit's last phase 3 / 2) |
| Spellslinger | Rapid Fire (12) | 2 / 1 per phase |
| Warrior | Flash Bang (14) | 3 / 1 |
| Medic | Barrier (14) | 3 / 1 |
| Warrior | Bum Rush (20) | 2 / 1 per phase |
| Engineer | Shock Pulse (24) | 3 / 1, 2 / 1 |

These are hits when the target stands in every row; a target outside the drawn extra takes the same
either way. The rest of the level 1-6 kits come out the same: one hit for Telekinetic Strike, Mind
Burst, Crush, Particle Ejector, Electrocute and Hyper Wave; Pulse Blast's damage spell (37302) hits once
per phase with that phase's hidden sector. The day-one damage-per-second figures for the Engineer
(Zap) and the Esper (Concentrated Blade) were measured with the stop-gap and come out a little lower.

## What changed

* `apps/bezgelor_world/lib/bezgelor_world/spell/telegraph_rows.ex` (new): the rule.
* `apps/bezgelor_world/lib/bezgelor_world/spell/caster.ex`: `select_targets/4` uses it;
  `geometry_key/1` moved into the new module and applies only without a 0x40 row.
* Registry: `apps/bezgelor_data/priv/semantics/spell_effects.json`, targetFlags 4 (evidence,
  hypotheses with confidence and counter-evidence, the next experiment).
* Designed values: "Telegraph rows: the rows the client never draws are the hit areas" (NF
  deviation) and "Without a hidden row, rows of identical geometry are one target" (guess).

## Tests

* `test/combat/telegraph_rows_test.exs` (zone): one row (Relentless Strikes, one hit); same geometry
  with a hidden row (Telekinetic Strike, one hit; Hyper Wave with two preview rows, one hit); same
  geometry without one (Precision Strike, one hit); different geometry without one (Gamma Rays: one
  hit per lane the creature stands in); different geometry with hidden rows per phase (Bolt Caster:
  one hit per phase whose hidden lane holds the creature, fewer than the drawn lanes would give).
* `test/spell/telegraph_rows_test.exs` (pure): the rule on synthetic rows and the generalisation
  measure above.
* `test/e2e/class_abilities_test.exs`: the Esper's Telekinetic Strike and the Engineer's Zap and Hyper
  Wave hit the yeti once over the wire; Electrocute at most once per pulse.

## Open questions and the client check

The rule is the server's, and the client only shows what is drawn. In the client (Exile "Tester" or
any class at level 3+, Northern Wilds, a training dummy or any creature):

1. Esper: one Telekinetic Strike at a target. The combat log shows one damage line (the rule and the
   stop-gap) or three (NexusForever).
2. A lane spell whose drawn lanes are wider than the hidden one (Engineer Bolt Caster if available,
   otherwise skip): a target standing in a drawn side lane but not in the phase's hidden lane takes
   no hit from that phase.
3. Stalker Precision Strike or Engineer Whirling Dervish (no hidden row, two identical rows): one
   damage line per hit, or two (would retire the stop-gap in favour of "every row hits").

#293 (interrupt windows longer than the pending cast) is not answered by this work: the client's
telegraph code says nothing about whether a Normal cast with channel columns channels after its cast.
