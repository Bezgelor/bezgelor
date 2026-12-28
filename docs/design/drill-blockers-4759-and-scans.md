# Drill blockers: quest 4759 and the scientist scan missions

Two findings from the 2026-11-05 drills (quest 4759 in round 20261105T205627-f28fd9d7, d02) and the
scientist lane of round 20261105T171827-f28fd9d7 (exile-medic-scientist@25-30).

## 1. Quest 4759 (Last-Second Support, level 14): the sequential objectives wait on quests

**Evidence.** Objectives of 4759 (`quest_objectives.json`): 7017 and 7018 are CompleteQuest (type 24)
objectives whose data name quests 4954 (Kit Brinny, giver 19203) and 4955 (Matthias Black, giver 19102);
7019 is CompleteQuest 4761. Objective 6575 (talk to creature 19654, the bloody corpse of "Daniel Bronson",
flags 0x13) is sequential (flag 0x2), so it waits on 7017 and 7018. The drill's quest log at the end read 7017
and 7018 at 0, so 6575 could never credit: 75 talks at 19654 all read `progress 0 -> 0`. The drill's chain was
4944, 4947, 4967 and then 4759: quests 4954, 4955 and 4761 were not in it, because the chain followed the
preq fields and the Prerequisite entries, and not the CompleteQuest objectives of the quest itself.

**Class: data-chain (our planner), i.e. a bot-side gap.** The server's rule is right: a sequential objective waits
on the one before it. The chain that prepares the character, and the drill planner that copies it, left out the
quests the required objectives complete. The bot's own handling of type 24 is a no-op (it cannot complete
another quest), so the chain is the only place this can be fixed.

**Fix (branch `fix-drills-4759`).** `BezgelorWorld.Quest.Chain` adds the quests of a quest's non-optional
CompleteQuest objectives to its direct requirements. `tools/levelling/round.py` (`prereq_chain`) does the same,
reading `quest_objectives.json` through the new `DrillData.objectives`. On the real data the planner now gives
`[4944, 4947, 4967, 4954, 4955, 4761]` for 4759. Tests: `test/quest/chain_complete_quest_test.exs` (2),
`tools/levelling/test_drill.py` (two new cases in `ChainTest`).

**Not yet checked.** Quest 4954's own objective is CompleteEvent 85, a holdout at its marker (14672,
`BezgelorData.QuestHoldouts`): the bot has to kill three waves there.

The scout of the 30-35 round hit the same blocker for the same reason.

## 2. The scientist scan missions (exile-medic-scientist@25-30): eight stuck

Scan missions (type 2), and ScanChecklist missions (type 14), count only the creatures the server derives as
their targets (`BezgelorData.Paths.scan_targets/1`). The tables link no creature to a scan mission, so the
targets are derived from creature names: "M<id>" tags when they exist, otherwise "name holds the first word
of the title" (`guess (name holds 'X')`). Of the 18 missions tried, the guessed ones that completed (1305,
1106, 1293, 814) show the guess is often right; the stuck ones show it is not always.

| Mission | Type | Targets (basis) | Cause | Class | After this branch |
|---|---|---|---|---|---|
| 777 | 2 | 7 (guess 'Silversnout') | two credits, then the time ran out; the bot fought its own Scanbot (12664) twice for 10 s | bot | the Scanbot is no longer cleared; more time for scans |
| 780 | 2 | 3 (guess 'Frost') | 61862 scanned four times, no credit; the bot stopped at four misses in a row, before 19892 and 19893 | bot | tries the other candidates |
| 782 | 2 | 1 (guess 'Tundra', 19949) | 19949 scanned four times, no credit; one candidate only | data | stays stuck |
| 1103 | 2 | 10 (guess 'Lopp') | 24935 scanned three times, 25403 once, then stop; 8 candidates unused | bot | tries the others |
| 1107 | 2 | 1 (guess 'Icecrackers', 24068) | 24068 scanned four times, no credit; one candidate | data | stays stuck |
| 1302 | 14 | 4 (guess 'Ikthian') | 26472 scanned four times; 26522, 41279, 41280 never tried | bot | tries the others |
| 1331 | 14 | 10 (guess 'Calmwater') | 26127 scanned four times; 9 candidates unused | bot | tries the others |
| 3058 | 2 | 2 (guess 'Terros') | 35441 scanned twice, 46098 once; the stop came first | bot | tries 46098 |

*Fix (branch `fix-drills-4759`).* `BezgelorWorld.DayOne.Bot`: a creature whose scans gave no credit three times
is dropped from the candidates, and the loop ends when none is left (`scan_candidates/3`, tests in
`test/bezgelor_world/day_one/scan_targets_test.exs`). The Scanbot (12664, the default profile's creature)
is not a unit to clear at a scan site (`clearable_site_unit?/1`).

*Left open (data).* 782 and 1107 have one guessed creature each, and it is not a scannable one, so no scan
can complete them. Options:
1. **Mark the guess-only missions with one candidate as unsupported** (as 778 and 779 are): the drill names the
   gap, and the lane goes on. Cheapest; honest.
2. **Hand-tag the scannable creatures of these missions** from the retail scan captures or a recording of the
   mission, into `path_mission_targets.json` with basis "reference (recording)". Accurate, needs someone to
   scan in a client.
3. **Derive from the mission's area**: every creature near the mission's WorldLocation2 that is not a player
   or a vendor. Wider than the name rule; it would make many missions "guess" with more candidates, and the
   bot would scan the wrong ones for longer.

Our lean: 1 now, and 2 for the missions that matter for levelling (782 and 1107 are level 26 and 26).

## 3. Quest 4759 again (drill 20261105T221050-ae7695dc): 4761 was never taken

**Evidence.** The chain was 4944, 4947, 4967, 4954, 4955, 4761, then 4759. Completed: 4944, 4947, 4967, 4954
(about 508 s), 4955. Accepted and never taken: 4761. 4759 was accepted at 335 s; its talk 6575 was recorded
stuck at 487 s, after its three attempts, which all ran before 4954 and 4955 were done. The run reached level
19 (the target, highest con level 14 + 5) and stopped as `reached_target`.

**Causes, three of them.**
1. **The order.** Quest 4761 (the corpse's quest, giver 19654) is gated by Prerequisite 6256: QuestObjective 68
   Equal, quest 4759, value 2, i.e. 4759's talk (objective 2) is done. So 4761 can only follow 4759's talk, which
   can only follow 4759's acceptance. The planner put 4761 before 4759, because 4759's objective 7019 (CompleteQuest
   4761) pulls it in as a requirement, and the rule's own reference to 4759 was dropped as "the drilled quest".
   The same holds for 4955, whose Prerequisite 5836 needs 4759 accepted. *Class: data-order (our planner).*
   Fix: `tools/levelling/round.py` `follow_on` puts those members after the drilled quest; the drill's `only`
   list is chain + quest + followers. On the real data: chain `[4944, 4947, 4967, 4954]`, then 4759, then
   `[4955, 4761]`. Tests: `FollowOnTest` in `tools/levelling/test_drill.py`.
2. **The attempts.** Sequential talk 6575 waited on 7017 and 7018 (CompleteQuest 4954 and 4955). The bot's wait
   rule counted a CompleteQuest as a "quiet" predecessor, so it attempted the talk anyway and gave it up after
   three tries. *Class: bot.* Fix: `waiting_on_active_quest?/2`: a talk behind an accepted sub-quest is not
   attempted; the quest counts as quiet while that holds, so the bot works on the sub-quests first.
   Tests: `test/bezgelor_world/day_one/sequential_wait_test.exs`.
3. **The stop.** The bot ended the run when the level reached the target, although the drilled quest was open.
   *Class: bot (the drill's stop rule).* Fix: `reached_target_done?/1`: the target level ends a run only when the
   quests it was drilled for (`stop_after`) are completed; otherwise the run goes on to its time budget, and the
   result is `stopped`. Quests without a `stop_after` end at the level, as before.

**Drill to rerun.** 4759 (exile warrior, overkill, 60 min) with the new planner, which gives `only` =
`[4944, 4947, 4967, 4954, 4759, 4955, 4761]`: the chain, the drilled quest, then its followers. Expect 6575 to credit after 4955 is done,
then 4761 to be accepted from 19654, then 7019 and the quest's completion.

## 4. Quest 4759, third drill (20261105T234005-7a61a724): the talk waited too late

**Evidence.** 4944, 4947 and 4967 done by 326 s; 4759 accepted at 327 s. The talk 6575 was recorded
`objective_stuck` at 478 s, after its three attempts. 4954 was accepted at 491 s and completed at 499 s; 4955
accepted at 513 s and completed at 551 s. The talk was never tried again, the run ended `stopped` at 3412 s, and
4761 was never offered.

**Cause.** The wait rule of section 3 covered only a predecessor already accepted. In this run the talk was tried
before 4954 and 4955 were accepted, so the rule did not fire, and the attempts were spent. Once a quest's
stuck objective is given up, nothing returns to it.

**Fix (branch `fix-drills-4759-c`).** `waiting_on_predecessor?/3`: a sequential objective waits while its
CompleteQuest predecessor is not Completed, when that quest is accepted, or not yet taken but in the drill's
`only` list (the drill plays it). A predecessor that is neither is not waited for, so the old attempts stay for
it. The wait comes before any attempt, so no attempt is spent while the predecessor is open; a talk that waits
is therefore never given up, and it is tried again as soon as the predecessor completes.
Tests: `test/bezgelor_world/day_one/sequential_wait_test.exs` (6 tests).

**Remaining, if the next drill still fails.** Not yet known: whether the bot takes 4954 and 4955 at once when they
are offered, and whether 4761 is offered from 19654 once the talk is done (its prerequisite 6256 reads 4759's
objective 2, which the talk sets). If the talk is not credited after 4955 completes, the cause is the server's
interaction credit for a corpse that is only visible after 4967 (visibility prerequisite 6325), and that would be a
server question to write up, not a further bot change.
