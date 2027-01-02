# Metal Maw

World boss. Labels: **derived** = client tables, **reference** = public record (URL), **guess** = extrapolation. See [the raids README](../raids/README.md). Data: `apps/bezgelor_data/priv/data/instances/world-bosses.json` (slug `metal-maw`).

## Summary

| | | Label |
|---|---|---|
| Public event | **150** "Metal Maw [GROUP 20+]" (min level 47, flags 256, reward rotation 26) | derived (PublicEvent 150) |
| World | 22 `Map\Western` | derived |
| Zone | The Bloodfire Savannah (1496) < The Bloodfire Savannah (495) < Western Deradune (1215) < Deradune (483) | derived (WorldZone) |
| Boss location | WorldLocation2 18104 (-5148.4, -974.6, -839.9), radius 1.0 | derived |
| Location (public record) | Metal Maw's Cage, The Bloodfire Savannah, Deradune. Exiles reach it from the leftmost Wilderrun teleporter. | reference: jabbithole.com (archived 2014-15 NPC pages); https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |
| Boss creature | 24740 "Metal Maw" (Raid Prime (20 Man), tier 6, level 50) | derived (Creature2) |
| Est. health | 16,781,287 | derived (the creature formula: BaseHealth' + 14 x Stamina', level 50, Creature2 24740) |
| Respawn controller | 71763 "Metal Maw" ([WB] Deradune - Metal Maw - Invisible Respawning Unit - Spawn Group Control) | derived |
| Progenitor Data Cache | creature 71753 at (-5077.2, -970.1, -887.2); **75 Progenitor Access Particles** (item 81325) force-spawn the boss; resets for **3600000 ms** (1 h) after a kill | derived (PublicEventObjective type 7/13) |
| Arrival countdown | 120000 ms ("Metal Maw is coming…") | derived; the 2-minute value was normalized on 12/09/2015, reference: https://wildstar.fandom.com/wiki/Patch_12/09/2015 |
| Natural respawn | 1-2 days after a kill (post-Reloaded) | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Group | balanced for 20: 1-2 tanks, 2-3 healers, the rest DPS; no hard limit | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Contract / achievement | Olyssia Obliteration / "Metal Maw!" | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |

## History

- Pre-Reloaded: level 10, Prime "small raid", 1,270,800 HP (jabbithole.com (archived 2014-15 NPC pages)). (reference)
- Reloaded (https://wildstar.fandom.com/wiki/Patch_09/29/2015): "No longer uses breath attacks", "Laser field now lasts longer, casts twice in a row, and is more frequent", "Leap attack now triggers an additional damage AE that can be avoided by jumping", "Foot Stomps now targets 5 players with a grenade that spawns an add". (reference)

## Strategy (reference)

Kill the spawning adds, and jump before the leap lands (https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html).

## Abilities (derived)

Spell4 rows whose internal description names this boss. Telegraph params follow NF `Telegraph.cs`: circle [radius]; cone [inner, radius, angle]; rect/square [half-width, height, length]; ring [inner, outer].

| Ability | Spell4 | Telegraph | Timing | Internal / effects |
|---|---|---|---|---|
| Afterburner | 40781 | cone[15.0, 40.0, 50.0] | - | [WB] Deradune - Metal Maw - Afterburner — Damage, Fluff |
| Plasma Burns | 40793 | - | - | [WB] Deradune - Metal Maw - Plasma Beam - DoT — Damage |
| Thrust Blitz | 40797 | circle[12.0] | cast 3.5s | [WB] Deradune - Metal Maw - Thrust Blitz — CCStateSet, Damage, ForcedMove, NpcExecutionDelay, Proxy; CC Knockback |
| Plasma Beam | 40813 | rect[9.0, 10.0, 104.0]; rect[9.0, 10.0, 20.0] | cast 1.0s | [WB] Deradune - Metal Maw - Plasma Beam - Aura — Fluff, Proxy |
| Plasma Beam | 40815 | - | cast 1.0s | [WB] Deradune - Metal Maw - Plasma Beam - Laser Move — Fluff, ForcedMove |
| Reckless Bombardment | 40907 | - | cast 2.3s | [WB] Deradune - Metal Maw - Reckless Bombardment - Base — Fluff, Proxy |
| Reckless Bombardment | 40910 | - | channel 15s | [WB] Deradune - Metal Maw - Reckless Bombardment (proxy lh) — Proxy |
| Reckless Bombardment | 40911 | circle[3.0] 0-1600ms | - | [WB] Deradune - Metal Maw - Reckless Bombardment (dmg lh) — CCStateSet, Damage; CC Knockback |
| Reckless Bombardment | 40991 | - | channel 15s | [WB] Deradune - Metal Maw - Reckless Bombardment (proxy rh) — Proxy |
| Reckless Bombardment | 40992 | circle[3.0] 0-1600ms | - | [WB] Deradune - Metal Maw - Reckless Bombardment (dmg rh) — CCStateSet, Damage, ForcedMove; CC Knockback |
| Reckless Bombardment | 41024 | circle[16.0]; ring[15.0, 70.0] | cast 3.0s | [WB] Deradune - Metal Maw - Reckless Bombardment - Crash — CCStateSet, Damage, Fluff, ForcedMove, Proxy, SpellForceRemove; CC Knockback |
| Plasma Beam | 41304 | rect[9.0, 10.0, 105.0] | cast 1.5s | [WB] Deradune - Metal Maw - Plasma Beam - Base — Fluff, NpcExecutionDelay, Proxy |
| Caustic Belch | 63363 | cone[0.0, 35.0, 100.0] 0-3700ms | cast 3.7s, channel 6s | [WB] Deradune - Metal Maw - Caustic Belch — Damage, NpcExecutionDelay |
| Release Drones | 63374 | circle[10.0] 4800-5850ms; circle[10.0] 1000-2000ms (+6) | cast 5.8s, channel 6s | [WB] Deradune - Metal Maw - Release Drones — Damage, NpcExecutionDelay, SummonCreature; summons 56918,56918,56918,56918,56918,56918 |
| Reckless Bombardment | 63560 | circle[150.0] 0-7000ms | - | [WB] Deradune - Metal Maw - Reckless Bombardment (nameplate) — Fluff, ModifyCreatureFlags, UnitStateSet |
| Plasma Beam | 80137 | rect[9.0, 10.0, 20.0] | cast 1.5s | [WB] Deradune - Metal Maw - Plasma Beam - Aura — Fluff, Proxy |
| Plasma Beam | 80138 | rect[9.0, 10.0, 20.0] | cast 2.0s | [WB] Deradune - Metal Maw - Plasma Beam - Aura — Fluff, Proxy |
| Plasma Beam | 80139 | rect[9.0, 10.0, 20.0] | cast 2.5s | [WB] Deradune - Metal Maw - Plasma Beam - Aura — Fluff, Proxy |
| Plasma Beam | 80140 | rect[9.0, 10.0, 20.0] | cast 3.0s | [WB] Deradune - Metal Maw - Plasma Beam - Aura — Fluff, Proxy |
| Shockwave | 80142 | ring[10.0, 40.0] | - | [WB] Deradune - Metal Maw - Shockwave — Damage, ForcedMove |
| Foot Stomp | 80143 | circle[10.0] | cast 2.0s, channel 4s | [WB] Deradune - Metal Maw - Footstomp RH - Base n — Damage, Fluff |
| Foot Stomp | 80144 | circle[10.0] | cast 2.0s | [WB] Deradune - Metal Maw - Footstomp LH - Base n — Damage, Fluff |
| Drone Missile - DNT | 80145 | - | - | [WB] Deradune - Metal Maw - Drone Missile - Base — Proxy |
| Drone Missile | 80146 | circle[5.0] | cast 3.0s | [WB] Deradune - Metal Maw - Drone Missile - Tracking — Fluff, Proxy |
| Drone Missile | 80156 | circle[5.0] | - | [WB] Deradune - Metal Maw - Drone Missile - Damage/Summon — Damage, SpellForceRemove, SummonCreature; summons 56918 |

## Mapping public-record mechanics to spells

| Mechanic | Spell4 / creature | Public description | Label |
|---|---|---|---|
| Reckless Bombardment | 40907/40910/40911/40991/40992/41024/63560 | "laser field" (Reloaded note) | guess, from the patch wording |
| Thrust Blitz | 40797 | "leap attack" with an extra jumpable AE (Shockwave 80142, ring 10-40) | guess |
| Foot Stomp → Drone Missile | 80143/80144 → 80145/80146/80156 (summons Defender Drone 56918) | "Foot Stomps now targets 5 players with a grenade that spawns an add" | derived link (80156 summons 56918); patch reference |

## Adds and helpers (derived)

- 56918 "Defender Drone": [WB] Deradune - Metal Maw - Defender Drone (Raid Fodder (20 Man))
- 72230 "Plasma Beam": [WB] Deradune - Metal Maw - Beam Invis Unit (None)
- 26537 "Big Green Plasma Fire - Metal Maw": [WB] Deradune - Metal Maw Prime - Big Green Plasma Fire (None)

## Implementation notes

- Drive it with public event 150. Objectives: 326 type 13 "$(creature=24740) will break out of his cage" 120000ms; 327 type 0 "Defeat $(creature=24740)"; 4992 type 13 "The $(creature=71753) is resetting. Once this timer is compl" 3600000ms; 4993 type 7 "Place $m(item=81325) into the $(creature=71753) or wait for ".
- State machine (**guess**, built from the objective types): `idle (respawn timer 24-48h)` or `cache filled (75 PAP)` → `arrival countdown` → `active (kill objective)` → `defeated` → `cache reset 1h` → idle. Pick the natural respawn uniformly in 24-48h, from the official "1-2 days".
- Spawn the boss at the boss location above and the Data Cache at its location. Open tagging and reward bags for all participants (https://wildstar.fandom.com/wiki/Patch_10/21/2015).
- Ability cadences aren't published. Start with the cast times above and **guess** cooldowns of 15-30s for single-target abilities and 45-60s for raid-wide ones.

## Level 2 (2026-10-13)

`BezgelorWorld.Scripts.MetalMaw` (an encounter module, `script.module` in `world-bosses.json`) on the
generic encounter runner, the `WorldBoss` map script for the lifecycle, and `Scripts.BossKit` for the
timed ground zones the modules share. Full account, sources and the client test checklist:
`docs/research/2026-10-13-world-bosses-level-2.md`. Era: the target is the final live game (the
Reloaded build of 2015-09-29 and later); older facts are marked with their era.

**Level 1.** He spawns at his anchor (WorldLocation2 18104) when the public event 150 starts: on a GM or portal summon, when
the natural timer (24 to 48 hours after the last kill, the official "a day or two", reference) runs out, or
(not built, #181) when 75 Progenitor Access Particles go into the Data Cache. The event's countdown objective
(326, 120 s; the two minutes were normalised on 12/09/2015, reference) runs while "Metal Maw is coming!"; he is
level 50 with the creature formula's 16,781,287 health; the kill advances objective 327 and ends the event in
success, with the tracker, the history rows and the reward bags for everybody who took part (open tagging since
10/21/2015). Loot is the generic Raid Prime table (the client has no boss loot tables). Real abilities and no
phases or enrage: none is documented for him.

Retail references: the Reloaded notes (reference) say what he does in the final game; the older Jabbithole
pages (last seen Drop 5, level 10, 1,270,800 health, abilities Caustic Belch, Thrust Blitz, Afterburner, Plasma
Beam, Reckless Bombardment, Release Drones, Burning, Chomp) are the pre-Reloaded kit (reference, older era).
The Reloaded kit removed Afterburner and the breath attacks, so neither is cast.

| Mechanic | Spell4 | How | Label |
|---|---|---|---|
| Thrust Blitz and Shockwave | 40797, proxy 80142 | circle 12 m with knockback (cast 3.5 s), then the ring 10 to 40 m; the pipeline's | derived; in the client's rows a jump avoids the ring's push (211742), not its damage (211744), and players are not pushed yet (#274) |
| Foot Stomp, both hands | 80143 then 80144 | the left hand follows the right (2.0 s cast, 3.8 s channel) | derived spells, guess order |
| Drone Missile on up to five players | 80146 (proxy 80156) | a hazard unit under each player casts the 3 s tracking circle; the script spawns a Defender Drone (56918) where it lands | derived; designed delivery |
| Plasma Beam, twice in a row | 41304 | the pipeline draws the line; the script keeps it as a zone for 12 s (Laser Move's Fluff) and burns whoever stands in it with Plasma Burns (40793: tech DoT 1.5 x assault power per 2 s); the second beam follows 3.2 s later | derived values, designed delivery |
| Release Drones | 63374 | three Defender Drones left (1.0 s into the cast), three right (4.8 s), 10 s | derived |
| Reckless Bombardment | 40907 -> 40911 / 40992 -> 41024 | he is untargetable while he flies (the nameplate spell 63560 hides him), 15 s of missiles from each hand (3 m circle under a random player each second), the Crash (16 m circle and a ring) | derived; untargetable is designed from 63560 |
| Cadences | | Thrust Blitz 45 s, Foot Stomp 40 s, Plasma Beam 55 s, Release Drones 75 s, Reckless Bombardment 100 s | guess |
| Damage scale 0.4, leash 100 | | Kraggar's, for about 20 players; not simulated (#278) | guess |

Not built: the pushes on players (#274), a warning before the missiles (#273: the pipeline
executes an instant cast at once), the Data Cache summon and a respawn that survives a restart (#181).


## Open questions

- Ability cooldowns and phase thresholds.
- Exact natural respawn distribution.
- Loot tables (not in client data).
