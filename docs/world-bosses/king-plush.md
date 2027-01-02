# King Plush

World boss. Labels: **derived** = client tables, **reference** = public record (URL), **guess** = extrapolation. See [the raids README](../raids/README.md). Data: `apps/bezgelor_data/priv/data/instances/world-bosses.json` (slug `king-plush`).

## Summary

| | | Label |
|---|---|---|
| Public event | **847** "His Own Kingdom [GROUP 20+]" (min level 47, flags 256, reward rotation 33) | derived (PublicEvent 847) |
| World | 51 `Map\Eastern` | derived |
| Zone | King Plush's Kingdom (4846) < Eastern Galeras (121) < Galeras (29) | derived (WorldZone) |
| Boss location | WorldLocation2 50698 (6886.0, -552.2, -2415.7), radius 1.0 | derived |
| Location (public record) | South-east Galeras ("King Plush's Kingdom"), reached through the lower Falkrin camp and a dust devil. Replaced Doomthorn in Reloaded. | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html; https://wildstar.fandom.com/wiki/Patch_09/29/2015 |
| Boss creature | 71731 "King Plush" (Raid Prime (20 Man), tier 6, level 50) | derived (Creature2) |
| Est. health | 16,781,287 | derived (the creature formula: BaseHealth' + 14 x Stamina', level 50, Creature2 71731) |
| Respawn controller | 71834 "Queen Plush" ([WB] Galeras - King Plush - Respawning Unit) | derived |
| Progenitor Data Cache | creature 71753 at (6816.1, -535.8, -2465.2); **75 Progenitor Access Particles** (item 81325) force-spawn the boss; resets for **3600000 ms** (1 h) after a kill | derived (PublicEventObjective type 7/13) |
| Arrival countdown | 120000 ms ("King Plush is coming…") | derived; the 2-minute value was normalized on 12/09/2015, reference: https://wildstar.fandom.com/wiki/Patch_12/09/2015 |
| Natural respawn | 1-2 days after a kill (post-Reloaded) | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Group | balanced for 20: 1-2 tanks, 2-3 healers, the rest DPS; no hard limit | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Contract / achievement | Alizar Annihilations / - | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |

## History

- New in Reloaded (https://wildstar.fandom.com/wiki/Patch_09/29/2015): "a swank dust devil in Galeras potentially leading to a showdown with a deadly plushie-obsessed Murgh". https://wildstar.fandom.com/wiki/Patch_12/06/2017: King Plush decor. (reference)
- S2 calls him a Falkrin; the patch notes say Murgh. (reference)

## Strategy (reference)

Jump before his air attack lands (https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html).

## Abilities (derived)

Spell4 rows whose internal description names this boss. Telegraph params follow NF `Telegraph.cs`: circle [radius]; cone [inner, radius, angle]; rect/square [half-width, height, length]; ring [inner, outer].

| Ability | Spell4 | Telegraph | Timing | Internal / effects |
|---|---|---|---|---|
| Windbreak | 82453 | cone[0.0, 60.0, 300.0] | cast 1.0s | [WB] Galeras - King Plush - Blocking — CCStateSet, Damage, Fluff, FullScreenEffect, NpcExecutionDelay, Proc, Proxy; CC Pacify |
| Foul Weather | 82456 | circle[7.0] 0-2500ms | cast 2.5s | [WB] Galeras - King Plush - Lightning GTAE Proxy — Damage, ForcedMove |
| Foul Weather | 82462 | - | - | [WB] Galeras - King Plush - Lightning Base — Proxy, RavelSignal |
| Whirlwind Uppercut | 82467 | circle[7.0] | cast 0.7s | [WB] Galeras - King Plush - Uppercut — Damage, Fluff, ForcedMove, ThreatModification |
| A Foul Wind Blows | 82475 | cone[2.0, 50.0, 75.0] | cast 2.0s | [WB] Galeras - King Plush - Fart — Damage, ForcedMove, Proxy |
| A Foul Wind Blows | 82485 | - | - | [WB] Galeras - King Plush - Fart Debuff — CCStateSet, Damage; CC Disorient |
| Moment of Opportunity | 82488 | - | - | [WB] Galeras - King Plush - MOO — CCStateSet, Proxy; CC Vulnerability |
| King Crusher | 82499 | - | cast 14.0s | [WB] Galeras - King Plush - Ground Slam — Damage, ForcedMove |
| Windbreak | 82568 | - | cast 16.0s | [WB] Galeras - King Plush - Cast Base — Proxy |
| Prevailing Winds | 82770 | - | - | Galeras - King Plush Transport - Slow Fall - KDM — UnitPropertyModifier |

## Mapping public-record mechanics to spells

| Mechanic | Spell4 / creature | Public description | Label |
|---|---|---|---|
| "air attack" | 82499 King Crusher (14s cast, damage + forced move) | jump before it lands | guess |

## Implementation notes

- Drive it with public event 847. Objectives: 4989 type 13 "The $(creature=71753) is resetting. Once this timer is compl" 3600000ms; 4990 type 7 "Place $m(item=81325) into the $(creature=71753) or wait for "; 4991 type 0 "Defeat $(creature=71731)"; 5029 type 13 "$(creature=71731) is coming..." 120000ms.
- State machine (**guess**, built from the objective types): `idle (respawn timer 24-48h)` or `cache filled (75 PAP)` → `arrival countdown` → `active (kill objective)` → `defeated` → `cache reset 1h` → idle. Pick the natural respawn uniformly in 24-48h, from the official "1-2 days".
- Spawn the boss at the boss location above and the Data Cache at its location. Open tagging and reward bags for all participants (https://wildstar.fandom.com/wiki/Patch_10/21/2015).
- Ability cadences aren't published. Start with the cast times above and **guess** cooldowns of 15-30s for single-target abilities and 45-60s for raid-wide ones.

## Level 2 (2026-10-13)

`BezgelorWorld.Scripts.KingPlush` (an encounter module, `script.module` in `world-bosses.json`) on the generic encounter runner, the
`WorldBoss` map script for the lifecycle and `Scripts.BossKit`. Full account, sources and the client test checklist: `docs/research/2026-10-13-world-bosses-level-2c.md`. Era: the target is the final live game (the Reloaded build of 2015-09-29 and later); older facts are marked with their era.

**Still a fight in the final game?** Yes: ten `[WB] Galeras - King Plush` Spell4 rows, Creature2 71731 (Raid Prime, level 50), PublicEvent
847 and the yells of Creature2ActionText 1135 ("No plushies? You die!", "Plush crush!", "Time for cuddles?"). Unlike Doomthorn, whom he
replaced, nothing is retired. A data test holds the kit to it.

**Level 1.** He spawns at his anchor (WorldLocation2 50698) when public event 847 starts (summon, natural respawn 24 to 48 hours); the
countdown is objective 5029, the kill objective 4991. Level 50, health 16,781,287 (formula). His world, Eastern (51), holds four world
bosses; a signal that names none goes to Kraggar.

Reference: "a swank dust devil in Galeras potentially leading to a showdown with a deadly plushie-obsessed Murgh" (Reloaded patch notes,
2015-09-29); "Jump before his air attack lands" (Gaiscioch thread). Nothing else about the fight survives (no archived Jabbithole page, the
fact store has nothing for creature 71731).

| Mechanic | Spell4 | How | Label |
|---|---|---|---|
| Whirlwind Uppercut | 82467 | 0.7 s cast, a 7 m circle round the target: damage, a knock up, a threat change (the tank buster); the pipeline's | derived |
| Foul Weather | 82462 -> 82461 -> 82456 | Lightning Base ticks every 5 s; a Target Selector proxies the GTAE: a 7 m circle under a player, 2.5 s of warning, magic damage and a push; three strikes five seconds apart from a hazard unit | derived tick; the count is a guess |
| Windbreak | 82568 -> 82453 -> 82488 -> 82475 -> 82485 | a 16 s cast; the Blocking row blows a 60 m, 300 degree cone for 15 s (damage every 0.5 s; the 60 degrees behind him are out of it); 15 s after the start Moment of Opportunity makes him Vulnerable (50% more damage taken) for 7 s and he breaks wind behind him (A Foul Wind Blows: a 50 m, 75 degree cone, a damage-over-time and a disorient). The tables delay the Proxy to the Moment of Opportunity by 15 s; the pipeline waits that long | derived |
| King Crusher | 82499 | Ground Slam, a 14 s cast; when the bar runs out the slam hits everyone in the fight within 200 m, and a bystander within 40 m, whom its spell did not (5.0 x assault power, physical). Read as the "air attack" the players jump: neither its rows (217149, 217150) nor the slam land on a player in a jump | reference reading; the coefficient is a guess |
| Cadences | | Whirlwind Uppercut 20 s, Foul Weather 40 s, Windbreak 75 s, King Crusher 90 s | guess |
| Damage scale 0.4, leash 100 | | Kraggar's, not simulated (#278) | guess |

Leftovers: #299. Not built: the pushes on players (#274), the Dust Devil transport (Spell4 82762-82764 and
Prevailing Winds 82770 exist; no creature or spawn for them), a warning before instant casts (#273), the Data Cache summon (#181).

## Open questions

- Ability cooldowns and phase thresholds.
- Exact natural respawn distribution.
- Loot tables (not in client data).
