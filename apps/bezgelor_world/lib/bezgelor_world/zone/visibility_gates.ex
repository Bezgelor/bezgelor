defmodule BezgelorWorld.Zone.VisibilityGates do
  @moduledoc """
  Creature2 `prerequisiteIdVisibility`: a unit that only players in a quest state see.

  Quest NPCs come in copies, one for each step of a story, at the same place: Artemis Zin
  of the Levian Bay Exo-Lab is 26072 until "The Elder Cube" (8826), and 50949 ("Post
  Q8826") from then on, whose visibility prerequisite 19189 is 8826 achieved, completed, or
  its objective done. Report 52: the owner, with 8826 not yet taken, saw both (and three
  more copies, `tools/designed_spawns/generate.py`), so the client does not hide such a
  unit by itself; the server does not send it to a player who does not meet the gate.

  Ordinary gates are applied only when they can be read from the quest log alone: every condition is
  QuestState (6), QuestObjective (68), IsObjectiveActive (43), the objective progress
  types (22, 23, 33-36), or another prerequisite (11) made of those
  (`BezgelorWorld.Spell.Prerequisite`). A gate with any other condition (a level, a
  faction, a public event) is not generally applied and the unit stays in view, as before.
  One that asks only whether a challenge runs (69) is applied from the player's challenges
  (`challenge_index/1`): what belongs to a challenge stands there for who runs it.
  A Soldier beacon for one faction (prerequisite 18 the Dominion, 19 the Exiles) is an exception: the zone
  sends it to that faction only (`faction_limited/1`). The Fiery Distraction flame (16726) is another:
  prerequisite 8589 reads objective 1's checklist bit on the individual spawn, so the zone evaluates it per
  unit. Derived
  (docs/design/designed-values.md, Quests: "Quest-state copies of an NPC").

  A gate may also read the unit's own checklist bit (QuestChecklistBit, 94: the unit's
  QuestChecklistIdx in the progress of a quest's objective, `BezgelorWorld.Spell.Prerequisite`).
  Such a gate is per unit, not per creature. It is applied when every bit it reads must be clear
  for the unit to show (NotEqual, through plain AND references), its other conditions being quest
  conditions as above, so a unit goes from the view of the player who has done it:

    * the unit is one the bit's checklist objective counts (`checklist_gate/1`). The Trapped
      Scanbot (25036) of "When the Gooing Gets Tough" (5697) has gate 9918: its bit in objective 0
      clear and 5697 neither achieved nor completed, so a freed scanbot goes for the player who
      freed it (#1324) and comes back if they abandon the quest. The unit's own use sets its own
      bit (`Quest.QuestLog`), and `Quest.ChecklistIndex` keeps the gate and the credit on the same
      bit. 48 creatures of the zones' spawns, captured and designed, have such a gate.
    * the unit stands on one the objective counts (`follower_gate/1`): a hologram over a Soulcore
      Purifier (26167 on 26168, "Deactivate Soulcore Purifiers" 5850), a soldier in an incubator
      (26561 on 26259, 5891 and 5892), a beam over a radiator (62307 on 52609, 9053), the gas over
      a canister (22259 on 17414, 4745), the spray over a soulrot canister (39035 on 38164, 7913).
      In the capture each of them has the index of the unit it stands on, where both were
      captured (7 of 7, 29 of 29), so the unit reads that unit's index. Every unit of the creature
      in the zone must stand within 8 m of one (designed; they stand 0.2 to 5.9 m away), or none
      follows. The zone numbers the soulrot canisters, which the capture gives no index, and the
      sprays keep the capture's 0: they take their canister's. 69 units of 5 creatures follow.

  Twelve creatures have the whole of their client gate read per unit (`@whole_gates`), as the general rule
  above would leave them out: the Timed Explosive Markers (39841) and Timed Explosives (39904) of
  "Cutting the Power" (Dominion 7898, Exile 8042), which stand at each Corrupted Generator with its
  checklist index (`tools/designed_spawns/generate.py`, issue 1261). The marker's gate (15875) is an OR
  of the two quests: objective 0 active and the unit's bit in it clear. The explosive's (15881): the
  quest accepted, the unit's bit in objective 0 set and in objective 1 clear. So each generator shows
  its marker until the player has used it, then its explosive until that is used. The Exile Battle Standards of
  "Striking Morale" (4805; 17867, 21790, 21791, 21827) stand on the spots of the Crimson ones with their indices
  (`designed_scenery.json`); their gates (7103, 7104, 7105, 7113) are an OR: the unit's bit in the step set, or the
  step done. So each blue standard shows to the player who has swapped the red one there, and stays after the hand-in.
  The Flank Point Arrow (54696) of "Gates of Fire" (Dominion 7664, Exile 8054) stands on each Flank Point with its
  index; its gate (24746) is an OR of the two quests' gates: the step active and the unit's bit in it clear. The gate (24464)
  of the Psi-Pository Deployment Target (52686) of "Rocket Surgery" (Dominion 9062, Exile 9121) is alike: each of the sixteen
  shows during the second step until its own bit is set.
  And what is in the medical refrigerators of the crashed ships (51030, 8025; 51319, 8848): the bit of its refrigerator
  set in the hidden count of the opened ones and its own in the step clear, so nobody takes it from a closed one.
  The Power Conduits "World" (45720, 52383) of "Undermining Operation" (8785): their gates (22776, 22782) show them to a
  player who does not have the quest, or has done it, or whose bit of the hidden steps 15894 and 15895 is set. A player on
  the quest sees the "Personal" copies in their place, which the steps have it destroy (52373, 52384, gate 22777; #1961).

  The fires on what a quest has the player burn (`BezgelorWorld.Quest.BurnedUnits`) are read per unit too, each with the
  index of the unit it stands on. The Resistance Tents' (30054, 5376) and the plague victims' (25274, 5754) have client
  gates on that bit. The Dreg Tents' (24415, "Fire and Brimstone" 5609) has 8463, 5609 accepted, achieved or completed,
  which would light every tent as the quest is taken; in three recordings of the live servers a tent does not burn until
  the player burns it, and in one of them tents the player never touched start to burn as the quest is achieved
  (https://www.youtube.com/watch?v=4UHJH34Y1OU&t=1686). Prerequisite 12141, which no client table names, says that: the
  unit's bit in objective 0 set, or 5609 achieved or completed. That it is this fire's gate is our reading (GitHub
  #3959). The shacks' fires (17672 to 17674, 4743) need no bit: each gate reads its shack's hidden step.

  Left out: the fires of 6673, whose units mostly stand far (16 to 240 m) from the fires the step
  counts; three NPCs of "Unlikely Heroes" (4944) 44 to 80 m from the recruits; gates on an
  objective that names no unit (4947, 5917, 6620) or is no checklist (5627); and a gate with a
  condition the server does not read.

  A gate can also read the bits of a path mission (PlayerPathMissionObjectiveIsCompleted, 220): the
  Eldan Generator Controllers (56563, 64849) of the Scientist's "Power of the Resonator" (3242) are
  there once its four towers are scanned (31856). Such a gate is applied when it reads nothing else
  (`path_index/1`, `path_hidden/2`); for a player whose client does not have the mission no bit is
  set. So is the gate of a Scientist's scan target, which can also ask that the active path is the
  Scientist (52), that the unit's own bit in a scan mission is clear (107) or that such a mission is
  not complete (67): the Hoogle Statues of 3184 (2966) are for Scientists only, and each Sparking Wire
  of 3156 (23245) is gone once scanned. So are the gates of the units of an Explorer's TRACKING missions (type 18),
  which read the mission's state (155) and at most the path (52) and the faction (250): the traveler that stands at the start (60217 of 1097)
  goes during a run, one that stands at the end (42900 of 1963) is there once the mission is done.
  Gates on the state of any other mission (54, 67, 155) or on
  the unit's own bit in it (107) stay unapplied, and so do those of a unit that is no target of the
  scan mission they read (the merchants of Wigwalli Village, 8411): most hide a unit whose copy for
  the next state the zone does not have. So do gates on another path (52).

  The zone indexes its creatures' gates when it loads (`index/1`, the creature ids that
  have one; `checklist_index/1`, those with a gate on a checklist bit and the units whose spawn entry names one) and
  works out, for a player's quest log, which of its units that player does not see (`hidden/3`, `checklist_hidden/3`).
  A gated unit the player needs now, whose copy for the player's step the zone does not have, stays in view
  (`stand_ins/3`).

  An entry of `designed_scenery.json` can name the gate of its one unit (`prerequisite_id`, a Prerequisite.tbl row of quest
  conditions), for units of one creature that show at different steps: the three Trained Ravenok (33660) beside Dio, one for
  each Escaped Ravenok returned (12414 to 12416: at least 1, 2 and 3 of "Raving Ravenok", 6597, or the quest achieved or
  completed). Such an entry's creature has no gate on its own bit.

  A designed unit can have a gate of its own beside others of its creature: the green lights by the three Godwood Nodes of
  "Primal Extraction" (47189, 6995) go node by node as its defence is won (`gone_with` in `designed_scenery.json`:
  `{:unit, unit_id} => {{:not, prerequisite_id}, nil}` in `checklist_index/1`, for a prerequisite `quest_gate?/1` accepts).

  A few units have no visibility prerequisite in their Creature2 row but are shown only past a
  quest step all the same (`@designed`): the unit stands for a state of the world the player has
  brought about. Each names a Prerequisite.tbl entry of quest conditions, applied as above.

    * 26859, the Levian Bay gate in front of the Exile transport ship (`BezgelorWorld.Zone.Creatures`,
      `@open_state_props`: the unit is the gate open). Prerequisite 19516 (any of): "A Daring Escape"
      (5866) completed, its objective 1 ("Use the Navigation Controls") active, or 5866 achieved:
      the player has destroyed the Exile Warbot (objective 0). No client table names 19516, so it
      is a condition of retail's server; that it gated this gate is our reading (the controls behind
      the gate are the step it opens on). Production reports 304, 532 and 739: the gate stayed shut.

    * 13659-13661 and 13662, the Cucaracha's wreck and its fires (`designed_scenery.json`): the
      rescue ship of "Contact with Thayd" (3673) is shot down after it takes off. Prerequisite 3564
      (any of): 3673 achieved or completed. The creatures carry no gate of their own; their names
      ("... - Northern Wilds - Prop") and the quest say what they stand for: our reading.

  56175, the cocoon of Corrigan Doon in the Queen's Den ("An Eight-Legged Heel-Turn", 9191), has a client gate, 26021:
  its step not done, and the Dominion. The faction condition keeps that gate from being applied, and the cocoon came back
  shut round the man it had held once the quest was handed in. Its gate here is on the quests alone: neither 9191 nor its
  Exile twin 9188 achieved (34035) or completed (26610). The Exile's cocoon 56364 goes at the same point by its client
  gate (26170: 9188 accepted), which is applied (GitHub #3060).

  The Webbed and the Devoured Singer of "Fallen Stars" come in two copies at one place, the Exile's (69694, 69693;
  quest 9621) and the Dominion's (63555, 64847; quest 9618), and the client gate of all four (32901) is either quest
  accepted. The captured world has the Exile's copies alone, though whoever captured them met that gate, so a player was
  sent only the copies of their own quest: each has its own quest's gate here, 33049 (9621 accepted) or 33048 (9618
  accepted), which the client's table has for the two quests' Lead Singers. The two Desynced Singers (65056 and 64887), who go
  round one ring, have no client gate; a recording of 9621 shows one name there, not two, so they are parted the
  same way (GitHub #3061).

  Judge Kain of Gallow (17216, Algoroc) is the only giver of "Alpha Strike" (3939) and "Beyond the Realm of Medicine"
  (4719), and his own gate (7594) hides him once the servomotor of "A Call to Arm" (4294) is found. 3939 and 4294 open
  together, so a player who did 4294 first could never take 3939, nor "The Final Showdown" (3930) and "Gallow's Savior"
  (5425) after it. He stays until both are taken; then his gate decides. Our reading: the client has no other giver and
  no communicator call for them (#1626).

  The Caretaker of Deradune's Exo-Lab A37 comes in two copies with no gate of their own: The Caretaker A
  (26203, captured) gives and takes in "Security Sync" (5992) and "Fragmented Memory" (5993); The Caretaker
  B (26204, designed on A's spot) takes both in as well and gives "Organic Dismemberment" (5905), which
  needs both completed. B is shown once 5992 and 5993 are completed (`{:all_completed, [5992, 5993]}`),
  A until then (`{:not, ...}`), so one Caretaker stands (production report 1614: "several copies of The
  Caretaker", #1300). That the later copy takes over there is our reading of the two rows. A player who
  still has a quest to hand in to A keeps A in view (`stand_ins/3`).

  34967, the Assistant Jr. Field Marketing Agent on the rock of "Hazard Pay" (7166, "Holdout Version"), goes as the
  defence is won: in a recording of the quest he is gone within half a second of the step (Kaos Sverige, 2015,
  https://www.youtube.com/watch?v=VFYgmq99D4Y&t=2447), and calls 25 s later that he moved back to camp
  (CommunicatorMessages 3519, whose condition is 7166 achieved). His gate is `{:not, 13631}`, 13631 being 7166 achieved
  or completed; no client table names it for him, so that he uses it is our reading. The Assistant at the camp is 42626.

  The earlier copy of a pair can be hidden once the later copy shows: the Exo-Lab Artemis Zin,
  26072, is hidden once 50949's gate (19189: 8826 achieved, completed or its objective done) is
  met, so one copy stands. Its gate is `{:not, 19189}`. Not 5861's completion: 26072 also gives
  The Elder Cube (8826), which needs 5861 completed, so hiding her at 5861 would remove the giver
  before the quest can be taken (report 1343).

  Who runs off once a quest's first step is done (`BezgelorData.QuestHoldouts`, `leavers`) is hidden from then on for
  who has done it, by the gate of the step's own unit, the datachron they had lost:

    * 27988, Artemis Zin of "Artemis Pinned" (6271), and her cambots 59253 and 59254. Prerequisite 19435 (gate of the
      datachron 47595): objective 0 of 6271 not complete. Their own (16129) reads a faction as well, beside the hidden
      objective "Artemis Despawned" (index 1), which the server fills in with the step.
    * 27843, Dorian Walker of "Walking into a Trap" (6227), whose row has no gate. Prerequisite 19434 (gate of the
      datachron 47594): objective 0 of 6227 not complete.

  The XAS Forward Camp (Galeras) changes for a player who has "Taken Away" (4508) achieved: a captive has been
  taken. The empty cage (16853, "Cage - Q4510 - Empty") goes, the lit one that gives "Pell Interrogation" (5500;
  16838, "Holds Captive Pell") stands in its place with the captive in it (16600), and Lead Scientist Armin is his
  second copy (16814, "Phase 2") instead of the first (16594). None of the five has a gate of its own. In a
  recording of the retail quest (https://www.youtube.com/watch?v=zleXBuwP5eE&t=343) the cage is lit before 4508 is
  handed in, and still after 5500 is. The gate is prerequisite 6956, 4508 achieved or completed; that Armin changes
  with the cage is our reading: the one who takes 4508 in gives 4510 in the same talk (5:49), as only 16814 does
  (GitHub #3443).

  The holograms of RIX in the Wreck of the Novus ("Artificial Mastermind", 7212, Malgrave) have no gate of their own; the
  client's table keeps conditions on that quest which no client table names, and three recordings of the retail quest
  (docs/design/designed-values.md, Quests) agree with these readings:

    * 42366, by Security Terminal Alpha: 16560, from "Automated Security" (7211) on until the terminal is shut down. A
      player on 7211 sees it, one who has neither quest does not.
    * 42367 and 42368, by Beta and in sector 5: 13626 and 13627, while Beta, or Delta, is the player's current step.
    * 34774, in sector 4: 29855, until 7212 is achieved. A player with neither quest sees it.
    * 34791, the Benevolent Servant RIX beside Sheriff Steambolt: 28860, once 7212 is achieved. Before the quest his
      projector stands there empty (GitHub #3586).

  The laborers who take over the rations of "Supply Drop" (Crimson Badlands: 56728 and 56729 for 7442, 56730 and 56732
  for 7443) have client gates that read the faction beside the quest's own condition (26411 and 26412), which keeps them
  from being applied. Only one faction can have each quest, so the quest's condition alone is their gate here: 26366 for
  7442 and 26367 for 7443, the wave defence won or the quest done, as for the pile of rations beside them (26368).

  The four High Security Eldan Chests of "Best Safecracker This Side of Nearside" (Farside: 51395, 29880, 29881 and 29882 for
  6499, 51377, 28802, 28821 and 28822 for 6167; GitHub #4524) have such gates too (10561, 10562, 22146 and 10564; 10004, 10005,
  22142 and 10007), and stood there side by side. Theirs here are the same less the faction: the first while its step is open
  or the quest is not taken, the next two while theirs are, and the last from its step on, also once the quest is done. A
  recording of the Exiles' quest shows one chest at one place, and the next come as it goes
  (https://www.youtube.com/watch?v=H-1zX9YuJsM&t=11).

  Camp Viridian (Celestion) after "Caretaker Showdown" (6972): the Safety Avatar (52479, "Q6972 Complete") on the display
  module where the Augmentation Avatar (32994) stood, with Tomas (52483) and Ashella (52484, both "Q6972 Achieved"). Their
  rows have no gate; Jabbithole's users saw both Avatars on that spot. The gate is prerequisite 12096, 6972 achieved or
  completed, which the client's rows of 34350, 34351, 34382 and 34383 on the silo have; that these units use it is our
  reading (GitHub #2502). The parked taxi there (34343) is put under it too: its own gate, 12883, joins 12096 with a
  condition of type 85 and so is not applied.

  A copy spawned for one player (`only_for`) is not gated: it is shown to that player whatever its creature's gate.

  In the museums of Thayd and Illium each of the 16 filled relic displays uses its client gate:
  placement objective done or quest turned in. The empty pedestal (`@replaced_by`) uses the inverse
  of that gate when the museum displays are enabled, so the two units do not both show on a return
  visit. The gate of the Genesis Prime Figurine (53850) also opens with 9148 completed, a quest of
  another relic: its pedestal then stays for a player who still has to use it (`stand_ins/3`).

  A unit can also be shown only from one step of a quest on (`{:from_step, quest, index}`: while that
  objective is the player's current step, and while the quest is achieved, until it is handed in):

    * 36601, the Building Teleporter of "Horizon" (6959), a build animation prop at the marker of the
      wait 13760 (index 4): the construction. A recording of the quest on the retail servers shows no
      construction before the materials are used, and the construction standing in their place, with
      its smoke, from then until the teleporter is built. It shows from the wait on and while the quest
      is achieved, so its last animation (Default_Death, under 6959 achieved or completed) plays;
      `BezgelorWorld.Scripts.HorizonTeleporter` takes it out of view once that has played.
      `step_gates_off: [36601]` turns it off.

  A unit can also be shown only while a quest is held, or while one objective is the player's
  current step (`@step_gates`: `{:quest_held, quest}`, or `{:objective_active, quest, index}`, read
  as IsObjectiveActive is):

    * 59643, the Harmonious Portal of "Power Uncorrupts" (9068, bez-933): the portal stands at the
      Terrace of Harmony while the quest is held (accepted or achieved, not yet handed in), so it is
      still there once step 16347 ("Enter the Harmonious Portal") is credited on arrival (a place
      objective, `ObjectiveRules.location_objective?/1`). Its row has no visibility prerequisite, so
      the gate is this one (`designed_spawns.json`, rule `portal_link`).
    * 54658, 54661 and 54662, the M.A.C.s (Mechanized Ability Coach) of Settler's Reach, Crimson Isle and Levian
      Bay (GitHub #1306): each gives and takes in "Ability Training 101" only (8944, 9166, 9034), which the client
      keeps from everyone (Prerequisite 6232, "level < 1", on the quests and on 54658 and 54662 themselves). They
      are the only placed units with the ability trainer's activation flag (Creature2 `activationFlags` 16), and the
      client's window for it throws an error when it closes (AbilityVendor.lua:88). Each is shown while its quest is
      held: a character with 8944 from 1.2.1 or 1.2.2 can still hand it in.
    * 31923, Brinlanya Moonstone of "Data Loss" (6810): her kill (11573) comes after "Recover the stolen
      data" (11572), and the stolen data (31924) is offered only while no 31923 is within 128 m
      (its `prerequisiteIdAnimState` 11604, CreatureWithinDistance not equal). Her designed spawn stands
      on the step's shared marker (WorldLocation2 24587), 3 m from the data, so the data was never
      offered while she lived (reports 463, 525, 652, 1687, 1688). Shown from the recovery on; that she
      arrives then is our reading. `config :bezgelor_world, step_gates_off: [31923]` turns it off.

    * 17359, 17361, 22312, 22313 and 22318, the Stormwing Falkrin and Murgh of "Skywatch Must Hold" (4733,
      Galeras): "Kill the Stormwing Falkrin and Murgh attacking Skywatch Outpost" (6538, index 1, after "Fall
      back to Skywatch"). No capture has them; their designed spawns stand on the step's marker (WorldLocation2
      12815) inside the outpost, so they were there for everyone, the quest held or not (GitHub #2153). Shown
      while the kill is the player's current step: the attack comes when the player has fallen back. No other
      spawn has these creatures. `step_gates_off: [17359, ...]` turns each off.

    * 22128, the Snowshadow Saboteurs of "Hot on the Icy Trail" (5079, GitHub #2651): the ambush of its hidden,
      optional steps (7781, three kills; 16089, "Trip the ambush trigger"). No capture has them; their designed
      spawns stood round the giver in Thermock Hold for everyone. They now stand at the third clue, and show while
      finding it (7424, index 2) is the player's current step: when and where retail's ambush came is not known. No
      other quest or spawn has this creature. `step_gates_off: [22128]` turns it off.

    * 46525, the Loving Mutation of "An All-Consuming Passion" (Exile 8806, Dominion 8818, #969): what the
      Dazed Mutation becomes once she has devoured her mate ("Once there, she lovingly devoured him before
      mutating again and turning on you", the quest's summary, text 427048), the target of the kill step
      (index 3, 15817 / 15827) after the reunion. Its row has no visibility prerequisite, and its designed
      spawns stood beside Varill Goldwood and Fezar from the start, a hostile level 25 unit in front of every
      player who came by. One creature serves both quests, so its gate is either quest's kill
      step (`{:any, gates}`). `config :bezgelor_world, step_gates_off: [46525]` turns it off.

    * 33564 and 51857, the Primal Life Anomalies of "Sylvan Test of Heart" (7025, GitHub #2396): their
      Prerequisite 12357 is IsObjectiveActive 7025 index 1, "Jump through Primal Life Energy" (12888, count 1).
      The first pass through one does that step, so all of them left the player's view while the ten
      deliveries (12891, index 2) were still to make, though they could still be passed through. In the
      server's loop (`BezgelorWorld.Quest.PrimalLifeEnergy`, a guess by owner decision) each delivery needs a
      new pass, so they are shown while the collection is the step, or the deliveries are open after the
      talk with Yaenna (`{:all, gates}`). Retail's server script, which the
      client's gate was written for, is not known. `step_gates_off: [33564, 51857]` turns each off.

    * 47368, 47371 and 47374, the Rioting Prisoners of "Sim Core: Marvelous Mimicry" (8833), and 53464 and
      53465, the Dominion Trackers of "Sim Core: A Remarkable Discovery" (8834): the holograms the last step
      (index 4, sequential) has the player destroy once the boot sequence has run. They stand in the room
      the earlier steps are done in, hostile, so they show from the boot sequence until the third kill
      (GitHub #2261); that they appear then is our reading. `step_gates_off` turns each off.

  Or by a quest Prerequisite.tbl entry, applied as above:

    * 33560, Spirit Guardian Bohumir of "Sylvan Test of Courage" (7024): the Stone of Courage (33558,
      `questAnimStateId` 7024, `questAnimObjectiveIndex` 2) is offered by the client only while his kill
      (12886, index 2) is open, and its hidden step "Use Stone of Courage" (13142) is required. His designed
      spawn stood on the den's marker from the start, so a player who killed him first could never use
      the stone and the quest stayed open (report 2513). Shown under 13084 (IsObjectiveActive 7024
      index 2, and QuestObjective 7024 index 3 complete): from the stone's use until his kill. No client
      table names 13084; that it is his gate is our reading. `step_gates_off: [33560]` turns it off.

  The giver of a live event's quests that stands whether the event is on or not (Thayd's Shade's Eve
  hub: Lyratha Pricklethorn 63140, Maestro Mundus 66131, ...) is shown while the event is on, and to a
  player who holds a quest it gives or takes in (`{:event_giver, events, quests}`,
  `BezgelorWorld.Quest.LiveEventGivers.giver_gate/1`). The client draws the offer mark over it from its
  own tables, so an offer that must not be made means a giver out of view. The gate answers with the
  events as they are when it is asked: the zone asks again for everyone when one starts or ends
  (`Zone.Instance`, `:live_events_changed`). The crowd that stands in Thayd all year for Shade's Eve has the same gate
  (`LiveEventGivers.crowd_gate/1`), in place of the client's own: the Revelers' (31361) holds for every player.

  A step gate is about the step itself, so the unit does not stand in for an open objective that names it
  (`stand_ins/3`): Bohumir's kill is open from the meeting on.

  A unit of a live event that is off which takes in a quest is shown only to a player who has such a
  quest finished and not handed in (`hand_in_hidden/2`, `BezgelorWorld.Zone.LiveEventHooks`). It is a
  gate per unit: the event put the unit there, whatever else stands by that creature id.
  """

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Lore.Datacubes
  alias BezgelorWorld.Path.Scientist
  alias BezgelorWorld.Progress.PlayerCache

  alias BezgelorWorld.Quest.{
    Decontamination,
    Info,
    LiveEventGivers,
    QuestLog,
    Relations,
    StepUnits
  }

  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.Creatures

  @accepted 1
  @achieved 2
  @completed 3
  @canister_spray 22_259
  @spray_visibility 24_400
  @hut_flame 16_726
  @quest_types [6, 68, 43, 22, 23, 33, 34, 35, 36]
  @checklist_bit 94
  @not_equal 2
  # How far a unit may stand from the unit it follows (`follow/4`). Designed: the followers of the
  # spawn data stand 0.2 to 5.9 m from theirs.
  @follow_radius 8.0
  @nested 11
  @max_depth 4
  # Prerequisites that ask for the player's faction alone: 18 the Dominion, 19 the Exiles.
  @beacon_factions %{18 => 166, 19 => 167}
  @designed %{
    # Judge Kain of Gallow (#1626): his own gate (7594), and from 4786 (6951) until both quests only he gives are taken.
    17_216 => {:any, [7594, {:all, [6951, {:untaken, [3939, 4719]}]}]},
    # Sergeant Kormak of Tremor Ridge (#1626): until 3765 is achieved (6904) and both quests only he gives are taken, then
    # the later copy (6910).
    16_664 => {:any, [6904, {:untaken, [3785, 4952]}]},
    21_263 => {:all, [6910, {:not, {:untaken, [3785, 4952]}}]},
    # The earlier Exo-Lab Artemis Zin: hidden once 50949's gate (19189) is met (one copy stands).
    26_072 => {:not, 19_189},
    # The Exo-Lab A37 Caretaker: A until Security Sync and Fragmented Memory are completed, then B.
    26_203 => {:not, {:all_completed, [5992, 5993]}},
    26_204 => {:all_completed, [5992, 5993]},
    26_859 => 19_516,
    # Artemis Zin of Artemis Pinned and her cambots: gone once the holdout is won.
    27_988 => 19_435,
    59_253 => 19_435,
    59_254 => 19_435,
    # Dorian Walker of Walking into a Trap: the same.
    27_843 => 19_434,
    13_659 => 3564,
    13_660 => 3564,
    13_661 => 3564,
    13_662 => 3564,
    # Webbed Corrigan Doon: until 9191 or its Exile twin 9188 is achieved (34035) or completed (26610).
    56_175 => {:not, {:any, [34_035, 26_610]}},
    # The Webbed, Devoured and Desynced Singer of "Fallen Stars": the Exiles' with 9621, the Dominion's with 9618.
    69_694 => 33_049,
    69_693 => 33_049,
    65_056 => 33_049,
    63_555 => 33_048,
    64_847 => 33_048,
    64_887 => 33_048,
    # The laborers of Supply Drop: with the pile of rations, once a drop zone is held.
    56_728 => 26_366,
    56_729 => 26_366,
    56_730 => 26_367,
    56_732 => 26_367,
    # The Assistant Jr. Field Marketing Agent on his rock: gone once Hazard Pay is achieved.
    34_967 => {:not, 13_631},
    # The XAS Forward Camp once Taken Away is achieved (6956): the filled cage, its captive and the later Armin.
    16_838 => 6956,
    16_600 => 6956,
    16_814 => 6956,
    16_853 => {:not, 6956},
    16_594 => {:not, 6956},
    # RIX of Artificial Mastermind (7212): his holograms in the wreck, and the reformed one in Shinysand Oasis.
    42_366 => 16_560,
    42_367 => 13_626,
    42_368 => 13_627,
    34_774 => 29_855,
    34_791 => 28_860,
    # Camp Viridian once Caretaker Showdown (6972) is achieved: the Safety Avatar at the display module, in place of the
    # Augmentation Avatar, with Tomas and Ashella.
    52_479 => 12_096,
    52_483 => 12_096,
    52_484 => 12_096,
    32_994 => {:not, 12_096},
    # The parked taxi on Annihilator Silo N22, after the same quest: its client gate 12883 is not applied.
    34_343 => 12_096,
    # The High Security Eldan Chests of Best Safecracker, Levels D, C, B and A: the Dominion's, then the Exiles'.
    51_395 => 10_560,
    29_880 => {:objective_active, 6499, 1},
    29_881 => {:objective_active, 6499, 2},
    29_882 => 10_563,
    51_377 => 10_003,
    28_802 => {:objective_active, 6167, 1},
    28_821 => {:objective_active, 6167, 2},
    28_822 => 10_006
  }
  # The later copy of an NPC on the spot of the earlier one, and that earlier one: Sergeant Kormak of Tremor Ridge
  # (#1626). While the earlier one stays for a quest only he takes in (`stand_ins/3`), the later one is out of view.
  @one_at_a_time %{21_263 => 16_664}
  # The Primal Life Anomalies of Sylvan Test of Heart (#2396): while the collection (index 1) is the step, or the
  # delivery (index 2) is open after the talk with Yaenna (index 0; the delivery has no sequential flag, so it is
  # open from the accept).
  @primal_anomaly_gate {:any,
                        [
                          {:objective_active, 7025, 1},
                          {:all,
                           [{:objective_active, 7025, 2}, {:not, {:objective_active, 7025, 0}}]}
                        ]}
  @step_gates %{
    31_923 => {:objective_active, 6810, 1},
    # The Harmonious Portal of Power Uncorrupts (bez-933): shown while the quest is held.
    59_643 => {:quest_held, 9068},
    # The M.A.C. ability trainers (#1306): while their "Ability Training 101" is held.
    54_658 => {:quest_held, 8944},
    54_661 => {:quest_held, 9166},
    54_662 => {:quest_held, 9034},
    # Spirit Guardian Bohumir of Sylvan Test of Courage: from the stone's use to his kill.
    33_560 => 13_084,
    # The Stormwing attackers of Skywatch Must Hold (#2153): while their kill (6538, index 1) is the step.
    17_359 => {:objective_active, 4733, 1},
    17_361 => {:objective_active, 4733, 1},
    22_312 => {:objective_active, 4733, 1},
    22_313 => {:objective_active, 4733, 1},
    22_318 => {:objective_active, 4733, 1},
    # The ambush of Hot on the Icy Trail (#2651): while the third clue (7424, index 2) is the step.
    22_128 => {:objective_active, 5079, 2},
    # The construction of Horizon's teleporter: from the wait (13760, index 4) on.
    36_601 => {:from_step, 6959, 4},
    # The Loving Mutation of An All-Consuming Passion: on the kill step of either quest (#969).
    46_525 => {:any, [{:objective_active, 8806, 3}, {:objective_active, 8818, 3}]},
    # The Primal Life Anomalies of Sylvan Test of Heart: while the energy is collected or delivered (#2396).
    33_564 => @primal_anomaly_gate,
    51_857 => @primal_anomaly_gate,
    # Marcel Vinos of Fort Dominus, who takes "Blood for Brew" (7176) in: there once the giver (34746, gate 16476) goes, as
    # the quest is achieved. The gate of his own row (16469) also asks that none of the three quests before it is
    # completed, which 7176 needs, so nobody would ever see him.
    41_904 => {:not, 16_476},
    # The Odd Squirg who takes "The Squirg and I" (8811, 8817) in: for who has done the step. A recording shows the giver
    # alone in the pond (https://www.youtube.com/watch?v=uueIsInCGe8&t=1120).
    46_670 =>
      {:any,
       [
         {:all, [{:quest_held, 8811}, {:not, {:objective_active, 8811, 0}}]},
         {:all, [{:quest_held, 8817}, {:not, {:objective_active, 8817, 0}}]}
       ]},
    # Vicious Vlogg by the wreck of his ship: his own gate (10301) less its condition on the player's faction, which is not
    # read here: "Light the Sky" (6181, 6518) with his ship shot down, or done, and "Bringing Back the Bounty" (6182,
    # 6472), which he gives, not taken yet.
    28_105 =>
      {:any,
       [
         {:all, [9682, {:not, {:quest_held, 6182}}, {:not, {:all_completed, [6182]}}]},
         {:all, [10_462, {:not, {:quest_held, 6472}}, {:not, {:all_completed, [6472]}}]}
       ]},
    # The holograms of the two Sim Core quests: while their kill (index 4) is the step.
    47_368 => {:objective_active, 8833, 4},
    47_371 => {:objective_active, 8833, 4},
    47_374 => {:objective_active, 8833, 4},
    53_464 => {:objective_active, 8834, 4},
    53_465 => {:objective_active, 8834, 4}
  }
  # Designed gates whose unit is a prop's open look (the Levian Bay gate).
  @shut_props [26_859]
  # The empty pedestal of each relic quest (9092, 9093, 9129, 9136 to 9148; the unit its one objective
  # names) and the filled display that takes its place ("Relic Quest End Q9092" and so on).
  @replaced_by %{
    53_434 => 53_570,
    53_610 => 53_612,
    53_703 => 53_704,
    53_739 => 53_740,
    53_756 => 53_757,
    53_803 => 53_824,
    53_813 => 53_814,
    53_816 => 53_817,
    53_834 => 53_841,
    53_836 => 53_843,
    53_837 => 53_835,
    53_838 => 53_847,
    53_848 => 53_850,
    53_856 => 53_857,
    53_859 => 53_860,
    53_877 => 53_853
  }

  # Exo-Lab Prime places both variants at each marker. Only the discovered
  # Creature2 row owns the lore entry. Its companion carries Activate (1817).
  # Limit this reading of the visibility prerequisites to these three pairs.
  @datacubes %{
    48_443 => {573, true},
    48_444 => {573, false},
    48_445 => {574, true},
    48_446 => {574, false},
    48_447 => {575, true},
    48_448 => {575, false}
  }

  @type unit_gates :: %{non_neg_integer() => {non_neg_integer(), non_neg_integer()}}

  @doc """
  The placed units that only who has done a step of a quest sees, by unit id: `{quest, step}` (`"shown_after_step"` of
  `designed_scenery.json`). For a creature that stands elsewhere for everybody: the Psionic Portals a player's dynamo
  opens in the camps ("Psychic Rescue in Progress" 9063, 9122) are the Creature2 of the ways out of the Mind.
  """
  @spec unit_index(map()) :: unit_gates()
  def unit_index(%{creatures: creatures}),
    do: for({unit, %{spawn_def: %{shown_after: gate}}} <- creatures, into: %{}, do: {unit, gate})

  def unit_index(_zone_creatures), do: %{}

  @doc "The units of `unit_index/1` that a player with quest log `log` does not see."
  @spec unit_hidden(unit_gates(), QuestLog.t()) :: MapSet.t(non_neg_integer())
  def unit_hidden(gates, log) do
    for {unit, {quest_id, step}} <- gates,
        not QuestLog.objective_complete?(log, quest_id, step),
        into: MapSet.new(),
        do: unit
  end

  @type datacube_gates :: %{non_neg_integer() => {non_neg_integer(), boolean()}}

  @doc "Index the datacube models that change with a player's discoveries."
  @spec datacube_index(non_neg_integer(), map()) :: datacube_gates()
  def datacube_index(2173, %{creatures: creatures}) do
    for {unit, creature} <- creatures,
        gate = Map.get(@datacubes, creature_id(creature)),
        into: %{},
        do: {unit, gate}
  end

  def datacube_index(_world, _creatures), do: %{}

  @doc "Hide exactly one of the two models for each datacube."
  @spec datacube_hidden(datacube_gates(), integer() | nil) :: MapSet.t()
  def datacube_hidden(gates, _character_id) when map_size(gates) == 0, do: MapSet.new()

  def datacube_hidden(gates, character_id) do
    found = PlayerCache.datacubes(character_id)

    for {unit, {id, discovered?}} <- gates,
        Datacubes.has?(found, :datacube, id) != discovered?,
        into: MapSet.new(),
        do: unit
  end

  @type gate ::
          non_neg_integer()
          | {:objective_active | :checklist_clear | :checklist_set, non_neg_integer(),
             non_neg_integer()}
          | {:quest_held, non_neg_integer()}
          | {:from_step, non_neg_integer(), non_neg_integer()}
          | {:all_completed, [non_neg_integer()]}
          | {:untaken, [non_neg_integer()]}
          | LiveEventGivers.giver_gate()
          | {:not, gate()}
          | {:any, [gate()]}
          | {:all, [gate()]}

  @doc "Is `creature_id` a unit with a designed gate (`@designed` in the moduledoc)?"
  @spec designed?(non_neg_integer() | nil) :: boolean()
  def designed?(creature_id), do: Map.has_key?(@designed, creature_id)

  @doc """
  Is `creature_id` a prop whose unit is its open look (the Levian Bay gate)? Hidden means shut, so
  `/c why` says it stays shut (`BezgelorWorld.Why.Hidden`).
  """
  @spec shut_prop?(non_neg_integer() | nil) :: boolean()
  def shut_prop?(creature_id), do: creature_id in @shut_props

  # Units that appear with the effect of their own Creature2ActionSet when their gate opens before the player. Gizmo (70252, "All
  # Broke Up" 9958; set 1641 "Teleport In/Out Yellow - Halon Ring"): a recording (_4jrOVcqjXU 3:06) has the green and
  # yellow glow as Kaffee has put him together.
  @appear_with_effect [70_252]

  @doc """
  The creature as it is sent to a player whose gate for it has just opened: one of `@appear_with_effect` with the create flag that
  has the client play its birth sequence. A player who comes to it later sees it stand there.
  """
  @spec appearing(map()) :: map()
  def appearing(%{entity: %{creature_id: id}, spawn_def: %{} = spawn_def} = creature)
      when id in @appear_with_effect,
      do: %{creature | spawn_def: Map.put(spawn_def, :birth, true)}

  def appearing(creature), do: creature

  @doc "Index the quest gates by creature id and Decontamination's caged scene props by unit id."
  @spec index(map()) :: %{
          optional(non_neg_integer()) => non_neg_integer() | tuple(),
          optional(:decontamination_occupants) => map()
        }
  def index(%{creatures: creatures} = zone_creatures) do
    gates =
      creatures
      |> Map.values()
      |> Enum.map(&creature_id/1)
      |> Enum.uniq()
      |> Enum.flat_map(fn id ->
        case gate(id) do
          nil -> []
          prerequisite -> [{id, prerequisite}]
        end
      end)
      |> Map.new()

    case Decontamination.index(zone_creatures) do
      occupants when map_size(occupants) == 0 -> gates
      occupants -> Map.put(gates, :decontamination_occupants, occupants)
    end
  end

  def index(_zone_creatures), do: %{}

  @doc "The visibility prerequisite of Creature2 `creature_id` when the server applies it (see the moduledoc), else nil."
  @spec gate(non_neg_integer() | nil) :: gate() | nil
  def gate(creature_id) when is_map_key(@designed, creature_id),
    do: Map.fetch!(@designed, creature_id)

  def gate(creature_id) when is_map_key(@step_gates, creature_id) do
    if creature_id in Application.get_env(:bezgelor_world, :step_gates_off, []),
      do: nil,
      else: Map.fetch!(@step_gates, creature_id)
  end

  def gate(@hut_flame), do: {:checklist_set, 3886, 1}

  def gate(creature_id) when is_map_key(@replaced_by, creature_id) do
    with true <- BezgelorWorld.DesignedSpawns.switched_on?(%{switch: :museum_displays}),
         id when is_integer(id) <- gate(Map.fetch!(@replaced_by, creature_id)) do
      {:not, id}
    else
      _ -> nil
    end
  end

  def gate(creature_id) when is_integer(creature_id),
    do:
      LiveEventGivers.crowd_gate(creature_id) || client_gate(creature_id) ||
        LiveEventGivers.giver_gate(creature_id)

  def gate(_creature_id), do: nil

  defp client_gate(creature_id) do
    with {:ok, row} <- Store.get_creature_full(creature_id),
         id when is_integer(id) and id > 0 <- Map.get(row, :prerequisiteIdVisibility) do
      cond do
        # Chemical Warfare: 24400 requires objective 2's bit clear and the quest not
        # achieved or completed. Each spray shares the captured bit of its canister.
        # Keep this per-spawn rule scoped to the spray, not every type-94 gate.
        creature_id == @canister_spray and id == @spray_visibility -> {:checklist_clear, 4745, 2}
        quest_only?(id, @max_depth) -> id
        true -> nil
      end
    else
      _ -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc """
  The visibility prerequisite of Creature2 `creature_id` when it reads the unit's own checklist bit
  and the server applies it per unit (see the moduledoc), else nil.
  """
  @spec checklist_gate(non_neg_integer() | nil) :: non_neg_integer() | nil
  def checklist_gate(creature_id) do
    case bit_gate(creature_id) do
      {id, objectives} -> if Enum.all?(objectives, &owns_bit?(&1, creature_id)), do: id
      nil -> nil
    end
  end

  # Units whose client gate reads their own checklist bits beyond `checklist_gate/1` (an OR of the two
  # factions' quests, a bit that must be set): the zone reads the whole gate per unit, with the unit's
  # index (see the moduledoc). The Timed Explosive Markers and Timed Explosives of "Cutting the Power", the
  # Exile Battle Standards of "Striking Morale", the Flank Point Arrow of "Gates of Fire" and the Psi-Pository Deployment
  # Target of "Rocket Surgery", the Ooze Cannisters and Sample Tubes of "Refrigerator Raiders", and the Power Conduits
  # "World" of "Undermining Operation".
  @whole_gates [
    39_841,
    39_904,
    17_867,
    21_790,
    21_791,
    21_827,
    54_696,
    52_686,
    51_030,
    51_319,
    45_720,
    52_383
  ]

  # Fires on what a quest has the player burn (`Quest.BurnedUnits`), whose client gate reads the burned unit's bit: the
  # Resistance Tents' (30054, 10684) and the plague victims' (25274, 8521).
  @fire_gates [30_054, 25_274]

  # The Dreg Tents' fire (24415) is read per unit under 12141 (see the moduledoc). Its own 8463 still applies through
  # `index/1`: an abandoned 5609 stays in the log as Mentioned with its bits, and 8463 puts the fires out.
  @dreg_tent_fire 24_415
  @dreg_tent_burned 12_141

  defp whole_gate(@dreg_tent_fire), do: @dreg_tent_burned

  defp whole_gate(creature_id) when creature_id in @whole_gates or creature_id in @fire_gates do
    case Store.get_creature_full(creature_id) do
      {:ok, %{prerequisiteIdVisibility: id}} when is_integer(id) and id > 0 -> id
      _ -> nil
    end
  rescue
    ArgumentError -> nil
  end

  defp whole_gate(_creature_id), do: nil

  @doc """
  The visibility prerequisite of Creature2 `creature_id` when it reads the bits of checklist
  objectives that count other units, not this one: the unit stands for one of them (see the
  moduledoc), else nil. Two quests of one step for the two factions name the same units (the
  incubating Ikthian soldiers 26561 read 5891 and 5892, which both count 26259).
  """
  @spec follower_gate(non_neg_integer() | nil) :: non_neg_integer() | nil
  def follower_gate(creature_id) do
    case bit_gate(creature_id) do
      {id, objectives} -> if not Enum.any?(objectives, &owns_bit?(&1, creature_id)), do: id
      nil -> nil
    end
  end

  # Defense Breach: visibility prerequisite 26535 reads the hidden checklist (17804),
  # which names no units. Each entrance and its drill share the entrance's assigned bit.
  defp owns_bit?(%{id: 17_804}, creature_id) when creature_id in [17_549, 20_414], do: true
  defp owns_bit?(objective, creature_id), do: StepUnits.names?(objective, creature_id)

  # A visibility prerequisite whose checklist bits must all be clear (type 94, NotEqual, read
  # through plain AND references) and whose other conditions the server reads from the quest log:
  # `{prerequisite_id, the checklist objectives of those bits}`, else nil.
  defp bit_gate(creature_id) when is_integer(creature_id) do
    with {:ok, row} <- Store.get_creature_full(creature_id),
         id when is_integer(id) and id > 0 <- Map.get(row, :prerequisiteIdVisibility),
         {:ok, [_ | _] = bits} <- bit_conditions(id, @max_depth),
         objectives = bits |> Enum.uniq() |> Enum.map(&bit_objective/1),
         false <- nil in objectives do
      {id, Enum.uniq(objectives)}
    else
      _ -> nil
    end
  rescue
    ArgumentError -> nil
  end

  defp bit_gate(_creature_id), do: nil

  defp bit_objective({quest_id, index}) do
    with {:ok, info} <- Info.get(quest_id),
         %{} = objective <- Enum.at(info.objectives, index),
         true <- Info.checklist?(objective) do
      objective
    else
      _ -> nil
    end
  end

  # `{:ok, [{quest_id, objective_index}]}`, the bits prerequisite `id` needs clear, or :error.
  defp bit_conditions(_id, 0), do: :error

  defp bit_conditions(id, depth) do
    with {:ok, entry} <- Store.get_prerequisite(id),
         {:ok, bits} <-
           entry
           |> conditions()
           |> Enum.reduce_while({:ok, []}, &(bit_condition(&1, &2, depth) |> continue())) do
      # (An OR entry with a bit in it shows the unit for some other reason as well.)
      if bits != [] and Bitwise.band(Map.get(entry, :flags, 0), 1) == 1,
        do: :error,
        else: {:ok, bits}
    else
      _ -> :error
    end
  end

  defp bit_condition({@checklist_bit, @not_equal, quest_id, index}, {:ok, bits}, _depth),
    do: {:ok, [{quest_id, index} | bits]}

  defp bit_condition({type, _comparison, _object, _value}, acc, _depth) when type in @quest_types,
    do: acc

  defp bit_condition({@nested, comparison, nested, _value}, {:ok, bits}, depth) do
    cond do
      quest_only?(nested, depth - 1) ->
        {:ok, bits}

      comparison != @not_equal ->
        case bit_conditions(nested, depth - 1) do
          {:ok, more} -> {:ok, more ++ bits}
          :error -> :error
        end

      true ->
        :error
    end
  end

  defp bit_condition(_condition, _acc, _depth), do: :error

  defp continue(:error), do: {:halt, :error}
  defp continue(acc), do: {:cont, acc}

  defp conditions(entry) do
    for i <- 0..2,
        type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
        type != 0,
        do:
          {type, Map.get(entry, :"prerequisiteComparisonId#{i}", 0),
           Map.get(entry, :"objectId#{i}", 0), Map.get(entry, :"value#{i}", 0)}
  end

  @doc """
  The checklist gates of `zone_creatures`: `creature_id => prerequisite_id` for a creature whose
  gate reads its own bit (`checklist_gate/1`), and `{:unit, unit_id} => {prerequisite_id, index}`
  for a unit that follows the unit it stands on (`follower_gate/1`): every unit of that creature
  within #{@follow_radius} m of a unit its gate's objective counts, whose index it reads. A unit whose own
  entry names a prerequisite (`prerequisite_id` of a designed spawn) has that one, with no index.
  """
  @spec checklist_index(map()) :: %{
          (non_neg_integer() | {:unit, non_neg_integer()}) =>
            non_neg_integer() | {gate(), non_neg_integer() | nil}
        }
  def checklist_index(%{creatures: creatures}) do
    ids =
      creatures
      |> Map.values()
      |> Enum.map(&creature_id/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    own =
      for id <- ids,
          gate = checklist_gate(id) || whole_gate(id),
          gate != nil,
          into: leaving(creatures),
          do: {id, gate}

    placed =
      for {unit_id, %{spawn_def: %{prerequisite_id: gate}}} when is_integer(gate) <- creatures,
          into: own,
          do: {{:unit, unit_id}, {gate, nil}}

    for id <- ids, gate = follower_gate(id), gate != nil, reduce: placed do
      acc -> Map.merge(acc, follow(creatures, ids, id, gate))
    end
  end

  def checklist_index(_zone_creatures), do: %{}

  # A designed unit with a `gone_with` of its own (`BezgelorWorld.DesignedSpawns`) is there until that prerequisite is met.
  defp leaving(creatures) do
    for {unit_id, %{spawn_def: %{gone_with: id}}} <- creatures,
        quest_gate?(id),
        into: %{},
        do: {{:unit, unit_id}, {{:not, id}, nil}}
  end

  # The units of `creature_id` paired with the nearest unit that every objective of the gate counts,
  # when each of them has such a unit within @follow_radius; else none.
  defp follow(creatures, ids, creature_id, gate) do
    {_id, objectives} = bit_gate(creature_id)

    counted =
      for id <- ids, Enum.all?(objectives, &StepUnits.names?(&1, id)), into: MapSet.new(), do: id

    leaders = for {_u, c} <- creatures, MapSet.member?(counted, creature_id(c)), do: c

    pairs =
      for {unit_id, c} <- creatures, creature_id(c) == creature_id do
        {unit_id, nearest(leaders, position(c))}
      end

    if pairs != [] and Enum.all?(pairs, &match?({_, {_, d}} when d <= @follow_radius, &1)),
      do:
        Map.new(pairs, fn {unit_id, {leader, _d}} ->
          {{:unit, unit_id}, {gate, checklist_idx(leader)}}
        end),
      else: %{}
  end

  defp nearest(_leaders, nil), do: nil

  defp nearest(leaders, {x, y, z}) do
    leaders
    |> Enum.flat_map(fn c ->
      case position(c) do
        {a, b, d} -> [{c, :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (d - z) ** 2)}]
        nil -> []
      end
    end)
    |> Enum.min_by(&elem(&1, 1), fn -> nil end)
  end

  defp position(%{entity: %{position: {_, _, _} = position}}), do: position
  defp position(_creature), do: nil

  @doc """
  The units of `zone_creatures` a player with quest log `log` does not see by their checklist gate
  (`checklist_index/1`): the gate read with the unit's own index, as ServerEntityCreate sends it
  (its spawn's, 0 when it has none; none from 32 up), or a follower's with its unit's index; one its spawn entry names
  is read with none.
  """
  @spec checklist_hidden(map(), map(), struct()) :: MapSet.t()
  def checklist_hidden(%{creatures: creatures} = zone, gates, %QuestLog{} = log)
      when map_size(gates) > 0 do
    units = Creatures.units_by_creature(zone)

    # Only the units a gate names, not the whole zone; units of one gate and index share the answer.
    for({key, _gate} <- gates, do: gated_units(key, units))
    |> Enum.concat()
    |> Enum.reduce({MapSet.new(), %{}}, fn unit_id, {hidden, met} ->
      with %{} = creature <- Map.get(creatures, unit_id),
           {gate, idx} = key <- unit_gate(gates, unit_id, creature) do
        met =
          Map.put_new_lazy(met, key, fn ->
            unit_gate_met?(gate, idx, log)
          end)

        {if(met[key], do: hidden, else: MapSet.put(hidden, unit_id)), met}
      else
        _ -> {hidden, met}
      end
    end)
    |> elem(0)
  end

  def checklist_hidden(_zone_creatures, _gates, _log), do: MapSet.new()

  defp unit_gate_met?({:not, gate}, idx, log), do: not unit_gate_met?(gate, idx, log)

  defp unit_gate_met?(gate, idx, log),
    do: Prerequisite.met?(gate, Map.put(view(log), :checklist_idx, idx))

  defp gated_units({:unit, unit_id}, _units), do: [unit_id]
  defp gated_units(creature_id, units), do: Map.keys(Map.get(units, creature_id, %{}))

  defp unit_gate(gates, unit_id, creature) do
    case Map.get(gates, creature_id(creature)) do
      nil -> Map.get(gates, {:unit, unit_id})
      gate -> {gate, checklist_idx(creature)}
    end
  end

  defp checklist_idx(creature) do
    case Map.get(Map.get(creature, :spawn_def) || %{}, :quest_checklist_idx) || 0 do
      idx when is_integer(idx) and idx >= 0 and idx < 32 -> idx
      _ -> nil
    end
  end

  @doc """
  Can the server read prerequisite `id` from a quest log alone (the condition types above,
  nested up to #{@max_depth} deep)? `Zone.PortalPads` reads a pad's look by the same test.
  """
  @spec quest_gate?(non_neg_integer()) :: boolean()
  def quest_gate?(id) when is_integer(id) and id > 0, do: quest_only?(id, @max_depth)
  def quest_gate?(_id), do: false

  @doc "Does a player with quest log `log` see units of a creature whose gate is `prerequisite`?"
  @spec shown?(gate(), struct()) :: boolean()
  # The earlier copy of a unit, shown while the later copy's prerequisite is not met.
  def shown?({:not, prerequisite}, log), do: not shown?(prerequisite, log)

  # One creature for the twin quests of the two factions: shown when either gate is met.
  def shown?({:any, gates}, log), do: Enum.any?(gates, &shown?(&1, log))

  # Every one of the gates met (the Primal Life Anomalies: the delivery open and the talk done).
  def shown?({:all, gates}, log), do: Enum.all?(gates, &shown?(&1, log))

  def shown?({:objective_active, quest_id, index}, log),
    do: match?(%QuestLog{}, log) and QuestLog.objective_active?(log, quest_id, index)

  # From a step on: that objective is the current one, or the quest is achieved (not yet handed in).
  def shown?({:from_step, quest_id, index}, log),
    do:
      match?(%QuestLog{}, log) and
        (QuestLog.objective_active?(log, quest_id, index) or
           QuestLog.quest_state(log, quest_id) == @achieved)

  # Every one of the quests completed (handed in).
  def shown?({:all_completed, quest_ids}, log),
    do:
      match?(%QuestLog{}, log) and
        Enum.all?(quest_ids, &(QuestLog.quest_state(log, &1) == @completed))

  # One of the quests still to take: neither held nor handed in (the only giver of a quest, who stays for it).
  def shown?({:untaken, quest_ids}, log),
    do:
      match?(%QuestLog{}, log) and
        Enum.any?(
          quest_ids,
          &(QuestLog.quest_state(log, &1) not in [@accepted, @achieved, @completed])
        )

  # Held: accepted, or achieved and not yet handed in (completed, 3, is no longer held).
  def shown?({:quest_held, quest_id}, log),
    do:
      match?(%QuestLog{}, log) and
        QuestLog.quest_state(log, quest_id) in [@accepted, @achieved]

  # A live event's giver: while one of its events is on, and for the holder of one of its quests.
  def shown?({:event_giver, events, quest_ids}, log),
    do:
      Enum.any?(events, &LiveEvents.active?/1) or
        Enum.any?(quest_ids, &shown?({:quest_held, &1}, log))

  # Without a spawn index only the quest-wide part of this gate can be evaluated.
  def shown?({:checklist_clear, quest_id, _index}, %QuestLog{} = log),
    do: QuestLog.quest_state(log, quest_id) not in [@achieved, @completed]

  # A checklist gate needs a spawn index. Its per-unit check is in hidden/3.
  def shown?({:checklist_set, _, _}, _log), do: false

  def shown?(prerequisite, log), do: Prerequisite.met?(prerequisite, view(log))

  # A saved quest that could not be read counts as not taken for what a player sees: the copy of an NPC that stands before
  # the quest stays, with the other quests it has to give. (Where a condition decides on a quest, an item or a spell, it
  # counts as neither: `Spell.Prerequisite`.)
  defp view(log), do: %{quests: Map.replace(log, :unread, %{})}

  @doc """
  The units of `zone_creatures` a player with quest log `log` does not see: those of a
  creature in `gates` (`index/1`) whose gate the log does not meet, unless the creature
  stands in for a copy the zone does not have (`stand_ins/3`) or the unit was spawned for one
  player alone (`only_for`).
  """
  @spec hidden(map(), map(), struct()) :: MapSet.t()
  def hidden(zone_creatures, %{decontamination_occupants: occupants} = gates, log) do
    # The prisoners are scenery, not objective targets or stand-ins for other NPCs.
    zone_creatures
    |> hidden(Map.delete(gates, :decontamination_occupants), log)
    |> MapSet.union(Decontamination.hidden(occupants, log))
  end

  def hidden(_zone_creatures, gates, _log) when map_size(gates) == 0, do: MapSet.new()

  def hidden(
        %{creatures: creatures} = zone,
        %{@canister_spray => {:checklist_clear, quest_id, index} = gate} = gates,
        %QuestLog{} = log
      ) do
    hidden = hidden(zone, Map.delete(gates, @canister_spray), log)
    quest = log.quests[quest_id]
    objective = checklist_objective(quest, quest_id, index)
    show_unchecked? = shown?(gate, log)

    if show_unchecked? and is_nil(objective) do
      hidden
    else
      for {unit_id, _} <- Map.get(Creatures.units_by_creature(zone), @canister_spray, %{}),
          creature = creatures[unit_id],
          bit = get_in(creature, [:spawn_def, :quest_checklist_idx]),
          not show_unchecked? or QuestLog.checklist_bit?(quest, objective, index, bit),
          into: hidden,
          do: unit_id
    end
  end

  def hidden(
        %{creatures: creatures} = zone,
        %{@hut_flame => {:checklist_set, quest_id, index}} = gates,
        %QuestLog{} = log
      ) do
    hidden = hidden(zone, Map.delete(gates, @hut_flame), log)

    objective =
      with %{state: state} when state in [@accepted, @achieved] <- log.quests[quest_id],
           {:ok, info} <- Info.get(quest_id) do
        Enum.at(info.objectives, index)
      else
        _ -> nil
      end

    for {unit_id, _} <- Map.get(Creatures.units_by_creature(zone), @hut_flame, %{}),
        creature = creatures[unit_id],
        bit = get_in(creature, [:spawn_def, :quest_checklist_idx]),
        is_nil(objective) or
          not QuestLog.checklist_bit?(log.quests[quest_id], objective, index, bit),
        into: hidden,
        do: unit_id
  end

  def hidden(%{creatures: _} = zone, gates, log) do
    # (Many creatures share a gate: each is read once.)
    met = gates |> Map.values() |> Enum.uniq() |> Map.new(&{&1, shown?(&1, log)})
    gated_out = for {id, gate} <- gates, not met[gate], into: MapSet.new(), do: id

    if MapSet.size(gated_out) == 0 do
      MapSet.new()
    else
      units = Creatures.units_by_creature(zone)
      shown = for {id, _} <- units, not MapSet.member?(gated_out, id), into: MapSet.new(), do: id

      stay =
        gated_out
        |> MapSet.reject(&is_map_key(@step_gates, &1))
        |> stand_ins(shown, log)

      twins = for {later, earlier} <- @one_at_a_time, MapSet.member?(stay, earlier), do: later

      for id <- twins ++ MapSet.to_list(MapSet.difference(gated_out, stay)),
          {unit_id, _} <- Map.get(units, id, %{}),
          not own_copy?(zone.creatures[unit_id]),
          into: MapSet.new(),
          do: unit_id
    end
  end

  # (spawned for one player alone: `CreatureView.shown_to?/2` says who sees it)
  defp own_copy?(%{spawn_def: %{only_for: owner}}), do: owner != nil
  defp own_copy?(_creature), do: false

  @doc """
  The creatures of `hidden_ids` (gated out for quest log `log`) that the player needs now and
  that no creature of `shown_ids` (the zone's others) can serve: a receiver of a quest the
  player has achieved (unless the communicator takes it in), or a creature an open objective of
  an accepted quest names (`Quest.ObjectiveRules.matches?/3`, as a kill, a use or a talk).

  A gate shows the copy of an NPC for one step of a story, and the next step's copy takes over
  (Sergeant Kormak of Tremor Ridge is 16664 until "He's the Brains" 3765 is achieved, then 21263,
  who takes it in; `designed_scenery.json` has him, GitHub #1626). Where the zone does not have the copy for the
  player's step (53295, Rogum's escort copy for "Touring Woodhaven" 9087, comes with the tour only), the copy it has
  stands in for it, as it did before the gates were applied, so the step can still be done. A giver has no stand-in.
  One who stays for a hand-in keeps the later copy on his spot out of view (`@one_at_a_time`). Designed
  (docs/design/designed-values.md, Quests: "Quest-state copies of an NPC").
  """
  @spec stand_ins(MapSet.t(), MapSet.t(), struct()) :: MapSet.t()
  def stand_ins(hidden_ids, shown_ids, log) do
    active = QuestLog.active(log)

    receivers =
      for %{id: quest_id, state: @achieved} <- active,
          {:ok, info} <- [Info.get(quest_id)],
          not Info.communicator_received?(info),
          ids = Relations.receivers(quest_id),
          not Enum.any?(ids, &MapSet.member?(shown_ids, &1)),
          id <- ids,
          MapSet.member?(hidden_ids, id),
          do: id

    # (What a step names stays the same while the server runs: `Quest.StepUnits` asks each creature once.)
    StepUnits.note(:hidden, hidden_ids)

    open =
      for %{id: quest_id, state: @accepted} <- active,
          {:ok, info} <- [Info.get(quest_id)],
          {objective, index} <- Enum.with_index(info.objectives),
          QuestLog.objective_active?(log, quest_id, index),
          needed = StepUnits.named(objective, hidden_ids),
          needed != [],
          do: {objective, needed}

    if open != [], do: StepUnits.note(:shown, shown_ids)

    targets =
      for {objective, needed} <- open,
          not StepUnits.served?(objective, shown_ids),
          id <- needed,
          do: id

    MapSet.new(receivers ++ targets)
  end

  defp checklist_objective(%{state: @accepted}, quest_id, index) do
    case Info.get(quest_id) do
      {:ok, info} -> Enum.at(info.objectives, index)
      :error -> nil
    end
  end

  defp checklist_objective(_quest, _quest_id, _index), do: nil

  defp quest_only?(_id, 0), do: false

  defp quest_only?(id, depth) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        conditions =
          for i <- 0..2,
              type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
              type != 0,
              do: {type, Map.get(entry, :"objectId#{i}", 0)}

        conditions != [] and
          Enum.all?(conditions, fn
            {type, _object} when type in @quest_types -> true
            {@nested, nested} -> quest_only?(nested, depth - 1)
            _ -> false
          end)

      :error ->
        false
    end
  end

  @mission_bit 220
  # PrerequisiteType Path, the unit's own bit in a path mission, PathMissionComplete; comparison Equal.
  @path 52
  @unit_bit 107
  @mission_complete 67
  @equal 1

  @doc """
  The units of `zone_creatures` whose client gate reads only bits of path missions, is that of a power map's unit, or is
  that of a Scientist's scan target (the moduledoc says what each may read), `%{unit_id => {prerequisite, checklist index}}`. The
  zone indexes them when it loads.
  """
  @spec path_index(map()) :: %{
          non_neg_integer() => {non_neg_integer(), non_neg_integer() | nil}
        }
  def path_index(%{creatures: creatures}) do
    gates =
      for id <- creatures |> Enum.map(fn {_, c} -> creature_id(c) end) |> Enum.uniq(),
          id != nil,
          {:ok, row} <- [Store.get_creature_full(id)],
          gate = Map.get(row, :prerequisiteIdVisibility, 0),
          is_integer(gate) and gate > 0,
          path_only?(gate, id, @max_depth) or power_map_gate?(gate),
          into: %{},
          do: {id, gate}

    for {unit_id, creature} <- creatures,
        gate = gates[creature_id(creature)],
        into: %{},
        do: {unit_id, {gate, get_in(creature, [:spawn_def, :quest_checklist_idx])}}
  end

  def path_index(_zone_creatures), do: %{}

  # PrerequisiteType ChallengeRequirement: the challenge runs (or, NotEqual, does not).
  @challenge_running 69

  @doc """
  The units of `zone_creatures` whose client gate asks only whether a challenge runs, `%{unit_id => prerequisite}`: the
  Thayd Vinds (53365) of "Bursting Their Bubble" (1004). The zone indexes them when it loads.
  """
  @spec challenge_index(map()) :: %{non_neg_integer() => non_neg_integer()}
  def challenge_index(%{creatures: creatures}) do
    gates =
      for id <- creatures |> Enum.map(fn {_, c} -> creature_id(c) end) |> Enum.uniq(),
          id != nil,
          {:ok, row} <- [Store.get_creature_full(id)],
          gate = Map.get(row, :prerequisiteIdVisibility, 0),
          is_integer(gate) and gate > 0,
          challenge_only?(gate),
          into: %{},
          do: {id, gate}

    for {unit_id, creature} <- creatures,
        gate = gates[creature_id(creature)],
        into: %{},
        do: {unit_id, gate}
  end

  def challenge_index(_zone_creatures), do: %{}

  @doc """
  The units of `gates` (`challenge_index/1`) a player does not see; `view` is what is known of their challenges
  (`BezgelorWorld.Zone.PlayerChallenges.unit_view/2`).
  """
  @spec challenge_hidden(map(), map()) :: MapSet.t()
  def challenge_hidden(gates, view) do
    view = Map.put(view, :type, :player)

    for {unit_id, gate} <- gates,
        not Prerequisite.met?(gate, view),
        into: MapSet.new(),
        do: unit_id
  end

  defp challenge_only?(id) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        conditions = conditions(entry)
        conditions != [] and Enum.all?(conditions, &match?({@challenge_running, _, _, _}, &1))

      _ ->
        false
    end
  end

  @doc """
  The units of `gates` (`path_index/1`) a player does not see; `view` is what the player's path holds
  (`BezgelorWorld.Zone.PlayerPaths.unit_view/1`), the active path as `:path` and the player's faction as `:base_faction`.
  """
  @spec path_hidden(map(), map()) :: MapSet.t()
  def path_hidden(gates, view) do
    view =
      view
      |> Map.put_new(:path_missions, %{})
      |> Map.put_new(:path, nil)
      |> Map.put(:type, :player)

    for {unit_id, {gate, bit}} <- gates,
        view = Map.put(view, :prerequisite_other_unit, %{quest_checklist_idx: bit}),
        not Prerequisite.met?(gate, view),
        into: MapSet.new(),
        do: unit_id
  end

  # PathEnum Scientist, and PathMission.pathMissionTypeEnum of the scan missions.
  @scientist_path 2
  @scan_missions [2, 14, 20, 23]
  # PrerequisiteType PathMissionState, and the mission type whose units it shows here.
  @mission_state 155
  @base_faction 250
  @power_map 18

  defp path_only?(_id, _creature_id, 0), do: false

  defp path_only?(id, creature_id, depth) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        conditions = conditions(entry)

        conditions != [] and
          Enum.all?(conditions, fn
            {@mission_bit, _comparison, _mission, _bit} -> true
            {@path, @equal, _object, @scientist_path} -> true
            {@unit_bit, _comparison, mission, _value} -> scans?(mission, creature_id)
            {@mission_complete, _comparison, _object, mission} -> scans?(mission, creature_id)
            {@nested, _comparison, nested, _value} -> path_only?(nested, creature_id, depth - 1)
            _ -> false
          end)

      _ ->
        false
    end
  end

  # Does the gate read the state of a power map (PathMissionState, 155) and at most the active path and the
  # player's faction beside it?
  defp power_map_gate?(id) do
    conditions = flat_conditions(id, @max_depth)

    Enum.any?(conditions, &match?({@mission_state, _, _, _}, &1)) and
      Enum.all?(conditions, fn
        {@mission_state, _comparison, mission, _state} -> power_map?(mission)
        {@path, _comparison, _object, _path} -> true
        {@base_faction, _comparison, _object, _faction} -> true
        _ -> false
      end)
  end

  defp flat_conditions(_id, 0), do: [:too_deep]

  defp flat_conditions(id, depth) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        Enum.flat_map(conditions(entry), fn
          {@nested, _comparison, nested, _value} -> flat_conditions(nested, depth - 1)
          condition -> [condition]
        end)

      _ ->
        [:unknown]
    end
  end

  defp power_map?(mission_id),
    do: match?(%{pathMissionTypeEnum: @power_map}, Paths.mission(mission_id))

  # Is `creature_id` a target of scan mission `mission_id`?
  defp scans?(mission_id, creature_id) do
    case Paths.mission(mission_id) do
      %{pathMissionTypeEnum: type} = row when type in @scan_missions ->
        creature_id in Scientist.targets(row)

      _ ->
        false
    end
  end

  @doc """
  The units of `zone_creatures` limited to one faction, `%{unit_id => faction_id}`: the derived
  returns of the one-way ships (`BezgelorWorld.TransportShips` entries with a faction) and the Soldier
  beacons with visibility prerequisite 18 (Dominion) or 19 (Exiles). The zone indexes them when it loads.
  """
  @spec faction_limited(map()) :: %{non_neg_integer() => non_neg_integer()}
  def faction_limited(%{creatures: creatures}) do
    units = for {unit_id, creature} <- creatures, id = creature_id(creature), do: {unit_id, id}

    # (The row is read once per creature id: a world has tens of thousands of units.)
    factions =
      for id <- units |> Enum.map(&elem(&1, 1)) |> Enum.uniq(),
          faction = faction_of(id),
          into: %{},
          do: {id, faction}

    for {unit_id, id} <- units, faction = factions[id], into: %{}, do: {unit_id, faction}
  end

  def faction_limited(_zone_creatures), do: %{}

  defp faction_of(creature_id) do
    case BezgelorWorld.TransportShips.get(creature_id) do
      %{faction: faction} -> faction
      _ -> beacon_faction(creature_id)
    end
  end

  # The faction a Soldier mission's beacon is for, nil for one both use and for any other unit.
  defp beacon_faction(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{pathMissionIdSoldier: mission, prerequisiteIdVisibility: gate}}
      when is_integer(mission) and mission > 0 ->
        Map.get(@beacon_factions, gate)

      _ ->
        nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc """
  The units of `limited` (`faction_limited/1`) a player of `faction_id` does not see: those of
  the other faction. The client draws some of them for both factions (44777 has no prerequisite
  at all; 70780 and 70781 are drawn for both, dim for one), so the server does not send them.
  A player of no known faction is shown everything, as before.
  """
  @spec faction_hidden(map(), non_neg_integer() | nil) :: MapSet.t()
  def faction_hidden(limited, faction_id) when is_integer(faction_id) do
    for {unit_id, faction} <- limited, faction != faction_id, into: MapSet.new(), do: unit_id
  end

  def faction_hidden(_limited, _faction_id), do: MapSet.new()

  @doc """
  The units of `hand_ins` (`%{unit_id => the quests it takes in}`, the units a live event that is off
  leaves standing, `BezgelorWorld.Zone.LiveEventHooks`) a player with quest log `log` does not see: all
  but those that take in a quest the player has achieved.
  """
  @spec hand_in_hidden(%{non_neg_integer() => [non_neg_integer()]}, struct()) :: MapSet.t()
  def hand_in_hidden(hand_ins, log) do
    for {unit_id, quests} <- hand_ins,
        not Enum.any?(quests, &(QuestLog.quest_state(log, &1) == @achieved)),
        into: MapSet.new(),
        do: unit_id
  end

  defp creature_id(%{entity: %{creature_id: id}}) when is_integer(id), do: id
  defp creature_id(_creature), do: nil
end
