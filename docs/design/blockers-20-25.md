# Blockers of the 20-25 round: quest 8806, and the Evil from the Ether quests 10113 and 10114

Dated 2026-11-05. Evidence: the live class round `20261105T061013-829bc8d5` (lane `progress.json` files), the drill batches
`20261105T090331-5cb0dfe0` and `20261102T165703-67ece979` (d17), the drill `20261104T064357-637913e1` (10112, PASS), the client tables
(`apps/bezgelor_data/priv/data`, the unpacked `Spell4`, `Creature2`, `QuestObjective` tables) and the archived Jabbithole page of the quest.

## Summary

| Blocker | Verdict | Fixed here |
|---|---|---|
| The 8806 drill never plays the quest | Drill tool: the run ended at the default target level 15, the quest is con level 25 | yes (`tools/levelling/round.py`, python tests) |
| 8806 `objective_stuck 15812` | The objective is done with a spell ("Play Recording", Spell4 45251) that no table grants and that the server does not model | no: needs a design decision (below) |
| 10113 `no_spawn 70993 in world 3404` | Not a blocker. The portal click works for the Dominion; the bot looked for the portal in the new world one step before the server credited the arrival | yes (bot, `settle_for_credit`) |
| 10114 `no_spawn 32326`, `objective_stuck 19332` | The objective's `data` is a placeholder (Axiom, the boss of Rage Logic); nothing in the server credits it and a solo bot cannot play the expedition | no: needs a design decision (below) |

## 8806 "An All-Consuming Passion" (Exile, Whitevale, con level 25, minimum level 1)

### The drill never tested the quest

`resolve_drill` starts a drill at the quest's minimum level (1, raised to the Veteran start's 3) and ended the run at
`DAY_ONE_TARGET_LEVEL = max(15, start + 5)` = 15. The bot's fast mode raises the character to the con level of the next quest, capped by
the target (`fast_catch_up`: `min(content, target_level)`), so the quest of con level 25 took the character to 15, which is the target, and
`play/1` ends with `reached_target` before it works on the quest. The drill `20261105T090331-5cb0dfe0/d02-exile-warrior-8806`: "scenario:
level 3 at world 51 {3711, -983, 421}", level 15 at 17.6 s, `reached_target` after 21.8 s, quest accepted, no blocker, no objective state.
The drill's own FAIL reason ("accepted, not completed") is correct but says nothing about the quest.

Fix: the target is now the highest con level of the drill's quests plus 5 (at least 15, at least the start level plus 5, at most 50)
(`drill_target_level`), stored as `target_level` in `drill.json`. For 8806 the drill now starts at level 3 and ends at 30. The unit
test builds a quest like 8806 (minimum level 1, con level 25) and checks the environment.

(The brief said the drill "starts the character at level 15"; the evidence of both batches is a level 3 start. The run reaches 15
within seconds, which is what the report's level table shows.)

### Why the objective cannot be done (not fixed)

The live lanes (exile-warrior, exile-spellslinger, exile-engineer, exile-stalker, ...) stand at the quest's units for hours:

* Objective 15811 (EnterArea) is done; 15812 is the one that sticks: QuestObjective type 12 (SucceedCSI), `data` 56731, flags 147,
  marker WorldLocation2 37879. Its texts: full "Play the holorecording to lure the Dazed Mutation back to Varill Goldwood" (text 427092), short
  "Lure the Dazed Mutation to Varill Goldwood" (427093, the one the bot prints). The archived Jabbithole page (2021-09-27) lists the quest's
  objectives as: locate the lost lover, "Play the holorecording to lure the Dazed Mutation back to Varill Goldwood", observe the reunion,
  kill the Loving Mutation.
* The unit 56731 "Dazed Mutation" (Creature2: faction 847, level 25, no `spell4IdActivate00-03`, no activation prompt, no datacube) stands at
  the marker (designed spawn from the objective's marker, 3714.02 -982.749 423.12, 3.6 m from Varill at 3711.08 -982.749 421.12). A right-click
  on it sends nothing (`ClientActivation`: a SucceedCSI gives no activation, "the CSI comes from the unit's activate spell"), and it is not
  a trail (`ObjectiveRules.trail?/1` needs the scenery faction 219), so the bot's `{:activate, [56731]}` finds nothing to press; it then
  tries to fight the unit ("fight futile ... hp 12953/12953 -> 12953/12953", faction 847, ai :idle) and gives the objective up after three tries.
* The thing that does the work is a spell: Spell4 **45251** "Play Message - Whitevale T3 - Q8806 - MBC/KLW" (Spell4Base 29316, name text
  427371 "Play Recording", icon `Icon_Windows_UI_CRB_Questlog_Call`, `worldZoneIdZoneRequired` 143 = Whitevale, a single RavelSignal effect
  with dataBits 1, 15371, 1). Its Dominion twin is 45342 for Q8818 (the same Dazed Mutation 46429, "back to" Varill's Dominion counterpart
  46676). No table grants either spell: no Creature2 activate spell, no ItemSpecial, no SpellSuccess objective, no ActionBarShortcutSet, no
  AddSpell or Proxy effect (checked with the rules of `tools/quest_zone_abilities.py`'s `granted_spells`). The spells have no action bar tooltip,
  which is why `tools/quest_zone_abilities.py` (it requires one: "the player sees it") does not list them, and `quest_zone_abilities.json` has no
  entry for 15812.

### What a fix needs (a design decision; nothing was changed)

The data support: the spell (tag Q8806, name "Play Recording"), the quest, and the objective (the quest's only SucceedCSI). It does not say how
the player gets the spell (retail's quest tracker button or a zone ability bar; the client tables are silent), how near the Dazed Mutation
the cast must be, or what the lure does (the mutation walking to Varill; the objective is credited when the mutation arrives or on the cast).
Options, each a guess to approve:

1. Extend the quest-ability rule to quest-tagged spells without a tooltip whose Spell4Base `worldZoneIdZoneRequired` holds the objective's
   marker, and credit the cast at the nearest Dazed Mutation within a ring (the existing mechanism: `Quest.Abilities`, `quest_zone_abilities.json`,
   a `radius`). Smallest change; credit on the cast.
2. As 1, and a script that walks the mutation to Varill (the Greenbough guardian script is the model, `Scripts.CallOfTheGuardian`) and credits
   on arrival. Closer to the text "lure".
3. Leave it: the quest cannot be completed; the bot gives the objective up after three tries (a few minutes per lane, as now).

Local run of the corrected drill (exile-warrior, overkill, level 3 start, target 30): the character is raised to 25, 15811 is done, and the run works the quest for 242 s and ends with `objective_stuck 8806 objective 15812: activate [56731] ... progress 0/1 after 3 attempts`, the blocker of the live lanes. The drill now reproduces it.

## 10113 and 10114 "Expedition: Evil from the Ether!"

The three quests are one expedition's entry and completion: 10112 (Exile) and 10113 (Dominion) are given by Captain Weir 75216 in Whitevale
and received by Captain Weir 70999 inside the expedition (world 3404); 10114 (both factions, zone 203) is given by 70999 and received by
70999.

### 10113: not a blocker

* The Dominion objective 19330 (EnterZone 4816, no TargetGroup) has its marker 50668 in Whitevale at (2028, -969, -905), a different place from
  the Exile marker 50666 (4620, -951, -581). The data has one transport portal: creature 70993 (InstancePortal 228, entity type 14) at
  (4616.8, -952.0, -578.7) in world 51, next to Weir 75216 (4614.1, -951.2, -586.6). There is none at the Dominion marker. The bot's plan
  (`instance_entrances/1`) does not use the marker; it clicks 70993 for both factions (the plan test for 19330 is new).
* The click works for the Dominion: the lanes' quest logs show 10114 and no 10113. 10114 can only be taken from 70999 inside the expedition,
  and 10113 can only be turned in there, so the lane arrived in world 3404 and finished 10113. A drill of 10113 for a Dominion Esper (run
  locally, see below) passes in 7.2 s, level 23, **0 blockers**.
* The `no_spawn 10113 ... [70993] ... in world 3404` record is an artefact. The server credits an EnterZone when the player has arrived
  (`PlayerQuests.zone_entered/4`), after the client's `client_entered_world`. The bot's use loop waited one second for the credit, then looped:
  `usable_target` finished the world change (`settle_world_change`) and looked for the portal in world 3404, where it has no spawn. The same record
  is in the PASSED Exile drill `20261104T064357-637913e1/d06-exile-medic-10112` (`no_spawn ... world 3404`, count 1, quest completed in 20.7 s).
  Fix: the use loop finishes a pending world change and waits for the credit (up to 5 s) before it reads the objective again
  (`Bot.settle_for_credit/3`).

### 10114: the objective names Axiom, which is not in the expedition (since fixed: the event's success does it, see designed-values.md)

* Objective 19332: type 5 (ActivateEntity), `data` 32326, no TargetGroup, no marker, text "Explore the Zarkhov's Shade and recover technical data".
  Creature 32326 is "Axiom - Exile Warbot - Boss - W1627", the boss of Rage Logic (`instances/rage-logic.json`). It has spawns in worlds 51 and 1627 and none in
  3404. The other expedition quests have the same shape with a placeholder creature: 6837 "Rage Logic" names Axiom with a TargetGroup, the ten Prime quests
  (9909 to 9926, 10110, 10111) name 33406, the Stormtalon Veteran. The quest audit already flags it: `target-other-world`
  (`docs/design/quest-gear-audit-21-25.md`).
* Nothing in the server credits 19332: no script (`Scripts.EvilFromTheEther`, `Scripts.EvilFromTheEther.Event`) advances a quest objective, and
  `PublicEvents` credits only CompleteEvent (25) objectives by event id. So a group that plays event 781 to the end, by the finder or by command,
  never gets 10114 achieved and cannot turn it in at Weir (the final talk of the event is a separate event objective).
* The bot (and any lone character) cannot do it: the event is played with GM clicks in the tests (`evil_from_the_ether_group_session_test.exs`)
  and the bot has no expedition play. In a round the lane keeps the quest in its log (the logs of dominion-esper, -spellslinger and -warrior show it
  at the end) and records `no_spawn` and `objective_stuck` (three tries) once. It does not hold the lane: those lanes' time went to other quests in
  Auroria (world 22) at the end of the evidence (`position.world` 22, levels 22 to 23).

What a fix needs: a designed credit. The smallest is a script action when the event reaches its last phase: in `Scripts.EvilFromTheEther.Event`,
`special(25)` (the group is taken back to Captain Weir for the final talk) would add `{:advance_objective, :players, 19332, 1}`, so the quest is
achieved before the final talk and turned in with it. The alternative moment is the pick-up of the drive schematics (71821, phase 23; "recover
technical data"). Both are our reading of the text, not retail evidence, so neither was made; if one is approved it also belongs in
`docs/design/designed-values.md` (Quests) and in a zone test beside `matching/expedition_zone_test.exs`. For the bot, a lane cannot play the expedition,
so the quest stays a recorded gap (`event_objective`-like) rather than a blocker.

## Tests

* `tools/levelling/test_drill.py`: `test_target_level_lies_above_the_con_level_of_every_quest` (a quest like 8806; the cap of 50; a low quest keeps 15).
* `apps/bezgelor_world/test/quest/day_one_expedition_test.exs`: the Dominion plan for 19330 clicks 70993; 19332 names Axiom, which has spawns in
  1627 and none in 3404; the pending-world-change flag.
* Local drill of 8806 (corrected target): plays the quest, FAIL on 15812 as the live lanes do.
* Local drill of 10113 (Dominion Esper, level 20, overkill): PASS in 7.2 s, 0 blockers (before: `no_spawn` once).
