<!-- bezgelor:agents-guide -->
# AGENTS.md

A guide for automated contributors (coding assistants, scripts, bots) and for the people who run them.
It is tool-agnostic. [CONTRIBUTING.md](CONTRIBUTING.md) is the guide for everyone; this file adds the
mechanical details a tool needs: how to build and test, where things are, and the norms a change must meet.

## What this is

Bezgelor is a WildStar MMORPG server emulator written in Elixir, an umbrella application on OTP. It builds on
the work of the [NexusForever](https://github.com/NexusForever/NexusForever) project (C#), whose message
models, names and captured world data are its foundation. Describe differences from NexusForever neutrally and
gratefully.

## Layout

| App | Purpose |
|---|---|
| `bezgelor_core` | Shared types (Vector3, Entity) and pure game logic (spells, combat, AI, XP, loot) |
| `bezgelor_crypto` | SRP6 authentication, packet encryption, password handling |
| `bezgelor_protocol` | The binary protocol: packets, framing, handlers, TCP listeners |
| `bezgelor_db` | Ecto schemas, migrations and the context modules (`Accounts`, `Characters`, `Guilds`, ...) |
| `bezgelor_data` | Static game data loaded into ETS (creatures, spells, items, zones, terrain) |
| `bezgelor_auth` | Auth server (STS), port 6600 |
| `bezgelor_realm` | Realm server, port 23115 |
| `bezgelor_world` | World server, port 24000: zones, players, combat, quests |
| `bezgelor_api`, `bezgelor_portal` | REST API and the Phoenix portal (website, account pages, admin) |
| `bezgelor_bots` | Player bots: Bot Link for bot programs, port 4510 on 127.0.0.1, off unless enabled (`docs/design/bot-link.md`) |
| `bezgelor_dev` | Development-mode packet capture |

Other directories: `tools/` (Python and other tooling: extractors, generators, the client oracle, importers),
`docs/` (design notes, research, community pages, plans), `scripts/` (run, reset and test scripts).

Patterns worth knowing before you edit:

* **Packets** implement `Readable` and/or `Writable` (`bezgelor_protocol/lib/.../packets/{realm,world}/`) and use
  `PacketReader`/`PacketWriter`. The wire format is bit-packed with no byte alignment between fields.
* **Handlers** (`bezgelor_protocol/lib/.../handler/`): receive a packet, validate, call a context, send replies.
* **Contexts** in `bezgelor_db` are the only public database API; schemas live in `lib/bezgelor_db/schema/`.
* **Game logic** in `bezgelor_core` is pure functions; state lives in GenServers in `bezgelor_world`.
* Each connected player and each active zone is a process. Processes talk by message passing.

## Set up and build

```bash
mise install                  # pinned Elixir and Erlang (mise.toml); then: eval "$(mise env -s bash)"
mix deps.get
mix compile
mix ecto.create && mix ecto.migrate   # development database
```

PostgreSQL listens on port 5433. Settings come from `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_HOST`,
`POSTGRES_PORT` and `POSTGRES_DB` (the development database name); see `.env.example` and `docker-compose.yml`.

## Tests

Tests run with `MIX_ENV=test` against their own database (`bezgelor_test`), never the development one. Every app
that uses the database has a `test` alias that creates and migrates it first, so a plain `mix test` is enough.

```bash
scripts/test_all.sh                 # every app, in order, with a summary table
scripts/test_all.sh --no-oracle     # without the client oracle
scripts/test_all.sh --no-db         # skip the :database tests
scripts/test_all.sh --no-client-data   # only the :no_client_data tests, as in a clone without client tables
scripts/test_all.sh --only protocol,world
cd apps/bezgelor_world && mix test  # one app
mix test apps/bezgelor_core/test/telegraph_test.exs     # one file, from the repository root
mix test apps/bezgelor_world/test/quest/zone_quest_test.exs:174   # one test
```

* **Database tests** (`use BezgelorDb.DataCase`, tag `:database`) run when PostgreSQL answers.
  `REQUIRE_DATABASE=1` turns a missing database into an error (use it in CI); `--exclude database` opts out.
* **Client-oracle tests** (tag `:client_oracle`) run the real client's own parser on our packet bytes
  (`BezgelorProtocol.ClientOracle`). They need your own copy of the client and a reverse-engineering workspace,
  and are skipped when those are absent. Neither is part of this repository.
* **Client-data tests** need the tables extracted from your client (`BezgelorData.DataDir`, see
  `tools/extract/README.md`). Without them only the modules tagged `@moduletag :no_client_data` run, with a notice;
  `REQUIRE_CLIENT_DATA=1` makes that an error. Tag a new test module `:no_client_data` only when it passes with the
  extracted tables absent (`no_client_data: :database` when it uses the database, so it stays out without one), and
  never a module with oracle, soak, sweep or other opt-in tests: the include would run them too. Tests of archived third-party pages (`:ground_truth`) and the
  generated terrain heights (`:terrain`, `BEZGELOR_TERRAIN_DIR`) skip when those files are absent.
* **Database fixtures.** `use BezgelorDb.DataCase` gives each test its own sandbox owner, shared with the processes
  the test starts. Do not call `Sandbox.checkout/allow/mode` yourself. Fixtures: `create_account/1`,
  `create_character!/2`, `account_with_character/1`, `ensure_realm/0`. A character needs a realm and a valid
  `{race, faction_id}` pair (`Characters.valid_race_faction?/2` lists them).
* **Moving a player in a session test.** A client is shown a creature, and sent its casts, only once the client itself has
  reported a position near it. A test that places a player with `Instance.player_moved/4` (the zone alone) leaves the
  client shown nothing there; let the client walk (`GroupRun.move/2`).
* **Ports.** Tests that start servers listen on port `0` and read the port back (`TcpListener.get_port/1`).
  Never hard-code a port.
* **Global state.** Tests that look at all running zone instances clean up with
  `BezgelorWorld.TestHelpers.stop_all_instances/0` and poll with `wait_until/1` instead of sleeping.
* **Presses.** `Instance.activate_unit/4` uses a unit whatever the client would say of it. Before a test presses a unit
  that a quest or an event needs, `BezgelorWorld.ClientGate.assert_offered/3` reads the client's own gates for it.
* **Parallel checkouts.** A git worktree under `worktrees/agent-<id>` (any parent directory) gets its own test database
  (`bezgelor_test_<id>`, see `config/test.exs`); `MIX_TEST_PARTITION=_x` adds a further suffix. Concurrent runs
  on one database block each other's sandbox transactions.
* **Timing.** Every app except `bezgelor_world` finishes in about a minute. The world suite takes minutes (many
  more with the oracle); give it time and do not fix a timeout by sleeping.
* **Telling a run's failures from main's.** `python3 -I tools/test_compare.py --main <main-run logs> --run <run logs>`
  reads the `mix test` output of a run and of reference runs of main and prints three groups: new, also on main (n of m
  runs) and gone (red in every main run, green now). A failure is told by its name and its message, so a test that
  fails on main now and then cannot hide a different failure of the same test. Its tests: `python3 -I
  tools/test_test_compare.py`.
* **Placement of units.** After every merge that adds or moves units (a daily batch, a content pull request), run
  `python3 -I tools/placement_check/placement_check.py --changed-since <the commit the batch started from>`. It checks
  every unit we place against the client's floors, walls and props ([tools/placement_check/README.md](tools/placement_check/README.md)).
  A finding that is not in its baseline (`tools/placement_check/baseline.json`, the known findings) counts as a
  failing test. It needs your own client files (`WILDSTAR_CLIENT_INDEX`), so it does not run on GitHub, and the
  shared test machine has no client archive: the project runs it on a machine that has one, with `--jobs 1` and
  `nice` (see the README).
* **Test-only time scale.** `BezgelorCore.TimeScale.scale_ms(:respawn, ms)` shortens creature respawn delays (and
  the period a used quest unit stays used, and a harvest node's respawn) by a factor. It is off by default, it can
  only be above 1 in a `MIX_ENV=test` build, and nothing else is scaled: cast times, combat, cooldowns and
  regeneration never are. The day-one drills set it with `DAY_ONE_TIME_SCALE=<n>` (see the header of
  `apps/bezgelor_world/test/e2e/day_one_test.exs`). A scaled run is for drills and bug-hunting only, never for a
  confirming release run or the levelling pages.

### Machine-local configuration

Nothing machine-specific is committed. Locations of files that are not in the repository come from environment
variables, with defaults under `$XDG_DATA_HOME/bezgelor` (`~/.local/share/bezgelor`):

| Variable | Default | What |
|---|---|---|
| `WILDSTAR_CLIENT_EXE` | `<data>/client/Client64/WildStar64.exe` | Your client binary (oracle tests) |
| `WILDSTAR_ORACLE_DIR` | `<data>/re/ghidra` | Oracle workspace: `venv/bin/python` with unicorn, `message_table.csv` |
| `ORACLE_WORKERS` | `1` | Oracle batch workers per test run (about 0.2 GB each) |
| `BEZGELOR_DATA_DIR` | `<data>/data` | Tables extracted from your client (`tools/extract/`); read before `priv/data` |
| `BEZGELOR_TERRAIN_DIR` | `<data>/terrain` | Terrain height, WorldZone and water surface files generated by `tools/terrain/extract_terrain.py`, and the floors of buildings by `tools/terrain/extract_floors.py` |
| `BEZGELOR_SITE_IMAGES_DIR` | `<data>/site-images` | The public website's pictures, named by convention ([docs/design/site-images.md](docs/design/site-images.md)); never committed |
| `WILDSTAR_DATA`, `WILDSTAR_DB` | `<data>/client-data` (`DB/`, `lang/`) | Unpacked client tables, read by the extractors and generators in `tools/`; `extract_all.py --keep-unpacked` writes them |
| `WILDSTAR_PATCH` | `<data>/client/Patch` | Your client's `Patch` folder (`ClientData.index` and `.archive`), read by `tools/terrain/extract_terrain.py` and `extract_floors.py` |
| `WS_RE_DIR`, `NF_DIR`, `GT_CACHE` | `<data>/re/ghidra`, `<data>/nexusforever`, `<data>/re/ground-truth-cache` | Workspace, NexusForever checkout and page cache used by tools under `tools/community` and `tools/ground_truth` |
| `LIMIT_LOCK_PREFIX` and `LIMIT_*` | `~/.local/state/bezgelor/heavy` | `scripts/limited.sh` runs a command at low priority with a memory ceiling; heavy jobs share a slot lock. Share it with other tools by pointing the prefix at a common path |

## Game data and the client

The repository holds no client code and no client files. Static data in `apps/bezgelor_data/priv/data/` is of
three kinds: tables extracted from a client you own, captured world data from NexusForever, and data we designed
or derived. Tables extracted from the client are generated on your machine
(`python3 -I tools/extract/extract_all.py --client-dir <install>/Patch --out <data>/data`, see
`tools/extract/README.md`) and not distributed with the public repository. The server reads them from
`BEZGELOR_DATA_DIR` first and from `priv/data` second (`BezgelorData.DataDir`). Tests and tools that need them say
so, or skip.

## Conventions

* **Say how sure you are.** Generated data carries a `provenance` of `reference` (taken from a retail source),
  `derived` (computed from client data by a rule we wrote) or `guess`, and a `basis` that says why
  ([docs/design/provenance.md](docs/design/provenance.md)). Do not present a guess as fact.
* **Record chosen values.** A rate, range, timer, formula or default that is our choice rather than the client's
  or retail's goes in [docs/design/designed-values.md](docs/design/designed-values.md) with its basis and status.
* **Evidence first.** A change that claims "retail did X" cites a source: a client table or function, a captured
  packet, a patch note, a recording ([docs/community/ground-truth.md](docs/community/ground-truth.md) says what can
  settle what). A bug fix names the file and line or the way to reproduce it, and ships with the test that
  failed before. See [docs/community/on-fidelity.md](docs/community/on-fidelity.md) for why we hold this line.
* **Show that a new test can fail.** Before you rely on a new test, plant the bug it claims to catch (undo the
  fix, flip the comparison, drop or move a field in the packet, return the old value) and run the test against
  it. It must fail, and its failure message must point at the planted change. Remove the plant, see the test
  pass, and say in the commit or pull request what you planted and how the test failed. A test that still
  passes against its own bug checks nothing. Never commit the planted change; where a plant is worth keeping, write
  it as a second test that asserts the failure.
* **Release notes.** Any player-visible change (a quest, combat, travel, items, a chat command, a Field Kit
  screen) carries its line in the pull request description, not in the notes file: a `## Release note` section
  with the fields `Section:` (new, improved, fixed), `Group:` (Everyone, a class, Quests, World, Website),
  `Text:` and optionally `Credit:` (left out, it is worked out: "Reported by players" when an issue the pull request names has the
  `player-report` label, "Community contribution" when its author or a commit author is not the owner); a change players do not see says `None` there. The release step collects the
  sections of the milestone's merged pull requests with `python3 -I tools/release_notes_from_prs.py --milestone
  <version> --title "<headline>" --write`, so no pull request edits `apps/bezgelor_world/priv/release_notes.json`
  and a release of a hundred pull requests does not conflict on it. The file's format: entries are newest first, one per release or deploy day: `{ "date", "title", "version", "new": [...],
  "improved": [...], "fixed": [...], "field_kit": { "version", "new", "improved", "fixed" },
  "point_releases": [ { "version", "date", "fixed": [...] } ] }`; `version`, any
  section, `field_kit` and `point_releases` are optional, and an item may be `{ "text", "credit" }` to say where it came from (name a
  reporter only if they agreed). Write what changed for the player, in
  plain sentences, one line per change; no issue ids, commit hashes, code names or markup (the checks in
  `BezgelorWorld.BugReport.ReleaseNotes.Parser` refuse them). A **point release** is a hotfix to the entry's release (the file keeps one entry per date, so a hotfix
  is not an entry of its own): its `version` is the entry's with one more number (`1.2.5.1` under `1.2.5`, so the entry
  needs a `version`), its `date` is the entry's or later, and `fixed` holds at least one line (text, or `{ "text",
  "credit" }`, no group); several are listed newest first. The release notes page draws each in a small box
  under the release's title, `release_notes.py` as a block quote under its heading, and the News tab and
  `/c news` list its lines after the entry's own ("Hotfix 1.2.5.1: ..."). The home page does not show it. A hotfix is written into the file by hand
  (`release_notes_from_prs.py` neither creates nor changes point releases). So is a **translation**: an item's
  `"locale": { "fr": "...", "de": "..." }` beside its `text`, or an entry's own `locale` for its title. The website shows it to
  readers of that language and the English where one is missing; the game and `release-notes.md` stay in English.
  Correct or remove a line's translations when its English changes. A Field Kit `version` in the newest entry that has one
  must be the add-on's `toc.xml` version (a test checks it). Then run `python3 -I tools/release_notes.py`, which
  rewrites `docs/players/release-notes.md`; `--check` fails when it is stale. The website's page
  (`/community/release-notes`), the News tab and `/c news` read the same file.
* **One mechanism over many special cases.** Prefer a general rule that explains many quests, spells or bosses
  to a fix for one.
* **Generated documents.** Pages under `docs/community` are partly generated. Change the generator in `tools/`,
  not the page; each generator has a `--check` mode that fails when its output is stale. There is no need to
  regenerate or commit the pages that list everything (`docs/community/wildstar-delta.md` and
  `semantic-registry.md`) in a pull request: they are regenerated once a day, when the day's
  pull requests are merged, so two pull requests never conflict in them. The two tests that compare those pages
  with their generators (`provenance_test.exs`, "the committed delta document states the same totals", and
  `semantics_test.exs`, "the page is current") run on `main`, on `batch/*` branches and on tags, and with
  `BEZGELOR_CHECK_PAGES=1`; elsewhere they are reported as skipped. The checks of entries and special cases run
  everywhere. For the other generated pages, run the generator's `--check` before you commit.
* **Test reports are published** under `docs/community/test-reports` as JSON plus Markdown with the command that
  reproduces them. They come from synthetic runs (test characters on a test server).
* **Code.** `mix format`; no new compiler warnings. Pure logic goes in `bezgelor_core`; processes in
  `bezgelor_world`. Use `Req` for HTTP, not `:httpoison`, `:tesla` or `:httpc`. An app calls only the apps it
  depends on (`in_umbrella` in its `mix.exs`); `mix run --no-start scripts/layering.exs --check` fails on a new
  call that does not, and the calls that already do are listed in `scripts/layering_baseline.txt`.
* **Portal (Phoenix 1.8).** Wrap LiveView templates in `<Layouts.app flash={@flash} ...>`; use the `<.input>` and
  `<.icon>` components from `core_components.ex`; run `mix precommit` in `apps/bezgelor_portal` before you finish.
* **Secrets.** Never commit credentials or personal data. The development and test keys in `config/` are
  placeholders; production reads its secrets from the environment.

## Writing for the site and the docs players read

The portal pages, the player guides (`docs/players/`), the community guides (`docs/community/`), the release
notes and the README speak for the project. Write them as a project describing the present state of its software.

* **Professional, plain and factual.** Short sentences, active voice, no slang, no jokes, no exclamation marks, no
  chatty asides. Say what is and what to do. Do not write like a chat message to a friend.
* **State what has been tested as a fact about the software, not as an anecdote.** Write "This has been tested on
  Arch Linux with Intel graphics." Never "We ran this on one computer", "it worked for us", "the owner tried it".
  Name a platform's status with one of three labels, and no others: Supported (fully tested), In testing
  (works on the configurations listed; more reports wanted), Untested (not yet run). Never use "Draft" or
  "experimental" for a platform: they say nothing about the software.
* **Steps first, explanation later.** A guide opens with numbered, copy-paste steps a first-time user can follow
  without understanding the internals. Troubleshooting follows. Technical background ("how it works") goes at the
  bottom. Where a step needs several commands, ship a script that does them and make the step "run this script".
* **One short paragraph per platform on the download page**, in this shape: what runs the game, what was tested,
  a short invitation to help test, and a link to the full guide. Example (Linux): "Linux runs the Windows version
  of the client via Proton, a compatibility layer, and a launch script starts it and connects it to Bezgelor. This
  has been tested on Arch Linux with Intel graphics cards. Linux is a varied platform and while we would like to
  support everyone we would love your help testing it." then "For other ways to install and to troubleshoot, see the
  Linux client guide."
* No first-person singular, no issue ids, no commit hashes, no private host names, no mention of how the text
  was produced.
* **Engineering notes** (`docs/community/engineering-notes.md`, the Engineering notes page in the Community menu):
  add a result at the top, newest first, as a level-2 heading "Title (YYYY-MM-DD)" (the heading is the anchor), then
  one line "**Verdict: Adopted / Not for 1.0 / Roadmap / Rejected.**" with a one-sentence summary, then the bold
  lead-ins What we tried, What we found, What it costs, What we did not test and Next, in about 250 words. Add the
  note to the list of links under the introduction. State results as facts of the software and its testing; no
  internal tool, machine or task-system names, no plans that are not published, and use `/c bug` style inline
  code for chat commands. Move a title out of "Notes in progress" when its note is written.

## Commits, issues and documents

* Write commit messages in the repository's style: a short imperative-ish summary line (`git log --oneline` shows
  it), then a body that says why when the change is not obvious.
* **No attribution of how the work was produced.** Do not add co-author trailers naming a tool, "made by"
  footers or similar lines to commits, pull requests, issues, comments, code, documents, changelogs or
  release notes. The person who submits a change takes responsibility for it. Language models as a subject of the
  software (an LLM gateway, a model name in a config example) are fine; talk about how a change was made is not.
* Do not push, force-push, rewrite published history or change remotes unless the person you work for asks you to.
* Keep changes focused. Do not reformat files you did not otherwise touch, and do not delete tests to make a
  suite pass.
* If something looks wrong in the data or the protocol, report it with its evidence (a file and line, a packet
  dump, a recording) rather than silently changing it.
