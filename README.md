# Bezgelor

Bezgelor is a community server for WildStar, the MMORPG that NCSOFT shut down on 28 November 2018. It is written in
[Elixir](docs/community/why-elixir.md) and runs on the Erlang virtual machine (OTP). The goal is to be as close to
retail WildStar as the surviving evidence allows. Where that evidence runs out, the code and the docs say so and
label the guess. Release 1.0 came out on 28 November 2026, eight years to the day after the shutdown; what each release
since then changed is in the [release notes](docs/players/release-notes.md).

Bezgelor is built on the work of the [NexusForever](https://github.com/NexusForever/NexusForever) project (C#).
Its message models, names and captured world data are the foundation of this server. We are grateful to its
authors and contributors, and we offer what we find back in the same spirit.

Website: [bezgelor.com](https://bezgelor.com).

> ## Read this first: game files and legal notice
>
> * **This repository does not contain WildStar's game client, its files, or game data extracted from them.** The
>   public repository must never contain them. Tables extracted from the client are generated on your own machine and
>   are not distributed with the public repository.
> * **You need your own copy of the WildStar client**, the final live build (16042), obtained legitimately. Nothing in
>   this project downloads it. The server needs data extracted from that copy to run.
> * The server's data falls into three kinds: tables extracted from a client you own (not in the public
>   repository), captured world data from the NexusForever project, and data we designed or derived. Each generated
>   record is labeled *reference*, *derived*, or *guess*, with its basis ([provenance](docs/design/provenance.md)).
> * **Bezgelor is an unofficial fan project.** It is not affiliated with or endorsed by NCSOFT or Carbine Studios.
>   WildStar is a trademark of NCSOFT.

## Status

Bezgelor is a work in progress. Test characters play the game over the real protocol, the same messages a client
sends ([how we test levelling](docs/community/levelling.md)). A level counts as validated when every class on both
factions has reached it. Everything in the game is open to play; the validated level is a statement about testing,
not a level cap.

| Part | State | What it rests on |
|---|---|---|
| Levels 1 and 2 (new player experience) | Validated | Short runs of a new level 1 character of every class and faction, up to level 3 |
| Levels 3 to 15 | Validated; released as 1.0 | All six classes on both factions reach level 15. Each of the twelve routes (class and faction) reached level 15 in a confirming run within an eight-hour budget (newest round: 4 November 2026) |
| Levels 16 to 30 | Levels validated; band in progress | All six classes on both factions reached every level, in runs of five levels each (15 to 20, 20 to 25, 25 to 30) |
| Instances of levels 16 to 30 | Three played through, two simulated, two in progress | Seven instances (dungeons, adventures, and expeditions), each run by a group of five test characters over the wire; boss abilities are tested by simulation only. As of release 1.2.11, players have finished Stormtalon's Lair, the Ruins of Kel Voreth, and Infestation on the live server, and Protogames Academy and They Came from Fragment Zero! of the band below |
| Levels 31 to 50 | Levels untested; four instances simulated, three in progress | Headless group tests and encounter simulations of Skullcano, the Sanctuary of the Swordmaiden, Crimelords of Whitevale and the Malgrave Trail; three expeditions are partly tested |
| Level 50 raids, dungeons and world bosses | Simulated | Headless group tests and encounter simulations; level 50 characters, gear and attunement are not validated |
| PvP | In progress | Duels validated; battlegrounds and the Slaughterdome arena play over the wire; rated play is not built |

Release 1.0 was tested end to end from level 1 to 15 for both factions, every class and every path. It was released on 28 November 2026,
after the levelling and confirming-run conditions were met and the maintainers signed off the other two
([testing status](docs/community/testing-status.md)).

No zone is rated Complete yet. Known gaps, from the [roadmap](https://bezgelor.com/community/docs/roadmap) and the
[fidelity map](docs/community/fidelity-map.md):

* Farside and three of the level 50 zones are built from the places where players recorded creatures in retail, and no
  test character has levelled through them yet. Arcterra has no recorded creature positions.
* Instance boss abilities are tested by simulation only. Boss loot, wipes and deaths are not yet tested over the wire.
* Many open-world creatures cast abilities in a fight, on timing we chose. Abilities that would hit with no warning
  are not cast yet, and this has not been tested in the game client.
* The server runs 69 of the 115 open-world events the client places in its zones.
* 16 quests on the level 1 to 15 path have been attempted by test characters and none has completed them (Exile 7,
  Dominion 9; runs up to 4 November 2026). Quest audits for levels 16 to 30 still fail some quests, and no class has
  head armor at levels 16 to 22.
* Not built as of release 1.2.12: community plots, warplots, the second arena, the battleground Daggerstone Pass, rated
  PvP, contracts, Riot in the Void, and Coldblood Citadel. Some housing plugs are still scenery.
* The effects of AMPs are applied, among them those that change another ability and those that act during a fight; a
  few AMPs still have no effect.

Beyond leveling and instances, release 1.2.12 has creatures and people that walk about in the open world, housing with
working plugs and decor, gathering and crafting, the store and daily rewards, groups, guilds, and whispers across the
factions, world bosses on a schedule, and Winterfest (16 December 2026 through 1 January 2027). The fidelity map rates most of them.

The live pages are rebuilt from the published test reports:
[roadmap](https://bezgelor.com/community/docs/roadmap),
[fidelity map](https://bezgelor.com/community/docs/fidelity-map),
[testing status](https://bezgelor.com/community/docs/testing-status) and
[instance testing](https://bezgelor.com/community/docs/instance-testing). Their sources are in
[docs/community](docs/community/README.md).

## Play

The [download page](https://bezgelor.com/download) has the steps for each platform, the launcher and the Field Kit,
an optional in-game add-on for bug reports and quest help. In short: install your own client (build 16042),
register an account on the website and verify your email address with the link we send, then start the client
with the Bezgelor launcher on Windows, or by the platform guide on Linux, Steam Deck or macOS, and log in with that
account.

| Platform | Status | Guide |
|---|---|---|
| Windows | Supported | [download page](https://bezgelor.com/download) |
| Linux (Proton) | In testing: tested on Arch Linux with Intel graphics | [Linux client guide](docs/community/linux-client.md) |
| Steam Deck | Untested | [Steam Deck guide](docs/community/steam-deck.md) |
| macOS (Wine) | In testing: tested on an Apple M2 Pro with macOS 27.2 | [macOS guide](docs/community/macos.md) |

*Supported* means fully tested. *In testing* means it works on the configurations listed and more reports are
wanted. *Untested* means it has not yet been run.

## Run your own server

You need:

* **Your own WildStar client**, build 16042, to extract the game data.
* **Erlang 28.5.0.7 and Elixir 1.19.6 (OTP 28)**, pinned in [`mise.toml`](mise.toml). `mise install` sets them up.
* **PostgreSQL 16.** [`docker-compose.yml`](docker-compose.yml) starts one on port 5433, and `scripts/setup.sh`
  uses Docker for it. Another PostgreSQL 16 works through the `POSTGRES_*` variables (see `.env.example`).
* **Python 3.8 or newer**, standard library only, for the extractor.
* **Memory:** about 1.8 GB idle with the open-world zones started. A public server wants 8 GB or more.

The steps:

```bash
git clone https://github.com/Bezgelor/bezgelor.git
cd bezgelor
mise install && eval "$(mise env -s bash)"

# Extract the game data from your client's Patch folder (a few minutes).
python3 -I tools/extract/extract_all.py --client-dir "/path/to/WildStar/Patch" --out ~/.local/share/bezgelor/data

./scripts/setup.sh   # starts PostgreSQL in Docker, runs mix deps.get, creates, migrates and seeds the database
./scripts/start.sh   # starts every server in one interactive session
```

Then create an account at http://localhost:4000/register and verify it with the link that waits at
http://localhost:4000/dev/mailbox (signing in needs a verified email). If clients connect from another machine, set
`WORLD_PUBLIC_ADDRESS` to this machine's IPv4 address before `setup.sh`; the realm list is seeded with it. The server
reads the extracted data from `~/.local/share/bezgelor/data`, or from `BEZGELOR_DATA_DIR`. Add `--terrain` to the
extraction to write the terrain heights and zone maps as well (read from `~/.local/share/bezgelor/terrain`, or from
`BEZGELOR_TERRAIN_DIR`); without them the server runs, with no ground heights to check positions against. The floors of buildings are a
further, optional step ([tools/extract](tools/extract/README.md#floors-of-buildings)). The output is
the game's own data, so keep it as you keep the client. The extractor's options are in
[tools/extract](tools/extract/README.md).

| Service | Port |
|---|---|
| Portal (website, admin console, community docs) | 4000 |
| Auth server (STS) | 6600 |
| Realm server | 23115 |
| World server | 24000 |
| PostgreSQL (development) | 5433 |

`scripts/` also has `start-bg.sh` and `stop.sh` (background start and stop), `db-up.sh` (only the database) and
`reset-db.sh` (drop, create, migrate and seed again). The [self-hosting guide](docs/community/self-hosting/README.md)
has the full settings, and its [admin commands](docs/community/self-hosting/admin-commands.md) page explains how to
make an account an administrator. Deployment scripts are in `deploy/` ([docs/deploy](docs/deploy/README.md)).

## Repository layout

| App (`apps/`) | What it is |
|---|---|
| `bezgelor_core` | Game logic as pure functions: entities, spells, combat, AI, experience, loot |
| `bezgelor_crypto` | SRP6 authentication and packet encryption |
| `bezgelor_protocol` | The binary protocol: packets, framing, handlers and the TCP listeners |
| `bezgelor_db` | Ecto schemas, migrations and the context modules, which are the database API |
| `bezgelor_data` | Static game data, loaded into ETS tables when the server starts |
| `bezgelor_auth` | The auth server (STS) |
| `bezgelor_realm` | The realm server, where characters are selected |
| `bezgelor_world` | The world server: zones, creatures, players, quests and combat |
| `bezgelor_api` | The REST and health API |
| `bezgelor_portal` | The website: player pages, the admin console and the community docs (Phoenix LiveView) |
| `bezgelor_bots` | Player bots: Bot Link, the WebSocket that bot programs play over ([docs](docs/design/bot-link.md)) |
| `bezgelor_events` | The game event stream that the admin event pages read |
| `bezgelor_runs` | Runs as they are played, offered as a feed that other sites can read ([docs](docs/design/run-feed.md)) |
| `bezgelor_dev` | Packet capture for development; not part of the release |

* `tools/`: the extractors that read your own client (`tools/extract`, `tools/tbl_extractor`, `tools/terrain`),
  the generators for the community pages (`tools/community`, `tools/day_one`), and `tools/botkit`, a Python library
  for bots that play through the real protocol (MIT license).
* `addons/BezgelorFieldKit`: the Field Kit add-on ([guide](docs/players/field-kit.md)).
* `docs/`: the community pages (`docs/community`), the player help pages (`docs/players`), design notes and
  research. The [architecture walkthrough](docs/community/architecture/README.md) explains how the server fits
  together.
* `scripts/`: the setup, start, reset and test scripts.

## Tests

The [headless walking tests](tools/traversal/README.md) compare Bot Kit and Day One movement
with terrain, buildings and props from your build 16042 client. The server can accept a
walk through scenery. [Record a Day One run](tools/traversal/README.md#check-an-ordinary-day-one-run)
and replay it by world and position, without defining routes in advance. Treat `unknown` as unverified.
For a connected Bot Kit run, [CheckedBot](tools/traversal/README.md#check-a-walk-before-sending-it)
can reject a blocked or unverified leg before it sends the first position.

The calibration tests cover [Exo-Lab Prime](tools/traversal/README.md#compare-day-one-with-the-server)
and [First Strike Mine](tools/traversal/README.md#compare-connected-day-one-walks-through-the-mine).
The mine test compares movement with the door shut and open. The separate
[door test](tools/traversal/README.md#compare-the-explorer-door-in-first-strike-mine)
also checks reclosure. Movement during the animation remains untested.

```bash
scripts/test_all.sh                    # every app, in order, with a summary table
scripts/test_all.sh --no-oracle        # without the client-oracle tests
scripts/test_all.sh --no-db            # skip the database tests
scripts/test_all.sh --no-client-data   # only the tests that pass without extracted client data
cd apps/bezgelor_world && mix test     # one app
```

Tests run in `MIX_ENV=test` against their own database and never touch the development one. Database tests run
when PostgreSQL answers. Tests that need data this repository does not hold (the tables extracted from your client,
the terrain files, the archived third-party pages, the client oracle) are skipped, with a notice, when it is absent.
[CONTRIBUTING.md](CONTRIBUTING.md#tests-that-need-data-from-outside-the-repository) lists each group, the data it
needs and the command that makes it. Every app except `bezgelor_world` finishes in about a minute; the world suite
takes several minutes. [AGENTS.md](AGENTS.md) has the full details.

**Tip: hear when a test run is finished.** The world suite takes minutes, so let the shell play a sound when a
command ends: one sound for success, another for failure. On WSL this plays the Windows system sounds. The setup
is done once, in your WSL (bash) terminal:

1. Open your bash config: `nano ~/.bashrc`. It is a plain text file that bash reads each time a terminal starts.
2. Scroll to the very end and paste this function there. It reads the exit code of the previous command (`$?`:
   0 means success), picks a sound file and plays it through Windows PowerShell:

   ```bash
   ready() {
     local rc=$?
     local wav=tada.wav
     [ $rc -ne 0 ] && wav="Windows Critical Stop.wav"
     powershell.exe -NoProfile -c "(New-Object Media.SoundPlayer 'C:\\Windows\\Media\\$wav').PlaySync()" >/dev/null 2>&1
     return $rc
   }
   ```

3. Save and leave nano (`Ctrl+O`, `Enter`, `Ctrl+X`).
4. Terminals that are already open do not know the function yet. Load it there with `source ~/.bashrc`. New
   terminals load it by themselves.
5. Check it: `true; ready` plays the success sound, `false; ready` the failure sound. If you get
   `ready: command not found`, step 2 or 4 was missed.

Then end a long command with `; ready` (a semicolon, not `&&`, so a failing run plays the failure sound too):

```bash
cd apps/bezgelor_world && mix test; ready
```

Any `.wav` in `C:\Windows\Media` works: change the two file names. Without WSL, replace the `powershell.exe` line
with `paplay`, `afplay` or `aplay` and the path of a sound file.

## Contributing and reporting bugs

Read [CONTRIBUTING.md](CONTRIBUTING.md) first. It covers the tests, the conventions, release notes and how to cite
the evidence for a change. If you played WildStar, your memories of how the game behaved are useful; the
[ground truth](docs/community/ground-truth.md) page says how to share them. [CONTRIBUTORS.md](CONTRIBUTORS.md)
thanks the people whose work is in the project.

* **In the game:** type `/c bug` in chat and answer the questions, or use the Field Kit's report window. The
  [reporting page](https://bezgelor.com/help/reporting-bugs) explains what to include.
* **On Discord:** the community talks there; the current invite is on the [Community page](https://bezgelor.com/community).
* **On GitHub:** open an [issue](https://github.com/Bezgelor/bezgelor/issues) with what you did, what you expected
  and what happened. Name the character, zone or quest if you can.

## License and credits

The code is licensed under the [GNU Affero General Public License v3.0](LICENSE); see also [NOTICE](NOTICE). If you
run a modified version of the server for other people, the license requires you to make its source available to
them. The [`tools/botkit`](tools/botkit/LICENSE) library is licensed under the MIT license.

Bezgelor is built on the work of the [NexusForever](https://github.com/NexusForever/NexusForever) project and its
contributors (AGPL-3.0). The game data the server needs from the client is not distributed here: each operator
extracts it from their own copy of the client.

With thanks to [Jabbithole](http://www.jabbithole.com) and everyone who contributed to it: much of what the vendors
sell, and most of the abilities creatures cast, come from the lists its contributors collected from the retail game.

With thanks to [Datacube](https://datacube.nexus), where many places and abilities of creatures in dungeons and
expeditions were looked up.

WildStar is a trademark of NCSOFT. Bezgelor is an unofficial fan project and is not affiliated with or endorsed by
NCSOFT or Carbine Studios.
