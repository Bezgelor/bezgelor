# Zoetic

World boss. Labels: **derived** = client tables, **reference** = public record (URL), **guess** = extrapolation. See [the raids README](../raids/README.md). Data: `apps/bezgelor_data/priv/data/instances/world-bosses.json` (slug `zoetic`).

## Summary

| | | Label |
|---|---|---|
| Public event | **491** "Forgotten Trial of Tresayne [GROUP 20+]" (min level 47, flags 256, reward rotation 29) | derived (PublicEvent 491) |
| World | 22 `Map\Western` | derived |
| Zone | The Silent Clearing (2787) < Northern Wilderrun (1406) < Wilderrun (1402) | derived (WorldZone) |
| Boss location | WorldLocation2 40639 (1092.6, -699.0, -3605.4), radius 130.3 | derived |
| Location (public record) | Northern Wilderrun, The Silent Clearing, next to the Sanctuary of the Swordmaiden entrance. | reference: http://dulfy.net/2014/07/24/wildstar-world-boss-raid-attunement-guide/ (archive 20140727195600); https://wildstar.fandom.com/wiki/Patch_09/29/2015 |
| Boss creature | 43506 "Zoetic" (Raid Prime (20 Man), tier 6, level 50) | derived (Creature2) |
| Est. health | 16,781,287 | derived (the creature formula: BaseHealth' + 14 x Stamina', level 50, Creature2 43506) |
| Respawn controller | 71843 "Zoetic's Presence" ([WB] Wilderrun - Zoetic - Zoetic's Presence - Invisible Respawn Unit) | derived |
| Progenitor Data Cache | creature 71753 at (1171.6, -700.0, -3538.2); **75 Progenitor Access Particles** (item 81325) force-spawn the boss; resets for **3600000 ms** (1 h) after a kill | derived (PublicEventObjective type 7/13) |
| Arrival countdown | 120000 ms ("Zoetic is coming…") | derived; the 2-minute value was normalized on 12/09/2015, reference: https://wildstar.fandom.com/wiki/Patch_12/09/2015 |
| Natural respawn | 1-2 days after a kill (post-Reloaded) | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Group | balanced for 20: 1-2 tanks, 2-3 healers, the rest DPS; no hard limit | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Contract / achievement | Olyssia Obliteration / - | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |

## History

- Pre-Reloaded: level 40, 5,760,045 HP. No map icon; players killed a ring of 12 stone "Primal Sacrifices" to summon him (nf-worlddb has those 12 spawns around Zoetic's Essence 51100 at (1090.1, -694.2, -3595.4)). (reference)
- https://wildstar.fandom.com/wiki/Patch_09/29/2015: "Primal Sacrifices are no longer required"; always level 50. (reference)

## Strategy (reference)

Called the hardest world boss and often skipped (https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html).

## Abilities (derived)

Spell4 rows whose internal description names this boss. Telegraph params follow NF `Telegraph.cs`: circle [radius]; cone [inner, radius, angle]; rect/square [half-width, height, length]; ring [inner, outer].

| Ability | Spell4 | Telegraph | Timing | Internal / effects |
|---|---|---|---|---|
| Flash Flood | 48120 | cone[9.0, 12.0, 75.0] | channel 10s | [WB] Wilderrun - Zoetic - Flash Flood (0d dmg) - Wave Proxy — CCStateSet, Damage, Fluff, ForcedMove, Proxy; CC Knockback |
| Flash Flood | 48124 | cone[9.0, 12.0, 75.0] | channel 10s | [WB] Wilderrun - Zoetic - Flash Flood (120d dmg) - Wave Proxy — CCStateSet, Damage, Fluff, ForcedMove, Proxy; CC Knockback |
| Flash Flood | 48125 | cone[9.0, 12.0, 75.0] | channel 10s | [WB] Wilderrun - Zoetic - Flash Flood (240d dmg) - Wave Proxy — CCStateSet, Damage, Fluff, ForcedMove, Proxy; CC Knockback |
| Flash Flood | 48128 | circle[12.0]; ring[50.0, 65.0] | cast 3.0s | [WB] Wilderrun - Zoetic - Flash Flood - Base — Proxy, SpellForceRemove |
| Flash Flood | 48133 | cone[9.0, 12.0, 75.0] | channel 10s | [WB] Wilderrun - Zoetic - Flash Flood (60d dmg) - Wave Proxy — CCStateSet, Damage, Fluff, ForcedMove, Proxy; CC Knockback |
| Flash Flood | 48137 | cone[9.0, 12.0, 75.0] | channel 10s | [WB] Wilderrun - Zoetic - Flash Flood (180d dmg) - Wave Proxy — CCStateSet, Damage, Fluff, ForcedMove, Proxy; CC Knockback |
| Flash Flood | 48138 | cone[9.0, 12.0, 75.0] | channel 10s | [WB] Wilderrun - Zoetic - Flash Flood (300d dmg) - Wave Proxy — CCStateSet, Damage, Fluff, ForcedMove, Proxy; CC Knockback |
| Tornado | 48317 | - | - | [DEP][WB] Wilderrun - Zoetic - Tornado —  |
| Natural Might | 69490 | - | cast 6.5s, channel 120s | [WB] Wilderrun - Zoetic - Mossy Guardian - Natural Might — UnitPropertyModifier |
| Waterlogged | 69608 | - | channel 6s | [WB] Wilderrun - Zoetic - Waterlogged — Fluff |
| Raging Storms | 69713 | circle[100.0] | cast 3.0s, channel 30s | [WB] Wilderrun - Zoetic - Raging Storms — Damage, Fluff, Proxy |
| Knockback | 69740 | - | channel 6s | [WB] Wilderrun - Zoetic - Knockback Buffer — Fluff |
| Conduction | 82429 | - | - | [WB] Wilderrun - Zoetic - Nature's Fury - Conduction - Trigger Proxy — Proxy, RavelSignal |
| Rampant Growth | 82430 | - | - | [WB] Wilderrun - Zoetic - Nature's Fury - Rampant Growth Trigger Proxy — Proxy, RavelSignal |
| Flash Flood | 82468 | - | - | [WB] Wilderrun - Zoetic - Flash Flood - 0d Visual — Fluff |
| Flash Flood | 82470 | - | - | [WB] Wilderrun - Zoetic - Flash Flood - 60d Visual — Fluff |
| Flash Flood | 82471 | - | - | [WB] Wilderrun - Zoetic - Flash Flood - 120d Visual — Fluff |
| Flash Flood | 82472 | - | - | [WB] Wilderrun - Zoetic - Flash Flood - 180d Visual — Fluff |
| Flash Flood | 82473 | - | - | [WB] Wilderrun - Zoetic - Flash Flood - 240d Visual — Fluff |
| Flash Flood | 82474 | - | - | [WB] Wilderrun - Zoetic - Flash Flood - 300d Visual — Fluff |
| Flash Flood | 82476 | cone[9.0, 12.0, 75.0] | channel 10s | [WB] Wilderrun - Zoetic - Flash Flood (30d dmg) - Wave Proxy — CCStateSet, Damage, Fluff, ForcedMove, Proxy; CC Knockback |
| Flash Flood | 82477 | cone[9.0, 12.0, 75.0] | channel 10s | [WB] Wilderrun - Zoetic - Flash Flood (150d dmg) - Wave Proxy — CCStateSet, Damage, Fluff, ForcedMove, Proxy; CC Knockback |
| Flash Flood | 82478 | cone[9.0, 12.0, 75.0] | channel 10s | [WB] Wilderrun - Zoetic - Flash Flood (270d dmg) - Wave Proxy — CCStateSet, Damage, Fluff, ForcedMove, Proxy; CC Knockback |
| Flash Flood | 82484 | - | - | [WB] Wilderrun - Zoetic - Flash Flood - 30d Visual — Fluff |
| Flash Flood | 82486 | - | - | [WB] Wilderrun - Zoetic - Flash Flood - 150d Visual — Fluff |
| Flash Flood | 82487 | - | - | [WB] Wilderrun - Zoetic - Flash Flood - 270d Visual — Fluff |
| Flash Flood | 82496 | circle[12.0] | - | [WB] Wilderrun - Zoetic - Flash Flood - Center Aura — Fluff, ForcedMove |
| Flash Flood | 82497 | ring[50.0, 65.0] | - | [WB] Wilderrun - Zoetic - Flash Flood - Donut Aura — Fluff, ForcedMove |
| Thunderclap | 82518 | - | cast 3.5s | [WB] Wilderrun - Zoetic - Thunderclap - Base — Damage, Fluff |
| Conduction | 82551 | circle[4.0] | cast 4.0s, channel 6s | [WB] Wilderrun - Zoetic - Nature's Fury - Conduction - TAE Proxy — Damage, Proxy |
| Nature's Fury | 82552 | - | channel 6s | [WB] Wilderrun - Zoetic - Nature's Fury - AE Proxy — Fluff |
| Storm Shield | 82555 | circle[12.0] | - | [WB] Wilderrun - Zoetic - Storm Shield - Base — ForcedMove, UnitStateSet |
| Shock Wave | 82567 | - | - | [WB] Wilderrun - Zoetic - Shock Wave - Base — CCStateSet, Damage; CC Disorient/Knockback |
| Rampant Growth | 82583 | square[5.5, 15.0, 5.5]; square[5.5, 15.0, 5.5] (+1) | channel 180s | [WB] Wilderrun - Zoetic - Nature's Fury - Rampant Growth AE Proxy — Damage, Fluff |
| Rampant Growth | 82684 | square[5.5, 15.0, 5.5]; square[5.5, 15.0, 5.5] (+1) | cast 4.0s | [WB] Wilderrun - Zoetic - Nature's Fury - Rampant Growth Cast Proxy — Proxy |
| Hungering Seeds | 82697 | - | - | [WB] Wilderrun - Zoetic - Hungering Seeds — Damage |
| Hungering Roots | 82698 | square[5.5, 15.0, 5.5]; square[5.5, 15.0, 5.5] (+1) | channel 180s | [WB] Wilderrun - Zoetic - Nature's Fury - Hungering Roots Aura Proxy — Damage, Fluff, Proxy |
| Conductive Basin | 82700 | circle[4.0] | channel 180s | [WB] Wilderrun - Zoetic - Nature's Fury - Conductive Basin — CCStateSet, Damage, Fluff; CC Stun |
| Tornado | 82739 | circle[4.0] | - | [WB] Wilderrun - Zoetic - Tornado - Aura — Damage, DespawnUnit, Fluff, ForcedMove |
| Tornado | 82741 | - | - | [WB] Wilderrun - Zoetic - Tornado - Find Guardian — Proxy |
| Tornado | 82742 | - | - | [WB] Wilderrun - Zoetic - Tornado - Find Player Near Guardian — RavelSignal |
| Guardian of the Forest | 82749 | - | cast 3.0s | [WB] Wilderrun - Zoetic - Tornado - Guardian of the Forest — Proxy, RavelSignal |
| Grounded | 82750 | - | channel 6s | [WB] Wilderrun - Zoetic - Grounded — Fluff |
| Moment of Opportunity | 82753 | - | - | [WB] Wilderrun - Zoetic - MOO — CCStateSet, Proc; CC Vulnerability |
| Nature's Fury | 82755 | - | - | [WB] Wilderrun - Zoetic - Nature's Fury - Base — Proxy |
| Nature's Fury | 82765 | - | - | [WB] Wilderrun - Zoetic - Nature's Fury - Buffer Proxy — Fluff |

## Mapping public-record mechanics to spells

| Mechanic | Spell4 / creature | Public description | Label |
|---|---|---|---|
| Flash Flood | 48128 base (circle r12 + ring 50-65) → 12 directional wave proxies (30° steps, 48120-48138/82476-82478) | water waves | derived |

## Adds and helpers (derived)

- 50090 "Flash Flood": [WB] Wilderrun - Zoetic - Flash Flood - Invisible Unit (None)
- 51091 "Primal Sacrifice": [WB] Wilderrun - Zoetic - Primal Sacrifice - PE 491 - Forgotten Trial of Tresayne [WBT] (Group Prime)
- 51100 "Zoetic's Essence": [WB] Wilderrun - Zoetic - Essence (None)
- 58944 "Swarm": [WB] Wilderrun - Zoetic - Swarm Invis Unit (Raid Prime (20 Man))
- 59000 "Tornado": [WB] Wilderrun - Zoetic - Tornado - Invisible Unit (Raid Prime (20 Man))
- 59029 "Mossy Guardian": [WB] Wilderrun - Zoetic - Mossy Guardian (Raid Fodder (20 Man))
- 59100 "Infested Root": [WB] Wilderrun - Zoetic - Infested Root (Raid Grunt (20 Man))
- 59268 "Infused Rootbrute": [WB] Wilderrun - Zoetic - Infused Rootbrute (Raid Minion (20 Man))
- 59376 "Defiled Ground": [WB] Wilderrun - Zoetic - Defiled Ground (None)

## Implementation notes

- Drive it with public event 491. Objectives: 2174 type 7 "Place $m(item=81325) into the $(creature=71753) or wait for "; 2175 type 13 "The Primal Life gathers while the $(creature=71753) is reset" 3600000ms; 2176 type 0 "Kill $(creature=43506), if you are worthy"; 5036 type 13 "$(creature=43506) is reforming..." 120000ms.
- State machine (**guess**, built from the objective types): `idle (respawn timer 24-48h)` or `cache filled (75 PAP)` → `arrival countdown` → `active (kill objective)` → `defeated` → `cache reset 1h` → idle. Pick the natural respawn uniformly in 24-48h, from the official "1-2 days".
- Spawn the boss at the boss location above and the Data Cache at its location. Open tagging and reward bags for all participants (https://wildstar.fandom.com/wiki/Patch_10/21/2015).
- Ability cadences aren't published. Start with the cast times above and **guess** cooldowns of 15-30s for single-target abilities and 45-60s for raid-wide ones.

## Level 2 (2026-10-13)

`BezgelorWorld.Scripts.Zoetic` on the generic encounter runner, the `WorldBoss` map script and `Scripts.BossKit`. Full account, sources and the client test checklist: `docs/research/2026-10-13-world-bosses-level-2c.md`. Era: the target is the final live game (the Reloaded build of 2015-09-29 and later); older facts are marked with their era.

**Still a fight in the final game?** Yes: 46 `[WB] Wilderrun - Zoetic` Spell4 rows (the Reloaded kit; the auto-attack row 69613 is not in the data list), Creature2 43506 (Raid Prime, level 50),
PublicEvent 491, the Mossy Guardian, Tornado and Flash Flood creatures. Nothing is retired. A data test holds the kit to it.

**Level 1.** He spawns at his anchor (WorldLocation2 40639) when public event 491 starts (summon, natural respawn 24 to 48 hours; "reforming",
objective 5036, 120 s); the kill objective is 2176. Level 50, health 16,781,287 (formula); before the Reloaded patch he was level 40 with 5,760,045
health and needed twelve Primal Sacrifices (Jabbithole, Drop 5, archived: older era). His world, Western (22), holds four world bosses; a
signal that names none goes to Dreamspore.

Reference: the Reloaded patch notes (2015-09-29): "The wildlife around the entrance to Sanctuary of the Sword Maiden is now five-man group
content. Zoetic's Primal Sacrifices are no longer required to spawn him. Encounter has been updated and he is now always level 50."; the
Dulfy guide (2014-07-24, archived): no map icon, kill the stone mobs in a circle to spawn him (launch era); the Gaiscioch thread: the
hardest world boss, often skipped. The launch kit of the Jabbithole page (older era: Lightning Strike, Raging Storms, Flash Flood, Noxious
Ground, Rusting Grasp, Swat, Pound, Shocking Explosion, Shocking Strike, Conductive Water) is replaced by the Reloaded rows below; Raging
Storms, Flash Flood and the Conductive Water of Conduction survive in it.

| Mechanic | Spell4 | How | Label |
|---|---|---|---|
| Overgrowth | 69613 | the auto: an 8 x 20 m strip, a 2 s cast, magic damage; the pipeline's | derived |
| Flash Flood | 48128 -> 12 wave proxies, 82496, 82497, 82555, 82567 | a 3 s cast: a 12 m circle at the centre and a 50 to 65 m ring move players, twelve wave cones (75 degrees, 12 m, 30 degrees apart) run for 10 s with a knockback and technology damage every 1.5 s, then Shock Wave (damage, disorient 15 s); the pipeline's | derived |
| Raging Storms | 69713 | a 3 s cast, a 30 s channel over 100 m (physical damage every second); the pipeline's. Nobody walks out of 100 m: during the 3 s cast his interrupt armor falls from infinite to 5, and a group that breaks it stops the storm and opens his Moment of Opportunity (82753, 10 s); otherwise it runs in full. Tornados (59000) are set down near a player every 5 s: a 4 m circle, 1.0 x support power a second for 10 s | derived; every 5 s is a guess, the interrupt armor is designed (Kraggar's) |
| Thunderclap | 82518 | a 3.5 s cast; when the bar runs out the whole group (who is in the fight within 150 m; a bystander within 40 m) takes 2.0 x support power (magic) | derived cast; the coefficient is a guess |
| Nature's Fury: Conduction | 82429 -> 82551, 82700 | a 4 m circle under a player after a 4 s cast, then a Conductive Basin for 10 s: it stuns (4 s) and burns every second | derived |
| Nature's Fury: Rampant Growth | 82430 -> 82684, 82583, 82698, 82697 | three 5.5 x 15 m strips 120 degrees apart after a 4 s cast, then Hungering Roots for 10 s: magic damage every 2 s | derived |
| Mossy Guardians | 59029; Natural Might 69490 | two at 40 s and two more every 120 s, at most four; each casts Natural Might on him (a 6.5 s cast, a channel of up to 120 s) | creature and spell derived; the numbers are guesses |
| Cadences | | Flash Flood 55 s, Raging Storms 100 s, Thunderclap 40 s, Conduction 30 s, Rampant Growth 30 s (27 s first, so the two alternate) | guess |
| Damage scale 0.4, leash 100 | | Kraggar's, not simulated (#278) | guess |

Leftovers: #300. Not built: Storm Shield (82555), the Tornado that finds a Mossy Guardian (82741, 82742, 82749), the Infested Root,
Infused Rootbrute, Swarm and Defiled Ground units (no spell of the kit uses them), the Primal Sacrifices that give Progenitor Access Particles (#181), a warning before instant casts (#273).

## Open questions

- Ability cooldowns and phase thresholds.
- Exact natural respawn distribution.
- Loot tables (not in client data).
