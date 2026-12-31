# When a missile's hit lands (report 53, Mind Burst)

Owner report, 2026-10-21 (dev server 7ce67108, an Esper in Celestion): "For Mind Burst the damage is
done at cast rather than after the bird-like animation. It would feel better at midway or end of
cast." The server applied every hit at ServerSpellGo: the creature's health (ServerEntityHealthUpdate),
the combat log, the threat and a death all came at the Go, while the client was still drawing the
missile.

## The spell

Mind Burst (Spell4Base 19019; tier 1 is Spell4 32809, "Esper - Mind Burst - Tier 1") is instant, 25 m,
and spends every Psi Point: its five Damage rows 61993-61997 (one per Psi Point spent, `emmValue`)
all have Spell4Effects `flags` 0x1 and no `delayTime`. The bird is its first client missile,
Spell4ClientMissile 3966 (`Esper_Finisher.m3`, missileType 2, castStage 0): `clientDelay` 99 ms, a
`birthDuration` of 500 ms (the birth anchor), then `speedMps` 175. Missiles 3967 and 3968 (149 and
212 ms) are the second and third birds of the same visual. Spell4 `missileSpeed` and
`minMissileSpeed` are 0.

## What the client does (WildStar64.exe 1.7.8.16042)

* ServerSpellGo's handler (0x14053e5a0) adds a target entry per TargetInfo (0x14053d680 ->
  0x140717990) and sets up each listed effect (0x140718120, by effect type), then draws the Go-stage
  missiles (0x140546060 -> 0x1405458e0) from the spell's missile slots.
* For Damage (0x08), Heal (0x0A), DistanceDependentDamage (0x0C), DistributedDamage (0x21),
  HealShields (0x76) and DamageShields (0x8A) the setup is 0x1405d77a0. When the EffectInfo carries a
  result (InfoType 1) it calls the effect's show method (vtable slot 1: 0x1405d79f0 for damage,
  0x1405d8350 for heals) with a delay: the EffectInfo DelayTime plus the client's own part. The show
  method queues the combat event through 0x1405642c0, which holds it on a timer (0x140195960) when
  the delay is not 0 and fires it (0x14045e9e0, 0x140569980) when it runs out.
* The client's own part depends on the effect row's flags (+0x3c of the client's effect record; bit
  0x2 there is "until removed", as on the server):
  * flags 0x1: the missile's flight, 0x140543460(spell, unit hit, caster), plus the time of the
    caster's animation event the missile waits for (`modelEventIdDelayedBy`, 0x140542e70) when it
    has one;
  * otherwise the caster's animation event (0x140542e70 via the model at unit +0x16e8).
* 0x140543460 takes the spell's first missile (the client's spell record keeps missiles of
  missileType 0 at +0x38.. and the others at +0x54.., filled from `spell4ClientMissileId00-05` by
  0x140568540; the first slot of either). With the unit hit and the caster both known it measures
  the 3D distance between their positions (+0x11e0) and returns 0 below 0.00001 m (0x140b79cc4),
  else

      clientDelay + birthDuration (castStage 0 only) + distance / speedMps x 1000 (0x140b7a164)
                                                     + Spell4 minMissileSpeed (record +0xa4)

  (the speed term only when speedMps > 0). When the unit hit is the caster it measures to the
  spell's primary target instead. A per-target value the server sent in ServerSpellGo's MissileInfo
  list (MissileTravelTime, read by 0x1405450f0) would take precedence; we send one for the
  rockets of a vehicle alone (`Spell.Missile.vehicle_speed/2`, GitHub #3901), NexusForever none.

So the client already held Mind Burst's number back until the bird arrived; what came early was
everything the server sent with the Go. ServerPlayerHealthUpdate (0x1403da0b0) fires the
`DamageOrHealingDone` event the FloatText addon shows when a player's health drops, so a creature's
missile showed its number at the Go too.

NexusForever applies every effect at the Go and sends DelayTime 0 (`EffectInfo.DelayTime`); it has
the MissileInfo struct but never fills it.

## What the server does now

* `BezgelorWorld.Spell.Missile`: `timing/2` picks the rows the client times by a missile (the six
  types, flags 0x1, not periodic, a spell with a first missile); `impact_ms/3` is 0x140543460.
* `Spell.Caster`: each such row's result for a unit (its damage or heal, combat log, absorb and threat
  actions) is wrapped in `{:impact, ms, unit, actions}`. ServerSpellGo still goes out at the Go and
  lists the result, so the client shows the number when its missile lands. The cast's
  ServerSpellFinish waits for the last impact.
* `Zone.Instance` runs the wrapped actions after `ms`, for players' and creatures' casts alike
  (`{:spell_impact, ...}`, `{:creature_spell_impact, ...}`), on a target still in the zone and alive.
  A creature that died meanwhile takes nothing; a player
  caster who left the zone lands nothing (designed, docs/design/designed-values.md).
* Data: `Spell4Missile.json` (Spell4's missile slots and speeds) and `Spell4ClientMissile.json`
  (`tools/tbl_extractor/extract_game_data.py`).

Rows without flags 0x1 keep the existing rule: the whole execution waits for the earliest effect
`delayTime` (Kick 166 ms). Interrupting the caster after the Go does not stop a missile (the client
has drawn it), and threat comes with the damage, at the impact.

## How many class abilities change

Of the 114 class abilities of levels 1-15 (SpellLevel), 17 have hits the client times by a missile:
13 in their own rows and 4 through a spell they proxy.

| Class | Level | Ability (Spell4) | Missile: delay / birth / speed |
|---|---:|---|---|
| Engineer | 1 | Zap (41438) | 0 / 0 / 100 m/s |
| Engineer | 9 | Feedback (41864) | 0 / 33 / 200, animation event 2 |
| Esper | 1 | Mind Burst (32809, and its proxy 87355) | 99 / 500 / 175 |
| Esper | 1 | Telekinetic Strike (32893) | 0 / 1 / 125 |
| Esper | 14 | Blade Dance (32999, via 33009) | |
| Medic | 5 | Atomize (41496) | 0 / 0 / 80, animation event 2 |
| Medic | 7 | Dual Shock (70975, via 47805) | |
| Medic | 10 | Magnetic Lockdown (42338) | 0 / 0 / 80, animation event 2 |
| Spellslinger | 5 | Flame Burst (46690) | 50 / 0 / 60 |
| Spellslinger | 9 | Chill (43609) | 0 / 0 / 60, animation event 2 |
| Spellslinger | 10 | Arcane Shock (46160) | 0 / 0 / 100, animation event 2 |
| Stalker | 6 | Razor Storm (39561) | 0 / 0 / 50 |
| Stalker | 12 | Razor Disk (39268, via 39269) | |
| Warrior | 7 | Grapple (32132) | 66 / 0 / 200 |
| Warrior | 7 | Jolt (54342) | 0 / 0 / 60 |
| Warrior | 14 | Flash Bang (32320, via 47202) | |
| Warrior | 14 | Plasma Blast (32342) | 0 / 0 / 60, animation event 2 |

Across all spells, 2,233 Spell4 rows have such hits; 421 of their missiles wait for an animation
event, which the server did not add at first (it needs the models' animation timings); since
2026-10-22 it does ([2026-10-22-hit-timing.md](2026-10-22-hit-timing.md)). Creatures' missiles change too (the
Probebot's auto-attack 65736: 66 ms, then 200 m/s).

## Tests

* `test/spell/missile_timing_test.exs`: Mind Burst's damage is held for 99 + 500 + d / 175 ms
  (5, 10 and 20 m), its ServerSpellGo goes out at the Go and its Finish waits; Kick lands at once;
  the Probebot's auto-attack is held 66 + d / 200 ms; the flight-time rule's cases.
* `test/combat/missile_impact_test.exs` (a real zone): at Mind Burst's ServerSpellGo the creature still
  has its health and no threat from the caster; both come when the bird lands; a creature killed
  while the bird flies takes nothing, gets no combat log, and the zone stays consistent.

## To check in game

* Mind Burst: the number, the health bar and a killing blow now come when the bird reaches the
  target (about 0.6 to 0.75 s after the press, more the farther the target).
* The other abilities in the table: their hits should come as their projectiles land. Those with an
  animation event may still land slightly before the projectile does.
* A ranged creature's attack: the player's health and its floating number should drop when the
  projectile arrives.

## Melee hits on a player (report 57)

Owner report 57, 2026-10-21 (dev server eb70351a, a level 8 Medic fighting Creature2 61455 in
Celestion): "I'm being attacked and taking damage but it's reflected on my health after a second or
two rather than immediately when it's taken."

* **The server sends the health with the hit.** `test/e2e/creature_hit_timing_session_test.exs` lets a
  yeti swing at a headless client and times the packets where the client reads them: per swing,
  ServerSpellStart, the ServerCombatLog, ServerPlayerHealthUpdate, ServerSpellGo and ServerSpellFinish
  come in one burst, the health update 0-3 ms after the combat log. Nothing in the zone batches or
  ticks health in combat (`Zone.Instance.damage_player/4` sends it at once).
* **The client applies the health on arrival.** ServerPlayerHealthUpdate's handler (0x1403da0b0) sets
  the local player's health (unit vtable +0x50) and raises `UI_HealthChanged` and
  `RefreshHealthShieldBar`; the TargetFrame addon redraws the bar every frame (`NextFrame`, no fill
  rate). ServerEntityHealthUpdate (0x1403da270) skips the local player.
* **The client holds the number back.** A Damage row without flags 0x1 (a melee auto-attack: Garr
  6275, Yeti 33251) shows its number when the caster's animation reaches its Hit event (ModelEvent 2:
  0x1405d77a0 -> the model at unit +0x16e8, vtable +0x1b0), as above.

So against a melee creature the player's bar drops at the start of each swing and the number follows
at the swing's Hit event. With a swing every 2.5 s, the drop that comes 1 to 2 s after a number is
the *next* swing's: this is the most likely reading of the report (not confirmed in game). The
general fix is the one the missiles need for their animation events: hold a hit's effects to the
caster's Hit event, which needs each creature model's animation event times (M3 files; the tables
have none).

**Done 2026-10-22**: the event times are read from the models; see
[2026-10-22-hit-timing.md](2026-10-22-hit-timing.md).
