# The Welcome window and its Live Events box

**Question.** At login the client opens a "Welcome to WildStar!" window on its Overview tab, with
a **Live Events** box front and centre. Can the server put its own messages there (release
notes, reminders about `!bug` and the other chat commands, "be excellent to each other")?

**Answer.** No. The Live Events box only lists rows of the client's LiveEvent table, with the
row's own localised name, summary, icon and background. The server can switch rows on and off
(ServerPublicEventTriggerUiUpdates for the row's public event) but cannot send text, dates, order
or a "new" flag. None of the 27 rows the box can show fits our messages: they are retail events
(Double XP, Shade's Eve, store sales, Signature gifts, Starfall weeks).

The nearest places where the client does show server text at login are the **realm messages at
character select** (ServerRealmMessages) and **realm broadcasts in game** (ServerRealmBroadcast:
a chat line, or a window with a close button). Those carry the login notices we built
(`docs/design/login-notices.md`). The Overview tab's store banner box also shows free text, but
the client fetches it over HTTP from an address in its own tables, which the server cannot set.

Method: the client's UI scripts (`$XDG_DATA_HOME/bezgelor/client-data/ui_addons/UI/WelcomeWindow/`), the
client tables (TblExtractor on `data/DB/*.tbl`), and the decompiled client (read-only headless
Ghidra on the `wildstar-re/ghidra` project, plus the existing `decomp/msgs/` and
`message_table.csv`). Addresses are virtual addresses (image base 0x140000000).

## 1. What the window is made of

`UI/WelcomeWindow/toc.xml` loads seven scripts: WelcomeWindow, ExitWindow, Overview,
DailyRewards, LiveEvents, SuggestedContent, StoreContent.

* `WelcomeWindow.lua` opens the window on the `CharacterCreated` event (not in a tutorial zone)
  and on the interface menu button; `OnOpen` selects tab 1.
* `Overview.lua` registers the Overview tab with `knSortOrder = 1`, so it is the default tab.
  `Overview.xml` has two rows: **TopSection** = `LiveEvents` + `DailyRewards`, **BottomSection**
  = `SuggestedContent` + `StoreContent`. Each box is filled by its own script, which asks for the
  Overview window with `OverView_RequestParent`.
* The Live Events tab (`LiveEvents.lua`, sort order 3) shows the same events larger, with
  rewards and store links.

| Box | Lua source of its data | Who decides the content |
|---|---|---|
| Live Events | `LiveEventsLib.GetBonusLiveEventList()` | LiveEvent table rows; the server only switches them on (§2) |
| Daily Rewards | `AccountItemLib.GetDailyLoginRewards()`, `GetDailyLoginRewardsAvailable()`, `GetLoginDays()` | server (daily login rewards, already implemented) |
| Suggested Content | `ContentFinderLib.GetSuggestedContent()` | the client, from the content finder and quests |
| Store | `StorefrontLib.GetBanners()` (RotatingBannerLocation) | an HTTP JSON file at an address in the client's tables (§4) |

**When it opens (2026-10-14).** `OnCharacterCreated` has no other condition, and the client fires
`CharacterCreated` on every ServerPlayerCreate. We sent one on every map entry,
so the window reopened after every world change and teleport. ServerPlayerCreate now goes
out at login only (the client keeps the character across a world change), and teleports within
the open world move the player in place behind ServerLoadingScreen:
`docs/research/2026-10-14-teleport-arrival-and-welcome.md` section 1.

## 2. The Live Events box

### Lua (`LiveEvents.lua`)

`InitializeContent` calls `LiveEventsLib.GetBonusLiveEventList()` and, per event, draws
`GetIcon()`, `GetName()`, `GetSummary()` (inside AML), `GetBackgroundSprite()` and the earned
currency (`GetEarnedCurrencyType()`, `GetEarnedCurrencyTooltip()`). With several events it
rotates every 5 s (`knRotationTime`). With none it shows `NoEventBlocker` (text id
`LoginIncentives_NoEvents`, the WildStar logo on a grass field) and disables the Live Events tab.
It redraws on the `BonusEventsChanged` event. An "upcoming events" strip exists but is switched
off in the script (`bHaveUpcomingEvents = false`, with a hard-coded placeholder table).

The Live Events tab adds `GetDisplayItems()` (item rewards and store links: the
LiveEventDisplayItem table, 41 rows), `GetActivePublicEvent():GetObjectives()` and
`GetStartLocation()` (nav point and rapid transport buttons).

### Client code

| Address | What |
|---|---|
| 0x1406f37f0 | `LiveEventsLib.GetBonusLiveEventList` (name at 0x140b40ca8, pointer table entry 0x140b72660; the library is registered by 0x14050b520) |
| 0x140c65988 | the public event manager (created by 0x140496660, vtable 0x140b673b8); 0x140c65980 is its event store |
| 0x140496b10 | applies ServerPublicEventTriggerUiUpdates |
| 0x1403ec8db | the main dispatcher's case for 0x0700, which calls 0x140496b10 (call at 0x1403ec8de) |
| 0x140497390 | creates the event definitions from the PublicEvent table at start-up |
| 0x1404981b0 | instantiates an event object for every definition |
| 0x1406b86d0 | `LiveEvent:GetBackgroundSprite` (method table near 0x140c5e0f0); the other getters read the LiveEvent row the same way |

`GetBonusLiveEventList` walks the manager's **active set** (a tree at manager+0xd0, ordered by
public event id). For each id it finds the event object (map at manager+0x10), reads the
PublicEvent row's `liveEventIdLifetime` (+0x24), looks the id up in the LiveEvent table and keeps
the row only if `flags & 0x20`. It returns `LiveEvent` objects (0x1406b91f0), whose getters read
that row: name and summary are `localizedTextIdName` and `localizedTextIdSummary`, the sprites are
`iconPath` and `spritePathBackground`. **No string comes from the server.**

The active set changes in one place, 0x140496b10, called for **ServerPublicEventTriggerUiUpdates
(0x0700)** (unpack 0x14007c340: `EventId` 32 bits, `Start` 1 bit; NexusForever's model writes the
id in 14 bits, ours in 32 as the client reads it):

* the event id must be a known event object, otherwise the message does nothing;
* `Start = 1` inserts the id and fires the Lua event `PublicEventStart` (unless the LiveEvent row
  has flag 0x08); `Start = 0` removes it and fires `PublicEventCleared`;
* when the row has flag 0x20 (or two of the event object's lists are not empty, probably its
  objectives), it also raises a client event (UI object +0x1680). We read that as the event Lua
  sees as `BonusEventsChanged`, which the box listens for (inferred: the name is referenced from
  event table code at 0x14042d217, not traced to this call), and the box redraws.

Event objects exist for every PublicEvent row the loader accepts (0x140497390): rows of type 16
(LiveEvent) with world 0 always; type 16 rows tied to a world only when that world's type is 1,
3, 6, 8 or 11 and the LiveEvent row has flag 0x40; other types when their world exists.

So the server controls **which** rows are lit and **when** (start and stop messages). It does not
control the text, the order (the active set is ordered by public event id), the dates (there are
none on the wire), or any "new" marker.

### The rows the box can show

27 LiveEvent rows have flag 0x20; every one is the `liveEventIdLifetime` of a type-16 PublicEvent
with world 0 (one, Winterfest, also of a world-22 event):

| PublicEvent | LiveEvent | Name |
|---|---|---|
| 648 | 8 | Shade's Eve! |
| 671 | 14 | Protostar Winterfest |
| 782 / 783 / 784 | 17 / 18 / 19 | Double XP X-Plosion! / Power, Prestige, and PvP! / Glory Days! |
| 785 | 20 | Boss Hunter Challenge! |
| 786 / 787 / 788 / 789 | 21–24 | Space Chase! / Sim-Chase! / Dungeon Chase! / Battle Chase! |
| 790–793, 896–899 | 25–28 | Wildstar 1-, 2-, 3-Day Sale, Wildstar Flash Sale |
| 822 | 52 | The Hoverboard zPrix Invitational |
| 883 | 78 | Starfall |
| 908–914 | 83–89 | Signature Appreciation, October to April |
| 916 | 90 | Free 50 Frenzy! |
| 918 | 95 | Blessing of Essence |
| 919–922, 927–930 | 91–94, 103–106 | Starfall 2017 / 2018, weeks 1–4 |
| 923–925 | 100–102 | Residential Renovation! |

None says anything like release notes, `!bug` or a community reminder, and lighting one would
announce an event that is not running. We leave the box empty.

NexusForever has the LiveEvent and LiveEventDisplayItem table models and the 0x0700 message
model, and no code that sends it.

## 3. Where the client shows server text at login

**ServerRealmMessages (0x0763, unpack 0x1400a2050).** The realm server sends it right after
authentication (`BezgelorProtocol.Handler.RealmAuthHandler`; until now always empty). The client
keeps it for `PreGameLib.GetLastRealmMessages()`:

* `PreGame/Character/Character.lua` (character select): `HelperServerMessages` joins the messages
  with line breaks into `RealmMessagesContainer` (top left, about 400 pixels wide), font
  CRB_Interface10_B, colour BurntYellow, the box at most 75 pixels high, hidden when empty, shown
  again whenever character select opens (`OpenCharacterSelect`), hidden in character creation.
* `PreGame/Login/Login.lua` and `RealmSelect.lua` show the same list (the last ones received).
* Layout (already oracle-tested): count u32, per message index u32, line count 8 bits, lines as
  wide strings.

**ServerRealmBroadcast (0x03E1, unpack 0x1400a3760).** Tier 2 bits, message wide string; accepted
in game and at character select.

* Tier High: `RealmBroadcastTierHigh` → `FloatText/FloatTextPanel.lua` `OnRealmBroadcastTierHigh`
  opens a `RealmBroadcastHigh` window per message, with a close button and the
  `PlayUIMemoryWin` sound, text inside `<T TextColor="UI_TextHoloBody" Font="CRB_InterfaceMedium">`.
* Tier Medium: `RealmBroadcastTierMedium` → a centre-screen floater (`FloatText.lua`).
* Every tier also writes a chat line (NexusForever's notes); tier Low is only that line.
* At character select `Character:OnRealmBroadcast` appends it to the realm message box and, for
  tiers below 2, shows a timed `RealmBroadcastMessage` window.

Both messages take free text, so they carry the login notices. Because the client puts the text
inside its markup (`SetAML`, the `<T>` tag), a notice may not contain `<`, `>` or `&`.

## 4. The store banner box (not usable)

`StoreContent.lua` draws `StorefrontLib.GetBanners()` entries at `RotatingBannerLocation`:
`strBannerAsset` (image), `strTitle`, `strBody` (AML), `nStoreBannerId`; it only draws when
`StorefrontLib.IsStoreReady()` and redraws on `StoreBannersReady`. The fields come from
0x1404ea950 (`nStoreBannerId`, `strBannerAsset`, `eLocation`, `eBannerProductType`,
`nBannerProduct` / `strBannerProduct`, `strTitle`, `strBody`, `nOrder`).

The banners do not come from a game message. `StorefrontLib.RequestBanners` (0x1404f1d30) calls
0x14044e4b0, which downloads `<base>data.json` over HTTP, where `<base>` is the
`storeBannerDataUrlTemplate` column of the client's **RealmDataCenter** table
(`http://static.wildstar-online.com/banners/` on the live rows, empty on row 6 "localhost").
0x14044e760 parses it (keys `id`, `title`, `body` per language `en` / `de` / `fr`, `location`,
`order`, `type`, `path` with images at `<base>uploads/<path>`, `sup_id`, `filter_url`, `ptr_*`);
0x14044f710 fires `StoreBannersReady` when done. `IsStoreReady` (0x1404eadb0) reads the storefront
manager (0x140c65908 +4).

The address is in the client's own data, so the server cannot point it at us. Serving banners
would need each player to redirect that host name on their own machine. Not pursued.

## 5. What we built

Login notices (`docs/design/login-notices.md`): a Postgres table staff edit at
`/admin/notices`, sent as the realm messages at character select (titles) and as realm
broadcasts in game a few seconds after the login world entry (chat lines, or the broadcast
window once per account per version). The Live Events box keeps showing the client's "no events"
text.

## 6. Client test

Issue #323 (steps in `docs/design/login-notices.md`, "Client test"). Open questions for it:

* Does the in-game broadcast arrive after the UI is up with a 5 s delay, or is it lost (then
  raise `delay_ms`)?
* How do the chat lines look (channel label, colour), and is a 300-character line readable?
* Does the character select box cut off three titles, or is there room for more?
