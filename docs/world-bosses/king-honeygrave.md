# King Honeygrave

World boss. Labels: **derived** = client tables, **reference** = public record (URL), **guess** = extrapolation. See [the raids README](../raids/README.md). Data: `apps/bezgelor_data/priv/data/instances/world-bosses.json` (slug `king-honeygrave`).

## Summary

| | | Label |
|---|---|---|
| Public event | **372** "Dethrone the King [GROUP 20+]" (min level 47, flags 256, reward rotation 27) | derived (PublicEvent 372) |
| World | 22 `Map\Western` | derived |
| Zone | Protostar Honeyworks (4852) < Protostar Honeyworks (42) < Protostar Honeyworks Master (733) < Northeastern Auroria (697) < Auroria (36) | derived (WorldZone) |
| Boss location | WorldLocation2 32687 (-746.6, -828.7, -2238.2), radius 1.0 | derived |
| Location (public record) | North-east corner of Auroria, Protostar Honeyworks. Take the rightmost Wilderrun teleporter and walk west. | reference: https://wildstar.gamepedia.com/King_Honeygrave (archive 20140917); https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |
| Boss creature | 29688 "King Honeygrave" (Raid Prime (20 Man), tier 6, level 50) | derived (Creature2) |
| Est. health | 14,264,586 | derived (the creature formula: BaseHealth' + 14 x Stamina', level 50, Creature2 29688) |
| Respawn controller | 71798 "King Honeygrave" ([WB] Auroria - King Honeygrave - Invisible Respawn Controller) | derived |
| Progenitor Data Cache | creature 71753 at (-804.1, -833.0, -2294.9); **75 Progenitor Access Particles** (item 81325) force-spawn the boss; resets for **3600000 ms** (1 h) after a kill | derived (PublicEventObjective type 7/13) |
| Arrival countdown | 120000 ms ("King Honeygrave is coming…") | derived; the 2-minute value was normalized on 12/09/2015, reference: https://wildstar.fandom.com/wiki/Patch_12/09/2015 |
| Natural respawn | 1-2 days after a kill (post-Reloaded) | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Group | balanced for 20: 1-2 tanks, 2-3 healers, the rest DPS; no hard limit | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Contract / achievement | Olyssia Obliteration / "Hail to the Honey King" | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |

## History

- Pre-Reloaded: level 19, 2,544,921 HP, IAR 12. (reference)
- At launch he reset mid-fight, so he was "always up" (http://dulfy.net/2014/07/24/wildstar-world-boss-raid-attunement-guide/ (archive 20140727195600)). (reference)
- https://wildstar.fandom.com/wiki/Patch_09/29/2015: "Will no longer leave his encounter space". (reference)

## Strategy (reference)

He goes invulnerable to heal; kill the healing hives during those phases (https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html).

## Abilities (derived)

Spell4 rows whose internal description names this boss. Telegraph params follow NF `Telegraph.cs`: circle [radius]; cone [inner, radius, angle]; rect/square [half-width, height, length]; ring [inner, outer].

| Ability | Spell4 | Telegraph | Timing | Internal / effects |
|---|---|---|---|---|
| Honey Blast | 41430 | circle[4.0, 10.0, 44.0] 0-3800ms | cast 6.3s | [WB] Auroria - King Honeygrave - Honey Blast — NpcExecutionDelay, Proxy |
| Honey Blast | 41449 | circle[4.0, 10.0, 44.0] | channel 6s | [WB] Auroria - King Honeygrave - Honey Blast Missile — Fluff, Proxy |
| Shielding Swarm | 41467 | - | cast 1.0s, channel 180s | [WB] Auroria - King Honeygrave - Shielding Swarm — Proxy, RavelSignal, UnitStateSet |
| Summon Swarm | 41468 | - | cast 1.0s | [WB] Auroria - King Honeygrave - Summon Swarm — RavelSignal |
| Blinding Swarm | 41482 | circle[5.0, 10.0, 20.0] | channel 180s | [WB] Auroria - King Honeygrave - Blinding Swarm — Damage, Fluff, ForcedAction, ForcedMove, FullScreenEffect |
| Sting of the Swarm | 41520 | - | - | [WB] Auroria - King Honeygrave - Raid Damage AOE — Damage |
| Stir the Swarm | 41521 | circle[10.0] | cast 3.0s | [WB] Auroria - King Honeygrave - Raid Damage AOE Ticking Proxy — Proxy |
| Summon Swarm | 41732 | - | cast 1.0s | [WB] Auroria - King Honeygrave - Summon Swarm — RavelSignal |
| Honey Blast | 42305 | circle[4.0, 10.0, 44.0] | - | [WB] Auroria - King Honeygrave - Honey Blast Aura — CCStateSet, Damage, Fluff; CC Snare |
| Stinger Flurry | 64829 | - | - | [WB] Auroria - King Honeygrave - Stinger Flurry — NpcExecutionDelay, Proxy |
| Stinger Flurry | 64830 | cone[0.0, 15.0, 50.0] 0-1500ms | - | [WB] Auroria - King Honeygrave - Stinger Flurry (aura) — Damage |
| Stinger Flurry | 64831 | circle[6.0] 0-1066ms | - | [WB] Auroria - King Honeygrave - Stinger Flurry (dmg) — CCStateSet, Damage, ForceFacing, ForcedMove; CC Knockdown |
| Wandering Swarms | 65454 | - | cast 1.0s, channel 10s | [WB] Auroria - King Honeygrave- Wandering Swarms — NpcExecutionDelay, SummonCreature; summons 72182 |
| Stingers | 82856 | - | - | [WB] Auroria - King Honeygrave - Summon Swarm (dmg) — Damage |
| Fury of the Swarm | 82866 | - | - | [WB] Auroria - King Honeygrave - Stinging Swarm Ramp — UnitPropertyModifier |
| Summon Swarm | 82905 | - | cast 1.0s | [WB] Auroria - King Honeygrave - Summon Swarm — RavelSignal |
| Stingers | 83186 | circle[4.0]; circle[4.0] 0-3000ms | cast 3.0s | [WB] Auroria - King Honeygrave - Swarm Auras — Damage, Fluff |
| Encircling Swarm | 83335 | ring[80.0, 100.0] 0-2000ms; ring[60.0, 100.0] 2000-3500ms (+3) | cast 8.0s | [WB] Auroria - King Honeygrave - Storm of the Hivelord — Damage |
| Hive Explosion | 83337 | - | - | [WB] Auroria - King Honeygrave - Hive Death Knockback — ForcedMove |

## Mapping public-record mechanics to spells

| Mechanic | Spell4 / creature | Public description | Label |
|---|---|---|---|
| Shielding Swarm (heal phase) | 41467 (UnitStateSet, 180s channel) + Buzzbing Hive 29689/39458 | invulnerable heal phase; kill the hives (Hive Death Knockback 83337) | derived spells; reference behaviour |

## Adds and helpers (derived)

- 29689 "Buzzbing Hive": [WB] Auroria - King Honeygrave - Hive (Raid Challenger (20 Man))
- 39458 "Buzzbing Hive": [WB] Auroria - King Honeygrave - Hive (Raid Challenger (20 Man))
- 50313 "Blinding Swarm": [WB] Auroria - King Honeygrave - Swarm (Fodder)
- 72182 "Wandering Swarm": [WB] Auroria - King Honeygrave - Swarm (Raid Fodder (20 Man))

## Implementation notes

- Drive it with public event 372. Objectives: 1427 type 0 "Gather your friends and defeat $(creature=29688)"; 5006 type 13 "$(creature=29688) is coming..." 120000ms; 5007 type 13 "The $(creature=71753) is resetting. Once this timer is compl" 3600000ms; 5008 type 7 "Place $m(item=81325) into the $(creature=71753) or wait for ".
- State machine (**guess**, built from the objective types): `idle (respawn timer 24-48h)` or `cache filled (75 PAP)` → `arrival countdown` → `active (kill objective)` → `defeated` → `cache reset 1h` → idle. Pick the natural respawn uniformly in 24-48h, from the official "1-2 days".
- Spawn the boss at the boss location above and the Data Cache at its location. Open tagging and reward bags for all participants (https://wildstar.fandom.com/wiki/Patch_10/21/2015).
- Ability cadences aren't published. Start with the cast times above and **guess** cooldowns of 15-30s for single-target abilities and 45-60s for raid-wide ones.

## Level 2 (2026-10-13)

`BezgelorWorld.Scripts.KingHoneygrave` (an encounter module, `script.module` in `world-bosses.json`) on the
generic encounter runner, the `WorldBoss` map script for the lifecycle, and `Scripts.BossKit` for the
timed ground zones the modules share. Full account, sources and the client test checklist:
`docs/research/2026-10-13-world-bosses-level-2b.md`. Era: the target is the final live game (the
Reloaded build of 2015-09-29 and later); older facts are marked with their era.

**Level 1.** He spawns at his anchor (WorldLocation2 32687, the Protostar Honeyworks) when public event 372 starts (summon, natural respawn 24 to 48 hours); the countdown is objective 5006, the kill objective 1427. Level 50, health 14,264,586 (formula); before the Reloaded patch he was level 19 with 2,544,921 health (Jabbithole, Drop 5, archived: older era). At launch he reset mid-fight and was "always up" (Dulfy, 2014-07-24); the Reloaded patch made him stay in his encounter space (the leash, 100). The kill ends the event with rewards for everyone; loot is generic (the Sauteed Buzzbing recipe drops since the patch of 2014-07-31, reference). Real abilities and the heal phases.

Reference: "he goes invulnerable to heal; kill the healing hives during those phases" (Gaiscioch); Jabbithole's page (Drop 5, archived): Sting, Stinger Flurry, Needle, Honey Blast, Stinger Charge, Lingering Venom, Mending Swarm.

| Mechanic | Spell4 | How | Label |
|---|---|---|---|
| Stinger Flurry | 64829 -> 64830, 64831 | a 50 degree, 15 m cone of three stings, then a 6 m knockdown (2 s); the pipeline's | derived (in the Jabbithole kit) |
| Honey Blast | 41430 -> 41449 -> 42305 | a 6.3 s cast, five missiles (6 s channel) whose pools snare (60% for 2 s) and hurt every second; the pipeline's | derived (in the Jabbithole kit) |
| Stir the Swarm | 41521 -> 41520 | a 3 s cast, then three raid-wide pulses of Sting of the Swarm, magic damage 3 s apart (who is in the fight within 200 m; a bystander within 40 m) | derived; the count is a guess |
| Wandering Swarms | 65454 -> 72182, 83186 | a 10 s channel: a Wandering Swarm every 2 s near a random player, each for 15 s | derived |
| Encircling Swarm | 83335 | Storm of the Hivelord: an 8 s cast whose rings close in from the edge, physical damage to everyone in the 100 m at the end; the pipeline's | derived |
| Heal phases | 41467, 41468, 29689 / 39458 | at 75, 50 and 25% of his health: invulnerable, three Buzzbing Hives (39458, 1,352,393 health each) rise and mend him 0.25% of his health each every 2 s; the phase ends with the last hive or after 60 s | reference behaviour; thresholds, rate and count are guesses |
| Cadences | | Stinger Flurry 22 s, Honey Blast 40 s, Stir the Swarm 30 s, Wandering Swarms 60 s, Encircling Swarm 75 s | guess |
| Damage scale 0.4, leash 100 | | Kraggar's, not simulated (#278) | guess |

Leftovers: #291. Not built: the Blinding Swarm's full-screen effect and forced action (41482), Fury of the Swarm's ramp (82866), the Hive Explosion knockback (#274), a warning before instant casts (#273), the Data Cache summon (#181).

## Open questions

- Ability cooldowns and phase thresholds.
- Exact natural respawn distribution.
- Loot tables (not in client data).
