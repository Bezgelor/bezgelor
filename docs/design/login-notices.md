# Login notices

Short server messages players see when they log in: release notes, reminders about `!bug` (and
later the other chat commands), a reminder to be excellent to each other. Staff write them in the
portal; the game shows them at character select and in game. The values we chose are in
[designed-values.md](designed-values.md) ("Login notices"); the client research is
[2026-10-13-welcome-window.md](../research/2026-10-13-welcome-window.md).

## Why not the Welcome window

The client's Welcome window has a Live Events box on its Overview tab, but the box only lists
rows of the client's LiveEvent table with their own localised text. The server can only switch
rows on and off. So the notices go where the client does show server text:

```
 portal /admin/notices ──▶ notices (Postgres) ◀── notice_views (window seen, per account)
                               │
        realm auth ────────────┤──▶ ServerRealmMessages: titles in the character select box
                               │
 login world entry ──(5 s)─────┘──▶ ServerRealmBroadcast per notice:
                                       window notice, not yet seen  → tier High (window + chat line)
                                       otherwise                    → tier Low  (chat line)
```

## Data

`notices` (`BezgelorDb.Schema.Notice`, context `BezgelorDb.Notices`):

| Field | Meaning |
|---|---|
| `title` | up to 100 characters; the character select line and the start of the in-game text |
| `body` | up to 1000 characters; in game after the title |
| `link` | optional `http(s)://` address, in game after the body |
| `kind` | `release_notes`, `reminder`, `community`, `other` (for staff) |
| `status` | `draft` (never shown) or `published` |
| `delivery` | `chat` (a chat line at every login) or `window` (the window once per account per version, then a chat line) |
| `show_at_character_select` | the title is one of the character select lines |
| `position` | display order (ascending, then id) |
| `starts_at`, `ends_at` | optional; a published notice is active from `starts_at` (or now) until `ends_at` (or forever) |
| `version` | bumped when the title, body or link change |

`notice_views` records the version of a window notice each account has seen (unique per notice
and account, written with an upsert, deleted with the notice).

The text may not contain `<`, `>` or `&`: the client puts it inside its own markup.

The migration seeds three notices: **"Release notes (draft)"** (a window notice, draft, with
placeholder text; staff write the real notes and publish it), **"Found a bug? Type !bug in
chat"** and **"Be excellent to each other"** (chat lines, published). When `!remember`, `!stuck`,
`!quest why` and `!progress` ship, add a reminder for them in the portal.

## Delivery

* **Character select:** `BezgelorProtocol.Handler.RealmAuthHandler` sends the titles of the first
  three active notices that ask for it as ServerRealmMessages
  (`BezgelorProtocol.Notices.realm_messages/1`). A database error sends an empty list and logs a
  warning; it never blocks the login.
* **In game:** `BezgelorProtocol.Handler.WorldEntryHandler` calls `BezgelorWorld.Notices.login/3`
  on a login (not a teleport's re-entry). `BezgelorWorld.Notices` (one process, in the world
  supervision tree) waits `delay_ms` (5 s), then, if the connection is still there, reads the
  active notices and the account's seen versions, sends one ServerRealmBroadcast per notice (at
  most five, `BezgelorProtocol.Notices.in_world/2`), and records the windows shown. The connection
  and the zone do no notice work. A logout before the delay sends and records nothing; an error is
  logged and the server goes on. While a restart is announced (`BezgelorWorld.RestartNotice`), the
  time left comes with them.
* Config: `config :bezgelor_world, :notices, enabled: true, delay_ms: 5000` (off in tests).

## Portal

`/admin/notices` (`BezgelorPortalWeb.Admin.NoticesLive`, permission `events.broadcast_message`,
in the sidebar under Server as "Login Notices"): the list with status, "live now", delivery,
dates and version; a form to create and edit; publish, unpublish and delete. Every change is in
the audit log (`notices.create`, `notices.update`, `notices.publish`, `notices.unpublish`,
`notices.delete`, with title, status, delivery and version). Two previews show what a player gets
now: the character select lines and the in-game list with "window" or "chat" per notice.

Changes reach the next login. To tell everyone online at once, use Server Operations →
Broadcast.

## Logging and telemetry

* `[Notices]` log lines: info when notices are sent in game (count, windows), debug for the realm
  messages and for a connection gone before the delay, warning when a database error skips them.
* Telemetry: `[:bezgelor, :notice, :delivered]` (`count`, `windows`; metadata `character_id`) and
  `[:bezgelor, :notice, :realm_messages]` (`count`).

## Tests

* `apps/bezgelor_db/test/notices_test.exs`: seeds, the active set by status and dates,
  validation, versions, seen versions.
* `apps/bezgelor_protocol/test/bezgelor_protocol/notices_test.exs`: titles, tiers, limits, text,
  bytes.
* `apps/bezgelor_protocol/test/client_oracle/notice_packets_test.exs`: the client's parser accepts
  the realm messages and both broadcasts at the longest allowed text (and rejects them cut short).
* `apps/bezgelor_realm/test/integration/realm_flow_test.exs`: a real realm login gets the titles
  of the published notices.
* `apps/bezgelor_world/test/notices_test.exs`: delivery order and tiers, the window once per
  account and again after an edit, the delay, a connection gone, switched off.
* `apps/bezgelor_world/test/e2e/notices_session_test.exs`: a headless client logs in and gets the
  window and the chat line after entering the world (every packet oracle-checked), not the draft.
* `apps/bezgelor_portal/test/bezgelor_portal_web/live/admin/notices_live_test.exs`: permission,
  list and previews, create with validation errors, edit, unpublish, delete, audit entries.

## Client test (#323)

As Exile Warrior "Tester" (Northern Wilds). Before: `mix ecto.migrate` on the dev database
(migration `20261020120000_create_notices`), restart the server.

1. Portal `/admin/notices`: three notices; "Release notes (draft)" is a draft, the other two are
   published and "live now". The previews show two character select lines and two chat lines.
2. Log in. At **character select**, the yellow realm message box at the top left shows two lines:
   "Found a bug? Type /c bug in chat" and "Be excellent to each other".
3. Enter the world as Tester. The Welcome window opens on Overview; the Live Events box shows the
   client's "no events" text (expected). About 5 s after the loading screen, the **chat** shows two
   lines: "Found a bug? Type /c bug in chat: You'll answer a few short questions. ..."
   and "Be excellent to each other: Bezgelor is a small community ...".
4. In the portal, edit the release notes: a real title and text, status published. Log out to
   character select: the box now starts with the release notes title (three lines). Enter the
   world: about 5 s later a **window** opens with the release notes text and a close button, plus
   the chat lines.
5. Log out and in again: no window this time, the release notes come as a chat line.
6. Change the release notes text in the portal, log in again: the window shows again.
7. Unpublish all three: at character select the box is gone; in game nothing arrives.

Report: whether the lines and the window arrive (or nothing, which would mean the delay is too
short), how the chat lines look (channel label, colour), and whether the character select box
cuts any line off.
