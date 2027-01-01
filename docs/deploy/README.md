# Deploying Bezgelor

To take bezgelor.com live, follow [production-go-live.md](production-go-live.md): it gives the order of the work,
the server, the DNS records, the checks and the go decision. This page describes the tools and the reference.

How bezgelor.com (the website and the game servers) and any other Bezgelor server are deployed: one or more
**instances** on a server that is rebuilt from scripts, with nothing done by hand that is not written down here.
The files are in [`deploy/`](../../deploy).

An **instance** is one running copy of the server with its own name, release, settings, database, ports, backups
and web host name. Production, a testing server and a league season are all just instances; adding one is
`bezgelor-instance add` and a deploy.

| Piece | What |
|---|---|
| The release | `mix release` of the whole umbrella (root `mix.exs`, `releases:`): the website (portal), the auth server (6600), the realm server (23115), the world server (24000 and up) and the health API, in one Erlang VM. Built from a git tag (or any commit) and carrying `release_info.json` (see [What a release knows about itself](#what-a-release-knows-about-itself)) |
| Server | Debian 12 or Ubuntu 24.04 (a Hetzner cloud server), provisioned by [`deploy/provision.sh`](../../deploy/provision.sh) |
| Web | Caddy in front of each instance's portal, automatic TLS, one file per instance in `/etc/caddy/sites` |
| Database | Postgres 16 on the same server, one database per instance, dumped nightly |
| Mail | Resend, through Swoosh (`Swoosh.Adapters.Resend`) |
| Settings | `/etc/bezgelor/<instance>.env`, from [`deploy/env.example`](../../deploy/env.example); nothing secret is in the repository |

On the server (`<i>` is the instance name, for example `production` or `testing`):

| Path | What |
|---|---|
| `/opt/bezgelor/<i>/releases/<id>/` | installed releases, `<id>` = UTC build time and tag or commit, e.g. `20261019T120000Z-v1.0.0`; owned by root, read-only to the service |
| `/opt/bezgelor/<i>/current`, `/opt/bezgelor/<i>/previous` | symlinks to the running release and the one before it |
| `/etc/bezgelor/<i>.env` | the instance's settings and secrets (root:bezgelor, 0640) |
| `/var/lib/bezgelor/<i>/` | the service user's home for the instance: `tmp/` (the release's scratch directory), `data/` and `terrain/` (see [Game data](#game-data)) |
| `/var/lib/bezbuild/` | the build user's home: the toolchain, the working tree releases are built in, `tarballs/` (kept builds) |
| `/var/backups/bezgelor/<i>/` | the instance's database dumps |
| `/etc/caddy/sites/<i>.caddy` | the instance's web host name |
| `/usr/local/sbin/bezgelor-{release,instance,backup,health}` | the server-side tools ([`deploy/bin/`](../../deploy/bin)); each takes `--instance NAME` (or `BEZGELOR_INSTANCE`; the default is `production`) and `--dry-run` where it changes things |
| units | `bezgelor@<i>.service`, `bezgelor-backup@<i>.timer`, `bezgelor-health@<i>.timer` (templates in [`deploy/systemd/`](../../deploy/systemd)) |

## Runbooks

The four things you do most, in the order they are needed. Each is explained in the sections that follow.

### Deploy a tag to an instance

Cut the tag on the commit to ship (`git tag v1.0.1 && git push origin v1.0.1`), then, from a checkout:

```bash
deploy/deploy.sh --host <server> --instance production --dry-run deploy v1.0.1   # the commands, nothing sent
deploy/deploy.sh --host <server> --instance production deploy v1.0.1
```

This builds the tag on the server, installs it as `/opt/bezgelor/production/releases/<time>-v1.0.1`, migrates the
instance's database with the new release, switches `current`, restarts `bezgelor@production` and waits up to five
minutes for `/health`. If the new release is not healthy, `bezgelor-release` points `current` back at the release
that was running, restarts it and exits with an error (the database migrations are not undone: see
[Roll back](#roll-back)). The same build can be installed on another instance without building it again:
`bezgelor-release --instance testing install <id>`, then `activate <id>`.

Check afterwards: `deploy/deploy.sh --host <server> --instance production status` lists the releases with their tag
and commit and shows the health report.

A change that only touches logic can go out without the restart: `deploy/deploy.sh ... hot v1.0.1` classifies it,
loads the changed modules into the running instance and checks its health ([hot-deploy.md](hot-deploy.md), which
also covers the testing server).

### Roll back

```bash
deploy/deploy.sh --host <server> --instance production rollback
```

makes `previous` current again and restarts; run it again to go forward. It does not undo migrations. When the
newer release added a migration the older one cannot live with, undo it with the newer release *before* rolling back:

```bash
ssh root@<server> bezgelor-release --instance production eval 'BezgelorDb.Release.rollback(BezgelorDb.Repo, <version to return to>)'
deploy/deploy.sh --host <server> --instance production rollback
```

If that is not possible, restore the dump taken before the deploy (next runbook). Write migrations so the old
release can run on the new schema (add columns before using them, drop them a release later); then a rollback is
only a link switch.

### Restore a backup

```bash
ssh root@<server>
bezgelor-backup --instance production list
bezgelor-backup --instance production verify                       # prove the newest dump restores (scratch database)
systemctl stop bezgelor@production
bezgelor-backup --instance production restore /var/backups/bezgelor/production/production-20261019T033012Z.dump --yes
systemctl start bezgelor@production
```

`restore` first takes a dump of the current database, then drops and recreates the instance's database and loads the
dump. It refuses to run while the instance is up. Restoring onto a new server: provision it, `bezgelor-instance add`
the same instance name, copy the dump over, restore as above. The 2-Step Verification secrets in the dump are
encrypted with the old server's `CLOAK_KEY`: put that key in the new env file to read them, and rotate it as
described in [portal_production_checklist.md](../portal_production_checklist.md). A new `SECRET_KEY_BASE` signs
everyone out, which is intended.

### Add an instance

On the server (or `deploy/deploy.sh --host <server> add-instance NAME ...`):

```bash
bezgelor-instance --dry-run add testing --host test.example.org --cpu-weight 300 --memory-max 3G   # look first
bezgelor-instance add testing --host test.example.org --cpu-weight 300 --memory-max 3G
```

It chooses the next free website, health and world ports (4010, 4012, 24001 for the second instance), the next realm
id, a database `bezgelor_testing` with a fresh password and fresh secrets, writes `/etc/bezgelor/testing.env`, the
Caddy site, the unit and timers, and opens the world port in the firewall. Then: edit `/etc/bezgelor/testing.env`
(set `RESEND_API_KEY`), point `test.example.org` at the server in DNS, and `deploy/deploy.sh --host <server>
--instance testing deploy <tag or branch head>`. `bezgelor-instance list` shows what exists; `--help` lists the options
(`--realm-name`, `--public-address`, `--world-port` and so on).

A disposable test world that players reach from live's login (docs/design/test-world.md) is added with
`--disposable` (and usually `--no-website`): `INSTANCE_DISPOSABLE=1` and the handoff settings to fill in, no backup
timers, and a drop-in that makes the kernel kill it before live when the host runs out of memory. Its first start is
`deploy/deploy.sh --host <server> --instance NAME build <ref>` then `bezgelor-instance wipe NAME --release <id> --yes`
(drop, create and mark its database, then migrate, seed and start). `bezgelor-instance wipe NAME --yes` empties it
later; `bezgelor-instance remove NAME --yes` takes it off the server. Both refuse an instance that is not disposable,
one that runs the login servers, and a database that another instance names or that has tables but no disposable
marker.

Things to know about several instances on one host:

* **One instance runs the login servers.** The auth (6600) and realm (23115) servers are on for the instance created
  with `--auth` (the first one, by `provision.sh`) and off (`START_AUTH=off`, `START_REALM=off`) for the others.
  Each instance has its own database, so its accounts and its realm list are its own: a client that logs in through
  the production login servers sees production's realms. Reaching another instance with a stock client needs that
  instance on its own host or its own login ports (`--auth --auth-port N --realm-port N`, and a client that can be
  pointed at them); sharing one account database between instances is not built yet.
* **Limits.** `--cpu-weight` and `--memory-max` write a systemd drop-in so a busy instance cannot starve the others.
  Builds run under `nice` for the same reason. The release uses about 1.8 GB idle (measured 2026-10-19) per instance.
* **Node names.** Each instance's Erlang node is `bezgelor_<name>` (`RELEASE_NODE`), so `bezgelor-release remote`
  reaches the right one.

## 1. Provision the server

You need: a fresh Debian 12 (or Ubuntu 24.04) server you can reach as root over SSH with a key, and its public IPv4
(and IPv6) address. The release uses about 1.8 GB of memory idle, with the open-world zones started
(measured 2026-10-19); players and dungeon instances add to that, so take 8 GB or more for one instance. Building
on the server compiles the umbrella (and Erlang, the first time), so provisioning adds a 4 GB swap file when the
server has none.

From a checkout of this repository:

```bash
DOMAIN=bezgelor.com ACME_EMAIL=you@example.com deploy/deploy.sh --host <server address> provision
```

This copies `deploy/` to `/root/bezgelor-deploy` and runs `provision.sh` there (`INSTANCE=name` names the first
instance, default `production`; `INSTANCE=none` provisions the server only). Running it again is safe: each step
checks before it changes anything. It:

* installs Postgres 16 (from apt.postgresql.org), Caddy (from Caddy's repository) and mise (for the Erlang
  and Elixir versions pinned in `mise.toml`), plus the compilers Erlang needs;
* creates the users `bezgelor` (runs the releases, no login shell) and `bezbuild` (builds releases);
* turns on ufw with only 22 (rate-limited), 80 and 443 (TCP) open; each instance opens its own game ports, and the
  security updates install themselves (no automatic reboot). The portals, the health APIs, Postgres and Erlang distribution listen on loopback only;
* installs the tools and the systemd template units;
* keeps journald logs on disk for 30 days, at most 4 GB (log lines can carry players' IP addresses);
* writes `/etc/caddy/Caddyfile` (the global options and `import /etc/caddy/sites/*.caddy`) and reloads Caddy;
* creates the first instance with `bezgelor-instance add` (see above): settings with fresh secrets and
  `WORLD_PUBLIC_ADDRESS` set to the address of the interface the default route uses, the database, the web host
  name `DOMAIN` (with `www.DOMAIN` redirecting to it) and ports 6600, 23115 and 24000.

Then, on the server, edit `/etc/bezgelor/production.env`:

* set `RESEND_API_KEY` (the release refuses to start without it);
* check `WORLD_PUBLIC_ADDRESS` is the server's public IPv4 address;
* optionally set `DISCORD_INVITE_URL`, `DISCORD_CLIENT_ID` and `DISCORD_CLIENT_SECRET` (Discord account linking:
  the community bot's existing application, see [design/discord-link.md](../design/discord-link.md)) and the others
  listed in `env.example`.

Other systemd distributions: the four tools need bash, systemd, curl, jq, rsync, tar and the Postgres client
tools, and nothing distribution-specific beyond the apt repositories `provision.sh` adds. `provision.sh` checks for
Debian 12 or Ubuntu 24.04 (`FORCE=1` skips the check, and the package names are then your problem; this has not been tried).
The production go-live uses Debian 12, its cloud-init file is [`deploy/production/cloud-init.yaml`](../../deploy/production/cloud-init.yaml).

## 2. DNS

At the domain's DNS provider, for each instance's host name:

| Name | Type | Value |
|---|---|---|
| `bezgelor.com` | A | the server's IPv4 address |
| `bezgelor.com` | AAAA | the server's IPv6 address (optional; the game itself is IPv4 only) |
| `www.bezgelor.com` | A / AAAA | the same addresses (or a CNAME to `bezgelor.com`) |
| `test.bezgelor.com` | A / AAAA | the same, for an instance with its own host name |
| Resend's records | TXT / MX / CNAME | in Resend's dashboard (Domains, bezgelor.com): the DKIM key, the SPF and MX records of the `send` subdomain used as the return path, and optionally DMARC. Copy them exactly as Resend shows them, then press Verify there |

Caddy obtains the certificates by itself once the A/AAAA records point at the server; until then it
retries, and the website is not reachable over HTTPS. Mail is sent from `noreply@bezgelor.com`
(`BezgelorPortal.Notifier`), so the domain must be verified in Resend before sign-up emails go out.

The game client reaches the login server by name (`bezgelor.com`, port 6600) and is then sent to the world
server by address (`WORLD_PUBLIC_ADDRESS`, the instance's world port), so the A record and that variable must agree.

## 3. Deploy

```bash
deploy/deploy.sh --host <server address> deploy                      # HEAD, to production
deploy/deploy.sh --host <server address> --instance testing deploy   # HEAD, to the instance "testing"
deploy/deploy.sh --host <server address> deploy v0.2.0               # a tag, or any ref
```

What happens:

1. `release_info.json` is made from the ref (see below) and the committed tree at the ref is sent to the server
   (`git archive`, with that file added; uncommitted changes are never deployed), along with the current
   `bezgelor-release`.
2. `bezgelor-release build` copies it into the build user's working tree (dependencies and `_build` are
   kept between deploys, so only what changed compiles again), installs Erlang and Elixir with mise if
   needed (the first time takes a while: Erlang is compiled), and runs
   [`deploy/build-release.sh`](../../deploy/build-release.sh) at low priority: prod dependencies, the portal's
   minified and digested assets, the game data compiled into the release (`mix bezgelor_data.compile`), and the
   release. The release is unpacked into
   `/opt/bezgelor/<i>/releases/<id>`, and its tarball is kept in `/var/lib/bezbuild/tarballs` so another instance
   can install it (`bezgelor-release --instance <other> install <id>`) without a second build. The build's output is
   kept in `/var/lib/bezbuild/build-<id>.log`.
3. `bezgelor-release activate` checks the settings (a `REPLACE_ME` stops it), runs the new release's migrations
   (`BezgelorDb.Release.migrate/0`) and seeds (`BezgelorDb.Release.seed/0`: permissions, roles and this instance's
   realm row from `WORLD_PUBLIC_ADDRESS`, `WORLD_PORT`, `REALM_ID` and `REALM_NAME`), points `current` at it and
   `previous` at the old one, restarts `bezgelor@<i>.service` and waits up to five minutes for `/health` to
   answer. When it does not (or the unit fails), `current` and `previous` are put back, the old release is
   restarted, and the command fails with the reason; the database is as the new release's migrations left it.
4. All but the five newest releases are deleted (never `current` or `previous`).

The instance's website and game are down for the restart, and its players are disconnected. Migrations run while
the old release is still serving, so write them to be safe for the old code.

`--dry-run` on `deploy.sh` prints the commands it would run on the server and sends nothing (it does not connect).
On the server, `bezgelor-release --instance <i> --dry-run activate <id>` prints the migrations, link switches and
restart it would make.

`--local` builds on your own machine and uploads the release instead. Use it only from a machine running
the same OS as the server: a release contains an Erlang runtime linked against the build machine's
system libraries, so a release built on another distribution may not start on the server's distribution.

### What a release knows about itself

`deploy/release-info.sh` writes `release_info.json` into the release: its version, the tag on the commit (or none),
the full commit, the build time, the closest earlier tag and how many commits lie between, and the hashes of the
commit and its ancestors (the newest 2000; `truncated` says when the history is longer). `deploy.sh` makes it where
git is (the archive sent to the server has no history); `build-release.sh` makes it in a checkout. The server reads
it through `BezgelorWorld.ReleaseInfo`.

This is what answers "is the fix for this bug report in the running server?" (the retest queue,
[bug-reports.md](../design/bug-reports.md)) with no git on the server: `BezgelorWorld.BugReport.Deploy` looks the
bug's `fix_commit` up in the release's list. A commit older than the list, or a release without the file, falls
back to "the server started after the bug was closed"; in development, with no file, git is asked as before.
`bezgelor-release status` shows each release's tag, commit and build time.

### The first deploy

After the first deploy, sign up on the website, then make your account an administrator:

```bash
ssh root@<server> bezgelor-release --instance production eval 'BezgelorDb.Release.grant_role("you@example.com", "Super Admin")'
```

### Game data

The release carries `apps/bezgelor_data/priv/data` as it is in the checkout it was built from. Tables
extracted from a client ([tools/extract/README.md](../../tools/extract/README.md)) are not in the public
repository; when the build checkout lacks them, copy your extracted tables to the server, and the terrain
heights and floors of buildings if you have them:

```bash
rsync -a --chown=bezgelor:bezgelor <your data dir>/ root@<server>:/var/lib/bezgelor/production/data/
rsync -a --chown=bezgelor:bezgelor <your terrain dir>/ root@<server>:/var/lib/bezgelor/production/terrain/
ssh root@<server> systemctl restart bezgelor@production
```

The large tables are compiled at build time into `priv/compiled` of `bezgelor_data`, next to a manifest that records
the SHA-256 of each source file, and the release ships them. The service never writes into its release (the unit's
`ProtectSystem=strict`): at start the server checks the manifest against the sources it reads, and uses the compiled
tables when they match. If they are missing or stale, and the directory is not writable, the start fails and the
log names the directory. The fix is to build the release with `deploy/build-release.sh`. Extracted tables copied to
`/var/lib/bezgelor/<i>/data` make the server compile into `/var/lib/bezgelor/<i>/data/.cache` at its next start,
which is writable. `BEZGELOR_COMPILED_DIR` names another directory for the compiled tables (the first start compiles
into it when it is writable). Development and tests compile into the checkout as before, on the first start after a
change.

(`BEZGELOR_DATA_DIR` and `BEZGELOR_TERRAIN_DIR` in the env file point there.) These files and the releases
built with them stay on the server; they are never published or offered for download.

A release can need tables that an older extractor did not write, or wrote differently. The server starts with the older
ones too, and the changes that need the new ones then do nothing. Check the folder after copying and before the new
release starts:

```bash
python3 -I tools/extract/check_tables.py /var/lib/bezgelor/production/data && echo "start the release now"
```

It prints one line for each check and ends with an error, the tables to extract again and what to do, when one of them is
not right. It also notices a table that was copied with its old date, which the server would not read while the compiled
copy in `.cache` is newer; `touch` the file then.

## 4. Operate

* **Update:** when upgrading an existing instance to the spell cast, shared cooldown, ability
  charge and threat-control fixes, refresh `Spell4Casting.json`, `Spell4Aura.json`, `spells.json`,
  `Spell4CCConditions.json` and `CCStateAdditionalData.json` from client build 16042. With the
  unpacked tables, this command refreshes just those five files. For a fresh install, use the
  [full extraction guide](../../tools/extract/README.md) instead.

  ```bash
  python3 -I tools/tbl_extractor/extract_game_data.py "<unpacked>/DB" "<output dir>" \
      --only Spell4Casting Spell4Aura Spell4.tbl Spell4CCConditions.tbl CCStateAdditionalData.tbl
  ```

  Copy all five exports to the instance's `BEZGELOR_DATA_DIR` as described under
  [Game data](#game-data), then deploy again (section 3), which restarts the server. The
  regenerated `spells.json` links spells such as Shatter Impairment to their rules in
  `Spell4CCConditions.json`. Adding the rule table alone does not update an older spell export.
  `CCStateAdditionalData.json` supplies Intimidate's threat match and the Taunt and Pacify damage
  multipliers. Without it, eligible targets still receive the control states, but those threat
  and damage adjustments do not apply. Older casting data keeps the previous vital checks.
  Without the newest `Spell4Aura.json`, cooldown reduction also shortens the cooldowns of gadgets,
  potions, innates and path abilities. Older aura data leaves shared cooldown timers off, and older spell data restores only one
  charge per interval.

  For creatures to fight with the weapons they hold, `ModelEvents.json` needs its `itemweapons` table. Write the file
  again with `python3 -I tools/extract/extract_all.py --client-dir <install>/Patch --out <output dir>` (it writes the
  other tables too) and copy it to the instance in the same way.

  For undyed armor to show its default colors, `items.json`, `ItemColorSet.json` and `ItemDisplayDye.json` need the
  color sets of the items. With older tables the server starts, armor stays without these colors, 25 pieces that name
  a model of another slot show it, and the only sign is a warning in the log that `ItemColorSet.json` could not be
  loaded. Write the three files again:

  ```bash
  python3 -I tools/tbl_extractor/extract_game_data.py "<unpacked>/DB" "<output dir>" \
      --only Item2.tbl ItemColorSet.tbl ItemDisplayDye
  ```

  Copy them to the instance in the same way, then `touch` and check them on the server before the restart. The server
  keeps its parsed copy of a file unless the file is newer, so a copy that kept its old file time would leave the old
  tables in use, and the checks would still pass. The four `jq` commands print 319, 5, 341 and 26:

  ```bash
  cd /var/lib/bezgelor/<i>/data
  touch items.json ItemColorSet.json ItemDisplayDye.json
  jq '.items[] | select(.id == 447 or .ID == 447) | .color_set_id' items.json
  jq '.items[] | select(.id == 47492 or .ID == 47492) | .display_type_id' items.json
  jq '.itemcolorset | length' ItemColorSet.json
  jq '[.itemdisplaydye[] | select(.itemColorSetId > 0)] | length' ItemDisplayDye.json
  ```

  The first start after that compiles `items.json` again into `data/.cache`, which has to be writable for the service.

* **Status:** `deploy/deploy.sh --host <server> --instance <i> status` lists the releases (current and previous
  marked, with tag and commit), the service state and the health report; `bezgelor-instance list` shows every
  instance.
* **Settings only:** edit `/etc/bezgelor/<i>.env`, then `systemctl restart bezgelor@<i>`.
* **Grafana in the admin area:** `GRAFANA_UPSTREAM` and `GRAFANA_PATH` in the env file, then
  `bezgelor-instance add` again for the Caddy route; Grafana's own settings and firewall rule are in
  [observability.md](../observability.md#grafana-in-the-admin-area).
* **A new version of the Caddy site:** a deploy does not change `/etc/caddy/sites/<i>.caddy`. When
  `deploy/caddy-site.tmpl` has changed, copy the new template to `/usr/local/share/bezgelor/caddy-site.tmpl` on the
  server, then run `bezgelor-instance add <i> --host <site>` again with the options the instance was created with
  (`--www`, `--auth`): it keeps the settings file, writes the site again, checks it and reloads Caddy; the game server
  is not restarted. Changes made by hand in the site file are lost, so compare first. Or copy only the changed block
  into the site file (put the host name and `PORT` in place of `@HOST@` and `@PORTAL_PORT@`), then
  `runuser -u caddy -- caddy validate --adapter caddyfile --config /etc/caddy/Caddyfile` and `systemctl reload caddy`.
  A site file from before `http://<site>` had a block of its own redirects the game client's crash reports, and they
  are lost. Before such a site file gets that block, deploy the release whose privacy page has the section "Crash
  reports" (`https://<site>/privacy#crash-reports`) and which deletes the reports after 90 days. The block starts
  the collection, so it comes last:
  1. deploy the release, and check that the page shows the section;
  2. then change the site file as above, check it and reload Caddy;
  3. check with `curl -s -o /dev/null -w '%{http_code}\n' -X POST http://<site>/errors.php` (200, and nothing is
     kept, because the request has no report), and the same with another path (308).
* **Stop and restart** only with `systemctl stop|restart bezgelor@<i>`, never `kill -9`: a clean stop logs players
  out and saves the queued player progress first, and can take up to the unit's `TimeoutStopSec` (three
  minutes) on a slow disk. What a crash costs, and the settings:
  [Stopping the server](../community/self-hosting/README.md#stopping-the-server-and-what-a-crash-costs).
* **Logs:** `journalctl -u bezgelor@<i> -f` (Caddy's access log: `/var/log/caddy/`).
* **A shell in the running server:** `bezgelor-release --instance <i> remote` (on the server; IEx attached to the node).
* **Roll back:** see the runbook above.

## 5. Backups

`bezgelor-backup@<i>.timer` runs `bezgelor-backup --instance <i> dump` every night at about 03:30 (within 15 minutes,
so instances do not all start together): a `pg_dump` in custom format of the instance's database (the one named by its
`DATABASE_URL`) to `/var/backups/bezgelor/<i>/<i>-<time>.dump`, checked by reading its table of contents. After a good
dump, dumps older than 14 days are deleted (`BACKUP_KEEP_DAYS`), but the newest three are always kept
(`BACKUP_KEEP_MIN`). Retention, the backup directory and the copy command can be set for every instance in
`/etc/bezgelor/backup.env` and overridden for one in `/etc/bezgelor/<i>.backup.env`.

**Off-server copies** are made by `bezgelor-offsite`: each good dump is encrypted by restic and copied to a Storage
Box over SFTP (`OFFSITE_SFTP_*`) or an S3-compatible store (`OFFSITE_S3_*`), set in `/etc/bezgelor/offsite.env`, and
the copies are kept 7 daily, 4 weekly and 12 monthly. `BACKUP_COPY_COMMAND=/usr/local/sbin/bezgelor-offsite put` in `/etc/bezgelor/backup.env` turns
it on. `bezgelor-offsite init`, `list`, `check`, `fetch INSTANCE DIR` and `verify INSTANCE` are the other commands
(the header of [`deploy/bin/bezgelor-offsite`](../../deploy/bin/bezgelor-offsite) lists them). The production
setup is in [production-go-live.md](production-go-live.md), step 9. Turning on Hetzner's own server backups as well
is optional.

```bash
bezgelor-backup --instance <i> dump                 # a dump now (also: before anything risky)
bezgelor-backup --instance <i> list
bezgelor-backup --instance <i> verify               # restore the newest dump into a scratch database, count rows, drop it
bezgelor-backup --instance <i> --dry-run dump       # what it would do
```

Run `verify` after setting an instance up and from time to time, so the backups are known to restore. Restoring is
in the runbook above.

**The chat log archive.** The game deletes chat log rows after `CHAT_LOG_RETENTION_DAYS` (production: 30).
Before that, `bezgelor-chat-archive@<i>.timer` (00:20 UTC) runs `bezgelor-chat-archive --instance <i>`. It writes each
of the last two whole UTC days to `<BACKUP_DIR>/chat-archive/<i>/<year>/<i>-chat-<day>.csv.gz` (root only), then
copies it off the server with `bezgelor-offsite archive chat-<i> FILE`. Each copy is a restic snapshot tagged
`chat-<i>` only. `bezgelor-offsite prune` forgets only dump snapshots (tag `bezgelor`), so the archive is kept for
good. Nothing deletes the local copies either. Running it again for a day is safe. Pass days to backfill:

```bash
bezgelor-chat-archive --instance <i> 2026-12-06 2026-12-07   # archive these days now
bezgelor-offsite archive-list chat-<i>                        # what is off the server
```

The archive holds whispers. Treat it like the database: root only, for moderation.

## 6. Health and alerts

The health API answers `GET http://127.0.0.1:<API_PORT>/health` on the server ([observability.md](../observability.md#health)):
the auth, realm and world listeners (a server switched off reads "disabled", not down), the database, zone ticks,
saving player progress (`write_behind`) and the active alert rules; HTTP 503 when down. It is not exposed to the internet.
A lag in saving player progress or a dropped save is an alert, so the report is "degraded".

`bezgelor-health@<i>.timer` runs `bezgelor-health --instance <i>` every minute. It checks `/health` and the website's
front page, writes the result to the journal (`journalctl -u bezgelor-health@<i>`), and on a change of state (ok,
degraded, down) logs a warning or error. A failure counts as down only when the next check fails too, so a
deploy's restart is not reported, and nothing is reported while the instance is stopped or stopping on purpose.
Crashes are restarted by systemd (`Restart=on-failure`); after five failed starts in ten minutes it stops
trying (`systemctl reset-failed bezgelor@<i>` after the fix).

**Where alerts go.** `bezgelor-health` hands every change of state to `/usr/local/sbin/bezgelor-notify`
(installed by `provision.sh`), and the backup and restore-test units call it when they fail
(`OnFailure=bezgelor-failure@%n.service`). The notifier posts to the destinations in `/etc/bezgelor/notify.env`
(an ntfy topic, a Discord webhook, a JSON webhook; template
[`deploy/production/notify.env.example`](../../deploy/production/notify.env.example), mode 0600). With none
configured it only logs, so the journal is then the only record. Test it with
`bezgelor-notify degraded ok "test alert"`. Another command can replace it:
`ALERT_COMMAND=/path/to/command` in `/etc/bezgelor/alert.env` (every instance) or `/etc/bezgelor/<i>.alert.env`
(one); it is called as `command <state> <previous state> <summary>`.

### The admin API (game-master actions for the Discord bot)

A second listener of the API app, `BezgelorApi.Admin.Router`, offers four actions to tools on the same host and
nothing else: move a character to safety (its bind point, else its faction's capital, else its starting place),
mail a character an item from the Game Master, list a character's removed mail, and send a removed mail's contents
again. It listens on **127.0.0.1 only** (`ADMIN_API_PORT`, 4004) and only when `ADMIN_API_TOKEN` (32 or more
characters) and `ADMIN_API_ACCOUNT_ID` (the account every action is audited under, in the portal's audit log) are
set in the instance's env file; without them it does not start. Requests carry `authorization: Bearer <token>`;
30 a minute. The Discord status bot's owner commands are its client (`tools/community/discord_testers/README.md`).

```
openssl rand -hex 32        # the token: into the env file here and the bot's env file, nowhere else
```

## 7. Players: connecting a client

We distribute no client files. Players use their own WildStar client (build 16042) and point it at the
server with command-line arguments, from the client's `Client64` folder:

```
WildStar64.exe /auth bezgelor.com /authNc bezgelor.com /lang en /patcher bezgelor.com /SettingsKey WildStar /realmDataCenterId 9
```

[`tools/Bezgelor Launcher.bat`](../../tools/Bezgelor%20Launcher.bat), served from the website at `/downloads/bezgelor-launcher.bat` and linked from the website's
Get Started page, does exactly this for a client in the default folder. They log in with the email and
password of the account they made on the website and pick the realm (`REALM_NAME`). The firewall must let
them reach 6600, 23115 and the world port over TCP.

## Environment variables

[`deploy/env.example`](../../deploy/env.example) lists every variable the release reads at runtime
(`config/runtime.exs` and the apps), with what each does. Required: `DATABASE_URL`, `SECRET_KEY_BASE`,
`CLOAK_KEY`, `PHX_HOST`, `WORLD_PUBLIC_ADDRESS` (an IPv4 address) and `RESEND_API_KEY`; the release refuses
to start without them. The per-instance ones, filled in by `bezgelor-instance add`: `PORT`, `API_PORT`, `METRICS_PORT`, `WORLD_PORT`,
`AUTH_PORT`, `REALM_PORT`, `START_AUTH` and `START_REALM` (`off` leaves the login and realm servers to another
instance), `REALM_ID`, `REALM_NAME` and `RELEASE_NODE`.

## Building and running a release elsewhere

```bash
deploy/build-release.sh                       # prints the tarball: _build/prod/bezgelor-<version>.tar.gz
mkdir /tmp/bez && tar -xzf _build/prod/bezgelor-*.tar.gz -C /tmp/bez
set -a; . ./my.env; set +a                    # the variables above
/tmp/bez/bin/bezgelor eval "BezgelorDb.Release.migrate()"
/tmp/bez/bin/bezgelor start                   # PHX_SERVER=true starts the website too
```

## Tests of the tools

`deploy/test/run.sh` runs the release, instance, backup, off-server copy, DNS check, health and release-info scripts
against a scratch directory with stand-ins for systemctl, curl, psql, ufw, restic and dig: argument handling, dry runs,
the activate/roll-back/prune flow, port and realm-id allocation, the rendered settings and Caddy site, backup
retention, the copy and restore commands. It installs nothing and needs bash, git, jq and tar. It does not run real
systemd, Postgres, Caddy or restic; the first deploy of a new server is the real test of those. The release-info
reader and the fix-deployed check have ExUnit tests (`apps/bezgelor_world/test/bug_report/release_info_test.exs`).
The runtime configuration of a production release (the refusals, the variables it reads at start) has ExUnit tests in
`apps/bezgelor_portal/test/bezgelor_portal/runtime_config_test.exs`.

Hot deploy ([hot-deploy.md](hot-deploy.md)): `run.sh` also runs `bezgelor-release hot` (the release comparison, the
load, the health and build check, the reload of the previous modules) and `bezgelor-deploy-hot` (classification, dry
run, the restart path); `python3 -m unittest discover -s tools/deploy -p 'test_*.py'` tests the classifier;
`apps/bezgelor_core/test/bezgelor_core/hot_load_test.exs` and `apps/bezgelor_world/test/bezgelor_world/hot_deploy_test.exs`
test the loader; `deploy/test/hot-load-node.sh` loads a module into a throwaway named node over loopback distribution.
None of them runs a real release or a real testing server.

`deploy/test/rehearse-release.sh` is the rehearsal of the production release on one machine, against a throwaway
database (`REHEARSAL_ADMIN_URL` must be a Postgres URL that may create databases). It builds the release (or takes
`--tarball`), runs it with production settings and fresh secrets, and checks what [production-go-live.md](production-go-live.md)
says it checks. It never touches a server or a domain. Run it on a machine that is not the production server.
