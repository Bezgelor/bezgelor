# Dungeons and adventures: research docs (2026-10-10)

Master-plan decision 2 (`docs/plans/2026-10-10-master-plan.md`): no packet
captures of any 5-player instance exist (the NF world database has no spawns for
these worlds), so each instance gets a research doc built from the client's own
tables, the public record and labelled extrapolation. It won't be complete, but
it is enough to start building.

## Labels

Every fact in these docs carries one of three labels:

| Label | Meaning | What it cites |
|---|---|---|
| **derived** | Read from the client's game tables (`$XDG_DATA_HOME/bezgelor/client-data/DB/*.tbl`, extracted with `tools/tbl_extractor`) or from an NF retail capture | table name and row id (for example `Spell4 39681`, `PublicEventObjective 312`, `WorldLocation2 12733`) |
| **reference** | From a guide, wiki, forum post or video | the URL |
| **guess** | Extrapolated | the reasoning |

The ability tables are generated from the client, so their rows are **derived**
unless the row says otherwise. Narrative mechanics (what the boss does and when)
are **reference**. Spawn positions, rotations and AI timings are mostly **guess**:
the client has anchor points (objective markers, teleport targets, quest
locations), but no spawn list.

## How the client data was read

All ids come from the client tables; nothing was taken from the misaligned
`$XDG_DATA_HOME/bezgelor/re/json` files.

1. **World and queue.** `MatchingGameMap` gives the world id of every queueable
   instance (and its Prime variants); `World` gives the map asset and chunk
   bounds; `ClientData_listing.txt` lists the map's `.area` files.
2. **Public event.** Every dungeon and adventure runs as a `PublicEvent` in its
   world (`worldId`). Its `PublicEventObjective` rows are the boss kills, the
   optional objectives, the challenges (category 3) and the medal points.
   Objectives point at `TargetGroup` rows (type 1 = a list of Creature2 ids, type
   11 = a union of target groups) and at `WorldLocation2` anchors.
3. **Creatures.** Developer descriptions on `Creature2` rows are tagged: `[STL]`
   Stormtalon's Lair, `[KV]` Kel Voreth, `[SK]` Skullcano, `[TS]` Sanctuary of the
   Swordmaiden, `[UP]` Ultimate Protogames, `[UPJ]` Protogames Academy; adventures
   use `Hycrest Adventure`, `NWADV`, `Galeras Adventure`, `Whitevale Adventure` /
   `AdvWhitevale`, `Malgrave Adventure` and `Levian Bay Adventure`. Dungeon rows
   also carry `eNNN`, the id of the objective they belong to (`e312` = objective
   312, Blade-Wind the Invoker). Normal creatures are tier 1 at the dungeon level;
   veteran creatures are separate rows at level 50, tier 5. **Prime has no rows of
   its own**: the Prime queues reuse the veteran creatures and scale them through
   `World.primeLevelMax` / `veteranTierScalingType`.
4. **Abilities.** `Spell4` descriptions use the same tags (`[STL] e314 - (N/V)
   Stormtalon - Static Wave - Base`), so boss kits come straight out of the
   client: cast and channel times, `Spell4Telegraph` -> `TelegraphDamage` shapes
   with sizes and timings, and `Spell4Effects` (damage coefficients, CC, proxies,
   summons, teleports to `WorldLocation2` ids). Damage effects come in pairs gated
   by a Difficulty prerequisite (`Prerequisite` type 143, value 0 = normal, 1 =
   veteran); the tables show them as `3N/4V`.
5. **Anchors.** `WorldLocation2` rows in the world, reverse-referenced from
   `PublicEventObjective`, `Quest2`, `QuestDirectionEntry`, `QuestObjective` and
   teleport effects. Unreferenced rows are still listed; clusters of them usually
   mark spawn rings, cages or teleport targets, and the docs say which are guesses.
6. **Branches.** Adventure choices are `PublicEventVote` rows (titles, options,
   durations); sub-events are `PublicEvent` rows of type 11 with a parent event.

What the client does **not** have: spawn lists, patrol paths, boss rotations
(which ability when), enrage timers, interrupt-armor values outside spell
effects, loot tables, and the map terrain (`.area` files are not extracted; they
are only listed).

## Instances

| Instance | Doc | World | Kind, level | Completeness | Best public source |
|---|---|---|---|---|---|
| Stormtalon's Lair | [stormtalons-lair.md](stormtalons-lair.md) | 382 | dungeon 20 / vet 50 | **A**, built to Level 3 (2026-10-12) | Dulfy veteran guide, archive wiki, Reloaded notes |
| Ruins of Kel Voreth | [ruins-of-kel-voreth.md](ruins-of-kel-voreth.md) | 1336 | dungeon 25 / vet 50 | **A** | Dulfy veteran guide, archive wiki |
| Skullcano | [skullcano.md](skullcano.md) | 1263 | dungeon 35 / vet 50 | **B** | archive wiki (no veteran numbers anywhere) |
| Sanctuary of the Swordmaiden | [sanctuary-of-the-swordmaiden.md](sanctuary-of-the-swordmaiden.md) | 1271 | dungeon 40 / vet 50 | **B** | archive wiki, Reloaded notes |
| Ultimate Protogames | [ultimate-protogames.md](ultimate-protogames.md) | 2980 | dungeon 50 (Prime queues only) | **C** | Jabbithole objectives and NPC pages; rooms documented, rotations not |
| Protogames Academy | [protogames-academy.md](protogames-academy.md) | 3173 | dungeon 10 / vet 50 | **B** | partial wsguides guide, patch notes |
| The Hycrest Insurrection | [hycrest-insurrection.md](hycrest-insurrection.md) | 1149 | adventure 15, Exile only | **B** | Jabbithole sub-events, GameSkinny branch map |
| War of the Wilds | [war-of-the-wilds.md](war-of-the-wilds.md) | 1393 | adventure 25 / vet 50 | **B**, built to Level 2 (2026-10-13) | archive wiki, OwnedCore veteran guide |
| The Siege of Tempest Refuge | [siege-of-tempest-refuge.md](siege-of-tempest-refuge.md) | 1233 | adventure 30 / vet 50 | **B** | mmorpg-life guide, Jabbithole divisions |
| Crimelords of Whitevale | [crimelords-of-whitevale.md](crimelords-of-whitevale.md) | 1323 | adventure 40 / vet 50 | **B** | archive wiki, Jabbithole sub-events |
| The Malgrave Trail | [malgrave-trail.md](malgrave-trail.md) | 1181 | adventure 45 / vet 50 | **B** | archive wiki, Jabbithole destinations |
| Bay of Betrayal | [bay-of-betrayal.md](bay-of-betrayal.md) | 3176 | adventure 50 (Veteran queue only) | **B**, built to Level 2 (2026-10-13) | official Deep Dive, QueueTimes PTR walkthrough |
| The Gambler's Ruin (Exile arkship tutorial) | [exile-arkship.md](exile-arkship.md) | 1537 | tutorial 1-3, solo | **B** | wildstar.fandom.com quest pages, Reloaded dev blog; spawns on anchors (no capture) |
| The Destiny (Dominion arkship tutorial) | [dominion-arkship.md](dominion-arkship.md) | 1634 | tutorial 1-3, solo | **B** | client tables; spawns on anchors (no capture) |

Completeness: **A** client ids, objectives, abilities and a public-record
walkthrough with numbers (HP, interrupt armor, thresholds) per boss; **B** client
data complete, mechanics described but numbers or branching rules partial; **C**
client data complete, mechanics thin. In every instance the **positions are the
weakest part**: bosses and objective objects sit on client anchors, trash packs
are placeholders.

Other findings that apply to all of them:

- Adventure veteran creatures are tier 3 (dungeons use tier 5) (derived).
- Every dungeon's public event carries the medal points per objective; the
  bronze/silver/gold point thresholds are not in the tables that were read.
- The open-world entrance portals and adventure Sim Core entrances were found in
  the NF world DB captures (cited per doc), except Bay of Betrayal's.
- The raid files in the same directory (`genetic-archives.json`, `datascape.json`,
  ...) come from a parallel pass (`tools/research/`, `docs/raids/`) with a
  different JSON shape (`encounters[].spawn`, `trash[]`, `est_max_health`).
  Since F4b (2026-10-11) every file is in one format, `bezgelor.instance.v2`
  (below), loaded by `BezgelorData.Instances`.

## How an implementation agent should use these docs

1. Start from the JSON (`apps/bezgelor_data/priv/data/instances/<slug>.json`), not
   from the prose. It has the objectives (straight from the client), the anchors,
   the spawn list (each entry labelled), the doors and each encounter's ability
   list with Spell4 ids and telegraphs.
2. Build the instance on the planned foundations: F4 instanced maps (enter
   through the `InstancePortal` creature or the matching queue, start at the
   entrance anchor) and F3 zone scripting (an Elixir behaviour on NF's hooks). As
   in NF's expedition scripts (`NexusForever.Script.Instance`, e.g.
   `FragmentZeroMapScript` = world id + public event id), the map script starts the
   public event; the event's objectives drive progression; boss kills complete
   KillTargetGroup objectives by themselves; script objectives (type 5) are
   completed by the encounter script.
3. Boss scripts cast the client's spells. Prefer the **base** spell in each table
   and let the proxies it lists fire from the spell system (F2 effect coverage:
   Proxy, ForcedMove, CCStateSet, Absorption, SummonCreature, Teleport,
   UnitPropertyModifier). Use the rotations in the docs as a starting point; they
   are **reference** where a guide gave timings and **guess** otherwise.
4. Treat every **guess** placement as a placeholder to be corrected in the client
   (walk the map, adjust, update the JSON and the doc). Keep the labels honest:
   when a placement is confirmed in the client, change it to `derived` with a
   note on how it was confirmed.
5. The existing `apps/bezgelor_data/priv/data/instances.json`,
   `instance_bosses.json`, `instance_spawns.json`, `dungeon_waypoints.json`,
   `encounters/*.json` and the boss modules under
   `apps/bezgelor_world/lib/bezgelor_world/encounter/bosses/` predate this pass.
   They use invented ids, positions and abilities (for example Stormtalon with
   500,000 health and an invented "Eye of the Storm" add phase) and should be
   replaced, not extended (master-plan F1).

## Data format v2 (`bezgelor.instance.v2`, F4b)

One machine-readable file per instance:
`apps/bezgelor_data/priv/data/instances/<slug>.json`; the world bosses share
`world-bosses.json`, which holds them under `instances[]`. Dungeons, adventures,
expeditions, raids and world bosses all use this format, loaded by
`BezgelorData.Instances` (instanced maps, F4: spawns per instance, entrances,
group size, lockouts; scripts, F3: `encounters[].script`).

`tools/research/instance_v2.py` converts the older shapes (the dungeon pass's
`bezgelor.instance.v1`, the raid pass's `_meta` files, the world boss
`world_bosses[]` file) and the generators call it before writing:
`dungeons/gen_json.py` (`from_dungeon_v1`), `gen_raid.py` (`from_raid`),
`gen_wb.py` (`from_world_bosses`, keeping hand-written `script` blocks),
`overlay.py` and `wb_ref.py` (edit v2 files in place).

Labels are always `source` (`derived`, `reference` or `guess`) plus a free-text
`basis` (the table row, the URL, or the reasoning). The raid pass's free-text
`label` and URL `source` both end up in `basis`. Every spawn, entrance and
ability carries one (`BezgelorData.Instances.validate/1`, tested).
`script` blocks are the F3 encounter format, copied untouched.

Common to every kind:

```text
schema "bezgelor.instance.v2", slug, name,
kind          dungeon | adventure | expedition | raid | world_boss
world_id, world_asset, zone_ids, public_event_ids, matching_game_map_ids?
group_size    {max, source, basis}                     (instanced kinds)
lockout       {period: none | daily | weekly, source, basis}
spawn_source  "world_spawns" when the creatures come from the world's capture
              (creature_spawns.json, NF world DB) instead of spawns[]
entrances[]   kind (start | open_world_portal | exit_portal | housing_portal), label, world_id,
              position [x,y,z] (none: housing_portal), yaw, world_location_id?, creature_id?,
              instance_portal_id?, spawned_by?, source, basis
spawns[]      id, label, creature_id {normal, veteran?}, position, yaw, role
              (boss | miniboss | add | helper | flavour | object | portal),
              pack?, encounter?, source, basis
encounters[]  id, name, order?, objective_id?, creature_id {normal, veteran?},
              creatures[]?, adds[]?, location?, phases?, interrupt_armor?,
              enrage?, abilities[] {..., source, basis}, reference?, script?
```

An entrance's `spawned_by` names who puts the unit up: absent, the data's own
`spawns[]` (a standing unit); `"script"`, the map script of that world, which
the entrance's `basis` names (the Datascape's exit when Avatus dies, Fragment
Zero's exit ship when the expedition ends). The instance exit tests
(`apps/bezgelor_world/test/bezgelor_world/zone/instance_exits_test.exs`) assert
a standing exit against the spawns and drive each script-owned exit's script to
the point it spawns the unit, so a position that only a script uses is still
checked.

Raids keep their extra research (`world`, `public_event`, `minibosses`,
`events`, `trash`, `trash_abilities`, `objectives`, `reference`); world bosses
keep theirs (`public_event`, `zones`, `respawn_controller`, `data_cache`,
`arrival_countdown_ms`, `objectives`, `reference`), and their boss is
`encounters[0]` (its script on it).

The dungeon and adventure fields in detail (v1 had the same apart from the
labels on entrances and the `kind`/`world_id` of each entrance):

```text
slug, name, kind, level, difficulties, world_id, world_asset, zone_ids,
public_event_ids, matching_game_map_ids
entrances[]   kind, label, world_id, position [x,y,z], yaw, world_location_id?,
              creature_id?, source, basis
objectives[]  event_id, objective_id, type, count, target_group_id, creature_ids,
              world_location_id, position, medal_points, category, fail_ms, text
anchors[]     world_location_id, position, yaw, radius, zone_id, referenced_by, use
doors[]       creature_id, opens_on_objective, position, yaw, source, basis
spawns[]      id, label, creature_id {normal, veteran}, position, yaw,
              pack?, encounter?, source, basis
encounters[]  id, name, objective_id, creature_id, phases, interrupt_armor,
              enrage, adds, notes, implementation,
              abilities[] {name, spell4_id, spell4_base_id, client_description,
                           cast_ms, channel_max_ms, cooldown_ms, range,
                           telegraphs[] {telegraph_damage_id, shape, params,
                                         start_ms, end_ms, offset_xz, rotation},
                           proxies_spell4_ids, summons_creature_ids, source}
sources[]     URLs used for reference facts
```

Positions use the client's convention: `[x, y, z]` with y up (WorldLocation2
`position0..2`). Yaw is in degrees about +y, taken from the WorldLocation2 facing
quaternion where an anchor was used.

## Reproducing the client extraction

`tools/research/dungeons/` has the generators (extract, dump, ability tables,
doc parts, JSON) and the guess modules that hold every reference and guess fact
for the JSON. See its README.

## Recommended implementation order

1. **Stormtalon's Lair**: linear, three bosses with complete client kits and the
   best numbers; exercises F3 health triggers, interrupt armor (F2), adds and a
   random miniboss.
2. **Ruins of Kel Voreth**: linear, good numbers; adds hazards (bone cages,
   lasers) and Drokk's phased add waves.
3. **Protogames Academy**: a level-10 boss gauntlet, short, and teaches the same
   interrupt mechanics; good for a low-level test path.
4. **Skullcano**, then **Sanctuary of the Swordmaiden** (branching path, wing
   selection, the Spiritual Revival event).
5. Adventures need a vote handler and sub-event chaining first (NF has
   `OnVoteFinished`): **Hycrest** (smallest branch graph), then **Crimelords** and
   **Malgrave** (largest), with **War of the Wilds** and **Tempest Refuge**
   needing their own systems (lanes and totems; troop placement and morale).
6. **Ultimate Protogames** and **Bay of Betrayal** last: many bespoke rooms and
   the thinnest public record.
