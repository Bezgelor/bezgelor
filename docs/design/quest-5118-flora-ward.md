# Quest 5118 "The Cries of the Forest": the wards of the Soul Sprouts

Status: **implemented** (2026-12-28, GitHub #2470 and #1677). This note was first written with the ward as an open
question, because the client tables name a ward spell that nothing gives the player. The tables also say, in two other
places, that the use of a sprout is the ward, and a recording of the live game shows the quest from the first ward to
the hand-in.

## What the quest asks

| Objective | Type | Data | Notes |
|---|---|---|---|
| 7341 | 14 (activate target group checklist) | TargetGroup 5967 = Creature2 20201, 20203, 20204, 20205, 20206 (the Soul Sprouts) | count 5, the one step the tracker shows |
| 7344 to 7348 | 12 (SucceedCSI) | 0, TargetGroup 0 | flags 8 (hidden), count 1 each, one map marker each (WorldLocation2 14962 to 14966) |

7341 was counted by the sprouts. Nothing counted 7344 to 7348, so the quest stayed in progress with every sprout used.

## The use of a sprout does its ward step

* **The condition.** Creature2 20201, 20203, 20204, 20205 and 20206 have the activate conditions 17564 to 17568, each "objective
  n of 5118 is not complete" (type 68, not equal, n = 1 to 5) and "5118 is in progress". Objective n is the ward step
  7344 + n - 1. The sprout is shut by its own ward step, so its use is what does the step.
* **The text.** The five texts of the use (LocalizedText 407448, 407449, 407450, 407453 and 407454) say that it casts the
  ward on the Soul Sprout. The cast is the sprout's own (Creature2 `activateSpellCastTime` 2000, spell 59959).
* **The auras.** Five unseen units, "Invis Healing Aura 1" to "5" (Creature2 20207, 20280, 20290 to 20292), can be seen when
  objective n of 5118 is complete, or the quest is achieved or completed (Prerequisites 6466 to 6470). So each ward step is
  done by itself, one for each sprout, and not all five at the end.
* **Only here.** Over all client tables a hidden SucceedCSI with neither `data` nor TargetGroup is found five times, 7344
  to 7348, and a unit whose activate condition asks that such a step is not complete five times, the sprouts.

The rule: `ObjectiveRules.shuts_step?/2`, a hidden step that names nothing (`nameless_csi?/1`) is done by the use of the
unit that this step shuts.

## The recording

Kirsti, "Let's Play WildStar [Part 56]", uploaded 2014-11-23, https://www.youtube.com/watch?v=S7_c_-wqYuo:

| Time | What is seen |
|---|---|
| 4:01 | the first sprout, with a green glow, green mist and notes over it |
| 4:02.5 to 4:04.5 | the prompt "Activate" and a cast bar of about 2 s |
| 4:05 | gold leaves round the sprout, the prompt goes; at 4:05.5 the step is at 20% |
| 4:06.5 to 4:09.5 | the plant still stands there, without glow, mist, notes and prompt |
| 4:40, 8:04 to 8:15, 8:29 | the next three wards |
| 8:53.75 to 8:55.75 | the cast on the fifth sprout |
| 8:56 | the tracker says that the quest is complete and names Matria Paleblossom |
| 15:27 | the quest is handed in to her |

There is no button on the tracker, no item and no other step between the sprouts and the hand-in. The words on the cast
bar are those of an older build, "Healing Ward" where the tables of the last build have "Protective Ward".

## Quests saved before

A quest saved with its sprouts counted has the ward steps open. They also count as steps that finish with the others
(`Info.undriven?/1`), so a save with all five sprouts is ready to hand in as the player enters the world. In a save with
fewer the sprouts whose ward step is open can be used again, and the quest is done when the tracker's step is.

## The spell that nothing gives

Spell4 28431 "Flora Healing Ward- Q5118 - KLW - Tier 1" (Spell4Base 14913 "Flora Protective Ward") is aimed at the ground
(Spell4TargetMechanics 11), takes the five sprouts as its area targets (TargetGroup 2044, 10 m) and has one effect, a RavelSignal
(0x51) with parameter 7391. No item, unit, action bar set, spell effect, reward or virtual item of the client tables grants it,
no objective names it, and the recording does not show it. It reads as left over from an earlier form of the
quest and is not used.

## Places

`designed_spawns.json` stands each sprout at the marker of its ward step (WorldLocation2 14962 to 14966, the places of
QuestDirection 507).

## Not in place

The five auras above, "Invis Soul Sprount Song" (Creature2 22242) and "Invis Forest Voice Marker" (20262) are in none of our
spawn files. They are probably the mist and notes at a sprout before its ward and the brighter light after it, which the
recording shows; no mist or notes were seen in our client. The quest does not need them.

In our client a Soul Sprout has a green outline at all times: before its ward, after it, and after the hand-in. The Elder Soul
Sprout (20342), which has the same model and display group, has it too. In the recording the outline goes with the ward. What
takes it away there is not known.
