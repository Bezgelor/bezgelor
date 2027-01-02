# Instances of levels 15 to 20: Stormtalon's Lair and Infestation

Milestone 16-30, first chunk. The instances whose entry level is in or just above the band: Stormtalon's Lair (dungeon,
world 382, portal levels 17 to 20, finder map 10 needs 20) and the Infestation expedition (world 1232, finder map 74, entry
19 and up). Dated 2026-11-04.

## Stormtalon's Lair

Status: **a five-character over-the-wire clear exists and passes**; the fights are not fought over the wire.

Evidence (all in `apps/bezgelor_world/test/`):

| Test | What it covers |
|---|---|
| `e2e/stormtalons_lair_session_test.exs`, "... enter ... by command and clear it" | five clients (Warrior, Medic, Esper, Stalker, Spellslinger, level 20) log in, group up, `!instance enter 382`, clear Blade-Wind (barrier phase, four Channelers), the miniboss, Aethros (two Air Shifts, Gusts, Tempests), the arena walk, Stormtalon (Static Waves, Eye of the Storm); event 145 ends in success; zero deaths; leader leaves by the exit portal, the others by command |
| the same file, "a group of five of mixed classes queues ..." | the same clear, entered through the group finder: party queue for map 10 (type 1 dungeon), a role check (Warrior tank, Medic healer, three damage), ready check, MatchJoined, ChangeWorld to 382, MatchEntered, then MatchFinished and the Leave button |
| both | every member gets ServerPublicEventEnd and ServerExperienceGained (ExpReason PublicEvent); the event records a medal for each of the five; no lockout is saved (the instance data says period none) |
| `bezgelor_world/script/stormtalons_lair_test.exs` | the map script, bosses and phases, in a zone |
| `encounter_sim/stormtalons_lair_sim_test.exs` (tag `encounter_sim`, on demand) | the real fights, every ability on both sides, five level 20 bots; report `docs/community/test-reports/stormtalons-lair-sim-2026-10-13.md` (Blade-Wind 2:30, Aethros 3:11, Stormtalon 3:37, both optional minibosses about 1:10 to 1:25, all killed 2 of 2) |
| `bezgelor_world/zone/portal_pads_test.exs` | the In and Out portals are walk-in pads (zone level, not over the wire) |

What the over-the-wire clear does **not** cover:

* The bosses are brought down with the GM damage command (`!script damage`); Lightning Strikes on Channelers and the
  Kick that breaks Tempest or Static Wave are triggered on the zone's scripts, not cast by the clients. The abilities are
  fought only in the simulator (which uses bots, not clients, and has not been rerun since 2026-10-13).
* Entry by walking into the In portal (InstancePortal row 13, level range 17 to 20) from the open world is not done over
  the wire; the test enters by command or by the finder. The portal level gate (17) and the finder gate for map 10 (20) are
  not exercised for Stormtalon; the gate itself is exercised for Infestation (below).
* Boss loot, credits and gear from the event reward are not asserted (only the experience packet and the medal record).
  Covered since 2026-11-10 for Stormtalon himself in the by-command clear (see "Wire gaps pass" below).
* Only one of the two optional minibosses appears per run (random); both are covered by the simulator only.
* Wipes, deaths and resurrection, the timer bonus, the five side challenges, the veteran and prime modes are not run.
* Run length: about 32 s, not the retail 25 to 35 minutes (bosses fall to GM damage).

Gap found and fixed: the dungeon's script never told the group finder the run was over (`on_public_event_finish/3` returned
`:ok`; Evil from the Ether and the other expeditions return `{:match, :finish, result}`). A group that came in by the finder
never received MatchFinished and the match stayed in progress. The script now returns the finish action; the finder test
above is the evidence. A run by command is unaffected.

## Infestation (expedition)

Status: **a five-character finder-to-reward run over the wire exists and passes; the Cyclopean Parasite is not fought.**

Evidence:

| Test | What it covers |
|---|---|
| `e2e/infestation_session_test.exs`, the mission | five mixed-class level 20 clients group up and queue for map 74 (type 8), role check, ready check, MatchJoined, ChangeWorld to 1232, MatchEntered; walk to the airlock and the medical bay (ClientEntityCommand); the vents, breaches, supplies and the Parasite's step are advanced by the GM interface; the Lumbering Parasites (22669), the Lashing Terror pack (53820) and the Cyclopean Parasite (26833) are killed by creature damage; event 95 ends in success; every client gets PublicEventEnd, ExperienceGained and MatchFinished; five medals; no lockout |
| the same file, level gate | a level 18 character queueing for map 74 gets the finder's Level result and is not queued |
| `shiphand/infestation_test.exs` | the same mission in a zone instance (ScriptCase), the packets checked by the client oracle when present, plus the vent contamination aura and the medical-bay waves |
| `shiphand/shiphand_data_test.exs`, `matching/data_test.exs` | data and finder map definitions |

Simulated or missing:

* Simulated steps: closing the vents, the hull breaches, the contaminated shiphands, the medical supplies and the Parasite's
  step 4699 are advanced with `Instance.activity {:advance, ...}`, not by a client interacting with the objects over the wire.
* The Cyclopean Parasite and the Lashing Fiend/Terror are killed, not fought: there is no encounter simulator strategy for
  Infestation (`docs/community/instance-testing.md`: "Not simulated yet", fidelity level 2).
* The Blue Sparrow transport portal (open world 22, InstancePortal 31) entry is not walked over the wire.
* Loot, credits and the gold-medal optional objectives are not asserted over the wire (the zone test asserts medal tier 3).
* Veteran mode is not run.

## Not covered by this chunk

The class abilities and AMPs of levels 15 to 20 are separate chunks of the milestone and were not examined here.

## Coverage pass (2026-11-06, branch `instances-15-20-gaps`)

Over the wire, `e2e/instances_15_20_session_test.exs` (10 tests). The fixes it found are listed at the end.

### Closed by this pass

| Gap in the lists above | What now covers it |
|---|---|
| Walking into the Stormtalon In portal (creature 23700, Galeras, InstancePortal 13, 17 to 20, type 0) | a level 17 clicks the door, answers the game mode dialog, and arrives in world 382 |
| The level 17 gate on that portal | a level 16 is refused with the wrong-level error; no dialog; no instance created |
| The finder gate for map 10 (level 20) | a level 19 queued as a dungeon (type 1) gets the finder's level result; nothing queued |
| Infestation by portal, Exile door in Galeras (creature 22988, InstancePortal 7, 17 to 24, no dialog) | a level 17 arrives in world 1232; a level 16 is refused |
| Infestation by portal, Dominion door in world 22 (creature 36831, InstancePortal 31, 17 to 24) | a level 17 Dominion character arrives in world 1232 |
| The expedition finder's level gate (map 74, 19 and up) | a level 18 gets the level result; a level 19 queues (the join, not a refusal) |
| A wipe of Stormtalon's Lair (by command) | five level 20 characters are all killed (`!death kill`), revived (`!death revive`), and leave by `!instance leave`; afterwards no occupant, no queue entry and no lockout |
| A member who drops the connection mid-run | the place is gone from the run at once (no ghost); on login it is back in the run; `!instance enter` again stays in the run (fixed, below); all five leave cleanly |

### Reward packets (what the server sends, and what is asserted)

The by-command clear of Stormtalon's Lair (`stormtalons_lair_session_test.exs`, "... enter ... by command and clear it")
asserts ServerPublicEventEnd for every member, ServerExperienceGained (ExpReason PublicEvent) for every member, and a
medal for each of the five. Over the wire, the leader's inbox over the whole run also holds ServerItemAdd, ServerLootNotify
and ServerCombatReward (seen in a run of 2026-11-06; the counts are of the whole run, so they include the fights, and
the reward alone was not isolated). **Not asserted:** which items or credits a boss grants, and whether the final boss's
loot arrives. Pinning them needs a fixed loot seed or a per-boss loot table check; left uncovered (owner choice, below).
Done on 2026-11-10 with a test-only loot seed: see "Wire gaps pass" below.

### Still uncovered (all four wire items closed on 2026-11-10, see "Wire gaps pass" below, except the fights)

* The finder path of the wipe: a group that queued, entered, wiped and left by the finder (MatchFinished, no match left
  open). The by-command wipe has no matching state, so the "no stuck match" check of the finder is not done here.
* A member who logs out mid-run **by the finder** (the finder's state after the drop). Only the by-command drop is covered.
* Infestation's wipe and its leave (only the Stormtalon wipe is over the wire).
* The Stormtalon fights and the boss mechanics (unchanged: GM damage, see above).

### Owner choices (not changed; written here)

1. **The portal's maximum level is not enforced.** `Rules.level_ok?/2` checks only the minimum: InstancePortal 13 (17 to 20)
   admits a level 25 character, and so do the Infestation doors (17 to 24). Retail's intent for "levels 17 to 20" is
   not in the data. Options: (a) keep admitting any level at or above the minimum (current); (b) refuse above the
   maximum with the wrong-level error; (c) admit above, but scale the instance to the portal's range (the instance's
   normal creature level is already 20). Our lean: (c), since refusing a level 25 at a level 20 dungeon's door is a
   retail-unlike wall, and the scaling is what the instance data already says.
2. **Infestation admits 17 and up by its doors, but the expedition finder needs 19.** A level 17 or 18 enters Infestation
   by walking through a door (portal 7 or 31) that the finder would refuse. Options: (a) raise both doors to 19 (the
   portal rows are the client's; this is a data change); (b) keep the doors at 17 and treat the finder's 19 as the
   queue's rule only (current); (c) refuse the door below 19 in the server's entry check. Our lean: (b), since the
   expedition's own "19 and up" is in the matching data and the door is the older rule. Owner to confirm.
3. **Rewards.** Whether a dungeon's reward packets should be asserted item by item (needs a loot seed) is a test-depth
   choice, not a server fix.

### Server fixes found by this pass (each with its test first)

* **`!instance enter <world>` by a character who is already in that instance was refused** (`instance_invalid_destination`,
  no move). The same-instance branch of `Instances.destination/2` kept the entrance position unresolved. Fix: resolve the
  entrance to the instance's start (`enter/3` with the current instance id). Test: the re-entry step of the ghost test.
* **Re-entering the same instance cleared the place it had just reserved.** `Teleport.teleport_to/2` tells the instance
  manager to leave the zone the player is in; when the destination is that same instance, the leave cleared the
  reservation the destination had made, and the player came in as nobody's. Fix: `leave_map/2` skips the leave when the
  target key is the session's zone key. Test: the same ghost test.

## Wire gaps pass (2026-11-10, branch `instance-wire-gaps`)

Closes the three lists of "Still uncovered" above that are about the wire: boss loot and rewards, the group finder's wipe,
logout and leave, and Infestation's wipe and leave. The bez-2kmr behaviours (the portal's maximum level, Infestation's door
at 17 against the finder's 19) are not touched.

### A fixed loot seed (test builds only)

`BezgelorWorld.Loot.Seed` gives every random draw of the loot framework its source: the drops of a kill
(`{:kill, creature_id}`), each member's need or greed value (`{:roll, creature_id, item_id, member_index}`), the draw that
breaks a tie (`{:decide, creature_id, item_id}`) and the gear of a public event's reward
(`{:event_reward, event_id, class_id}`). Without a seed the source is
`&:rand.uniform/0`, exactly as before. A seed can be set only in a `MIX_ENV=test` build (as `BezgelorCore.TimeScale`): in
any other build `Seed.seed/0` is nil and the application environment is not read. A seeded source is a generator of its
own, so the zone's own random draws are left alone. Unit test: `test/loot/seed_test.exs`. The test helper is
`GroupRun.loot_seed!/1`.

### Boss loot and rewards over the wire

The by-command run of three instances now asserts, under a fixed seed and with the live quest store (`GroupRun.db_store!/0`,
so a reward's credits are written to the database as on a live server; the suite's default keeps quest state in memory):

| Instance (band) | Test | Boss |
|---|---|---|
| Stormtalon's Lair (15 to 20) | `stormtalons_lair_session_test.exs`, "... enter ... by command and clear it" | Stormtalon (17163, group Prime) |
| Ruins of Kel Voreth (20 to 25) | `kel_voreth_group_session_test.exs`, "... by command and clear it" | Forgemaster Trogun (32531, group Prime) |
| Rage Logic (25 to 30) | `rage_logic_group_session_test.exs`, "... by command and play it to Axiom" | Axiom (32326, solo Superior), killed by the leader's GM damage over the wire |

Each checks (`GroupRun.assert_event_reward/6`, `GroupRun.take_boss_loot/6`):

* the event's reward for each member's medal: the credits (ServerCombatReward with the new total) and exactly the gear the
  seed gives the member's class, found in its bags;
* the boss's drops: every member gets ServerLootNotify for the corpse, and the drops are exactly what the seed makes the boss
  drop for the five (`Roller.roll/2` with the same source);
* every item is rolled for (the group's default rules are need before greed): the five greed it over the wire
  (ClientLootRollAction), each member hears the five rolls (ServerLootRoll) and the winner (ServerLootWinner), which is the
  member the seed's values name, and every member sees ServerLootGrant to the winner; the item is in the winner's bags (a
  material goes to the supply satchel);
* the credits are free for all: the leader presses the Vacuum key (ClientLootVacuum); each member is told its share of the
  boss's credits (ServerChannelUpdateLoot) and a total (ServerCombatReward) that is its credits before plus every share it was
  told of; the total is the one on record.

Observed (not changed): the Vacuum key takes every lootable cash pinata of the party at any distance (the client offers it so,
see `Zone.Loot`), so the leader's press at the end of a run collects the credits of all the run's kills; each is split
between the members within 100 m of that pinata, and the members who had walked on get nothing of the earlier ones.
Whether a far vacuum should still share with the whole party is an owner question.

### The group finder: a wipe, a logout, a member who leaves and comes back (Stormtalon's Lair)

In `instances_15_20_session_test.exs`, five level 20 characters matched into map 10:

* **Wipe and leave.** All five die (`!death kill`) and are revived (`!death revive`); the match is still in progress with the
  five inside; each presses the Leave button (MatchLeft, ChangeWorld back to world 426). Afterwards no place in an instance,
  no lockout, no queue entry, no match for any of the five and no match left open for the instance.
* **Logout and rejoin.** A member drops the connection: its place in the instance is gone at once, the finder keeps it a
  member of the match (not inside). It logs in again: back in the run, told MatchJoined (map 10) and MatchEntered, counted
  inside; its return location is still world 426. The five leave by the Leave button; nothing is left.
* **Leave and come back.** A member leaves by `!instance leave`: MatchExited, back in world 426, still a member (a dungeon
  run can be re-entered). It comes back with the finder's transfer (ClientMatchingTransferIntoMatch): ChangeWorld into the
  same instance, MatchEntered. The five leave by the Leave button; nothing is left.

### Infestation: its own wipe and leave

* **By the finder** (map 74, five level 20): all five die and are revived; event 95 is still active, the match in progress
  with the five inside; each presses the Leave button; nothing is left (no place, lockout, queue entry or match).
* **By command** (`!instance enter 1232`): the same wipe; the five leave by `!instance leave`; nothing is left.

### Server fixes

None: every new test passed against the server as it was, once the test was right. What the tests needed:

* The suite keeps quest state, and so a public event's credits, in memory (`test_helper.exs`), while loot credits are written
  to the database; a run that checks both totals uses the live quest store.
* Rage Logic's two moves into the same instance give each member its normal health back (the zone loads it again), and the
  run had raised it only once; a member killed by the Ragebots could not stand in the factory door's trigger volume and
  objective 786 stayed active now and then. The run raises health again after each move.
* A player logging back into its run gets the login's own ChangeWorld (into the run); a kept inbox must drop it before the
  next move is read.

### Still uncovered

* The Stormtalon, Kel Voreth and Rage Logic fights and boss mechanics (GM damage, as before).
* Loot of the other instances of the bands (War of the Wilds, Evil from the Ether, the Siege, Infestation's Cyclopean
  Parasite), master loot, round robin, need rolls, and a roll left to time out.
* The finder's wipe and logout for an expedition with teleports inside it (Evil from the Ether, Rage Logic), and a member who
  logs back in after the relog grace.

### Test results of this pass

Run from `apps/bezgelor_world` with `MIX_ENV=test`, output to a file:

* The instance set (the session files of Stormtalon's Lair, Infestation, the 15-20 gates, Kel Voreth (both), War of the Wilds
  (both), Evil from the Ether, Rage Logic, the Siege (both), the 25-30 portals, `instance_session`, `matching_session`,
  `shiphand_session`, `group_session`, `client_session`, with `test/shiphand`, `test/matching`, `test/instances` and
  `test/loot`): 307 tests, 0 failures (770 s).
* `test/quest`: 5 properties, 567 tests, 0 failures (312 s).
* `test/e2e/day_one_test.exs --include day_one` (warrior, fast): 1 test, 0 failures (2432 s).
* Alone, repeated: `rage_logic_group_session` 3 runs of 3 tests, 0 failures; the five new tests of
  `instances_15_20_session` in a fixed order, 0 failures.
