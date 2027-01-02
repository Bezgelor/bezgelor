# Chat commands for every player

Beside `!bug` ([bug-reports.md](bug-reports.md)), four more commands are open to every player (they
are not behind `allowed?`, and they do not appear as `gm.command` events). They exist for two
reasons: a player who is stuck, confused or curious gets an answer in the game, and the project
learns from those moments (where players get trapped, what they cannot do, what veterans
remember). The values chosen are in [designed-values.md](designed-values.md) ("Player commands
for everyone").

| Command | What it does | Module |
|---|---|---|
| `/c idea <text>` | Stores a suggestion, apart from bug reports | `BezgelorWorld.Ideas` |
| `!remember <text>` | Records how something worked in the original game, with where the player stood | `BezgelorWorld.Memory.*` |
| `!stuck` | After 10 s standing still, moves the player to a safe place | `BezgelorWorld.Stuck`, `Zone.CommandHooks` |
| `/c leave` | Out of the dungeon, adventure or expedition the player is in, at once, to where they entered | `BezgelorWorld.Instances.Leave` |
| `!why [number \| words]` | Says in plain words why a quest, creature, object, ability or item does not work | `BezgelorWorld.Why.*` |
| `!why quest [id] [step] [details]` | A quest step by step: what each step counts, what it waits for, where its units are, its known issues | `BezgelorWorld.Why.Objective` |
| `/c next` | Where the next quests for the player's level are | `BezgelorWorld.NextQuests` |
| `!known [id]` | The known issues of the player's quests (beads staff marked `known-issue`) | `BezgelorWorld.BugReport.KnownIssues` |
| `!progress` | Says how far along the place is and what is a guess | `BezgelorWorld.Guess` |

Every command answers `help` (`!stuck help`, `!why help`, ...). Every reply is short plain text
(system chat), with no internal ids unless they help the player.

**How players type them (2026-10-14):** `/c stuck`, `/c bug`, `/c why`, ... The client's own
`/c` slash command sends the text after it as ClientCheat, which
`BezgelorWorld.Handler.ClientCheatHandler` runs through `ClientChatHandler.run_command/3`, the
same dispatch as a `!` line. `!` keeps working in the chat box, but pressing `!` with the box
closed fires an action bar slot, while `/` opens the box. Replies and help name the `/c` form.
The command names in this document keep the `!` they were designed with. Research and client
evidence: [2026-10-14-slash-commands.md](../research/2026-10-14-slash-commands.md); player guide:
[typing-commands.md](../players/typing-commands.md).

```
 chat handler ── dispatch ──▶ BezgelorWorld.PlayerCommands.verbs  (not a GM command, no gm.command)
        │
        ├── !remember ─▶ Memory.Chat ─▶ Memory.Conversation (pure) ─▶ Memory.Records ─▶ player_memories
        ├── !stuck ────▶ Stuck.Chat ───▶ Zone.Instance.stuck_start ─▶ Zone.CommandHooks (timer, hooks)
        │                                                        └─▶ {:teleport_to, ..} to the connection
        ├── !why ──────▶ Why.Chat ─┐
        └── !progress ──▶ Guess.Chat ┴─▶ PlayerCommands.snapshot ─▶ Zone.Instance.command_snapshot
                                          (one call; the zone's state is read, never changed)
```

Events (the stream, `Bezgelor.Events`): `memory.recorded`, `memory.refused`, `stuck.started`,
`stuck.cancelled`, `stuck.refused`, `player.unstuck`, `why.asked`, `guess.asked`. None carries
what the player typed: `memory.recorded` has the text's length, `why.asked` what it was about
(quest, target, ability, item) and how it was answered.

## `/c idea`: suggestions

Suggestions are kept apart from bug reports: their own table (`player_ideas`), staff page
(`/admin/ideas`) and permissions (`ideas.view`, `ideas.review`).

* `/c idea <words>` stores them at once and answers with one thank-you line. There are no questions.
* `/c idea` or `/c idea help` explains the command. `/c idea list` shows the account's five newest.
  Only the exact words `help`, `?` and `list` are commands; a longer line starting with them is an idea.
* Up to 500 characters. A longer line is refused with its length, never cut. Control characters
  become spaces.
* Stored: account, character id and name, world, zone, server instance (realm), server build, the
  words, a status and the time. No logs, events or position. Nothing is filed in the tracker,
  mailed, posted or put on the event stream.
* Status (`new`, `considering`, `planned`, `done`, `declined`) is for staff; players are not shown it.
* The player's own ideas are also on the website: the ten newest on the dashboard, all of them at
  `/dashboard/ideas`.
* Limits per account: see [designed-values.md](designed-values.md) ("Player ideas").
* A closed (soft-deleted) account's ideas are kept, as its bug reports are.

## `!remember`: what veterans recall

Retail WildStar is gone and its servers' knowledge went with it. Veterans remember things no
table holds ("Stormtalon's lightning came about every 30 seconds"). `!remember` takes it down
where the data work can use it. **A memory is a lead, not a fact**: it is stored `new`, shown to a
person with the guesses it might settle, and changes no data.

* `!remember <text>` records at once (up to 500 characters; longer is refused with the count,
  never cut). `!remember quest` lists the player's quests as `!bug` does; `!remember quest 2`
  picks one and the next memory carries it (for 10 minutes). The state is a pure machine
  (`Memory.Conversation`), kept in the connection's session like the `!bug` conversation.
* Stored in `player_memories` (migration `20261021090000`, `BezgelorDb.PlayerMemories`): account,
  character, the text, world, zone, instance, position, the target (creature id and name), the
  nearest boss or encounter, the quest, the server version and a light context
  (`BugReport.Context.basics/2`). **No chat, e-mail, IP, log lines or events.** The nearest
  encounter is read from the instance data (`Memory.Encounters`): in an instance the nearest
  boss or miniboss spawn, in the open world one within 300 units, or the creature the player
  targets when it is an encounter's boss.
* Rate limit per account, from the stored rows: 20 s apart, 10 an hour.
* Reply: thanks, the memory number, and that it will be checked against other sources.

### Triage of memories

`mix bezgelor.memories [--all] [--limit N] [--delta PATH]` lists the unreviewed memories grouped
by creature, by quest and by zone (the groups with most memories first, because several
veterans remembering the same thing is the best lead there is) and **flags those that touch a
labelled guess** in `docs/community/wildstar-delta.md`, with the same matching as the bug triage
(`BugReport.Triage.guesses_for_terms/3`): the target's or encounter's name, the quest title, the
zone name and the ids as the delta document writes them. It decides nothing. The admin portal
has `/admin/memories` next to `/admin/bug-reports`: the same list with filters, the full context,
and the review (reviewed, used, dismissed, with a note); opening and reviewing are audited.

The ground-truth workflow for a flagged memory: look for a second source
([../research/2026-10-12-ground-truth-sources.md](../research/2026-10-12-ground-truth-sources.md));
if one agrees, the guess becomes `reference` with the source in `basis` and the memory is marked
*used*; if none is found, the memory stays a lead (*reviewed*, with a note on what was tried).

## `!stuck`: a way out of the scenery

* The player stands still for 10 s (`Stuck.wait_ms/0`). Moving more than 1.5 units from where they
  asked, or taking damage, cancels it, as does death, combat when the time is up, leaving the
  zone, or `!stuck cancel`. A cancelled wait costs nothing.
* Not usable when dead, in combat, **in an instance while anyone in it is in combat** (it is no
  way out of a mechanic or a wipe), in a battleground, on a taxi, during another teleport.
* Cooldown 5 minutes from the move (`Stuck.Cooldowns`, one ETS row per character; a server
  restart clears it).
* **Where to**: in the open world a Holo-Crypt of the same world, the player's own region first (the place "Wake at
  Holo-Crypt" uses, `BezgelorWorld.HoloCrypt.open_world/1`; GitHub #100), else the bind point, else
  the zone's entry. The Holo-Crypts are the structures of the
  client's maps and the two units of the retail spawn capture, those the player's side may use; Transmat Terminals
  (`BindPoint`) stand in where a region has none (see "Death" in designed-values.md). The zone's entry is the nearest start location of the game in that world
  (`BezgelorCore.Zone.starts/0`), else the world's first WorldLocation2 (not in Palaver Point,
  world 3519, which has one way in; a player who dies there wakes at its arrival), else the faction's
  starting zone. **In an instance** the instance's start comes first: a bind point would take
  the player out of the dungeon and away from the group (a deviation from the order asked for).
  **At the start** (within 15 units, `Stuck.instance_exit_radius/0`), or in an instance with no
  start, the player leaves the instance for their return location instead (2026-12-02: players
  were locked inside the Fragment Zero expedition, whose start was the trap). The zone cannot read
  the return location, so it sends the connection `{:run, ..}` with `Instances.exit_instance/2`.
  Battlegrounds, warplots and tutorials keep the old chain.
* The move is the ordinary teleport: the zone sends `{:teleport_to, location}` to the player's
  connection (`source: :stuck`), which runs `BezgelorProtocol.Teleport` (ServerChangeWorld and the
  whole map-entry sequence). The e2e test runs it with every packet checked by the client oracle.
* **`player.unstuck` records both ends** (world, zone, x, y, z, the kind of destination and the
  distance). Players who ask from the same spot are a map bug: group the stream by `from_*`.

Where the code lives: the pure rules and destinations are `BezgelorWorld.Stuck`; the wait is
`Zone.CommandHooks` (state key `stuck`, a timer message with a token so that a cancelled wait whose
message was already queued does nothing); `Zone.Instance` has five one-line hooks (moved, damaged,
died, left, the timer) and three calls (`stuck_start/3`, `stuck_cancel/2`, `command_snapshot/3`).

## `!why`: one command for "why can't I?"

Nobody remembers a two-word command, so it works out what is being asked:

| Typed | Answer |
|---|---|
| `!why`, a target selected | what is known about the target: a quest giver's quests that cannot be taken (and why), quests of the log it receives that cannot be handed in, a creature that cannot be attacked (friendly to the player's faction, evading), a unit that cannot be used (the Prerequisite.tbl entries the client checks before activating it, and the AnimState entry without which the client offers nothing on it), a dead creature with no loot for the player (tagged by someone else), a target the player's quest state hides ("is hidden from you until ...") |
| `!why`, nothing selected | the quests offered by creatures within 120 units that cannot be taken yet, and the quests of the log whose receiver is near but that cannot be handed in, each with the first reason, numbered; then the quest units nearby that the player's quest state hides, each with what it waits for ("Artemis Zin is hidden from you until you finish ... in 'The Elder Cube'") |
| `!why 2` | detail for the second thing the last answer listed |
| `!why Reporting for Duty` | a quest by name first (the log first, then the nearby givers): why it cannot be taken or handed in |
| `!why Rapid Strike` | an ability of the player's class: not learned (and at which level), not on the action bar, on cooldown |
| `!why Gauntlets of ...` | an item the player carries: level, class, race or faction |

It invents no rule:

* **Quests** are judged by the checks of `QuestLog.accept/3` in their order (already in the log or
  done, faction, race, class, level, previous quests, quests that exclude each other, the quest's
  Prerequisite.tbl entry, the size of the quest log), then the server's own verdict
  (`QuestLog.meets_prerequisites?/3`) is asked: if it refuses and nothing explains it, the answer
  is "a condition we don't fully understand yet". A test runs every quest of the data for three
  characters and asserts that whenever the server refuses there is a reason.
* **A quest ability's units**: with a target selected, the first line says when the quest ability of
  an open step works on it (`Quest.ZoneAbilities`, the button the tracker shows while the step is
  open) and how near to stand, before any line about attacking or clicking it: on "Rowsdower at
  Stake" (7000) Rowsdower Roundup (36312, 15 m) works on a wild Rowsdower (32882). On the quest's
  own (33385) and the Amorous and Lost ones (33411, 45892), friendly to the player already, the line
  says that this ability does not work on them.
* **Prerequisite entries** are evaluated by the same evaluator (`Spell.Prerequisite.trace/2`) and
  each failing condition becomes a sentence ("needs level 6", "finish 'Reporting for Duty' first",
  "Dominion only"). A condition the evaluator has no rule for (`:unhandled`) is never guessed: the
  answer is "a condition we don't fully understand yet", with the client's own failure wording in
  quotes when the [semantic registry](semantic-registry.md) has one ("the game words it
  \"Quest objective requirements not met\"").
* **Abilities** use what the server has: the player's known abilities and action set, the unlock
  levels of `SpellLevel`, the caster's cooldowns. A stance or resource condition the server does
  not check is not mentioned.
* **Items** use `Marketplace.Rules.equippable_by?/5` (the level, class, race and faction columns,
  the same the client reads). Binding is no reason an item cannot be used and is not mentioned.
* **Hidden units**: a unit whose Creature2 visibility prerequisite the player's quest log does not
  meet is kept out of their view (`Zone.VisibilityGates`). `Why.Hidden` reads that entry with the
  same evaluator and says what would make it hold: take a quest, reach or finish one of its steps,
  finish it or hand it in ("until"), or a state that holds now ("while"); a nested entry that must
  not hold is turned round, and of several ways to one quest the nearest is named. The givers it
  hides offer the player nothing, so their quests are not listed as ones they cannot take.
* **Units** with activation prerequisites: the server does not enforce
  `prerequisiteIdActivateSpell00..03` (the client does), but the evaluator is the same, so the
  player is told what the client is waiting for.
* **Units the client offers nothing on**: a unit whose Creature2 `prerequisiteIdAnimState` fails for
  the player gets no activation at all from the client (no use, no talk, no door click; it can
  still be targeted). `!why` says so with the entry's reason, for example "Dominion only" on the
  Rowsdowers of "Rowsdower at Stake" (7000) for an Exile. Only a failure the server's evaluator
  decides is reported.

When nothing is wrong that the server can see, it says so and suggests `!bug`: an answer that is
"fine" while the player sees a problem is exactly the bug we want reported. The last answer's list
is kept in the session (`why_offered`) so that `!why 2` works.

### `!why quest`: a quest, step by step

`!why quest` explains the quest the player tracks (else the first in progress); `!why quest 2`
only its second step (the tracker's numbering); `!why quest 3480 [step]` another quest
(`BezgelorWorld.Why.Objective`, the Field Kit's `why.quest`). For each visible step:

* **what it counts**, from the rules that advance it: the creatures whose kill, activation or
  interaction `ObjectiveRules.matches?/3` accepts (`TeleportShortcuts.objective_creatures/1`), named
  with the verbs that apply (defeat, use, talk to); for a step done by a launch, the pads of its TargetGroup
  (`ObjectiveRules.launch_pads/1`); an item for a collect step; the marked place for
  a location step; the waves of a quest holdout; arriving in a zone. When none applies: "I can't tell from the game data what
  this step counts" (counted as `unknown_condition`, never a guess);
* **what it waits for:** how many are left (a dynamic step's per mille back to the tracker's
  count, rounded as `QuestLog` counts a kill), or the earlier step a sequential one follows
  (`QuestLog.can_update?/4`), or that an undriven hidden step finishes with the others;
* **where its units are** (at most four names): near you (within the quest view range, not hidden,
  with the distance); hidden from you by your quest state, with what it waits for
  (`Why.Hidden.sentence/3`); elsewhere in this instance (the zone's `counts` of the ids asked for,
  alive, with the nearest); all defeated for now; only in another world (the captured and designed
  spawns); or no spawn known anywhere. All of them without a spawn, or all hidden, **blocks** the
  step and says so.

Then where to go (the step's map marker or its target's nearest spawn, else the giver), and the
quest's known issues. A quest the player does not have says why they cannot take it (the checks
of `Why.Quest.blockers/2`); a finished one where to hand it in. Objective ids, types, data, target
groups and creature counts stay out of the player's words: `details` adds them, only for accounts
that may look up quests (characters.view). The answer is remembered in the session (`why_quest`):
the next `!bug` offers that quest first and files the step and answer with the report.

### `!known`

`!known` lists the known issues of the player's active quests, `!known 3480` of one quest: the
`Known issue:` and `Workaround:` text staff wrote on the bead, the `GM workaround:` only for
accounts that may complete a quest by command: quests.modify, or the tester tools key (tester.tools),
so testers see it too. See docs/design/bug-reports.md ("Known issues").

## `/c next`: where the next quests are

For a player who has done what there was and does not know where to go. The answer names, in this order:

1. the finished quests to hand in, with who takes each;
2. the quests open to the player in the region they are in, the nearest first, with the giver, the distance and
   the direction;
3. up to three other regions with quests for their level, with the number, the levels and one to start with.

A quest is open when `QuestLog.accept/3` would give it to the player with a giver in view, so the answer follows
every rule of the accept and adds none. The giver must stand in the open world and must not be hostile to the
player. The regions are the top maps of the client (`BugReport.Context.world_name/2`). The level range and the
lengths of the lists are ours (designed-values.md, "Player commands for everyone"). The command changes nothing
and records nothing. A screen of the Field Kit for the same answer is open.

## `!progress`: how far along is this?

It gives the zone's or instance's level on the [fidelity map](../community/fidelity-map.md) (0-3
with the scale's plain one-line meaning), and for a boss or creature the player targets, or the boss
of the fight they are in, up to three of its labelled guesses and how many more there are, and
whether where it stands is a guess; for a vendor, that what it sells is our own choice. It ends
with "Remember something different? !remember <what you remember>".

The data is generated, not parsed: `tools/provenance/guess_index.py` writes
`apps/bezgelor_data/priv/data/guess_index.json` (about 500 KB, one line per creature or zone)
from `ZONES` of `tools/community/fidelity_map.py`, `LEVELS` of `tools/community/instance_results.py`
and the `guess`-labelled records under each creature in `instances/*.json` (the rules of
`tools/provenance/report.py`, which writes `wildstar-delta.md`), plus `designed_spawns.json` and
the `guess` records of `vendor_stock.json` (the vendors with no archived stock list). `BezgelorData.Guesses` reads it into
`:persistent_term` when the data application starts. The two tools that own its sources
regenerate it too and check it: `python3 -I tools/provenance/report.py` (the delta document) and
`python3 -I tools/community/fidelity_map.py` (the fidelity map) each write the index after their own
output and, with `--check`, fail when it is stale; `python3 -I tools/provenance/guess_index.py
[--check]` does only the index. A data-app test runs the `--check`.

## Tests

| What | Where |
|---|---|
| Each command's logic | `test/memory/*`, `test/stuck_test.exs`, `test/why/why_test.exs`, `test/why/objective_test.exs`, `test/why/quest_chat_test.exs`, `test/guess_test.exs` (world) |
| The zone side of `!stuck` and the snapshot | `test/stuck/command_hooks_test.exs` |
| Memory rows, the index | `player_memories_test.exs` (db), `guesses_test.exs` (data) |
| All four in one headless session, oracle on | `test/e2e/player_commands_session_test.exs` |
| Portal page | `bezgelor_portal/test/.../admin/memories_live_test.exs` |

## Where things are

| | |
|---|---|
| `apps/bezgelor_db` | migration, `Schema.PlayerMemory`, `PlayerMemories` |
| `apps/bezgelor_data` | `Guesses`, `priv/data/guess_index.json` |
| `apps/bezgelor_world/lib/bezgelor_world/memory/` | `Conversation`, `Chat`, `Records`, `Encounters`, `Triage` |
| `apps/bezgelor_world/lib/bezgelor_world/` | `stuck.ex`, `stuck/`, `why.ex`, `why/`, `guess.ex`, `guess/`, `player_commands.ex`, `zone/command_hooks.ex` |
| `apps/bezgelor_world/lib/mix/tasks/` | `bezgelor.memories` |
| `apps/bezgelor_portal` | `Admin.MemoriesLive` |
| `tools/provenance/guess_index.py` | the generator and its `--check` |
