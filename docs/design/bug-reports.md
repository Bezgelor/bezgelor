# Player bug reports

Players can report a bug from inside the game. The report lands in Postgres with the context the
server knows, a sync job files a bead for it in the project's issue tracker (`br`), and when staff
decide about the bead the player gets a short plain mail. This page is the design; the values we
chose are in [designed-values.md](designed-values.md) ("Player bug reports").

`!bug` has four siblings open to every player (`!remember`, `!stuck`, `!why`, `!progress`); see
[player-commands.md](player-commands.md). They share the pattern: not a GM command, a pure
conversation or rules module, glue in the chat handler, a rate limit or cooldown, events without
the player's text.

```
 player ──!bug──────────────▶ ┐
 player ──Report a Bug window─▶ ┘  BugReport.Reports ──▶ bug_reports (Postgres)
                                                           │  every 5 min (Syncer) or
                                                           │  mix bezgelor.bugs.sync
                                                           ▼
                                      br create ──▶ .beads/issues.jsonl (committed)
                                                           │
 staff:         triage, fix, close ─────▶ bead status ─────┘
                                                           ▼
                                   report status mirrored ──▶ system mail to the player
```

The game never calls `br` while a player waits: filing is one database insert. If `br` is missing
the reports wait in the table.

## The issue tracker (`br`)

[`br`](https://github.com/Dicklesworthstone/beads_rust) (beads_rust 0.7.4) is a local tracker:
SQLite plus a JSONL export. It was set up with `br init --prefix bz`, so bead ids look like
`bz-4kq`.

* `.beads/issues.jsonl`, `config.yaml`, `metadata.json` and `.gitignore` are **committed**: the
  beads travel with the repository. The SQLite database (`.beads/beads.db`) is ignored.
* After a fresh clone run `br sync --import-only` once to build the database from the JSONL.
* `br` never commits or pushes; whoever works with beads commits `.beads/issues.jsonl` together
  with their code (`br sync --flush-only` first). The server's sync job writes beads while it
  runs, so `git status` on a dev machine shows `issues.jsonl` changed: commit it.
* `AGENTS.md` describes the workflow for contributors.
* Beads are committed, so they are public if the repository is. A bead never holds the
  character's name, the account or any address (see "Privacy").

## Three doors, one report

### 1. `!bug`: a guided chat conversation

Everyone can type it (it is not a GM command). The state lives in the player's connection, so it
is per player and ends with the connection. The server asks short questions; the player answers
`!bug 2` (a number from the list) or `!bug <their own words>`.

| The player types | What happens |
|---|---|
| `!bug` | Asks which part of the game: 1 Quest, 2 Combat or an ability, 3 An item or a vendor, 4 A character in the world (NPC or creature), 5 Housing, 6 Crafting, 7 PvP or an instance, 8 Challenges, 9 Something else |
| `!bug 8` (Challenges) | Lists the character's Challenges when available. Choose one or use `!bug 0` to skip. |
| `!bug 1` | Quest: lists the player's current quests by name; `!bug 0` is "none of these" |
| `!bug 2` (after the quest list) | What went wrong: 1 An objective didn't count, 2 The quest didn't appear or I can't get it, 3 I can't hand it in, 4 Something else |
| `!bug 2` (combat) | Shows the current target and the last abilities used; the player picks the one that went wrong (0 = none or all) |
| `!bug the vendor ate my money` | Free text: kept as the description (at any step, also first thing) |
| `!bug yes` | Sends a report the rate limit held back, once the wait is over |
| `!bug cancel` | Stop; nothing is sent |
| `!bug status` (or `list`) | The player's latest reports and where they stand; a fix to check says how to answer it |
| `!bug confirm 12` | A fixed report works now: recorded, closed with thanks ("The retest queue") |
| `!bug reopen 12 <words>` | A fixed report still fails: reopened with the player's words |
| `!bug retest` | The retest queue: the player's fixes to check; testers also the beads labelled `retest` |
| `!bug withdraw 12` | Takes back an open report ("Withdrawn by the player") |
| `!bug restore 12` | Undoes that |
| `!bug record on` (or `off`) | Keeps the last two minutes of play for the next report ("The recording") |
| `!bug help` | A short reminder |

The quest list offers the quests the player tracks first, marked "(the quest you track)", and
before them the quest the player last asked `/c why quest` about; a report about that quest
keeps the step and the answer in its context (`"tracker"`: `origin` `why`, `objective`, `why`).

One free-text description (500 characters, the same limit as the client's window). There is no
confirm step: once the words are in and every question is answered the report is sent, and the
reply shows its summary with the thanks (`/c bug status` and the mail follow it up). Text where a number was expected is not lost: it becomes the description and
the options are shown again. A conversation idle for 10 minutes is closed with a note.

A quest report looks like this to the player:

```
> !bug
Let's report a problem. Which part of the game is it about?
Reply with !bug and a number (for example !bug 1):
1. Quest ... 8. Challenges  9. Something else
> !bug 1
Which quest is it? Reply with !bug and a number:
1. Reporting for Duty
0. None of these
> !bug 1
What went wrong? Reply with !bug and a number:
1. An objective didn't count ...
> !bug 1
Now tell me what happened in your own words, in one message: !bug <your words>
> !bug I killed three yetis and the tracker still says 0
Here is your report.
About: Quest / Quest: Reporting for Duty / Problem: An objective didn't count
You wrote: I killed three yetis and the tracker still says 0
Thank you! Your report (number 12) was sent to the developers.
We will send you a mail when we have looked at it. !bug status shows where it stands.
```

The conversation is a pure state machine (`BezgelorWorld.BugReport.Conversation`); the glue to
the chat handler is `BezgelorWorld.BugReport.Chat`.

### 2. The client's own "Report a Bug" window

Decoded from the client (`$XDG_DATA_HOME/bezgelor/re`), see "What the client has".

`ClientReportBug` (opcode 0x0830) carries a BugSubcategory id, the picked unit, the picked quest
and the text. The handler (`BezgelorWorld.Handler.BugReportHandler.Window`) turns it into a report
of source `client_window`, area from the subcategory (`Categories`), and tells the player with
a system chat line, since no server message answers it. Same context, same rate limit, same
pipeline.

### 3. The Field Kit add-on's wizard

Players who install the Bezgelor Field Kit ([field-kit.md](field-kit.md)) get a step-by-step window
that asks what `!bug` asks (area, quest and problem, Challenge, ability, creature, words) and sends one
`bug.submit` request over the add-on's private channel. `BezgelorWorld.FieldKit.Requests` files it
through the same `Reports.file/3`, as source `field_kit`, and answers with the report's number;
a status change later reaches the window as a push. The add-on is optional: `!bug` (`/c bug`) does
everything it does.

The add-on also files the errors it catches in itself (`client.error`, `addons/BezgelorFieldKit/Errors.lua`):
source `field_kit_error`, area `other`, the description *Field Kit error: <message> at <file:line>
(while <step>)*, and in the context under `"addon_error"` the message, place, stack, step, the
add-on's version and how many times it happened (`Reports.file_addon_error/2`, at most ten distinct
ones per connection and 30 new reports per account in any hour, counted from the stored reports so a
relog does not reset it). One fault is one report, and so one bead: an error at the same place in the
same add-on version as a report still open (received, filed or confirmed) joins it, whichever player
sends it and whatever its message, adding to its `"reports"` count and keeping up to ten distinct
messages in `"messages"`; once staff closed that report, the same error files a new one. They are not
the player's: they do not count against the player's rate limit and are not in the player's own list
or retest queue (`BezgelorDb.BugReports`). The add-on's text is inspected in the server log, so it
cannot start a log line of its own.

The game client's own crash uploads (`POST /errors.php`, `BezgelorPortalWeb.Plugs.CrashReport`) are
filed the same way, as source `client_crash`, area `other`, the description *Client crash: <type> at
<address> in <program>, build <build>*, and in the context under `"client_crash"` those lines, the
crash hash and the upload folders (the files themselves stay under the server's data folder). An
upload names no player, so the report is filed by the client's system identity: account 0
(`BugReport.client_account_id/0`), which no account has, and no character. One crash hash is one
report while it is open, and later uploads add to its `"reports"` count; once staff closed it, the
same crash files a new one. One sender's address files at most ten new ones in an hour; the files of a further crash are
kept without a report. Nobody is mailed about it, and like the add-on's errors it is in no
player's list or rate limit. The `Machine=` line (the player's computer name) is not copied into the
report.

A report started from the add-on's quest tracker entries or its Quests page (`bug.submit` with
`origin` `tracker` and `objective`) carries the step and the server's own "why" answer, computed
when it is filed (never text from the add-on), in the context under `"tracker"`.

`ClientIncidentReport` (0x06C5) is the **Report Player** window, not a bug report (spam, bot,
cheat, AFK about another player). It is decoded and put on the event stream as `player.reported`
for staff; the "ignore this player" box is read but not acted on yet.

## What the client has

* **The window**: the Interface menu entry "Report a Bug" (addon `ErrorDialog`, form
  `ReportBugDialog`). Two lists, a category (10) and a subcategory (38), a quest picker
  ("None" plus the player's quests), a "Clear" button for the picked unit (the player clicks a
  unit in the world), a description box (500 characters; the button greys out above that) and
  helper buttons that paste the clicked world position and prop id into the text.
* **The categories** are the client tables `BugCategory` and `BugSubcategory` with en-US text
  (Art, Audio, Character, Creature/NPC, Economy, Housing, Quest, Technical Issues, UI, Other;
  38 subcategories such as Quest / Cannot complete, Quest / Not marked on map/mini-map,
  Creature/NPC / Combat). `Categories` holds them with the area each maps to.
* **The call**: `GameLib.ReportBug(subcategoryId, unit, questId, text)`.
* **The message** `ClientReportBug`, pack function `Msg_0830_ClientReportBug_pack` at
  0x14007c990 (struct size 24), bit-packed with no alignment:

  ```
  subcategory_id : 16 bits
  unit_id        : 32 bits
  quest_id       : 32 bits
  description    : wide string (1 flag bit, 7/15 length bits in characters, UTF-16LE)
  ```

  There is no server-to-client message that answers it.
* **Open**: which of the two 32-bit fields is the unit and which the quest has not been seen on
  the wire. The layout and the Lua argument order say unit, then quest; the handler swaps them if
  the "quest" is no quest id but the "unit" is. The client test checks it (see
  `docs/research/2026-10-12-bug-reports.md`).
* **Report Player**: addon `ReportPlayer`, `ClientIncidentReport`, pack function at 0x14009fd30
  (struct size 48): identity (14 + 64 bits), reason (3 bits: Spam, Bot, Cheat, AFK), source
  (4 bits: Default, Mail, FriendRequest, PartyRequest, InWorld, Chat, GuildRequest, PvpMatch,
  TradeRequest, AccountFriendRequest, NeighborRequest, Overturn), name (wide string), a 64-bit id,
  a 32-bit id and a bit for "ignore this player".

Both readers are tested against byte layouts written the way the pack functions write them.
They are client-to-server messages, so the client oracle (which runs the client's unpack
functions) has nothing to check, and no server message answers them, so there is nothing to
oracle-test on the server side; the system chat lines we send are the existing `ServerChat`,
oracle-checked by the headless-client test.

## Context captured with every report

Built once, in the reporting player's connection, when the report is filed
(`BezgelorWorld.BugReport.Context`); stored as JSON in `bug_reports.context`:

* **character** (id, name, class, level, race, faction), **world** (id, name, zone, instance),
  **position**;
* **server**: client build (16042, the only build the realm accepts), server version and git
  commit when known;
* **quest**: the chosen quest's state and every objective with its progress (also for a quest the
  player does not have: then "not in the quest log");
* **challenge** holds the selected ID and table title. When zone state is available it includes
  unlock, completion, failure and cooldown data. Only a running Challenge has live progress,
  tier and time remaining. If the player skips the choice this field is empty.
* **target**: a player from the entity lookup (GUID, kind, creature id, name, level, health);
  anything else from the zone's creature state (`Instance.get_creature/2`): GUID, creature id,
  level, health / max health, AI state, in combat, evading / leashing, the top of its threat
  list (guids only), its position and its distance to the reporter, no name. `gone: true` only
  when neither lookup finds the unit;
* **recent_casts**: the last ten casts (ability, seconds ago, target), from
  `BugReport.Activity`, written by the cast handler with one ETS insert;
* **events**: this character's game events from the 60 s before (`Bezgelor.Events`; the
  stream's batch is written first). Chat, login and connection events are left out, and so are
  attributes with ip, email, token, key or pass in their name;
* **log**: this character's server log lines and all server warnings from the 60 s before
  (`BugReport.LogBuffer`, a `:logger` handler that keeps five minutes in ETS);
* **unhandled**: "Unhandled message" warnings from the last 5 minutes.

* **recording**: only for a player who turned it on (next section).

### The recording

`/c bug record on` keeps the last two minutes of what the server told the player's client and the client told the
server, so that a report shows the order of things: units that appear, disappear, die, enter or leave combat; casts,
refused casts and the combat log; quest steps and states; what the player targets, uses and talks to; and the player's
position once a second. `/c bug record off` deletes it, and so does logging out.

* **Off until the player asks.** It is the player's choice, per login. Nobody else can turn it on or read it: it is in
  the memory of the player's own connection (`BezgelorProtocol.SessionRecording`) and reaches the database only inside
  a report that the player sends. An error the add-on files by itself does not take it.
* **What a line says**: `-12.4 s  unit 1073741901 casts spell 53478 at the player`. Units are numbers, and creatures have
  their creature id. Chat is not recorded, and neither are names.
* **Bounded**: two minutes and 1,500 rows of at most 40 bytes of a message; a report takes the newest 1,000 lines.
  Without a recording each message costs a look into the process dictionary, or nothing at all.
* **As it was when the report began.** The questions of `/c bug` can take longer than two minutes, so the report
  takes what was recorded when the player typed the first `/c bug`. The client's window and the Field Kit's wizard
  say nothing until they send, so their reports take what is there then.

Staff see it on the report's page. A bead does not get it.

Not captured: chat contents (the report text is the only text), whispers, e-mail and IP addresses
(redacted from log lines), other players' log lines.

## Storage

`bug_reports` (migration `20261020090000_create_bug_reports.exs`, `BezgelorDb.BugReports`):
account and character ids (no foreign keys, the report outlives a deleted character), source,
area, issue, client subcategory, quest, target creature, ability, description, world and zone,
the context, `status`, `bead_id`, `bead_status`, `reply_note`, `notified_status`, timestamps; for
the retest queue `fixed_at`, `fix_commit` (from the bead) and `player_verdict`, `player_note`,
`verdict_at`, `verdict_synced_at` (the player's check of a fix); `withdrawn_at` and `withdrawn_from` (migration
`20261229071100_add_withdrawal_to_bug_reports.exs`; when the player withdrew it, and its status before); `realm_id`, the server instance it
was filed on ([Server instances](instances.md)), which the bead, the reply mail and the retest queue
use. `tracker_issues` holds the beads
marked `known-issue` or `retest` (below).

Status, in the player's words (`BezgelorDb.Schema.BugReport.status_text/1`): `received` (stored),
`filed` (a bead exists, "with the developers"), `confirmed`, `fixed`, `wont_fix` ("closed, we will
not change this"), `duplicate`, `closed`, `withdrawn` ("withdrawn by you"). The first three are the open ones
(`BugReport.open_statuses/0`).

Rate limit per account: 10 s between reports, 20 an hour (`min_gap_s`, `max_per_hour` in
`config :bezgelor_world, :bug_reports`). A refused report is answered politely in chat and emits
`bug.refused`.

Events (`Bezgelor.Events.emit/2`, catalogue in `docs/research/2026-10-11-event-stream.md`):
`bug.reported`, `bug.cancelled`, `bug.refused`, `bug.filed`, `bug.status_changed`,
`bug.reply_sent`, and `player.reported` for the Report Player window. Never the text.

## The sync job

`BezgelorWorld.BugReport.Sync.run/1`, called by the scheduled `Syncer` (every 5 minutes when
`config :bezgelor_world, :bug_reports, sync_enabled: true`, which dev has) and by

```
mix bezgelor.bugs.sync [--workspace DIR] [--br PATH] [--no-reply]
```

which starts only the database, data and event apps, so it can run next to a running server (mail
it stores reaches an online player when they next open a mailbox; the server's own sync pushes it
at once). One run:

1. `br list --label player-report` once (open and closed).
2. **File**: a report without a bead gets one (`br create`, title like
   `[report 12] Quest Reporting for Duty: an objective did not count`, the context summary as the
   description, labels `player-report`, `area-quest`, `source-chat`, `realm-1` (with
   `instance-<label>` on a labelled server, [Server instances](instances.md)), `quest-3480`, external
   reference `bugreport:12`). A bead that already has the reference (a run died between
   `br create` and the database write) is adopted, never duplicated.
3. **Mirror**: the report's status follows the bead (table below).
4. **Reply**: for confirmed, fixed, won't fix, duplicate and closed the player is mailed once
   (`BezgelorWorld.Mail.send_system/2`, sender "Game Master", source `bug_report`). The status is
   marked as told only after the mail is stored: a failed mail is retried next run, a told status
   is never mailed again. The mail names the report by its quest (or area) and the day it was sent,
   and quotes the player's own words (up to 160 characters, cut at a word), so a player with several
   reports knows which one it answers.

Where the workspace is: `config :bezgelor_world, :bug_reports, workspace:` or the nearest
directory with `.beads/` above the working directory; `br_path` for the executable. Tests use a
temporary workspace and a config that points the default at nothing, so a test run never writes
the repository's tracker.

| bead | report status |
|---|---|
| open or deferred | `filed` |
| `in_progress`, or label `confirmed` | `confirmed` |
| closed, label `fixed` or reason starting "Fixed" / "Completed" | `fixed` |
| closed, label `wontfix` or reason starting "Won't fix" | `wont_fix` |
| closed, label `duplicate` or reason starting "Duplicate" | `duplicate` |
| closed, anything else | `closed` |

A bead comment starting `Reply to player:` is appended to the mail, so staff can say a sentence
of their own. Write it for a player: short, plain, no ids.

The full run, in order (`BezgelorWorld.BugReport.Sync`): the players' verdicts on fixes go to the
tracker first (so the list read next sees a reopened bead), then file, mirror, reply as above,
then the beads marked for players or testers are read into `tracker_issues` (below).

A report its player withdrew is left out of all of this (next section).

## Withdrawn by the player

A player can take back a report they no longer need: `/c bug withdraw <n>`, *Delete* in the Field Kit's My reports
(`bug.withdraw`) or *Delete* on the website's My bug reports. All three call `BezgelorWorld.BugReport.Withdrawal`.
**Nothing is deleted**: the report gets the status `withdrawn`, and the staff page still shows all of it.

* **Which reports.** Only the account's own, and only while they are open (`received`, `filed`, `confirmed`).
  Another account's number, an add-on error and a client crash are "not found"; one that staff decided about stays
  as it is. The server says of each report whether it can be withdrawn (`withdrawable`), so the add-on holds no
  rule of its own.
* **What the player sees.** The report leaves `/c bug list` and the Field Kit's list. The website keeps it, gray,
  as "withdrawn by you on <date>", with an undo; the dashboard's short list leaves it out.
* **The undo** (`/c bug restore <n>` or the website) gives back the status from before (`withdrawn_from`).
* **No mail, no retest.** `Retest.state/2` is nil for it, and the sync neither files a bead for it nor mirrors one
  nor mails about it. A run of the sync reads its reports first and writes later, so
  it asks again before it files a bead, and `BugReports.update_from_tracker/2` locks the row and reads it again: a
  report withdrawn meanwhile stays withdrawn, learns its bead, and keeps the tracker's status as what the undo gives
  back.
* **After an undo** the next sync mirrors the bead again. A decision made while the report was withdrawn is mailed
  then, once, as any other.
* **The bead stays as it is**, and so does a GitHub issue made from it: the problem may be real although its
  reporter took the report back. Whoever works on it sees the status on the staff page, and
  `BugReports.count_by_quest/1` counts it with the others.
* **It still counts** toward the hourly limit, so filing and withdrawing in turn does not get around it.
* Two presses at once are one: the change is a single `UPDATE` with the open statuses in its condition, and a second
  withdrawal answers as the first and changes nothing. Both directions emit `bug.status_changed`.

## Known issues (`known-issue`)

A bead staff mark for players is shown to them where they are: on the quest in the Field Kit's
tracker entries and Quests page, in `/c known` and at the end of `/c why quest`
(`BezgelorWorld.BugReport.KnownIssues`). The game never reads the tracker; the sync job writes
what it may show into `tracker_issues` (migration `20261026090000_bug_retest_and_known_issues.exs`,
`BezgelorDb.Schema.TrackerIssue`) and replaces the rows on every run, so a label taken off or a
bead closed disappears at the next run.

**To make a bead a known issue** (any bead, a player report or not):

```
br update <id> --add-label known-issue --add-label quest-3480          # the quest (several allowed)
br update <id> --add-label objective-767                               # optional: one step (QuestObjective id)
br comments add <id> "Known issue: The yetis in the cave may not count for you."
br comments add <id> "Workaround: Leave the cave and come back, then kill them again."
br comments add <id> "GM workaround: /c quest complete 3480"            # shown only to staff with quests.modify and to testers (tester.tools)
```

* Shown while the bead is open (open, in progress, deferred); closing it takes it away.
* Only the **last** comment of each prefix is used (`Known issue:`, `Workaround:`,
  `GM workaround:`), up to 600 characters. No other text of the bead leaves the tracker: not its
  title, description, labels or other comments, and not the bead id (it stays on the server).
  Without a `Known issue:` comment players read a standard sentence ("We know about a problem
  with this quest and are working on it.").
* A step is named by its QuestObjective id (the bead description of a player report lists them,
  `objective 767`); the game shows it as the tracker's step number.
* Write for a player: short, plain, no ids, no internal names. `GM workaround:` may name commands.

## The retest queue (`retest`): reported, fixed, confirmed

A report counts as **fixed for the player** once its bead is closed as fixed (the table above)
**and** the running server has the fix (`BezgelorWorld.BugReport.Deploy`):

1. **The fixing commit, when the close reason names one.** The sync job mirrors the bead's
   `closed_at` into `bug_reports.fixed_at` and the first word of 7 to 40 hex digits with a digit
   and a letter in the close reason into `fix_commit` (`Fixed: objective 767 counts (4f2a9c1)`).
   When the server knows the commit it runs from (read at start, `git rev-parse --short HEAD`),
   `git merge-base --is-ancestor <fix> <running>` decides, yes or no.
2. **Otherwise, closed and restarted since.** No commit named, no git (a release), or a commit git
   does not know: the fix counts as deployed when the server started after the bead was closed.

So name the commit when you close: `br close <id> --reason "Fixed: <what changed> (<commit>)"`.

Where a report stands is derived, never stored (`BezgelorWorld.BugReport.Retest.state/2`):

| state | when | the player sees |
|---|---|---|
| `check` | fixed, deployed, no verdict since the fix | "fixed, please check it" |
| `awaiting_deploy` | fixed, not in this server yet | "fixed, coming with the next server update" |
| `works` | the player said it works (after the fix) | "fixed, you confirmed it works" |
| `reopened` | the player said it still happens (after the fix) | "reopened with your words" |

**The player is told** at login (one chat line with the login notices, `BezgelorWorld.Notices`),
at once when a fix already in the server lands while they play (a chat line from the sync, and
the Field Kit's `bug.status` push), in `/c bug list` and the Field Kit's My reports. The fixed
mail is sent as before, when the bead closes.

**The player answers** (only their own reports; another account's number is "not found"):

* *Works now* (`/c bug confirm <n>`, `bug.confirm`): `player_verdict` `works`. The next sync
  mails "Thank you for checking" once (`notified_status` `verified`, which also counts as told
  about the fix) and adds `Player checked the fix in game (report <n>): it works now.` to the bead.
* *Still broken* (`/c bug reopen <n> <words>`, `bug.reopen`, 1 to 300 characters):
  `player_verdict` `still_broken` with the words. The next sync adds the words to the bead (the
  character's name replaced by `<player>`), reopens it and takes its `fixed` label off; the
  mirror then shows the report as with the developers again, and the next decision is mailed
  again (`notified_status` `reopened`). Fixed again later (a newer `closed_at`), the player is
  asked again: a verdict counts only for the fix it answered.

Nothing needs cleaning up: a verdict is a few columns of the report, synced once
(`verdict_synced_at`).

**Testers** (accounts that may run `/c quest setup`, quests.modify) also see, in `/c bug retest`
and the Field Kit's My reports, the beads labelled `retest`, each with the quest setup that gets
them there (`/c quest setup <id> reset level add go`, one click in the Field Kit):

```
br update <id> --add-label retest --add-label quest-5960
br comments add <id> "Retest: Kill three Skeech in the burrow, then hand the quest in."
```

Only the last `Retest:` comment is shown (to testers), never the bead's own text.

## What staff do with a bead (triage)

`mix bezgelor.bugs.triage [--all] [--delta PATH]` lists the player-report beads nobody has looked
at (open, not `confirmed`, not `triaged`): per bead the report, the area, the quest and its stuck
objective, what the player wrote, how many log lines and events were captured, and the link to the
full context in the portal. It groups Challenge reports by their selected ID and keeps reports
without a Challenge selection separate. The tracker labels a selected Challenge with
`area-challenge` and `challenge-<id>`. Other reports group by quest and stuck objective,
ability or target creature. Triage **flags reports that touch a known guess** using
`docs/community/wildstar-delta.md` and shows the bullets that admit a guess and mention the
report's Challenge name or ID, quest title, objective IDs, target or ability. Check the basis
for each guess before you decide whether the behaviour is a bug.

Triaging one group:

1. Read the bead, then the report in the portal (`/admin/bug-reports/<id>`) for the objectives,
   log lines and events. Mark that you are on it: `br update <id> --claim` or add the label
   `triaged`.
2. **Reproduce.** Use the report's quest, objective and position; the headless client
   (`BezgelorWorld.TestClient`) or a test against the zone. If it touches a flagged guess,
   decide whether the guess is wrong (then the guess becomes a fix, and the new evidence goes
   into the data's `basis`) or the player's expectation is.
3. **Decide**, one of:
   * *Confirmed*: `br update <id> --add-label confirmed`. If it needs discussion outside the
     tracker, file a GitHub issue and put its number in a bead comment.
   * *Fixed*: fix it with a test, then `br update <id> --add-label fixed` and
     `br close <id> --reason "Fixed: <what changed> (<commit>)"`. The commit decides when the
     player is asked to check it ("The retest queue").
   * *Known issue* (players should know while it is open): see "Known issues"; add
     `known-issue`, the `quest-<id>` label and a `Known issue:` comment.
   * *Won't fix*: `br close <id> --reason "Won't fix: <why>"` (label `wontfix`).
   * *Duplicate*: `br update <id> --add-label duplicate`,
     `br close <id> --reason "Duplicate of <other bead>"`, and link them with `br dep add`.
   * Could not reproduce: close with the reason; the player is told it was closed.
4. Add `br comments add <id> "Reply to player: <one or two plain sentences>"` before closing if the
   player should hear something specific.
5. `br sync --flush-only`, commit `.beads/issues.jsonl`. The next sync mails the player.

## The portal

* **Staff**: `/admin/bug-reports` (permission `bugs.view`): every report with status, area or
  quest, character, bead id and text, filtered by status and area; `/admin/bug-reports/:id` shows
  the whole context, and of a withdrawn report when it was withdrawn and its status before.
  **Opening a report is audited** (`bugs.view_report`). A "Sync with tracker
  now" button needs `bugs.manage` and is audited (`bugs.sync`).
* **Players**: the dashboard (`/dashboard`) has a "My bug reports" list: date, what it was about,
  their words and where it stands, with staff's reply note. Nothing of the captured context. It
  shows the ten newest and links "See all N reports" to `/dashboard/bug-reports`
  (`MyBugReportsLive`): every report of the signed-in account, newest first, 50 a page, with the
  whole text and the date a fix was closed. An open report has *Delete*, which asks first; a withdrawn one is
  gray with *Undo* and is left out on the dashboard. Only the session's account is read or changed (no parameter
  names an account, and a report number in a button's event is looked up among the account's own), whatever its
  role; add-on errors are left out as on the dashboard.

## Privacy

* The report text is the only text a player writes; chat lines, whispers, e-mail, IP addresses
  and other players' log lines are not captured.
* Beads hold no character names or accounts; the portal (permissioned, audited) holds them.
* The player is told before sending (the summary step) and in `!bug help` that the developers read the report.

## Where things are

| | |
|---|---|
| `apps/bezgelor_db` | migrations, `Schema.BugReport`, `Schema.TrackerIssue`, `BugReports` |
| `apps/bezgelor_protocol` | `ClientReportBug`, `ClientIncidentReport`, the two one-line hooks (casts, target) |
| `apps/bezgelor_world/lib/bezgelor_world/bug_report/` | `Conversation`, `Chat`, `Context`, `Reports`, `Activity`, `LogBuffer`, `Br`, `Bead`, `Status`, `Sync`, `Syncer`, `Replies`, `Triage`, `Categories`, `Supervisor`, `KnownIssues`, `Retest`, `Withdrawal`, `Deploy` |
| `apps/bezgelor_world/lib/bezgelor_world/handler/bug_report_handler.ex` | the two client windows |
| `apps/bezgelor_world/lib/mix/tasks/` | `bezgelor.bugs.sync`, `bezgelor.bugs.triage` |
| `apps/bezgelor_portal` | `Admin.BugReportsLive`, the dashboard list, `MyBugReportsLive` (the whole list) |
| tests | `bug_report/*_test.exs` (with `retest_test.exs` and `withdrawal_test.exs`; the sync against a real `br` in `sync_test.exs`), `why/quest_chat_test.exs`, `notices_test.exs`, `e2e/bug_report_session_test.exs` (world); `bug_reports_test.exs` (db); `report_windows_test.exs` (protocol); `bug_reports_live_test.exs`, `my_bug_reports_live_test.exs` (portal) |
