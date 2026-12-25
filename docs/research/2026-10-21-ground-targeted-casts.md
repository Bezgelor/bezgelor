# Ground-targeted casts: the point the player places

Owner report, 2026-10-20 (dev server 7ce67108, quest 6667 "Moodoo Voodoo", objective 10488): Fear
Fetish Mojo (Spell4 34610) "starts a ground target circle, then when activated quickly switches the
targeting back to the character, who then does a throwing motion ... and nothing happens". The log has
`Recv: ClientCastObjectiveAbility (23 bytes)`, then `spell4 34610 started; ... target 0`, and nothing
is credited. The server read the packet without its last 96 bits, the position, and cast the spell round
the player.

## How the client aims a spell

Spell4Base `spell4TargetMechanicId` names a Spell4TargetMechanics row (`targetType`, `flags`, 61 rows).
The client copies `targetType` to its spell info at +0x7C and branches on it in several places. Type 4
is a point on the ground: the client shows a placement reticle and keeps the point the player chose at
+0x6D10 of its game object. Every targetType-4 spell checked also names a
`creature2IdPositionalAoe`, a Creature2 called "Invisible Unit for Field Spell Visuals" (4064, 12045,
16623).

| Sender (WildStar64.exe 1.7.8.16042) | Message | What it sends |
|---|---|---|
| 0x14039a0ec, branch 0x14039ab8c | ClientMoveToCast 0x009B instead of ClientCastSpell, when targetType is 4 | client cast id u32, bag index u16, the point (+0x6D10) |
| 0x14039b6fc | ClientCastObjectiveAbility 0x009D | client cast id u32, Spell4 18 bits, target u32, then the target unit's position (+0x11E0) when a unit is targeted, else the point (+0x6D10) |
| 0x140398d32, 0x140399131 | ClientItemUse 0x0943 | ..., the point (+0x6D10) |

All three call 0x1403988d0 first, which makes the client's own spell object for the press, so each
expects ServerSpellConfirmCast (docs/research/2026-10-14-spell-lifecycle.md, #393).

**Layouts.** 0x140093f80 packs ClientCastObjectiveAbility: u32, 18 bits, u32, then 0x1400a89e0, which
writes three floats with 0x14006bd80: 178 bits, 23 bytes (the log's size). 0x140093950 packs
ClientMoveToCast: u32, u16, three floats (144 bits). `oracle.py --pack` runs both pack functions under
emulation, and our readers decode their output (`test/client_oracle/client_cast_packets_test.exs`).
NexusForever has both messages (`ClientCastObjectiveAbility.Position`, `ClientMoveToCast.MoveToPosition`)
and no handler for either.

## Where the client draws the cast

* ServerSpellStart's FieldPosition (struct +0x1C, copied to the spell's +0x160 by 0x1405a51a0) and
  ServerSpellConfirmCast's Position (struct +0xC, the same field via 0x1405a4e60) are the spell's field
  position. ServerSpellGo's PrimaryDestination is stored at +0x180. No reader of +0x180 was found in the
  spell code.
* Telegraphs (0x140541130). The client groups a spell's TelegraphDamage rows by targetTypeFlags
  (index built in 0x140562560) and places each group through 0x140543630 in a mode: mode 0 is attached to
  the caster; mode 1 is the target-placed rows (targetTypeFlags 0x2); mode 3 is at the field position;
  mode 4 is at the server's TelegraphPositions. For a spell of targetType 4 (or 7, 8), mode 1 takes its
  rotation from the primary target and keeps the spell's field position (+0x160) as the shape's position.
  Fear Fetish's circles (Spell4Telegraph 11182 and 4790, 5 m, targetTypeFlags 0x2) are therefore drawn
  at FieldPosition. That was the caster's position, which matches the report: the circle jumped back to
  the player.
* The reticle (0x14053a210, every frame while a targetType 4, 7 or 8 spell is aimed). It traces the mouse
  to the ground, keeps the point at +0x6D10 (the point the messages above send), and draws each of the
  spell's rows with telegraphDamageFlags 0x100 and without 0x40 there (0x140549e10, the point as its
  position). The row's targetTypeFlags are not read: row 11101 (the grenades 35169 to 35182) has the
  caster's flag 1 and is still drawn at the point. The spell's range (+0x6C, +0x70) only sets whether the
  point is valid.
* Field visuals (0x140546e60): a Spell4Visual with targetFlags 0x8 is created at +0x160 with the yaw at
  +0x170. Fear Fetish's visual group (9688) has none, only the caster's VisualEffect 21308 (the throw).
* Missiles (0x140546060 -> 0x1405458e0 -> 0x140545760). A missile starts at the caster for
  Spell4ClientMissile `originUnitEnum` 0 (the primary target for 1, each listed unit for 2 and more).
  0x140545760 then sends one with `targetFlags` 0x2 to the spell's primary target (+0x158), when the
  client knows that unit (0x1403d90d0), and one with 0x4 to each unit of the target list but the
  caster, the primary target and the origin. Fear Fetish's water ball 6558 (origin 0, targetFlags 2,
  20 m/s) therefore flies from the thrower to the primary target, whether a Moodie is hit or not. With
  the caster as the primary target it went nowhere. (An earlier reading here had it fly to the units
  of the target list.)

## The field unit

Retail aimed a ground cast at an invisible unit at the point, its primary target; the server now does
too (`BezgelorWorld.Spell.FieldUnit`).

* **The data.** Spell4Base `creature2IdPositionalAoe` names a Creature2 for 3,045 of the 44,838 bases,
  nearly all of a ground mechanic (mechanic 10: 922 with one, 35 without; 18: 758/32; 19: 830/34). The
  most named are 16623 "Hostile Invisible Unit for Fields (0 hit radius)" (1,945 bases: GOOP Cannon,
  Tether Mine), 4064 "Hostile Invisible Unit for Fields (1.2 hit radius)" (390: Fear Fetish Mojo) and
  12045 "Friendly Invisible Unit for Fields" (63: Voidspring). Their description is "Invisible Unit for
  Field Spell Visuals", `CreationTypeEnum` 10 (a Simple entity), level 1; the model (Creature2ModelInfo
  546 / 2956, display info 21720 / 23539) is `Art\NPC\InvisibleMan\InvisibleMan.m3`: the client
  draws nothing for the unit itself, only what the spell puts on it.
* **The client's side.** No client code reading the column was found (its name appears only as the
  table's column name); the unit comes from the server (ServerEntityCreate) and is named as the
  primary target. ServerSpellStart's PrimaryTargetId (unpacked struct +0x18) goes through 0x1405a51a0
  and 0x140561780 to 0x14053d1f0, which keeps it at spell +0x158 (the caster at +0x154) and looks the
  unit up; for the caster's own spell object, ServerSpellConfirmCast's PrimaryTargetId (struct +0x8)
  replaces it (0x1405a4e60). The missiles fly to it (above); 0x140543460 times a missile's hit on the
  caster to it; mode-1 telegraphs of a targetType-4 spell take their rotation from it.
* **Its rows.** The effect rows aimed at the primary target land on it: Fear Fetish's SummonCreature
  108392 (Creature2 31530 "Moodie Fear Fetish", 10 s; an earlier reading here called it a
  UnitPropertyModifier), Tether Mine's SummonTrap 84108 (the mine), GOOP Cannon's Proxy 176863 and
  Eldan EMP's Proxy 67199 (their proxied spells are cast at it, at the point), Voidspring's Proxy
  85646.
* **Its lifetime** is not in the data. Ours (designed): it goes with its cast's ServerSpellFinish, or
  when the cast ends without running, at most 60 s after it appeared. While the client still draws a circle of a
  cast proxied at it (a row with 0x1000 at the target's InitialPosition: GOOP Cannon's 69964, row 2120, 1 s) it
  stays: the client draws such a row only at a unit it knows (0x140547837, 0x14054b320).

## What the server does now

* The three readers keep the point (`ground_position` in the cast request). The quest handler marks the
  objective press `confirm_cast`, as ClientCastSpell's handler does.
* `BezgelorWorld.Spell.Caster` uses the point only when the spell's targetType is 4
  (`BezgelorData.Store.spell4_target_type/1`, from the newly extracted Spell4TargetMechanics.json). The
  point is pulled back to within the range plus 5 m (designed). The cast's targetTypeFlags-0x2 telegraphs
  are placed and hit at the point. FieldPosition, the ConfirmCast Position and PrimaryDestination name
  the point. Its proxies at the caster or at no unit inherit the point.
* A player's ground cast whose base names a positional unit spawns it at the point, facing as the
  caster, before its ServerSpellStart, and names it as the primary target of the start and the
  confirm; the rows aimed at the primary target land on it, and the casts it proxies at it carry it
  and the point on. It is no telegraph's or AoE's target and not a unit the spell hit (quest
  SpellSuccess). It goes with the cast (designed values: docs/design/designed-values.md).
* The InitialPositions of such a cast's start, confirm and Go name the player as caster (0x1) and the field unit as
  primary target (0x2) at the point. The client draws a row with telegraphDamageFlags 0x1000 at the InitialPosition
  whose flags match the row's (docs/research/2026-10-13-telegraph-rows.md), so with the player named as primary target
  the circle of the GOOP Cannon's shot (2120) was drawn at the player's feet (seen in the client, 2026-12-24; #1446).
* A cast placed at a point with no telegraph takes its telegraph targets by its Spell4
  `spell4AoeTargetConstraintsId` row round the point (`BezgelorWorld.Spell.AoeTargets`, designed:
  hostile units, nearest first, at most `targetCount`).
* SummonTrap (`BezgelorWorld.Spell.Traps`, `BezgelorWorld.Zone.Traps`): the trap unit waits at the field
  unit for the row's duration; the first foe within its reach sets it off, its owner casts its spell
  at that foe, placed at the trap, and the trap is gone (designed).
* A ground cast whose spell names no positional unit and is aimed at no unit still runs its Proxy rows
  aimed at the primary target once, at the point (the earlier stand-in).
* SummonCreature (0x15, `BezgelorWorld.Spell.Summons`, `BezgelorWorld.Zone.Summons`): the row's
  Creature2 (`dataBits00`), `dataBits02` of them, `dataBits03`-`dataBits04` m from where the row
  lands in the direction `dataBits05` degrees round from the caster's facing, on the summoner's
  faction and level, for `durationTime`. Fear Fetish's Moodie Fear Fetish (31530) stands at the
  field unit for 10 s; the row's 10 s still hold the cast's ServerSpellFinish, as before. A
  creature with an encounter script places its own adds (Metal Maw's drones, Grendelus's probes
  and bombs), so its rows are left to the script; a creature's adds go when its fight ends.
* The Tether (CCState 20, `BezgelorWorld.Spell.Tether`): the client takes the length from the
  CCStateSet row's CCStateAdditionalData (`dataBits07`) `dataFloat00`, else GameFormula 988 (10 m;
  0x45de60), and holds its own player within it of the unit ServerEntityCCTetherUnit (0x0881, one
  uint32, handler 0x1403ed870 -> player `+0x50c`, read by the movement update at 0x3a5583) names.
  Tether Mine's 38861 names row 193: 3 m. The server anchors the tether on the trap that set the
  cast off (the cast's `origin_unit`), else the caster; sends ServerEntityCCTetherUnit to a
  tethered player; and ends a tethered creature's moves at the circle. The spent mine stays while
  the 7.5 s tether lasts, its anchor.
* SummonTrap `dataBits05` is a Prerequisite the unit that sets the trap off must meet: Tether Mine's
  29445 is "in none of the class pets' TargetGroups" (Prerequisite type 44 InTargetGroup, now
  evaluated for creature groups).
* Data: `Spell4Base.json` keeps `creature2IdPositionalAoe`; `Spell4AoeTarget.json` (Spell4's
  constraints id) and `Spell4AoeTargetConstraints.json` are new extracts.

## Ground-targeted spells in reach

| Spell | Who | Data | State |
|---|---|---|---|
| 34610 Fear Fetish Mojo (6667, 10488) | quest ability, field unit 4064 | 5 m circles 11182/4790 at the point; Proxy 108390 (telegraph targets, up to 5) casts 46291 (Fluff + CCStateSet) on each; SummonCreature 108392 (31530) at the field unit; water ball 6558 to the field unit | each Moodie in the circle is credited once; the missile has its field unit to fly to; the Moodie Fear Fetish stands at the point for 10 s (zone tests) |
| 36528 GOOP Cannon (6975, 12855) | quest ability, multiphase, 1 s, field unit 16623 | Proxy 176863 aimed at the primary target -> 69964, its 5 m circle 2120 at the point (damage, CCStateSet, type 81) | 69964 is cast at the field unit, at the point |
| 34168 Eldan EMP (6585, 10231) | quest ability, 2 s | Proxy 67199 at the primary target -> 34169, which has no telegraph; its targets come from Spell4AoeTargetConstraints 277 (360 degrees, 5 m, 3 targets, AoE TargetGroup 3353) | 34169 is cast at the field unit and takes the 3 nearest foes within 5 m of the point (AoE TargetGroup 3353 not read) |
| 38860 Tether Mine (Stalker, level 12) | class ability, field unit 16623 | 5 m circles 10894 at the caster, 1961 (the reticle) and 1962 at the point; SummonTrap 84108 at the primary target: mine 26850, 30 s, 5.2 m, casts 38861 (Tether, CCState 20, 7.5 s, AoE constraints 108: 1 unit in 5 m) | the mine appears at the point for 30 s; the first foe in reach (not a class pet) is Tethered to it, 3 m, and can't move farther from it while the 7.5 s last; then the mine goes (zone test) |
| 39134 Voidspring (Spellslinger, level 14) | class ability, field unit 12045 | 10 m circle 2112 (the reticle) at the point; Proxy 85646 at the primary target -> 39261 | 39261 is cast at the field unit, at the point |
| 33366 Mirage (Esper, level 16) | class ability | | outside levels 1-15 |

The other proxy-parent quests of 30e4f948: 6904 Flamethrower (39991) and 7829/7830 Fire Extinguisher
(40940) are targetType 2, a cone from the caster (telegraphs 4704 and 2520, targetTypeFlags 1). They are
not ground-targeted and are unchanged.

## SummonCreature in reach

Counted from the client tables through the links a cast follows (Proxy `dataBits00`/`dataBits01`,
SummonTrap and Proc `dataBits01`):

* **Class abilities of levels 1-15** (the 114 SpellLevel rows at `characterLevel` 15 or less, every
  tier of their bases, 1,026 Spell4): none reaches a SummonCreature row. (The Engineer's and
  Esper's pets are SummonPet, `Zone.Pets`; the Stalker's mine is SummonTrap.)
* **Quest spells of quests of con level 1-15** (their SpellSuccess objectives' spells and the Proxy
  parents of those, the zone quest abilities, and the Spell4 tagged with such a quest, "Q6667 ..."):
  22 reach one. In the 1-15 zones: 34610 Fear Fetish Mojo (6667, the Moodie Fear Fetish, 10 s),
  38222, 38223 and 38224 (6918 Unnatural Selection: the Snoglug Meat, the Spotted Splorg and the
  Veggie Mash at the primary target, no duration: 300 s here), 36553 Release Mapjabbit (6963, 5 s),
  36599 Planting Sani's Explosives (6654, after 3 s, for 2 s) and 36715 Vind Tracking Sense (7023,
  three invisible units 2 m off, 20 s). The other 15 are older, event or test content (Q2860,
  Q3132, Q3185, Q3224, Q3225, Q3626, Q7115, Q9531, Q9592/9593, Q10416/10417).

## Open

* SummonCreature's `dataBits01` (164 values) and `dataBits06` to `dataBits09`: no meaning found.
* SummonTrap's `dataBits03` and `dataBits06` to `dataBits08` (flags; none set on Tether Mine).
* Spell4AoeTargetConstraints `targetSelection` (1 to 5; Tether's and Eldan EMP's are 1, read as the
  nearest; now read for every area spell: docs/research/2026-10-22-aoe-target-limits.md) and the AoE TargetGroups (Spell4Base `targetGroupIdAoeGroup`; Tether's base names none,
  Eldan EMP's 3353 is not read).
* Prerequisite InTargetGroup for faction and race groups (0x3b4a20 not read).
* Client testing: whether the water ball now flies to the point, the circle stays there, the Moodies
  flee, the Moodie Fear Fetish stands at the point for 10 s, and the Tether Mine's mine shows,
  tethers the first foe and holds it within 3 m. Bot runs prove the server side only.
