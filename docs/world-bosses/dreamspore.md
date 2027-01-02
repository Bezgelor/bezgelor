# Dreamspore

World boss. Labels: **derived** = client tables, **reference** = public record (URL), **guess** = extrapolation. See [the raids README](../raids/README.md). Data: `apps/bezgelor_data/priv/data/instances/world-bosses.json` (slug `dreamspore`).

## Summary

| | | Label |
|---|---|---|
| Public event | **590** "Dreamspore [GROUP 20+]" (min level 47, flags 256, reward rotation 28) | derived (PublicEvent 590) |
| World | 22 `Map\Western` | derived |
| Zone | Glintrock Dale (1600) < Larallen Highlands (388) < Western Ellevar (78) < Ellevar (37) | derived (WorldZone) |
| Boss location | WorldLocation2 23850 (-2650.9, -819.3, -4537.4), radius 1.0 | derived |
| Location (public record) | Glintrock Dale, Larallen Highlands, on the north island of Ellevar, reached through a tunnel. Take the centre Wilderrun teleporter. | reference: https://wildstar.fandom.com/wiki/Hoarding_Stemdragon; https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html; http://dulfy.net/2014/07/24/wildstar-world-boss-raid-attunement-guide/ (archive 20140727195600) |
| Boss creature | 30921 "Dreamspore" (Raid Prime (20 Man), tier 6, level 50) | derived (Creature2) |
| Est. health | 16,781,287 | derived (the creature formula: BaseHealth' + 14 x Stamina', level 50, Creature2 30921) |
| Respawn controller | 71830 "Dreamspore" ([WB] Ellevar - Dreamspore - Invisible Respawn Unit) | derived |
| Progenitor Data Cache | creature 71753 at (-2662.8, -818.4, -4553.6); **75 Progenitor Access Particles** (item 81325) force-spawn the boss; resets for **3600000 ms** (1 h) after a kill | derived (PublicEventObjective type 7/13) |
| Arrival countdown | 120000 ms ("Dreamspore is coming…") | derived; the 2-minute value was normalized on 12/09/2015, reference: https://wildstar.fandom.com/wiki/Patch_12/09/2015 |
| Natural respawn | 1-2 days after a kill (post-Reloaded) | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Group | balanced for 20: 1-2 tanks, 2-3 healers, the rest DPS; no hard limit | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Contract / achievement | Olyssia Obliteration / "Post-Emergent" | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |

## History

- Formerly **Hoarding Stemdragon**: level 10, about 1.27M HP, IAR 12. (reference)
- https://wildstar.fandom.com/wiki/Patch_09/29/2015: "Hoarding Stemdragon has been renamed to Dreamspore… The encounter has received a major update". (reference)

## Strategy (reference)

Avoid the carrot-like hallucinations caused by its spores (https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html).

## Abilities (derived)

Spell4 rows whose internal description names this boss. Telegraph params follow NF `Telegraph.cs`: circle [radius]; cone [inner, radius, angle]; rect/square [half-width, height, length]; ring [inner, outer].

| Ability | Spell4 | Telegraph | Timing | Internal / effects |
|---|---|---|---|---|
| Poisonous Spores | 63398 | circle[10.0] 4000-15000ms; circle[10.0] 0-4000ms | cast 4.0s | [WB] Ellevar - Dreamspore - Spore Pods (dmg) — CCStateSet, Damage, Fluff, UnitPropertyModifier; CC Disorient |
| Medicinal Spores | 63399 | circle[10.0] 4000-15000ms; circle[10.0] 0-4000ms | cast 4.0s | [WB] Ellevar - Dreamspore - Spore Pods (heal) — Fluff, Heal, UnitPropertyModifier |
| Release Spores | 63400 | - | - | [WB] Ellevar - Dreamspore - Spore Pods (proxy) — ProxyRandomExclusive |
| Spore Pods | 63401 | circle[3.0] 1500-3000ms; circle[3.0] 2000-3500ms (+4) | - | [WB] Ellevar - Dreamspore - Spore Pods (summon) — Damage, Fluff, SummonCreature; summons 57012,57012,57012,57012,57012,57012 |
| Spore Pods | 63554 | - | cast 2.0s, cd 5s | [WB] Ellevar - Dreamspore - Spore Pods — NpcExecutionDelay, Proxy |
| Psychotropic Spores | 63652 | - | cast 2.0s | [WB] Ellevar - Dreamspore - Psychotropic Spores — NpcExecutionDelay, Proxy |
| Psychotropic Spores | 63653 | circle[3.0] 0-3250ms | cast 3.0s | [WB] Ellevar - Dreamspore - Psychotropic Spores (dmg) — Damage, Proxy |
| Net of Thorns | 63705 | rect[3.0, 17.0, 30.0] 1000-2000ms; rect[3.0, 17.0, 30.0] 1750-2750ms (+11) | cast 6.5s | [WB] Ellevar - Dreamspore - Net of Thorns — CCStateSet, Damage, NpcExecutionDelay; CC Root |
| Allergic Reaction | 63816 | - | - | [WB] Ellevar - Dreamspore - Pollen Cloud (debuff) — UnitPropertyModifier |
| Pollen Cloud | 64814 | circle[5.0] | channel 60s | [WB] Ellevar - Dreamspore - Pollen Cloud (aura) — Fluff, Proxy |
| Pollen Cloud | 64815 | circle[8.0] 2500-5000ms | cast 0.3s | [WB] Ellevar - Dreamspore - Pollen Cloud — Damage, NpcExecutionDelay, Proxy |
| Pollinate | 80065 | cone[3.0, 40.0, 100.0] 1000-2500ms; cone[3.0, 40.0, 100.0] 2500-3500ms (+1) | - | [WB] Ellevar - Dreamspore - Pollinate - CAE — Damage, ForcedMove, NpcExecutionDelay |
| Carrot Crush | 80083 | aura?[6.0, 30.0, 6.0] 0-1600ms; aura?[6.0, 30.0, 6.0] 1500-3100ms (+4) | cast 9.1s | [WB] Ellevar - Dreamspore - Carrot Crush — Damage, ForcedMove |
| Veggie Dash | 80088 | circle[4.5] | - | [WB] Ellevar - Dreamspore - Veggie Dash — Fluff, ForcedMove, NpcExecutionDelay, Proxy, UnitPropertyModifier |
| Veggie Dash | 80089 | - | - | [WB] Ellevar - Dreamspore - Veggie Dash - Proxy — CCStateSet, Damage, ForcedMove; CC Knockback |

## Mapping public-record mechanics to spells

| Mechanic | Spell4 / creature | Public description | Label |
|---|---|---|---|
| Psychotropic Spores → Impossibly Large Vegetable | 63652/63653; hallucination creature 57055; Carrot Crush 80083, Veggie Dash 80088/80089 | "carrot hallucinations" | derived chain; reference behaviour |

## Adds and helpers (derived)

- 57012 "Spore Pod": [WB] Ellevar - Dreamspore - Spore Pod (Raid Fodder (20 Man))
- 57055 "Impossibly Large Vegetable": [WB] Ellevar - Dreamspore - Crazy Eyes Hallucination (Group Grunt)

## Implementation notes

- Drive it with public event 590. Objectives: 2658 type 0 "Kill $(creature=30921)"; 5020 type 13 "The $(creature=71753) is resetting. Once this timer is compl" 3600000ms; 5021 type 7 "Place $m(item=81325) into the $(creature=71753) or wait for "; 5022 type 13 "$(creature=30921) is coming..." 120000ms.
- State machine (**guess**, built from the objective types): `idle (respawn timer 24-48h)` or `cache filled (75 PAP)` → `arrival countdown` → `active (kill objective)` → `defeated` → `cache reset 1h` → idle. Pick the natural respawn uniformly in 24-48h, from the official "1-2 days".
- Spawn the boss at the boss location above and the Data Cache at its location. Open tagging and reward bags for all participants (https://wildstar.fandom.com/wiki/Patch_10/21/2015).
- Ability cadences aren't published. Start with the cast times above and **guess** cooldowns of 15-30s for single-target abilities and 45-60s for raid-wide ones.

## Level 2 (2026-10-13)

`BezgelorWorld.Scripts.Dreamspore` (an encounter module, `script.module` in `world-bosses.json`) on the
generic encounter runner, the `WorldBoss` map script for the lifecycle, and `Scripts.BossKit` for the
timed ground zones the modules share. Full account, sources and the client test checklist:
`docs/research/2026-10-13-world-bosses-level-2.md`. Era: the target is the final live game (the
Reloaded build of 2015-09-29 and later); older facts are marked with their era.

**Level 1.** She spawns at her anchor (WorldLocation2 23850) when public event 590 starts (summon, natural respawn 24 to 48
hours); the countdown is objective 5022, the kill objective 2658. Level 50, health 16,781,287 (formula); before the
Reloaded patch she was the Hoarding Stemdragon, level 10, about 1.27 million (reference, older era). The kill ends
the event with rewards for everyone; loot is generic. Real abilities, no phases or enrage (none is documented).

Reference: "Hoarding Stemdragon has been renamed to Dreamspore ... the encounter has received a major update"
(Reloaded notes); "avoid the carrot-like hallucinations caused by its spores" (Gaiscioch world boss thread).

| Mechanic | Spell4 | How | Label |
|---|---|---|---|
| Pollinate | 80065 | three 100 degree cones in turn, a knockback each; the pipeline's | derived |
| Net of Thorns | 63705 | twelve spokes in turn over 6.5 s, a 5 s root, 8.0 x assault power; the pipeline's | derived |
| Pollen Cloud | 64815 -> 64814, 63816 | an 8 m impact under two players (a hazard unit casts it), then a 5 m cloud for 30 s whose Allergic Reaction is 10% more damage taken | derived; the zone is designed delivery |
| Spore Pods | 63554 -> 63401 | six pods (57012) fall in the offsets of the spell's six circles | derived |
| Release Spores | 63400 -> 63398 / 63399 | a pod that is killed (or has lived 20 s) releases spores where it stood: poisonous (a 10 m circle, a 4 s build-up, then 4.5 x support power every 0.5 s for 11 s) or medicinal (+20% damage dealt, -20% damage taken) | derived values; the pod's behaviour is a guess |
| Psychotropic Spores | 63652 -> 63653 -> 63326 | a 3 m circle on a player (3 s) and 30 s of magic damage; 5 s on the Impossibly Large Vegetable (57055) comes for him, dashes at 6 s and swings Carrot Crush (9.1 s) at 12 s, which hurts him and whoever is within 6 m (5.0 x assault power), as long as the vegetable lives; only who is in the fight, within 200 m of her, or a bystander within 40 m | derived spells; the hallucination's script is a guess |
| Cadences | | Pollinate 24 s, Spore Pods 45 s, Pollen Cloud 40 s, Psychotropic Spores 60 s, Net of Thorns 55 s | guess |
| Damage scale 0.4, leash 100 | | Kraggar's, not simulated (#278) | guess |

Not built: the heal of the medicinal spores, the disorient of the poison, a hallucination only its victim sees,
Carrot Crush's real shape (#276); a warning before the instant casts (#273); the Data Cache summon (#181).


## Open questions

- Ability cooldowns and phase thresholds.
- Exact natural respawn distribution.
- Loot tables (not in client data).
