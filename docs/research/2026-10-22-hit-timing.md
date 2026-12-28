# When a hit lands: the caster's animation (reports 53 and 57)

Owner reports:

* **53** (2026-10-21, an Esper in Celestion): "For Mind Burst the damage is done at cast rather than
  after the bird-like animation." Fixed the same day for missiles (8e83ced3, 9db1bdc8,
  [2026-10-21-missile-timing.md](2026-10-21-missile-timing.md)); this note adds the wire test and the
  animation part of missile timing.
* **57** (2026-10-22, a level 8 Medic fighting a Muddybrook Razortooth Garr, Creature2 61455): "I'm
  being attacked and taking damage but it's reflected on my health after a second or two rather than
  immediately when it's taken."

## What report 57 was

The server applied a creature's melee hit at the start of the swing: ServerSpellStart, the
ServerCombatLog, ServerPlayerHealthUpdate, ServerSpellGo and ServerSpellFinish went out in one burst
(`test/e2e/creature_hit_timing_session_test.exs`, 2026-10-21: the health 0-3 ms after the combat log).
Nothing batches or ticks health in combat: `Zone.Instance.damage_player/4` sends it at once, and the
client sets it on arrival (ServerPlayerHealthUpdate's handler 0x1403da0b0; the TargetFrame addon
redraws every frame). The client, though, shows a melee hit's number only when the swing reaches its
Hit animation event (below): 667 ms into the garr's Default_Attack_L2R. So the bar dropped early, by
the swing's Hit time, and the number came after it; with a swing every 2.5 s, the bar's next drop
came 1.8 s after a number. That is the "after a second or two": the health was not late, it was
early, and the player matched each number with the next swing's drop. **Inferred** from the timing
(not confirmed in game).

## What the client does (WildStar64.exe 1.7.8.16042)

ServerSpellGo sets up each listed effect; for Damage (0x08), Heal (0x0A), DistanceDependentDamage
(0x0C), DistributedDamage (0x21), HealShields (0x76) and DamageShields (0x8A) the setup is 0x1405d77a0.
It shows the result after the EffectInfo DelayTime (we send 0) plus its own part, read from the
caster's model at unit +0x16e8 (**read**):

* a Spell4Effects row **without flags 0x1**: the caster model's time to ModelEvent 2 (Hit) in the
  spell's animation (model vtable +0x198 "has the sequence", then +0x1b0 with event 2);
* a row **with flags 0x1**: the missile's flight (0x140543460, the missile note), plus, when the
  first missile's Spell4ClientMissile `modelEventIdDelayedBy` (record +0x4c) is set, that event's
  time in the same animation (0x140542e70 -> the same +0x1b0).

The pieces:

* **The animation** is the spell instance's sequence (+0x58), set when the cast's visuals start
  (0x140540c10): the Spell4's visual group's `visualEffectIdPrimaryCaster`, a VisualEffect whose last
  non-zero `modelSequenceIdTarget00..02` wins. +0x54 is a random number (0x1401ae6a0(0, 0xffff)) the
  model uses to pick among variants. 0x140470540 maps the sequence for the caster
  (0x1401db470): ModelSequenceBySeatPosture (seat; 7 = none), a stand-state table, ModelSequenceByMode
  (land, swim, hover, fly: unit +0x1088), then ModelSequenceByWeapon (the weapon kind, 0x140467e40:
  0 for none, else the weapon's kind, 0x1401e0b40, a switch on the weapon ItemDisplay's Item2Type:
  44/50/52/78 2HL 3, 45 Pistols 5, 46 Psyblade 9, 47/59 1H 1, 48/348 Claws 6, 49/60 2HGun 4, 51/58
  2H 2, 79 Resonators 7, 204 Heavy Gun 10). Each table is keyed by the base `modelSequenceId`; a zero
  column keeps the sequence.
* **The model's entry** (0x1402ea0b0 builds the lookup, 0x1402f6c40 and 0x1402f6e40 use it): the
  model's own entry for the sequence id, else the entry of the nearest id up the ModelSequence
  `FallBackID` chain (the global table 0x1402eb270 walks each id's chain, stopping at 0 and at
  Default_Stand 150, depth as priority). Default_Stand is the default; a sequence that resolves to the
  default entry (or a model with one sequence) counts as missing, and +0x198 says no: no delay.
  Consecutive entries with the same id are variants; 0x1402f6c40 picks one by +0x54 weighted by each
  entry's u16 at +0x08 (and a time-of-day window at +0x18/+0x1c, unused in the models checked).
* **The event's time** (0x1402f6fd0, model vtable +0x1b0): the M3's event timeline (header +0x290
  count, +0x298 u32 times on the model's timeline, +0x2a0 u16 index into the event kinds at
  +0x280/+0x288: kind u16, id u32) is binary-searched for the entry's start (+0x0c); the first kind-0
  event with the id before the entry's end (+0x10) gives `time - start` ms, else -1 (no delay).
  M3 offsets are relative to the 0x630-byte header; sequences are at +0x10/+0x18, 0x70 bytes each
  (id u16 +0x00, weight u16 +0x08, start u32 +0x0c, end u32 +0x10). **Read**; the event layout was
  checked against the yeti (Yeti.m3: Default_Attack_L2R 0-1500 ms, Hit at 533).

A creature's model is its Creature2DisplayInfo `assetPath`, or, when that is empty, its Race's
`maleAssetPath` / `femaleAssetPath`; a player's is the Race's.

## What the server does now

* `tools/tbl_extractor/model_events.py` (run by `tools/extract/extract_all.py --client-dir`) reads the
  models out of `ClientData.archive` and writes `ModelEvents.json`: for each model, the Hit (2) and
  missile-event (54) times of every sequence a spell can play there (after FallBackID and the weapon
  swaps), the Creature2DisplayInfo and Race models, each Spell4's sequence and the ByWeapon swaps.
  145 models have hit times (4,496 read).
* `BezgelorWorld.Spell.HitTiming.timing/3` decides per row: no flags 0x1, the caster's Hit; flags 0x1,
  the missile's flight plus its animation event. `Spell.Caster.on_impact/5` wraps what the row did to
  each unit (damage or heal, combat log, absorb, threat) in `{:impact, ms, unit, actions}`, as for
  missiles; ServerSpellGo still goes out at the Go and lists the result, and ServerSpellFinish waits
  for the last impact.
* A creature's model comes from its display (`Unit.from_creature`: `display_info`), a player's from
  race and sex (`Unit.from_player`: `sex`) with the class's weapon (Warrior greatsword 2, Engineer heavy
  gun 10, Esper psyblade 9, Medic resonators 7, Stalker claws 6, Spellslinger pistols 5).

Rules carried over from the missiles (documented in docs/design/designed-values.md): the hit lands
only on a target still in the zone and alive (a dead one takes nothing and gets no combat log); a
player caster who left the zone lands nothing; a creature caster that died after the Go still lands it
(the client has queued the number); an interrupt after the Go stops nothing; threat comes with the
damage.

Not modelled (designed): the swim, hover, fly and seat swaps (a mounted or swimming caster uses the
land sequence); variants are averaged by weight (48 of 275 multi-variant sequences differ, mostly
idles; attacks by at most 100 ms). (A creature's weapon is read from its Creature2 row,
`itemIdDisplayItemRight`, since 2026-12-20: its display's itemDisplayIds never hold one.)

## How many change

* **Class abilities, levels 1-15** (SpellLevel, the 114 of the missile note): 26 now land at the
  caster's Hit (21 by the animation alone, 5 missiles that also wait for it), by race and sex:
  Warrior Kick (166-367 ms after its 166 ms delay), Shield Burst, Atomic Surge, Emergency Reserves
  (200-466), Plasma Blast (+167-200); Engineer Hyper Wave, Urgent Withdrawal, Feedback, Obstruct
  Vision; Esper Reap, Reverie (via 33183), Incapacitate (400-433), Psychic Frenzy; Medic Gamma Rays,
  Paralytic Surge, Atomize and Magnetic Lockdown (+300), Crisis Wave, Triage, Flash (133-167); Stalker
  Punish (533-567), Decimate; Spellslinger Quick Draw (via 43498), Flash Freeze, Chill, Arcane Shock.
  Mind Burst is unchanged (its missile waits for no event): 99 + 500 + d / 175 ms.
  `test/spell/hit_timing_audit_test.exs` lists them.
* **Creatures of levels 1-15** with an auto-attack (Creature2 maxLevel 1-15 with a
  creature_auto_attacks spell and a display): 2,374 of 9,289 swing with a Hit (200-1,567 ms, median
  467): the yetis, garrs, daguns, skeetches, gronyx, roans, spiders, ... Most of the rest are humanoids
  whose 1H_Attack_L2R (1522) the character models do not have (no FallBackID ancestor either), so the
  client shows those at once too.

## Tests

* `test/spell/hit_timing_test.exs`: the yeti's swing lands 533 ms after the Go (nothing at the Go,
  Finish held), the garr's 667; no model, no delay; Kick lands 166 + 167 ms (Human male); the model
  is the race's and sex's; Atomize lands after its flight + 300 ms; the row rules; the weapon swaps.
* `test/spell/hit_timing_audit_test.exs`: the 26 class abilities above.
* `test/e2e/creature_hit_timing_session_test.exs` (extended): over the wire, each yeti swing's health
  update and combat log come together, the swing's Hit time after its ServerSpellGo.
* `test/e2e/missile_hit_timing_session_test.exs`: over the wire, Mind Burst's yeti health update and
  combat log come together, 99 + 500 + d / 175 ms after the ServerSpellGo.

## To check in game

* Let a garr or a yeti hit you: the health bar and the number should drop together, when the claw
  lands (about half a second into the swing), not at the start of the swing.
* Mind Burst: the number, the health bar and a killing blow come when the bird reaches the target.
* Warrior Kick, Stalker Punish, Medic Gamma Rays: the creature's bar drops with the number, at the
  blow.
