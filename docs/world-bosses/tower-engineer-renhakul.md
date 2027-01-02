# Tower-Engineer Renhakul

World boss. Labels: **derived** = client tables, **reference** = public record (URL), **guess** = extrapolation. See [the raids README](../raids/README.md). Data: `apps/bezgelor_data/priv/data/instances/world-bosses.json` (slug `tower-engineer-renhakul`).

## Summary

| | | Label |
|---|---|---|
| Public event | **870** "Tower-Engineer Renhakul [GROUP 20+]" (min level 50, flags 256, reward rotation 37) | derived (PublicEvent 870) |
| World | 3335 `Map\Arcterra` | derived |
| Zone | Arcterra (4763) < Arcterra (4762) | derived (WorldZone) |
| Boss location | WorldLocation2 51106 (-914.6, -844.6, 169.2), radius 30.0 | derived |
| Location (public record) | Arcterra (world 3335), near Shiverskull Tower: "the master architect of Shiverskull Tower and servant to the Osun of Bor Milug". | reference: https://wildstar.fandom.com/wiki/Patch_05/04/2016; https://wildstar.fandom.com/wiki/Patch_06/07/2016 |
| Boss creature | 70445 "Tower-Engineer Renhakul" (Raid Prime (20 Man), tier 6, level 50) | derived (Creature2) |
| Est. health | 13,215,140 | derived (the creature formula: BaseHealth' + 14 x Stamina', level 50, Creature2 70445) |
| Respawn controller | 72905 "Tower-Engineer Renhakul" ((Zone Boss) Tower-Engineer Renhakul - Invisible World Boss Force Respawn Unit) | derived |
| Progenitor Data Cache | creature 71753 at (-914.6, -844.6, 169.2); **75 Progenitor Access Particles** (item 81325) force-spawn the boss; resets for **3600000 ms** (1 h) after a kill | derived (PublicEventObjective type 7/13) |
| Arrival countdown | 300000 ms ("Tower-Engineer Renhakul is coming…") | derived; the 2-minute value was normalized on 12/09/2015, reference: https://wildstar.fandom.com/wiki/Patch_12/09/2015 |
| Natural respawn | 1-2 days after a kill (post-Reloaded) | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Group | balanced for 20: 1-2 tanks, 2-3 healers, the rest DPS; no hard limit | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Contract / achievement | - / - | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |

## History

- A 2016 Arcterra world boss that can be force-spawned with Progenitor Access Particles; a "World Boss Cache" spawns on his kill (06/07/2016). He got 40 free PAPs during the Boss Hunter event (05/04/2016). (reference)
- Client: his "is coming" countdown is 300000 ms, not 120000 like the others. (reference)

## Strategy (reference)

-

## Abilities (derived)

Spell4 rows whose internal description names this boss (for Renhakul the rows say "(Zone Boss) Tower-Engineer", not his name). Telegraph params follow NF `Telegraph.cs`: circle [radius]; cone [inner, radius, angle]; rect/square [half-width, height, length]; ring [inner, outer].

| Ability | Spell4 | Telegraph | Timing | Internal / effects |
|---|---|---|---|---|
| Icy Headwinds | 80234 | rect[8, 17, 30] 0-3000ms; rect[8, 17, 30] 0-3000ms; rect[8, 17, 30] 0-3000ms; circle[30, 17, 40] 0-4250ms | - | [TELEGRAPH](ct) (Zone Boss) Tower-Engineer - Icy Headwinds - Complex — Damage, ForcedMove, NpcExecutionDelay, Proxy |
| Ice Sheet | 80265 | circle[7] | - | [PROXY](ct) (Zone Boss) Tower-Engineer - Flash Freeze — Fluff, UnitPropertyModifier |
| Flash Freeze | 80268 | circle[7] | - | [TELEGRAPH](ct) (Zone Boss) Tower-Engineer - Flash Freeze - GTAE — Fluff, NpcExecutionDelay, Proxy |
| Coalescing Evocation | 80322 | circle[5] 0-96250ms | - | [TELEGRAPH](ct) (Zone Boss) Tower-Engineer - Coalescing Evocation - Summon — ForceFacing, NpcExecutionDelay, Proxy, RavelSignal, SummonCreature; summons 70582 |
| Charging Condenser Coils | 80324 | circle[5]; circle[500] | cast 60s | [SPELL](ct) (Zone Boss) Tower-Engineer - Charging Condenser Coils — Fluff, RavelSignal |
| Activate Machines | 80327 | circle[500] | - | [SPELL](ct) (Zone Boss) Tower-Engineer - Activate Machines — Fluff, RavelSignal |
| Glacial Wall | 80341 | - | - | [PROXY](ct) (Zone Boss) Tower-Engineer - Coalescing Evocation — SpellEffectImmunity |
| Remove Glacial Wall | 80362 | - | - | [PROXY](ct) (Zone Boss) Tower-Engineer - Coalescing Evocation — SpellForceRemove |
| Moment of Opportunity | 80365 | - | cd 3s | [SPELL](ct) (Zone Boss) Tower-Engineer - MoO - 15 sec — CCStateSet, Proc, SpellForceRemove |
| Compressing Nucleation Primers | 80379 | circle[5]; circle[500] | - | [SPELL](ct) (Zone Boss) Tower-Engineer - Compressing Nucleation Primers — RavelSignal |
| Chilling Amplification | 80381 | circle[3] | - | [TELEGRAPH](ct) (Zone Boss) Tower-Engineer - Chilling Amplification — CCStateSet, DespawnUnit, SummonCreature; summons 70584 |
| Cantrip of Ice | 80420 | circle[5] 0-1000ms | cast 1s | [SPELL](ct) (Zone Boss) Tower-Engineer - Cantrip of Ice — RavelSignal, SummonCreature; summons 70584 |
| Icy Veins | 81697 | circle[3] | cast 8.5s, cd 30s | [TELEGRAPH](ct) (Zone Boss) Tower-Engineer - Icy Veins - PBAE — Fluff, Transference |
| Clear/Reset | 81781 | - | - | [SPELL](ct) (Zone Boss) Tower-Engineer - Clear/Reset - Death — DespawnUnit |
| Message - Charging | 82115 | - | - | [SPELL](ct) (Zone Boss) Tower-Engineer - Message - Charging — Fluff |
| Message - Machine A | 82116 | - | - | [SPELL](ct) (Zone Boss) Tower-Engineer - Message - Machine A — Fluff |
| Message - Machine B | 82117 | - | - | [SPELL](ct) (Zone Boss) Tower-Engineer - Message - Machine B — Fluff |
| Ice Encrusted | 82210 | circle[7] | - | [SPELL](ct) (Zone Boss) Tower-Engineer - Ice Encrusted — UnitPropertyModifier |
| Message - Healing | 82229 | - | - | [SPELL](ct) (Zone Boss) Tower-Engineer - Message - Healing — Fluff |
| Multiple Flash Freeze | 82355 | - | cd 45s | [SPELL](ct) (Zone Boss) Tower-Engineer - Multiple Flash Freeze — NpcExecutionDelay, Proxy |
| Coalescing Elemental | 82491 | circle[3] | cast 0.5s, cd 9s | [TELEGRAPH](ct) (Zone Boss) Tower-Engineer - Coalescing Evocation — SummonCreature; summons 70582 |
| Engineer Harmonic Stabilizer | 82756 | circle[3] | cast 60s | [SPELL](ct) (Zone Boss) Tower-Engineer - Engineer Harmonic Stabilizer — SummonCreature; summons 71814 |
| Crystal Destroyed | 82768 | - | - | [SPELL](ct) (Zone Boss) Tower-Engineer - Crystal Destroyed - Death — Damage |
| Message - Crystal Destroyed | 82769 | - | - | [SPELL](ct) (Zone Boss) Tower-Engineer - Message - Crystal Destroyed — Fluff |
| Engineer Harmonic Stabilizer (Instant) | 82837 | - | - | [SPELL](ct) (Zone Boss) Tower-Engineer - Engineer Harmonic Stabilizer — SummonCreature; summons 71814 |

## Adds and helpers (derived)

- 70582 "Engineered Elemental": (Zone Boss) Tower-Engineer- Engineered Elemental (Level 1 Add) (Raid Fodder (20 Man), level 45)
- 70584 "Amplified Elemental": (Zone Boss) Tower-Engineer - Amplified Elemental (Level 2 Add) (Raid Minion (20 Man), level 45)
- 71814 "Engineered Harmonic Stabilizer": (Zone Boss) Tower-Engineer - Power Crystal (Raid Grunt (20 Man), level 50)

## Implementation notes

- Drive it with public event 870. Objectives: 5120 type 1 "Kill $(creature=70445), the master architect of Shiverskull "; 5142 type 13 "The $(creature=71753) is resetting. Once this timer complete" 3600000ms; 5143 type 7 "Place $m(item=81325) into the $(creature=71753) or wait for "; 5144 type 13 "$(creature=70445) is coming..." 300000ms.
- State machine (**guess**, built from the objective types): `idle (respawn timer 24-48h)` or `cache filled (75 PAP)` → `arrival countdown` → `active (kill objective)` → `defeated` → `cache reset 1h` → idle. Pick the natural respawn uniformly in 24-48h, from the official "1-2 days".
- Spawn the boss at the boss location above and the Data Cache at its location. Open tagging and reward bags for all participants (https://wildstar.fandom.com/wiki/Patch_10/21/2015).
- Ability cadences aren't published. Start with the cast times above and **guess** cooldowns of 15-30s for single-target abilities and 45-60s for raid-wide ones.

## Level 2 (2026-10-13)

`BezgelorWorld.Scripts.Renhakul` on the generic encounter runner, the `WorldBoss` map script and `Scripts.BossKit`. Full account, sources and the client test checklist: `docs/research/2026-10-13-world-bosses-level-2c.md`. Era: the target is the final live game (the Reloaded build of 2015-09-29 and later); older facts are marked with their era.

**Still a fight in the final game?** Yes: 25 `(Zone Boss) Tower-Engineer` Spell4 rows (the earlier doc searched for "Renhakul" and found
none; the rows do not carry his name), Creature2 70445 (Raid Prime, level 50), PublicEvent 870 and the helper creatures 70582, 70584 and
71814. Nothing is retired. A data test holds the kit to it.

**Level 1.** He spawns at his anchor (WorldLocation2 51106) when public event 870 starts (summon, natural respawn 24 to 48 hours); his
arrival countdown is his own objective 5144, **five minutes** (300,000 ms; the others are two); the kill objective 5120 is of type 1
("Kill ...", the others are type 0). Level 50, health 13,215,140 (formula). He yells "I did not survive the Osun only to die by your hand!"
on the pull (Creature2ActionText 1128).

Reference: the patch notes of 2016-05-04 and 2016-06-07 (cited in the summary above): the "master architect of Shiverskull Tower", a world
boss force-spawned with Progenitor Access Particles, a "World Boss Cache" on his kill. No guide or video description of the fight survives and
the fact store has nothing; the mechanics below are **read from the kit's tooltips and the localized texts**.

| Mechanic | Spell4 | How | Label |
|---|---|---|---|
| Icy Headwinds | 80234 | three 8 x 30 m strips (0 and +-30 degrees) and a ring, 3 s of warning: magic damage, a push and Ice Encrusted (82210: "difficult to get your footing", 10 s); the pipeline's | derived |
| Multiple Flash Freeze | 82355 -> 80268 -> 80265 | cooldown 45 s; 7 m circles that freeze into Ice Sheets (60 s). The module puts three sheets under random players within 40 m (at most six), which give Ice Encrusted to whoever stands in them | derived; the count is a guess |
| Machine cycle | 80322, 80324, 80379, 80327, 80341, 80362, 82756, 82768, 82837, 71814 | at 60 s and then every 150 s the Power Crystal (71814) appears 20 m from him and the Glacial Wall ("Immune to all damage") stands for 93 s; "The Engineered Harmonic Stabilizer begins feeding power to the Tower-Engineer's machines!" | tooltips and texts derived; the cycle is a guess |
| Engineered Elementals | 82491 (cooldown 9 s), 70582 | one forms every 9 s, up to six (level 45) | derived cooldown; the cap is a guess |
| Amplification | 80420, 80381, 70584 | after the machines' 60 s charge the elementals become Amplified Elementals and the next ones form amplified ("converted into augmented elementals") | derived |
| Power Crystal | 82768, 82769, 80362, 80365 | its death ends the wall at once, clears the elementals and opens his Moment of Opportunity (Vulnerable, 50% more damage taken, 15 s); the wall also ends after 93 s on its own | derived durations; the crystal ending the wall is a guess |
| Icy Veins | 81697 | an 8.5 s cast, cooldown 30 s, while an elemental lives: when the bar runs out he drains one and heals 4% of his health ("healing by draining the life from an elemental!") | derived; the 4% is a guess |
| Damage scale 0.4, leash 100 | | Kraggar's, not simulated (#278) | guess |

Leftovers: #301. Not built: Moment of Opportunity on interrupts and his armor, the machines as props (no capture of Winterbone Woods:
Charging Condenser Coils 80324, Compressing Nucleation Primers 80379, Activate Machines 80327 and the Message rows are not cast), Crystal
Destroyed's 999,999 damage (82768, taken as the clearing of the elementals), a warning before instant casts (#273), the Data Cache summon (#181).

## Open questions

- Ability cooldowns and phase thresholds.
- Exact natural respawn distribution.
- Loot tables (not in client data).
