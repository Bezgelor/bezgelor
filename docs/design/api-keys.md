# API keys

A program of somebody else can read data of this server over HTTP with a key of its own. Staff give out a key for each
program, so one can be limited or revoked without the others. `BezgelorDb.ApiKeys` holds the keys,
`BezgelorApi.ApiKey` checks them, **Admin, API Keys** (`/admin/api-keys`) gives them out.

| Request | Who | What it does |
|---|---|---|
| `GET /api/v1/key` on the API's port | the holder of a key that works | says the key's own name, permissions, limit and expiry. It reads nothing else and changes nothing |

Nothing else asks for a key yet. The feed of runs is to be the first: the permissions below are made for it.

## A key

`bak_` and 32 random bytes. The page shows it once; the table `api_keys` has its SHA-256 only, with a name, a contact,
what it may read, its requests a minute, who made it, when it was last used (to the half minute), and when it ends.

| Permission | What it opens |
|---|---|
| `runs.read` | every recorded run |
| `runs.read_public` | only the runs that were made public |

**A key never changes what it may do.** A permission that is added to the list later is on no key that exists. To
change one, or to give a program a fresh key, staff press *Replace*: a second key with the same name and limits. Both
work until the old one is revoked, so the program moves over without a break.

## The check

    plug(BezgelorApi.ApiKey, permission: "runs.read")

* The key comes as `Authorization: Bearer <key>`. One in the address is not read: addresses end up in logs.
* **401** for no key and for one that is unknown, revoked or expired. The words are the same, so nobody learns which.
  **429** with `retry-after` when the key has used up its minute. **403** when it works but was not given the
  permission.
* **The database is not asked.** The keys that work are in memory by their hash. They are read at the start and every
  30 seconds; a key that is made or revoked on this node counts at once. A node that cannot reach the database keeps
  the keys it knows, and an expiry still counts.
* **A request that stays open** (a program that waits for news) can ask `BezgelorDb.ApiKeys.working?/1`, or listen to
  the telemetry event `[:bezgelor, :api_key, :revoked]`, and end when its key is revoked.

## Who may do what

Making, replacing and revoking need the staff permission `api_keys.manage`. It is restricted: only the Super Admin has
it, and a role that names it. Each of the three is in the audit log (`api_keys.make`, `api_keys.replace`,
`api_keys.revoke`) with the key's number, name and permissions, never with the key.

The admin API (`BezgelorApi.Admin.Router`) keeps its own token. It can change things, and it listens on the server
itself only. No API key opens it.
