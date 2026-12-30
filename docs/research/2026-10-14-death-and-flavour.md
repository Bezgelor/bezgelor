# Death and flavour: the death dialog, Holo-Crypts, death commentary, talking heads

Owner decision on GitHub #100 (2026-10-14): retail-like death with gentle numbers; the
retail-accurate rules are tracked by #346. Master plan section 0, row "Death and flavour".

## 1. What retail did

### The death dialog (client: `UI/Death/death.lua`, `GameLib.GetPlayerDeathState`)

The client's death state (decompiled `GetPlayerDeathState`, 0x14050e830) carries `bIsDead`,
`bHasCasterRezRequest`, `fDeathPenalty`, `fWakeHereCooldown`, `fForceRezTimer` (the three
timers are milliseconds from ServerResurrectionShow times 0.001), `monRezCost` (credits),
`monRezServiceTokenCost` (GameFormula 0x523 = 1315, dataint0 = 10) and the option flags
`bWakeHere`, `bWakeHereServiceToken`, `bHolocrypt`, `bExitInstance`, `bAcceptCasterRez`.
Death.lua shows:

* **the countdown** first: "this timer takes precedence over everything. if it has a count,
  the player can't do anything" (only the time is shown);
* **Wake Here** when `bWakeHere`; while `fWakeHereCooldown > 0` it is disabled and shows the time
  left; otherwise it is enabled if the player can pay `monRezCost` (string 135373 "You do not
  have enough money to resurrect here");
* **Wake Here for service tokens** only while Wake Here cools down;
* **Wake at Holo-Crypt** (string 134889; the button is `ResurrectDialog.Eldan`, string 135371:
  "You may wake at an Eldan Stone upon countdown conclusion");
* **Exit Instance**, with a confirmation dialog;
* **accept the caster's resurrection** when `bAcceptCasterRez and bHasCasterRezRequest`
  (event `CasterResurrectedPlayer`);
* **the auto-release** text while `fForceRezTimer > 0` ("the time before the player is forced to
  resurrect at the nearest holocrypt", LuaDoc).

Any button closes the dialog at once and sets `bIsDead` false locally (`OnResurrectHere`,
`OnResurrectEldan`, ...): a server that refuses a choice must send the dialog again.

Patch notes 09/29/2015 (Reloaded, the era of our client): "The cooldown for Wake Here
resurrection has changed. Free players may use Wake Here again after 1 hour, Signature players
may use it after 30 minutes." The death tutorial (Tutorial 289, TutorialPage 226, text 439062):
"You have died! If you are in the open world, you can either revive at a nearby holo-crypt or pay
a fine to revive here. But use instant resurrection wisely, as it has a long cooldown!"

### The server messages (client unpack functions)

| Message | Layout (client) | Built |
|---|---|---|
| ServerResurrectionShow 0x1B3 | ghost 32, rez cost 32, time until rez (countdown) 32, dead 1, flags 8, caster request 1, Wake Here cooldown 32, force-rez 32 (0x14008def0) | was built; now filled |
| ServerResurrectionUpdate 0x1AB | flags 8, caster request 1 (0x14008dfd0) | new |
| ServerResurrectRequest 0x15B | caster unit 32, spell 18, time 32, health and energy fractions, position (5 floats), cast on dead 1 (0x14008e090) | new |
| ServerResurrectionState 0x100 | forbidden 1, rez type 8 | was built |
| ClientResurrectAccept 0x15A | unit 32, rez type 32 | was built |
| ClientResurrectRequest 0xE4 | no fields: resurrect the current target | new handler |

ResurrectionType: WakeHere 0x01, Holocrypt 0x02, SpellCasterLocation 0x04, ExitInstance 0x20,
WakeHereServiceToken 0x40 (NexusForever, the client's RezType enum).

### Holo-Crypts

Retail Holo-Crypts stood in camps and towns and at instance checkpoints, and the server chose the
nearest one the player could use (patch notes 2014-07-31: "Exile Players who die near Darkbite in
the Verdant Vale will now wake at the Holocrypt in Camp Virdian rather than in Sylvan Glade";
2014-07-01: Datascape players "will now be able to unlock new holocrypts after defeating certain
mini-bosses"; 2014-07-31: "Upon entering Mordechai's terraformer room, players now unlock a
holocrypt just outside"). Searched and not found: a graveyard or resurrection table among the 384
client tables (BindPoint is the Transmat Terminals; WorldLocation2 rows have no kind; MapZonePOI and
MiniMapMarker have no Holo-Crypt entry); the Holo-Crypt structures are map props
(`Art/Prop/Constructed/RezStone/...`, `PRP_Holocrypt_000.m3`), not units. Found: 19 Creature2 rows
named "Holo-Crypt" (two spawned in Auroria in NexusForever's retail capture) and two Stormtalon's
Lair public event objectives that build or enable one at WorldLocation2 20740 ("Enable the
Invoker's Holocrypt", 4867).

### The death commentary

Three things, from the client data:

1. **The Holo-Crypt voice**: a client-side voice bank. The options window has "Enable Holo-Crypt
   Voices" (`sound.holoCryptVOEnable`); text 537262 is "[this event will play a random line from the
   Holo-Crypt bank]" and 739598 "[this event will play only music for the Holo-Crypt]". The server
   starts it (corrected 2026-12-29; this page first took it for the client's own doing): the empty
   server message 0x010D (handler 0x3c9970) takes GameFormula 1076 and plays random text line 28350,
   which is text 537262, or line 29141 with the option off. Its neighbor 0x00B7 (handler 0x3c9a70)
   does the same with GameFormula 1077 and line 28349, the bank for a Transmat Recall. NexusForever
   sends neither. **When retail sent them**: we have no packet log of them. Two recordings of the live
   game show four wakes at a Holo-Crypt, each chosen by the player and within the world they were in
   (youtube.com/watch?v=TWxGpl7EehQ, three from 1:24 on; youtube.com/watch?v=swK4CKh8wYY, one at
   23:28). Each has one line, up to about a quarter of a second after the health bar fills. That is
   read from picture and sound, not from packets. The auto-release, a wake in another world and
   everything about 0x00B7 are our reading: no recording we checked shows them. Here 0x010D goes once after a wake at a Holo-Crypt, chosen or by the
   auto-release, and 0x00B7 once after a Recall that changes the world, each behind
   ServerPlayerEnteredWorld (`BezgelorProtocol.ArrivalVoice`). Nothing goes for Wake Here, another
   player's resurrection, Exit Instance or any other teleport. A Recall within the same world has no
   line yet. The client plays a line at once (it checks only for the player's own unit), and covers that
   move with its own loading screen (0x083C), of at least a second. When that screen ends the client
   sends nothing: its world-ready flags stay set (0x1403e8000 returns before the ClientEnteredWorld it
   sends after a world change), and the code that ends the screen (0x1403f3790) sends no message.
2. **The Ultimate Protogames announcer**: LocalizedText 656103-656110, "Oh! Another one for the
   holo-crypt!", "Now THAT's gotta hurt - to death!", "Good thing that holo-crypt's warmed up!",
   "Hope their Protostar Life Re-Insurance policy is up to date!", "Don't worry, contestant - death
   does not have to be the end anymore!", "Tonight, on Ultimate Protogames: You're dead!
   Momentarily.", "That's going to leave a mark - on the arena floor!", "Protostar proudly
   presents: your temporary demise!". They sit among the show's other banks (656111-656118
   challenge start, 656119-656123 multiplier, 656124-656128 failure, 656129-656138 positive,
   656139-656148 negative outcome), duplicated at 736236-736347. No client table references them:
   the server's script sent them.
3. **The death tutorial** (Tutorial 289) explaining Holo-Crypts and Wake Here.

### The talking heads

The communicator window (`UI/CommDisplay`) shows a portrait (a Creature2's) beside a line of text.
Two server messages fill it:

* **ServerCommunicatorMessage** 0x757 (row 15 bits, CheckConditions 1 bit) plays a
  CommunicatorMessages row: text, speaker, delay, display time, layout, next row. Only rows with
  Flags & 1 are server-started; 2031 of 4105 rows are, 859 of them with no WorldZone.
* **ServerStoryTextCommunicator** 0x73A (a StoryMessage: text id 32, random line 32, actor count
  8 and actors; then creature 18, duration 32, placement 2, overlay 2, background 3; client
  0x1400811a0 and 0x140080f80) shows any LocalizedText line with a portrait.

Instance lines are server-started CommunicatorMessages rows in the instance's WorldZones, or spoken
by its Comm Call units ("[SK] Dorian Walker - Comm Calls", "Avra Darkos - Kel Voreth - Comm Call
NPC"), with prerequisite 18 (Dominion) or 19 (Exile) for faction lines. Phineas A. Rotostar
(68342, "[UPJ] Phineas A. Rotostar - w3173 Announcer") speaks Protogames Academy's 11 rows
(7438-7448, zone 4505); Phineas A. Rotostar (65788) Ultimate Protogames' (7327-7371, zone 4330).
The rows say what and where, never when: retail's scripts chose the moment.

## 2. What is built

### The death flow (`BezgelorWorld.Death`, `BezgelorWorld.Zone.DeathHooks`)

* Dying opens a death record and sends ServerResurrectionShow with the countdown, the Wake Here
  cost (open world) and cooldown, the auto-release time and the options; the Death tutorial
  follows.
* Options: the open world Wake Here + Holo-Crypt (+ the token while Wake Here cools down);
  dungeons, adventures, expeditions and raids Holo-Crypt + Exit Instance; battlegrounds unchanged.
* ClientResurrectAccept is checked (countdown, cooldown, money, offered) and paid for; a refusal
  sends the dialog again. Wake Here wakes at 50% and saves the cooldown
  (`characters.wake_here_ready_at`, migration 20261022090000) in the database, the zone and the
  connection's session. Holo-Crypt wakes at full health and teleports; Exit Instance wakes and runs
  `Instances.exit_instance/2` in the connection; an accepted resurrection wakes at the spell's
  fraction.
* ClientResurrectRequest casts the requester's class resurrection spell at its target; the spell's
  Resurrect effect (Spell4Effects type 0x10, new in `Spell.Caster`) sends ServerResurrectRequest
  and ServerResurrectionUpdate to the dead player.
* The auto-release timer wakes the player at a Holo-Crypt.
* `config :bezgelor_world, :death_penalty, :gentle | :retail`; the numbers and their basis are in
  `docs/design/designed-values.md`, "Death: the dialog, Holo-Crypts and two rule sets".

### Holo-Crypts (`BezgelorWorld.HoloCrypt`)

Open world: the nearest Holo-Crypt the player's side may use, a structure of the client's maps (since 2026-12-28,
`holo_crypts.json`) or a unit of the world's spawns; the Transmat Terminals only in a region without one. Instances: the
start, the Holo-Crypts an objective names once it succeeded, and the place of every defeated boss.
No place at all: the `!stuck` fallbacks (bind point, zone entry). **`!stuck` now uses
`HoloCrypt.open_world/1` as its first tier** (#100's comment).

### Talking heads (`BezgelorWorld.TalkingHeads`, `BezgelorWorld.Scripts.TalkingHeads`)

* Script action `{:talking_head, who, spec}`: a CommunicatorMessages row (faction lines filtered by
  the server; others sent with CheckConditions), a text line with a portrait
  (ServerStoryTextCommunicator), a random line of a bank, or a list.
* Data hook `talking_heads.json` (generated by `tools/talking_heads/build.py`, with provenance
  and the quoted line for every trigger): triggers `enter`, `zone`, `near`, `objective`
  (active/succeeded), `unit_death`, `player_death`, `event_finish` (with the medal). The registry
  binds one map script per world the data names, beside the world's own scripts.
* Wired: Protogames Academy (10 triggers, all its rows with text), Ultimate Protogames (24: every
  built room's intro and outro, the three medal finales, the death commentary), Ruins of Kel Voreth
  (12, both factions), Stormtalon's Lair (7), Skullcano (12).
* Redmoon Terror (6, by rule): 40 server-started CommunicatorMessages rows carry a prerequisite that
  needs a public event objective active (PrerequisiteType 118, Equal, value 1): 37 of Redmoon
  Terror (event 705) and 3 of Shade's Eve (597). `build.py` places a row when our event definition
  activates that objective (OR prerequisites at the first, AND at the last), sends only the head of
  a chain (8113's conversation, 8111/8112), and lists the rest with `--report`: rows already true
  when our event starts (Redmoon's bonus objectives, which retail opened room by room) and events we
  have not built. Placed: 8108 (Robomination, 4549), 8111 (Engineers, 4550), 8085/8113/8119
  (Mordechai, 4554), 8136 (deck turrets, 4555), 8152 (Star-Eater, 4556), 8153 (Laveka, 4621). The
  lead came from contributed instance scripts that send 8108 and 8083 by hand; the rows and their
  prerequisites are the client's.
* Not wired yet (rows found, moments not settled): Ultimate Protogames' Proto Plunge (7327/7328,
  room not built); Stormtalon's totems, plants and grenades lines (3730-3734, 6754/6759: no place or
  moment in the data); Skullcano 2520 and 2528; Genetic Archives (8 Dreadphage Ohmna lines: they
  need encounter-start hooks for raid bosses); Datascape (24), Crimelords of Whitevale (15), Siege
  of Tempest Refuge (11), Hycrest Insurrection (6), The Slaughterdome (4) and the expeditions; the
  open-world rows of 70 zones are quest and event lines, outside this work.

### Admin surface

* Portal: the character page's "Bind point" tab shows the Wake Here cooldown and the rules in
  force, and ends the cooldown (`characters.manage_bindpoint`, audit `character.wake_here_reset`).
* GM chat: `!death` (status), `!death kill`, `!death revive`, `!death cooldown`,
  `!death mode gentle|retail`.
* Telemetry: `[:bezgelor, :death, :died | :resurrected | :refused | :auto_release | :rez_offered |
  :mode]`, `[:bezgelor, :talking_head, :played]`; logs tagged `[Death]` and `[TalkingHeads]`.

## 3. Deviations from NexusForever

NexusForever's ResurrectionManager leaves the cost at 0 and the timer as a TODO, offers Wake Here in
every map (dungeons get only Exit Instance besides it), leaves Wake Here out of the flags while it
cools down, and gives the Esper and the Spellslinger the Medic's resurrection spell. Here: the
costs and timers of both rule sets; no Wake Here in instances; Wake Here kept in the flags while it
cools down (the client shows its timer); the Esper's 32935 and the Spellslinger's 39079 from the
client tables; Holo-Crypt and the countdown, which NexusForever does not have yet.

## 4. Tests

* `apps/bezgelor_protocol/test/client_oracle/resurrection_packets_test.exs`: the four messages
  through the client's parser (accepted whole, rejected cut short).
* `apps/bezgelor_world/test/death/death_zone_test.exs`: real zone instances, every packet
  oracle-checked: the gentle dialog and countdown; Wake Here paid, the cooldown and the token
  option; no money; the auto-release; retail cost and cooldown; an instance's Holo-Crypt and Exit
  Instance; a Medic's Resuscitate offered and accepted.
* `apps/bezgelor_world/test/death/talking_heads_zone_test.exs`: Kel Voreth's briefing to an Exile
  (and not the Dominion line), Phineas when Invulnotron falls, the Ultimate Protogames death
  commentary.
* `apps/bezgelor_world/test/death/death_rules_test.exs`: both rule sets, options, checks,
  Holo-Crypt places, trigger matching and the faction filter.
* `apps/bezgelor_world/test/e2e/death_session_test.exs`: a headless client dies, is refused during
  the countdown and without money, and wakes at a Holo-Crypt.
* Portal: `character_services_test.exs`, the Wake Here cooldown and its reset.

## 5. Open questions (for the client test)

1. Answered from the client's code (section 1, "The death commentary"): the client plays no Holo-Crypt
   voice line by itself; the server message 0x010D starts it. Open: is a line (0x00B7) heard behind
   the client's loading screen for a Recall within the same world?
2. Does the dialog count the countdown and the cooldown down by itself from ServerResurrectionShow
   (expected), and does Exit Instance show its confirmation?
3. How does a player start a resurrection on a dead friend in this client: the class spell on the
   action bar, or an interaction that sends ClientResurrectRequest? Both are handled.
4. Do the talking heads show the portrait and play their voice, and does the client honour the
   rows' own delay (an intro row has 5 s)?

## 6. Client test checklist

As the Exile Warrior "Tester" (level 3, Northern Wilds), with GM commands:

1. `!death`: three lines, "Death rules: gentle", Wake Here 30 copper, auto-release 10 min.
2. `!currency character add credits 1000`, then `!death kill`. The Death tutorial pops up (first
   time) and the dialog shows a 5 s countdown with no buttons.
3. After the countdown: "Wake Here" (30 copper) and "Wake at Holo-Crypt". Press Wake Here: you stand
   up where you died with half health; 30 copper are gone.
4. `!death kill` again: Wake Here shows a cooldown of about 2 minutes and is greyed out; a "Wake
   Here" service-token button may show beside it (10 tokens). Press "Wake at Holo-Crypt": full
   health, then a short load to the nearest Transmat Terminal of Northern Wilds. A Holo-Crypt voice
   line plays on arrival, once.
5. `!death kill`, wait 10 minutes without pressing anything (or skip): you are released to a
   Holo-Crypt automatically.
6. With a character that has fewer than 30 copper: Wake Here is greyed out (not enough money). If
   the client lets you press it anyway, the dialog comes back.
7. `!death mode retail`, `!death`: a 10 s countdown, 36 copper, a 1 h cooldown after use;
   `!death mode gentle` to go back. `!death cooldown` ends your cooldown.
8. Dungeon: `!teleport` into Protogames Academy (or queue it), `!death kill`: only "Wake at
   Holo-Crypt" and "Exit Instance". Holo-Crypt puts you at the start; Exit Instance asks for
   confirmation and takes you out.
9. Protogames Academy: kill Invulnotron (`!creature attack` helps): Phineas pops up in the
   communicator ("You turned him into scrap metal, but it's time to evacuate!").
10. Ruins of Kel Voreth as an Exile: on arrival Avra Darkos's briefing ("Gaze upon the grandeur of
    Kel Voreth"); a Dominion character gets Toric Antevian instead.
11. Ultimate Protogames: die (`!death kill`): the announcer comments ("Oh! Another one for the
    holo-crypt!" or another line of the bank).
12. With a second character (any class) near a dead first one: target the body and cast the class
    resurrection, or try the interaction (question 3). The dead one gets "Accept resurrection";
    accepting wakes it with a quarter of its health.
13. `!stuck` in the open world now says "the Holo-Crypt at <terminal>".
