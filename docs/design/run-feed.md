# The feed of runs

Bezgelor can record what happens in dungeons, expeditions, and world boss fights while they are played, and offer it as a
**feed**: numbered lines of JSON over HTTP. Any program with the key can read it, several at once, for example to draw a
run while it is going on or to add up its numbers later. The server knows nothing about its readers and needs none.

The protocol is in [run-feed-protocol.md](run-feed-protocol.md) and does not depend on Bezgelor, so other servers can offer
the same feed, and one client can read them all. The schema of its events is
`apps/bezgelor_runs/test/support/run-feed-v1.schema.json`, and every event a test makes is checked against it.

**Off unless `RUN_FEED_KEY` and `RUN_FEED_DATABASE_URL` are set.** Then no process starts, no zone takes a note, nothing
listens, and the website doesn't mention it. The values we chose are in [designed-values.md](designed-values.md) ("The feed of runs").

```
zone ──notes, one bundle a tick──▶ Run ──one batch a second──▶ Outbox ──▶ its own database ──▶ Feed ◀──HTTP── clients
       (bounded, may be dropped)   (one for each run)          (one writer)  (3 days)          (4 at a time)

portal, game ──names, who is anonymous──▶ main database ──▶ Outbox (a line for each new name)
```

## Rules

1. **The game never waits.** A zone adds small tuples to a list in its own process and sends the list once a tick. It
   never calls anything, and never learns whether somebody listens. When something behind it is slow, detail is lost and
   the run says so (`gap`).
2. **Reading touches the feed's database and nothing else**: no zone, and none of the main database's connections.
3. **Every character goes by its name until its player makes it anonymous**, which they can do before the first run. From
   that moment nothing that leaves this server has the name, whatever was recorded before.
4. **Lost runs are lost.** A batch is kept for 3 days (or less, past the size limit). A client that is away for longer
   misses runs. It can tell from the batch numbers, and nothing here can bring them back. What stays for good is each
   player's latest name and, for each run that was ever made public, whether it still is.

## Where things are

| What | Module |
|---|---|
| Settings, the switches, counts, complaints for the alerts | `Bezgelor.Runs` |
| The hooks in the zone | `BezgelorWorld.Zone.RunHooks`, called from `Zone.Instance` and the spell code |
| The zone's list, and the emergency brake | `Bezgelor.Runs.Notes` |
| Which process a run's notes go to, and the counter that bounds its mailbox | `Bezgelor.Runs.Directory` |
| One run: names, its end, batches | `Bezgelor.Runs.Run` |
| Notes to events: boss fights, who is who. No process, no clock | `Bezgelor.Runs.Story` |
| Names from the game's tables | `Bezgelor.Runs.Names` |
| The only writer of the feed's table | `Bezgelor.Runs.Outbox` |
| The table | `Bezgelor.Runs.Lines`, `Bezgelor.Runs.Repo` |
| Reading, waiting, and the latest names | `Bezgelor.Runs.Feed`, `Bezgelor.Runs.Readers` |
| Older runs with made-up players | `Bezgelor.Runs.Copies`, `Bezgelor.Runs.Copy` |
| Starting all of it again when it gave up | `Bezgelor.Runs.Keeper` |
| The listener: key, limits | `BezgelorApi.Runs.Router` |
| Lasting ids, names, who is anonymous, runs | `BezgelorDb.RunFeed` (main database) |
| "My runs" | `BezgelorPortalWeb.RunsLive` |

## What the zone notes

| Note | Where it is taken |
|---|---|
| A hit on a creature or a player, a fall | where health really changes, so an evading creature makes none and a fully absorbed hit is 0 |
| A heal; a miss; an interrupt | where each is applied |
| A death, alive again, a boss that fell or gave up | next to the zone's own event hooks |
| In, out; a unit, the first time it is used | where the zone adds and removes players |
| Health in percent, once a second | in another tick than the one in which all idle creatures act; only what changed |

In dungeons and expeditions everything is noted. In the open world a zone notes only a **world boss's fight**: a player
is in it from the first hit on or from the boss's side, or from healing somebody who is, until a minute without either.
Two bosses at once make two runs. While nobody fights a boss, a hit costs one flag and one look at the creature's id.

A pet's hits and heals are its owner's.

**The emergency brake.** When two ticks in a row start 1,000 ms late or more, hits, heals, and misses are left out until
20 ticks in a row are under 250 ms. Deaths, boss fights, and health go on.

## A run

- **It starts** at the first hit between a player and a creature.
- **It ends** when nobody has been in the instance for 5 minutes or the instance is gone; a world boss's, a minute after
  the boss fell or 5 minutes after the last hit on it; and after 12 hours. If its process crashes or the server is
  killed, it just stops, and clients see that it went quiet. An `end` made up later would claim more than we know.
- **A boss fight** starts with the first hit between a boss and a standing player. It is `won` when all bosses of the
  encounter fell, `wiped` when nobody stands, `reset` when they have been out of combat for 3 seconds.
- **At most 200 players**, the protocol's limit.

## Numbers, and why a client needs only one

The outbox is the only writer and inserts one statement after the other, so nobody ever sees a number before a lower one
is there. A client remembers the last number it has and asks for what comes after it. Numbers start with the clock in
milliseconds, so they go up even on a new, empty database.

When the feed's database doesn't answer, batches wait in the outbox. A run has at most 30 on their way, then keeps to
itself what it has, without hits, heals, misses, and health.

## Staying out of the game's way

The feed's database is on the game's own PostgreSQL and its processes are on the game's own machine. So:

- **Nothing goes over the whole table while the server runs.** Numbers are the clock, so old batches are found by number,
  from where the last tidying stopped, and go 2,000 at a time. The size is counted once at the start and then along. What a
  copy can be made of is marked on writing.
- **A client that catches up** gets its answers in turn: one at a time for all clients together, with half a second after
  each. The newest lines never wait for that.
- **Reading, tidying, and copying have a low priority.** Taking notes, writing, and the feed's bookkeeping don't.

Measured on a table filled for three days with ten runs at any time (2.6 million batches, 3.9 GB before packing): tidying
10 minutes' worth took 1.2 s, against 23 s when it went over the table. One full answer took 34 ms to read and pack.

The nightly backup (`deploy/bin/bezgelor-backup`) dumps the game's database alone, so the feed is never in it.

## Names, and being anonymous

To a client a player is an id (`who`) and a name, and both are opaque. **Deciding who may be named is this server's job
and nobody else's.** What it sends is right as it stands, and nothing in the feed says that a name is made up.

`run_feed_characters` in the **main** database has one row for each character that was in a run or whose player opened "My
runs". Its `who` is random and made for the feed alone, and it **stays when the name changes**. Two characters of one player
have nothing in common there. Guilds have one, too (`run_feed_guilds`), and a run's id is made for the feed as well. The
server's own numbers of characters, accounts, and guilds are never in the feed, and nothing else on the server uses the
feed's ids, so one can be replaced without touching anything else. To clients it is then somebody new. The name can change, for two reasons that look the same from outside:

- the character was renamed;
- its player made it **anonymous**, or named again (`BezgelorDb.RunFeed.set_anonymous/3`, then `Bezgelor.Runs.look_again/0`).
  An anonymous character is "Anonymous 482137", always the same number, and has no guild. The number is random.

When a name changes:

1. the feed gets a line `{"player": who, "name": "Anonymous 482137", "guild": null}` (`guild` only when it goes). It stays
   for good, also after all batches from then are gone, so a client that comes back after months still learns of it. Only
   the latest one for each player is kept: an older one could have a name that is no longer to be seen;
2. runs that are going on say the player again;
3. every line gets the latest name **on its way out** (`Feed.obey/2`), so a client that reads an older one never sees
   another.

What stays the same: "My runs", and that its leader can make a run public.
Whoever is named again has no guild in older runs that a client has already read.

A look every 5 minutes finds renamed characters, and makes deleted characters and those of closed accounts anonymous. So
nothing else that renames, deletes, or closes has to know about the feed. When all characters of a player are anonymous, a
new one starts that way.

**What it does not do.** The id stays, so somebody who knows whose an anonymous character is knows it in every run they
can open.

## Copies for everybody

A client may want something to show when nobody plays in public. Four times a day `Bezgelor.Runs.Copies` picks one
of the runs that ended a day or two ago and had a boss fight, and puts it into the feed again as a public run of its own
(`Bezgelor.Runs.Copy`): names from the army's old alphabet, ids that are used once, the players in another order, no
levels, no leader, and only the day it began. The fights are what they were. To a client it is a run like any other.

## The website

`/settings?tab=privacy`, the Privacy tab of the account settings: a switch for each character, and one for all of them,
that makes them anonymous. It is off until the player turns it on. A click only asks: a dialog says what follows for the
name, the guild and its page, and what does not come back, and its button does it. Turning it off asks, too, because a
name that was read once cannot be taken back.

`/runs`, "My runs", in the account menu: the last 20 runs the player was in. The group's leader can make a run public, and
anybody who was in it can take that back. A world boss has no leader, so nobody can make its run public yet.

**Links.** With `RUN_FEED_VIEWER`, "My runs" links to the pages of the player's runs, characters, and guilds at the program
that shows them. It is an https address with `{kind}` (`player`, `guild`, or `run`) and `{id}` in it, the id being the one
the feed has. So neither side has to ask the other. Without the setting there are no links, and anything that is no such
address counts as no setting, which the log says at start. The address has nothing else about the player in it, that
program isn't told which page a click came from, and the privacy policy says that these links leave the website.

**The id is then what opens the page.** It is random (122 bits), and only signed-in players see the links: a character's
goes to its own player, a guild's to its members, a run's to who was in it. Everybody who reads the feed knows the ids too,
but they can read every run anyway. An address that got around can't be replaced by the player yet.

The privacy policy has a section on it, shown when the feed is set up.

## Setting it up

1. A database of its own on the same PostgreSQL, owned by the server's role: `createdb -O <role> bezgelor_runs`. The
   server makes its table. It needs no backup.
2. Make a key (`openssl rand -hex 32`). Set `RUN_FEED_KEY`, `RUN_FEED_DATABASE_URL`, and `RUN_FEED_START` in the instance's
   settings (`deploy/env.example`), and `RUN_FEED_VIEWER` when players should have links.
3. The listener is on 127.0.0.1:4005. The web server passes one path of the public site to it: the commented lines in
   `deploy/caddy-site.tmpl`. **On a live server that is a change to production of its own.** The feed's address for
   clients is then `https://<site>/run-feed/`.
4. Restart. `/admin/metrics` has the card "The feed of runs".
5. **Tell players before `RUN_FEED_START`:** the news, and a login notice (`/admin/notices`) that says where to
   make a character anonymous.

**Going back.** Without the settings, nothing of it runs. An older version ignores the three `run_feed_` tables; no other
table has a reference to or from them.

**Stopping it at once**, without a restart: the switches on `/admin/metrics`, for everything or for world bosses alone.
Runs that are going on end with a gap.

## Alerts

| Alert | Meaning | What to do |
|---|---|---|
| `run_feed_down` | the feed's database doesn't answer, or the feed isn't running | look at that database; the game is not affected |
| `run_feed_unread` | nobody has read the feed for an hour while runs are recorded | look at the clients; after 3 days runs are lost |

## Security

- Whoever has the key can read every run, names included. It is compared in constant time and never logged.
- 10 requests a second for each address, 4 readers at once, 32 connections, about 1 MB for each answer.
- One key for all clients. Keys for each, and rules for what each may read, come before anybody else gets one.

## Tests

| What | Where |
|---|---|
| Notes to events, each checked against the schema | `apps/bezgelor_runs/test/bezgelor/runs/story_test.exs` |
| Runs, their end, a slow outbox, names | `run_test.exs` there |
| The feed on a real database: order, waiting, names, copies, the database gone | `feed_test.exs` there |
| Zones: real spells on real creatures, world bosses, the brake | `apps/bezgelor_world/test/bezgelor_world/zone/run_hooks_test.exs` |
| Names, anonymous characters, and runs in the main database | `apps/bezgelor_db/test/run_feed_test.exs` |
| The listener over HTTP | `apps/bezgelor_api/test/runs_feed_test.exs` |
| "My runs" and the Privacy tab | `apps/bezgelor_portal/test/bezgelor_portal_web/live/runs_live_test.exs` |

## Not recorded

Raids, adventures, player against player, the open world apart from its bosses, positions, buffs, and casts that hit
nothing.
