# Spell effects and the aura framework (F2)

Status (2026-10-10): built on the `F2` branch. Every server packet it adds
is oracle-tested, unit and zone tests cover each effect, a LiveView test
drives the portal's Spells tab against a real zone, and an end-to-end test
(`apps/bezgelor_world/test/e2e/kit_auras_test.exs`) logs in a level 15
character of every class and casts its whole level 1-15 kit at a yeti, with
every packet checked by the client's parser. What only the real client can
settle is listed under "Open questions" and in the checklist at the end.

**Over the wire** (2026-10-11, `kit_auras_test.exs`): all six classes at
level 15 (Warrior 19 + 2 innate, Engineer 19 + 2, Esper 19 + 1, Medic 19 +
1, Stalker 19 + 2, Spellslinger 19 + 1 abilities) start every ability, and
every packet the server sent passed the client's parser: the Artillerybot
and Bruiserbot pet entities and ServerPetSpawned, Phantasmal Armor's
interrupt armor Stat 21, CC set/remove, buff removes and stack updates,
shields, Spell Surge followed by a surged Quick Draw (76002). The run found
one runaway, fixed: Nullifier's field (an Aura cast method spell) flags its
periodic proxy "until removed"; such effects now last the spell's own
duration (6 s).

## Coverage, before and after

Kit = every class's SpellLevel abilities up to level 15 (no prerequisite),
its Class table innate and attack spells, and every spell they lead to:
proxies (Proxy dataBits00, or its Spell4Base with dataBits08 = 1, a periodic
Proxy's dataBits01), ProxyLinearAE/ProxyChannel/ProxyChannelVariableTime,
ProxyRandomExclusive choices, Proc spells, PetCastSpell, Spell4Thresholds
rows, the class mechanic's alternate spell, and the designed links. Counted
in Spell4Effects rows (one row = one effect of one spell). "Before" is main
at 382da11; "after" is `BezgelorWorld.Spell.EffectCoverage.coverage/1`
(`COVERAGE=1 mix test test/spell/effect_coverage_test.exs` prints it).

| Kit | spells | rows | handled before | handled after | visual only | unhandled after |
|---|---|---|---|---|---|---|
| Warrior | 67 | 157 | 129 | 154 | 3 | 0 |
| Engineer | 57 | 122 | 99 | 107 | 10 | 5 |
| Esper | 70 | 149 | 137 | 142 | 6 | 1 |
| Medic | 58 | 126 | 104 | 118 | 6 | 2 |
| Stalker | 82 | 193 | 132 | 183 | 4 | 6 |
| Spellslinger | 98 | 171 | 151 | 165 | 5 | 1 |
| **Classes** | 432 | **918** | **752 (82%)** | **869 (95%)** | 34 | **15 (1.6%)** |
| Creature auto-attacks in the starting zones | 49 | 86 | 86 | 86 | 0 | 0 |

"Visual only" rows have no server logic but are listed in ServerSpellGo
with their duration so the client plays them (DisguiseOutfit, Scale,
FacilityModification, ChangePlane, and Fluff, which NexusForever also only
lists). Before, 25 effect types in the kits had no handler; after, 9.

Unhandled before (rows): SpellForceRemove 47, Proc 26, UnitPropertyModifier
and CCStateSet that last until removed 33, HealShields 7, SummonPet 6,
PersonalDmgHealMod 6, DisguiseOutfit 5, ModifyInterruptArmor 4,
ModifyAbilityCharges 4, HoTs 4, Stealth 3, CCStateBreak 2, FacilityModification
2, Transference 2, and one each of Scale, UnitPropertyConversion,
ThreatTransfer, ModifySpell, ShieldOverload, SharedHealthPool, ForcedAction,
RavelSignal, SummonTrap, ThreatModification, SpellDispel, ChangePlane,
SpellEffectImmunity.

Still unhandled (15 rows): PersonalDmgHealMod 6 (Unsteady Miasma, the
Stalker stances: a personal damage/heal multiplier whose dataBits00 meaning
isn't settled), ThreatTransfer 1 (Code Red), UnitPropertyConversion 1
(Eradicate mode), ModifySpell 1 (a rune set's), ShieldOverload 1 and
SharedHealthPool 1 (Medic AMP-gated), ForcedAction 1, RavelSignal 1,
SummonTrap 1 (Tether Mine), SpellEffectImmunity 1 (Void Slip). The
telemetry counts each as it runs (below).

Creatures in Northern Wilds, Algoroc, Celestion, Deradune, Ellevar, Levian
Bay (and Crimson Isle, Everstar Grove): 3,718 creature ids spawned there use
49 model auto-attack spells (`creature_auto_attacks.json`), all plain Damage
rows. The client tables give creatures no other combat spells
(Creature2Action has no cast action; NexusForever has none either), so
creature abilities beyond the auto-attack need designed data (Wave B).

## Evidence

* **Spell4Effects.tbl / Spell4.tbl** through `tools/tbl_extractor` (never
  the misaligned wildstar-re json). New extracts: `Spell4Aura.json` (stack
  group and priority, stealth change, mechanic alternate, pet switch, group
  list, persistence prerequisites, ui flags; non-default rows only),
  `Spell4StackGroup.json` (stackCap, stackTypeEnum), `Spell4GroupList.json`.
  Scratch scripts used for the survey live outside the repo; the closure is
  reproducible with `EffectCoverage.class_kit/2`.
* **Decompiled client** (WildStar64.exe): the handler switch sends
  ServerSpellBuffsAdd to 0x1405a5a10 (re-applies an active spell's effects
  to a target), ServerSpellBuffsUpdate to 0x1405a5980 (finds the active
  spell by ServerUniqueId, its entry for the target unit, sets the stack
  count via 0x1407188d0), ServerSpellBuffRemove to 0x1405a5aa0 (drops the
  cast's entry for each listed unit: the buff icon goes),
  ServerSpellBuffRemoveSingle to an inline handler that decrements one
  stack (0x140717df0). Buffs themselves come from ServerSpellGo's per-target
  effect entries (TimeRemaining). The client registers the CCState enum
  (Lua `Unit.CodeEnumCCState`), `Spell.CodeEnumSpellClass` (BuffDispellable,
  DebuffDispellable, BuffNonDispelRightClickOk...) and the
  CCStateApplyRulesResult values Target_InterruptArmorReduced / Blocked; it
  has no proc trigger enum (procs are server-only).
* **NexusForever**: the SpellEffectType enum (150 types), its 16 handlers
  (none for anything here), the packet models (ServerSpellBuffsUpdate,
  ServerPetSpawned/Despawned, PetEntityModel, ClientCancelEffect), Stat 20
  Shield / 21 InterruptArmour, SpellClass values (36-39, 14), CCState values.
* **Lua UI docs** (`LuaDocData/data.xml`): Unit:GetBuffs, the
  CombatLogModifyInterruptArmor and CombatLogStealth events,
  `GetAbsorptionValue`, the InterruptArmor_* and Shield* unit properties.
* **UnitProperty2**: ShieldCapacityMax 41, ShieldMitigationMax 175,
  ShieldRegenPct 176 (0.25), ShieldTickTime 177 (500), ShieldRebootTime 178
  (2500), ThreatMultiplier 132, InterruptArmor_* 23/24/44/45/46.
* **NexusForever world database capture**: spawn stat 21 (interrupt armor)
  for 2,730 spawns.

## What's built

Code: `Spell.Auras` (container, stacking, selectors), `Spell.AuraEffects`
(lasting and aura-acting effects), `Spell.AuraPackets`, `Spell.Procs`,
`Spell.InterruptArmor`, `Spell.EffectCoverage` (outcome per row, telemetry,
kit closure and coverage), `Zone.PlayerAuras` (players' auras as the zone
keeps them), `Zone.Pets`, additions to `Spell.Caster` (periodic kinds,
Spell Surge alternates, threat, Transference, charges, interrupts),
`Spell.SupportEffects` (absorb buffs, ForcedMove kinds, HealShields,
ModifyAbilityCharges), `Spell.Prerequisite` (types 50, 64, 116, 243, 250),
`Zone.PlayerResources` (shields, out-of-combat decay), `Zone.Creatures`
(auras on the shared container, interrupt armor, pets, knockback),
`Zone.CreatureCombat` (taunt, stealth, pet AI). One aura container serves
players and creatures; zone/instance.ex keeps one-line hooks plus the aura
glue section.

* **Aura framework.** Lasting effects become auras with stacking from
  Spell4StackGroup; removal by SpellForceRemove (spell group, Spell4,
  Spell4Base), SpellDispel (Spell4Base.spellClass), CCStateBreak (CC mask),
  RemoveStealth, right-click cancel (ClientCancelEffect), persistence
  prerequisites (checked every tick), death (timed auras), GM clear.
  Packets: ServerEntityCCStateSet/Remove, ServerSpellBuffRemove (when a
  cast's last aura on a unit goes), ServerSpellBuffsUpdate (stacks).
  Effects whose durationTime is 0 and flags have 0x2 last until removed.
* **HoTs** (Heal with tickTime: Mending Probes), **periodic proxies**
  (Volatile Injection's Volatility gain, the Juggernaut stance; dataBits01
  each tick), **periodic vitals** (Energize's Actuators), periodic
  **HealShields**, as aura ticks in the zone's 250 ms creature tick,
  O(units holding auras).
* **Procs**: triggers 0 died, 12 dealt damage, 16 took damage, 44 left
  combat, 51 avoided, 217/218 stealth; chance, internal cooldown, charges.
  Analyze Weakness resets its cooldown when its target dies; Psychic
  Frenzy's hits give Psi Points; Healing Salve heals allies who are hit.
* **Interrupt armor**: creature base armor from spawn stat 21; aura armor
  (ModifyInterruptArmor: Phantasmal Armor's point, Shock Absorber); an
  interrupting CC uses a point and is blocked; Stat 21 to viewers; base
  armor back to full when the creature's CC ends. An interrupting CC that
  lands (or an instant Interrupt) cancels the unit's casts.
* **Stealth**: the Stalker's innate (Stealth On 38784 via 46073) makes a
  stealth aura; creatures neither aggro on nor target stealthed players;
  casting breaks stealth unless the spell's spellCastStealthChange is 2;
  Tactical Retreat drops threat (ThreatModification). Nano Skin's stealth
  procs fire on entering/leaving stealth.
* **Spell Surge**: the toggle is data-driven (Proxy to the buff 47439 when
  not surged, SpellForceRemove of group 615 when surged); under it, pressed
  abilities cast their spell4IdMechanicAlternateSpell, which costs the 25
  Spell Power (its innate cost); the buff persists while Spell Power is
  above 25 (prerequisite 36425).
* **Medic Power Charge**: 42569 stacks to 2 (group 1450, cap 2), shown with
  ServerSpellBuffsUpdate.
* **Absorb buff icon**: Absorption is listed in ServerSpellGo with its
  duration and kept as an aura that goes with the shield.
* **Shields**: players' shields from their shield item (ShieldCapacityMax),
  full on entry, hits take their ShieldMitigationMax share, regeneration
  after ShieldRebootTime, Stat 20; HealShields restores them.
* **Resource decay**: Kinetic Energy, Volatility and Psi Points drain out of
  combat (designed; the stance passive's -1200 Kinetic Energy, gated on not
  having the Stance Dancer AMP 59092, is a stance-switch dump, not a decay).
* **Knockback and pull**: ForcedMove kinds move the caster (forward,
  backward, to its target) or push/pull hostile creatures (SetPosition to
  viewers).
* **Threat**: damage threat times the effect's threatMultiplier and the
  caster's ThreatMultiplier property; ThreatModification drop; Taunt makes
  the creature attack the taunter.
* **Pets**: Artillerybot, Bruiserbot and Geist as Pet entities (type 24,
  PetEntityModel with the owner), ServerPetSpawned/Despawned; they follow
  their owner and attack its hostile target with their model's auto-attack;
  their damage counts as the owner's; the Geist lasts its 15 s.
* **Innate passives** (stance auras) are cast on every zone entry
  (config `:innate_passives`, off in unit tests).
* **Transference** (Nano Virus) heals its caster by the damage dealt;
  **ModifyAbilityCharges** refills charges.
* **Telemetry**: `[:bezgelor, :spell, :effect]` per row run (metadata type,
  outcome), `[:bezgelor, :spell, :effect, :unhandled]`,
  `[:bezgelor, :spell, :aura]` per aura landing, `[:bezgelor, :spell,
  :interrupt_armor]` per blocked CC, `[:bezgelor, :pets, :summon]`,
  `[:bezgelor, :portal, :clear_auras]`; counters in an ETS table
  (`EffectCoverage.stats/0`) for the portal. Logs: `[Auras]`, `[Stealth]`,
  `[InterruptArmor]`, `[Threat]`, `[Pets]`.

### Not done (and why)

* **Auras across relog / zone change**: not kept; passives come back on
  entry. (Since 2026-12-24 the persistent ones are, over both: Spell4
  propertyFlags 0x08000000, `BezgelorWorld.Spell.CarriedBuffs`.)
* **Castmethod Aura (10)** spells (Defense Grid, Unsteady Miasma's aura,
  Nullifier's field) cast like normal spells whose effects land once on the
  units in their telegraphs and last the spell's duration; a field that
  follows its caster and picks up units entering it later isn't modelled
  (the client's aura handling, 0x140718af0, wasn't followed up).
* **Duels** (merged meanwhile): aura effects follow `Zone.Duels` (no buffs
  from outsiders on a duellist; duel opponents are hostile to CC); class
  pets carry their owner for it.
* **Creature CC immunities** (Creature2.ccStateImmunitiesFlags) aren't
  extracted yet. (Creature shields, spawn stat 20: docs/research/2026-12-22-creature-shields.md.)
* **Dispel limits by caster/target hostility** follow the effect's target
  flags only.

## Design decisions

All are in `docs/design/designed-values.md`, section "Spells: auras and
effects" (and "Classes and resources" for decay):

1. Stack types 0/2 per caster, 1/3 across casters, 4/5 and group 2
   ungrouped; the newest cast carries the stack count.
2. Effect flag 0x2 = lasts until removed.
3. Periodic Proxy casts dataBits01 per tick.
4. Proc trigger and target readings (table above in `Spell.Procs`).
5. ForcedMove kinds.
6. Which CC states interrupt; interrupt armor recharge on CC end.
7. Taunt targeting; stealth visibility and break rules.
8. Spell Surge's mechanic = spell group 615; surged cooldowns separate.
9. Prerequisite types 50, 64, 116, 243, 250 by meaning.
10. Persistence checked per tick; death removes timed auras and pets.
11. Right-click cancel for spell classes 36 and 14.
12. Threat multipliers (NF deviation); ThreatModification drop only.
13. Absorb buff aura; player shields' regeneration reading.
14. Pet placement, AI distances, credit to owner, replacement, lifetime.
15. Volatile Injection's designed link (tooltip effect 204468).
16. Resource decay: 10% of max per second after 3 s out of combat
    (Warrior, Engineer, Esper).
17. Transference heal ratio (dataBits05) and ModifyAbilityCharges fields.
18. Instant CC (no duration) interrupts casts.
19. Until-removed effects of a spell with a duration last that duration.
20. Innate passives (stance auras) cast on every zone entry.

## Admin portal

Admin → Characters → a character → **Spells** tab (`characters.view`):
for an online character, its active auras (spell, effect, kind: CC,
periodic, proc trigger, stealth, absorb, interrupt armor; stacks; time
left or "until removed"; caster), interrupt armor, absorb, class
resources (vitals), pets and running cooldowns, read from its zone
(`BezgelorWorld.Portal.character_spell_state/1`). Below it, the effect
telemetry since start: rows run per effect type, handled / visual /
unhandled (`Portal.spell_effect_stats/0`). GM action **Clear auras**
(`characters.modify_spells`, new permission in the seeds, given to the
roles that can set levels) removes every aura and writes the audit log
entry `character.clear_auras`. Tests:
`apps/bezgelor_portal/test/bezgelor_portal_web/live/admin/character_spells_live_test.exs`.

## Open questions (need the client)

1. **Buff icons**: do lasting effects show as buffs/debuffs with the right
   time from ServerSpellGo alone, and do until-removed ones (TimeRemaining
   -1: Spell Surge's buff, stance passives) show without a timer?
2. **Stacks**: Medic Power Charge shows "2" after two charges
   (ServerSpellBuffsUpdate)? Does replacing the first cast's entry
   (ServerSpellBuffRemove of the old cast) flicker the icon?
3. **Absorb**: Phantasmal Armor's buff icon and the absorb bar; does the
   icon go when the shield is used up?
4. **Interrupt armor**: do the pips show on yetis with armor (spawn stat
   21) and drop with each interrupt; does Phantasmal Armor show one pip on
   you? Should creatures' armor recharge sooner (the client's 1000 ms
   recharge properties)?
5. **Stealth**: does the Stalker go translucent (the Stealth effect in
   ServerSpellGo), and come out of stealth when casting a non-stealth
   ability (Stagger, Punish)? Is damage meant to break it without the
   AMP? Does the client need a separate visibility message (none found in
   the message table)?
6. **Spell Surge**: do the action bar icons swap to the surged versions
   while the buff is on, and does the cooldown show on the ability after a
   surged cast (surged and normal versions keep separate cooldowns here)?
7. **Relog/teleport**: losing timed buffs on a zone change acceptable?
   Answered on 2026-12-24: no, a recording of the live game shows buffs kept over a
   change of world; which ones is read from Spell4 propertyFlags 0x08000000
   (docs/design/designed-values.md, "persistent spells").
8. **Pets**: does the Artillerybot appear (Pet entity type 24) with its
   frame (ServerPetSpawned), follow, and fire at your target? Does the
   Geist vanish after 15 s?
9. **Knockback**: do knocked-back creatures slide or snap (SetPosition with
   blend)?
10. **Shields**: does a character with a shield item show a shield bar
    that drops when hit and refills after ~2.5 s?
11. **Decay**: does Kinetic Energy drain at about 100 a second after 3 s out
    of combat, and is that close to live WildStar?

## Client test checklist

GM commands are open on the dev server. Stand near the Northern Wilds yetis
(`!teleport coordinates 4150 -724 -5383`). Each class: make a character (any
race; Tester is the Warrior), `!character level 15`, relog so the new
abilities are granted, put the abilities on the bar from the ability book.
Resources: `!character resource 6 1000` (Kinetic Energy / Volatility / Psi /
Actuators), `8 100` (Suit Power), `9 100` (Spell Power), `15 1000` (Focus).
The portal's Spells tab (Admin → Characters → the character) shows live
auras while you test.

1. **Warrior (Tester)**: on entering the world a stance passive buff shows.
   Kick a yeti: knockdown icon on it; a yeti with interrupt armor pips loses
   one instead. Leap (L4) jumps forward 20 m. Defense Grid (L10) and
   Emergency Reserves (L12): with a shield item equipped, the shield bar
   refills. Build Kinetic Energy with Relentless Strikes, leave combat: it
   drains from ~1.5 s after the last gain. Plasma Wall (L10), Atomic Spear (L12) cast.
2. **Engineer**: Artillerybot (L4) appears behind you with a pet frame,
   follows you, and shoots the yeti you target; Bruiserbot (L12) likewise;
   summoning Artillerybot again replaces the first. Volatile Injection (L5):
   a buff, +5 Volatility a second for 10 s. Urgent Withdrawal (L7) hops you
   back. Fill Volatility, leave combat: it drains.
3. **Esper**: Phantasmal Armor (L6): an absorb buff icon and one interrupt
   armor pip on you; the icon goes when the yeti breaks the shield. Geist
   (L7) appears and is gone 15 s later. Psychic Frenzy (L10): each hit adds
   a Psi Point. Fade Out (L12) clears roots/stuns on you and moves you back.
4. **Medic**: Discharge twice: a Power Charge buff with a stack count of 2.
   Mending Probes (L6) on yourself: health ticks up every 2 s for 12 s.
   Energize (innate): +Actuators over time (with the Power Cadence AMP).
   Restrictor (L12) and Urgency (L7) move you.
5. **Stalker**: the innate stealth button: you go stealthed; walk up to a
   yeti: it doesn't aggro. Cast Stagger: stealth breaks. Stealth again and
   cast Analyze Weakness (L4): you stay stealthed. Tactical Retreat (L14) in
   combat: you jump back, the yeti loses you. Analyze Weakness on a yeti,
   kill it: Analyze Weakness' cooldown resets. Nano Virus (L10) heals you
   as it damages.
6. **Spellslinger**: the innate Spell Surge: a buff, the bar shows surged
   icons; Quick Draw now costs 25 Spell Power (watch the bar); press Spell
   Surge again: the buff goes. Let Spell Power drop below 25: the buff goes
   by itself. Arcane Shock (L10) on a yeti with a buff removes it. Healing
   Salve (L10): when hit, you're healed. Void Slip (L12).
7. **Buff cancel**: right-click a buff of class "dispellable" (Volatile
   Injection's): it goes; a stance passive can't be cancelled.
8. Report any "Unhandled network message", disconnects, missing icons or
   wrong timers, and what the portal's Spells tab showed.
