# Leap's landing: delayed Proxy effects for players

Client report: the Warrior's Leap "leaps and then upon landing immediately stops the animation.
There's a second, landing animation that's missing."

(Follow-up: the landing still looked cut short because cast ids repeated across casters; see
`2026-10-14-leap-landing-cut.md`, #391.)

**Cause.** Leap's landing is a separate spell that the jump proxies with a 700 ms delay. The spell
pipeline ignored the delay of a Proxy for every caster except creatures that opted in (#303), so a
player's landing spell (ServerSpellStart and ServerSpellGo, its telegraph and its damage) went off at
take-off, about 1 ms after the jump, centred on the take-off point. Nothing was left for the landing.

**Fix.** A player's Proxy now waits out its delay: `Spell.Caster` emits `{:delayed_cast, ms, request}`
for players as it already did for opted-in creatures (`delays_proxies?/1`), and `Zone.Instance` casts
the request when the delay runs out (`{:spell_delayed_cast, guid, request}`), from where the player
stands then. Creatures keep the opt-in (#303).

## The spell rows (client tables, final build)

Leap is Spell4Base 18359 (`Icon_SkillPhysical_UI_wr_leap`, Warrior level 4), tiers 32128 (T1) and
48251-48258 (T2-T9). Every tier has the same chain:

| Spell4 | Row | What it does |
|---|---|---|
| 32128 Leap T1 | Spell4Effects 98350: Proxy (26) on the caster, delay 0 (T5-T9: delay 10, plus a CCStateBreak 27) | casts 43051. Visual group 2696: caster visual 6368 (model sequence 5448 `2H_Cast_Action_06`), 6996 / 6999 (leap trails), 6992 (`Explosion_GroundHit_1m`, waits for the animation's Hit event, ModelEvent 2), 6993 (impact at Hit), 23920 (camera shake `Cam_Shake_M`, **startDelay 700**) |
| 43051 Leap - Force Move T1 | 98348: ForcedMove (3) on the caster, delay 0: dataBits00 3 (forward), dataBits01/02 20.0 m, dataBits03 500 (ms), dataBits06 4.0 (arc height) | the jump |
| | 99534: Proxy (26) on the caster, **delay 700**, dataBits00 43046 | the landing |
| 43046 Leap - AE Damage T1 | 98343: Damage (8) on telegraph targets (TelegraphDamage 1018, 6 m), 0.2766 x assault power + 8.77; 201959: Proxy 54606 (Add Cell, Kinetic Energy) | the landing hit. Visual group 8565: hit reactions on its targets (VisualEffect 1567 `Default_Wound_U2D`, 21820 `Default_Wound_Critical`) |

The jump takes 500 ms and the landing hit comes at 700 ms, the moment the leap visual's camera shake
starts. No SpellPhase rows (castMethod 0, Normal).

## What the client does with it (WildStar64.exe 1.7.8.16042)

* **The caster's client makes the jump itself.** ServerSpellGo's handler (0x14053e5a0) gives each
  target info to 0x14053d680, which builds an effect object per effect (0x140718120, a switch on
  SpellEffectType). Type 3 gets its own class (vtable 0x140b73d40); its apply method (0x1405d6c10)
  returns unless the target is the local player and the client controls its movement (unit +0xD50),
  reads dataBits00 (kind), dataBits01 (distance), dataBits05 (flags) and the arc, works out the
  destination and hands it to a per-kind mover (jump table at 0x1405d7760). Kinds 0, 3 and 11 go
  along the facing (or toward the chosen unit, stopping at the hit radii); 1, 4 and 12 away; 2, 5 and
  13 in a computed direction; 6, 7 and 14 along the unit's velocity; 8, 9, 10 and 15 to a unit.
* **It ignores the server's movement for the unit it controls.** The ServerEntityCommand handler
  (0x14057a830) applies the commands only when unit +0xD50 is 0. So the SetPosition that
  `Zone.Instance.forced_move/3` sends is for the other players (their clients do not run the
  ForcedMove for someone else's unit); the caster's own client drops it. This answers the open Gate
  question of docs/research/2026-10-10-other-classes.md (question 4).
* NexusForever has no ForcedMove handler (SpellEffectType 3 only appears in the enum), so there is no
  reference for the timing; the tables give it.

## What we send now (zone test, `test/spell/leap_landing_test.exs`)

| t (ms) | Packet |
|---|---|
| 0 | ServerSpellStart 32128 (cast 1) |
| ~5 | ServerSpellCooldownStart, ServerSpellGo 32128 |
| ~5 | ServerSpellStart 43051 (cast 2, parent and root 32128), ServerSpellGo 43051 with the ForcedMove effect: the client jumps |
| ~5 | ServerEntityCommand SetPosition (blend) to the landing point, for the other players |
| **~705** | ServerSpellStart 43046 (cast 3, parent 43051, root 32128), field position the landing point; ServerSpellGo 43046 with the hits and CombatLogDamage |
| ~705 | ServerSpellStart / Go 54606 (Add Cell), ServerEntityStatUpdateFloat (Kinetic Energy) |

Before the fix the 43046 and 54606 packets came at ~1 ms with the take-off point as their centre.
The client oracle accepts every packet of the sequence (the oracle test in the same file).

## Every ability with the same shape

Class abilities (SpellLevel, all tiers) whose chain has a Proxy with a delay beyond its spell's
earliest effect delay; all of them now land on the tables' timeline instead of at once. Those with a
ForcedMove are the movement abilities the report is about.

| Class | Ability (base) | Delayed proxy | ForcedMove |
|---|---|---|---|
| Warrior | Leap (18359) | landing hit 43046 at 700 ms | jump, kind 3, 500 ms |
| Stalker | Pounce (26865) | "Has Target" hit 80204 at 250 ms | to the target, kind 9, 250 ms |
| Stalker | Tactical Retreat (23281) | 38913 at 250 ms, Stealth 38784 at 2 s | backwards, kind 4, 250 ms |
| Stalker | Clone (23337, T5+) | Stealth at 6 s | kind 12, 250 ms |
| Spellslinger | Gate (20325) | destination visuals 25190 at 60 ms (now at the destination) | blink, kind 0 |
| Medic | Urgency (25747, T9) | 41704 / 41705 at 200 ms | kind 0 |
| Medic | Fusion Probe (63410) | detonate 87960 at 4 s | kind 3, 4 s |
| Esper | Locus of Power (63009) | end 88382 at 10 s | kind 4 |
| Warrior | Breaching Strikes (18580) | hits 70117 at 300 ms, 42371 at 866 ms | |
| Warrior | Atomic Spear (18360) | 70157 at 366 ms | |
| Warrior | Savage Strike (36860) | damage 57249 at 1.2 s, Rampage T4 at 500 ms | |
| Warrior | Smackdown (37482, T9) | damage and riders at 433 ms | |
| Warrior | Tremor (21806, T9) | aftershocks at 1, 2 and 3 s | |
| Warrior | Grapple (18363, T9), Bolstering Strike (18572, T9), Expulsion (31155), Augmented Blade (30896) | 533 ms / 2.5 s, 400 ms, 100 ms, 1 ms | |
| Stalker | Collapse (23705) | slam 39373 at 600 ms | |
| Stalker | Frenzy (23699), Cripple (23205, T9), Nano Virus (23694) | 100 ms, 466 ms, 300 ms | |
| Esper | Concentrated Blade (28756) | 44642 at 3 s | |
| Esper | Spectral Swarm (21779), Illusionary Blades (27734), Mind Over Body (19030, T9), Epiphany (63408) | 50 / 250 ms, 10 ms, 25 / 50 ms, 5 s | |
| Medic | Collider (47793), Dual Shock (47807), Magnetic Lockdown (26529) | 333 ms, 200 / 533 ms, 3.4 s | |
| Spellslinger | Ignite (20718) | final tick 40841 at 8 s | |
| Spellslinger | Affinity (23414), Void Slip (37920), Spatial Shift (16454, T9), Voidspring (23481, T9) | 250 ms, 250 ms, 300 ms, 1 ms | |
| Engineer | Electrocute (25473, T9) | chain lightning at 1 ms | |

(Computed by a script over Spell4, Spell4Effects and SpellLevel from `$XDG_DATA_HOME/bezgelor/client-data/DB`.)

## Designed values

* A player who dies, leaves the zone or logs out before the delay runs out casts nothing (the tables
  give no rule). Entry in docs/design/designed-values.md, "A player's Proxy waits out its delayTime".

## Not changed

* Creatures: delayed Proxies needed an opt-in then; since #303 they wait for all creatures. `on_cast_completed`
  (#287) and telegraph hit areas (#286) are untouched.
* The server's ForcedMove kinds (`Spell.SupportEffects`) group the kinds a little differently from the
  client's mover (11 forward, 6/7/14 along the velocity, 8 to a unit): #322.
* The other players see the jump as a SetPosition blend, not an arc. ServerEntityCommand
  SetPositionProjectile (command 7: position, rotation, flight time, gravity, offset, blend) would
  draw the arc for them; NexusForever models the command but never sends it. Left for #322.

## Logging and telemetry

`[Cast] <guid> delayed proxy <spell4> (parent <spell4>)` at debug, and
`[:bezgelor, :spell, :delayed_proxy]` with the spell and its parent.

## Client test checklist (#321)

As Exile Warrior "Tester" (level 3; `!character level 4` for Leap), Northern Wilds:

1. Put Leap on the bar, face open ground and use it. Watch the landing: the slam animation should play
   to its end, with the ground-hit burst and a camera shake as you land.
2. `!creature attack` or stand near a hostile creature, Leap so you land next to it: the damage number
   should appear on landing, on the creature at the landing point, not on anything you left behind.
3. Make a Spellslinger: Gate, and check the destination visuals appear where you arrive.
4. With a Stalker at level 7+ (`!character level 7`): Pounce at a target (the hit when you arrive)
   and, at level 14, Tactical Retreat (you vanish into stealth 2 s later).
5. Warrior Breaching Strikes and Stalker Collapse, if available: the damage numbers should line up
   with the swings instead of appearing at the start.
