# The Bezgelor Field Kit

An add-on for the stock client that makes testing and bug reporting part of the game: a bug report
wizard for every player; "why isn't this working?" for a quest, a step of it or the target, from
the stock quest tracker and target menus; the known issues of your quests; fixes you reported to
check ("reported, fixed, confirmed"); and a quest setup and quick action panel for testers. Our own Lua and XML
(`addons/BezgelorFieldKit/`); it uses the client's sprites, templates and fonts by name and copies no
shipped add-on. Players install it from the portal (`/downloads/field-kit.zip`, guide in
[docs/players/field-kit.md](../players/field-kit.md)). The portal builds the zip once per node and keeps it
(`BezgelorPortal.FieldKit`, keyed by a hash of the add-on's files, so a deploy that changes them builds a new one);
its entries carry a fixed time, so one build serves the same bytes everywhere, and its SHA-256 is sent with the
download (`Repr-Digest`, `X-Checksum-Sha256`) and shown on the download page.

## Two doors, one set of actions

The typed commands stay the full experience: a player, tester or admin can install the Field Kit or
just type. So:

* every request the add-on sends stands for a `/c` command, and the server runs the same function for
  both (`BezgelorWorld.GmActions`, `QuestShortcuts.perform/3`, `TeleportShortcuts.to_quest/to_next/to_npc`,
  `QuestSetup`, `Death.Commands.perform/2`, `Loot.Commands.kill_target/3`, `BugReport.Reports.file/3`);
* every request needs the permission of its command and writes the same admin audit entry
  (`ClientChatHandler.authorize/5` with the command's words, `via: field_kit`);
* what the add-on needed that chat could not do yet was added to chat too: `/c quest info`,
  `/c quest setup`, `/c why quest`, `/c known`, `/c bug list|confirm|reopen|retest`
  (`BezgelorWorld.Why.Chat.quest_answer/4`, `BugReport.KnownIssues`, `BugReport.Retest`).

The add-on never sends command strings and never reads chat.

## The channel

ICComm, the client's add-on channels (research: [2026-10-22-addon-channel.md](../research/2026-10-22-addon-channel.md)).
The add-on calls `ICCommLib.JoinChannel("BezgelorFieldKit", Global)`; the server
(`BezgelorWorld.Handler.FieldKitHandler`) answers with ServerICCommChannelJoin and a channel id of that
player's own. Requests arrive as ClientICCommMessage; answers and pushes go back as
ServerICCommDirectedMessage on that id, to that player only. The client hands those to the add-on's
registered function and nothing else: no chat tab, no event. A player without the add-on never joins, so
is never sent anything. Other channel names are refused (`BadName`), except Group channels, which are
relayed within the player's group, and the group finder's channel ([below](#the-group-finders-channel)).

The add-on keeps the channel object the client gave it, and every call on it is guarded (1.1.1). In 1.1.0 the
owner's client raised `attempt to index field 'channel' (a userdata value)` at Link.lua:158, one tick after the join, and
no hello was sent. A dead object is now dropped and the add-on joins again, within its attempts; the cause on the
client's side is not established (research: 2026-10-22-addon-channel.md, addendum of 2026-10-23). The server's join
replies were checked field by field against the client's handlers and are not the cause. The link starts once per
session: a CharacterCreated while it is connecting or online changes nothing, and one while it is offline joins again
(through the guarded rejoin, within the attempts). It keeps one timer; a replaced link stops its timer.

The connection is registered in `BezgelorWorld.FieldKit` (a `Registry` in the world's supervision tree,
by character id) for pushes; the entry goes with the connection.

### The group finder's channel

`BezgelorLFG` (Global) is open to any add-on, not only the Field Kit. It speaks the protocol below with one op,
`queue.status` (no arguments, no permission), answered to the player who asked: how many players wait in the
group finder for each map, by role, and the longest wait. Counts only, never who they are. The fields are in
`BezgelorWorld.Matching.Board`. An add-on asks again to refresh; the server pushes nothing on this channel, and
answers more than 10 questions in 10 seconds with `throttled`.

The counts cover dungeons, adventures and expeditions; small numbers are left out, so the counts describe the
queue and not single players:

* `tank`, `healer`, `dps` and `offers` are in a row only when every group of players in `offers` (those who offer
  the same roles) has at least 3. Otherwise the row has none of the four, and an add-on can show
  `row.tank or "few"`. A role nobody offers is 0 where they are given. `players` is always given.
* `missing` lists the roles nobody offers yet (`["healer"]`), yes or no without a number, in every row with at
  least 3 players, also when the four are left out. `[]` says that somebody offers each role. With one or two
  players a row has only `players` and `waited`.
* Expeditions have no roles, so their rows never have the four or `missing`.
* `waited` is in seconds, rounded to the nearest whole minute (0, 60, 120, ...).
* Everybody who asks within 5 seconds gets the same answer, so asking more often than that shows nothing new.

## The protocol (version 1)

One JSON object per message, in plain ASCII both ways: every character beyond ASCII is a `\u`
escape, so the client's narrow string and its text check see nothing they could misread.

```
request   {"v":1, "id":7, "op":"quest.setup", "args":{...}}
reply     {"v":1, "re":7, "ok":true,  "data":{...}, "lines":["...", ...]}
          {"v":1, "re":7, "ok":false, "error":{"code":"forbidden", "message":"...", ...}}
push      {"v":1, "push":"bug.status", "data":{...}}
```

* `id` is the add-on's counter; each request gets exactly one reply with `re` = `id` (`re` is null only
  when the request could not be read at all).
* `lines` are the plain-language lines the typed command shows for the same action.
* The add-on sends `hello` first. Its reply carries `versions` (the server's), `gm` and `ops` (which ops
  this account may use, from the same permission check), the bug areas and quest problems, and limits.
* A request in a version the server does not speak is answered `unsupported_version` with
  `supported`. A request the server does not know is `unknown_op` with the list of `ops`.

Error codes: `bad_request` (not JSON, a field missing or of the wrong type), `too_large` (over 8 KiB),
`unsupported_version`, `unknown_op`, `forbidden` (with `permission`), `not_in_world`, `not_found`,
`throttled` (more than 30 requests in 10 seconds), `rate_limited` (bug reports; with `retry_after`),
`too_long` (with `max`), `no_target`, `failed` (with `lines`).

| op | args | data | typed | permission |
|---|---|---|---|---|
| `hello` | `version`, `protocols` | `protocol`, `versions`, `character`, `realm` (`id`, `name`, `instance`), `gm`, `ops`, `bug`, `retest_waiting`, `limits` | (none) | anyone |
| `client.error` | `message`, `where`?, `stack`?, `step`?, `version`?, `count`?, `debug`?, `restored`?, `trimmed`? (ignored by the server) | `report_id` | (none) | anyone |
| `bug.context` | `area`? | `challenges` for `area: "challenge"`, otherwise `quests`, `abilities`, `target` | `/c bug` | anyone |
| `bug.submit` | `area`, `issue`?, `quest_id`?, `challenge_id`?, `unit_id`?, `ability_id`?, `objective`?, `origin`?, `description` | `report_id`, `status`, `status_text` | `/c bug` | anyone |
| `bug.status` | | `reports` (each with `id`, `summary`, `quest_id`, `status`, `status_text`, `retest`, `withdrawable`, `filed_at`, and the facts below; none the player withdrew) | `/c bug status` | anyone |
| `bug.retest` | | `entries` (`kind` report or bead, `report_id`, `bead_id`, `quest_id`, `about`, `state`, `status_text`, `note`, `setup`, `setup_plan`; a report also has the facts below), `tester`, `teleport` | `/c bug retest` | anyone; beads and setups: quests.modify |
| `bug.confirm` | `report_id` | `report_id`, `retest` | `/c bug confirm <n>` | anyone, own reports |
| `bug.reopen` | `report_id`, `note` | `report_id`, `retest` | `/c bug reopen <n> <words>` | anyone, own reports |
| `bug.withdraw` | `report_id` | `report_id`, `status` | `/c bug withdraw <n>` | anyone, own open reports |
| `news` | `/c news` | `data`: `fixes` (`report_id`, `about`, `quest_id`, `state` `check` or `works`, `status_text`, `note`, and the facts below), `notes` (`id`, `title`, `body`, `date`) | `/c news` (the same lines) | anyone |
| `why` | `about` | | `/c why <about>` | anyone |
| `why.target` | | `target`, `details` (testers) | `/c why` with a target | anyone |
| `why.quest` | `quest_id`? (none: the tracked quest), `objective`?, `details`? | `quest_id`, `title`, `state`, `answer`, `quest_lines`, `objectives` (`index`, `text`, `progress`, `max`, `done`, `optional`, `counts`, `waiting`, `units`, `blocked`), `known`, `where`, `details` | `/c why quest [id] [step] [details]` | anyone; details: characters.view |
| `known.quests` | `quest_ids` (at most 40) | `issues` (`quest_id`, `objectives`, `summary`, `workaround`, `gm_workaround`) | `/c known [id]` | anyone; GM workaround: quests.modify or tester.tools (testers see it) |
| `quest.where` | `quest_id`, `objective`? | `kind` (giver or objective), `index`, `world_id`, `zone_id`, `map_zone_id`, `position`, `label`, `here`, `teleport`, `teleport_op` | the "Where to go" line of `/c why quest` | anyone; `teleport` true only with characters.teleport |
| `quest.info` | `quest_id` | `id`, `title`, `level`, `min_level`, `zone`, `world`, `world_id`, `givers`, `state` | `/c quest info <id>` | characters.view |
| `quest.list` | | `quests` | `/c quest list` | characters.view |
| `quest.action` | `quest_id`, `action` (add, prep, complete, finish, reset) | `quest_id`, `result` | `/c quest <action> <id>` | quests.modify |
| `quest.setup` | `quest_id`, `reset`, `level` (n, "min" or null), `prep`, `add`, `travel` (none, giver, next) | `quest_id`, `steps` | `/c quest setup <id> ...` | quests.modify, and each step's own |
| `tp.quest`, `tp.next`, `tp.npc` | `quest_id`, `quest_id`?, `creature_id` | `world_id` | `/c tp quest\|next\|npc` | characters.teleport |
| `character.level`, `character.xp` | `level`, `amount` | | `/c character level\|xp` | characters.modify_level |
| `death.revive`, `death.kill` | | | `/c death revive\|kill` | characters.revive, characters.kill |
| `target.kill` | | | `/c loot pinata kill` | loot.pinata |
| `store.coins` | `amount`? (1 to 10,000,000, the default) | `amount` | `/c store coins [<amount>]` (refused on production) | economy.grant_currency |
| `tests.list` | | `plan`, `title`, `max_note`, `cases` (`key`, `title`, `priority`, `area`, `who`, `state`, `steps` with `label`, `commands`, `check`) | `/c test list` | quests.modify or tester.tools, on a world with a test plan ([field-kit-testing.md](field-kit-testing.md)) |
| `tests.setup` | `case`, `step`, `line` | `key`, `step`, `line`, `command` | `/c test setup <case> <step> <line>` | as `tests.list`, and the line's own |
| `tests.report` | `case`, `verdict` (pass, fail, comment), `note`? | `key`, `verdict`, `state`, `bug_report_id` | `/c test report <case> pass\|fail\|comment [words]` | as `tests.list` |

Pushes:

* `setup.step`: each step of a `quest.setup` (`step`, `label`, `status` done/failed/skipped, `lines`,
  `data`), sent before its reply.
* `bug.status`: one of the player's reports changed status (`report_id`, `status`, `status_text`,
  `retest`, `quest_id`), from the tracker sync (`BezgelorWorld.BugReport.Sync`), to a player who
  has the channel open. `retest` `check` is a fix in this server waiting for the player. The reply
  mail still follows, as before.

`objective` is a step of a quest as the client's tracker counts it (0-based, `nIndex` of
`Quest:GetVisibleObjectiveData`, the server's objective index). `origin` (`tracker`, `wizard`,
`target`, `why`) says where a report was started; with `tracker` or `why` the server files its
own why answer for that quest and step in the report's context, never text from the add-on.

The Challenge picker requests the character's unlocked Challenges only when opened. Each choice
has `id`, `title` and `active`. The wizard sends the selected `challenge_id` or omits it. The server
accepts a known 14-bit Challenge ID even if the run ends before submission. The description is
required either way. Older add-ons that skip this step can still file under **Challenges**.
If the connection drops, the native report uses **Other** (37) and starts the description with
`[Challenge #77]` for a selection such as 77, or `[Challenge]` without one.

The report rows (`bug.status`, `bug.retest`, `news`) carry the same facts as the chat lines, so a
player can recall what they reported (`BezgelorWorld.BugReport.Chat.facts/1`, one map per report):

* `target`: for Challenges, the chosen title or nil. Otherwise the quest title, else the creature's name (`target_creature_id`), else the ability's name
  (`ability_id`), from the client data; nil when none is known. A quest report with no title of its own
  is named by its quest.
* `category`: the area's label (*A character in the world (NPC or creature)*), then the client
  subcategory's and the problem's, joined with " - ".
* `description`: the report's own text, trimmed, control characters as spaces, at most 400 characters
  (cut to 397 and "..."); nil when the player wrote nothing.
* `filed`: the date filed, ISO 8601 (`YYYY-MM-DD`).
* `note`: the staff reply (`reply_note`, the bead's `Reply to player:`), nil until there is one.

Only the account's own reports are ever returned. The same facts print as chat lines under each report
(`You wrote:`, `Filed`, `We said:`, and `Category:` when a target names the report), in `/c bug list`,
`/c bug retest` and `/c news`.

"Teleport there" is never a new door: it is `tp.quest` or `tp.next` (`teleport_op`), behind
characters.teleport like the typed command. `quest.where` only says whether to offer it; a
modified add-on that sends the teleport anyway is refused and audited.

Nothing is stored on the server for the add-on: a setup lives only in its request. The add-on keeps
its recent setups, the window position and its hotkey in the client's own saved settings.

### Robustness

* **Server down, or older than the Field Kit:** no answer to the join within 8 seconds, three times, and
  the add-on says it is not connected and offers Retry. The bug wizard then sends the client's own
  ClientReportBug (`GameLib.ReportBug`), which the server files too (its area from the client
  subcategory, the issue and ability appended to the words); the tester page is off.
* **When it joins:** once the character is in the world: on `CharacterCreated` (listened for from
  `OnLoad`), when `GameLib.IsCharacterLoaded()` or a player unit says so, or on a one-second check
  until then. After a `/reloadui` the client still has the channel open and sends no second join
  (docs/research/2026-10-22-addon-channel.md), so a channel that `IsReady()` gets the hello at once.
  The server answers the join at once, also while the world is still loading; the client keeps the
  answer (no world-state check in its handler), so nothing is held back for `ClientEnteredWorld`.
* **Whose callbacks run:** the client runs a timer or channel callback only for a table it can trace
  to the add-on (research note, "Whose callbacks run"). The link's timer, its join result and its
  messages are the add-on's own methods (`OnLinkTick`, `OnLinkJoinResult`, `OnLinkMessage`, which
  hand them to the link), on the table given to `Apollo.RegisterAddon`, the one every shipped addon
  uses. The link's own table was dropped (the owner's second test sat at *attempt 1 of 3* with the
  channel open on the server); linked to the add-on with `Apollo.LinkAddon`, the third test still
  brought no hello and an error dialog.
* **Errors are shown and reported, never swallowed** (`Errors.lua`): every function the client calls
  by name is an `On...` method, and each runs guarded (`xpcall` with `debug.traceback`, which the
  client opens with Lua's other libraries; without it the report says so). An error shows on the
  status line in red (*Field Kit error: <message> at <file:line>*) with the step, the stack and the
  connection in its tooltip, and is printed to the Debug chat channel. When the channel is online it
  goes to the server as `client.error`, filed in `bug_reports` with source `field_kit_error`, the
  add-on's version, the stack and the step (`context["addon_error"]`, shown in the portal's admin);
  otherwise the last five are kept in the account's saved settings and sent after the next hello the
  server answers. The same error again counts up instead of being sent again. A part of loading that
  fails is reported and the others, and the link, still start. Our hooks in the stock quest tracker
  and target menus run guarded too, so an error there is ours, not the stock addon's. The server files
  at most ten distinct add-on errors per connection and 30 new ones per account in any hour, outside
  the player's own report limit, and an error at the same place in the same add-on version as an open
  report joins that report instead of filing another (docs/design/bug-reports.md).
* **A channel from an earlier connection:** a message on a Field Kit channel id the server handed out
  before (its tag), on a connection that sent no join, opens that channel again for the character:
  the client keeps a channel it joined (it outlives a `/reloadui`, and may outlive a character
  switch) and does not join it again.
* **What the link did:** the footer has one status line (*Connecting to the server... (attempt 1 of
  3)*, *Connected as <name>*, ...); its tooltip lists the link's last eight steps (*Joining channel
  ...*, *Join sent*, *Join result 5 (Join)*, *Hello sent*, ...), for a report when it does not connect.
* **Another protocol version:** `outdated`, with a note to update the add-on.
* **Timeouts:** 12 seconds per request (45 for a setup), counted from the moment the add-on hands the text to
  the game; a request still waiting in the add-on's outbox fails the same way after 45 seconds. A timed-out
  request is answered locally.
* **Sending: the game's upload budget (1.1.4).** The game queues what `SendMessage` is given and releases it,
  in order, only while the upload bucket of the channel type is above zero: 100 bytes, refilled by 100 a
  second, a message costs its length, one that overdraws costs double, and a message it will not release holds
  back every message behind it. The 1.1.3 hello (about 100 bytes) and a long error report (over 800 bytes) put
  the bucket well over a thousand bytes in debt, so the next request waited longer than its timeout. The
  add-on now keeps its own outbox (`Link:Pump`): it reads `ICCommLib.GetUploadCapacityByType` (a local model
  of the bucket when the game does not answer), less what it handed over in the last quarter second, and
  hands over the next message in order when the budget is at least the message's length or 96 bytes,
  whichever is smaller. So a message of up to 96 bytes goes when it is paid for, and a longer one (a long
  bug report) goes when the bucket is nearly full and takes the debt once, while later requests wait their
  turn. The hello is under 96 bytes and the error report is trimmed (`trimmed = true`; the stack stays in the
  footer tooltip) and sent as a background message: only when no other message waits and the bucket holds 90.
  The footer tooltip shows `Send budget: N bytes, M waiting` and the last ten balances (read once a second for the
  first minute after the hello); a message that waits over 3 seconds adds a note with the balance and its length.
* **Sizes:** the client's text rule for SendMessage allows printable text and line breaks up to 50000
  characters; the message's length field carries 32767 bytes. The server reads 8 KiB at most and never
  sends more than 32767 bytes.

## The add-on

`addons/BezgelorFieldKit/`: `toc.xml`, `Config.lua` (names, channel, timeouts: the one place to rename
it, with the folder and the toc), `Json.lua`, `Link.lua` (the channel), `Tester.lua`, `Wizard.lua`,
`Quests.lua` (the Quests page, Take me there), `Retest.lua` (fixes to check), `Testing.lua` (the test plan, for testers), `Tracker.lua` (the
entries in the stock tracker and target menu, known issues), `FieldKit.lua` (the window, the tabs,
the title logo, opening, saved settings), `FieldKit.xml`, `FieldKitSprites.xml` and `FieldKitLogo.tga`
(the title logo). APIVersion 16, the client's own (`Apollo.GetAPIVersion`), and no `NoDefaultLoad`: the client
loads an addon it has no setting for, so there is nothing to tick (the Addons entry of the options menu is
greyed out until the player is in the world; docs/research/2026-10-22-addon-channel.md). Opened from the Interface
Menu, `/fk` (`/fk bug`, `/fk quests`, `/fk why`, `/fk test`, `/fk retry`, `/fk key <letter>`) and
Ctrl+Shift+F. The tabs are Tester and Testing (testers only), Quests, Report a bug, News and Settings. Until the server has answered the hello
the Tester tab shows disabled, its tooltip saying *Waiting for the server: testers' quest setup
appears here once connected.*; it is enabled for an account the hello says may use it and hidden for
the others. Other things that need the server say so in their place while it has not answered: the
Quests page's *Details* (testers) is the note *Waiting for the server*, and *My reports* is disabled
with a tooltip saying why.

```
+--------------------------------------------------------------+
|                    Bezgelor Field Kit                     [x] |
|  [    Tester    ][    Quests    ][    Report a bug    ]      |
|                                                              |
|  Quest [ 3480   ] [Look up] [From my log]                    |
|  +--------------------------------------------------------+  |
|  | Reporting for Duty (quest 3480)                         |  |
|  | Level 3, needs level 2 / In Northern Wilds              |  |
|  | Given by Commander Durek / You: not in the quest log    |  |
|  +--------------------------------------------------------+  |
|  Steps, in the order they run     Recent setups              |
|  [x] Reset it first               +------------------------+ |
|  [x] Raise my level to [  ]       | 3480 Reporting for ... | |
|  [ ] Complete the quests before   | 5960 Skeech Incursion  | |
|  [x] Give me the quest            |                        | |
|  ( ) Stay (o) Go to giver ( ) Next|                        | |
|  [ Set it up ]                    +------------------------+ |
|  Quick actions                                               |
|  [Why? (target)] [Kill target] [Revive me] [Next step]       |
|  [12345][Go to NPC]          [12][Set level]                 |
|  What the server said                               [Clear]  |
|  +--------------------------------------------------------+  |
|  | Setting up quest 3480 (/c quest setup 3480 reset ...)  |  |
|  | Reset: Took 'Reporting for Duty' out of your log.       |  |
|  | Level: Raising your level to 2 (it is never lowered).   |  |
|  | Add: Gave you 'Reporting for Duty' (quest 3480).        |  |
|  | Travel: To Commander Durek (Northern Wilds) ...         |  |
|  | Ready: quest 3480.                                      |  |
|  +--------------------------------------------------------+  |
|  Connected as Tester                                         |
+--------------------------------------------------------------+
```

The bug page is a wizard: *Step 1 of 4: What is it about?* (the areas of `/c bug`), *The details* (for a
quest: the tracked quest picked, the rest of the log and what the server says you have, and the
problem; for combat: the abilities you used last and your target; for a creature: your target, or
*Pick in the world* and click it), *What happened?* (your words, with a counter), *Ready to send* (what
will be sent), then the report's number, *My reports* and *Report something else*. Players without
tester permissions see the Quests page and this one; the Tester tab is hidden once the server has
answered.

### The Quests page: why isn't this working?

Your quests from the client's own log (tracked first, `QuestLib.GetAllEpisodes`), each marked
when it has a known issue. Clicking one asks `why.quest`; the answer is shown per step (what it
counts, what it waits for, its units and where they are, in orange what blocks it), then where
to go and the known issues with their workaround. Under each step: *Report a problem* (the wizard
with the quest, the step, the answer and the current target filled in, straight to *What
happened?*; it sends `origin` `tracker` and `objective`), *Take me there* and, when the server
allows it, *Teleport there*. *Why? (my target)* asks `why.target`, *Known issues* `known.quests`;
testers have a *Details* box (ids, types, creature counts). Right-clicking a quest opens a menu
made like the quest tracker's (`QuestMenu`, the stock frame and rows) with the entries the tracker's
menu gets: why, *Report a problem*, *Why?* per unfinished step; the quest rows take right-clicks
(`ProcessRightClick`, as the stock tracker's rows), and the line under the title says what a click
and a right-click do.

**Take me there** is the client's own navigation point: `quest.where` gives the place (the
nearest spawn of the quest's giver, or the step's map marker or the nearest spawn of its target),
then `GameLib.SetNavPoint({x, y, z}, map_zone_id)`, `GameLib.ShowNavPointHintArrow()` and the map
opened at it (`ContentFinder_OpenMapToNavPoint`), the calls the shipped MatchMaker, ChatLog and
ZoneMap make (`docs/community/lua-api/addons/ChatLog.md`, GameLib `SetNavPoint`,
`ShowNavPointHintArrow`). It replaces a pin the player set; a pin is only set when the player
presses the button.

### The quest tracker

Carbine's tracker is not replaced or copied. What the shipped add-ons offer, read from the
client's UI scripts and our reference (`docs/community/lua-api/`):

| Way in | Evidence | Verdict |
|---|---|---|
| The quest's right-click menu: `QuestTracker:ShowQuestRightClick(queQuest)` builds the menu `QuestTrackerRightClick` afresh each time (a right-click on a quest row, `OnQuestHintArrow`, or its gear button) and keeps it in `wndQuestRightClick` | QuestTracker.lua `ShowQuestRightClick`; `Apollo.GetAddon("QuestTracker")` returns the instance, whose methods are looked up on its class, so one can be wrapped on the instance | **Used.** One method with a stable argument, called through `self:`; our rows go above the menu's own buttons, which move down by their height, and the menu grows by exactly that (below them, the Abandon row's Yes / No popout, `AbandonConfirmWindow`, opened over our rows and its Yes opened the Field Kit: bez-5c1r). Then the whole menu moves up as far as it takes to keep that popout on the screen, and in from the sides (`TrackerKeepOnScreen`): the tracker places its menu at the pointer without a look at the edge, and our rows pushed Yes below it (#4980). Nothing of Carbine's is redirected. |
| The objective tracker's add-on sections: `ObjectiveTracker_RequestParent`, `ObjectiveTrackerLoaded(wndForm)`, `ObjectiveTracker_NewAddOn` / `_UpdateAddOn` with `strAddon`, `strIcon`, `strDefaultSort`, `bNoBtn`, `bShow`, `strText`; sections sorted by their window's `GetData()` | `docs/community/lua-api/events/O.md` (ObjectiveTracker_NewAddOn), `addons/ObjectiveTracker.md`; used by ContractTracker, PublicEventTracker, ChallengeTracker, PathTracker, Navpoints and QuestTracker itself | **Used** for the known issues of the tracked quests, a section of its own shown only when there are any. It is the supported way, but adds a section, not entries on a quest's row. |
| An event the tracker raises when it draws a quest or objective | QuestTracker fires only `ObjectiveTracker_*`, `ZoneMap_OpenMapToQuest`, `GenericEvent_QuestLink`, `ShowQuestLog`, `Tutorial_ShowCallout` | None exists. |
| Objectives' own menu | `OnQuestObjectiveHintArrow` ignores the mouse button; objective rows (`QuestObjectiveItem`) have no menu | None: each unfinished step gets a "Why?" entry in its quest's menu instead, and the Quests page has per-step buttons. |
| Wrapping `DrawQuest` / `DrawObjective` to add a badge to a row | rows are rebuilt constantly; their containers sort and resize every child by `GetData().nSort` and would error on a foreign window | Not used: fragile. |
| An overlay found with `FindChild` | every row reuses the same names (and ContractTracker reuses `QuestObjectiveItem`); `FindChild` returns the first | Not used. |

The target: the target frame opens `ContextMenuPlayer` for any unit, NPCs included
(`GenericEvent_NewContextMenuPlayerDetailed`, `docs/community/lua-api/events/G.md`,
`addons/TargetFrame.md`). Its `RedrawAll` is wrapped to add one button with its own
`HelperBuildRegularButton(list, key, text)` and `ResizeAndRedraw()` for a creature or object (not
another player, `Unit:IsACharacter`), and `ProcessContextClick(key)` to answer our key. `RedrawAll`
has already sized the menu by then, and `ResizeAndRedraw` sizes a menu once (`bSortedAndSized`), so
the hook clears that flag before asking again; otherwise our row hangs below the frame.

The rows look like the menus' own: the stock rows of `QuestTrackerRightClick` are 25 px buttons
(`BK3:btnHolo_ListView_Mid`, `CRB_InterfaceSmall`, `ButtonTextXMargin` 8, the blue button text
colours) in a list inset 30 px from each side of the 200 px menu, and `ContextMenuPlayer`'s
`BtnRegularContainer` is 25 px with the text 8 px in. Our `TrackerMenuItem` is that row; our part sits
in the same column, the menu grows by 25 px per row, and each label is the longest that fits the
row as the client measures it (`Apollo.GetTextWidth`): *Why isn't this working?* becomes *Why? (this
quest)* when it does not fit (*Why? (target)* on the target's menu), a step's *Why? <step>* is cut
with "...", and the whole text is the row's tooltip.

Every hook checks that the add-on and its methods are there, runs our part under `pcall`, and is
made once (at load, on `CharacterCreated` and when the channel opens, since the stock add-ons may
load after us). With QuestTracker or ContextMenuPlayer missing or replaced, nothing is hooked and
the same entries remain on the Quests page and `/fk why`.

### Fixes to check (the retest queue)

Every report row in *My reports* (the `bug.status` list, open reports too) carries the same lines as
the News rows (see News below); a fixed report to check has its buttons on its own row, and the retest
queue (`bug.retest`) adds the rest under *To check:*, the testers' beads and any report the list did not
show. `hello` says how many of the account's fixed reports wait for its check (`retest_waiting`): an
orange line on the bug page and a quiet alert on the Interface Menu entry; a `bug.status` push
with `retest` `check` raises it while playing. *My reports* lists the reports, then `bug.retest`:
each report to check with *Take me there*, *Works now* (`bug.confirm`) and *Still broken* (a box
for the player's words, then `bug.reopen`); for testers also the retest beads with *Set it up*
(the server's `setup_plan`, sent as `quest.setup`) and, when allowed, *Teleport there*
(`tp.quest`). See docs/design/bug-reports.md ("The retest queue") for when a report counts as
fixed.

### Deleting a report

From 1.1.15 an open report in *My reports* has a red *Delete* button. The first press asks: the row grows by a
line, *This removes it from your list. The team keeps a copy.*, and the buttons become *Yes, delete* and *Keep it*.
The second press sends `bug.withdraw`, and the row goes. The button is there when the server says the
report can be withdrawn (`withdrawable`) and `hello` offers `bug.withdraw` in `ops`: on an older server there is no
button, and an older add-on ignores the field. A refusal (staff closed the report meanwhile) is shown and the row
stays. The undo is `/c bug restore <n>` or the website's My bug reports, not in the add-on, which does not list
withdrawn reports. See docs/design/bug-reports.md ("Withdrawn by the player").

### News

The News tab (`News.lua`, server: `BezgelorWorld.BugReport.News`, the `news` op and `/c news`) has two
parts, both read when the tab opens:

* **Release notes** (top): up to eight entries, newest first, each a card (`NewsNoteRow`). The entries are
  the server's shipped file (`apps/bezgelor_world/priv/release_notes.json`, see *Release notes* in AGENTS.md)
  merged with the portal's notices of kind `release_notes` (`BezgelorDb.Notices`), by date (`News.merge`).
  A card's heading is its date and title (`NoteHead`). A shipped entry then shows a **Server** sub-heading
  with its items and a **Field Kit x.y.z** sub-heading with its items (`FK.SetNoteBody`, the parts as AML
  paragraphs, `- ` before each item); a part without items is left out. A hotfix (`point_releases` in the file) lists its lines at the end of the Server part, each
  starting "Hotfix x.y.z.n:"; `/c news` and an older add-on's body list them under a "Hotfix x.y.z.n (date):" line. A card is sized to its words
  (`SetHeightToContentHeight` through `FK.SetRowAML`, then `FK.LayoutRow`, as the fix rows), with the 6 px
  gap under its last line. A notice, or an entry the add-on gets without its parts (an older server), shows
  its body text as before: at most three lines of the body font, word-wrapped to the list's width
  (`FK.WrapLines`), a longer one ending with `...` and its whole text as the body's tooltip. Nothing is cut
  silently. The notices cannot hold `<`, `>` or `&`, so their text is plain. The wrap uses
  `Apollo.GetTextWidth`, so the line count is the client's measure, not an estimate.
  The `news` reply must fit one ServerICCommDirectedMessage (32767 bytes; a longer one is not sent and
  the tab says the news could not be loaded). When the whole news is longer (`News.fit/2`), a shipped
  entry is sent without its `body` (the same items as its parts, which the add-on draws) and the reply's
  `lines` keep its heading only; if that is still too long, the oldest notes are left out, and a last
  note with a heading only says how many older notes are on the website's release notes page. A newest
  entry that is still too long keeps its first items, as many as fit, and its last item says how many
  more are on that page; while that would be less than half of them, the last fixes are left out first.
  `/c news` still prints everything.
* **Fixes you helped with** (from 1.1.11 not on the News tab, which shows only the release notes; the rows are in *My reports* (Retest.lua) and `/c news` still prints them): the account's own reports whose fix is in the running server, the
  retest queue's states `check` (*fixed, please check it*: *Works now* and *Still broken* as in *My
  reports*, the same `bug.confirm` and `bug.reopen`, with the same two presses for *Still broken*) and
  `works` (*fixed, you confirmed it works*, no buttons). An open report, a reopened one and one whose
  fix is not in the server yet are not listed.
  Each row is a list of labelled lines in plain language (`FK.ReportRowText`, shared by News, *My reports*
  and the retest queue): the heading (the target, the quest, creature or ability; else the category), then
  `You wrote: "<description>"` (whole; the row's window wraps it at word breaks; `(no description)` when the
  player wrote nothing), `Filed <date>`, the status (*Fixed, please check it* / *You confirmed it works*),
  and `We said: <note>` when staff replied (whole, wrapped by the window). The tooltip has the whole text and the
  report's number (*Report 63*). The words and the buttons under them are laid out by `FK.LayoutRow`: the
  words' height is the client's own (`SetHeightToContentHeight`, as the stock addons size a text;
  `FK.SetRowText`, with an estimate of 18 px a line only when that call is missing), each line sits
  `FK.RowGap` (6 px) under the one above, and the row ends `FK.RowGap` under its last line, so the gap to
  the next row is 6 px. A row grows only while its note box is open.

**Loading lines** (1.1.5). Every page that waits for a request shows a line with the stock spinner
(`CRB_Anim_Spinner:sprAnim_SpinnerSmall`, the one the shipped marketplace forms use) and its text: *Loading.*
with the dots moving on the link's one-second tick. The line is shown from the request until its callback
runs, so the reply, an error and the timeout all clear it (`FieldKit:RequestLoading`). When the head of the
outbox has waited more than 2 s for the game's send budget, the text becomes *Waiting for the game to send
(about N s)...*, where N is the pacer's debt (the head's bytes less the bucket) over 100 bytes a second,
rounded up, never negative. The report's send shows *Sending your report...* the same way and is confirmed
as *Your report was sent. Its number is N.*

A player without the add-on sees the same content with `/c news` (the fix lines name the commands that
answer them). The chat line at login (`BezgelorWorld.Notices`, the retest line) is unchanged.

### Settings

The Settings tab (`Settings.lua`) holds the add-on's own settings, saved with the account
(`OnSave`/`OnRestore` at the account level: every character of the account shares them) and kept on this
computer. Nothing is sent to the server. A setting is an entry in `FK.Settings.Items` (title, help, default
and choices, each with its tooltip); the page draws one row per entry, so the next setting adds an entry and,
when it acts on the client, its check (`OnSettingChoice`).

The first setting, **Welcome window**, chooses when the client's WelcomeWindow add-on opens its splash when a
character is created: *Always*, *Only when a daily reward is waiting* (the default) or *Never*. The add-on
does not replace WelcomeWindow. It wraps the instance's `OnCharacterCreated` (`Apollo.GetAddon`), as the
quest tracker's menu is wrapped (Tracker.lua): when the setting says no, the wrapper does not call the
original; the daily reward is asked through `AccountItemLib.GetDailyLoginRewardsAvailable` (the call
WelcomeWindow's own Overview uses, read through `pcall`). It fails open: only a definite 0 suppresses the
window; a missing call, an error or anything that is not a number (reward data not loaded yet) leaves
Carbine's behaviour alone. The client's `DailyLoginUpdate` event (ServerDailyLoginUpdate, `events/D.md`,
traced as indirect) re-checks: a definite 0 then closes a window still open, and nothing is ever opened by it
(label: the event's use here is inferred from its traced server message). CharacterCreated can
come before this add-on has loaded, so the window is also closed when it is open and the setting says no
(`WelcomeApply`, on load, on CharacterCreated and when the setting changes). When WelcomeWindow is absent,
or its handler is not a function, nothing is hooked. When another add-on has replaced the handler since,
the hook is left alone.

What the code assumes and the client has not confirmed (see the checklist): the handler is looked up on the
instance when the event fires (the same assumption the quest-tracker hooks make); the window is the
instance's `wndMain`; `GetDailyLoginRewardsAvailable` returns a count (a non-number is treated as not
loaded yet).

### The title logo

Our logo (`apps/bezgelor_portal/priv/static/images/bezgelor_logotype_b_squash.png`, our own art)
in place of the words *Bezgelor Field Kit* at the top of the window: upright, inside the frame,
124 x 82 px between the close button and the tabs (the window is 40 px taller for it). The words
stay in the form (`Title`) and show instead when our sprite is not there; the add-on's name is also
the Interface Menu entry and the window-management name.

It replaces a corner badge (turned 30 degrees, a third past the frame, a shadow, a stamp and a
wobble) that never showed in the owner's first client test. Why, from the client
(`WildStar64.exe` 1.7.8.16042, addresses are VAs) and the shipped UI:

* **The badge hid itself.** `FieldKit:BadgeInit` showed it only if
  `Apollo.IsSpriteLoaded("BezgelorFieldKit_Logo")` was true as the form loaded. That function
  (0x14011aeb0) asks whether every frame's texture has finished loading (0x140100da0 per frame,
  0x1400fe1f0: the first call creates the texture and asks the texture object whether it is
  ready). An add-on's image file is read through D3DX on a background texture job (0x14029ab30
  calls `D3DXGetImageInfoFromFileInMemory` and `D3DXCreateTextureFromFileInMemoryEx`, looked up at
  0x14026956d and 0x140269495), so at that moment the answer is no and the badge was hidden for
  good. No shipped add-on calls `IsSpriteLoaded`. `Apollo.DoesSpriteExist` (0x14011b020) is the
  question that was meant: it looks the name up in the calling add-on's own sprites and says
  whether the sprite file was read, without waiting for the texture. The logo uses it. (Verified
  in the binary; that the first call is false is inferred from the background job, not seen.)
* **Packaging:** the zip held `FieldKitSprites.xml` and `FieldKitLogo.tga` (the portal's zip is
  built from the source folder and matched the repository byte for byte). Not a cause.
* **The sprite file:** `Apollo.LoadSprites(file)` (0x14011c970) reads into the calling add-on's
  sprites (0x140109290, 0x1401048d0). A name that is not found as given is tried as
  `<asset folder>\<name>`, the same rule `XmlDoc.CreateFromFile` uses (0x14012d680), which finds
  our `FieldKit.xml`: so `LoadSprites("FieldKitSprites.xml")` in `OnLoad` finds our file, as the
  shipped NonCombatCastBar loads its own. The toc's `SpriteXMLFile` is read by the addon loader
  (0x140135ad0 lists it with the add-on's files and watches its time stamp); it is declared now,
  and the add-on still loads the file itself. If the bare name is not found, the add-on tries
  `BezgelorFieldKit\FieldKitSprites.xml`.
* **The texture path:** a frame's `Texture` is looked up as given and then as
  `<asset folder>\<name>` (0x140108f00); a path without a `UI\`, `ui\` or `Map\` prefix and without
  `:` is resolved against `%APPDATA%\NCSOFT\WildStar\Addons\` (0x1400fe2e0, the same folder and
  format the addon loader reads our `toc.xml` from). The badge's bare `FieldKitLogo.tga` relied on
  the asset folder at load time; the logo's `BezgelorFieldKit\FieldKitLogo.tga` does not. Shipped
  sprite files name their textures by archive path (`UI\Dialog\...tga`, stored as `.tex`); an
  existence check tries the name and then `.tex`.
* **The format:** no shipped add-on ships a TGA (the archive's textures are `.tex`). The client
  reads an add-on's image through D3DX, which takes an uncompressed 32-bit TGA with either origin.
  `tools/field_kit/logo.py` writes one: type 2, 32 bits, 8 alpha bits, bottom-left origin (the TGA
  default), 256 x 256, the logo upright in its top-left 256 x 170. The frame shows that part
  stretched to the window, the way the shipped `CarbineLogo_transwht_stretch`
  (`UI\SpriteDocs\CarbineLogo.xml`) shows its logo: `x0`..`x3` 0, `x4`/`x5` the width, the same for
  `y`, `Stretchy="1"`; the window is `Picture="1"` and `IgnoreMouse="1"`, as the shipped credits'
  logo windows are.
* **The window:** the badge hung 64 px left and 60 px above the window's corner with `NoClip`, with
  its fade and resize on timers. The logo is a plain child of the title area, inside the window,
  with no animation. It ignores the mouse, so the window is still dragged by its title.

### Tooltips

Every control's help in the Field Kit is its tooltip (`Tooltip="..."` in `FieldKit.xml`; the
footer's status line sets its own: the link's steps). The owner saw them over the chat window instead of at the
control. A window's tooltip type is NavText unless its form says otherwise: a window starts with
type 1 (0x1400c5e2e), and the form's `TooltipType` picks from `OnCursor`, `NavText`, `UserDraw`,
`DynamicFloater` (0x1400f77de, the table at 0x140a33380). NavText tooltips are drawn at the anchor
`Apollo.SetNavTextAnchor` last set, and the stock ToolTips add-on sets it to 10 px from the left and
332 px above the bottom of the screen for unit tooltips (`ToolTips.lua`, `UnitTooltipGen`), which is
above the chat window. The shipped forms name `TooltipType="OnCursor"` 9501 times. Every control of
ours with a tooltip now does too, on every page (Tester, Quests, Report a bug, the step and retest
rows, the footer), so the help shows at the control, in the client's own tooltip style. The Quests
page's own explanation stays where it was, the line under its title (`QuestsHint`).

## Tests

* `apps/bezgelor_protocol/test/client_oracle/ic_comm_packets_test.exs`: every server ICComm message
  through the client's parser; `test/packets/world/ic_comm_packets_test.exs`: the readers.
* `apps/bezgelor_world/test/field_kit/news_test.exs`: the News data (deployed fixes to check and confirmed;
  open, reopened and not-yet-deployed ones left out; published release notes only, newest first, at most
  five, a draft or a community notice left out), the chat lines, and the `news` op for a player and in
  `hello`.
* `addons/test/field_kit_test.lua` (run by the portal test with `lua5.1`): the settings (defaults, account
  level, bad values), the Welcome window hook (absent, each setting, a reward waiting or not, already open,
  a handler another add-on replaced, a reward check that fails), the News tab (the request, Works now,
  Still broken with its words, a refused answer), the five tabs and the Settings page, `/fk news`
  and `/fk settings`. These run against stand-ins: they show the add-on's own logic, not the client.
* `apps/bezgelor_world/test/field_kit/`: the protocol, each request type, permission refusals and their
  audit entries, malformed input, the channel handler (join, other names, throttling, NotJoined) and
  pushes; `test/quest_setup_test.exs`: `/c quest setup` and `/c quest info`;
  `test/e2e/field_kit_session_test.exs`: a headless client over the real protocol (a Game Master sets
  a quest up, asks why and where about it with a teleport offered, and files a bug from the tracker
  with the server's why answer, with nothing in chat; a player gets why and the giver's place, no
  teleport offer, and a refused teleport).
* `requests_test.exs` also: why.target, why.quest and quest.where outside the world, known issues
  without bead ids and with the GM workaround only for quests.modify or tester.tools, the retest queue for a player
  and a tester (setup plan, teleport flag), confirm and reopen on the player's own reports only,
  the teleport behind *Take me there* refused to a player.
* `test/why/objective_test.exs` and `test/why/quest_chat_test.exs`: the per-step answer (counts,
  waiting, each place of a unit, hidden units, sequential steps, known issues per step, details
  only for testers); `test/bug_report/retest_test.exs` and `sync_test.exs`: the retest states and
  the deploy rule, confirm and reopen, the chat commands, the verdicts taken to a real `br`, the
  known-issue and retest beads read into `tracker_issues` with only their player text.
* `apps/bezgelor_portal/test/bezgelor_portal/field_kit_test.exs`: the zip, the toc, the forms and Lua
  agree (every `FindChild` name is in the XML, every event handler is a method); the title logo's
  causes that can be told without the client: the sprite file declared in the toc as `SpriteXMLFile`
  and loaded by the same name (exact case), it and its texture in the zip, each texture named
  `<add-on folder>\<file>` with that file in the folder, every sprite of ours that the form or Lua
  names defined and every other one a stock `Doc:Name`, the TGA uncompressed 32-bit with 8 alpha
  bits, a power of two and holding each frame; every tooltip `TooltipType="OnCursor"`, also those
  the Lua sets; and, with `lua5.1` and `luac5.1` installed (skipped otherwise, with a notice), `addons/test/field_kit_test.lua`: the add-on's logic
  against stand-ins for the client (the Quests page, the hooks against stand-ins of QuestTracker and
  ContextMenuPlayer, the tracker's menu and its Abandon question inside the screen at several sizes, the retest queue, the link's start and join, the title logo shown while
  `IsSpriteLoaded` is still false, errors caught, shown, sent or kept). The stand-ins are as strict as
  the client where it matters: `FindChild` finds only what `FieldKit.xml` gives a window (else nil);
  the channel is a userdata whose `SendMessage` gives 0 while it is not ready or for text that fails
  the client's rule; the client's enums; a callback runs only for the add-on's tables, by name, with
  the table first, and an error in it is the client's error dialog, which every test expects never
  to see. The portal test also checks that each function the client calls by name is a guarded
  `On...` method.
* `tools/field_kit/test_logo.py`: the logo texture (TGA header, the art upright and filling its
  region with nothing outside it, the sprite frames showing that region of this texture by its
  Addons-folder path, the committed file current).

What no test here can show is the add-on in the real client: that the window looks right and that
the client calls the add-on back as the binary suggests. The checklist below is for that.

## In-game checklist

As a Game Master account and a plain player account, on a server with this change:

1. Install: download `/downloads/field-kit.zip`, unzip into `%APPDATA%\NCSOFT\WildStar\Addons`; with no
   other step, log in. In the world, Esc, Addons lists BezgelorFieldKit as running, not out of date. (Before
   login the Addons entry is greyed out: the stock options screen enables it only in the world.)
2. Log in. The Interface Menu has *Bezgelor Field Kit*; `/fk` and Ctrl+Shift+F open and close it. No
   Lua error window appears. If the status line turns red (*Field Kit error: ...*), hover it and
   note the tooltip; the same error is in the portal's bug reports (source field_kit_error) once
   the add-on is connected, and in the server log (`[FieldKit] add-on ... error`).
3. The footer says *Connected as <name>* within a few seconds, on one line. Nothing appears in any chat
   tab, for you or a second character standing next to you. Hover the status line: its tooltip lists
   the steps, ending *The server answered the hello.*; `/reloadui` and it connects again (*The
   channel was already open; saying hello.*). If it does not connect, note the attempt it shows and
   every step the tooltip lists, and whether the server log has `Recv: ClientICCommChannelJoin` and,
   after it, `Recv: ClientICCommMessage`.
4. Before it connects the Tester tab shows greyed out and its tooltip says it waits for the server.
   Game Master, once connected: the Tester tab is enabled. Type 3480, Look up: the card shows Reporting for Duty, level 3.
   *From my log* lists your quests, tracked first; picking one fills the id.
5. Tick Reset, Raise my level (empty), Give me the quest, Go to giver; Set it up. Each step appears in
   *What the server said*, the quest is in your log, you stand in front of its giver. Recent setups
   lists it; `/reloadui` and it is still there.
6. Quick actions: target a creature, *Why?*; *Revive me* after `/c death kill`; *Next step*; a creature
   id and *Go to NPC*; *Set level*. *Kill target* is greyed out for a Game Master (it needs loot.pinata,
   a Senior GM's permission) and works for a Senior GM.
7. Report a bug: Quest, the details (your tracked quest is picked), a problem, words, Send. The report
   number shows; `/c bug status` lists it with source field_kit in the portal's admin.
8. Report a creature: NPC, *Pick in the world*, click a creature; its name shows; send.
9. Plain player account: no Tester tab; `/fk test` opens the bug page; the bug report works.
10. On a server without this change (an older build), log in: after about 25 seconds the footer says
    not connected, with Retry; the Tester tab is gone; a bug report goes through the game's own Report a
    Bug, and the server answers in chat with its number.
11. With the server back, Retry connects. Typed `/c quest setup 3480 reset add go` does what step 5 did.

The title logo, tooltips, the quest tracker, why, known issues and fixes to check:

12. **The title logo.** Open the window: the Bezgelor logo sits upright at the top, centred,
    inside the frame, where the words *Bezgelor Field Kit* were; the tabs are under it. Check: the
    lettering reads well and is not blurred or squashed; the window can still be dragged by its
    title, over the logo too; the close button clicks. What you see tells the cause if it is not
    right: the words instead of the logo mean the client did not read `FieldKitSprites.xml`; an
    empty space or a white or pink box means it read the sprite file but not the texture
    (`FieldKitLogo.tga`); the logo upside down means it read the texture but not the TGA's origin.
    Note which.
12a. **Tooltips.** Hover a button on each page (the Quests tab, *Why? (my target)* and *Known
    issues* on Quests, *Pick in the world* on Report a bug, *Look up* on Tester, *Take me there* on a
    step) and the small status line in the footer: each tooltip opens at the mouse pointer, by the
    control, in the game's own tooltip style, not over the chat window.
13. **The tabs.** (1.1.0 order; 1.1.1 moved News first, see the 1.1.1 checklist.) A player sees Quests and Report a bug side by side; a Game Master sees Tester,
    Quests, Report a bug. (The left and right tab ends use the stock left/right art; note if the
    middle art looks wrong at either end.)
14. **The tracker menu.** Track Reporting for Duty (3480), add it with `/c quest add 3480`. Right-click
    it in the quest tracker: above the game's own entries there are *Why? (this quest)* (or *Why
    isn't this working?* if it fits), *Report a problem* and *Why? <step>* for each unfinished step,
    in the same font, height and column as the game's own entries; the menu is exactly tall enough
    for them, the last one fully visible, and no text runs past the menu's edges; hovering an entry
    shows its whole text. Each opens the Field Kit: why on the Quests page, the bug report straight at your words
    with the quest and step on the review page. The game's own entries (Hide, Abandon, Share)
    still work. Move the tracker so that the quest is at the bottom of the screen, then to the left edge, and
    once more at another interface scale: the menu opens inside the screen, and *Abandon* shows its question with
    *Yes* in reach, which abandons the quest.
15. **Why, step by step.** On the Quests page, right-click the quest: a menu like the tracker's opens
    at the pointer with the same entries (*Why? (this quest)*, *Report a problem*, *Why? <step>*),
    also before the Field Kit is connected; Esc or a click elsewhere closes it. Click the quest: each step says what it counts, how
    many are left and where its creatures are; *Take me there* sets the map pin, the arrow points to
    it and the map opens at it. As a player there is no *Teleport there*; as a Game Master there is,
    and it moves you. Typed `/c why quest` and `/c why quest 2` give the same in chat.
16. **The target.** Target a creature, right-click its portrait: *Why isn't this working?* (or *Why?
    (target)*) is in the menu, inside its frame and like the other entries (not for another player's
    portrait), and answers on the Quests page. `/fk why` does the same.
17. **Known issues.** On the server, label a bead `known-issue` and `quest-3480`, add
    `Known issue: Test note.` and `Workaround: Test workaround.`, and sync (`mix bezgelor.bugs.sync`).
    `/reloadui`: the quest tracker has a "Known issues" section with the note (only while 3480 is
    tracked), the tracker menu ends with *Known issue: Test note.*, the Quests list marks the quest,
    and `/c known` says the same. Take the label off and sync: all of it goes.
18. **Fixes to check.** File a report on 3480, sync, close its bead with
    `br close <id> --reason "Fixed: test"`, sync, restart the server, log in: a chat line says it is
    fixed; the bug page shows the orange line; *My reports* lists it as *fixed, please check it*
    with *Take me there* (pin and arrow), *Works now* and *Still broken*. *Still broken* opens a box;
    send words: after a sync the bead is open with your words and without the `fixed` label. Another
    report: *Works now*, sync: a "Thank you for checking" mail arrives once. Typed:
    `/c bug list`, `/c bug confirm <n>`, `/c bug reopen <n> <words>`.
19. **Retest beads (Game Master).** Label a bead `retest` and `quest-5960` with a `Retest:` comment;
    sync. *My reports* lists it with its note, *Set it up* (the quest reset, given, you at its giver)
    and *Teleport there*. A player account does not see it. `/c bug retest` lists the same with the
    typed setup.

## In-game checklist: Settings and News (add-on 1.1.0)

Not yet run in the client. Each step says what should happen; a step that differs is a finding, with the
client's own message if there is one. Items marked **(client)** are assumptions the client has not confirmed
(see *Settings*); the server side of every item is tested (`news_test.exs`, `requests_test.exs`, the Lua
tests). Install 1.1.0 first (the zip replaces the old folder; log out and in).

20. **Tabs.** Open the window (Esc, Addons, or `/fk`). A player sees *News, Quests, Report a bug, Settings*
    in that order, each in the stock tab art (left end, middle, right end); a Game Master sees *News, Tester* first, then the rest. The window opens on *News*.
    Hover each: a tooltip at the cursor (*News*: the latest release notes;
    *Settings*: saved for this account on this computer).
21. **Fixes to check, in My reports.** Have a fixed bug report to check (item 18). Open *News*: the page starts with the *Release notes* heading (there is no intro line) and holds only the release notes. Open *Report a bug*, *My reports*: the
    report's heading is its quest's title, then `Fixed, please check it` (hover it: *Report <n>*; in 1.1.7 its words are the lines of checklist 1.1.7) with *Works now* and *Still broken*. Press
    *Works now*: the line becomes *fixed, you confirmed it works* (no buttons), the page says
    *Thank you!*, and the *My reports* banner count drops. Chat `/c bug list` shows the report as confirmed.
22. **My reports, still broken.** On another fixed report press *Still broken*: a box opens under the row, and the
    button now reads *Send*. Press *Send* with the box empty: *Please add a few words about what still
    happens.* Type words and press *Send*: the top line says *Reopened. Thank you.*, the row disappears,
    and `/c bug list` shows it reopened with your words.
23. **News, release notes.** In the portal (Notices), publish a notice of kind *Release notes* with a title,
    a short plain body and a date: *News* lists it under *Release notes* with its date and text, newest first
    (after the shipped entries of the same date), and a draft or a *Community* notice is not listed. `/c news`
    in chat shows the same notes as lines. (Shipped entries are cards: checklist 1.1.9.)
24. **News, nothing to show.** A player with no fixed reports and no notes: *None are waiting.* and
    *No release notes yet.* appear in place of the two lists.
25. **Settings page.** Open *Settings*: one row, *Welcome window*, with its help line and three choices
    (*Always*, *Only when a daily reward is waiting*, *Never*); the default is checked. Hover each choice:
    its tooltip. Pick *Never*: the other two unchecked. Close and reopen the window: *Never* is still picked.
    Log out and in on the same account: still *Never*; on another character of the same account: still
    *Never*. (Saved on this computer only: a second computer shows the default.)
26. **Welcome window, Always.** Pick *Always*. Log in to a character (or create one): the Welcome window
    opens. **(client)** The window's name and the order of the hook are assumed; if it does not open, or
    opens twice, note which.
27. **Welcome window, daily (the default).** Pick *Only when a daily reward is waiting*. On an account with
    a daily login reward to claim: the window opens at login. With none waiting: it does not open. **(client)**
    Daily mode fails open: while the reward count is not loaded the window opens as Carbine would open it.
    A window shut although a reward waits means the count read 0 (a finding, with the login's timing).
28. **Welcome window, Never.** Pick *Never*, log in: the window does not open. Open it from the client's own
    menu (the Welcome entry, if your client has one): it still opens by hand. **(client)**
29. **Welcome window, already open.** With *Never*, log in on a character where the window opened before the
    Field Kit loaded (a second character, or a slow load): it is closed by the time the world is shown.
30. **Without WelcomeWindow.** Disable or remove WelcomeWindow (`%APPDATA%\NCSOFT\WildStar\Addons`, move its
    folder out, log in): the Field Kit loads, the Settings page still works, and no error is shown.
    Its error dialog or chat line means a finding.
31. **Tooltips and layout.** Every control of the two new pages has a tooltip at the cursor. Check the layout
    at the window's default size and after moving it: a release note longer than three lines ends with
    `...`, and hovering it shows the whole text (a cut with no tooltip, or a line that runs past the row, is a
    finding); the fix rows' box and buttons do not overlap.


## In-game checklist: 1.1.1 (the connection, tabs, padding, Welcome choices)

Not yet run in the client. bez-9l2w stays open until steps 1 to 4 pass on a real client. Install 1.1.1 (the zip
replaces the folder; log out and in, or `/reloadui` after unpacking). Report each step as it reads, with the
footer's text and its tooltip's notes (hover the footer; the last eight lines of notes are kept).

**Connection** (the 1.1.0 failure was the channel object becoming unusable one tick after the join)

1. Open the window (`/fk`). Within a few seconds the footer reads exactly:
   `Connecting to the server... (attempt 1 of 3)`
2. Then exactly: `Connected as <your character's name>`. The tooltip's notes end with `Hello sent.` and
   `The server answered the hello.` (or, if the channel was already open, `The channel was already open; saying hello.`).
3. If the footer goes back to `Connecting to the server... (attempt 2 of 3)` at any point, the notes show why. A line
   `The channel object is gone (<call>: <error>); joining again.` is the recovery working; the footer should then
   reach step 2. Copy that line and the error text as they are.
4. No error dialog (`An error has occurred in Addon`) and no line in the Debug chat channel at any point. The
   1.1.0 text was `attempt to index field 'channel' (a userdata value) at Link.lua:158`; it must not appear.
5. If the footer stops at `Not connected: The server did not answer. Bug reports go through the game's own report instead.`
   after three attempts, send the notes and, from the server log, the lines for your character id:
   `channel open for character <id> (<channel id>)` and the join it answers.
6. Log out and in, and `/reloadui`: the footer reaches `Connected as ...` again, and the notes show `The channel was
   already open; saying hello.` (no second join is sent: the server log shows no new join for that connection).

**Tabs** (News is first; the window opens on it)

7. Open the window: it opens on *News*. A player sees the tabs *News, Quests, Report a bug, Settings*, in that order.
   A tester sees *News, Tester, Quests, Report a bug, Settings*.

**Padding** (1.1.1 tabs are 46 px tall, the pages sit 12 px below them, with a 30 px gutter at each side, and the
Settings rows have space between them)

8. Each tab label has clear space on both sides; no label touches the tab's end art. The page content starts below the
   tabs with space, has space at each side, and the Settings rows do not touch. Compare with a Carbine window (the
   Character or Achievements window). If a label still looks crowded, give the window's size and a screenshot.
   The Quests, Tester and retest list rows keep their 1.1.0 spacing (they are fixed-height stock rows; a finding there
   is a request, not a bug).

**Welcome window choices** (one radio group)

9. Settings: exactly one of *Always*, *Only when a daily reward is waiting*, *Never* is checked, and it is the saved
   one. Click another: only that one is checked. Close and reopen, then log out and in: still exactly one checked, the
   one you picked.

Evidence: steps 1 to 6 test what the server and the add-on do; the client's behaviour is in the research note
(2026-10-22-addon-channel.md, the addendum of 2026-10-23). What the client does to the channel object after a join,
and why its metatable is gone, is not established; step 3's notes are the evidence that will settle it.

## In-game checklist: 1.1.7 (what each report row says)

Not yet run in the client. Install 1.1.7 (the zip replaces the folder; `/reloadui` after unpacking). The
rows must read as the player wrote them, so a tester can recall the report without its number.

1. **A report with words.** File a report from a quest and one from an ability (*Combat or an ability*), each
   with a sentence of text. Open *Report a bug*, *My reports*: each row's first line is the quest's title or
   the ability's name, then `You wrote: "<the sentence>"`, `Filed <today>`, `With the developers`.
2. **A long report.** File one with a paragraph. Its `You wrote` line stops after three lines with `...`; hover
   the row: the tooltip has the whole text and `Report <n>`.
3. **No words.** A report with no description reads `You wrote: (no description)`; nothing is blank.
4. **A fix to check.** On a fixed report: the row has *Works now* and *Still broken* under its words, with the
   gap of one row's spacing (about 6 px) between the buttons and the next row. Press *Still broken*: the box
   opens and the row grows by the box and one gap, and nothing else moves.
5. **A staff reply.** A report the developers answered shows `We said: <reply>` after its status.
6. **News.** Release notes only (1.1.11); the fix rows are in *My reports*, and `/c news` and `/c bug list` print the same facts.
7. **Sizing.** Rows with one, two and three lines of words are as tall as their words (no empty band between the
   words and the buttons, and no clipped line). If a row's words are clipped or leave a band, report the row and
   its line count: that is the one place the client's own sizing is in question (`FK.SetRowText`).

## In-game checklist: 1.1.9 (release note cards)

Not yet run in the client. Install 1.1.9 (the zip replaces the folder; `/reloadui` after unpacking). The server
must be running a build that has `priv/release_notes.json` (for the shipped cards); a server without it still
shows the notices as text.

1. **A shipped card.** Open *News*: the first card is the newest release, its heading the date and title. Under it
   *Server* in white, then its items, each a line starting with `- `; then *Field Kit 1.1.9* with its items.
2. **Order.** The cards run newest first; a release with only a server part has no Field Kit heading, and one with
   only a Field Kit part has no *Server* heading.
3. **Sizing.** A card with one item is short, one with ten items is as tall as its lines (no empty band under the
   last item, no clipped line). The gap under the last line is about 6 px, the same as between two cards.
4. **A notice.** A notice of kind *Release notes* (portal) shows its text as before: at most three lines with `...`
   when it is long, and hovering it shows the whole text.
5. **Words that wrap.** Resize nothing; if a long item's line is cut or a card leaves a band under its words, report
   the card (its item count and length): the client's own text sizing is in question (`FK.SetRowAML`).

## In-game checklist: 1.1.15 (deleting a report)

Not yet run in the client. Install 1.1.15 (the zip replaces the folder; `/reloadui` after unpacking). File two
reports first, so there is something to delete.

1. **The button.** Open *Report a bug*, *My reports*: each open report (*With the developers*, *Confirmed*) has a red
   *Delete* under its words. A fixed one has *Works now* and *Still broken* and no *Delete*.
2. **It asks.** Press *Delete*: an orange line *This removes it from your list. The team keeps a copy.* appears above
   the buttons *Yes, delete* and *Keep it*. No text is cut and no window overlaps another. The rows below move down by
   that line, and nothing else moves.
3. **Keep it.** Press *Keep it*: the row is as it was, and the report is still there.
4. **Delete.** Press *Delete*, then *Yes, delete*: the report leaves the list. `/c bug list` does not show it either.
5. **Undo.** Type `/c bug restore <n>` with its number and open *My reports* again: the report is back with its old
   status.
6. **The website.** *My bug reports* on the website shows a deleted report gray, *withdrawn by you on <date>*, with
   *Undo*.
