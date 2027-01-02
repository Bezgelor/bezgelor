# Grendelus the Guardian

World boss. Labels: **derived** = client tables, **reference** = public record (URL), **guess** = extrapolation. See [the raids README](../raids/README.md). Data: `apps/bezgelor_data/priv/data/instances/world-bosses.json` (slug `grendelus`).

## Summary

| | | Label |
|---|---|---|
| Public event | **593** "Grendelus the Guardian [GROUP 20+]" (min level 47, flags 256, reward rotation 30) | derived (PublicEvent 593) |
| World | 51 `Map\Eastern` | derived |
| Zone | Grove of the Guardian (4848) < Exo-Site N22 (1778) < Celestion (1738) < Central Celestion (1580) < Celestion (248) | derived (WorldZone) |
| Boss location | WorldLocation2 45780 (2772.4, -966.1, -1454.9), radius 1.0 | derived |
| Location (public record) | South-east Celestion, behind Camp Viridian, at Exo-Site N22 ("Grove of the Guardian"). | reference: http://dulfy.net/2014/07/24/wildstar-world-boss-raid-attunement-guide/ (archive 20140727195600); https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |
| Boss creature | 33734 "Grendelus the Guardian" (Raid Prime (20 Man), tier 6, level 50) | derived (Creature2) |
| Est. health | 16,781,287 | derived (the creature formula: BaseHealth' + 14 x Stamina', level 50, Creature2 33734) |
| Respawn controller | 71831 "Grendelus the Guardian" ([WB] Celestion - Grendelus the Guardian - Invisible Respawning Unit) | derived |
| Progenitor Data Cache | creature 71753 at (2787.7, -966.1, -1508.7); **75 Progenitor Access Particles** (item 81325) force-spawn the boss; resets for **3600000 ms** (1 h) after a kill | derived (PublicEventObjective type 7/13) |
| Arrival countdown | 120000 ms ("Grendelus the Guardian is coming…") | derived; the 2-minute value was normalized on 12/09/2015, reference: https://wildstar.fandom.com/wiki/Patch_12/09/2015 |
| Natural respawn | 1-2 days after a kill (post-Reloaded) | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Group | balanced for 20: 1-2 tanks, 2-3 healers, the rest DPS; no hard limit | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Contract / achievement | Alizar Annihilations / "Ganking Grendy" (10 points), title "The Giant Slayer" | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |

## History

- Pre-Reloaded: level 11, 1,371,100 HP. (reference)
- https://wildstar.fandom.com/wiki/Patch_03/30/2016: Scorching Beam impact VFX fixed. (reference)

## Strategy (reference)

Interrupt his bomb immediately (https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html).

## Abilities (derived)

Spell4 rows whose internal description names this boss. Telegraph params follow NF `Telegraph.cs`: circle [radius]; cone [inner, radius, angle]; rect/square [half-width, height, length]; ring [inner, outer].

| Ability | Spell4 | Telegraph | Timing | Internal / effects |
|---|---|---|---|---|
| Infuse Ground | 63215 | circle[4.0] 0-1000ms | cast 1.0s | [WB] Celestion - Grendelus - Infuse Ground - Base — Damage, NpcExecutionDelay, Proxy |
| Infuse Ground | 63220 | circle[4.0] | channel 180s | [WB] Celestion - Grendelus - Infuse Ground - Aura — Damage, Fluff |
| Augmentation Bomb | 63364 | circle[8.0] 0-1550ms | cast 1.6s, channel 6s | [WB] Celestion - Grendelus - Augmentation Bomb — Fluff, Proxy |
| Augmentation Explosion | 63431 | - | cast 15.0s | [WB] Celestion - Grendelus - Bomb Damage — Damage, DespawnUnit, Fluff, RavelSignal |
| Augmentation Bomb | 63450 | circle[8.0] | channel 6s | [WB] Celestion - Grendelus - Summon Augmentation Bomb — Damage, SummonCreature; summons 57006 |
| Energy Overload | 63464 | circle[20.0] 5000-45000ms; cone[22.5, 27.5, 50.0] 5000-45000ms (+18) | cast 5.0s, channel 180s | [WB] Celestion - Grendelus - Empower Tower (dmg) — Damage, DespawnUnit, Fluff, ForcedMove |
| Scorching Beam | 63478 | circle[3.0] | channel 30s | [WB] Celestion - Grendelus - Scorching Beam — Damage |
| Summon Probe | 63484 | - | - | [WB] Celestion - Grendelus - Summon Probe — SummonCreature; summons 56993,56993,56993,56993 |
| Empower Tower | 63556 | - | - | [WB] Celestion - Grendelus - Empower Tower — Proxy, RavelSignal |

## Mapping public-record mechanics to spells

| Mechanic | Spell4 / creature | Public description | Label |
|---|---|---|---|
| "bomb" | 63364/63450 Augmentation Bomb (summons 57006) → 63431 Augmentation Explosion (15s cast) | interrupt the bomb | guess: the only bomb spell; its 15s cast fits "interrupt immediately" |

## Adds and helpers (derived)

- 56982 "Scorching Beam": [WB] Celestion - Grendelus - Eldan Beam Invisible Unit (Fodder)
- 56993 "Grendelus Probe": [WB] Celestion - Grendelus - Probe (Raid Minion (20 Man))
- 57006 "Augmentation Bomb": [WB] Celestion - Grendelus - Augmentation Bomb (Raid Prime (20 Man))
- 57042 "Empowered Eldan Tower": [WB] Celestion - Grendelus - Empower Tower - Invisible Unit (Raid Prime (20 Man))
- 57144 "Infused Ground": [WB] Celestion - Grendelus - Infuse Ground - Invisible Unit (None)

## Implementation notes

- Drive it with public event 593. Objectives: 2662 type 0 "Gather your friends and eliminate $(creature=33734)"; 5026 type 13 "The $(creature=71753) is resetting. Once this timer is compl" 3600000ms; 5027 type 7 "Place $m(item=81325) into the $(creature=71753) or wait for "; 5028 type 13 "$(creature=33734) is coming..." 120000ms.
- State machine (**guess**, built from the objective types): `idle (respawn timer 24-48h)` or `cache filled (75 PAP)` → `arrival countdown` → `active (kill objective)` → `defeated` → `cache reset 1h` → idle. Pick the natural respawn uniformly in 24-48h, from the official "1-2 days".
- Spawn the boss at the boss location above and the Data Cache at its location. Open tagging and reward bags for all participants (https://wildstar.fandom.com/wiki/Patch_10/21/2015).
- Ability cadences aren't published. Start with the cast times above and **guess** cooldowns of 15-30s for single-target abilities and 45-60s for raid-wide ones.

## Level 2 (2026-10-13)

`BezgelorWorld.Scripts.Grendelus` (an encounter module, `script.module` in `world-bosses.json`) on the
generic encounter runner, the `WorldBoss` map script for the lifecycle, and `Scripts.BossKit` for the
timed ground zones the modules share. Full account, sources and the client test checklist:
`docs/research/2026-10-13-world-bosses-level-2b.md`. Era: the target is the final live game (the
Reloaded build of 2015-09-29 and later); older facts are marked with their era.

**Level 1.** He spawns at his anchor (WorldLocation2 45780, the Grove of the Guardian) when public event 593 starts (summon, natural respawn 24 to 48 hours); the countdown is objective 5028, the kill objective 2662. Level 50, health 16,781,287 (formula); before the Reloaded patch he was level 11 with 1,371,100 health (Jabbithole, Drop 5, archived: older era). The kill ends the event with rewards for everyone; loot is generic. Real abilities, no phases or enrage (none is documented).

Reference: "some of his mechanics ... drop AoEs in large areas" (Dulfy, 2014-07-24); "interrupt his bomb immediately" (Gaiscioch); Jabbithole's page (Drop 5, archived): Infuse Ground, Energy Boulder, Swipe, Pound (the final tables drop the boulder).

| Mechanic | Spell4 | How | Label |
|---|---|---|---|
| Infuse Ground | 63215 -> 63220 | a 4 m circle under the tank that stays infused for the spell's 180 s, 1.0 x assault power a second (a zone and an Infused Ground unit, 57144); at most six pools stand | derived values; the cap is designed |
| Augmentation Bomb | 63364 -> 63450, 63431 | a bomb (57006, 720,000 health) where a player stood; its Augmentation Explosion is a 15 s cast; unstopped it explodes (4.0 x assault power physical within 30 m); killed first it is stopped | derived spells; the explosion and "interrupt = stop it" are guesses |
| Summon Probe | 63484, 63478 | four Grendelus Probes (56993) for 30 s, each lasering a different player with Scorching Beam (channel 30 s, 3 m; who is in the fight within 120 m, a bystander within 40 m) | derived |
| Empower Tower | 63556 -> 66514, 63464 | the Empowered Eldan Tower (57042) casts Energy Overload: 5 s of warning, then 40 s of a 20 m circle and nine arcs (rings at 22.5, 34 and 45.5 m, 120 degrees apart), 1.0 x assault power tech a second (a zone) | derived shapes and times; the tower's place is a guess |
| Cadences | | Infuse Ground 22 s, Augmentation Bomb 45 s, Summon Probe 60 s, Empower Tower 90 s | guess |
| Damage scale 0.4, leash 100 | | Kraggar's, not simulated (#278) | guess |

Leftovers: #290. Not built: the launch kit's Energy Boulder, a defuse by interrupting the bomb's cast (the bomb's cast has no script of its own), a warning before instant casts (#273), the Data Cache summon (#181).

## Open questions

- Ability cooldowns and phase thresholds.
- Exact natural respawn distribution.
- Loot tables (not in client data).
