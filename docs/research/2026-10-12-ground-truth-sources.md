# Ground truth: the surviving sources of retail behaviour

Research, 2026-10-12. Question: the client holds only the client side of WildStar.
Server-authoritative behaviour (damage and threat rules, creature AI, scripts, drop rates,
encounter timing, vendor stock) needs other evidence. What survives, how reliable is it,
and which of our open questions can it settle?

Method: the sources already cited in the repository were re-read; each was probed
through the Wayback Machine's public availability and CDX endpoints (a handful of
single-page requests, with pauses; no crawling) and through the live site where there is
one. Pages were read once and discarded: **this repository stores citations and the
specific facts they settle, never copies.** Where a site's robots file or a bot challenge
stopped a request, we stopped (see Access notes).

Labels as in [provenance.md](../design/provenance.md): reference, derived, guess.

## Summary, ranked by value to us

| # | Source | What it can settle | Reliability | Where it lives now |
|---|---|---|---|---|
| 1 | Jabbithole (crowd-sourced database, 2014-2017) | NPC level, health by level, ability lists, vendor stock, drop lists (shares, not rates), quest and public-event objectives, game version tags | Good for what an addon could read: names, lists, levels. Weak for rates and timings | Live site answered 503 on 2026-10-12; Wayback holds pages from 2014-05 to at least 2017-09 |
| 2 | NexusForever world database | Where creatures stood, facing, display, faction, splines, health/level stats; tutorial and expedition placements | Strong for placement (retail sniffs); silent on behaviour; later edits mixed in | Local checkout; upstream repository (AGPLv3) |
| 3 | Dulfy's guides | Boss HP, interrupt armor, phase thresholds, mechanics as players saw them | Good for numbers a guide states; thin on cooldowns | Wayback (snapshots 2015 and 2022 of the Stormtalon guide) |
| 4 | Official site news and patch notes (wildstar-online.com, wildstar.fandom.com/wiki/Patch_*) | Designed rules, balance changes, "1-2 day" respawns, interrupt-armor changes | Authoritative on what was intended; says little about numbers | Wayback; Fandom (bot-challenged for direct fetches) |
| 5 | WildStar wikis (Fandom: wildstaronline-archive, wildstar) | Boss walkthroughs, ability descriptions, HP, quotes | Mixed: launch-era text, some errors, edited by players | Fandom; Wayback for many pages |
| 6 | Catalog addon (boss loot tables from Jabbithole/WildHeap) | Which items each group boss dropped | Derived from #1 and WildHeap; GPLv3 | GitHub (archived), CurseForge |
| 7 | Official forums and dev posts | Developer statements on aggro, threat, leash, drops | High if a developer said it; sparse in archive | Wayback snapshot 2018-11 |
| 8 | Video (YouTube and others) | Timers, kill times, cast bars, cadence | Needs a human with a stopwatch | YouTube; uploads vanish over time |
| 9 | MMORPG-Life and similar guide sites, forum threads (gaiscioch) | Adventure and dungeon notes, locations | Fair; secondary | Wayback |
| 10 | Reddit (r/WildStar) | Player memory, patch discussion, threads with developer replies | Fair; needs a human to filter | Wayback front pages; bulk dumps (unverified) |
| 11 | WildHeap, WS-Base, other fan databases | Item/creature lists, build planners | Unknown; not examined | Wayback snapshots (2018, 2023) |

## 1. Jabbithole

* **What it is.** A WildStar database site "built from the in-game data collected with a
  WildStar addon created specifically for this purpose" (its own footer), with a small
  Windows uploader. Copyright 2014 by its author (Prax). Sections: creatures and
  objects (NPCs, vendors, taxis, banks, harvestables), items, quests, spells, public
  events, challenges, zones, achievements, housing, a build planner.
* **Where it lives.** `https://www.jabbithole.com/` returned HTTP 503 on 2026-10-12.
  Wayback availability reports snapshots; the CDX index lists pages such as
  `/npcs/stormtalon-19`, `/npcs/kraggar-the-earth-render-2`, `/npcs/amylee-silverstand-17`,
  `/items/...`, `/quests/...`, `/zones/...`, `/public-events/...`, from 2014-05 to 2017-09.
  Each NPC slug ends in a numeric suffix; the same creature can have several pages
  (one per client creature row, e.g. `stormtalon-14`, `-19`, `-28`, `-78`, with
  `-19-veteran`), which matters when two numbers disagree.
* **What a creature page carries.** Zone, level (or a range), rank, eliteness ("Small raid",
  "Group"), health (a range across level scaling), a game-version tag in the footer
  ("Drop 4" for 2014 beta, "live" afterwards), tabs for Drops, Sells items, Abilities, Objective
  of quests / public events, comments.
* **Coverage.** Broad for open-world creatures, group content and vendors; ability lists
  without cooldowns, ranges or damage; drops only for creatures players killed with the
  addon running. A site notice in mid-2014 announced "chances added to salvaging and container tabs".
* **Reliability, with one important caveat.** The drop "chance" on a creature page is each
  item's share of the *drops recorded* for that creature, not a per-kill rate: on the archived
  Stormtalon page (snapshot 2014-06-26) 244 drop rows each read like "(2/629)" and their counts
  sum to exactly 629. So it tells us which items belong in a creature's pool and their relative
  frequency, and says nothing about how many items a kill yields or how often a kill drops
  anything. Values depend on which players ran the addon (an uneven sample). It also pools
  every level variant of a boss on one page.
* **Terms.** The site has a privacy policy and no stated licence; the data was contributed
  by players. We use it as a citation and take facts (a name, a level, a list length), not
  tables.
* **What it could settle for us.** Vendor stock for named vendors (see check C below);
  boss and trash level and health at launch and live; which creatures had which abilities
  at a given game version; which items a boss could drop (feeding the pool, not the rate);
  quest and public-event objective wording and counts (cross-check of Quest2/PublicEvent);
  zone and creature relationships.
* **What it cannot.** Cooldowns, aggro and leash, loot rates per kill, spawn timers,
  threat.

## 2. The NexusForever world database (nf-worlddb)

* **What it is.** `NexusForever.WorldDatabase`, "the *optional* world data for NexusForever".
  Its README says the initial files were "created with a custom tool that ingested sniffs
  taken while retail was still live", and that "a lot of manual work is required to tweak
  and make fixes". It is licensed AGPLv3. The checkout at `$XDG_DATA_HOME/bezgelor/re/nf-worlddb/repo`
  is a shallow clone, last commit 2025-12-19 ("Add script references and mode overrides for
  tutorial phase 1"); the `npe.sql` beside it is a separate tutorial dump.
* **What it contains** (counts of SQL statements across the checkout): `entity` 12,782,
  `entity_stats` 8,549, `entity_spline` 1,100, `entity_event` 71, `entity_property` 15,
  `entity_script` 7, `creature_info_property` 1. Our import (`creature_spawns.json`)
  has 67,688 spawns from 13 world groups. Files are per continent and zone:
  Alizar 7, Isigrol 5, Olyssia 7, plus `Instance/Arena` (2), `Instance/Expedition` (8) and
  `Instance/Tutorial` (1).
* **Which parts come from retail captures.** By the README, the entity rows (creature id,
  world, area, position, rotation, display info, outfit, factions), their stats (health,
  level and similar, from the create packet) and splines (patrol routes) came from sniffs.
  Parts added by hand later are less certain: `entity_script` (script names such as
  `RavenousReaperEntityScript` are NexusForever's own code hooks), `entity_event` (event
  links) and `entity_property` overrides. There is no way to tell a sniffed row from an
  edited one inside a file, so we treat positions and facing as reference and the rest as
  hints.
* **What it does not contain.** Dungeons, raids and adventures (only expeditions, arenas and
  the tutorial under `Instance/`), loot tables, vendor stock (the old base `World.sql` in the
  main repository holds the stock of exactly one vendor, which we imported as
  `entity_vendors.json`), AI parameters, aggro or leash values, ability timers, respawn
  timers. A sniff of server packets shows creature state at one moment; it records what a
  server *sent*, not the rules that produced it.
* **Reliability.** Good for placement and facing; the only real server traffic we have.
  Spawn *counts* and the *time* a creature was present are unknown.
* **What it could settle further.** Entry portals of instances (already used), patrol
  splines, per-zone creature density (our "designed spawns"), display and outfit choices,
  stats as the server sent them (a health value at a stated level is a real retail number).
  Since then the captured health is compared with the server's formula (`tools/ground_truth/reconcile.py`),
  the splines are imported (`tools/import_entity_splines.py`), and the density of the captured units is
  compared with the designed spawns (`tools/ground_truth/spawn_density.py`,
  [the page](2026-12-30-spawn-density.md)).

## 3. Dulfy's guides

* **What it is.** The best-known WildStar guide author. Written walkthroughs for adventures,
  dungeons, veteran dungeons and raids; world boss attunement guide (2014-07-24).
* **Where.** The site is archived: the Stormtalon veteran guide (2014-07-07) has Wayback
  snapshots in 2015 and 2022; the world boss attunement guide has a 2014-07-27 snapshot.
  The bare domain has no Wayback snapshot and we did not check whether the site is live.
* **What a read found (check E, F).** Stormtalon: Static Wave "roughly at 87% and 61%",
  Eye of the Storm "roughly at 55%... then 30% and 5%", Blade-Wind's Thunder Cross "a very
  quick 1.5s cast" with 2 interrupt armor, Aethros's Tempest "(15s cast)... 3 interrupt armor",
  and the Electrostatic Pulse as a group of 3 casts. It gives no cooldowns ("fairly often").
  The Kraggar entry in the world boss guide has two sentences (reach, a title) and no
  mechanics.
* **Reliability.** Veteran-era numbers, honest "roughly" wording; the best source of
  thresholds and interrupt counts. Videos accompany each fight (see 8).
* **Terms.** Copyright the author; cite, do not copy.

## 4. Official site, patch notes, developer posts

* **Official news** (wildstar-online.com): e.g. the 2015-11-12 world boss post (Wayback 2016):
  "a very long spawn timer (1-2 days)", "balanced for a 20-player group with one to two tanks,
  two to three healers", "no hard restrictions on group size", force-spawn with Progenitor
  Access Particles, "a short cooldown period on spawning them just after the boss has been
  defeated, or during a short spin-up period just before they spawn", Particles dropped by
  "killing 5-player group enemies in the outdoor world; Dungeon and Adventure creatures don't
  count", loot "gear, costumes, and pets" plus "rare pets, housing décor, dyes, and costumes".
  The live domain is gone; Wayback has `www.wildstar-online.com` 2016-2018 snapshots.
* **Patch notes** are mirrored on `wildstar.fandom.com/wiki/Patch_MM/DD/YYYY` (the
  repository cites dozens). They record rules in prose ("Creatures will now aggro less often
  if you are of a much higher level"), tuning changes and bug fixes. They state *what changed*,
  rarely absolute numbers.
* **Developer posts** (forums, "Dev Speak", AMAs) are the only source that could state aggro,
  leash, threat or drop rules outright. The official forums have a Wayback root snapshot
  (2018-11-26); we did not locate specific threads, and a search for developer statements on
  aggro radius or leash returned nothing for WildStar.
* **Reliability.** The highest for intent; zero for what shipped when the note and the live
  behaviour differ.

## 5. The WildStar wikis (Fandom)

* `wildstaronline-archive.fandom.com` holds launch-era (2014) walkthroughs: dungeon and boss
  pages (Stormtalon's Lair, Kel Voreth, ...), readable through the MediaWiki API according to
  the existing Stormtalon research note. `wildstar.fandom.com` holds the later wiki, including
  all patch note pages.
* **Access.** Today both answer direct requests with a Cloudflare challenge ("Just a
  moment...") including `robots.txt`, and the fetch tool reported HTTP 402. We did not try to
  get around that. Wayback has snapshots of many pages (e.g. `/wiki/Stormtalon` 2023-04-30,
  `wildstar.fandom.com/wiki/Patch_09/29/2015` 2022-01-20) but not of every page (no snapshot
  for `Fan_sites` or `Kraggar_the_Earth-Render` at those exact URLs).
* **Terms.** Fandom community text is normally under a Creative Commons licence; confirm on
  each wiki before quoting. We cite, with short facts.
* **Reliability.** Mixed. The wiki's Stormtalon page says other players "should avoid
  standing in front of him" and describes Static Wave/Eye of the Storm in prose without
  timings; HP figures differ between the wiki (170,500) and Jabbithole (225,000 or
  135,345-1,115,109, see check G).

## 6. Addons that recorded or exported data

* **Catalog** (`github.com/zhevron/Catalog`, GPLv3, archived; CurseForge "Catalog"): "a
  WildStar addon that catalogs loot from bosses in all types of group content"; its README
  says the database is exported from Jabbithole and WildHeap, with thanks for their data. 197
  commits; folders `Data`, `Database`, `Modules`. Drop chances and map pins were listed as
  planned. We have not opened its database, so we do not know how complete it is; being GPLv3
  it can be used with attribution if the licence terms are met, which makes it the cleanest
  bulk loot source. It is a derivative of #1, not independent evidence.
* **FSLootTracker** (CurseForge, "All Rights Reserved", last file 2016-04-10, about 6,200
  downloads): a personal loot ledger (item, quality, zone, source, time) with clipboard
  export; no shared dataset and no upload site. Useful only if a player kept their export.
* **Jabbithole and WildHeap clients**: the collectors for #1 and #11. The addon code (Lua) is
  not data about the server.
* **Curse/CurseForge WildStar section**: Wayback holds `wildstar.curseforge.com` (2016,
  2024-12). A survey of addon descriptions for "records positions/drops/spells" is cheap and
  has not been done beyond the three above.
* **The client's own UI addons** (CombatLog, FloatText, TargetFrame) are client-side truth
  about what the server must send, which we already use; not behaviour.

## 7. Combat-log parsing sites

We found none. Searches for WildStar log-parse sites (Warcraft Logs-style or damage-meter
upload sites) returned nothing, and no archived site name surfaced from the fan site list.
Players ran in-game damage meters (addons) and posted screenshots, which are scattered in
forum and Reddit threads. Treat as absent until a human remembers one.

## 8. Video

YouTube (and Twitch VODs, mostly gone). The repository already cites about 57 YouTube
links (Dulfy's veteran runs, TinyBlueGames and other boss kill videos). A human with a stopwatch can read cast bars, count the seconds between Static Waves,
time a kill from pull to death and see the exact telegraph shape. **Video needs a person**: every timing from video in our data is a guess until a person reads it, and we say
so ([instance-testing.md](../community/instance-testing.md)). Video descriptions and titles
sometimes state a kill time; those are citable as "stated by the uploader". Links die; we keep
the video id and uploader, and where possible a Wayback copy of the watch page.

## 9. Guide sites and forum threads

MMORPG-Life guides (`wildstar.mmorpg-life.com`, cited for adventures; Wayback snapshots from
2026), the gaiscioch.com "Tavern" WildStar discussion board (cited for Kraggar's location and
contract), GameSkinny, Gamewatcher, Mein-MMO (German raid boss article) and Lowyat. All
secondary and written for players, not designers; useful for location and order of events,
rarely for numbers.

## 10. Reddit

`reddit.com/r/WildStar` has a Wayback root snapshot (2025-06-28). Threads, including
developer replies, are the sort of place where "aggro range" or "how does threat work" would be
asked. Bulk access: Pushshift's public API ended in 2023; a per-subreddit dump torrent of the
top 40,000 subreddits (Feb 2024, to end of 2023) exists on Academic Torrents, and we could not
confirm that WildStar is in its file list. Reddit's terms govern use of the data; we would
store citations only. A human or a one-off local search of the dump would be the way.

## 11. Other fan databases

The archived "Fan sites" page of the launch wiki lists WildHeap ("some areas still under
construction"), JabbitHole ("mostly complete"), a WSHead parked page (a "WildStar version of
WoWHead", parked 2014-05-17), MMORPG Life's quest database, GuildEx and WS-Base (builds).
Wayback has `wildheap.com` (2018-03-14) and `ws-base.com` (2023-10-02). We did not examine
their content (the archive was briefly offline during our probe).

## Datamining and mirrors

Client-table extractions (including our own `TblExtractor`) are client truth, which is
why we trust them for what the client holds. We found no public site that mirrors server
captures beyond the NexusForever world database. Packet-capture communities exist around the
emulators; we have not reached them.

## Access notes

* Wayback availability API (`archive.org/wayback/available?url=`) and CDX (`web.archive.org/cdx/search/cdx`,
  limits of 3-40 rows, `collapse=urlkey`) were used a few dozen times in total, with a pause
  between calls, and individual snapshots with the `id_` flag for raw HTML. During the probe the
  Internet Archive twice replied "Temporarily Offline"; we waited and did not retry in a
  loop.
* The Wayback robots file returned 404; jabbithole.com's robots request returned 503.
* The fetch tool is blocked from web.archive.org in this environment; plain `curl` worked.
  Fandom blocked direct fetches (Cloudflare) and the fetch tool (HTTP 402). Do not circumvent
  either. Use Wayback copies or a browser.
* Nothing downloaded is stored in the repository.

## Spot checks against our guesses

Nine checks. "Confirms" means the archived source states the same as our entry; we only
changed an entry where a source clearly settles it.

| # | Our entry | Source and snapshot | Finding | Action |
|---|---|---|---|---|
| A | Kraggar before Reloaded: level 11, 1,371,100 HP (`docs/world-bosses/kraggar.md`, History) | Jabbithole `/npcs/kraggar-the-earth-render-2`, 2015-04-17, game version "Drop 4": level 11, rank Prime, "Small raid", health 1,371,100 | Confirms. The page lists six abilities: Smash, Rock Toss, Crush, Landslide, Earthquake, Pulverize. So Landslide and Pulverize predate Reloaded (relevant to #180) | none needed; recorded here |
| B | Kraggar natural respawn 1-2 days, 20-player balance, loot types | Official post 2015-11-12 (Wayback 2016) | Confirms respawn and balance. Adds: a short cooldown after a kill and before a spawn; Particles drop only from outdoor 5-player group creatures; loot is gear, costumes, pets, décor, dyes | none; the first two already cited |
| C | `vendor_inventories.json`: generated stock for vendors | Jabbithole `/npcs/amylee-silverstand-17`, 2015-04-16 (Drop 4): "Sells items (16)", all level 10-11 armor (leather and cloth) | Contradicts. Our generated stock for creature 312 has 100 items; the first 20 are level-0 rows named "Deprecate...", and none of five retail names (checked against all 100) appears | `basis` of `vendor_inventories.json` now cites it; the file stays a guess |
| D | Loot pools and rates (`loot/families.json`) | Jabbithole `/npcs/stormtalon-19`, 2014-06-26: 244 drop rows, shares sum to 629/629 | Jabbithole percentages are shares of recorded drops, not per-kill rates. It can settle pool membership but not rates | `basis` of `loot/families.json` now says so |
| E | Stormtalon Static Wave at 87% and 61%, Eye of the Storm at 50% (veteran 55/30/5) | Dulfy veteran guide (Wayback 2015) | Confirms the veteran numbers ("roughly") | none; already reference |
| F | Stormtalon and Blade-Wind ability cadences (Lightning Strike about 8 s, Thunder Cross about 20 s) | Dulfy veteran guide | Not settled: "fairly often", no cooldowns. Blade-Wind's Thunder Cross cast is 1.5 s on veteran (matches Spell4) | stays guess |
| G | Stormtalon normal health: 170,500 (wiki) or 225,000 (Jabbithole) | Jabbithole `/npcs/stormtalon-19`, 2014-06-26: "Level 20 - 50, Health: 135,345 - 1,115,109" | A third normal figure (135,345 at level 20 on that snapshot) and a veteran figure of 1,115,109 close to the wiki's 1.1M. Not settled: patches (Reloaded 2015) and creature rows differ | stays reference with a flagged disagreement; ask for a Reloaded-era source |
| H | Kraggar cadences and phase thresholds (75/50/25%) | Dulfy world boss guide (2014-07-27): "dodge his attacks if possible" | Not settled; no source states any | stays guess |
| I | Aggro range 15, leash 40 (to tune), encounter leash 60/100 | Searches of archived wikis and forums for developer statements | Nothing found for WildStar. The one retail quote we hold (evade is "based on distance from their starting point") is already in the combat audit | stays guess; see issues |

## Vendor stock: the sources, ranked (issue 213, 2026-10-14)

What can say what a vendor sold, by authority (captures over archive pages over inference), with the era each speaks for:

| Rank | Source | What it holds | Era | Use |
|---|---|---|---|---|
| 1 | Retail captures: NexusForever `Obsolete/Database/Base/World.sql` (`entity_vendor*`) | One vendor, Supply Officer Mazzu (24 items, 4 categories, extra costs) | Sniffed from retail by the NexusForever authors; the build is not stated | Served as it is (`entity_vendors.json`) |
| 1 | NexusForever world database (`wildstar-re/nf-worlddb`, `npe.sql`) | No vendor rows: the only mentions are SQL comments naming "Vendorbot 9000" | Retail sniffs, 2018 era | Nothing to take |
| 2 | Archived Jabbithole vendor pages ("Sells" tab), via the Wayback Machine | Item list and the price shown, for 241 vendors (66 in the first pass, then every merchant that stands in the world we spawn) | Snapshots 2014 to 2017; the page records the last game version it was seen in (Drop 4, Drop 5, live) | Replaces the generated stock (provenance `reference`) |
| 3 | The client's tables (384 `.tbl` files) | No vendor stock table (the server sends the window's content); Creature2 holds only an affiliation (the vendor type), no stock field; `Item2VendorPrice` / Item2 hold prices and purchase stack sizes; `StoreLink` / `StoreDisplayInfo` are the Protostar store, a different feature | Final build | Prices (already used by `BezgelorWorld.Vendor`); vendor types |
| 4 | Inference from the vendor type | A list chosen from item families, filtered of the client rows retail never sold and the rows it cannot price | None | Kept as a labelled `guess` and served |

**Result.** 228 of the 881 vendors in `npc_vendors.json` now sell exactly their archived list; 653 keep a generated guess (108 of them merchants that stand in the world and have no archived page, the rest banks, trainers, reputation and other services, or vendors with no spawn). The guessed lists are filtered of the client rows retail never sold ("Deprecated", "zz", "TEST", "[PH]") and the rows the client cannot price, and the server serves what remains. 13 more archived lists belong to creatures that `npc_vendors.json` does not flag as vendors (for example Merchant Holdster, Merchant Clara Clearfield, Zephix); they are not used until the vendor flag is settled (the file has no generator).

**Prices.** The server prices every item from the client (`Vendor.buy_price/1`: Item2's own currency price where it names one, else the calculated value). The archived price is kept beside each item as `retail_price_copper`, and `client_price` where Item2 names a currency. The two do not agree: of 3,563 items bought with credits whose archived price is known, 240 equal our price (271 within 10%), the median of ours to theirs is 0.45, and the ratio is constant per vendor in some cases (Far-Trader vendors 0.62 to 0.66 on every item). Archived pages are of 2014 to 2017, before the final build's economy, so the archived price is treated as era evidence and not applied. 866 of the 10,401 archived entries show no credit price and Item2 has none either (bought with an exchange the page does not price); the server sells those for their calculated value, which is a guess.

**Not settled.** Whether a vendor's stock changed between the page's snapshot and the final build; counts and restocks (the page has none; stock is unlimited); the window's category tabs (the page names none; the client files such items under "General").

## What humans can settle that sources cannot

* Cadence of any boss ability: footage with a stopwatch (first cast, repeat, jitter), stating video id and mm:ss.
* Kill times for a group of known size and gear.
* Aggro radius and leash: "how far could you stand from a level N creature before it noticed you?"
* How many items a boss dropped per kill and how often a given item dropped (personal memory of a long farm is a source if you say how many kills).
* Vendor stock and prices (screenshots of a vendor window, with the zone and the date).
* Respawn times in the open world.

[community/ground-truth.md](../community/ground-truth.md) turns these into a public request.

## Issues filed

One `enhancement` issue per source worth a deeper harvest:

* #213 Jabbithole vendor pages (replace the generated vendor stock)
* #214 NexusForever world database: stats, splines, density
* #215 Dulfy's guides for boss numbers in every instance
* #216 official news and patch notes: creature, loot and boss rules
* #217 the Catalog addon's boss loot tables (GPLv3)
* #218 developer statements on aggro, leash and threat (forums, r/WildStar)
* #219 boss timing questions for people who can read video

## The harvest

Follow-up of 2026-10-12: the inventory above became a tool chain and a fact base. [community/ground-truth-reconciliation.md](../community/ground-truth-reconciliation.md)
has the results; this section records how it was done and what the archive turned out to hold.

**Tools** (`tools/ground_truth/`, run with `python3 -I`; see its README): `harvest.py` (CDX index, plan, fetch, pages), `build_facts.py`
(cache to facts), `reconcile.py` (facts against our data), `apply_facts.py` (the facts that settle a field labelled guess), `query.py`
(ask the facts). Pages are cached in `$XDG_DATA_HOME/bezgelor/re/ground-truth-cache/` and never committed. The facts are
`apps/bezgelor_data/priv/data/ground_truth/*.json`, registered in `priv/provenance.json` as reference.

**Politeness.** One request at a time, at least 2 s apart (plus jitter), a descriptive User-Agent, the archive's robots file read (404:
no rules) and the archived site's own, back-off on 429 and 5xx, short back-off on the "connection refused" the archive's balancer
returns about once in twenty requests, every page cached so a second run fetches only what is missing. The CDX index took 25 requests;
the harvest fetched 630 NPC pages and 703 quest pages at about 15 a minute, newest snapshot first.

**What the archive holds** (learned while parsing; none of it was documented):

* A Jabbithole **item** URL ends in the Item2 id, a **spell** URL in the Spell4 id, a **quest** URL in the Quest2 id (the chat link
  `<Q0e43>` is the same id in hex). All 4,672 item ids found in drops, stock and rewards exist in our Item2 table; every ability's Spell4 id exists
  in ours and 1,564 of 1,579 ability names equal the Spell4Base name. The pages and the client tables describe the same game.
* An **NPC** URL ends in Jabbithole's *zone* id (the zone page `/zones/algoroc-17` carries the same number), so a page is one (name, zone)
  pair that pools every level variant, mode and tier of the creature. Level and health come as ranges; the veteran variant of an
  instance boss has its own page (`-veteran`). "Eliteness" (Solo, Group, Small raid, Large raid) is the group size of the Creature2Difficulty row,
  which separates the 20- and 40-player rows of a raid boss.
* The **drops** tab holds three nested samples (since launch, since Drop 4, since Drop 5) and the percentage is the item's share of
  the recorded drops of that sample. We keep the largest. They are not per-kill rates (see D above).
* The footer's game version is the last version a creature was seen in. For the pages used here the newest is Drop 5, before Reloaded.
* Dulfy's WildStar coverage in the archive ends in August 2014: three dungeon and world-boss guides and about a dozen patch-note posts, from
  which 54 facts were kept, each only if the cited page contains the number.
* The Fandom patch-note pages (Wayback copies of 2021-2022) are the source for Reloaded: level changes, wildlife made neutral, world
  bosses at level 50, the aggro radius of Rayna Darkspeaker (20 m, the one developer-stated aggro radius found).

**Spot checks revisited.** C: Amylee Silverstand's retail stock (16 items) is now a fact; none of the 100 items we generate for her is one of them. G:
the latest snapshots settle Stormtalon: 225,000 health on normal at level 20 and 1,115,109 on veteran at level 50 (Blade-Wind 1,000,014 and Aethros 1,089,659
on veteran; Dulfy says "1 million" for both and "1.1 million" for Stormtalon).

**Eras (2026-10-12).** Bezgelor targets the final live game (after Reloaded and free-to-play), the build of our client. The era of each source:

| Source | Era | How we know |
|---|---|---|
| NexusForever world database (retail captures) | Final live era (after free-to-play, 2016 or later) | Every starting zone holds a Protostar Store Consultant (Creature2 73334, the free-to-play store), every levelling zone a zone envoy (75298-75314), Algoroc and Deradune a Redmoon Recruiter, Thayd an Arcterra Emissary (75993; Arcterra came after free-to-play); the highest captured ids sit at the top of the final Creature2 range (75999). No dungeon or raid is captured |
| Jabbithole NPC pages | Mostly Drop 5 (1,972 facts), some Drop 4 (110), launch (26), Drop 3 (14), open beta (6), "live" (8): all before Reloaded | The footer's version tag, kept on every fact as `game_version` |
| Dulfy's guides | July 2014 (launch) | Publication dates |
| Fandom wiki boss pages | Mostly launch (2014) | Page text; patch-note pages cover Reloaded |
| Patch notes | Dated | Their own dates |

**Creature health, settled.** The captures and the archive agreed with each other and not with our formula because the formula missed a
term: retail max health is BaseHealth' + 14 x Stamina', with Creature2OverrideProperties values replacing the default as they stand. It
reproduces the final-era captures (8,616 of 8,734 captured creature-level pairs), the Drop 5 open-world pages, 45 of 53 Drop 5 raid figures and
the wiki's launch figures for Skullcano. Where Drop 5 instance pages differ, the final build's override rows are higher (Blade-Wind's veteran
page reads 1,000,014 = the old 1,000,000 override + 14; the final row is 1,150,000), so those pages are an older era and Bezgelor keeps the final
build's value. Details: [the semantic registry](../community/semantic-registry.md), "Creature default properties".

**Still open.** Cadence of abilities, aggro and leash, and per-kill drop rates are not in any of these sources.
