# Welcome window after teleports, broadcast line breaks, the sprint meter, teleport arrival height

Four findings from the real client (Exile Warrior "Tester", 2026-10-14), each settled from the
client's own code: the UI scripts (`$XDG_DATA_HOME/bezgelor/client-data/ui_addons/UI`) and WildStar64.exe
(read-only headless Ghidra on the `wildstar-re/ghidra` project, capstone disassembly). Addresses
are virtual addresses (image base 0x140000000).

| # | Finding | Cause | Fix |
|---|---|---|---|
| 1 | "Welcome to WildStar!" opens after every Recall and teleport | every teleport was a world change, and the client opens the window on every ServerPlayerCreate | teleports within the open world move the player in place behind ServerLoadingScreen |
| 2 | The realm broadcast window shows no line breaks | the client has no `<BR />` element; a newline is the line break | `Notices.window_text/1` separates lines with `"\n"` |
| 3 | The sprint meter is hidden out of combat and only moves in combat | the client's own rule: the bar shows only while Endurance is below its maximum | nothing to fix; documented |
| 4 | `!teleport transmat Skywatch` lands halfway into the platform | the arrival used the terminal's own y, the foot of its model, about 1 m below the platform | the WorldLocation2 row beside the terminal, else 1.5 m above the terminal |

## 1. The Welcome window

### What opens it (WelcomeWindow addon)

`UI/WelcomeWindow/WelcomeWindow.lua`:

* `OnLoad` registers **`CharacterCreated`** → `OnCharacterCreated`. It is the only automatic
  trigger; the others are the interface menu button (`WelcomeWindow_Toggle`), `ToggleWelcomeWindow`
  (client-internal, a key binding) and `WelcomeWindow_Open` (other addons; none fires it).
* `OnCharacterCreated`: if the window is not loaded yet it remembers the request (`bRequestOpen`,
  honoured when the tabs register); otherwise it returns only when the window **is already shown**
  or the player is in a **tutorial zone** (`GameLib.IsTutorialZone(GameLib.GetCurrentZoneMap().id)`),
  and opens it on tab 1 (Overview).
* No saved settings: no `OnSave`/`OnRestore`, no "don't show again", no daily check. The
  `WindowManagementRegister` call (`nSaveVersion = 1`) saves only the window's position. The tab
  scripts (Overview, DailyRewards, LiveEvents, SuggestedContent, StoreContent, ExitWindow) add
  content and never suppress it.

So the window opens on **every `CharacterCreated`** outside a tutorial zone.

### What fires `CharacterCreated` (client code)

* **ServerPlayerCreate (0x025E)**: the main dispatcher `HandleGameMessage` (0x1403ec6a0) jumps
  to case 0x1403ec91d, which calls **0x1403b5f80**. With the player unit present (+0x78) it copies
  the message into the player state, adds every inventory item (0x1403b77d0 into the list at
  +0xa90), and at the end sets +0x558 = 1 and fires the Lua event **"CharacterCreated"**
  (0x1400ea3e0, which calls the registered Lua handlers at once, 0x1400ea400) **unconditionally**:
  the only test before it is the reputation list (0x1403cab70), which fails only without the unit.
  Without the unit the handler logs an assertion and returns E_FAIL. 25 addons register the event
  (`docs/community/lua-api/events/C.md`). The Lua environment is not reloaded on a world change
  (37 addons handle the `ChangeWorld` event), so a reload cannot be what kept the window shut.
* **ServerChangeWorld (0x00AD)**: case 0x1403eee2c → **0x1403b6de0**. It clears **world-bound**
  state only: fires `PendingWorldRemovalCancel`, clears the player unit pointer (+0x78 = 0), calls
  0x1403b7f50, which deletes the items of the list at +0xa90. That list holds only items of
  **location 4, the Ability items** (the item add, 0x1403b77d0, puts a location-4 item there and
  every other item elsewhere; NexusForever `InventoryLocation.Ability = 4`). It also clears the
  combat pets (the map at +0x6fa0 that ServerPlayerCreate's pet list fills) and the action bar
  shortcuts (0x1403c2230), fires `P2PCancelTrade` and **`ChangeWorld`**, and pushes the loading
  state for the new world. The inventory, money, experience, reputations, entitlements and
  tradeskill materials that ServerPlayerCreate sets are kept.
* The loading screen drops after **ServerInstanceSettings**: its handler (0x1403b67e0, case
  0x1403ec80b) sets +0x6420, which ServerChangeWorld cleared and the world-load check
  (0x1403e8000) waits for before it sends ClientEnteredWorld. It does not wait for
  ServerPlayerCreate.
* The world-bound pieces come back without ServerPlayerCreate: the Ability items by ServerItemAdd
  (case 0x1403eeef2 → 0x1403b8380 → the same item add), which we send on every entry
  (`AbilityPackets.initial_packets/3`, as NexusForever's SpellManager does).

So **the gate is the server: retail sent ServerPlayerCreate once, when the character entered the
game, and not after a world change.** The client keeps everything it carries, the event's name
says "created", and `PlayerEnteredWorld` (ServerPlayerEnteredWorld, 0x1403c74d0) is the event for
every world entry. That matches the owner's memory of retail (the window at login only, never on
entering another world, an instance, a dungeon or housing). NexusForever
sends ServerPlayerCreate when the player has no previous map (`Player.SendPacketsAfterAddToMap`), and its
`TeleportTo` re-adds the player even within the same map (`BaseMap.EnqueueAdd` removes an entity that is
on a map first). We ported that and sent ServerPlayerCreate on every map entry, so
**every** world change, and every Recall, transmat, `!stuck`, Holo-Crypt and Eldan Teleporter,
reopened the window.

**Fix** (`BezgelorProtocol.MapEntry.add_to_map/5`, `player_create: false` from
`BezgelorProtocol.Teleport`): the map entry of a world change after login leaves out
ServerPlayerCreate; the rest (ServerChangeWorld, the player's ServerEntityCreate,
ServerInstanceSettings, the titles, the Ability items, the action sets, the account packets) is
unchanged. Login (character select) still sends it.

### "Episode Unlocked" after every world change (the same root)

Reported with the window: after a Recall to the house (any world change) an "Episode Unlocked:
The Capital City of Thayd" popup.

* `PopupText.lua` `OnPopupText_ShowEpisodeAlert` draws it (text `FloatText_EpisodeUnlocked`); it
  is fired by `FloatText/FloatTextPanel.lua` `OnEpisodeStateChanged(idEpisode, eOld, eNew)` when
  `eNew == Episode.EpisodeState_Active`, the episode is not task-only, and `bIsCharacterLoaded`
  is set. `bIsCharacterLoaded` is set by the first `QuestInit` and never cleared, so the guard
  only hides the episodes of the first quest load.
* `EpisodeStateChanged` is fired by the client whenever an episode's computed state changes
  (0x140787d10: the state before and after the recomputation differ).
* `QuestInit` is fired by the ServerQuestInit (0x035F) handler, case 0x1403eed21 → 0x1405fb350,
  after it applies every quest of the message again (0x1405fbdc0 per quest) and recomputes.
* We sent ServerQuestInit at every world entry (`WorldEntryHandler`, as NexusForever's
  `QuestManager.SendInitialPackets` on every map entry), so every world change re-ran the quest
  load after `bIsCharacterLoaded` was set and the recomputed episodes toasted again.
  ServerChangeWorld's handler never reaches the quest manager (0x140c65b80), so the client keeps
  the quest log across a world change.

**Fix:** ServerQuestInit at login only (`WorldEntryHandler`, `quest_init/2`); changes in play go
out as they happen (ServerQuestStateChange, the objective updates). The quest spell shortcuts
(`Quest.Abilities.entry_packets/1`) are still sent at every entry: ServerChangeWorld resets the
action bar shortcuts (0x1403c2230).

### The client's in-world teleport: ServerLoadingScreen (0x083C)

Case 0x1403ec8ea → **0x14043e580**. No payload (unpack 0x14007d8e0 only checks the pointer). It
builds the same loading state that ends ServerChangeWorld (0x14018b280(0x500) → 0x140033e00 →
0x1400360f0 with the **current** world id, `param_1[9]`'s getter), with a minimum time of
**1000 ms** (+0xd) and a start timestamp, and pushes it. It does **none** of the teardown: no
`ChangeWorld`, no item list cleared, the player unit kept. Nothing else about the message makes
sense except a loading screen for a move within the world the player is in; NexusForever has the
model (`ServerLoadingScreen`) and never sends it.

The server can move the player's own unit while it holds the unit's control: the taxi landing
does it (ServerMovementControlRemove, then ServerEntityCommand; the ServerEntityCommand handler,
0x14057a830, applies commands to a unit only when its client does not control it, unit +0xD50 = 0;
`docs/research/2026-10-13-leap-landing.md`).

**In-world teleport** (`BezgelorProtocol.Teleport.in_world?/2`, `relocate/2`, kept: with the
gate above it is no longer what keeps the window shut, but it is the client's own move within a
world, with no teardown and no ClientEnteredWorld round trip): a teleport within the open world
the player is in (same world, not instanced, not mounted) sends

1. ServerMovementControlRemove,
2. ServerEntityCommand for the player's own unit: state default (the client derives it, ground
   snapping included), move defaults, the facing, the position, none blended,
3. ServerLoadingScreen,
4. ServerMovementControl (control back).

The player stays in its zone instance; `Zone.Instance.player_relocated/4` moves it there as a
move that arrives (an Eldan Teleporter pad it lands on starts disarmed, as at a world entry), the
other players get the same entity command, the connection updates its position, trigger volumes
and creature view, and the destination is saved. `session.teleported` is emitted as before;
telemetry `[:bezgelor, :teleport, :in_world]`. Another world, an instanced world and a mounted
player keep the full world change, without ServerPlayerCreate.

At login the window still opens: the login's ServerPlayerCreate fires `CharacterCreated`, as in
retail. The window's own "show at login" is the client's; nothing tells it "first login of the
day".

**Open (client test):** that the loading screen drops and the player stands at the destination
on solid ground after a long hop (Recall across a continent); that the quest giver next to the
player after a Recall is visible with no window over it.

## 2. Line breaks in the realm broadcast window

* `FloatText/FloatTextPanel.lua` `OnRealmBroadcastTierHigh(strMessage)` loads the form
  `RealmBroadcastHigh` and calls `RealmBroadcastText:SetText('<T TextColor="UI_TextHoloBody"
  Font="CRB_InterfaceMedium">' .. strMessage .. '</T>')`, then `SetHeightToContentHeight` and grows
  the window by the difference.
* `FloatTextPanel.xml` line 157: `RealmBroadcastText` is **`Class="MLWindow"`**, `DT_WORDBREAK="1"`,
  `DT_CENTER="1"`. The `<T>` wrapper only works because the MLWindow parses its text as AML.
* The client's own multi-line server text: `PreGame/Character/Character.lua`
  `HelperServerMessages` builds `strAllMessage = strAllMessage .. strMessage .. "\n"` for each realm
  message and calls `RealmMessage:SetAML('<T Font="CRB_Interface10_B" TextColor="…">' ..
  strAllMessage .. '</T>')`; `RealmMessage` is an MLWindow (Character.xml). So **a newline inside
  a `<T>` breaks the line in an MLWindow**.
* **There is no BR element.** The string "BR" does not occur in WildStar64.exe, null-terminated,
  as ASCII or UTF-16 (the AML element names the client builds, e.g. `IMG` at 0x140a31d70 and
  `LINK` at 0x140a31d60 used by 0x14012bbf3, are wide strings). The only `<BR />` in the UI
  scripts (ZoneMap.lua 3641) sits between `<P>` paragraphs, which break by themselves. The parser
  dropped our `<BR />` and the lines ran together.
* Paragraph breaks elsewhere (LoreWindow.lua 521, GalacticArchive.lua 774) replace `"\n"` with
  `</P><P …>` plus an invisible `.`, to give empty lines height inside paragraphs; a `<T>` run
  does not need that.

**Fix:** `BezgelorProtocol.Notices.window_text/1` joins title, a blank line, the body lines, a
blank line and the link with `"\n"` (the client puts it inside its `<T>`; staff text cannot contain
`<`, `>` or `&`). Tests: `notices_test.exs` (protocol and world), `notice_packets_test.exs`
(oracle: a 15-line notice accepted whole, rejected when cut short), `notices_session_test.exs`.

**Open (client test):** whether `"\n\n"` shows an empty line or collapses to one break (either
reads well).

## 3. The sprint meter out of combat

`UI/SprintMeter/SprintMeter.lua`:

* `OnSprintEnergyUpdated(nRunCurr, nRunMax)` (the event `SprintEnergyUpdated`, fired by the
  client on a change of Stat 2, Endurance: 0x140429cb0) shows the bar with
  `SprintBG:Show(self.bIsMoveable or not bAtMaxSprint or self.bJustFilledSprint, …)`, where
  `bAtMaxSprint = nRunCurr == nRunMax or health == 0`. When the bar fills it flashes and hides
  0.4 s later (`timerSprintMeterGracePeriod`, `OnSprintMeterGracePeriod`).
* The dash pips follow the same rule (`DashBG`, Stat 9).
* `bIsMoveable` is the HUD edit mode.

So the bar is visible **only while Endurance is below its maximum**. Out of combat the sprint is
Sprint - Tier 2 (Spell4 80529, no cost; the client's sprint key, 0x1403980a0, picks it out of
combat in Run mode) and Sprint mode's free sprint costs nothing either; the game's own help text
410773 says "Outside of combat, you'll constantly sprint, without tiring". Endurance stays full,
so the bar stays hidden. In combat Sprint 1316 costs 25 Endurance every 0.25 s and stops its
regeneration: the bar appears, drains, refills (then 11.25 per second; 112.5 since PR 447, `Spell.Vital`, in and out of
combat) and hides again. Leaving combat with a partly drained bar shows it refilling out of
combat, then hiding. That is what the user saw; **retail behaved the same** (the rule is the
client's). The server already sends every Endurance change (ServerEntityStatUpdateFloat); there is
nothing else to send. No change.

## 4. Teleport arrival height at a Transmat Terminal

`BindPoint.arrival/1` (Recall, `!teleport transmat`, `!stuck`, the Holo-Crypt at a terminal, the
housing exit) put the player 3 units in front of the terminal **at the terminal's y**. The
terminal's position (NexusForever's world database spawn, entity type 19) is the foot of its
model; the terminal stands on a platform about a metre high, so the player arrived half inside it.

**The client does not lift a teleported player.** After a world load the client sends
ClientEnteredWorld from 0x1403e8000; that function ray-casts down to the ground and moves the
player onto it only when it has no world server connection (+0x7928 = 0, an offline mode). Online
the player stays at the y it was sent.

**The client tables have arrival spots.** BindPoint.tbl has only a faction and a name, and no table
references a terminal's place, but WorldLocation2 has a small row beside almost every terminal
(radius 1 to 2, 2 to 5 m away, **0.77 to 1.44 m above the terminal's foot, median 1.0**): 1731
beside Skywatch's (5774.64, -866.81, -2559.21; terminal 5777.53, -867.81, -2556.31), 1726 beside
Gallow's, 15408 beside Thayd's, 6307 beside Tremor Ridge's, and so on. Of the 44 located
terminals, 30 have such a row 1.5 to 7 m away, 5 have one only on the terminal itself (Illium,
Thermock Hold, Locus Dawn, Snowfade Grounds, Bloodfire Village), 9 have none (Palerock, Wigwalli
Village, Inception's Stand, Exile Base, Prosperity Junction, Outpost Dawn, Eldan Excavation Site,
Vigilant Incursion, The Final Stand). No table links a row to its terminal (searched every .tbl
for the row ids: only TargetGroup rows use 38292 and 38396), so the match is by place; the rows
were most likely the retail server's own recall destinations.

**Fix** (`BezgelorWorld.BindPoint.spot/3`, `arrival/1`): the row beside the terminal (radius at
most 3, 1.5 to 7 m away, 0.5 to 2 m above the terminal's foot, the one nearest 4 m) with its
facing (the terminal's when the row has none); with only a row on the terminal, 3 units in front
at that row's height plus 0.5; with neither, 3 units in front and 1.5 above the terminal's foot.
In the in-world teleport the entity command also sets the default state, with which the client
snaps a unit to the ground.

## Client test checklist (#390)

As Tester (Exile Warrior, level 3, Northern Wilds), GM commands on:

1. **Welcome window.** Log in: the Welcome window opens (as before). Close it.
   `!teleport transmat Skywatch` (or any terminal in the world you are in), then
   `!teleport coordinates <x> <y> <z>` a short hop away, then bind and Recall in the same world:
   each time a short loading screen, **no Welcome window**, and you can see who stands next to
   you. Then `!teleport transmat Thayd` (another world): a full load and **no** Welcome window
   (retail showed it at login only; now nothing reopens it). Recall to the house, enter a dungeon
   and leave it: no Welcome window and no "Episode Unlocked" popup; the quest log, inventory,
   money and ability bar are as before. Report: the loading screen not dropping, falling
   through the ground, standing somewhere other than the destination, other players not seeing you
   move, a creature list that is wrong after the hop.
2. **Broadcast line breaks.** Publish a window notice with a body of several lines in the portal
   (Admin, Notices), log in: the realm broadcast window shows the title, a blank line, each body
   line on its own line, a blank line and the link. Report whether the blank lines show.
3. **Sprint meter.** Out of combat, run with Shift and in Sprint mode: no Endurance bar (it stays
   full). Attack a creature, hold Shift: the bar appears and drains; let go: it refills and hides.
   Leave combat with a partly drained bar: it refills out of combat, then hides.
4. **Arrival height.** `!teleport transmat Skywatch`: you stand on the platform next to the
   terminal, not inside it. Also Recall to a bound terminal, `!stuck` near a terminal, and Wake at
   Holo-Crypt where the nearest is a terminal. Report any terminal where you land inside or high
   above something (name and `/loc`).
