# Research data generators

These scripts generate the instance and world boss data in
`apps/bezgelor_data/priv/data/instances/` from the client's game tables. The
research docs in `docs/raids/` and `docs/world-bosses/` explain the joins.

1. `python3 extract.py` reads the client tables and the en-US text with
   `tools/tbl_extractor`, and caches them in `.cache/tbl.pkl`.
   - `WILDSTAR_DATA` points at the extracted client data (default
     `$XDG_DATA_HOME/bezgelor/client-data`, containing `DB/` and `lang/`).
   - `RESEARCH_CACHE` overrides the cache directory; `RESEARCH_CACHE_FALLBACK` names a cache to use when
     this checkout has none (for example the main checkout's, from a worktree).
2. `python3 gen_raid.py <raid-key> <out.json>` writes one raid's derived
   JSON (genetic-archives, datascape, redmoon-terror, initialization-core-y83).
   Then `python3 overlay.py <raid-key> <out.json>` merges in the reference and
   guess facts, which are kept inline in `overlay.py` with their sources.
   Generating and overlaying reproduces the committed files exactly (checked
   for initialization-core-y83). Then `python3 -I ../ground_truth/apply_facts.py`
   re-applies the retail health figures that archived Jabbithole pages settle
   (`est_max_health` becomes `reference`, the formula's value is kept as
   `computed_max_health`); regenerating a raid without that step reverts them.
3. `python3 gen_wb.py`, then `wb_ref.py` (reference facts) and `gen_wb_md.py`
   (docs), produce the world boss data.

Helpers:
- `q.py` loads the tables and does lookups.
- `sp.py` describes spells, effects and telegraphs.
- `cond.py` holds the filters.

`challenge_kill_scales.py` fits the kill scales of Combat challenges to retail recordings
(`designed_challenge_kill_scales.json`); it needs no client tables, and `--check` compares the file with the runs.
`challenge_levels.py` writes the level each challenge's medals are paid by (`designed_challenge_levels.json`): read from
recordings, else estimated from the creatures at its place. It needs the client's tables (`BEZGELOR_DATA_DIR`) and prints
how far the estimate is from the recordings; `--check` fails when the file is stale.
`virtual_kill_draw.py` holds the readings of what a kill leaves for a collecting quest step, fits the general draw of
`BezgelorWorld.Quest.KillDrops` to them and tells its error; `--check` compares the three fitted numbers in
`kill_drops.ex`, not the rows of `designed_virtual_kill_drops.json`.

The 5-player dungeons and adventures (`docs/dungeons/`) use their own
generators in `dungeons/` (see `dungeons/README.md`).
