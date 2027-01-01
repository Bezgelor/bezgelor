# Ground-truth tools

Turn the surviving retail sources (see [docs/research/2026-10-12-ground-truth-sources.md](../../docs/research/2026-10-12-ground-truth-sources.md))
into a citable fact base and compare our data with it. Run everything with `python3 -I`.

| Step | Command | What it does |
|---|---|---|
| 1 | `harvest.py index` | Lists the archived Jabbithole NPC, quest and item pages (Wayback CDX, a handful of requests) |
| 2 | `harvest.py plan` | Which pages our data needs (no network): bosses of built instances, vendors (and every merchant that stands anywhere in the world we spawn: `scope.vendor_scope`), quests, then every creature spawned in the levelling zones, and the item page of every quest starter item (`scope.starter_items`; run `harvest.py index --kinds items` first, then `fetch --kinds items`) |
| 3 | `harvest.py fetch` | Fetches the planned pages, newest snapshot first. Resumable; polite (one request at a time, `--interval` seconds apart, back-off on 429/5xx, robots files respected) |
| 4 | `harvest.py pages` | Dulfy guides and patch notes listed in `pages.json` |
| 5 | `build_facts.py` | Parses the cached pages (NPC, quest and item "Dropped by" tables: `jabbithole_item_drops.json`, mapped to Creature2 ids by `match_droppers`) into `apps/bezgelor_data/priv/data/ground_truth/*.json` (`--check` for CI) |
| 6 | `reconcile.py` | Compares our data with the facts; writes `docs/community/ground-truth-reconciliation.{md,json}` (`--check`) |
| 7 | `apply_facts.py` | Applies the facts that settle a field we labelled guess (`--dry-run` to see them) |
| 8 | `tools/vendor_inventory_generator.py` | Writes `vendor_stock.json`: a vendor with a page gets exactly its list (reference), the rest keep the list chosen by vendor type (guess); `--check` for CI |
| 9 | `spawn_density.py` | Counts the units that stand for each quest step and how far apart they are, in the retail captures and in the designed spawns; writes `docs/research/2026-12-30-spawn-density.md` (`--check`, `--quest ID`). Needs the client tables, no cached page |

Raw pages are cached **outside the repository**, in `$XDG_DATA_HOME/bezgelor/re/ground-truth-cache/` (override with `GT_CACHE`), and are
never committed: the repository holds only facts with citations. The fact files are reproducible from the cache.

Notes for whoever extends this:

* A Jabbithole item URL ends in the Item2 id, a spell URL in the Spell4 id, a quest URL in the Quest2 id (its chat link `<Q0e43>` is the id in hex).
  An NPC URL ends in Jabbithole's *zone* id, so a page is one (name, zone) pair and pools every level variant of the creature.
* Drop "chances" are shares of recorded drops (`recorded` of `of`), not per-kill rates.
* `guide_facts.py` keeps a Dulfy or patch-note fact only if its anchor text is on the cached page.
* Matching a Creature2 row to a page is conservative (`build_facts.match_creatures`): name plus zone or instance, then level plausibility; ambiguous matches are dropped.
* Be kind to the Internet Archive: keep the interval at 2 s or more, and never run two harvests at once.
