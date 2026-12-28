# Quest 5118 "The Cries of the Forest": the Flora Protective Ward (design note, open question)

Status: **not implemented**. The client tables name the ward and what it hits, but not how the player gets it,
how it is aimed, or which objective a cast credits. Modelling it now would be a guess, so this note records the
evidence and the questions that decide it. Drill that found it: day one, Exile medic, quest 5118 (Whitevale,
level 23), objectives 7344 to 7348 reported `{:unsupported, "objective type 12, data 0, TargetGroup 0"}`.

## What the quest asks

| Objective | Type | Data | Notes |
|---|---|---|---|
| 7341 | 14 (activate target group checklist) | TargetGroup 5967 = Creature2 20201, 20203, 20204, 20205, 20206 (the Soul Sprouts) | count 5 |
| 7344 to 7348 | 12 (SucceedCSI) | 0, TargetGroup 0 | flags 8, count 1 each, one map marker each (WorldLocation2 14962 to 14966); texts "Place protective wards on Elder Tree saplings" / "Use Flora Protective Ward on trees" |

Quest2 5118 has no reward row granting a spell or item, and `virtualItemPushedObjectiveFlagsEnum00-03` are all
`0xFFFFFFFF` (no virtual item pushed for any objective).

## The ward

* Spell4 28431 "Flora Healing Ward- Q5118 - KLW - Tier 1", base Spell4Base 14913 "Flora Protective Ward"
  (name text 173798). Cast time 2000 ms, no action bar tooltip, `targetGroupIdCastGroup` 0.
* Base: Spell4TargetMechanics 11 (targetType 4), `creature2IdPositionalAoe` 4064 ("Invisible Unit for Field
  Spell Visuals"), `targetGroupIdAoeGroup` 2044 (display string 173799), which holds the same five sprouts as
  TargetGroup 5967. Spell4AoeTargetConstraints 110: 360 degrees, 1 target, 10 m.
* Its only effect (Spell4Effects 48885) is a RavelSignal (0x51) with parameter 7391: a server script's
  business, nothing in the tables says what the script does.

## Question (a): does anything give it to the player?

Checked by scanning every client table for the ids 28431, 14913, the text ids 173798/173799 and the signal
parameter 7391. Nothing grants it:

* no Item2/ItemSpecial `spell4IdOnActivate`, no Creature2 activate spell (the sprouts' own is 59959, the generic
  quest "Activate"), no ActionBarShortcutSet entry, no AddSpell/Proxy effect, no Quest2Reward, no pushed
  virtual item, no SpellSuccess objective naming it (7344 to 7348 are type 12 with data 0);
* the other matches for those numbers are unrelated columns that happen to hold the same integer.

So, unlike Q6440 (ActionBarShortcutSet 271) and Q6672 (a pushed virtual item and an InSubZone prerequisite),
there is no link at all. How a retail player cast it is not in the tables. 93 of 140 SpellSuccess objectives are
in the same position (docs/research/2026-10-20-quest-ability-links.md); the server's answer for those, the quest
tracker button (`Quest.Abilities`), is keyed by an objective-to-spell link that 5118 does not have.

## Question (b): how the server credits a SucceedCSI for a cast near units

* `ObjectiveRules`: a SucceedCSI is credited by an activate on a unit of the objective's TargetGroup (the NPE
  guide, `Tutorial`) or, for a trail, by reaching the marker (`trail?/1`).
* `Quest.ZoneAbilities` (`quest_zone_abilities.json`, `tools/quest_zone_abilities.py`) links an objective to a
  spell and credits a cast within `radius` of the objective's nearest unused unit. Its two rules do not match 28431:
  the cast-group rule needs a player tooltip and `targetGroupIdCastGroup` (28431 has neither; it uses an AoE
  group), and the zone rule needs an InSubZone cast prerequisite (28431's prerequisite is the generic
  Prerequisite 1). Relaxing either to admit it would be a new rule fitted to one quest.

## Question (c): what the bot would need

A known way to cast a spell that is on no bar: the quest tracker button exists for linked objectives, so the
bot needs the server to link 28431 to the five objectives first; then a target position (the spell is
positional, mechanism 11) within 10 m of the right sprout. None of that can be decided from the data.

## Evidence that does help

Each sprout is tied to one ward objective by its activation prerequisites. Creature2 20201, 20203 to 20206 use
Prerequisites 17564 to 17568, each "quest 5118 objective index n is NOT complete" (type 68, NotEqual, value
n = 1 to 5) and "quest 5118 is in progress". So sprout n can be activated while ward objective n (index n,
7344 + n - 1) is open, and the sprouts and the ward objectives are paired one to one. (The unit's visibility,
Prerequisite 6546, is quest 5118 in progress.)

`designed_spawns.json` stands each sprout at the marker of its ward objective (WorldLocation2 14962 to 14966, the
places of QuestDirection 507).

## Open questions (an owner or a client check decides these)

1. How does the player cast the ward: a tracker button, a bar, an item? Nothing in the tables says. A recorded
   retail session or the client's quest-tracker code for objectives with flag 8 and no data would.
2. What does RavelSignal 7391 do: complete the nearest open ward objective, or activate the sprout? The
   sprouts' NotEqual prerequisite suggests the ward objective is completed first and the sprout's activate
   then runs only while its ward is open, which looks backwards, so the script's effect matters.
3. Is the cast aimed at the ground (mechanism 11) and credited to the sprout within 10 m of the aim point, or
   credited by distance to the caster?

If the owner settles 1 to 3, the smallest change is a `quest_zone_abilities.json` entry per ward objective
(spell 28431, radius 10 m, provenance "designed" with this note as basis) and a unit-pairing by sprout n and
objective index n; the bot then casts through `CastObjectiveAbility` at the paired sprout.
