# Reports about players

The game has a Report Player window: a right click on a name, a mail, an invite or a chat line, or a name typed
into it. The server stores what it sends in a queue for staff, who read and decide it on the admin page
`/admin/player-reports`. Nothing happens to the reported player by itself.

## What the message says

`ClientIncidentReport` (0x06C5), read from the client's own code (build 16042). The window confirms by itself; the
client has no message for an answer, so the server sends none.

| Field | What the client puts in it |
|---|---|
| identity | the reported character, or 0 when the window only had a typed name |
| reason | 0 spam, 1 botting, 2 cheating, 3 AFK in PvP |
| source | 0 a typed name, 1 a mail, 2 a friend request, 3 a group invite, 4 the player in the world, 5 a chat line, 6 a guild invite, 7 a PvP match, 8 a trade request, 9 an account friend request, 10 a neighbor request, 11 `Overturn` |
| text | for a typed name the name; for a chat line the line; for a mail its subject and text; else empty |
| 64-bit id | for a mail the mail's id |
| 32-bit number | a float: days from now to the moment of what is reported, negative for the past |
| one bit | the window's "ignore this player" box ([Bug reports](bug-reports.md)) |

The reason and source numbers are in two tables of the client, with the names beside them. A chat line carries no id
the server could look up: its text and its time are all there is.

## What the server does

1. `BugReportHandler.incident/2` reads the message and gives it to `BezgelorWorld.Social.ReportPlayer.file/2`.
2. It looks the reported player up, by identity or by the typed name. A name nobody has is kept as it was typed.
3. `BezgelorDb.PlayerReports.file/2` stores a row in `player_reports`: who reported, who is reported, the reason, the
   source, the text, the mail's id, when it happened, and where the reporter stood.

The same report again (same reporter, player, reason, source and text) adds to the count of the open one. An account
files at most 20 new reports in an hour; what is over that is dropped, with a line in the server log
(`config :bezgelor_world, :player_reports, max_per_hour: ..`).

The server log and the event stream (`player.reported`) get ids, the reason and the source. They never get the text or
a name.

## What staff see

* **`reports.view`** (read tier): the list, and a report. The list shows no text. Opening a report is written to the
  audit log (`reports.view_report`).
* **`reports.handle`** (assist tier, social domain): deciding a report: *Action taken*, *No action*, or open again, with
  a note. Each decision is written to the audit log (`reports.handle`). When two people decide at once, the second is
  told, and nothing of theirs is saved.

The audit entries name the report and the decision, never the text, a player's name or the note.

A report shows how many other reports there are about the reported account, from how many accounts, and how the
reporter's earlier reports were decided. It links to the account, the characters and the mute form. The page mutes and
bans nobody.

**The text is a claim.** It comes from the reporter's client, which could send anything. Staff who may read the server's
own records anyway see them beside it:

* with `chat.view_logs`, what the reported player wrote from 10 minutes before: channel lines, and whispers to the
  reporter. Whispers to others are left out. The page says when none of the lines is the reported one; a line with an
  item or quest link reads differently in the log. Lines older than the chat log's retention are gone.
* with `mail.view_log`, the mail as it was sent, only when the reported player sent it to the reporter.

## What this is not

It finds nothing by itself: no rule marks a player, and no number of reports does anything. A report is a reason for a
person to look. Reports are kept with no fixed limit, and the privacy page says so.

The values that are our choice are in [Designed values](designed-values.md), "Reports about players".

Tests: `apps/bezgelor_db/test/player_reports_test.exs`, `apps/bezgelor_world/test/bug_report/player_report_test.exs`,
`apps/bezgelor_portal/test/bezgelor_portal_web/live/admin/player_reports_live_test.exs`,
`apps/bezgelor_protocol/test/bezgelor_protocol/packets/world/report_windows_test.exs`.
