# Slash commands with the stock client: `/c`

Players typed Bezgelor's commands with `!` (`!stuck`, `!bug`, `!teleport ...`). Pressing `!`
(Shift+1) while the chat box is closed fires action bar slot 1 instead of starting a message;
pressing `/` opens the chat box. The question was how close a `/` form can get with the stock
client, which we cannot change (no addons, no client patches).

**Result:** the client has a built-in `/c` command that sends its text to the server as
ClientCheat. Players now type `/c stuck`, `/c bug`, `/c teleport transmat Thayd`. `!` in chat
still works. Everything below was read from the client (decompiled `WildStar64.exe`, addresses
are VAs) and the client's stock UI Lua.

## What the chat box does with a line

`OnChatInputReturn` in the stock `ChatLog.lua` (line 1519 onwards) splits the typed text with `ChatSystemLib.SplitInput`. If the line starts
with a command that is not a chat channel, and the split says it is a valid command, the handler
passes the whole line to `ChatSystemLib.Command`. If it is not valid, it prints "unknown
command" locally and sends nothing. Anything else is sent to the current (or named) channel,
after a check that some chat window shows that channel.

`ChatSystemLib.SplitInput` (binding `0x140730dc0`, name table at `0x140b74740`):

1. splits `/word rest` into command and message (`0x14018fbd0`);
2. looks `word` up in the chat manager's command map (`DAT_140c658a0`, hash at +0x20, compare
   at +0x30). A hit is a **chat channel**: `channelCommand` is that channel, `bValidCommand` true;
3. otherwise `channelCommand` is the Command channel (type 1) and `bValidCommand` is whether
   `word` is a **console command** (`0x1400ec6c0`: the registry map at +0xe10) or a Lua slash
   command an addon registered (`0x1400ec7d0`).

So there are exactly three ways a `/word` gets anywhere: a chat channel's command, a console
command, or an addon's `Apollo.RegisterSlashCommand` (which runs Lua locally and sends nothing).
Anything else is "Unknown command" (`ChatLog_UnknownCommand`), never sent. This confirms the
starting observation.

## 1. Where the slash commands come from

* **Chat channels.** `0x140407e40` registers, for every channel the client creates, its
  command (+0x80), abbreviation (+0xa0), two universal commands (+0x38, +0x58) and two
  alternates, both in the command map and as console commands (`0x1400ec4b0`, handler
  `0x140405e70`, which calls the channel's send `0x140401e40`). The strings come from
  **ChatChannel.tbl** (`localizedTextIdCommand`, `...Abbreviation`, `universalCommand00/01`,
  `localizedTextIdAlternate00/01`) through the channel constructor `0x140401690`: `/say /s`,
  `/party /p`, `/zone /z`, `/trade /tr`, `/guild /g`, `/nexus /n /a`, `/instance /i`, ...
  Lua `GetCommand` (`0x1406919c0`) returns +0x80 and `GetAbbreviation` (`0x140691a70`) +0xa0.
* **Console commands** registered in code: `/c` and `/cc` (below), `eval`, `str`, `strq`
  (`0x14063b77d`.. `0x14063b7c5`), plus localised commands (friends, groups, emotes) registered
  by id. A console command the registry does not know becomes the Lua event
  `SlashCmd_<word>` (`0x14011b780`), which is how addons' slash commands run.
* **Stock addon commands** (`Apollo.RegisterSlashCommand`): `/stuck` (the recall window,
  `Stuck.lua`), `/camp`, `/readycheck`, `/focus`, `/macros`, `/reloadui`, `/keybind`,
  `/salvageall`, `/contracts`, `/tutorials`, ... All local Lua.

**Server-driven:** only the chat channels. The server cannot add a console command or an addon
command; it can only make the client create a channel (ServerChatJoin).

## 2. A custom chat channel as a command carrier

ServerChatJoin (`0x01BC`, unpack `0x140086ee0`: type 14, chat id 64, name, then three uint32 at
+0x18, +0x1c, +0x20) is handled by `0x1404039f0`:

* a channel the client does not know is created only if its ChatChannel.tbl flags have 0x80
  (server-side: Zone, Trade, Nexus, Custom...);
* for Custom (type 18) the packet's name becomes the channel name and the uint32 at +0x1c is
  the member flags (Lua `IsOwner` reads bit 0, `IsModerator` bit 1: `0x140691d10`, `0x140691d90`);
* the channel gets its command from `0x140407990(manager, channel, name, order)` with the
  **order** (+0x20). For Society (17) and Custom (18) the table's command is a pattern:
  `c$1c` and `$1c`, where `$1c` is a number. `0x140407990` tries `order` first, then 1..99,
  and `0x140407600` keeps the first number whose formatted strings are not already console
  commands. Custom has no abbreviation.

So a channel the server puts the player in is spoken to as **`/<number>`**, for example `/7`
(the order we send, if free). Its name is free (`/7` would show "[Bezgelor]"), but its command
is never a word such as `/b` or `/bz`. Text typed as `/7 teleport transmat Thayd` would arrive
as ClientChat on channel 18 with that chat id, *if* the channel is "viewed" in a chat window:
`OnChatJoin` (`ChatLog.lua` 953) adds a newly joined channel to every non-combat window unless
the player's saved layout says otherwise, and `VerifyChannelVisibility` (line 1582) refuses to
send to a channel no window shows ("Message not sent: you are not viewing ..."). It also prints
"You joined channel ..." at every login and shows up in the channel lists. Workable, but worse
than the next option, so it was not built.

## 3. A built-in command that forwards free text: `/c`

On entering the world the client runs `0x14053b4a0`, which registers two console commands:

It registers the names `c` and `cc` in the console command registry (`0x1400ec4b0`), both with the
same handler (`0x14063fb10`).

The handler takes the text after the command from its argument block and sends it to the server in a
ClientCheat message (opcode `0x3e0`, through the send function `0x1403f4900`).

ClientCheat (`0x03E0`) is one wide string (size `0x14007ae30`, pack `0x14007ae80` jumping to the
shared wide-string writer `0x140336040`). Because `c` is in the console registry,
`SplitInput` reports `bValidCommand` true and `OnChatInputReturn` calls
`ChatSystemLib.Command(strText)` (`0x140731240` -> `0x14011b780`), which strips the `/`, finds
`c` and calls the handler with `teleport transmat Thayd`. No gate (cheat flag, GM account) was
found on this path. No channel or addon uses `c` (Society commands are `c1`...). NexusForever
handles ClientCheat by passing the text to its command manager, the same path as its chat
commands.

**Other languages (#2330).** `SplitInput` looks in the chat channels before the console commands (step 2 above), and
the channels' words are localized. A French player reports that `/c` is the shout there; the French text file has
not been read. `/cc` has the same handler and sends the same message, so it is the way in where `c` is taken,
unless a language uses `cc` for a channel as well (no English channel does; not read for the others).

## 4. Typing `!`

Nothing in the stock UI puts `!` into a closed chat box; the default input maps
(`InputMap_Default1.xml`) bind number keys with modifiers to action bar slots. Enter first, then
`!stuck`, works and keeps working. `/` opens the chat box. Not pursued further.

## What was built

* `BezgelorProtocol.Packets.World.Chat.ClientCheat` (reader) and
  `BezgelorWorld.Handler.ClientCheatHandler`, registered for `:client_cheat`. It trims the
  text, drops a leading `!` or `/` (`/c !stuck` works), and runs it through
  `ClientChatHandler.run_command/3`, the same dispatch, permissions and System-channel replies
  as `!` in chat. No ServerChatAccept (ClientCheat has no message id). `/c` on its own lists the
  player commands.
* `gm.command` events carry `via` (`chat` or `slash`); telemetry
  `[:bezgelor, :chat_command, :run]` with `via` and `player_command`; `[Commands]` debug log.
* Every reply, usage line and help text now names the `/c` form (`/c stuck cancel`,
  `Usage: /c teleport ...`). `!` keeps working.
* Player docs: a new guide `docs/players/typing-commands.md` (Help page `typing-commands`),
  and every guide uses `/c`. The seeded bug reminder notice says `/c bug` (migration
  `20261023090000_notice_slash_commands.exs`, only if its text is still the seeded one; version
  bumped).

Tests: `client_cheat_test.exs` (protocol: the client's layout, short and long lengths, cut
short), `travel/teleport_test.exs` (`/c teleport transmat Thayd` lands in Thayd; `!`, `/`,
empty), `e2e/player_commands_session_test.exs` (a headless client sends ClientCheat over the
real protocol: `/c progress`, `/c`, `/c !stuck help`, `/c teleport transmat Thayd` with
ServerChangeWorld and the map entry, every server packet through the client oracle). No new
server packets.

## Client test checklist

As Exile Warrior "Tester", level 3, Northern Wilds:

1. With the chat box closed, press `/`. Note whether the box opens with `/` already typed.
2. Type `/c stuck help` (or `c stuck help` if the `/` is already there), Enter: the stuck help
   lines appear; no "Unknown command"; nothing appears for other players.
3. `/c` alone: the line listing `/c bug, /c stuck, /c why, /c progress, /c remember`.
4. `/c progress`: the zone line, ending with "Remember something different? /c remember ...".
5. `/c teleport transmat Thayd`: loading screen, arrive in Thayd at the terminal.
6. `/cc stuck help`: the same as `/c stuck help`.
7. `/C stuck help` (capital C): note whether it works (the registry compare may be
   case-sensitive).
8. `/c !why` and `!why` (Enter first): both answer.
9. `/stuck` (no `c`): the client's own recall window opens, as before.
10. Character select / login: the reminder reads "Found a bug? Type /c bug in chat".
