# Admin commands

A server's administrators, often called game masters (GMs), have a set of chat commands for testing and
running the game: moving anywhere, granting experience, items, and currencies, starting events, resetting
instances and more. This page lists every one of them, taken from the server's code.

They are typed in the chat box like the player commands: `/c`, a space, then the command, for example
`/c tp next`. A chat line that starts with `!` works too (`!tp next`), and so does `/c !tp next`. The answer
appears in your own chat window as a System line.

Many of these commands come from [NexusForever](https://github.com/NexusForever/NexusForever)'s command set and
keep its names and forms; the sections below say which. The rest were added in Bezgelor for testing the systems
built here. The commands every player can use, such as `/c bug`, `/c stuck`, and `/c why`, are listed under
[Commands for everyone](#commands-for-everyone) and explained in the player guide,
[Typing commands](../../players/typing-commands.md).

## Which role runs which commands

"Look" means the forms that only show something, such as `/c title list`. A dash means none.

| Commands | Tester | Moderator | Game Master | Senior GM | Admin, Super Admin |
|---|---|---|---|---|---|
| [Teleport](#teleport) | All but `transmat` | - | All | All | All |
| [Bind point and recall](#bind-point-and-recall) | - | - | All | All | All |
| [Level, experience, and class resources](#level-experience-and-class-resources) | `level`, `xp` | - | All | All | All |
| [Death](#death) | `kill`, `revive` | Look | Look, `kill`, `revive`, `cooldown` | All | All |
| [Mounts](#mounts) | - | - | - | All | All |
| [Achievements, titles, and reputation](#achievements-titles-and-reputation) | - | Look | All | All | All |
| [Costumes, dyes, and pets](#costumes-dyes-and-pets) | - | Look | Look | All | All |
| [Tradeskills](#tradeskills) | - | Look | All but `satchel`, `vouchers` | All | All |
| [Items](#items-and-money) | All | - | - | All | All |
| [Credits and the bank](#items-and-money) | - | - | - | All | All |
| [Durability](#items-and-money) | - | - | All | All | All |
| [Quests](#quests) and [the test plan](#the-test-plan) | All | `quest list`, `quest info` | All | All | All |
| [Paths](#paths), [lore, maps, and tutorials](#lore-maps-and-tutorials) | - | Look | All | All | All |
| [Public events and holidays](#public-events-and-challenges) | - | Look | Look | All | All |
| [Challenges](#public-events-and-challenges) | - | Look | All | All | All |
| [Instances](#instances) | - | Look | All but `kill`, `boss` | All | All |
| [Group finder](#group-finder) | - | Look | All but `force`, `close` | All | All |
| [Housing](#housing) | - | Look | All | All | All |
| [Loot drops](#loot-drops) | `pinata kill` | Look | Look | All | All |
| [Account and store](#account-and-store) | `store coins` | Look | Look | All | All |
| [Guilds](#guilds) | - | Look | Look | All | All |
| [Scripts](#scripts), [scenes](#staged-scenes), [placing](#placing-units), and [creatures](#creatures) | - | `script list`, `script errors` | `script list`, `script errors` | All but `script reload` | All |
| [Connection round trips](#connection-round-trips) | - | All | All | All | All |
| [The event stream](#the-event-stream) | - | `events status` | `events status` | `events status` | All |

Admin and Super Admin run every command. Player, PTR Tester, Bot User, and Bot Companions run only the commands
for everyone. An account with several roles runs what any of them allows. [The roles](#the-roles) says what each
role is for.

## Testing quests

The **Tester** role is enough for everything in this section. Every command acts on your own character or
account, or on the creature you target. A Game Master can run the same commands except `/c item add`, `/c item fill`,
`/c item clear-filler`, `/c loot pinata kill`, and `/c store coins`, which need Senior GM or the Tester role as well.

### A quest from start to finish

The example is "Fragments of the Past", quest 5694: a Dominion quest in Eastern Deradune with three steps, for
level 6 and up. Use a Dominion character, and put your own quest's number or words from its title in place of 5694.

1. **Look it up.** `/c quest info 5694` shows its level, zone, and giver, and where you stand with it.
2. **Set it up.** `/c quest setup 5694 reset level prep go` forgets the quest, raises you to the level it needs, marks
   the quests before it as done, and takes you to its giver. Take the quest from the giver as a player would.
3. **Go to the next step.** `/c tp next 5694` takes you to the quest's next step. `/c tp next` alone follows the quest
   you are tracking. Play the step, then type it again.
4. **Test one step alone.** `/c quest step 5694 2` puts the quest at its third step (0 is the first) with the steps
   before it done.
5. **Skip the steps.** `/c quest complete 5694` finishes every objective. `/c tp next 5694` then takes you to whoever
   receives the quest, so you can test handing it in.
6. **Hand it in from where you are.** `/c quest finish 5694` hands it in with its rewards. If the quest offers a
   choice of reward, none is picked.
7. **Start again.** `/c quest reset 5694` takes the quest out of your log and history.

What else helps on the way:

* `/c character level 10` raises your level. It never lowers it.
* `/c item add <itemId>` puts an item in your bags, and `/c item fill` fills them, to test a quest with full bags.
* `/c death revive` revives you where you lie. You cannot teleport while dead.
* `/c loot pinata kill` kills the creature you target, for quests that count kills or need its loot.
* `/c quest add 5694` gives you the quest at once when its giver does not offer it, for example to a character of
  the other faction.

`/c tp` needs a word after it, as in `/c tp next`. For a Tester the bare form answers "You don't have permission to
use this command", because the role covers named forms only. The same goes for `/c quest`, `/c item`, and `/c death`
with nothing after them.

### Every command a Tester may run

| For | Commands |
|---|---|
| Quests | `/c quest info`, `/c quest list`, `/c quest setup`, `/c quest add`, `/c quest prep`, `/c quest step`, `/c quest complete`, `/c quest finish`, `/c quest reset` |
| The test plan | `/c test list`, `/c test setup`, `/c test report` |
| Getting there | `/c tp next`, `/c tp quest`, `/c tp npc`, `/c tp challenge`, `/c tp coordinates`, `/c tp location` |
| Your character | `/c character level`, `/c character xp`, `/c death revive`, `/c death kill` |
| Items | `/c item add`, `/c item fill`, `/c item clear-filler` |
| The creature you target | `/c loot pinata kill` |
| Your account | `/c store coins` (not on a production server) |

The sections below describe each one. The [Field Kit](/help/field-kit) add-on's Tester page runs many of them from a
window.

### Making everyone a tester on a test world

* `INSTANCE_DISPOSABLE=1` marks a server as a test world that can be wiped, and gives every account on it the Tester
  role. `INSTANCE_NAME=testing` gives everyone Tester as well. [Test world](../../design/test-world.md) has the rest
  of the setup.
* `INSTANCE_DEFAULT_ROLES` names the roles everyone has, separated by commas. It **replaces** the default, so name
  Tester too: `INSTANCE_DEFAULT_ROLES=tester,game_master`. With `game_master` alone, everyone loses the commands
  that only the Tester role gives them.
* A release refuses to start with tester or staff roles as defaults unless the server is a test world
  (`INSTANCE_DISPOSABLE=1`) or its `INSTANCE_NAME` is `testing` or `staging`.

## Roles and permissions

Each admin command needs a **permission**, and an account gets permissions from its **roles**. The tables below
give the permission of every command in their second column. The design is in
[Roles and permissions](../../design/roles-and-permissions.md); this section is what a server owner needs.

### Risk tiers

Every permission belongs to a part of the game (its **domain**: characters, quests, items, economy, world,
housing, guilds, social, mail, accounts, server, portal) and to one of six **risk tiers**:

| Tier | What it covers |
|---|---|
| `read` | Looking only: accounts, reports, logs, positions, and the commands that only show something (`/c quest list`, `/c death`) |
| `assist` | Helping a player without changing the game: teleporting, reviving, entering an instance, whispering, kicking |
| `character` | Changing one character: level, experience, quests, titles, reputation, paths, lore, mutes |
| `economy` | Creating value: currencies, items from nothing, mounts and costumes, the store, reward tracks |
| `world` | Changing everyone's world: public events, zone scripts, closing instances, loot pinatas, the death rules, guilds |
| `admin` | Accounts, bans, server settings, the event stream's debug recording |

### The roles

The server comes with ten roles. Each is a rule over the tiers and domains, so a permission added in a later
version reaches the right roles by itself.

| Role | Gets | In practice |
|---|---|---|
| **Player** | No staff permissions (only the Signature account features) | Every account has it |
| **Tester** | The tester tools (`tester.tools`): the forms in [Every command a Tester may run](#every-command-a-tester-may-run), and nothing else | Sets up and plays quests: takes, skips, and finishes them, teleports, raises their level, adds items, revives, and kills the creature they target. Not staff: no admin pages. Every account on a testing instance or a test world has it ([Server instances](../../design/instances.md)) |
| **PTR Tester** | Entry to the test world (`testing.enter`), nothing else | Lets an account select the test world in Change Realm on the live server and enter it, when the test world's realm row requires that permission; everyone else sees it listed but cannot enter ([Test world](../../design/test-world.md)). Not staff: no admin pages and no command on live. Super Admin holds `testing.enter` too; the other staff roles do not, so give staff who test this role as well |
| **Bot User** | Running bots of their own (`bots.run`), nothing else | Makes a key on the website and connects a bot program with it ([Bots](../../design/bot-link.md)). Not staff |
| **Bot Companions** | `bots.run` and `bots.companions` | For the account of the server's own bot program: its bots may also fill a player's group. Not staff |
| **Moderator** | `read` in every domain, and everything in the social domain | Looks at everything; mutes, kicks, bans, reads chat logs, sends announcements, handles bug reports, and player ideas. No commands but the ones that only show something |
| **Game Master** | `read`, `assist`, and `character` everywhere | Teleports, revives, raises levels, runs quests, grants titles and reputation. Has no command that grants currency or bag items or changes the world |
| **Senior GM** | The Game Master's tiers, `economy` and `world`, and erasing a player's chat log (`chat.delete_logs`) | Also grants currency, items, and mounts, runs the store, starts events, manages guilds, uses the script and loot test aids. Every command but `/c script reload` and `/c events debug` |
| **Admin** | Every tier | Every command, and everything on the website, including bans, accounts, and server settings, except managing roles and what is kept for Super Admin |
| **Super Admin** | Everything | Including giving, creating, and editing roles, a few dangerous switches (system mail to everyone, maintenance mode), settling a test plan case alone (`testing.decide`) and Grafana administration (`server.manage_monitoring`) |

The built-in roles cannot be deleted and their rules cannot be changed on the website: the server sets them at
every start.

Staff can change another staff account (ban it, delete it, reset its 2-Step Verification) only when they hold every
staff permission that account holds. A Moderator can ban players and other Moderators, but not an Admin; only a Super
Admin can change a Super Admin.

### Giving someone a role

* **Your first administrator** has to be made from the server's shell, because nobody can open the admin pages
  yet. Make the account on the website, then, in the shell `scripts/start.sh` opens:

  ```elixir
  BezgelorDb.Release.grant_role("you@example.com", "Super Admin")
  ```

  With a release, run the same function through the release's `eval` command:
  `bin/bezgelor eval 'BezgelorDb.Release.grant_role("you@example.com", "Super Admin")'`.
* **Anyone after that** can be given a role on the website by a Super Admin: Admin, Users, the account, then
  Manage Roles. The person must turn on 2-Step Verification (Settings) first: the website refuses any role with a
  staff permission to an account without it. You can also use `grant_role` as above, with `"Game Master"`,
  `"Senior GM"` or any other role's name.
* Permissions are looked up each time a command is typed, so a new role works at once, without logging out.
  Removing the role (the same dialog) takes the commands away just as quickly.
* The website's own admin pages (`/admin`) also need 2-Step Verification on the account, and each page needs its
  own permission (the menu shows only the pages you may open). The chat commands do not need 2-Step Verification.

### A role of your own

When none of the built-in roles fits, make one: Admin, Role Management, **Create Role**, then **Edit** on its
card. A new role starts with nothing. On the edit page:

1. Tick **risk tiers** to give them in every domain. Ticking `read` and `assist` makes a helper who can look at
   everything and teleport, revive, and whisper.
2. Tick **domains** to give every tier in them. Ticking `social` gives all of moderation.
3. Tick or untick **single permissions** in the list below. Ticking one the tiers and domains do not give includes
   it; unticking one they do give excludes it. The list shows which are included and excluded.

For example, an event host could have the tier `read`, the domain `world`, and `characters.teleport` included:
they can see everything, run public events and zone scripts and move around, but not change anyone's character or
create currency. Save, then give the role to people as above. Because the role is a rule, a new `world`
permission in a later version reaches the event host without anyone editing the role.

A role made before roles were rules keeps the list it had until someone edits it; the edit page then shows that
list as included permissions.

### The development switch

`config :bezgelor_world, gm_commands_for_all: true` makes every account on the server an administrator, whatever
its roles. `config/dev.exs` turns it on, so a server started with `scripts/start.sh` (the development setup) lets
anyone who logs in use every command on this page. Nothing in the production or runtime configuration sets it, so
a release has it off.

**Keep the switch off on any server other people play on.** With it on, every player can give themselves
items, money, and levels, switch the death rules for the whole server, close other people's instances and change
the store. If you run the development setup for friends, set `gm_commands_for_all: false` in `config/dev.exs`,
or run a release instead (see [Running your own server](README.md#development-or-a-release)).

**A release refuses to start with the switch on.** Outside the development and test setups the world server
checks the switch at boot and stops with an error that names `gm_commands_for_all` if it is true, so a public
server cannot be started with everyone an administrator by mistake. Remove the setting to fix it. For a private
test server where that is what you want, set the environment variable `BEZGELOR_ALLOW_GM_FOR_ALL=1`: the server
then starts and logs a warning at every boot. In the development setup it starts and logs one line saying that
everyone has admin commands.

### Commands for everyone

These need no permission. The first group is explained in [Typing commands](../../players/typing-commands.md), and each
of `bug`, `idea`, `remember`, `stuck`, `leave`, `why`, `known`, and `progress` explains itself when you add `help`.

| Command | Permission | What it does |
|---|---|---|
| `/c bug` | anyone | Report a problem |
| `/c idea` | anyone | Suggest something |
| `/c remember` | anyone | Tell the project what you remember of the original game |
| `/c stuck` | anyone | Move to a safe place when the scenery traps you |
| `/c where` | anyone | Your exact position, world, zone, and instance |
| `/c leave` | anyone | Leave the dungeon, adventure, or expedition you are in |
| `/c why` | anyone | What the game can see in your way; `/c why quest` explains your quest |
| `/c known` | anyone | The known problems in your quests. An account that may run `/c quest complete` also sees the workarounds |
| `/c progress` | anyone | How far along the place you are in is (also `/c guess` and `/c wip`) |
| `/c news` | anyone | Your reports that are fixed, and the latest release notes |
| `/c help` | anyone | A short list of commands |

These only show your own state, or stand in for a store purchase:

| Command | Permission | What it does |
|---|---|---|
| `/c bank` | anyone | Your bank: slots used, bag slots, the price of the next one |
| `/c bank buyslot` | anyone | Buy the next bank bag slot with credits |
| `/c durability` | anyone | Your equipment's durability and the repair cost |
| `/c bindpoint` | anyone | Your bind point and the recall cooldown |

### What is checked and recorded

Without the permission, an admin command answers "You don't have permission to use this command" and names the
permission it needs.

The client's own `/c` command (which sends the ClientCheat message) and a chat line starting with `!` run the
same code with the same check. **Every admin command, run or refused, is written to the audit log on the
website** (Admin, Audit Log; filter by `gm_command.*`): who typed it, the character, the whole command, the
permission it needs, and whether it ran. A command the Tester role allowed shows `tester.tools`. When an
account is refused the same command again within a minute, the refusals are counted in one entry. Moderators and
game masters can read the audit log. Commands let through only by the development switch are not written there.
The server's event stream also records each admin command as `gm.command`, with its first word only, never its
arguments, and whether it was allowed.

The permission each command needs is set in `apps/bezgelor_world/lib/bezgelor_world/command_permissions.ex`, and
the permissions themselves in `apps/bezgelor_db/lib/bezgelor_db/authorization/registry.ex`.

## How to read this page

`<id>` is a value you must give; `[something]` may be left out. Most ids are the client's own table ids
(a Creature2, Item2, or Spell4 id, a world id). The website's admin pages and the teleport shortcuts below help to
find them. `/c help` prints a shorter list in the game, and most commands answer with their usage when a word is wrong.

The commands act on your own character, in the zone you are in, unless the line says otherwise. A sub-command the
tables do not name needs the strongest permission of its command.

## Getting around

### Teleport

From NexusForever's teleport commands. `/c teleport` can also be typed `/c tp`, `/c tele`, or `/c port`.

| Command | Permission | What it does |
|---|---|---|
| `/c teleport coordinates <x> <y> <z> [worldId]` | `characters.teleport` | To a position, in your current world unless a world id is given |
| `/c teleport location <worldLocation2Id>` | `characters.teleport` | To a WorldLocation2 entry, facing the way it says |
| `/c teleport transmat` | `characters.teleport` | Lists the Transmat Terminals in your world that your faction may use (at most 20) |
| `/c teleport transmat <name>` | `characters.teleport` | To a Transmat Terminal's arrival spot, by name (exact, then the start of a name, then any part) |
| `/c tp npc <name or creature id>` | `characters.teleport` | To the nearest spawn of a creature, 2 units in front of it and facing it. Part of a name is enough (two letters or more) |
| `/c tp npc <number>` | `characters.teleport` | When several creatures matched, picks one from the numbered list (at most eight, kept for five minutes) |
| `/c tp quest <quest id or title words>` | `characters.teleport` | To the creature that gives the quest, or, for a quest no creature gives, to its first objective or the one who takes it back |
| `/c tp next` | `characters.teleport` | To the next step of your tracked quest (else your first active one): its map marker, else the nearest creature it asks for; a finished quest takes you to whoever receives it |
| `/c tp next <id or title>` | `characters.teleport` | The same for one quest you have, by its number or title words |
| `/c tp challenge <challenge id or title words>` | `characters.teleport` | To the challenge's map marker (else its start place), where its objects are; most challenges unlock when you enter their area and start from the challenge log. Several matches give a numbered list that `/c tp challenge <number>` picks from |

`/c tp` needs one of these words after it. You cannot teleport while dead or while another teleport is under way.

Example: `/c tp quest 5694` to reach a quest's giver, then `/c tp next` once you have taken it;
`/c tp challenge pilfering pearls` to reach the clams of that challenge.

NexusForever's `/c teleport name <zone>` is not ported; it answers with a pointer to `teleport location`.

### Bind point and recall

| Command | Permission | What it does |
|---|---|---|
| `/c bindpoint set <id>` | `characters.manage_bindpoint` | Bind to a BindPoint table row |
| `/c bindpoint clear` | `characters.manage_bindpoint` | Forget your bind point |
| `/c recall reset` | `characters.manage_bindpoint` | End the recall cooldown (relog to clear the client's own timer) |

## Character

### Level, experience, and class resources

From NexusForever's character commands.

| Command | Permission | What it does |
|---|---|---|
| `/c character xp <amount>` | `characters.modify_level` | Grant experience |
| `/c character level <level>` | `characters.modify_level` | Raise your level (2 to 50) by granting the experience it needs, so the normal level-up runs. It never lowers your level |
| `/c character resource <vital> <amount>` | `characters.set_resources` | Add to a class resource (negative takes away): 6 the class's own (Kinetic Energy, Psi Points, Volatility, Actuators), 8 Suit Power, 9 Spell Power, 15 Focus |
| `/c character effectivelevel <level>` | `characters.modify_level` | Scale yourself down to a level (rally and mentoring groundwork): base properties, equipment (item power level capped at it) and combat use it, and the client shows it (stat 11), until you leave the zone. 0, or your own level or above, ends it |
| `/c character stat <stat> <value>` | `characters.modify_level` | Send any integer stat (0 to 31) to your own unit, client only, to find out what the client reads it for |

### Death

| Command | Permission | What it does |
|---|---|---|
| `/c death` | `characters.view` | The death rules in force, your Wake Here cost and its cooldown, and a line when you are in god mode |
| `/c death status` | `characters.view` | The same |
| `/c death kill` | `characters.kill` | Die now, to try the death dialog |
| `/c death revive` | `characters.revive` | Wake up where you lie, at full health, free |
| `/c death cooldown` | `characters.revive` | End your Wake Here cooldown |
| `/c death god [on or off]` | `world.death_rules` | God mode for you, to test with: incoming damage (swings, spells, falls, scripted wipes) leaves your health as it is, until you log out or the server restarts; no argument toggles it, and `/c death status` says when it is on. `/c death kill` still kills |
| `/c death mode <gentle or retail>` | `world.death_rules` | Switch the whole server to the gentle or the retail death values, until it restarts |
| `/c death fall` | `world.death_rules` | Fall damage's mode on this server: `on` (the default: falls take health, a long one kills, and each is written to the server log; a tester who dies of a fall comes back with `/c death revive`), `log` (each fall is written to the server log with what it would cost, nothing is taken), or `off` |
| `/c death fall <off, log, or on>` | `world.death_rules` | Switch fall damage on this server until it restarts; `FALL_DAMAGE=off`, `log`, or `on` in the server's environment sets it at the start. A test world on its own node switches alone |

### Mounts

| Command | Permission | What it does |
|---|---|---|
| `/c mount unlock <spell4Id>` | `collections.grant_mounts` | Unlock a mount spell as its item would (for example 2823, the Equivar) |
| `/c mount summon <spell4Id>` | `collections.grant_mounts` | Cast a mount spell |
| `/c mount dismount` | `collections.grant_mounts` | Get off |

### Achievements, titles, and reputation

From NexusForever's achievement, title, and reputation commands.

| Command | Permission | What it does |
|---|---|---|
| `/c achievement grant <id>` | `collections.grant_achievements` | Complete an achievement |
| `/c achievement revoke <id>` | `collections.grant_achievements` | Take it away |
| `/c achievement progress <id> <n>` | `collections.grant_achievements` | Set an achievement's progress |
| `/c achievement info` | `characters.view` | Achievements complete, points, in progress |
| `/c achievement list` | `characters.view` | The same |
| `/c title add <id>` | `collections.grant_titles` | Grant a title |
| `/c title revoke <id>` | `collections.grant_titles` | Take it away |
| `/c title set <id>` | `collections.grant_titles` | Wear a title |
| `/c title clear` | `collections.grant_titles` | Wear none |
| `/c title all` | `collections.grant_titles` | Grant every title |
| `/c title none` | `collections.grant_titles` | Take every title away |
| `/c title list` | `characters.view` | Your titles (the first 40) and the one you wear |
| `/c reputation add <factionId> <amount>` | `characters.modify_reputation` | Add reputation with a faction, up to 32,000 |
| `/c reputation set <factionId> <amount>` | `characters.modify_reputation` | Set it; this may go above 32,000 |
| `/c reputation reset <factionId>` | `characters.modify_reputation` | Forget it |
| `/c reputation list` | `characters.view` | Your reputations and levels |

### Costumes, dyes, and pets

| Command | Permission | What it does |
|---|---|---|
| `/c costume unlock <itemId>` | `collections.grant_costumes` | Unlock an item's look for the wardrobe, free |
| `/c costume forget <itemId>` | `collections.grant_costumes` | Forget it |
| `/c costume list` | `characters.view` | Your costumes, the one you wear, and the number of unlocked looks |
| `/c costume wear <index or none>` | `collections.grant_costumes` | Wear a costume (no swap cooldown); relog to see the client follow |
| `/c costume clear` | `collections.grant_costumes` | Delete all your costumes |
| `/c dye unlock <entryId>` | `collections.grant_costumes` | Unlock a dye (a GenericUnlockEntry id) for the account |
| `/c dye unlock all` | `collections.grant_costumes` | Unlock every dye |
| `/c dye list` | `characters.view` | The dyes unlocked |
| `/c pet flair <petFlairId>` | `collections.grant_mounts` | Unlock a pet flair |
| `/c pet vanity <spell4Id>` | `collections.grant_mounts` | Unlock a vanity pet spell |
| `/c pet summon <creatureId>` | `collections.grant_mounts` | Summon a vanity pet creature |
| `/c pet dismiss` | `collections.grant_mounts` | Send it away |
| `/c pet list` | `characters.view` | Your vanity pets, flair, and known pet abilities |

### Tradeskills

| Command | Permission | What it does |
|---|---|---|
| `/c tradeskill` | `characters.view` | Your tradeskills, tiers, XP, and relearn cooldown |
| `/c tradeskill info` | `characters.view` | The same |
| `/c tradeskill learn <id> [dropId]` | `characters.manage_tradeskills` | Learn one as at a trainer, dropping another if given: 1 Weaponsmith, 12 Armorer, 13 Mining, 14 Outfitter, 15 Survivalist, 16 Technologist, 17 Architect, 18 Relic Hunter, 21 Tailor |
| `/c tradeskill xp <id> <xp>` | `characters.manage_tradeskills` | Set a tradeskill's XP (it becomes known and active) |
| `/c tradeskill schematic <id>` | `characters.manage_tradeskills` | Teach a schematic |
| `/c tradeskill satchel <itemId> <count>` | `economy.grant_items` | Put a material in the supply satchel |
| `/c tradeskill points <id> <n>` | `characters.manage_tradeskills` | Set a tradeskill's talent points |
| `/c tradeskill cooldown` | `characters.manage_tradeskills` | Clear the relearn cooldown |
| `/c tradeskill vouchers <n>` | `economy.grant_currency` | Give crafting vouchers (talent resets cost them) |
| `/c tradeskill salvage <itemId>` | `characters.manage_tradeskills` | Salvage one of that item from your bags |

## Items and money

`/c item add` and `/c currency character add` come from NexusForever's item and currency commands.

| Command | Permission | What it does |
|---|---|---|
| `/c item add <itemId> [quantity]` | `characters.modify_items` | Put items in your bags (1 if no quantity is given) |
| `/c item fill [free]` | `characters.modify_items` | Fill your bags with Failed Craft (item 81889), an item that does not stack, binds, expires, or starts a quest, leaving `free` bag slots empty (0 if left out). For testing full bags |
| `/c item clear-filler` | `characters.modify_items` | Take every Failed Craft out of your bags again, and nothing else |
| `/c currency character add credits <amount>` | `economy.grant_currency` | Add credits to your character, in copper |
| `/c currency character add coldcash <amount>` | `economy.grant_currency` | Add ColdCash to your character |
| `/c bank slots <0-8>` | `characters.manage_bank` | Set the number of bank bag slots bought |
| `/c bank give <itemId> [quantity]` | `characters.manage_bank` | Put items straight into your bank |
| `/c durability set <0-100>` | `characters.manage_durability` | Set the durability of everything you wear, in percent |
| `/c durability repair` | `characters.manage_durability` | Repair everything for free |

Account-wide currencies (Omnibits, NCoins, service tokens, and so on) are under
[Account and store](#account-and-store).

## Quests and paths

### Quests

For testing a quest without playing the ones before it; [Testing quests](#testing-quests) is a walk-through. Each
form takes a quest's number or words from its title; when several quests match you get a numbered list, and
`/c quest <form> <number>` picks one.

| Command | Permission | What it does |
|---|---|---|
| `/c quest add <id or title>` | `quests.modify` | Gives you the quest now, whatever its requirements, through the normal accept, and says what it skipped |
| `/c quest prep <id or title>` | `quests.modify` | Marks every earlier quest in its chain as done, and counts as heard the communicator calls those quests would have rung, so its giver offers it the normal way. Says who the giver is |
| `/c quest complete <id or title>` | `quests.modify` | Finishes all its objectives, ready to hand in |
| `/c quest finish <id or title>` | `quests.modify` | Hands it in with its rewards (finishing the objectives first if needed). A choice of reward is left unpicked |
| `/c quest reset <id or title>` | `quests.modify` | Takes it out of your quest log and history so it can be taken again |
| `/c quest step <id or title> <step>` | `quests.modify` | Puts the quest at that step (0 is the first): gives it if needed and marks the steps before it done, so you can test one step. A quest already past that step is taken out and given again |
| `/c quest list` | `characters.view` | Your active quests with their numbers and progress |
| `/c quest info <id or title>` | `characters.view` | Its title, level, the level it needs, its zone, who gives it, and where you stand with it |
| `/c quest setup <id or title> [reset] [level [n]] [prep\|add] [go\|next]` | `quests.modify` | Several of the above in the order a tester needs them: reset, raise your level (to `n`, or to the level the quest needs; never lowered), prep or add, then go to its giver (`go`) or its next step (`next`). Each step also needs its own command's permission (`characters.modify_level` for the level, `characters.teleport` for going), which the Tester role covers; a step that fails stops the rest |

`prep` also sends the earlier quests' accepted and completed events, so achievements that count quests count them.
After `prep` or `reset` the client's quest log may only catch up after you log out and back in.
With `/c tp quest` and `/c tp next` (above), testing a quest is `/c quest prep <id>`, `/c tp quest <id>`, take it,
then `/c tp next`, or in one line `/c quest setup <id> prep go`. The [Field Kit](/help/field-kit) add-on's tester page
runs the same steps from a window.

### The test plan

The active test plan on the server (`docs/design/field-kit-testing.md`): the cases a tester has not yet reported and
that are not yet settled, a case's setup lines, and a tester's result. The Field Kit's Testing tab runs the same
functions. The Tester role may use all three forms.

| Command | Permission | What it does |
|---|---|---|
| `/c test list` | `quests.modify` | The cases in your list, by priority, with each case's key, title, and state |
| `/c test setup <case> <step> <line>` | `quests.modify` | Runs one setup line of a case's step as if you had typed it, with that command's own permission and audit entry. Steps and lines count from 1 |
| `/c test report <case> pass\|fail\|comment [words]` | `quests.modify` | Records your result for the case, with a note of up to 500 characters. A fail files a bug report with your position, quest state, and build, and links it to the result |

A case of priority 1 to 3 is settled when two different testers give the same verdict, a case of priority 4 when one
tester reports; a verdict from an account holding `testing.decide` settles it alone.

### Paths

From NexusForever's path commands, with mission completion and the path mission test aids added.
`<path>` is soldier, settler, scientist, or explorer, or 0 to 3.

| Command | Permission | What it does |
|---|---|---|
| `/c path` | `characters.view` | Your path, its level, and missions |
| `/c path info` | `characters.view` | The same |
| `/c path xp <amount>` | `characters.manage_paths` | Grant path experience |
| `/c path mission complete <missionId>` | `characters.manage_paths` | Complete a path mission |
| `/c path mission reset <missionId>` | `characters.manage_paths` | Reset it; the client shows it after a relog or a zone change |
| `/c path holdout <missionId> [cancel]` | `characters.manage_paths` | Start a holdout here, or cancel it |
| `/c path scanbot` | `characters.manage_paths` | Ask for the scientist's scanbot |
| `/c path node <missionId> <index>` | `characters.manage_paths` | Report an explorer node as reached |
| `/c path activate <path>` | `characters.manage_paths` | Change your active path at once |
| `/c path unlock <path>` | `characters.manage_paths` | Unlock a path |

### Lore, maps, and tutorials

| Command | Permission | What it does |
|---|---|---|
| `/c datacube grant <id>` | `characters.modify_lore` | Grant a datacube |
| `/c datacube volume <id>` | `characters.modify_lore` | Grant a journal volume |
| `/c datacube revoke <id>` | `characters.modify_lore` | Take a datacube away |
| `/c datacube revokevolume <id>` | `characters.modify_lore` | Take a journal volume away |
| `/c datacube list` | `characters.view` | Your datacubes, tales, and journal volumes |
| `/c archive unlock <entryId>` | `characters.modify_lore` | Unlock a Galactic Archive entry |
| `/c archive revoke <articleId>` | `characters.modify_lore` | Take an archive article away |
| `/c archive list` | `characters.view` | Archive articles and entries unlocked |
| `/c map reveal [mapZoneId]` | `characters.modify_lore` | Reveal a zone map (the one you are on, if no id) |
| `/c map hide [mapZoneId]` | `characters.modify_lore` | Hide it again |
| `/c map hide all` | `characters.modify_lore` | Hide every zone map |
| `/c map info` | `characters.view` | How much of this zone map is revealed, and the maps explored |
| `/c tutorial send <id>` | `characters.modify_lore` | Show a tutorial |
| `/c tutorial reset [id]` | `characters.modify_lore` | Forget one tutorial, or all, so the server sends them again |
| `/c tutorial list` | `characters.view` | The tutorials sent |
| `/c zonecompletion` | `characters.view` | This zone's completion: datacubes, tales, journals, exploration |

## World and events

### Public events and challenges

| Command | Permission | What it does |
|---|---|---|
| `/c event list` | `server.view_logs` | Events defined here, running, and recently finished |
| `/c event start <id>` | `events.manage` | Start an event (the zone's own, or any of its world) |
| `/c event stop <id> [success, failure, or reset]` | `events.manage` | End it (failure if not said) |
| `/c event advance <id> <objective> [n]` | `events.manage` | Advance an objective by n (1 if not said), activating it |
| `/c event activate <id> <objective>` | `events.manage` | Activate an objective |
| `/c holiday` | `server.view_logs` | Every live event (holiday), whether it is on, and whether its schedule or a command decides |
| `/c holiday <id> on` | `events.manage` | Force it on until the server restarts |
| `/c holiday <id> off` | `events.manage` | Force it off until the server restarts |
| `/c holiday <id> auto` | `events.manage` | Give it back to its schedule |
| `/c challenge list` | `characters.view` | Your unlocked and active challenges |
| `/c challenge unlock <id>` | `characters.manage_challenges` | Unlock a challenge |
| `/c challenge start <id>` | `characters.manage_challenges` | Start it, without the area, start-location, or cooldown checks |
| `/c challenge abandon <id>` | `characters.manage_challenges` | Abandon it |
| `/c challenge cooldown <id>` | `characters.manage_challenges` | Clear its cooldown |
| `/c challenge advance <id> [n]` | `characters.manage_challenges` | Advance it by n (1 if not said) |

### Instances

| Command | Permission | What it does |
|---|---|---|
| `/c instance enter <worldId> [normal or veteran] [primeLevel]` | `instances.enter` | Into your group's (or your own) instance of an instanced world, at its entrance; normal difficulty and prime level 0 if not said. The limit on new instances does not apply |
| `/c instance join <worldId> <instanceId>` | `instances.enter` | Into a given running instance |
| `/c instance leave` | `instances.enter` | Out to your return location |
| `/c instance reset [all or worldId]` | `instances.reset_lockouts` | Reset your instances (as leader, your group's) that nobody is in, and clear your saves to those worlds, so the next enter makes a fresh instance. The answer says what was reset and what was in use |
| `/c instance kill` | `instances.close` | Reset the instance you are in by force: everyone inside goes to their return location |
| `/c instance boss <n> [worldId] [veteran]` | `instances.close` | A testing aid for any dungeon, adventure, expedition, or raid: opens a new instance of the world you are in (or of `worldId`) at its boss `n`, counted in the order of the instance's encounters. The bosses before it are left out, the instance's scripts and event count them as defeated (doors, objectives, the next rooms), and you stand where the boss does, so a boss that is there from the start fights at once. The instance of that world you were in is reset, and anyone else inside goes to their return location. In Protogames Academy you stand a little short of the boss's ready circle, and `/c script signal goto <n>` does the same in an instance nobody has started |
| `/c instance list` | `instances.view` | The running instances |
| `/c instance info` | `instances.view` | Where you are and your lockouts |

### Group finder

| Command | Permission | What it does |
|---|---|---|
| `/c matching status` | `server.view_logs` | Your queues, proposal, and match, and the queue totals |
| `/c matching maps [matchType]` | `server.view_logs` | The group finder's maps and whether each is available (at most 40; name a match type to see the rest) |
| `/c matching queue <mapId> [group] [solo]` | `matching.queue` | Queue for a map; `group` queues your whole group, `solo` makes an instant team of just you or your group |
| `/c matching random <matchType> [group] [veteran]` | `matching.queue` | The random queue of a match type (8 is expeditions) |
| `/c matching role <tank, healer, or dps> ...` | `matching.queue` | Answer a role check (one or more roles) |
| `/c matching accept` | `matching.queue` | Accept a match proposal |
| `/c matching decline` | `matching.queue` | Decline it |
| `/c matching leave` | `matching.queue` | Leave every queue |
| `/c matching exit` | `matching.queue` | Leave your match, as the client's Leave button does |
| `/c matching enter` | `matching.queue` | Teleport (back) into your match |
| `/c matching force <mapId> [fast] [name ...]` | `instances.close` | Start a match now for you, your group, and the named online characters (one-word names only); `fast` shortens the timers |
| `/c matching close` | `instances.close` | Close your match: everyone leaves |

Example: `/c matching force 27 fast Tester2` starts a one-against-one in Walatiki Temple. In a battleground the
players take the two sides in turn (you first, on Red), whatever their faction.

### Housing

From NexusForever's house commands (`teleport`, `decor add`, `decor lookup`), with more added.

| Command | Permission | What it does |
|---|---|---|
| `/c house` | `characters.teleport` | To your residence, made if you have none |
| `/c house home` | `characters.teleport` | The same |
| `/c house visit <name>` | `characters.teleport` | To a player's residence, whatever its privacy |
| `/c house leave` | `characters.teleport` | Out of housing, back where you came from |
| `/c house info` | `housing.view` | Your residence: id, name, privacy, decor, neighbors |
| `/c house decor add <decorInfoId> [count]` | `housing.manage` | Decor into your crate, 1 to 100 at a time (1 if not said) |
| `/c house decor lookup <text>` | `housing.view` | Decor ids by name (the first 15) |
| `/c house privacy <level>` | `housing.manage` | `public`, `neighbors`, `roommates`, or `private` |
| `/c house plug <plotIndex> <plugItemId> [facing]` | `housing.manage` | Place a plug in your residence, free (facing 0 to 3, 2 if not said) |
| `/c house unplug <plotIndex>` | `housing.manage` | Remove a plug |
| `/c house decay <plotIndex> [seconds]` | `housing.manage` | Make a plug's upkeep run out in that many seconds (now, if not said) |
| `/c house here` | `housing.view` | Your position and the plot anchors |
| `/c house wish` | `housing.manage` | Your character may make another wish at a Wishing Well today |
| `/c house neighbor <name> [roommate]` | `housing.manage` | Make someone your neighbor (or roommate) at once; `neighbour` works too |
| `/c house reset [keep]` | `housing.manage` | Reset your residence; `keep` puts the decor in the crate instead of deleting it |

`characters.teleport`, the permission of `/c house visit`, also lets an account visit any residence through the
game's own housing window, whatever its privacy.

### Loot drops

| Command | Permission | What it does |
|---|---|---|
| `/c loot pinatas` | `loot.view` | Whether drops appear on the ground as loot pinatas |
| `/c loot pinatas <on or off>` | `loot.manage` | Drop loot as pinatas, or hand it straight to the looters; realm-wide and kept across restarts |
| `/c loot pinata kill` | `loot.pinata` | Kill the creature you target with GM damage, so it drops its loot as on any kill. A creature that is invulnerable or evading is left alone. The Tester role covers this form |
| `/c loot pinata [copper]` | `loot.pinata` | A cash pinata (10 copper if not said, at most 10,000,000) at your feet, for you alone, sent as a kill's drop |
| `/c loot pinata <mode> [copper]` | `loot.pinata` | The same, narrowed down for a crash hunt: `nodisplay`, `unit`, `notify`, or `faction` |

## Account and store

`<currency>` is an account currency id or a name: credd, realmtransfer, characterrename, essence, mysticshiny,
omnibits, ncoins, loyalty (Cosmic Reward Points), servicetoken, protobucks, giantpoints, promotiontoken,
promissorynote, redessence, blueessence, greenessence, purpleessence.

| Command | Permission | What it does |
|---|---|---|
| `/c currency account add <currency> <amount> [character name]` | `economy.grant_currency` | Add an account currency to your account, or to the account of the named character, whose client is told at once; written to the audit log |
| `/c currency account remove <currency> <amount> [character name]` | `economy.grant_currency` | Take it away; audited |
| `/c currency account set <currency> <amount> [character name]` | `economy.grant_currency` | Set it; audited |
| `/c account currency list` | `users.view` | Your account's currency balances |
| `/c account currency add <currency> <amount>` | `economy.grant_currency` | Add to your own account |
| `/c account currency remove <currency> <amount>` | `economy.grant_currency` | Take away from it |
| `/c account currency set <currency> <amount>` | `economy.grant_currency` | Set it |
| `/c account item list` | `users.view` | Your account inventory and pending items |
| `/c account item add <accountItemId> [pending]` | `economy.grant_items` | Grant an account item, or put it in the pending list |
| `/c account item remove <inventoryId>` | `economy.grant_items` | Take an item out of your account inventory; `/c account item list` shows the inventory ids |
| `/c account entitlement list` | `users.view` | Your account and character entitlements |
| `/c account entitlement add <id> <n>` | `accounts.grant_entitlements` | Add to an entitlement |
| `/c account entitlement set <id> <n>` | `accounts.grant_entitlements` | Set it |
| `/c store mode` | `store.view` | The store's mode and the number of offers on sale |
| `/c store mode <paid or free>` | `store.manage` | Charge for offers, or show every price as 0, until the server restarts (`STOREFRONT_MODE` keeps it) |
| `/c store list [text]` | `store.view` | Offers, filtered by name (the first 15) |
| `/c store info <offerId>` | `store.view` | An offer's kind, category, prices, and sales |
| `/c store on <offerId>` | `store.manage` | Put an offer on sale |
| `/c store off <offerId>` | `store.manage` | Take it off sale |
| `/c store price <offerId> <premium> [omnibits]` | `store.manage` | Change an offer's prices |
| `/c store reset <offerId>` | `store.manage` | Back to the catalog's own settings |
| `/c store buy <offerId> [premium or omnibits]` | `store.manage` | Buy it, with the premium currency (if not said) or Omnibits |
| `/c store coins [amount]` | `economy.grant_currency` | Add Protobucks, the store's premium currency, to your own account: 10,000,000 if not said, which is also the most at a time. It answers only on a server that is not production (one with an `INSTANCE_NAME` other than `production`, or a development server). The Tester role covers this form |
| `/c rewardtrack list` | `store.view` | Cosmic Reward Points and the reward tracks |
| `/c rewardtrack points <trackId> <n>` | `economy.grant_rewards` | Add points to a track. Cosmic Rewards follow an account currency instead: `/c currency account add loyalty <n>` |
| `/c rewardtrack reset <trackId>` | `economy.grant_rewards` | Forget a track's progress (log in again to see it) |
| `/c dailylogin` | `store.view` | Login days, streak, and rewards waiting |
| `/c dailylogin set <days>` | `economy.grant_rewards` | Set the login days, none claimed |
| `/c dailylogin claim` | `economy.grant_rewards` | Claim the waiting rewards |
| `/c dailylogin reset` | `economy.grant_rewards` | Forget it; the next world entry counts day 1 |

In the store's paid mode (the default), the premium currencies exist only through these grants and the
website's admin pages: there is no payment.

## Social

### Guilds

These skip the registrar's level, fee, and travel, and fill what the game would take hours to earn. "Your guild"
is the guild you belong to, or else your first circle.

| Command | Permission | What it does |
|---|---|---|
| `/c guild` | `guilds.view` | The guilds and circles you are in |
| `/c guild create <name>` | `guilds.manage` | Make a guild, with no level, fee, or registrar |
| `/c guild circle <name>` | `guilds.manage` | Make a circle |
| `/c guild influence <n>` | `guilds.manage_bank` | Add influence to your guild (negative takes away) |
| `/c guild money <n>` | `guilds.manage_bank` | Add credits, in copper, to your guild's bank (negative takes away) |
| `/c guild give <tab> <itemId> [n]` | `guilds.manage_bank` | Put items (1 if not said) in a tab (1 to 5) of your guild's bank |
| `/c guild perk <perkId>` | `guilds.manage_bank` | Unlock a perk for free |
| `/c guild forcerename` | `guilds.manage` | Flag your guild, so its leader is asked for a new name |
| `/c guild disband` | `guilds.manage` | Dissolve your guild |
| `/c guild leader <name>` | `guilds.manage` | Make an online member the leader (one-word names only) |

## Debugging

### Connection round trips

| Command | Permission | What it does |
|---|---|---|
| `/c latency` | `server.view_metrics` | Every player connection that has reported network statistics, one line each: character name, sample count, and the p50, p95, and maximum round trip in milliseconds, worst p95 first (at most 40 lines, then how many are left). Records are kept per character session: a line is logged at logout and one row is written to `connection_latency` with the player's network prefix, never the address. Nothing in the game reads it |

### Scripts

From NexusForever's script commands (`reload`), with testing aids added.

| Command | Permission | What it does |
|---|---|---|
| `/c script list` | `server.view_logs` | The scripts loaded in your zone instance |
| `/c script errors` | `server.view_logs` | Its three latest script errors |
| `/c script reload` | `server.reload_data` | For the whole server: loads the script modules whose compiled file changed on disk, reads the encounter data again, and tells every running zone. Zones load new scripts, drop removed ones, and turn scripts stopped by errors back on. Running instances keep their state, except a holdout in progress, which ends. The answer names a module that was skipped, for example because it was in use |
| `/c script signal <name> [boss]` | `world.scripts` | Send a signal to your zone's map scripts; world bosses answer `summon`, `spawn_now`, and `despawn` (`boss` picks one where a world has several, otherwise the nearest hears it) |
| `/c script cinematic <name>` | `world.scripts` | Play a cinematic to yourself. The names: `northern_wilds`, `everstar`, `crimson`, `crimson_shield`, `crimson_invasion`, `crimson_annihilator`, `levian`, `levian_starcomm`, `levian_elder_cube`, `levian_escape`, `infestation_arrival`, `infestation_departure`, `widowmaker_escape`, `azrion_escape`, `big_baby`, `x_periment`, `m13_arrival`, `m13_departure`, and `tutorial` |
| `/c script damage <percent>` | `world.scripts` | Your target loses that share of its maximum health (up to 100), dealt by you |
| `/c script interrupt` | `world.scripts` | Your target's cast stops as if an interrupt got through its armor (a Moment of Opportunity, and a boss script hears it: a shield breaks) |
| `/c script aura <spell4Id>` | `world.scripts` | Put a spell's aura on yourself, as a script does, to try a scene's buff before writing it into a stage |
| `/c script aura off <spell4Id>` | `world.scripts` | Take it off |
| `/c script where` | `world.scripts` | Your position as the server has it, with the world and instance |
| `/c script mark [label]` | `world.scripts` | Note where you stand and how you face in this world's list of marks. Without a label the mark gets a number |
| `/c script marks` | `world.scripts` | This world's marks |
| `/c script marks show [creatureId]` | `world.scripts` | Stand a creature on each mark, facing as marked: the kind of your target, or the one named |
| `/c script marks hide` | `world.scripts` | Take those creatures away |
| `/c script mark clear` | `world.scripts` | Empty the list of marks |

The marks are kept in a file on the server, one for each world, in `.tmp/places` of the folder the server runs from
if it has a `.tmp` folder, otherwise in the system's temporary directory.

### Placing units

For finding where a console, a button, or a prop belongs. Each command moves your target, or the unit you picked.
A placing lasts as long as the unit. It is also written to a file for the instance data, next to the marks.

| Command | Permission | What it does |
|---|---|---|
| `/c place show` | `world.scripts` | The unit's id, position, and heading |
| `/c place here` | `world.scripts` | Put it where you stand, facing as you face |
| `/c place set <x> <y> <z> [yaw]` | `world.scripts` | Put it at a position; yaw in degrees |
| `/c place nudge <axis> <by>` | `world.scripts` | Move it along `x`, `y`, or `z` in meters, or turn it by `yaw`, `pitch`, or `roll` in degrees. It keeps its tilt when moved again |
| `/c place state <n>` | `world.scripts` | Show everyone nearby its stand state n (0 to 255), to see which look a number gives. This is not written to the file |
| `/c place near [meters]` | `world.scripts` | The creatures around you with their unit ids, nearest first (30 meters if not said, at most 40 creatures) |
| `/c place pick <unit>` | `world.scripts` | Place that unit instead of your target, for a unit that cannot be selected |
| `/c place pick` | `world.scripts` | Go back to placing your target |
| `/c place list` | `world.scripts` | What was placed in this world |
| `/c place forget` | `world.scripts` | Empty that list; the units stay where they are |

### Staged scenes

Plays and changes a staged scene of your zone while you watch it. Only a zone whose script stages a scene answers
(Protogames Academy); elsewhere the command is only repeated back to you. While a scene plays for real in a run, it
cannot be changed.

A unit of the scene is `u0`, `u1`, and so on, `p` is the players, and times are in milliseconds. A `<path>` is one of
`u<N>.key<I>.at`, `.x`, `.y`, `.z`, `.lx`, `.ly` or `.lz` (a key's time, position, and the point it looks at),
`u<N>.ev<J>` or `p.ev<J>` (an event's time), the same with `.spell` (its spell), `end_ms`, and `mark_ms`. An
`<effect>` is a Spell4 id, `v<id>` for a visual effect, `m<id>` or `a<id>` for a unit's animation or stand state, or
for the players `e<id>` for a full-screen effect, `f0` to fade to black and `f1` to fade back in.

| Command | Permission | What it does |
|---|---|---|
| `/c scene list` | `world.scripts` | The zone's scenes and the one at hand |
| `/c scene use <name>` | `world.scripts` | Take another scene in hand |
| `/c scene show` | `world.scripts` | The scene's units, keys and events, and the time it is at |
| `/c scene play [ms]` | `world.scripts` | Play from there, or from where it is |
| `/c scene pause` | `world.scripts` | Pause it |
| `/c scene seek <ms>` | `world.scripts` | Go to a time and stay there |
| `/c scene step <ms>` | `world.scripts` | Go forward, or back with a negative number |
| `/c scene rate <x>` | `world.scripts` | Play faster or slower (1 is normal) |
| `/c scene stop` | `world.scripts` | Stop, and take the scene's units away |
| `/c scene set <path> <value>` | `world.scripts` | Set a value |
| `/c scene nudge <path> <delta>` | `world.scripts` | Add to a value |
| `/c scene here <key> <pos or look>` | `world.scripts` | Set a key's position, or the point it looks at, to where you stand (`u1.key2`) |
| `/c scene shift <from> <to> <delta> [who]` | `world.scripts` | Move every key and event between two times; `who` limits it, for example `u1,p,end` |
| `/c scene addkey <unit> <ms>` | `world.scripts` | Add a key to a unit |
| `/c scene delkey <key>` | `world.scripts` | Delete a key |
| `/c scene ahead <key> [on or off]` | `world.scripts` | Make a unit face the way it travels from that key; with no word, switches it |
| `/c scene addev <unit or p> <ms> <effect>` | `world.scripts` | Add an event |
| `/c scene delev <event>` | `world.scripts` | Delete an event (`u1.ev0`) |
| `/c scene try <unit or p> <effect>` | `world.scripts` | Show an effect now, without adding it |
| `/c scene clear [spell4Id]` | `world.scripts` | Take the scene's effects, or one spell, off the players |
| `/c scene reset` | `world.scripts` | Back to the scene as the data has it |
| `/c scene dump` | `world.scripts` | Write the scene to a file on the server; the answer names it |

Changes last until `reset` or until the instance ends. Nothing is written to the game data.

### Creatures

| Command | Permission | What it does |
|---|---|---|
| `/c creature attack <spell4Id>` | `world.creatures` | Your target attacks with this spell from now on; 0 gives it back its own |
| `/c creature turn [sweep or snap]` | `world.creatures` | How creatures turn to the player they fight on this server, until it restarts: `snap` at once (the default), `sweep` through the headings between over half a second (`CREATURE_TURN` sets it at the start); with no word, shows it |
| `/c creature tether` | `world.creatures` | Explains how a creature's tether works here: it places an anchor object that holds the player, who can destroy it |
| `/c creature tether beam [spell4Id or off]` | `world.creatures` | The spell that draws the line between a tether's anchor and the held player, on this server until it restarts, from the next tether; with no word, shows it |
| `/c creature index status` | `world.creatures` | The index the server can use to find the creatures near a point: whether it is on, whether it is checked, and the checks and mismatches since the server started |
| `/c creature index <on or off>` | `world.creatures` | Answer from the index, or by looking at every creature (the default), on this server until it restarts. `CREATURE_INDEX` sets it at the start |
| `/c creature index check <n or off>` | `world.creatures` | Compare one search in n with the full search, and log and count a difference; `off` stops. `CREATURE_INDEX_CHECK_EVERY` sets it at the start |

### The event stream

The server's event stream can record a fuller "debug" level of detail for chosen characters for a while.

| Command | Permission | What it does |
|---|---|---|
| `/c events debug on [hours]` | `stream.debug` | Record yourself (24 hours if not said) |
| `/c events debug off` | `stream.debug` | Stop |
| `/c events debug <name> <on or off> [hours]` | `stream.debug` | Record another character (one-word names only), or stop |
| `/c events debug global <on or off> [hours]` | `stream.debug` | Record everyone, or stop |
| `/c events status` | `stream.view` | What is being recorded, and the stream's counts |

Each switch is written to the audit log, as the same switch on the website is.
