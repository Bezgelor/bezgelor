# War of the Wilds to Level 2 (2026-10-13)

Wave E. The adventure's research is `docs/dungeons/war-of-the-wilds.md`; this note is what was built from it, with the basis of each choice and a client test
checklist. Every placement, ability, rule and number in the data carries a label (derived from the client tables, reference from a public source, guess) and a
basis; the choices are in `docs/design/designed-values.md` ("War of the Wilds"). The generator is `tools/research/wotw.py` (with `wotw_events.py`,
`wotw_bosses.py`, `wotw_kits.py`, `wotw_common.py`; `wotw_jh.py` is rebuilt from the page cache by `wotw_jh_build.py`); it patches `war-of-the-wilds.json` and
writes events 158, 165, 170, 171, 175 and 176 into `public_event_dungeons.json` (both already in `provenance.json`). `docs/community/wildstar-delta.md`,
`docs/community/instance-testing.md` and the semantic and reconciliation reports are regenerated.

## Level reached

| Part | Level | What stops it there |
|---|---|---|
| Entry (`!instance enter 1393`, Sim Core 52541 in Whitevale), the way in at WorldLocation2 38048, no lockout, two exits | 1 | the start is the middle of a line of five places in the cavern (guess) |
| The intro "The Short Straw" (events 170 / 171) | 2 | places are the objectives' anchors and the ends of their direction arrows (derived); the lines and the briefing are ours |
| The war: 13 control points, guards, capture and recapture, two armies and their fight, the army level and the client's HUD | 2 | the points' order, the army numbers and what raises the level are guesses (#313, #314) |
| Promotions (three huts, tier-2 and tier-3 units, the shrine upgrades 1 and 2) | 2 | the Promote spells are on no action bar (#314, #317) |
| The five champions (ten classes in two skins) | 2 | heals and roaming are scripted guesses; some class spells not built (#315) |
| Bosses: the three shrine bosses, the Chieftain (Dark Energy by level), the Giant Totems, the Queen | 2 | mechanics beyond the ability lists (#316) |
| Strategy objectives (175 / 176), Request Assistance (165), medals | 2 | the order and timing unite two disagreeing sources (#314) |
| Loot (group boss tier on the bosses) | 1 | no adventure reward table in the client (#217, #317) |
| Veteran | 2 | health from the archived veteran pages |

## Sources used

* The client tables: World 1393, PublicEvent 158, 165, 170, 171, 175, 176 with their 43 objectives (type, count, failure time, flags, anchors), TargetGroup 2727,
  2778, 2812, 2895, 2983, 2991, 6410, 6411, 7951, Creature2 with its descriptions (about 190 rows tagged NWADV / Northern Wilds), Spell4 with casts, telegraphs and
  effects (the control point spells 31568, 43691, the Promote spells 31725-31790, Request Assistance 31967 / 32069, the army disguises, Dark Energy 31711 / 70999),
  the Prerequisite rows behind Dark Energy (29728-29766), Faction2Relationship, WorldLocation2 anchors, LuaEvent.tbl.
* **The client's own HUD addon** (`UI/AdventureNorthernWilds`, extracted under `$XDG_DATA_HOME/bezgelor/client-data/ui_addons`): the events `NWADV_ShowUI`, `HideUI`, `UpdateLevel`
  (0 to 9, "Max Lvl" at 10), `UpdateProgress`, `SkeechBases`, `MoodieBases`, `MeleeShrine`, `MagicShrine`, `HunterShrine` (two ints: the player side's upgrade 0-2 and the
  enemy's) and `KillDeathRatio`. This settled the shape of the state: an army level, two totem counts, three upgrade lines for each side, and kills against deaths.
* Archived Jabbithole NPC pages (Wayback Machine, Drop 4 and 5, snapshots 2014-2025, zone "War of the Wilds", suffix `-32`): 153 pages for this work, fetched politely
  (one request every 2.5 s) into `$XDG_DATA_HOME/bezgelor/re/ground-truth-cache/jabbithole/npcs`, never committed: **health, level, rank and ability lists with Spell4 ids** of
  the bosses, the Chieftain, the Giant Totems, 20 champions (10 with veteran pages for the Exile-named side, 10 for the Dominion-named) and the Moodie and Skeech units
  (`tools/research/wotw_jh.py` keeps the facts and the citation, not the pages). The fact store (`tools/ground_truth/query.py`) held 32 of them and agrees.
* [AW] the archive wiki (boss abilities, champions, the optional objectives, medals), [TTH] Ten Ton Hammer's guide (the 13 totems, the route, the optionals, the bosses'
  places), [OC] OwnedCore's veteran guide with the 2014-06-17 patch notes (medals with exact numbers, the timing and rules of the optionals), [JH] Jabbithole's event pages
  (objective strings, NPC lists). Cached outside the repository, cited by URL in the data.
* The control points' places: Jabbithole's pages of the Energy Node, the Moodie Totem and the Skeech Totem carry them as map dots (found later, 2026-12-22).
* Searched and not found: any page on the army's numbers or the level's rule, the Moodie waves, the champions' rotations in time.

## What the tables gave, and what they did not

They gave the events and objectives (the intro's ten steps, the seven strategy objectives with their failure times, the three resource bars, Assist Your Ally, the three
unnamed medal-like carriers), the creatures (control points, totems, huts, shrines, units and their disguises, champions, bosses) and the spells. **The HUD addon gave the
state**, the **Dark Energy prerequisites gave the Chieftain's scaling by level**, and the **spell costs gave the promotions** (-5 and -10). The anchors gave the geography
of the ends (the Skeech base, the Giant Moodie Totem, the three shrines, the intro). They did not give where the 13 control points are (Jabbithole's pages do), how big an army is, what
raises the level, how the sides fight or any server behaviour (the retail server's "Ravel" signals, RavelSignal effects 81, are not in the tables).

## Design (every choice labelled; the list is in the designed values)

* **The run.** The first player decides the side (166 Dominion: Exile champions, 171 / 176; else 167: Dominion champions, 170 / 175). The adventure's event 158 and the intro
  start together. The intro ends the way every chain does (`Scripts.AdventureChain`); then the war begins.
* **Control points.** 13 Energy Nodes (the first the intro's retake point, the next six neutral, the last six the Moodies'), each with a Moodie Guardian (the basic minion
  plus aura 54647) and two minions but the first. The node's creature row is its state: Energy Node 25429 (neutral), Moodie Totem 26292, Skeech Totem 26291. A player
  activates it; with guards alive the capture is refused.
* **Armies.** Squads of two spawn at every point a side holds (and at the base and the lair), march by the roads (`tools/research/wotw_routes.py`: the ways on foot over the map's own floor) to the front (the first point the Skeech do not hold; the Skeech-held
  point nearest the lair for the Moodies) and fight there. The creature AI does not fight creatures, so the exchange is scripted (`Scripts.WarOfTheWilds.Army`, pure): every two
  seconds each unit hits the nearest enemy in range. Moodies standing 12 s at a Skeech point with nobody near take it back.
* **Level and promotions.** Points from captures, holding, shrines and champion kills make the level (100 a level, ten levels) and the Chieftain's Dark Energy factor
  (1, 0.95, 0.8, 0.65, 0.5, 0.35: derived). A hut promotes a basic Skeech soldier to the line's tier 2 for 5 points, to tier 3 for 10 once the line's shrine is held.
* **Champions.** Five of ten classes (Warrior and Medic always, a second healer, two more), Dominion-named for an Exile group; the archived kits plus Request Assistance
  (Spell4 32069, interrupt it). They roam as a group to an open shrine or the point they do not hold that is nearest their lair (a neutral one is claimed after 24 s, a Skeech one taken back after 12), stay to take it, heal each other (scripted), come back after 60 s.
* **Shrines.** Each shrine boss (the spider in the north, the giant in the middle, the crystal guardian in the south) drops its Ancient Shrine when it dies; taking it gives
  a line of upgrades (Battle, Magic, Hunt), 1 or 2 chosen by activating again; a champion at it for 12 s with nobody near takes it for the Moodies.
* **Strategy objectives.** After 10 and 15 captures (5 and 10 on veteran) or ten minutes, one of seven timed objectives (180 to 300 s); the commander announces it (and names the
  marked champion). Two make gold.
* **Medals** ([OC]): bronze for completing; silver for 5 champion kills more than the team's deaths, all 13 points and one optional; gold two. The carriers are the three
  unnamed initial objectives 5228-5230 (flags 0x2000205 as the other adventures' medal carriers).

## Engine additions (small, additive)

None in the engine. The adventure runs on `Scripts.AdventureChain` (the two intro events), the map hooks `on_public_event_objective` and `on_public_event_finish`,
`Script.Encounter` with two bespoke modules (`.Boss`, `.Champion`: `on_spell_hit`, `on_cast_completed`, `on_interrupted`), spell scripts (`.Spells`) and the client's own
LuaEvents through `{:lua_event, ...}`. No vote is tied to this adventure in the client's tables (`PublicEventVote` names no event), but the generic "Bypass Intro" vote 54 ("Skip Ahead" / "Stay Put", 45 s) exists, the one Hycrest's intro offers (a guess there too), and a contributed set of instance scripts (michaeln23) starts it with the intro events 170 and 171. We do not offer it yet (open question 7), and `no_complete` is not needed (only the briefing completes the intro). It leaves the shared module
(#306: a dying boss despawned before its death hooks run) alone: no WotW boss is part of a chain.

## The scripts

* `Scripts.WarOfTheWilds` (map script, once per instance): the side, the war, the control points and their guards, the armies, the champions, the shrines, the level and the
  HUD, the strategy objectives, the medals, the win and the loss. GM signals (`!script signal <name>`): `skip_intro`, `capture_<n>`, `moodie_<n>`, `level_<n>`, `points_<n>`,
  `strategy`, `strategy_<key>`, `kills_<n>`, `deaths_<n>`, `shrine_<key>`, `muster`, `squad_at`, `win`, `lose`.
* `.Control`, `.Army`, `.Strategy`: pure (levels and fronts; the exchange of blows and the Moodie squad; when and which strategy objective, the medals).
* `.Event` (the intro, bound to events 170 and 171), `.Boss`, `.Champion`, `.Spells`.

Telemetry and game events: `encounter.mechanic` (`start`, `war`, `captured`, `recaptured`, `level`, `shrine`, `boss down`, `champion down`, `strategy`, `promoted`, `assist`,
`won`, `lost`, `call of darkness`), `encounter.phase` / `defeated` (the bosses), `instance.completed` (with the medal and the optionals), `instance.entered`.

## Tests

* `apps/bezgelor_world/test/bezgelor_world/script/war_of_the_wilds_test.exs` (27): the data (every boss, champion and kit labelled and bound once, spells and creatures exist,
  health matches the archived figures, the roster, the intro's chains against the client's objectives, the 13 places, Level 1 facts, the numbers that come from the client) and
  the pure parts (levels, fronts, caps, the exchange, the Moodie squad, when and which strategy objective, the medals, the team).
* `apps/bezgelor_world/test/bezgelor_world/script/war_of_the_wilds_zone_test.exs` (46): zone tests with the client oracle on every packet: all 30 bosses and champions cast their
  rotations (telegraphs accepted); Call of Darkness's adds; Request Assistance; the opening for both sides and the intro chain; the war's start (13 points, guards, champions, the
  Giant Totems) and the HUD's LuaEvents; capture refused and taken; the armies spawn, march and hurt; recapture; a champion falls and returns, healing, the K:D; a shrine boss, its
  shrine, the upgrades, the Moodies taking it back; promotions; the strategy objectives; the level and the Chieftain's damage; the win with gold and with bronze, the loss;
  Request Assistance; veteran.
* `apps/bezgelor_world/test/e2e/wotw_session_test.exs`: a headless client enters, skips the intro, sees the HUD, walks to the spider at Icefury Canyon, pulls it (spell start),
  kills it (`encounter.defeated`, loot on the floor, no lockout, its Ancient Shrine stands).

## Open questions (need the client)

1. Does activating a control point, a hut or a shrine reach the server as `on_activate` through the creature rows' activation spells (31568 / 54657, 1817)? The promotion spells
   and Request Assistance have no action bar, so a player cannot cast them yet.
2. In which order were the control points taken, which way is the lair (east in [TTH]'s words, west in the anchors), and do the units cross walls?
3. Do the HUD's events show as they should (the header appears at the first totem; the shrine icons; K:D)?
4. How does the army fight look without projectiles (stop, face, hurts)? How does the pace feel?
5. Are the champions' roaming and Request Assistance (they run to the pad) believable? Is the Chieftain's damage right at each level?
6. The medal wording: [AW] and [OC] differ; what does the medal screen ask?
7. Was the intro skippable? The client's generic Bypass Intro vote (`PublicEventVote` 54) is offered with Hycrest's intro here (a guess) and
   with the intro events 170 and 171 in contributed scripts; a recording of a retail start would settle it.

## Client test checklist

See the client-test issue #319.

## Issues

Client test: #319. Leftovers (enhancement): #313 the map (control points, lanes, guard packs), #314 the armies, promotions and the army level, #315 champion kits and AI, #316 boss
mechanics, #317 rookie challenge / achievements / rewards / hub / ending / action bars, #318 Level 3. The registry lint (#242) finds no per-id objective references in the new
scripts: the objectives are read from the adventure block (data).

Entrance (adopted 2026-12-23): the group starts at WorldLocation2 38048, the middle of a five-row line 38046-38050 in the Coldburrow Cavern (zone 4361, 3 to 5 units
apart, one facing): a party's arrival formation by its look, and where contributed world data (michaeln23) starts it. Before, it was 20275. The client's direction
arrows settle what stands there: `QuestDirection` 702, of "Kill Rootbrutes guarding the mysterious energy source" (509, 543) and "Build a Skeech Totem" (510, 544),
points at 20275 for a player in the cavern, and 701, of "Meet the professor in the Skeech cave" (508, 542), at 20262. So the rootbrutes and the first Energy Node stand
at 20275 and the professor at 20262; before, the arrow led to an empty place 62 units from the professor. Not seen in a running client yet (#319).
