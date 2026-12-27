# Test world

A test world is a second, disposable world that players reach with their live account: they log in to live as
always, and the client's **Change Realm** button on the character select screen offers both realms, in both
directions. The test world has its own database, migrations, game data and release, and runs a different build from
live. It can be wiped at any time. Identity and bans pass from live to the test world, one way; coins, unlocks,
tester tools and everything played there stay there.

The two servers are coupled only by a small signed HTTP contract, the **handoff** (version 1, below). With none of its
settings a server behaves exactly as before: no listener, no route, no change to login or the world.

The switch both ways (live to test world, back, and across again) is covered by a two-node test that drives the
real login, realm and world packets with the headless client (`apps/bezgelor_api/test/handoff_two_node_test.exs`).
It has not yet been run with the real client.

## Set it up (both on one host)

1. Make a secret, used by both servers: `openssl rand -hex 32`.
2. On **live**, add to its settings file (`/etc/bezgelor/production.env`) and restart it:

   ```
   REALM_HANDOFF_SECRET=<the secret>
   HANDOFF_REALMS=2
   # HANDOFF_LISTEN=127.0.0.1:4003   (the default; never a public address)
   ```

3. Create the test world (no `--auth`: it runs no login servers; `--no-website`: its accounts have no password to sign
   in to a website with):

   ```
   bezgelor-instance add arboria --host <a host name> --world-port 24001 --realm-id 2 --realm-name Arboria \
     --disposable --no-website --memory-max 3G --cpu-weight 50
   ```

   `--disposable` writes `INSTANCE_NAME=arboria` (the instance's name), `INSTANCE_DISPOSABLE=1`,
   `HANDOFF_URL=http://127.0.0.1:4003` and `REALM_HANDOFF_SECRET=REPLACE_ME` into `/etc/bezgelor/arboria.env`, enables no
   backup timers, and adds a drop-in that makes the kernel kill the test world before live when the host runs out of
   memory. `INSTANCE_DISPOSABLE=1` makes it a disposable test world: every account holds Tester there by default (never
   stored), sign-up is closed, and the guard rails below apply.
4. In `/etc/bezgelor/arboria.env` set `REALM_HANDOFF_SECRET` to the same secret and `RESEND_API_KEY`, and add
   `STOREFRONT_MODE=free`. `wipe` and `activate` refuse while a setting still says `REPLACE_ME`.
5. Build a release for it without activating it: `deploy/deploy.sh --host <server> --instance arboria build <ref>`
   (it prints the release id).
6. Start it for the first time: `bezgelor-instance wipe arboria --release <id> --yes`. It drops and creates the test
   world's database, marks it disposable with that release (`bezgelor-release mark-disposable`, which runs
   `BezgelorDb.Release.mark_disposable/0`), then activates the release (migrate, seed, start, wait for `/health`), in
   that order. A test world refuses to migrate or start on a database without the marker, and the marker is set only
   on a database with no tables (live's never qualifies), so a settings file copied from live cannot reach live's
   database. Later releases: `deploy/deploy.sh --host <server> --instance arboria deploy <ref>`.
7. Add the test world to live's realm list (its public IPv4 address and world port), gated (see "Who may enter"):

   ```
   bezgelor-release --instance production eval \
     'BezgelorDb.Release.put_realm(2, %{name: "Arboria", address: "<public IPv4>", port: 24001, required_permission: "testing.enter"})'
   ```

8. Check both sides: `curl -s 127.0.0.1:<API_PORT of arboria>/health | jq .handoff` shows `"status": "open"`, and live's
   shows `"role": "live"`. Within 30 seconds live's realm list shows the test world online.
9. In the client: log in, **Change Realm**, pick the test world, enter. On its character select, **Change Realm**
   and pick live.

On two hosts, live's `HANDOFF_LISTEN` is its address on a private link (WireGuard, or a firewall rule that admits only
the test host), and the test world's `HANDOFF_URL` points there. Never publish the listener.

## Wipe and reseed

```
bezgelor-instance --dry-run wipe arboria        # look first
bezgelor-instance wipe arboria --yes            # or --release <id>: start a newly built release on the empty database
```

It stops the test world, drops and creates its database, marks the new database disposable, and starts the release
again (`activate`: migrate, seed the roles and its realm row, wait for `/health`). Live's realm row for it is
untouched; it shows offline for the minute this takes. Accounts come back as players enter; live's realm row in the
test world's list comes back from `hello`. Staff roles on the test world are granted again with
`bezgelor-release --instance arboria eval 'BezgelorDb.Release.grant_role("<email>", "Admin")'`.

Wipe whenever a new test build's migrations cannot apply to the data there, when the data it relies on changed shape,
or at any other time. Before changing anything, `wipe` refuses an instance without `INSTANCE_DISPOSABLE=1`, any
instance that runs the login servers, a database that another instance's settings file names, a database that has
tables but no disposable marker (it may be live's), and a settings file that still says `REPLACE_ME`.

## Turn it off

1. Remove the test world from live's list: `bezgelor-release --instance production eval 'BezgelorDb.Release.remove_realm(2)'`.
2. Take it off the server: `bezgelor-instance --dry-run remove arboria`, then `bezgelor-instance remove arboria --yes`
   (stops and disables its units, drops its database and role, deletes its settings, releases, home, drop-ins and
   firewall rule; the same refusals as `wipe`). Or only stop it: `systemctl disable --now bezgelor@arboria`.
3. Optionally remove `REALM_HANDOFF_SECRET` and `HANDOFF_REALMS` from live's settings file at live's next restart: the
   listener is gone then. Left in place it listens on loopback only and admits nobody without a realm row.

## Troubleshooting

| Symptom | Cause | Where to look |
|---|---|---|
| The test world shows offline in live's list | its world port is closed: the gate refused to open it | test world `/health` `.handoff`; its log `[Handoff] live refuses this world (...)`: `{:refused, 401}` the secrets differ or its realm id is not in `HANDOFF_REALMS`; `{:refused, 404}` the handoff is off on live; `{:version, 1, [...]}` live speaks other contract versions; `:unavailable` live's listener does not answer (retried every 15 s) |
| Picking the test world returns the client to the login screen or hangs | the test world refused the entry | its log `World authentication failed: ...`: `:invalid_session` (the key expired after 30 minutes or was used), `:account_banned`, `{:account_suspended, days}`, `:account_deleted`, `:not_permitted` (the account lacks the realm's required permission on live), `:handoff_unavailable` (live's listener did not answer within 3 seconds) |
| The test world shows Standby, or picking it shows "... is open to testers only." | the realm row requires a permission the account does not hold for that realm | live's log `RealmSelectHandler: realm ... refused for account N: lacks testing.enter`; the audit log action `realm.entry_denied`; the account's roles ("Who may enter") |
| The test world does not start: `refusing to start: ...` | a guard rail (below) | the message names the setting: `INSTANCE_DISPOSABLE=1` missing, the database not marked disposable (or `DATABASE_URL` names live's), login servers on, `HANDOFF_REALMS` set |
| The test world shows offline and its log says `live refuses this world (:same_database)` | its `DATABASE_URL` names live's database | the test world's settings file |
| Picking live on the test world does nothing | live refused the way back | its log `RealmSelectHandler: return to ... refused`: `:no_return_ticket` (the test world restarted since the player entered, or more than a day passed: exit and log in again, which always lands on live), `banned` or `suspended`, `:handoff_unavailable` |
| Live's log shows `[Handoff] refused ... bad_signature` or `bad_timestamp` | a wrong secret, or the clocks of the two hosts differ by more than 60 seconds | both settings files; `timedatectl` |

## How it works

### The switch

* **Live to the test world.** Live's Change Realm lists every row of live's `realms` table (a gated row shows Standby
  to an account that may not enter it, "Who may enter"), stores a fresh session key in the account and sends `ServerNewRealm` with the test world's address. The client presents that
  key to the test world, which does not know it and asks live (`redeem`). Live spends the key (one `UPDATE`, so it
  works once and no longer enters live's own world), checks deletion and bans as its own login does, and answers with
  the account's id, email and whether the email is verified, plus a return ticket. The test world copies the account
  into its own database **with live's id** (the client keeps using that id), with a salt and verifier that no login
  can ever match, stores the key as any session key, and goes on as after any world login.
* **The test world to live.** At start the test world's gate calls `hello` and writes live's realm into its own
  `realms` table, so its Change Realm lists live. Picking it calls `return` with the ticket; live checks it and the
  account's standing and issues a fresh live session key, which the test world sends in `ServerNewRealm`. The client
  enters live's world as after any switch.
* **Bans.** Checked by live at each entry (`redeem`) and each way back (`return`). Every 60 seconds the test world asks
  live for the standing of the players in its world (`standing`) and disconnects the banned, suspended and deleted.
  A ban set on the test world is local to it and gone at the next wipe.

### The contract, version 1

All calls go from the test world to live, under `/internal/handoff/v1/`, on live's private listener.

| Call | Request | Answer |
|---|---|---|
| `GET hello` | none | 200 `{versions, realm: {id, name, address, port, flags, type}, database}` (`database`: live's database fingerprint, added in 1.1.6) |
| `POST redeem` | `{email, session_key (32 hex), account_id}` | 200 `{account: {id, email, email_verified}, standing: "ok", return_ticket}`; 403 `{standing: "banned"}`, `{standing: "suspended", days}` or `{standing: "not_permitted"}` (1.1.6, the entry gate); 404 unknown, expired, used or mismatched key; 410 deleted |
| `POST return` | `{account_id, return_ticket}` | 200 `{session_key, realm}`; 403 banned or suspended; 404 bad ticket; 410 deleted |
| `POST standing` | `{account_ids}` (at most 500) | 200 `{standing: {"<id>": "ok" \| "banned" \| "suspended" \| "deleted" \| "unknown" \| "not_permitted"}}` |

**Versioning.** The path carries the major version. Within v1 only additions are allowed (new optional fields, new
calls); both sides ignore fields they do not know. Removing, renaming or retyping a field, or changing what a status
means, is v2. A test world whose version is not in live's `hello` keeps its world port closed, so live's realm
monitor lists it offline and nobody is sent into a world that would turn them away. A v2 is introduced live first:
live answers v1 and v2 side by side, then test builds move to v2, then v1 is removed from live.

### Security

* **Exposure.** The listener exists only when live has `REALM_HANDOFF_SECRET` (at least 32 characters) and
  `HANDOFF_REALMS`. It binds `127.0.0.1:4003` by default, separate from the website and the health API. A test world
  never opens a connection that live must answer for live to work: live never calls the test world (apart from the
  realm monitor's existing TCP probe of its world port).
* **Authentication.** Every request carries `x-handoff-realm`, `x-handoff-ts` (Unix seconds) and `x-handoff-sig`, the
  HMAC-SHA256 of `METHOD \n path \n realm \n ts \n body` under the shared secret, compared in constant time. Live
  refuses an untrusted realm id, a timestamp more than 60 seconds off and a wrong signature with the same `401` body,
  whatever failed. The caller's realm id and the body are signed, so a captured request cannot be altered or passed
  off as another realm's.
* **Replay.** Live remembers the signature of every `POST` for two minutes (longer than the timestamp window) and
  refuses the same signed request a second time. A replayed `redeem` would anyway find the key spent. `hello` changes
  nothing and is not tracked.
* **What a compromised test world can do.** With the secret it can redeem keys that clients bring it (only players who
  chose to switch), and mint live sessions only through `return` tickets, which live signs with a key derived from its
  own `SECRET_KEY_BASE` that the test world never sees, bound to one account and one realm and valid for a day: never
  for an account that did not cross to it. It never sees a password, a verifier or any other session key. `standing`
  tells it whether given account ids are banned.
* **Enumeration.** `redeem` answers the same 404 for a wrong key, email or id, and needs a 16-byte key that live issued
  in the last 30 minutes. `standing` is limited to 500 ids per call and to callers holding the secret.
* **Limits.** Live: 50 requests per second per peer address for each kind of call, entries (`hello`, `redeem`),
  the sweep (`standing`) and the way back (`return`) counted apart, so a flood of entries never stops the sweep (429
  after); bodies up to 64 KB (413 after). The test world: every unknown key on its world port would become a
  `redeem`, so it sends at most 5 per client address in 10 seconds and 20 a second in all (`entry_limit`,
  `entry_global_limit` in the handoff settings) and refuses the rest itself (`:handoff_rate_limited`). The test world's
  calls time out after 3 seconds and are never retried.
* **Logging.** One line per request: the call, the caller realm, the status, the account id. Refusals name the reason
  and the peer address; floods are not logged line by line. Never an email, a session key, a ticket, a signature or the
  secret.

### What is copied and what stays

| Item | On the test world |
|---|---|
| Account id, email, email verified | copied at every entry |
| Password, 2-Step Verification | never copied; the test world has no login server |
| Bans and suspensions | live's checked at entry, at the way back and every 60 seconds; local ones end with a wipe |
| Tester tools | everyone holds Tester (`INSTANCE_DISPOSABLE=1`, or `INSTANCE_NAME=testing`), never stored; with the entry gate on, everyone there came through it |
| Store, coins, unlocks | the free store (`STOREFRONT_MODE=free`) grants them there |
| Characters, items, mail, guilds, market, housing, achievements, bug reports | the test world's own |

Nothing is ever written to live by the test world: live's only writes are its own session key columns, and an audit
row when its entry gate refuses a `redeem`.

### Known limits

* Each realm's list shows 0 characters on the other realm.
* The return ticket lives in the test world's memory: after a restart of the test world, a player already there exits
  and logs in again (which always lands on live).
* What the client draws for a Standby realm, and what it does with a realm select it cannot honour, are not verified
  on the real client. The refusal is a realm broadcast, so the player sees the message in either case.
* A world that refuses a `ClientHelloRealm` closes the connection without an answer, on live as on the test world; what
  the real client shows then is not verified.

## Who may enter (the entry gate)

Live's realm row for the test world names the permission an account must hold to enter, `testing.enter`. The gate
fails closed: while the handoff is on, a trusted test world with no row on live, or a row without a requirement,
admits nobody (live logs `realm N has no entry gate on live ... nobody is admitted`) and the sweep empties it. Every
account still sees the test world in Change Realm; live checks the permission, for the test world's realm id, at
three doors:

* **Change Realm list:** the row is listed for everyone. For an account without the permission it shows **Standby**
  instead of Up: the client's realm list has no "locked" mark (its entries carry the name, population, status, PvP
  type and character count only).
* **Change Realm select:** a pick is refused: no key is issued, live logs a warning and writes an audit row
  (`realm.entry_denied`, one a minute per account, counted). The player is told in game with a realm broadcast to
  that session, medium tier: "Arboria is open to testers only." (the realm's name). The client stays where it is.
* **Redeem:** the test world's entry. Live answers `403 {"standing": "not_permitted"}`, spends the key and writes the
  same audit row; the test world refuses the login. This is the check that counts: a modified client that presents
  its live login key at the test world's port directly ends here too.

The test world's sweep (every 60 seconds) asks live about the players inside: one whose permission was taken away is
disconnected, and the key they entered with is cleared on the test world. Bans and suspensions apply as before, and
live's Change Realm now refuses a banned or suspended player before issuing any key. On live, any other realm row
without a requirement is listed and selected exactly as before.

Who holds `testing.enter`: the **PTR Tester** role (nothing else; not staff, no admin pages, no command on live) and
**Super Admin**. No staff tier grants it (it is restricted like the tester tools), so give PTR Tester to staff who
test as well. A production server refuses to start with a default role that grants it.

### Turn it on

1. Deploy the release that carries the gate to live (one restart). Activating it migrates (adds the nullable
   `realms.required_permission`, empty on every row: nothing changes yet) and seeds the permission and the role.
2. Give the role to the accounts that may enter: admin pages, Users, the account, Roles, **PTR Tester** (for every
   realm; on live the permission opens only this gate). For the test world's realm only, from the shell:
   `BezgelorDb.Authorization.assign_role(account, BezgelorDb.Authorization.get_role_by_name("PTR Tester"), nil, realm_id: 2)`.
3. Set the requirement on the row: the same `put_realm` with `required_permission: "testing.enter"`. Only a declared
   permission is accepted (a typo is refused rather than locking everyone out). It takes effect at the next list,
   select and entry.

Take someone out: remove the role; the sweep disconnects them within a minute. Close the test world to everyone:
`put_realm` with `required_permission: nil` (nobody is admitted; the sweep disconnects whoever is inside). There is no
ungated mode.

Accounts on the test world come only from live, at the crossing. Sign-up on its website is closed
(`INSTANCE_DISPOSABLE=1`), and a crossing never adopts a local account that an earlier crossing did not make (an old
registration, an account made from a shell): the entry is refused (`:local_account_conflict` in the test world's log)
until an operator removes or renames that account.

## Ready-made characters

An account that crosses to a disposable test world for the first time finds twelve characters there: every class in
both factions at level 3, three on each of the four paths (each faction has all four), race and sex drawn at random
among those the class and faction allow, with random names and looks. They are made by the game's own character
creation with the Veteran start, so gear and start place are those of a Veteran character. They fit in the 14
character slots, leaving two for characters of the tester's own.

A look is at most 15 customization pairs, the most the character list message can carry (the client reads their
count in 4 bits): where a race and sex has more, those no body slot needs are left out. The face sliders are stored
at their middle, as many as players' own characters of that race and sex have (41, 46 or 48).

* Once per account and realm: an account that has ever had a character there, deleted or not, gets none. A wipe starts
  over.
* Only where `INSTANCE_DISPOSABLE=1`, the instance has a name of its own and the database carries the disposable
  marker. `INSTANCE_STARTER_CHARACTERS=off` stops it.
* Arrival never fails on it. A character that cannot be made is logged (`[Starters]`) and left out; after 10 seconds
  the arrival goes on while the rest are made.
* Staff can add the class and faction pairs an account lacks (also after the tester deleted them), on the running
  server (`bezgelor-release --instance arboria remote`):

  ```
  BezgelorProtocol.StarterCharacters.staff_create("<email or account id>")
  ```

## Guard rails

A test world is wiped at will and makes every account a Tester, so it must never run as live or on live's database.

* **Before anything is written**, a node with `INSTANCE_DISPOSABLE=1` refuses to go on when it is named production
  (or has no `INSTANCE_NAME`), runs the login or realm server, serves the handoff (`HANDOFF_REALMS`), or its database
  does not carry the disposable marker (a comment on the database, set once by `BezgelorDb.Release.mark_disposable/0`
  right after the database is created; live's database never has it). A node with `HANDOFF_URL` set (a test world)
  refuses without `INSTANCE_DISPOSABLE=1`. The check runs in `BezgelorDb.Release.migrate/0` and `seed/0` (which the
  release and start scripts run first), in `rollback/2`, in the Mix tasks `ecto.migrate`, `ecto.rollback` and
  `ecto.drop` (so `ecto.reset`), and at boot as the first step after the database connection, before the
  permissions and role rules are synced (`BezgelorDb.DisposableGuard`). A node that is neither disposable nor a test
  world (live, any self-hosted server) is never probed.
* Live's `hello` carries a fingerprint of live's database (its name, port and the database server's start time,
  hashed). A test world whose own fingerprint is the same is on live's database: it keeps its world port closed and
  logs `live refuses this world (:same_database)`.
