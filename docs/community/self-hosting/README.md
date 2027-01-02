# Running your own server

Bezgelor is free software (GNU AGPL v3), and anyone can run a copy: for themselves, for friends on a home
network, or as a public server. This page is the shortest path from a fresh copy of the code to logging in with
the game client and making yourself an administrator. [Admin commands](admin-commands.md), the next page, lists
everything an administrator can type in the game.

Before you start, see [Where we stand](../status.md), which lists what works today, zone by zone, and the
[roadmap](../roadmap.md), which says how well each part of the game is tested.

The steps below come from the repository's own [README](../../../README.md), [AGENTS.md](../../../AGENTS.md)
and the [deployment notes](../../deploy/README.md), which have more detail.

## What you need

* **Your own WildStar client**, the final live build (16042). Bezgelor ships no client files and no game data.
* **Erlang 28 and Elixir 1.19.** The exact versions are pinned in `mise.toml`; `mise install` sets them up.
* **PostgreSQL 16.** (14 or newer may work; 16 is what the compose file and the deploy tooling use.) `docker compose up -d` starts one on port 5433; any other works through the
  `POSTGRES_*` settings below.
* **Python 3.8 or newer**, standard library only, for the extractors.
* **Memory:** the whole server uses about 1.8 GB idle with the open-world zones started; players and dungeon
  instances add to that. A public server wants 8 GB or more.

## 1. Get the code

```bash
git clone https://github.com/Bezgelor/bezgelor.git
cd bezgelor
mise install
```

## 2. Extract the game data from your client

The public repository carries the extractors, not the client's data. The creatures, items, spells, zones and
text the server needs are read out of your own installation with one command (a few minutes):

```bash
python3 -I tools/extract/extract_all.py --client-dir "/path/to/WildStar/Patch" --out ~/.local/share/bezgelor/data
```

The server reads that folder by default; set `BEZGELOR_DATA_DIR` to use another. The result is the game's own
data, so keep it to yourself as you keep the client.

Terrain heights and zone maps are optional. Add `--terrain` to the command above to write them as well (about two more
minutes; the server reads them from `BEZGELOR_TERRAIN_DIR`, default `~/.local/share/bezgelor/terrain`). Without them
the server still runs, with no ground heights to check positions against, and takes a player's zone from the
client's report. The [floors of buildings](../../../tools/extract/README.md#floors-of-buildings) are a separate optional
step; without them a flying creature killed over a building can fall through its floor, and on a map without a terrain file,
such as a dungeon, it stays in the air. [tools/extract](../../../tools/extract/README.md) explains every option.

## 3. Configure

Settings come from environment variables. The ones that matter for a server of your own:

| Variable | Default | What |
|---|---|---|
| `WORLD_PUBLIC_ADDRESS` | 127.0.0.1 | The IPv4 address players' clients reach the world server on (an address, not a name) |
| `POSTGRES_HOST`, `POSTGRES_PORT` | localhost, 5433 | Where the database is |
| `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB` | bezgelor, bezgelor_dev, bezgelor_dev | The database's user, password and name |
| `POSTGRES_BIND` | 127.0.0.1 | The address the database in Docker listens on; the default lets only this machine connect |
| `BEZGELOR_DATA_DIR` | `~/.local/share/bezgelor/data` | The data you extracted |
| `BEZGELOR_TERRAIN_DIR` | `~/.local/share/bezgelor/terrain` | The terrain heights and the floors of buildings, if you made them |
| `REALM_NAME` | Bezgelor | The realm's name in the client's realm list (used by a release's seeding) |
| `AUTH_PORT`, `REALM_PORT`, `WORLD_PORT` | 6600, 23115, 24000 | The game servers' ports |
| `STOREFRONT_MODE` | paid | `free` shows every store price as 0 |
| `DISCORD_INVITE_URL` | unset | A Discord invite shown on the website; unset hides the Discord links |
| `OIDC_*` (six settings) | unset | Lets players sign in to one other site with their account on your server; [how to set it up](../../design/openid-provider.md) |
| `BEZGELOR_SITE_IMAGES_DIR` | `~/.local/share/bezgelor/site-images` | The website's pictures, if you have some, named as `docs/design/site-images.md` says; without them the pages show gradients |
| `WRITE_BEHIND`, `WRITE_BEHIND_ASYNC_COMMIT` | on, on | How player progress is saved; see [Stopping the server](#stopping-the-server-and-what-a-crash-costs) |

**The world's public address.** The client first logs in on port 6600, then the realm server tells it which
address to find the world server on. That address is `WORLD_PUBLIC_ADDRESS`, and it is written into the realm
list when the database is seeded. If the client runs on the same machine, the default is right. Otherwise set it
to the server's address *before* step 4. If you change it later, seed again:
`cd apps/bezgelor_db && mix run priv/repo/seeds.exs`.

**Ports.**

| Port | What | Open it to |
|---|---|---|
| 6600 | Login server | Players (TCP) |
| 23115 | Realm server | Players (TCP) |
| 24000 | World server | Players (TCP) |
| 4000 | The website: accounts, the admin pages | Players, or put a web server in front of it |
| 5433 | PostgreSQL | Nobody: keep it on the machine |

**A database made with an older `docker-compose.yml`** listens on every address of the machine, with the default
password unless you set one, and a firewall such as ufw does not stop a port that Docker publishes. After updating, stop
the server, then make the container again: `docker compose down`, then `docker compose up -d`. The data stays (never add
`-v` to `down`: that deletes it). `docker compose ps` must then show `127.0.0.1:5433`. If the port could be reached
from the internet, treat the database as read by others: change its password (`ALTER USER bezgelor PASSWORD '...'` in
`psql`, then the same in `POSTGRES_PASSWORD`), and ask your players to change theirs.

## 4. Create the database and start the servers

```bash
./scripts/setup.sh     # PostgreSQL in Docker, then mix deps.get and mix ecto.setup
./scripts/start.sh     # every server and the website, with an interactive shell
```

With your own PostgreSQL instead of Docker, set the `POSTGRES_*` variables, then run
`mix deps.get && mix ecto.setup`, and start with `iex -S mix phx.server`. `mix ecto.setup` creates the database,
runs the migrations and seeds the permissions, the roles and the realm list. The development seeds add a second
realm, Mikros, for testing; nothing answers on it, so pick Bezgelor.

`./scripts/stop.sh` stops the servers, and the log is in `logs/dev.log`.

## 5. Make an account

Open `http://<server>:4000/register` and sign up with an email address and a password. In the development
setup no email is sent; the verification message waits at `http://<server>:4000/dev/mailbox`. The link in it
starts with `http://localhost:4000`; from another machine, put your server's address in its place.

Verify the email before you sign in. An account whose email is not verified cannot sign in on the website, and
the game login refuses it with the client's message that the email address has not yet been verified. The sign-in
page can send the verification email again. If you run a release without working mail delivery, mark accounts
verified by hand: an administrator can press Mark Email Verified on the account's page under Admin, Users, or run
`UPDATE accounts SET email_verified_at = now() WHERE email = '...';` in `psql`. Accounts made with
`BezgelorDb.Accounts.create_account/2` (the bot kit's `tools/botkit/scripts/create_test_account.exs`, the tests)
are verified when they are created.

## 6. Point the client at your server

On Windows, run this command on the machine with the client, from its `Client64` folder, with your server's
address in place of `127.0.0.1` when it runs elsewhere. On Linux, Steam Deck or macOS, the same command line is
started through Proton or Wine: see the [Linux](../linux-client.md), [Steam Deck](../steam-deck.md) and
[macOS](../macos.md) client guides. Their launch scripts take the server's address as their argument.

```
WildStar64.exe /auth 127.0.0.1 /authNc 127.0.0.1 /lang en /patcher 127.0.0.1 /SettingsKey WildStar /realmDataCenterId 9
```

Log in with the email and password of your account, pick the realm and make a character.

## 7. Make yourself an administrator

In the shell that `./scripts/start.sh` opened, with your account's email:

```elixir
BezgelorDb.Release.grant_role("you@example.com", "Super Admin")
```

That gives your account every permission: every in-game admin command, every admin page, and giving roles to
other people. The website's admin pages (`/admin`) also ask you to turn on 2-Step Verification first (Settings).
For the people who help you run the server, pick a smaller role: **Moderator** (chat, mutes, kicks, bans and
reports), **Game Master** (helps players: teleports, levels, quests) or **Senior GM** (also currency, items and
events), or make your own. [Roles and permissions](admin-commands.md#roles-and-permissions) explains the roles,
how to give one to someone else, how to make your own, and the development switch that makes everyone an admin.

## The Field Kit add-on (optional)

The Bezgelor Field Kit is an add-on for the client: a bug report wizard for every player, and a quest setup
and quick action panel for testers. Your server already speaks to it; there is nothing to configure. Your
website serves it at `/downloads/field-kit.zip`, zipped from `addons/BezgelorFieldKit` when the portal is
built, and the [Field Kit guide](/help/field-kit) tells Windows players how to install it (unzip into
`%APPDATA%\NCSOFT\WildStar\Addons`; the add-on has not yet been tested on Linux, Steam Deck or macOS). To hand the zip out another way, `mix bezgelor.field_kit.zip --out dist/`
writes it to a folder. The client loads it with no setting, and `/fk` opens it. Players may ask why the Addons
entry of the options menu is greyed out at the login screen: the stock client enables it only in the world (Esc
there), whatever the server.

It talks to the server over the client's own add-on channels (ICComm), not chat, so nothing shows in anyone's
chat tabs. It is optional: every request it sends stands for a `/c` command, needs that command's permission
([admin commands](admin-commands.md)) and writes the same audit log entry. A player without the add-on types
the commands instead. The [design notes](../../design/field-kit.md) describe the protocol.

## Bots (optional)

Programs can play characters on your server through [Bot Link](../../design/bot-link.md); it is off unless you set
`BOTS=on`, and only accounts with the **Bot User** role may use it.

## Store banners and crash reports (optional)

The game client fetches two things from the website on its own, when a loader points it there (#2071, #2072).
Both use plain HTTP. For the banners an `http://` address that redirects to `https://` works; for the crash
reports it does not (see below). Their files live in the server's data folder, `$XDG_DATA_HOME/bezgelor` (by default `~/.local/share/bezgelor`), next to the site
pictures.

- **Store banners**: the client asks for `/banners/data.json`, then each picture at `/banners/uploads/<path>`.
  Put your list in `banners/data.json` and the pictures (`.png`, `.jpg`, `.jpeg` or `.tga`) in
  `banners/uploads/`. Without a file the client gets `[]` and shows no banner. The format: a JSON array of
  objects with `id` (a number), and as strings `location` (`"0"` the rotating banner of the store and the
  welcome window, `"1"` upper right, `"2"` lower right), `order`, `path` (the picture), `type` (`"0"` product,
  `"1"` search, `"2"` category, `"3"` web link, `"4"` offer group, `"6"` Signature) with `sup_id` or
  `filter_url` as the type needs, and `title` / `body` objects keyed by `en`, `de`, `fr`, `ch` (always
  include `en`). The full reading of the client is in #2071.
- **Crash reports**: the client posts them to `/errors.php`. Each is kept in
  `crash-reports/<hash>/<date and time>-<number>/` (`id.txt`, `info.txt`, `dump.dmp`, `log.txt`); reports of the same
  crash share the hash folder. At most 1,000 reports and 2 GB of them are kept, and each may be up
  to 64 MB. When the store is full, the oldest report of the most frequent crash makes room for a new one; the last
  report of a crash stays. For one sender that is done at most ten times an hour. From four fifths on, the server's
  log says so, at most once a day. Two uploads are read at once, for 60 seconds at most; a further one is answered
  503. A report is deleted after 90 days, once a day; the bug report it filed stays. The same daily run, the first one
  ten minutes after the server starts, brings a store of more than 1,000 reports or 2 GB back down to that, as far as
  this rule allows: the oldest report of the most frequent crash first, never the last one of a crash.
  **If you copy reports back into the folder, the next daily run deletes those over 90 days old and any surplus for
  good, which can include reports that were already there. Keep a copy somewhere else first.** The copied files must
  belong to the account the server runs as, or it cannot delete them. Only that account can open the folder and the
  files in it.
  The client sends a report over plain HTTP only, even when the address it was given says `https://`, and does not
  send it again after a redirect. A web server in front that redirects everything to HTTPS must therefore pass
  `POST /errors.php` on to the portal over plain HTTP, with `X-Forwarded-Proto: https`; the Caddy site file of the
  [deployment guide](../../deploy/README.md) does. A report holds the computer's name, the Windows user name, the
  whole command line the game was started with, the game's log and part of its memory, and it crosses the network
  unencrypted: say so in your privacy page. Never start the game with a password on its command line.

## Development or a release

`./scripts/start.sh` runs the development setup: the code reloads as it changes, errors show their details in
the browser, and every account can use the admin commands (`gm_commands_for_all: true` in `config/dev.exs`).
That is right for trying Bezgelor yourself and wrong for a server strangers play on.

For a server other people use, build a release (`mix release`, production settings). In a release the admin
switch is off, and the world server refuses to start if it is turned on (a private test server can set
`BEZGELOR_ALLOW_GM_FOR_ALL=1` to allow it; see [admin commands](admin-commands.md)); it reads its secrets from the environment and refuses to start without the ones it needs: `DATABASE_URL`,
`SECRET_KEY_BASE`, `CLOAK_KEY`, `PHX_HOST`, `WORLD_PUBLIC_ADDRESS` and `RESEND_API_KEY`.
[deploy/env.example](../../../deploy/env.example) lists every setting. The release carries no client data: copy
your extracted folder to the server and point `BEZGELOR_DATA_DIR` at it. The
[deployment notes](../../deploy/README.md) describe the scripts we use for our own server (one Ubuntu 24.04
machine, Caddy in front of the website, nightly database dumps) and, at the end, how to build and run a release
anywhere else.

Two things are not finished for other hosts yet. A release sends its account emails through Resend only, and
needs a Resend key even if you would rather use another mail service. The deployment scripts assume Ubuntu
24.04; elsewhere you build and run the release yourself.

## Updating to a new version

1. Stop the server properly (see below) and back up the database.
2. Get the new code: `git pull`, then `mix deps.get`.
3. Extract the game data again with the command of [step 2](#2-extract-the-game-data-from-your-client). A new version can
   read tables that an older extractor did not write, or worked out differently.
4. Run `mix ecto.migrate`, start the server and read the first lines of its log.

The server also starts with older tables, and says so in its log. Two lines name the file and what is wrong with it:

* `[DataDir] ... is missing from ...`: a table that this version needs is not there.
* `[DataDir] ... attack table older than this build, creatures keep their usual attack ...`: the two tables of creature
  attacks, `creature_auto_attacks.json` and `creature_display_attacks.json`, come from an older extractor. Everything
  works, but many creatures strike with a swing that their model cannot show.

For both, repeat step 3 and restart.

## Stopping the server and what a crash costs

Loot, experience, credits and quest progress reach the player first and are saved to the database a moment
later, by one writer per character: a slow disk then slows the saving, not the game. Until a change is saved it
waits in a queue in the server's memory. A clean stop saves the whole queue; killing the program loses it.

**Stop it properly.** With our deployment scripts, `systemctl stop bezgelor@<instance>` (or `restart`). For a release you
run yourself, `bin/bezgelor stop`. In development, `./scripts/stop.sh`, or `System.stop()` in the server's
shell. Each of these logs every player out and saves everything queued before the database connection closes.
It usually takes a few seconds; with a slow disk it can take longer, and systemd waits up to three minutes
(`TimeoutStopSec`), which covers the slowest case. Let it finish.

**Never `kill -9` the server**, and don't end the development shell with Ctrl+C twice or Ctrl+C then `a`:
those end the program at once, without saving the queue. A normal reboot is fine: systemd stops the service
first and waits for it.

**What a crash costs players.** If the program dies anyway (killed, out of memory, the machine loses power),
players lose what was still queued: normally less than a second of loot, experience and quest progress. If
PostgreSQL or the machine itself crashes, up to about the last half second of saved progress can go too, because
those saves don't wait for the disk (`WRITE_BEHIND_ASYNC_COMMIT`); the database is never corrupted by it. Trades,
mail, the marketplace, vendors, crafting and quest turn-ins always save first and wait for the disk, so a crash
can roll a player back a little but never duplicates an item or credits.

**Watching it.** The admin metrics page (`/admin/metrics`, permission `server.view_metrics`) has a "Saving
player progress" card: how many saves are queued and for which characters, how old the oldest is, how far
behind the saving was over the last five minutes, retries, and dropped saves. The health check
(`http://127.0.0.1:4002/health`) reports the same in its `write_behind` section, and the server is reported
"degraded" while the saving lags more than five seconds or a save was dropped in the last ten minutes.

**A dropped save** is one that failed five times in a row and was given up: the player was told about a change
(an item, experience, a quest step) that the database never got, and it will be missing at their next login.
The log line starts with `[WriteBehind]` and says what it was, for which character, and why (most often the
database was unreachable or the disk full). Fix the cause; if it matters to the player, give the item or
progress back with an admin command.

**Settings** (in `/etc/bezgelor/<instance>.env`, or the environment):

| Variable | Default | What |
|---|---|---|
| `WRITE_BEHIND` | on | `off` saves each change before the player is told, as older versions did: nothing waits in a queue, but a slow disk makes loot and experience slow to arrive |
| `WRITE_BEHIND_ASYNC_COMMIT` | on | `off` makes the queued saves wait for the disk: a crash of PostgreSQL or the machine then loses none of them, at some cost in speed |

## When something goes wrong

Type `/c bug` in the game, or open an [issue](https://github.com/Bezgelor/bezgelor/issues) with what you did and
what happened. The server's log (`logs/dev.log` in development, `journalctl -u bezgelor@<instance>` for our deployment
scripts) usually says why a client was turned away.
