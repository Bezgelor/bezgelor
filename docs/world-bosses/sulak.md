# Sulak the Xenophage

World boss. Labels: **derived** = client tables, **reference** = public record (URL), **guess** = extrapolation. See [the raids README](../raids/README.md). Data: `apps/bezgelor_data/priv/data/instances/world-bosses.json` (slug `sulak`).

## Summary

| | | Label |
|---|---|---|
| Public event | **641** "Sulak the Xenophage [GROUP 20+]" (min level 50, flags 256, reward rotation 0) | derived (PublicEvent 641) |
| World | 1068 `Map\HalonRingNew` | derived |
| Zone | Empyreal's Last Voyage (2387) < The Borellian Cluster (871) < Halon Ring (866) | derived (WorldZone) |
| Boss location | WorldLocation2 47442 (-13027.4, -40.7, -5096.2), radius 58.2 | derived |
| Location (public record) | Halon Ring, The Borellian Cluster, "Empyreal's Last Voyage". | reference: client data only |
| Boss creature | 44661 "Sulak the Xenophage" (Raid Prime (20 Man), tier 1, level 50) | derived (Creature2) |
| Est. health | 9,659,956 | derived (the creature formula: BaseHealth' + 14 x Stamina', level 50, Creature2 44661) |
| Respawn controller | 73476 "Sulak the Xenophage" ([WB] Halon Ring - Sulak the Xenophage - Invisible Respawning Unit) | derived |
| Progenitor Data Cache | creature 71753 at (-13053.2, -37.3, -5167.5); **75 Progenitor Access Particles** (item 81325) force-spawn the boss; resets for **3600000 ms** (1 h) after a kill | derived (PublicEventObjective type 7/13) |
| Arrival countdown | 120000 ms ("Sulak the Xenophage is coming…") | derived; the 2-minute value was normalized on 12/09/2015, reference: https://wildstar.fandom.com/wiki/Patch_12/09/2015 |
| Natural respawn | 1-2 days after a kill (post-Reloaded) | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Group | balanced for 20: 1-2 tanks, 2-3 healers, the rest DPS; no hard limit | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Contract / achievement | - / "World Boss: Sulak the Xenophage" | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |

## History

- Not in the official Nov 2015 list. The localized text has a "World Boss: Sulak the Xenophage" achievement. The kill objective (3191) references creature 44661 ("[ZONE BOSS] … Halon Ring - Tract 1 - World Boss"). (reference)

## Strategy (reference)

-

## Abilities (derived)

Spell4 rows whose internal description names this boss. Telegraph params follow NF `Telegraph.cs`: circle [radius]; cone [inner, radius, angle]; rect/square [half-width, height, length]; ring [inner, outer].

| Ability | Spell4 | Telegraph | Timing | Internal / effects |
|---|---|---|---|---|
| Mutant Bloom | 84090 | circle[8.0]; circle[8.0] | channel 8s | [TELEGRAPH](ct) Sulak - Strain Mauler (BOSS - Tank) - Burster Mutant Crew - Mutant Bloom (dmg) — Damage, Fluff, Proxy, Scale |
| Binding | 84102 | - | channel 4294967s | [SPELL](ct) Sulak - Strain Mauler (BOSS - Tank) - Binder Mutant Crew - Binding — CCStateSet, Damage, FactionSet, NpcExecutionDelay, ThreatModification; CC Root |
| Corruption Eruption | 84155 | circle[15.0] | - | [TELEGRAPH](ct) Sulak - Strain Mauler (BOSS - Tank) - Corruption Eruption - Complex — Damage, NpcExecutionDelay |
| Corruption Eruption | 84156 | circle[40.0] | cast 1.0s | [PROXY](ct) Sulak - Strain Mauler (BOSS - Tank) - Corruption Eruption - (AE2) — Proxy |
| Corruption Eruption | 84157 | circle[5.0] 0-1500ms | - | [PROXY](ct) Sulak - Strain Mauler (BOSS - Tank) - Corruption Eruption - (damage ae) — Damage |
| Sustained Life Drain | 84164 | circle[100.0]; circle[1.0] | cast 1.0s, channel 180s | [SPELL](ct) Sulak - Strain Mauler (BOSS - Tank) - Sustained Life Drain - Complex — Transference |
| Call of the Mutated | 84172 | - | - | [TELEGRAPH](ct) Sulak - Strain Mauler (BOSS - Tank) - Call of the Mutated - PBAE — NpcExecutionDelay, RavelSignal |
| [DNT] Call of the Mutated 1 | 84173 | - | cast 0.3s | [PROXY](ct) Sulak - Strain Mauler (BOSS - Tank) - Call of the Mutated - Mutated (aggro) — ThreatModification |
| [DNT] Call of the Mutated | 84184 | - | - | [PROXY](ct) Sulak - Strain Mauler (BOSS - Tank) - Call of the Mutated - Mutated (faction) — FactionSet, Proxy |
| [DNT] Call of the Mutated 2 | 84190 | - | cast 0.3s | [PROXY](ct) Sulak - Strain Mauler (BOSS - Tank) - Call of the Mutated - Mutated (aggro pheromones) — ThreatModification |
| Pheromones | 84193 | - | channel 4294967s | [PROXY](ct) Sulak - Strain Mauler (BOSS - Tank) - Ship Captain Mutant Crew - Pheromones (debuff) — E71 |
| Pheromones | 84291 | circle[45.0] | cast 7.5s, channel 60s | [SPELL](ct) Sulak - Strain Mauler (BOSS - Tank) - Ship Captain Mutant Crew - Pheromones — Fluff, Proxy |
| Sustained Life Drain | 84333 | - | channel 180s | [PROXY](ct) Sulak - Strain Mauler (BOSS - Tank) - Sustained Life Drain - (target AE) — CCStateSet, E71; CC Stun |
| Triple Leap Stomp | 84334 | circle[10.0] 0-1750ms | cast 2.3s | [TELEGRAPH](ct) Sulak - Strain Mauler (BOSS - Tank) - Triple Leap Stomp - GTAE — CCStateSet, Damage, E71, ForcedMove, NpcExecutionDelay, Proxy; CC Knockback/Knockdown |
| Triple Leap Stomp | 84335 | - | - | [PROXY](ct) Sulak - Strain Mauler (BOSS - Tank) - Triple Leap Stomp (summon) — SummonCreature; summons 73380,65461,65461,65461 |
| Corrupting Wave | 84347 | - | - | [PROXY](ct) Sulak - Strain Mauler (BOSS - Tank) - Triple Leap Stomp (proxy) — DespawnUnit, Proxy |
| Corrupting Wave | 84348 | cone[12.0, 14.0, 60.0] | - | [PROXY](ct) Sulak - Strain Mauler (BOSS - Tank) - Triple Leap Stomp (dmg) — Damage, Fluff, Proxy |
| Captains Orders | 84349 | circle[30.0] | - | [TELEGRAPH](ct) Sulak - Strain Mauler (BOSS - Tank) -  - Captains Orders - Aura — Fluff |
| Mutagenic Resurrection | 84393 | - | cast 6.0s, cd 100s | Sulak - Mutated Ship Captain - Mutagenic Resurrection — DespawnUnit, E83, Teleport |

## Mapping public-record mechanics to spells

| Mechanic | Spell4 / creature | Public description | Label |
|---|---|---|---|
| Mutant crew | 84102 Binding, 84090 Mutant Bloom, 84291 Pheromones, 84393 Mutagenic Resurrection (Mutated Ship Captain) | crew adds | derived |

## Adds and helpers (derived)

- 73216 "Xenophage Burster": Xenophage Burster Mutated Crew - Sulak - Halon Ring (Challenger, level 50)
- 73227 "Xenophage Binder": Xenophage Binder Mutated Crew - Sulak - Halon Ring (Fodder, level 50)
- 73249 "Mutated Ship Captain": Mutated Ship Captain  - Sulak - Halon Ring (Group Challenger, level 50)
- 73380 "Corrupting Wave": (ct) Triple Leap Stomp - Corrupting Wave - Sulak  (Fodder, level 1)
- 65461 "Noxious Wave": (ct) Noxious Breeze - Noxious Wave - Ionis (Fodder, level 1)

## Implementation notes

- Drive it with public event 641. Objectives: 3191 type 0 "Gather your friends and defeat $creature=44661 at the Empyre"; 5255 type 13 "The $(creature=71753) is resetting. Once this timer is compl" 3600000ms; 5256 type 7 "Place $m(item=81325) into the $creature=71753 or wait for Su"; 5257 type 13 "$creature=44661 is coming..." 120000ms.
- State machine (**guess**, built from the objective types): `idle (respawn timer 24-48h)` or `cache filled (75 PAP)` → `arrival countdown` → `active (kill objective)` → `defeated` → `cache reset 1h` → idle. Pick the natural respawn uniformly in 24-48h, from the official "1-2 days".
- Spawn the boss at the boss location above and the Data Cache at its location. Open tagging and reward bags for all participants (https://wildstar.fandom.com/wiki/Patch_10/21/2015).
- Ability cadences aren't published. Start with the cast times above and **guess** cooldowns of 15-30s for single-target abilities and 45-60s for raid-wide ones.

## Level 2 (2026-10-13)

`BezgelorWorld.Scripts.Sulak` on the generic encounter runner, the `WorldBoss` map script and `Scripts.BossKit`. Full account, sources and the client test checklist: `docs/research/2026-10-13-world-bosses-level-2c.md`. Era: the target is the final live game (the Reloaded build of 2015-09-29 and later); older facts are marked with their era.

**Still a fight in the final game?** Yes: 19 `Sulak - Strain Mauler (BOSS - Tank)` Spell4 rows (ids 84090 to 84393 in the data, and the autos 84073 and 84074, the final build's, the
newest of the world boss kits), Creature2 44661 (level 50), the crew (Xenophage Burster 73216, Binder 73227, Mutated Ship Captain 73249),
PublicEvent 641 and the achievement "World Boss: Sulak the Xenophage". Nothing is retired. A data test holds the kit to it.

**Level 1.** He spawns at his anchor (WorldLocation2 47442) when public event 641 starts (summon, natural respawn 24 to 48 hours); the
countdown is objective 5257, the kill objective 3191. Level 50, health 9,659,956 (formula).

Reference: **none for the fight.** He is not in the official list of November 2015, the Dulfy guide of 2014-07-24 and the Reloaded patch
notes do not name him, no Jabbithole page for him survives in the archive and the fact store has nothing. The client's texts say: "Looks like
that Sulak thing done came outa its cave again. Word has it that if ya kill it you can get in its cave" (a quest line), "The Plague Prevention
Team has requested a biological sample from Sulak the Xenophage" and "The Mutated Ship Captain has emerged! All nearby Mutated Crew attacks
inflict more damage!". The rest is read from the kit.

| Mechanic | Spell4 | How | Label |
|---|---|---|---|
| Maw Gouge, Strain Stomp | 84073, 84074 | the autos: a 23 m, 50 degree cone; three 10 m squares; the pipeline's | derived |
| Triple Leap Stomp | 84334 -> 84335, 84347, 84348 | a 2.3 s cast: a 10 m circle under a player (knockdown, damage), then a Corrupting Wave (a 14 m, 60 degree cone) and three Noxious Waves; the pipeline's | derived |
| Corruption Eruption | 84155 -> 84156 -> 84157 | a 15 m circle under him (magic damage), and a 5 m blast of technology damage under every player 1.5 s later (hazard units) | derived; the timing is a guess |
| Sustained Life Drain | 84164, 84333 | a Transference channel on a player (stun 2 s): what it takes heals him; the pipeline's | derived |
| Call of the Mutated | 84172 -> 84184 -> 84173, 84190 | the crew changes faction and aggro; the module brings two Bursters and two Binders at each call, at most eight | derived spells; the crew's numbers are guesses |
| Mutant Bloom, Binding | 84090, 84102 | a Burster's 8 s channel of 8 m circles; a Binder's root and 12 s of damage; at a player within 40 m every 16 s and 24 s | derived; the cadences are guesses |
| Mutated Ship Captain | 73249, 84368, 84349, 84291 | emerges at 50% of his health with the text above; Captain's Orders: the crew hits 50% harder while he lives; Pheromones (7.5 s cast, 60 s channel over 45 m) | text derived; threshold and 50% are guesses |
| Mutagenic Resurrection | 84393 | killed, he rises once, 6 s later, with half his health | derived cast; the rest is a guess |
| Cadences | | Triple Leap Stomp 40 s, Corruption Eruption 50 s, Sustained Life Drain 70 s, Call of the Mutated 60 s | guess |
| Damage scale 0.4, leash 100 | | Kraggar's, not simulated (#278) | guess |

Leftovers: #302. Not built: Binding's FactionSet (the bound player turned), the Pheromones debuff (84193) that draws the crew, the
waves' own behaviour (the summons are the pipeline's), the cave that opens to the side that kills him (a quest line; no spawn for it), a
warning before instant casts (#273), the Data Cache summon (#181).

## Open questions

- Ability cooldowns and phase thresholds.
- Exact natural respawn distribution.
- Loot tables (not in client data).
