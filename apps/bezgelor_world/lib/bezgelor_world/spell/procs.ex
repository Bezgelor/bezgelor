defmodule BezgelorWorld.Spell.Procs do
  @moduledoc """
  Proc auras (Spell4Effects type 14, `BezgelorWorld.Spell.AuraEffects`): when
  their trigger happens to the unit holding them, the aura's caster casts the
  proc's spell. Pure; the zone reports the triggers and runs the casts.

  A Proc row: dataBits00 the trigger, 01 the Spell4 cast, 02 the chance (a
  float, 1.0 = always), 03 the target, 04 a window (ms) and 05 how many times
  the proc may fire in it, 06 a condition on the proc's target, 07 and 08 the
  spells that set it off (below), 09 a condition on the holder.

  ## How often (dataBits04, dataBits05)

  The client's tooltips print the two together: "This can only occur
  $(eff=91364.data05rawint) times every $(eff=91364.data04ms)s" (Victory),
  "Can occur $(eff=129693.data05rawInt) times every
  $(eff=129693.data04timeMS)s"; 334 more print dataBits04 alone as "Can only
  occur every Ns", on rows whose dataBits05 is mostly 1. So a proc fires at
  most dataBits05 times (at least once) in a window of dataBits04 ms that
  opens at its first firing, and it is never used up: no row has a dataBits05
  of 0, and the 1,363 lasting rows with 1 include the class passives and AMPs,
  whose tooltips say "Landing a hit grants ..." with no end. dataBits04
  0xFFFFFFFF (1,139 rows) is no window and no limit: "Whenever you kill an
  enemy, you gain ..." (7625), Sprint's Daze on damage (1316).

  ## Conditions (dataBits06, dataBits09)

  Both are Prerequisite rows (`Spell.Prerequisite`): dataBits06 is tested on
  the proc's target (dataBits03 below), dataBits09 on the holder, each with
  the event's other unit as the other side. The AMP tooltips sort them: on the
  target "against a foe below 20% health" (Bloodlust, 44179 health < 20),
  "Snared Foes" (No Remorse, 14859), "Taking damage from a player" (Debilitative
  Armor, 1050, its target the attacker), "beyond 15m" (True Sight, 36893); on
  the holder "Dropping below 30% health" (Cornered, 24618), "While above 70%
  health" (Figment, 30052), "while Sprinting" (Strike Me Once..., 24723:
  under Sprint 1316), "while in Nano Skin: Evasive" (Empowered Attack Mastery,
  24545). A condition whose type the server has no rule for is not met
  (`Prerequisite.met?/2`), so such a proc does not fire.

  No client or NexusForever source names the triggers (the client never sees
  them; NexusForever has no proc code), so the ones the level 1-15 kits use
  are read from how the tables use them (2,637 + 851 rows):

  | Trigger | Meaning | Evidence |
  |---|---|---|
  | 0 | the holder died | Analyze Weakness' debuff resets its cooldown "if the target dies" (60738 -> 60139) |
  | 4 | the holder finished casting a spell, once a cast whatever its pulses (read for row 210374 only, `@cast_any_rows`) | its 37 rows name the spell groups they count (dataBits07 2): the Esper's Premonition adds a Focus point on casting its builders and finishers (groups 235-238), and the Medic's On Start casts "Annihilation - T4 CDR/T8 Proc" on casting the spells of group 509, the tooltip's "casting other abilities" (GitHub #2588) |
  | 12 | the holder dealt damage | Psychic Frenzy's "Focus Add" (36163 -> +1 Psi per blade that hits), Eradication ExoSuit's damage proc |
  | 16 | the holder took damage | "On Get Damaged Any ..." rows; Stealth On cancels stealth (38784 -> 72838); Healing Salve heals |
  | 20 | the holder landed a heal (on itself or another unit; a tick of a heal over time too) | the item specials named "On Heal Other ..." (8798-8845, their spells cast at the healed unit, target 4); the AMPs' tooltips: "When healing, you have a chance to summon a Companion" (Companion), "Landing a direct heal grants Savior to the target" (Savior, target 12), "Landing a heal grants ..." (Scalpel! Forceps!), "Your heals have a chance to grant a Defense" (Hard to Hit); "direct" ones name group 248 (Emission, Triage, Runic Healing; not Mending Probes' heal over time) |
  | 76 | the holder received a spell (fired for Affinity only) | the cast's own row on the ally (85628, 500 ms) names group 600, whose spell 79079 the cast puts on that ally 250 ms later, and casts "Affinity - Proc - Target to Caster" (79078) |
  | 26 | the holder was hit (fired for Sigil of Recovery's marks only) | the tooltip: "Allies that attack that target will be healed" (767145); its rows cast the heal at the attacker (target 12) while the attacker is not under it (Prerequisite 44231 and one per rank) |
  | 44 | the holder left combat | "On Exit Combat: Stealth - Cooldown" (63366) |
  | 57 | the holder entered combat (`Zone.Instance` `update_players_in_combat/1`) | the item special "Ardor - Chance on entering combat to gain a buff to AP" (22826 -> 22827); the AMPs' tooltips: "Upon entering combat, and every ?s thereafter while in combat, grant an Empower" (Locked and Loaded), "Restores 100% health every ?s while in combat" (Regenerator), "While remaining in combat for ?s you restore 20 focus ..." (Attrition), "While in combat and Spell Surge is inactive, restore an additional 3 Spell Power every ?s" (Readiness); each AMP's spell lasts while its holder is in combat (Prerequisite 903, type 28). Only the seven AMPs listen (`@combat_amps`); Ardor, the Shield Modulator item specials and an unnamed test row stay off |
  | 146 | the holder took a critical hit (a direct hit, `Spell.Caster`; the other unit is the attacker) | the item specials "Restore Hope" and "Head Strong", the rune specials "Bulwark" and "Shrug it off"; the AMPs' tooltips: "Taking damage from a Critical Hit, you have a 25% chance to restore 100% health" (Bounce Back), "Taking critical damage grants you a 100% absorb for 5s" (Survival Instincts), "While above ? Volatility, taking critical damage causes you to deal technology damage to ? foes" (Blast Back), "Taking a Critical Hit grants a 20% chance to create a Health Probe" (Health Probes), "Taking a Critical Hit reduces the cooldown of Barrier, Flash, Urgency, and Calm" (Defense Mechanism). Only the six AMPs listen (`@took_crit_amps`); the item and rune specials, item sets and deprecated rows stay off |
  | 52 | the holder's attack was deflected (a direct hit the other unit avoided, `Zone.Instance`; the other unit is the one that deflected) | the AMPs' tooltips: "When your attack is Deflected gain an Empower. If your attack is Deflected while under Riposte you will gain 10 Suit Power" (Riposte, two rows: the Empower 61031 and, under it, "Riposte Regen" 79258), "Whenever a Finisher is Deflected, gain 3 Psi Points" (Refund, group 252), "Atomize also becomes usable when a foe Deflects one of your attacks" (Weakness into Strength, the Atomize Fluff 54913). Only these three AMPs listen (`@deflected_amps`); the shared Engineer row 137156 (no tooltip), the Warrior item sets, adventure copies and deprecated rows stay off |
  | 27 | the holder's spell landed: a hit (`Zone.Instance`, the Esper's Psi Charge stack too) or, for the AMPs that name heals, a direct heal or shield heal (`Spell.SupportEffects`, `:heal_landed`; not a tick of a heal over time), or, for Dematerialize's fourth tier, its purge that took a buff (`:purge_landed`). The other unit is the one hit, healed or purged | the AMPs' tooltips: "Landing an Assault Finisher grants an Empower" (Follow Through), "Landing a Finisher grants an Empower" (Inspirational Charge), "Landing a hit with an Assault Finisher ..." (Duelist), "Landing a hit will deal an additional 100% damage ..." (Shrapnel Rounds), "Healing an ally with a Builder grants ? stack of Build Up to the ally" (Build Up), "your Support Finishers generate 40 Focus" (Focus Mastery), "Landing a direct Shield Heal grants a Defense to the target" (Invigorating Shields), "Landing a direct Shield heal on an ally with shields below ? restores ..." (Reboot), "your direct Shield heals grant an immunity to Overload" (Hypercharge), "Upon detonating Devastator Probes or Mending Probes, reset the respective ability's cooldown" (Renewable Probes); the tier's, "Purging a buff builds 1 Actuator" (79746). Only these AMPs, that proc and the Psi Charge row listen (`@landed_amps`, `@heal_landed_amps`, `@purge_landed_procs`); the item specials and rune sets stay off |
  | 51 | the holder avoided (deflected) an attack | Nano Skin: Evasive's "Deflect Addition" (87860) |
  | 145 | the holder landed a critical hit or heal | the item specials that act "on critical" (Probing Strike, Pyropulse, Staggering, Vampirism; their tooltips count critical heals); the Warrior's "On Start" 46707 gives Breaching Strikes' Fluff 54378, which its cast needs. Direct hits and heals, with a separate periodic listener for The Power! (row 208461, Telekinetic Storm group 607) |
  | 49 | the holder landed a critical hit (`Zone.Instance`; a critical tick of a damage over time is `:periodic_crit_landed`) | the Esper rows already open (41579, 61006); the AMPs' tooltips: "Landing a direct Critical Hit grants an Empower" (Overwhelming Presence), "Critical Hits deal 100% damage every ?s for 8s" (Fatal Wounds), "Your Critical Hits deal 100% physical damage to foes below ? health" (Devastate), "Landing a Critical Hit has a 100% chance to grant a Swiftness" (Keep Up). Their rows name direct hits (group 333), so they listen to direct critical hits only (`@crit_landed_amps`) |
  | 147 | the holder landed a critical direct heal (`Spell.SupportEffects`, `:heal_crit`; not a tick of a heal over time) | the AMPs' tooltips: "When you critically heal an ally they gain a 100% Absorption Shield" (Spectral Shield), "Landing a Critical Heal generates 6 Spell Power" (Burst Power), "Landing a direct Critical Heal grants a 100% absorb for 5s" (Hyper Shield); their rows name heals (group 248). Only these three AMPs listen (`@heal_crit_amps`); the item specials (Probing Strike, Pyropulse, Rage, Pile On), item sets and old rank rows on it stay off |
  | 236 | the holder's cast was interrupted by another unit (its interrupt or interrupting crowd control stopped a cast under way, `Zone.Instance`) | the internal names: "OnInterrupt Proc" (Tugga), "Interrupt Proc" (Augmentors); the AMPs' tooltips: "When your casting is interrupted your active cooldowns are reduced" (Concerted Effort), "When your spells are interrupted gain ? Interrupt Armor" (Payback). Only these two AMPs listen (`@cast_interrupted_amps`; Payback's rows need prerequisite 17704, type 191: the holder casts nothing); the boss and trash rows stay off |
  | 206 / 156 | the holder interrupted a foe (its interrupt or crowd control stopped the foe's cast) / the holder's stun (CC state 0) landed on a foe (`Zone.Instance`) | Shock & Awe's tooltip: "Interrupting or Stunning a foe grants you an Empower for 5s", one row on each trigger (156 names the Spellslinger's spells, group 365). Tier 8 Incapacitate's: "If foes are casting, apply a Blind" (508511), the Esper's On Start row 194025 on 206, for a foe under that tier's Subdue. Only these listen (`@interrupted_foe_amps`, `@stunned_foe_amps`); the old Medic row on 156 stays off |
  | 249 | an attack on the holder glanced (target 12: the attacker) | the tooltips: Feedback and Atomic Spear are "Usable after Glancing an attack" (369389, 231502; lit by the On Start rows), Plasma Wall's "Glancing an attack deals ... damage to the attacker" (311216). Direct hits only. `config :bezgelor_world, :glance_procs, false` fires none |
  | 105 | the holder paid a cast's innate cost (fired with the cast, `Zone.Instance`; the two verified rows only) | the Stalker AMPs that act on spending Suit Power: Battle Mastery (60842, row 147518), "Dropping below 30% Suit Power grants an Empower", and 59416 (row 148208), "Dropping below 25% Suit Power grants a chance to regenerate Suit Power"; their conditions read the Suit Power left (Prerequisite type 71). The other rows (Spell Surge's "consume" listeners) are deprecated |
  | 182 | the holder landed a Taunt or an Intimidate on a creature (fired for the Engineer's two AMPs) | their tooltips: "Landing a Taunt or Intimidate grants you a ... absorb" (43189), "Landing a Taunt or Intimidate applies a Blunder" (Dirty Tricks, 57446) |
  | 252 | the holder took a Multi-Hit (target 12: the attacker) | one row, 210907 on Critical Priority's mark 79899 (the Medic AMP 718, on the foe its damage hits): it casts the Empower 79900 at the attacker, the Medic or a party member by its tooltip (GitHub #2911; `fire/6`, `:owner_group?`), who must not have the Empower's 1 s Fluff 221103 (prerequisite 39937) |
  | 217 / 218 | the holder entered / left stealth | Nano Skin stances' "Stealth Buff" / "Remove Stealth Buff" |
  | 87 | a vital of the holder changed (fired for a VitalModifier's change, `Zone.Instance`) | the 31 rows read a resource in their condition: Augmented Blade's and Power Link's "Spell Remove" when Kinetic Energy is below 250 (Prerequisite 37374, GitHub #2142), Kinetic Fury's, Kinetic Buffer's and Full Defense's buffs and removals at 500 and 750 Kinetic Energy, the Medic's Emission cost by Actuators, the Engineer item sets' buff at 25 Volatility, the Engineer AMPs "While between ? and ? Volatility ..." (Cruisin' for a Bruisin', Extra Hurtin', Razor's Edge, Volatility Rising: 30 to 70 Volatility, `@volatility_rows`) and Volatile Injection's Empower from tier 4 (the same rows) |
  | 6 | the holder cast a spell, once a cast whatever its phases (the Warrior's On Start only) | the Warrior's On Start 46707 row 230417 names group 730 (Menacing Strike) and casts "Rive - Reduce Cooldown" (88014, a ModifySpellCooldown on Rive and a 5 s buff), which Rive's tooltip describes: "Menacing Strike has a 30% chance of reseting the cooldown of Rive". The other two rows (Readiness' 8529, a Stalker rune set's 228275) are left unread |
  | 10 | the holder's cast executed (`Zone.Instance`; the source is the spell cast): with each pulse or phase for Mental Overflow, Neutralize's debuff and the Warrior's On Start (`:spell_cast`), once a cast for the class AMPs, which count uses of an ability (`:ability_used`), and when it reached a foe for Flame Burst's fourth tier (`:cast_landed`) | Mental Overflow (41594); Shield Burst's marker 54379 on casting Bolstering Strike or Emergency Reserves (46707, group 568); "Landing a magic attack reduces Flame Burst's cooldown by 0.5s" (59598, group 474); the class AMPs "Using a Spell Surged ability grants ..." (group 488), Clarity "Using an ability ...", Holy Roller "Using a Support Ability ...", Speed of the Void "Using Gate, Spatial Shift, Void Slip, or Phase Shift ...", Surgical "Every second cast of Gamma Rays and Triage ..." (`@cast_amps`) |
  | 124 | the holder dashed (a dash the zone accepted, `Zone.Instance`) | every one of the 61 rows' tooltips: "Dashing grants a Swiftness" (Speed Burst), "Dashing restores a Dash Token" (Can't Stop This), "whenever you Dash" (the Hustle, Moving Target and Dasher item specials). Tactician's row on it (227048) stays off: its tooltip is about standing still |
  | 1 | the holder killed a foe (its damage killed a creature, `Zone.Instance`; not a gathering node) | the internal names: "Momentum - On kill, regain energy", the "On Kill ... AoE" item specials (8749-8756); the AMPs' tooltips: "Killing a foe restores 100% health" (Killing Spree), "Killing a foe reduces active cooldowns ... and restores 6 Spell Power" (Killer), "Killing a foe restores 100% health every ?s" (Keep on Truckin'), "Killing a foe builds 1 Actuator" (Victory Spark). Only these four AMPs listen (`@kill_amps`); the item specials, path and soldier bonuses, old item talents and test rows on it stay off |
  | 153 | the holder performed a CC Break (`Zone.Instance` `cast_procs/3`: its cast of a spell in group 623, whether or not a CC was on it, or the dive that ends a knockdown, 28770 to 28773) | retail logs of Quick Dodge (60728): it came in the same millisecond as Calm on Medics with a CC and on Medics with none, and as a Knockdown ended without Calm; group 623 holds exactly the class CC breaks: Unstoppable Force, Leap, Fade Out, Shockwave, Calm, Shatter Impairment, Urgent Withdrawal, Void Slip, Purify, Stim Drone, Tactical Retreat (each with a CCStateBreak row); the AMPs' tooltips: "Performing a CC Break restores 100% health" (Bust Out), "... restores 100% shield and ? Dash Token" (Quick Dodge), "... grants a Dash Token" (Breakaway), "... grants a Swiftness for 5s" (Bust and Move). Only these four AMPs listen (`@cc_break_amps`); the old Spellslinger tier row and the Warrior's PvP Rebuke rows stay off |
  | 41 / 46 | crowd control from another unit landed on / left the holder (`Zone.Instance`: a player's aura with a CC state that interrupts, `Spell.InterruptArmor`; the other unit is its caster). Designed: which states count is not in any table | the generic "[Generic] OnCC Restore IA" (70278, restores interrupt armor), Super Smash's "Check CC Proc"; the AMPs' tooltips: "When you are CC'd you gain a Defense" (Iron Reflexes), "Being CC'd grants an Absorption Effect" (Molasses), "When hit by a CC, gain 1 Interrupt Armor ..." (Iron Man), "Getting hit by a CC grants 100% Absorb" (Spell Armor); on 46: "When CC ends restore 1 Shield every ?s for 3s" (Turn the Tables). Only these AMPs listen (`@crowd_controlled_amps`, `@crowd_control_ended_amps`); boss and trash rows stay off |
  | 159 / 197 | a Root (CC state 2) / a Snare (21) from another unit landed on the holder (`Zone.Instance`) | the AMPs' tooltips: "When affected by a Root ..." (Keep it Moving, its only row on 159), "While Snared gain an Empower" (No Pain, No Pain, holder condition 14859: snared), "When Snared you gain a Swiftness" (Strong-Legged). Only these AMPs listen (`@rooted_amps`, `@snared_amps`); the Engineer's "Blocks MS while under snare" (72642), the crafted leg specials and old Medic rows stay off |
  | 154 | the holder's shield changed (a hit on it, a shield heal, its regeneration; `Zone.Instance`) | the rows read the shield in their conditions: Fortify's buffs "While Shields are active" (prerequisite 7216, Vital Shield), Energy Banks' heal and Boost's Empower "While above ? shields" (14946 and 37078, at least 50% of the shield), the rune sets' and shield specials' rows. Only the three class AMPs listen (`@shield_amps`); Tech Shield (shared, its buff deprecated), the item specials and rune sets stay off |
  | 40 | the holder's health changed (a hit on it, a heal, its regeneration; `Zone.Instance`) | every one of the 11 class AMP rows on it reads the holder's health in its conditions (Prerequisite type 40, health percent; Energy Pulse's type 71 on vital 1), and the AMPs' tooltips name a health threshold: "While above ? Health, gain Empower" (Superiority, 28628: at least 70%), "When dropping below ? health you gain a Defense" (Stand Strong, 2287: at most 35%), "While below ? health gain an Empower" (Stay With Me, 30942 and 30943 put the buff on at 30% and take it off above), "Grants a Swiftness for 8s when below ? health" (Danger Danger, 9307), "While below ? health gain a Defense and Stalwart" (Hardened Resolve), "When dropping below ? health deal ... damage every ?s" (Energy Pulse), "While above ? health gain ..." (Brutality Mastery, That's All You Got?). Savior's aura on the unit healed (80485, row 213211) reads the same threshold (9307) and casts its heal over time 56696. Only these nine AMPs and Savior's aura listen (`@health_amps`); the class resurrections' rows (target 2, Spell4 39329), old tier and milestone rows, item specials and rune specials stay off. A proc on it casts no buff its own persistence would take off at once (`persists?/4`) |
  | 23 | the holder put a lasting effect on a unit (its cast's aura landed on a player, itself included; `Zone.Instance`; the source is the aura's spell) | the item special "On Buff Other Decrease Threat" (8986); Flame Armor's and Frost Armor's rows name the Spellslinger's absorbs (groups 592 Runes of Protection, 593 Astral Infusion, 594 Healing Torrent's absorb, 598 Hyper Shield) and put a proc aura on the unit they landed on (target 12), which lasts while that unit has one of those absorbs from the Spellslinger (persistence 36838: Prerequisite 130 on the four groups). The AMPs' tooltips: "When you or your allies under your absorb take direct damage ..." (Flame Armor, Frost Armor). Only these two AMPs listen (`@buff_amps`); the item special and the Prevention and Clean Coat rune sets stay off |
  | 130 / 131 | the holder's absorb took a hit and held / was destroyed (`Zone.Instance`, a player's absorb pool; the source is the hit's spell, the other unit the attacker) | the AMPs' tooltips on 131: "When your absorb is destroyed, gain a Defense for 8s" (Defense Protocol), "... gain a Beacon for 8s" (Helpin' Hand); the bosses' absorbs: Hut-Hut's "Absorb Shield" stuns its holder on 131 ("Going All The Way"), Morthun's Shieldbreaker Burst its "Stunned Visual", the miniboss Canimid's Terra Form throws Stone Shrapnel at the attacker on 130 and is removed on 131. Flame Armor's and Frost Armor's proc auras (78867, 79151) carry both, each naming group 333 (direct hits) and casting at the attacker (target 12). Only these four listen (`@absorb_amps`); creatures' absorbs, the rune sets and specials stay off |
  | 229 / 230 / 231 | the holder's direct hit dealt physical / technology / magic damage (`Zone.Instance`; the hit's damage type, `Spell.Caster` puts it on the source; ticks of damage over time do not count) | the internal names: "Deadly Chain - Phys Proc" on 229, "Deadly Chain - Magic Proc" on 231, Amorphous Barrier's buffs below; the AMPs' tooltips: "Landing a Hit with a physical attack grants an Empower" (Keep up the Pace, 229 only), "Dealing direct physical or technology damage grants an Empower based on damage type" (Exploit Weakness, 229 and 230), "Landing a physical or magical attack grants 1 stack of Empower based on damage type" (Deadly Chain, 229 and 231). Each AMP row names group 333 (direct hits). Shock Pulse's "CDR Proc" (69487, `@shock_pulse_cdr`) names the hits that shorten its cooldown: Thresher's (229, row 228626, group 491) cast "Thresher CDR" (70466, -2.5 s), Particle Ejector's (230, row 174297, group 492) "Particle Ejector CDR" (70465, -0.5 s). Only these three AMPs (`@damage_type_amps`) and it listen; a deprecated Spellslinger row stays off |
  | 232 / 233 / 234 | the holder took physical / technology / magic damage (`Zone.Instance`, as above; ticks count) | Amorphous Barrier's three rows cast "Phys Buff" (60726) on 232, "Tech Buff" (60882) on 233, "Magic Buff" (60881) on 234; its tooltip: "Taking damage grants a Defense against that damage type for 5s"; Anti-Magic Armor (234 only, group 333, target 12: the attacker): "Taking magic damage grants a 30% chance to apply Snare to your attacker". They are the only rows on these triggers |
  | 21 | the holder took a heal (a heal or a tick of one landed on it, `Zone.Instance`; the other unit is the healer) | the internal names: "OnHeal Proc" (critter 73106), "Received Healing Check" (Combat Training 80494); the AMP's tooltip: "On Taking a Heal grants a Defense for 5s" (Boosted Armor, its row names heals, group 248); Affinity's: "When one affected ally receives a direct heal, restore ... health to the other ally" (316675), its rows on both allies name group 248. Ripsaw's Tier 8 Wound (80247, row 212306) strikes the healer once per Wounded foe every 3 s; Field Probes' 79299 and 79300 strike the foe healed (target 10, the holder), for direct heals (group 248), every 500 ms |
  | 50 | the holder took a critical direct hit (fired with 146, `Zone.Instance`) | "Taking critical damage restores ? Dash Token" (Reflexive Actions, direct hits: group 333). Only it listens (`@took_critical_damage_amps`); a deprecated Spellslinger row and a Stalker milestone stay off |
  | 115 | a hit took the holder's last shield (`Zone.Instance`, a player's shield going from above 0 to 0; the other unit is the attacker) | the internal names: "Stalker - Explosive Shields - Milestone", the item specials "Resurgence" and "Counterlash"; the AMP's tooltip: "When your shields become depleted, you apply a ... Snare to ? foes within ?m" (Feedback); the item specials of imbuements Volatile Discharge and Protective Discharge, "When your shields are destroyed ..." (82323, 82325); the Defense Invigorating Shields gives, "When your Shields are depleted, restore ... health" (83298). Only these four listen (`@shield_depleted_amps`) |
  | 103 | the holder spent its class resource (fired for a paid Actuator cost and for the Actuators Recharge takes, `Zone.Instance`; the source is that spell) | the internal names: Esper "Concentration", Spellslinger "Surge Engine", Engineer "Primal Conduit" and "Disequilibrium" milestones (all deprecated or old); the AMP's tooltip: "Consuming an Actuator grants an Empower" (Core Damage); Running on Empty's "While at 0 Actuators ..." (its row's holder condition 38658: Resource1 at most 0) starts when the last Actuator is spent. Only these two AMPs listen (`@actuators_consumed_amps`) |
  | 150 / 152 | the holder's Focus changed / went down (`Zone.Instance`: a paid cost, a spell's change, regeneration) | every row on them reads Focus (vital 15) in its conditions: the rune specials "Life Force" (150, Focus at least / below 30%) and "Reserve Capacitor" (150, below 30%), the crafted item specials on 152 (Focus between 70-75%, 45-50%, 20-25%: a drop through the band), the Medic and Spellslinger Insight rows (152, Focus below 100%); the AMPs' tooltips: "While at or above ? Focus gain 5% Intensity. While below ? Focus gain 0.1% Focus Recovery" (Fury: two rows on 150, Focus at least / below 50%, each buff lasting while its caster persistence holds), "When your Focus drops below ?, generate 150 Focus every ?s for 8s. Can only occur every 120s" (Desperation, 152: Focus below 15% and not under its 120 s cooldown 61168). Only the two AMPs listen (`@focus_changed_amps`, `@focus_spent_amps`); a Fury buff already on or one its own persistence would take off at once is not cast again (as on trigger 40) |
  | 95 | the holder's Resource1 went up through a spell (`Zone.Instance`): the Esper's Psi Points, the Warrior's Kinetic Energy | the AMPs' tooltips: "Building Kinetic Energy grants you an Empower and a Defense for 5s" (Kinetic Amplifier, its row's 1 s window being the "Can only occur every" of the tooltip), True Sight (Esper). Only these two AMPs listen |
  | 29 | the holder gained an aura (`Zone.Instance`, any caster; the source is the aura's spell) | Void Stone's tooltip: "Entering the Void or casting Gather Focus conjures a Void Stone" (row 138494, filter group 739: exactly the Void Slip and Gather Focus buffs of Spell4Aura); the old Esper Bulwark milestone names Phantasmal Armor's group 244. Only Void Stone listens (`@aura_gained_amps`); the Esper rune set and the deprecated milestone stay off |
  | 69 | a spell's aura on the holder ended, however it ended (`Zone.Instance`; the source is the aura's spell) | Readiness' row 136274 names Spell Surge's buff (Spell4 47439), holds in combat (condition 903) and casts the same 57139 as its trigger-57 row: "While in combat and Spell Surge is inactive, restore an additional 3 Spell Power every ?s"; That's All You Got?'s Defense (41141) names the AMP's own spell (base 25342) and casts "Remove Buff" (42314), Grapple's "T8 Proc" (74553) names Grapple (49514) and casts "T8 Snare". Only Readiness listens (`@aura_ended_amps`); those two, the rune sets, the Levian Bay copy and the deprecated rows stay off |
  | 2 | the holder (or its pet) killed a player (`Zone.Instance`; a duel's defeat is none) | the AMPs' tooltips: "Killing a player grants an Empower" (Antigen Isolation), "Killing an enemy player restores 10 Spell Power" (Headhunter); the PvP item set "BEAX" and the crafted shoulder specials. Only the two AMPs listen (`@killed_player_amps`) |
  | 11 / 214 | the holder moved / stood still again (fired for the Esper's Tactician and the procs that remove a server-shown action bar, 31317, only; `Spell.EsperProcs`) | Tactician (57745): trigger 11 force-removes its buff "while standing still" (text 500957), trigger 214 casts the "Standing still for 1s" proxy again (text 500944); "Remove if moving" rows (31317) carry trigger 11 |

  Target (dataBits03, designed): 4 and 12 are the other unit of the event (the
  enemy damaged: Psychic Frenzy's spell is "Single Target Enemy", Eradication's
  damage proc hits it; 12 on AMPs: Cheap Shot's and Bloodlust's damage on the
  foe hit, Debilitative Armor's "apply an Expose to your attacker" on a hit
  taken); anything else is the holder (Healing Salve's heal on the damaged
  ally, Stealth's cancel on the Stalker, the AMPs' buffs on 9, 1 and 2).

  20 is 4 with the 16 that 17 and 18 have below: the holder casts at the other unit (derived: the rows with it
  are bleeds, burns and bursts on the unit that was hit). It is read for Engulfed only (52876, Datascape's
  Pyrobane), whose row's condition names the unit it is for, the Ice Tomb 64790; the other 40 rows with a 20
  still act on the holder.

  Affinity's rows tell the aura's caster from its holder, which are two players: 9 and 17 are
  the aura's caster, 10 and 18 the holder, and with 17 and 18 the holder casts, not the aura's
  caster. "Caster to Target" (79079, on the ally) heals 9 and takes a stack off 10; "Target to
  Caster" (79078, on the Spellslinger, cast by the ally through 85628's 17) heals 17 and takes
  one off 18. So the Spellslinger casts both heals. Every other spell's rows, on the same triggers
  too, keep the reading above.

  Affinity's carriers (79078, 79079) have no end, and no row casts the spells that take them off
  (79103, 79147). They act only while both players hold a stack of that Spellslinger's, the
  condition the client's rows put on the heal (Prerequisite 36977). A Spellslinger linked to two
  allies answers a heal on itself with the link made last: one heal, one stack, one ally.

  ## The spells that set a proc off (dataBits07, dataBits08)

  A proc may name the spells whose hit sets it off: dataBits07 a selector and
  dataBits08 an id, read as ModifySpellCooldown reads its dataBits00 and 01
  (`Spell.CooldownModifier.matches?/3`, from the client's code): 0 a Spell4Base,
  1 a Spell4, 2 a spell group (Spell4GroupList). Of the 3,498 Proc rows, 1,344
  name a group, 73 a Spell4 and 39 a Spell4Base. Selector 0 with id 0 takes
  any spell (2,019 rows). The 17 rows with selector 1 and id 0 match no
  spell. The reading fits the names: the 39 nonzero ids of selector 0 are
  Spell4Base rows (Arcane Missiles, Mending Probes, Collider), the ids of
  selector 1 Spell4 rows ("Gate - Action Bar"), and the groups match the AMP
  tooltips: Trigger Fingers' "Landing a hit with Quick Draw or Rapid Fire" names
  group 558 (Rapid Fire's and Quick Draw's damage spells), Frost Snap's "your
  Flash Freeze or Chill" group 451, Laceration's "Your sword attacks" group 300
  (Relentless Strikes and the Warrior's other builders), Crippling Blows' "a
  Consumer" group 327, The Humanity's "a Finisher" group 236. Group 333 (4,881
  spells: the class abilities' and creatures' direct attacks, not the procs' own
  damage spells) is the "direct hit" of Cheap Shot and Bloodlust; a tooltip says
  so outright: "When you take direct damage" (129693, group 333).

  Selector 2 with id 0 names no group (6 rows). Only Warrior Fury (141744)
  takes any spell here. Text 532091 and the matching trigger on Indomitable
  (141806, selector 0) support that reading. The five item rows still match
  no spell because Spell4GroupList contains no group 0.

  The spell of a hit is the Spell4 whose effect landed and the cast that started
  its chain (`:root_spell4_id`, the ability a proxy came from); either matching
  is enough. An event that names no spell (death, stealth, combat's end) sets
  off only procs that name none.

  ## Procs do not set off procs (designed)

  A hit from a spell one of the attacker's own procs cast (the proc's spell, or
  a spell it proxies) sets off no procs, the attacker's or the victim's. No
  source says how the retail server bounded proc chains; without a bound, a
  damage proc that names no spells (Entrapment's 79864) or whose group holds
  its own damage (Precision's 70985, group 463) would set itself off at once,
  and two damage procs could set each other off. The other 11 damage procs AMPs
  carry on triggers 12 and 145 name spells that leave their own damage out.
  """

  alias BezgelorWorld.Spell.{Auras, CooldownModifier}

  @death 0
  @dealt_damage 12
  @took_damage 16
  @dealt_heal 20
  @spell_received 76
  @hit_taken 26
  @left_combat 44
  @avoided 51
  @vital_changed 87
  @dealt_crit 145
  @dealt_multi_hit 251
  @took_multi_hit 252
  @glanced 249
  @dealt_multi_heal 253
  @entered_stealth 217
  @left_stealth 218
  @spell_landed 27
  @spell_cast 10
  @cast_any 4
  @spell_used 6
  @crit_landed 49
  @resource_gained 95
  @taunt_landed 182
  @moved 11
  @remove_action_bar 31_317
  @stopped 214
  @cost_paid 105
  @dashed 124
  @killed_foe 1
  @cc_break 153
  @crowd_controlled 41
  @crowd_control_ended 46
  @rooted 159
  @snared 197
  @shield_changed 154
  @health_changed 40
  @buffed 23
  @absorb_hit 130
  @absorb_broken 131
  @entered_combat 57
  @took_crit 146
  @attack_deflected 52
  @heal_crit 147
  @cast_interrupted 236
  @interrupted_foe 206
  @stunned_foe 156
  @dealt_physical 229
  @dealt_tech 230
  @dealt_magic 231
  @took_physical 232
  @took_tech 233
  @took_magic 234
  @took_heal 21
  @took_critical_damage 50
  @shield_depleted 115
  @actuators_consumed 103
  @killed_player 2
  @focus_changed 150
  @focus_spent 152
  @aura_gained 29
  @aura_ended 69

  # Esper events (Spell.EsperProcs) are limited to the named proc spells.
  # The paid Actuator event reuses trigger 10 but has its own exact-row gate.
  # Renewable Probes (the Medic AMP's 58910) takes trigger 27 too: its rows name the probes' detonations.
  # So does the Medic's On Start (52081): its one trigger-27 row, 210174, is Collider's eighth tier
  # (GitHub #2588). On a hit of the Medic's abilities (group 82, Gamma Rays and Quantum Cascade among them)
  # on a foe holding Collider's Ionized stacks (target condition 37342), it casts "Collider - T8 - Ionized
  # - Stacks/Damage" (69440: 25% to 100% of Assault Power by the stack count, then the stacks' removal)
  # at that foe, while Collider is at that tier (holder condition 31689).
  # Neutralize's cost debuff (the Stalker's 58664) listens for Punish's cast (its tier 4, row 218741).
  # Two more ability tiers listen for a cast (GitHub #2911), each with one trigger-10 row: Shield
  # Burst's eighth (the Warrior's On Start 46707, row 128641: Bolstering Strike's shield restore or
  # Emergency Reserves, group 568, gives the 3 s marker 54379 that its shield restore asks for) and Flame
  # Burst's fourth (59598, row 142941: a magic attack, group 474, that lands takes 0.5 s off its
  # cooldown), which has its own event (`@landed_cast_rows`).
  # Trigger 26 is read for Sigil of Recovery's marks only: every rank of base 63058 and of its Spell
  # Surge form 63212.
  # Trigger 10 (the holder's cast executed) is open to the class AMPs whose tooltip names using an
  # ability, each row naming its spell group (`@cast_amps`); the other 187 rows on it (rune and item
  # sets, artifact specials, path action bars, deprecated milestones) stay off.
  @cast_amps [
    # Spellslinger: "Using a Spell Surged ability grants ..." (group 488): Surge Damage, Piercing
    # Shots, Healing Aura, Urgency ("... drops your Spell Power below ?", its condition 36957), The One
    56_580,
    57_253,
    57_339,
    57_657,
    61_214,
    # Clarity, "Using an ability grants a 10% chance to gain an Efficiency" (groups 333, 248, 1306)
    61_170,
    # Holy Roller, "Using a Support Ability grants 1 stack of an Empower" (group 584)
    61_351,
    # Speed of the Void, "Using Gate, Spatial Shift, Void Slip, or Phase Shift grants Swiftness" (group 515)
    57_297,
    # Warrior, Radiate: its aura again for an ability of group 297 cast at maximum Kinetic Energy
    # (row 197275, condition 35420; its trigger-87 row starts it)
    59_053,
    # Medic, Surgical: "Every second cast of Gamma Rays and Triage will grant an Empower" (group 744;
    # the first row stacks a counter 79283, the second, under its condition, takes it for the Empower)
    58_997
  ]
  # Trigger 1 (the holder killed a foe) is open to the four class AMPs that start "Killing a foe ...";
  # its other 86 rows (item specials such as Killing Machine, Consumance, Soul Charger and Necromana,
  # Survivalist and Soldier bonuses, old item talents, test and deprecated rows) stay off.
  @kill_amps [
    # Warrior, Killing Spree: "Killing a foe restores 100% health" (row 141788)
    59_126,
    # Spellslinger, Killer: "Killing a foe reduces active cooldowns ... and restores 6 Spell Power"
    # (row 135660, a kill with an ability of group 365)
    56_876,
    # Engineer, Keep on Truckin': "Killing a foe restores 100% health every ?s" (row 98760)
    43_219,
    # Medic, Victory Spark: "Killing a foe builds 1 Actuator" (row 147633)
    58_888
  ]
  # Trigger 153 (the holder performed a CC Break) is open to the four AMPs that start "Performing a CC
  # Break ..."; its other rows (an old Spellslinger tier, the Warrior's PvP Rebuke) stay off.
  @cc_break_amps [
    # Warrior, Bust Out: "Performing a CC Break restores 100% health" (row 141866, below full health)
    59_188,
    # Medic, Quick Dodge: "... restores 100% shield and ? Dash Token" (row 145833)
    60_393,
    # Breakaway (shared): "Performing a CC Break grants a Dash Token" (row 93823)
    41_582,
    # Engineer, Bust and Move: "Performing a CC Break grants a Swiftness for 5s" (row 98743)
    43_210
  ]
  # Trigger 154 (the holder's shield changed) is open to the three class AMPs that hold a buff while
  # the shield is up; the other 16 rows (Tech Shield's deprecated buff, the Advantage and Protection item
  # specials, the Energized Destruction rune set, Acute Mending) stay off.
  @shield_amps [
    # Warrior, Fortify: "While Shields are active gain a Defense" (row 141807 casts the proxy holder
    # 78219, which picks the Defense by the shield's level and removes the others)
    59_143,
    # Warrior, Energy Banks: "While above ? shields, restore 100% health every ?s" (row 211144, at
    # least 50% of the shield)
    59_209,
    # Stalker, Boost: "While above ? shields gain an Empower" (row 148323, at least 50% of the shield)
    59_443
  ]
  # Trigger 40 (the holder's health changed) is open to the nine AMPs whose tooltip names a health
  # threshold and to the aura of a tenth, Savior; the other 52 rows on it (the class resurrections, old
  # tier and milestone rows, the crafted item specials, the rune specials and the Levian Bay adventure's
  # copies) stay off.
  @health_amps [
    # Spellslinger, Danger Danger: "Grants a Swiftness for 8s when below ? health" (row 135418,
    # 9307: health at most 30%; once in 30 s)
    56_716,
    # Spellslinger (shared AMP 613), "Series A4": a heal over time while at most 30% health (row 135771,
    # 9307; the heal 56944 lasts while 9307 holds)
    56_940,
    # Esper, Superiority: "While above ? Health, gain Empower" (row 135903, 28628: at least 70%)
    57_012,
    # Esper, Stand Strong: "When dropping below ? health you gain a Defense" (row 136647, 2287: at
    # most 35%; the Defense lasts 6 s)
    57_295,
    # Engineer, Hardened Resolve: "While below ? health gain a Defense and Stalwart" (rows 137087 at
    # most 30% without the buff and 137088 at least 30% with it, which removes it)
    57_395,
    # Medic, Stay With Me: "While below ? health gain an Empower" (rows 155093 at most 30% without
    # the buff 62966 and 186818 above 30% with it, which removes it)
    58_892,
    # Medic, Energy Pulse: "When dropping below ? health deal 100% technology damage every ?s"
    # (row 141632, 29118: health below 30% and the pulse not yet running)
    59_016,
    # Stalker, Brutality Mastery: "While above ? health gain an Empower" (row 147284, 2811: at least 50%)
    59_298,
    # Stalker, That's All You Got?: "While above ? health gain a Defense" (row 92096, without the
    # Defense 41141; its persistence 30606 is health at least 70%)
    41_139,
    # Spellslinger, Savior: "Landing a direct heal grants Savior to the target for 4s". Not the AMP's augment
    # (56692) but the aura it puts on the unit healed (row 213211, put on above 30% health, 37998): when that
    # unit's health falls to 30% or less (9307) it casts the heal over time 56696 on it. A unit already
    # there when Savior lands gets the heal from the aura's Proxy row 213209.
    80_485
  ]
  # Trigger 23 (the holder put a lasting effect on a unit) is open to the Spellslinger's two absorb
  # armors; their rows name the absorbs (groups 592-594, 598). The item special and the rune sets on it
  # stay off.
  @buff_amps [
    # Frost Armor: "When you or your allies under your absorb take direct damage, apply Snare to the
    # attacker" (rows 207954-207957 put the proc aura 79151 on the absorb's holder)
    57_085,
    # Flame Armor: "... return 100% magic damage to the attacker" (rows 136262, 206561, 206562 and
    # 207482 put the proc aura 78867 on the absorb's holder)
    57_135
  ]
  # Triggers 130 and 131 (the holder's absorb took a hit and held / was destroyed): the two armors' proc
  # auras (both triggers, direct hits only, group 333) and, on 131, the Engineer's two AMPs.
  @absorb_procs [
    # Flame Armor's proc aura: Flame Armor - Damage (57136) at the attacker (rows 206560, 221369)
    78_867,
    # Frost Armor's proc aura: Frost Armor - Snare (57087) at the attacker, not on a foe still under
    # 79152 (rows 207959, 221368; "Can only occur every 10s per foe")
    79_151
  ]
  @absorb_broken_amps @absorb_procs ++
                        [
                          # Engineer, Helpin' Hand: "When your absorb is destroyed, gain a Beacon for 8s" (row 98647)
                          43_167,
                          # Engineer, Defense Protocol: "When your absorb is destroyed, gain a Defense for 8s"
                          # (row 137158)
                          57_431
                        ]
  # Trigger 57 (the holder entered combat) is open to the seven AMPs whose spell runs "while in combat"
  # (its persistence 903); Ardor, the Shield Modulator item specials and a test row stay off.
  @combat_amps [
    # Spellslinger (shared AMPs 240-242), "Series C1-C3": a heal every 5 s while in combat (rows
    # 148118-148120)
    56_952,
    56_955,
    56_956,
    # Spellslinger, Readiness: "While in combat and Spell Surge is inactive, restore an additional 3
    # Spell Power every ?s" (row 209903, not under Spell Surge 47439)
    57_138,
    # Spellslinger, Locked and Loaded: "Upon entering combat, and every ?s thereafter while in combat,
    # grant an Empower" (row 138264 casts the proxy 79154)
    57_143,
    # Medic, Regenerator: "Restores 100% health every ?s while in combat" (row 141587)
    58_977,
    # Medic, Attrition: "While remaining in combat for ?s you restore 20 focus ..." (row 141648)
    59_032
  ]
  # Trigger 146 (the holder took a critical hit) is open to the six AMPs whose tooltips say "taking a
  # critical hit"; the item and rune specials, item sets and deprecated rows on it stay off.
  @took_crit_amps [
    # Esper, Bounce Back: "Taking damage from a Critical Hit, you have a 25% chance to restore 100%
    # health" (row 93659, direct hits: group 333)
    41_581,
    # Engineer, Survival Instincts: "Taking critical damage grants you a 100% absorb for 5s. Can only
    # occur every 20000s" (row 98452)
    43_091,
    # Spellslinger (shared AMP 306), "Series B4": a buff for 5 s (row 135712)
    56_906,
    # Engineer, Blast Back: "While above ? Volatility, taking critical damage causes you to deal
    # technology damage to ? foes within ?m" (row 136192, direct hits: group 333)
    57_097,
    # Medic, Health Probes: "Taking a Critical Hit grants a 20% chance to create a Health Probe lasting
    # 15s" (row 141586, at most 3 probes: prerequisite 37196)
    58_976,
    # Medic, Defense Mechanism: "Taking a Critical Hit reduces the cooldown of Barrier, Flash, Urgency,
    # and Calm" (row 141590)
    58_980
  ]
  # Trigger 52 (the holder's attack was deflected) is open to the three class AMPs whose tooltips say so.
  @deflected_amps [
    # Esper, Refund: "Whenever a Finisher is Deflected, gain 3 Psi Points" (row 135922, finishers:
    # group 252)
    57_019,
    # Medic, Weakness into Strength: "Atomize also becomes usable when a foe Deflects one of your
    # attacks" (row 141471, while Atomize is on the bar: prerequisite 23997)
    58_879,
    # Stalker, Riposte: "When your attack is Deflected gain an Empower. If your attack is Deflected
    # while under Riposte you will gain 10 Suit Power" (rows 148234 and 208372, direct hits: group 333)
    59_438
  ]
  # Triggers 41 and 46 (crowd control from another unit landed on / left the holder: the states that
  # interrupt, `Spell.InterruptArmor`), 159 (a Root landed) and 197 (a Snare landed) are open to the
  # class AMPs whose tooltips say so.
  @crowd_controlled_amps [
    # Esper, Iron Reflexes: "When you are CC'd you gain a Defense. Defense: Increases Armor by 135% for
    # 5s" (row 136414)
    57_213,
    # Esper, Molasses: "Being CC'd grants an Absorption Effect that lasts for 5s and absorbs 100%
    # damage" (row 93772)
    41_586,
    # Stalker, Iron Man: "When hit by a CC, gain 1 Interrupt Armor for 5s and gain a Swiftness for 10s"
    # (row 92158)
    41_165,
    # Spellslinger, Spell Armor: "Getting hit by a CC grants 100% Absorb for 5s" (row 176879)
    57_072
  ]
  # Engineer, Turn the Tables: "When CC ends restore 1 Shield every ?s for 3s" (row 136358)
  @crowd_control_ended_amps [57_180]
  # Engineer, Keep it Moving: "When affected by a Root, grants 50% chance to remove the Root
  # immediately" (row 137154)
  @rooted_amps [57_427]
  @snared_amps [
    # Engineer, No Pain, No Pain: "While Snared gain an Empower" (row 137105, while snared: 14859)
    57_407,
    # Stalker, Strong-Legged: "When Snared you gain a Swiftness" (row 148255)
    59_460
  ]
  # Trigger 49 (the holder landed a critical hit) is open to the class AMPs whose tooltips say so. Their
  # rows name direct hits (group 333), so a critical tick of a damage over time does not set them off
  # (`:periodic_crit_landed`).
  @crit_landed_amps [
    # Warrior, Overwhelming Presence: "Landing a direct Critical Hit grants an Empower for 10s" (row
    # 147629)
    59_082,
    # Stalker, Fatal Wounds: "Critical Hits deal 100% damage every ?s for 8s. Damage Pierces 100%
    # Armor." (row 91485)
    40_933,
    # Stalker, Devastate: "Your Critical Hits deal 100% physical damage to foes below ? health" (row
    # 91568, target below the threshold: 14954)
    40_963,
    # Stalker, Keep Up: "Landing a Critical Hit has a 100% chance to grant a Swiftness" (row 142295)
    59_414
  ]
  # Trigger 147 (the holder landed a critical heal: a direct heal, `Spell.SupportEffects`) is open to the
  # class AMPs whose tooltips name critical heals; their rows name heals (group 248).
  @heal_crit_amps [
    # Esper, Spectral Shield: "When you critically heal an ally they gain a 100% Absorption Shield"
    # (row 136258, on the unit healed)
    57_133,
    # Spellslinger, Burst Power: "Landing a Critical Heal generates 6 Spell Power. Can only occur every
    # 6000s." (row 137867)
    57_644,
    # Spellslinger, Hyper Shield: "Landing a direct Critical Heal grants a 100% absorb for 5s" (row
    # 135971)
    57_034
  ]
  # Trigger 236 (the holder's cast was interrupted by another unit: its interrupt or crowd control stopped
  # a cast under way, `Zone.Instance`) is open to the class AMPs whose tooltips say so.
  @cast_interrupted_amps [
    # Medic, Concerted Effort: "When your casting is interrupted your active cooldowns are reduced by
    # -1000s" (row 141649)
    59_033,
    # Esper, Payback: "When your spells are interrupted gain ? Interrupt Armor for 5s. Additionally, your
    # next heal will heal allies for an additional 100% health" (rows 136904 and 204843; holder condition
    # 17704: casting nothing, prerequisite type 191)
    57_346
  ]
  # Triggers 206 (the holder interrupted a foe: its interrupt or crowd control stopped the foe's cast)
  # and 156 (the holder's stun landed on a foe; the row names the Spellslinger's spells, group 365).
  # Spellslinger, Shock & Awe: "Interrupting or Stunning a foe grants you an Empower for 5s" (rows 148824
  # and 199229). The Esper's On Start (75261) listens to 206 for its one row, 194025: Tier 8 Incapacitate's
  # "If foes are casting, apply a Blind" (text 508511), 57712 at the foe while it is under 55085, that tier's
  # Subdue (target condition 33697).
  @interrupted_foe_amps [61_174, 75_261]
  @stunned_foe_amps [61_174]
  # Trigger 27 (the holder's spell landed). A hit fires it (`:spell_landed`); the class AMPs below whose
  # tooltips say "landing a hit" listen to that.
  @landed_amps [
    # Engineer, Shrapnel Rounds: "Landing a hit will deal an additional 100% damage every ?s for 6s to
    # the target ... Can only occur every 6000s" (row 98456, direct hits: group 333)
    43_095,
    # Esper, Inspirational Charge: "Landing a Finisher grants an Empower" (row 138268, finishers: group
    # 236), the shorter Telekinetic Strike and Mind Over Body of 57753 (Spell.SpellModification)
    57_747,
    # Esper, Duelist: "Landing a hit with an Assault Finisher has a 50% chance to grant an Empower"
    # (row 138315, assault finishers: group 252)
    57_777
  ]
  # The AMPs that count or roll hits, where the two landings of one row on a cast's primary target would be two
  # (`source_excluded?/2`). The other AMPs on a hit act once in their window anyway.
  @counted_hit_amps [
    # Engineer, Unstable Volatility: "Landing a hit with direct damage applies 1 stack ... Reaching 3 stacks ...
    # deals ... damage" (rows 137149 and 137151, up to five times a second)
    57_424,
    # Esper, Duelist: "has a 50% chance" (row 138315)
    57_777
  ]
  # A direct heal or shield heal fires it too (`:heal_landed`), for these AMPs only: their tooltips speak
  # of healing, and their rows name heals.
  @heal_landed_amps [
    # Esper, Build Up: "Healing an ally with a Builder grants ? stack of Build Up to the ally" (rows
    # 95574 and 95577, builders: group 235)
    41_593,
    # Esper, Focus Mastery: "While below ? Focus, your Support Finishers generate 40 Focus" (row 136039,
    # finishers: group 236; below 20% Focus: prerequisite 39626)
    57_073,
    # Medic, Renewable Probes: its Mending Probes row (212954) names the probes' heal (26252); its
    # Devastator Probes row the damage
    58_910,
    # Medic, Hypercharge: "your direct Shield heals grant an immunity to Overload for 3s" (row 222009,
    # shield heals: group 496)
    58_946,
    # Medic, Invigorating Shields: "Landing a direct Shield Heal grants a Defense to the target for 4s"
    # (row 146845)
    58_965,
    # Medic, Reboot: "Landing a direct Shield heal on an ally with shields below ? restores an additional
    # 100% shield" (row 146763, the target's shield below 30%: prerequisite 35678)
    60_677
  ]
  # A player's purge that takes a buff off a unit fires it as well (`:purge_landed`), for this proc alone.
  # Medic, "Dematerialize - T4 Proc": "Purging a buff builds 1 Actuator" (row 210233, the purge 79747 -> 52498,
  # once in its 500 ms; `Spell.DesignedLinks.on_start/1`) (GitHub #2911).
  @purge_landed_procs [79_746]
  # Triggers 229-231 (the holder's direct hit dealt physical, technology or magic damage) and 232-234
  # (the holder took damage of that type), by the hit's damage type (`Zone.Instance`).
  @damage_type_amps [
    # Engineer, Keep up the Pace: "Landing a Hit with a physical attack grants an Empower for 2s" (row
    # 136353 on 229, direct hits: group 333)
    57_178,
    # Engineer, Exploit Weakness: "Dealing direct physical or technology damage grants an Empower based on
    # damage type for 5s" (rows 98744 on 229 and 220783 on 230)
    43_211,
    # Spellslinger, Deadly Chain: "Landing a physical or magical attack grants 1 stack of Empower based on
    # damage type" (rows 180820 on 229 and 180868 on 231)
    56_609,
    # Medic, Amorphous Barrier: "Taking damage grants a Defense against that damage type for 5s. Can only
    # occur every 5s" (rows 147691, 218779 and 218780 on 232-234; holder condition 38959: none of the three
    # Barriers yet)
    58_962,
    # Warrior, Anti-Magic Armor: "Taking magic damage grants a 30% chance to apply Snare to your attacker"
    # (row 141814 on 234, direct hits: group 333, at the attacker)
    59_148
  ]
  # Engineer, "Shock Pulse - CDR Proc", on the Engineer for 10 s from the ability's fourth tier: rows 228626
  # on 229 (Thresher, group 491) and 174297 on 230 (Particle Ejector, group 492) (GitHub #2911).
  @shock_pulse_cdr 69_487
  # Trigger 21 (the holder took a heal: a heal or a tick of one landed on it, `Zone.Instance`).
  # Engineer, Boosted Armor: "On Taking a Heal grants a Defense for 5s" (row 136804, heals: group 248)
  @took_heal_amps [57_332]
  @ripsaw_wound 80_247
  @took_heal_rows [212_306]
  # Medic, Field Probes from tier 4: "Deal ... technology damage to ... foes that get healed while affected" (text
  # 516049; rows 208607 and, at tier 8, 208608, direct heals: group 248), 60443 at the foe healed (GitHub #2911)
  @healed_foe_procs [79_299, 79_300]
  # Trigger 50 (the holder took a critical direct hit, fired with 146).
  # Engineer, Reflexive Actions: "Taking critical damage restores ? Dash Token" (row 98740, direct hits:
  # group 333)
  @took_critical_damage_amps [43_207]
  # Trigger 115 (a hit took the holder's last shield).
  # Esper, Feedback: "When your shields become depleted, you apply a ... Snare to ? foes within ?m for 10s"
  # (row 136376)
  # Two item specials an imbuement gives: Volatile Discharge (82323), "When your shields are destroyed, deal ...
  # technology damage to enemies within 10m" (text 702684), and Protective Discharge (82325), "... restore ... health to
  # yourself and allies within 10m" (702687)
  # Medic, the Defense of Invigorating Shields (83298, 4 s, put on by the AMP's own row on trigger 27): "When your
  # Shields are depleted, restore ... health" (text 732584; row 220006 casts 83297 at the holder)
  @shield_depleted_amps [57_191, 82_323, 82_325, 83_298]
  # Trigger 103 (the holder spent its class resource; fired for a paid Actuator cost and for Recharge's own drain,
  # `Zone.Instance`).
  @actuators_consumed_amps [
    # Medic, Core Damage: "Consuming an Actuator grants an Empower for 5s ... Stacks ? times" (row 147248)
    58_882,
    # Medic, Running on Empty: "While at 0 Actuators, your Shield Surge, Crisis Wave, and Rejuvenator have no
    # Actuator cost ..." (row 141523 -> 60674, holder condition 38658: no Actuators left), the ModifySpell
    # rows of Spell.SpellModification
    58_919
  ]
  # Trigger 2 (the holder, or its pet, killed a player; a duel's defeat is none).
  @killed_player_amps [
    # Medic, Antigen Isolation: "Killing a player grants an Empower for 15s" (row 141630)
    59_014,
    # Spellslinger, Headhunter: "Killing an enemy player restores 10 Spell Power" (row 136386)
    56_655
  ]
  @focus_changed_amps [
    # Spellslinger, Fury: "While at or above ? Focus gain 5% Intensity. While below ? Focus gain 0.1% Focus
    # Recovery" (rows 208443 -> 57779 at Focus >= 50%, 228895 -> 87506 below 50%)
    57_772
  ]
  @focus_spent_amps [
    # Spellslinger, Desperation: "When your Focus drops below ?, generate 150 Focus every ?s for 8s. Can only
    # occur every 120s" (row 148806 -> 61166, Focus below 15%, not under the cooldown fluff 61168)
    56_703
  ]
  @aura_gained_amps [
    # Spellslinger, Void Stone: "Entering the Void or casting Gather Focus conjures a Void Stone" (row 138494
    # -> 57817, which gives the item 35236 unless the player has one; filter group 739)
    57_803
  ]
  # Affinity: every rank's carriers (bases 54845 and 54846, trigger 21) and every rank of the ability
  # (base 23414, trigger 76). Its target codes and its stack condition are read for these spells only,
  # whatever else listens to the two triggers.
  @affinity_carriers [79_078, 79_079] ++ Enum.to_list(79_113..79_128)
  @affinity_casts [39_063] ++ Enum.to_list(49_739..49_746)
  @affinity_spells @affinity_carriers ++ @affinity_casts

  # Trigger 69 (a spell's aura on the holder ended).
  @aura_ended_amps [
    # Spellslinger, Readiness: "While in combat and Spell Surge is inactive ..." (row 136274 -> 57139 when Spell
    # Surge's buff 47439 ends in combat; its trigger-57 row starts it on entering combat, `@combat_amps`)
    57_138
  ]
  @only_spells %{
    @attack_deflected => @deflected_amps,
    @took_crit => @took_crit_amps,
    @shield_changed => @shield_amps,
    @health_changed => @health_amps,
    @buffed => @buff_amps,
    @absorb_hit => @absorb_procs,
    @absorb_broken => @absorb_broken_amps,
    @entered_combat => @combat_amps,
    @cc_break => @cc_break_amps,
    @crowd_controlled => @crowd_controlled_amps,
    @crowd_control_ended => @crowd_control_ended_amps,
    @rooted => @rooted_amps,
    @snared => @snared_amps,
    @killed_foe => @kill_amps,
    @spell_received => @affinity_casts,
    @hit_taken => [88_020] ++ Enum.to_list(88_119..88_126) ++ Enum.to_list(88_337..88_345),
    @spell_landed => [51_963, 56_992, 58_910, 52_081 | @landed_amps],
    # (82021: the Fearless rune, "Casting a Taunt or Intimidate grants a Defense"; its row names their group, 629)
    @spell_cast => [41_594, 58_664, 46_707, 82_021 | @cast_amps],
    # (the Catch-22 rune, 82070, has the trigger too, but is "Disabled while in PvE instances")
    @taunt_landed => [43_189, 57_446],
    @spell_used => [46_707],
    @crit_landed => [41_579, 61_006 | @crit_landed_amps],
    @heal_crit => @heal_crit_amps,
    @cast_interrupted => @cast_interrupted_amps,
    @interrupted_foe => @interrupted_foe_amps,
    @stunned_foe => @stunned_foe_amps,
    @dealt_physical => [@shock_pulse_cdr | @damage_type_amps],
    @dealt_tech => [@shock_pulse_cdr | @damage_type_amps],
    @dealt_magic => @damage_type_amps,
    @took_physical => @damage_type_amps,
    @took_tech => @damage_type_amps,
    @took_magic => @damage_type_amps,
    @took_heal => @took_heal_amps ++ @healed_foe_procs ++ @affinity_carriers,
    @took_critical_damage => @took_critical_damage_amps,
    @shield_depleted => @shield_depleted_amps,
    @actuators_consumed => @actuators_consumed_amps,
    @killed_player => @killed_player_amps,
    @focus_changed => @focus_changed_amps,
    @focus_spent => @focus_spent_amps,
    @aura_gained => @aura_gained_amps,
    @aura_ended => @aura_ended_amps,
    # True Sight (Esper) and Kinetic Amplifier (Warrior: "Building Kinetic Energy grants you an Empower and a
    # Defense for 5s", row 141706 -> 60877)
    @resource_gained => [57_786, 59_051],
    @moved => [57_745],
    @stopped => [57_745]
  }

  @targets_other [4, 12]

  # The holder casts at the event's other unit (the moduledoc): read for these spells only.
  @holder_at_other 20
  @holder_at_other_spells [52_876]

  # Affinity's target codes (the moduledoc), and "holds a stack of Affinity the other unit put on".
  @targets_caster [9, 17]
  @holder_casts [17, 18]
  @affinity_stack_condition 36_977
  @medic_start 52_081

  # Exactly the nine ranked Analyze Weakness mark listeners from Spell4Effects.
  # Other trigger-0 rows retain their existing behavior on creature death.
  @player_death_rows 231_582..231_590

  # These always-present passives expose only selected rows (Zone.SpecHooks).
  # The Medic's Dual Shock and Stalker's Decimate rows are gated separately by effect.
  # The Engineer's On Start takes trigger 12 for its one row, Mortar Strike's tier 5 (200684: a direct
  # hit of group 567 grants "Next Mortar Strike is free", 77119).
  @only_triggers %{
    58_450 => [@dealt_multi_hit, @glanced, @dealt_damage],
    @medic_start => [@dealt_multi_hit, @spell_landed],
    69_704 => [@dealt_crit],
    # Tactician also carries a dash row (227048, "Delay Proxy Tactician Buff"); its tooltip
    # names only standing still, so it listens to its movement events alone.
    57_745 => [@moved, @stopped]
  }

  # Only the verified On Start rows listen. Other sources use their generic Glance rows.
  @glance_start_spells [46_707, 58_450]
  @glance_start_rows [119_202, 178_862, 204_049]

  # The Power! has separate critical listeners for groups 333 and 607.
  # Only its Telekinetic Storm row listens to critical periodic ticks.
  @storm_crit_proc_row 208_461

  # Dual Shock readiness and the Medic's Armor Coating AMP use the direct Multi-Heal event. So does
  # Empowering Probes' eighth tier (GitHub #2588): its "T4/T8 Buff" (83178) holds a Multi-Hit row
  # (219620, the extra damage, 83180) and a Multi-Heal row (219621: "When your direct heal Multi-Hits,
  # restore an additional ... health to the targeted ally", 83181 at the healed unit, group 248). And
  # Crisis Wave's fourth: 97524 on "Crisis Wave - T4" (41385), "Landing a Multi-Hit restores 1 Actuator"
  # (83461, once in 500 ms, for the wave's own ranks, group 497; `Spell.DesignedLinks.on_start/1`).
  @multi_heal_rows [141_665, 141_551, 219_621, 97_524]

  # Trigger 4, the holder finished casting a spell (GitHub #2588): of its 37 Proc rows, the ones the
  # server reads. The Medic's On Start row 210374 casts "Annihilation - T4 CDR/T8 Proc" (79767: a
  # ModifySpellCooldown on Annihilation, Spell4Base 27080, -1 s) when a spell of group 509 is cast,
  # while Annihilation is at its fourth tier (holder condition 37389, Spell4 60022's rank): the tooltip's
  # "casting other abilities reduces Annihilation's cooldown". The other rows (Premonition, Moxie, the rune
  # sets) wait for their own checks.
  @cast_any_rows [210_374]

  # The Stalker AMPs that listen for a paid cost (Battle Mastery, the 25% Suit Power regeneration).
  @cost_paid_rows [147_518, 148_208]

  # Only verified automatic shutoffs listen for this event, and the AMPs that hold a buff while a
  # resource is in a range, each with its buff row and its removal row, both under a condition on
  # the resource: Kinetic Fury ("While above ? Kinetic Energy gain an Empower", 141700 at 500, 147349
  # at 750, 147382 removes both below 500), Kinetic Buffer and Full Defense ("While above ? Kinetic
  # Energy gain a Defense", 148129/148130, 147855/147856), the Medic's In Flux ("While between ? and ?
  # Actuators gain an Empower", 147232/147235), and Radiate ("When you reach maximum Kinetic Energy
  # ...", 141708 at 99% Kinetic Energy; its aura 60883 lasts its 6 s spell duration), and the Engineer's
  # Volatility AMPs and Volatile Injection (`@volatility_rows`).
  #
  # The Engineer's "While between ? and ? Volatility" AMPs: each row's holder condition is 38897
  # (Volatility above 29 and below 71, or an ExoSuit stance's Activate Bonus, group 503), and the buff's
  # own effect rows keep the same 38897 as their persistence, so the buff goes when Volatility leaves the
  # range. The patch notes of 2015-05-05 (Cruisin' for a Bruisin') and 2015-09-29 (Razor's Edge) give the
  # range as 30 to 70 Volatility; those of 2016-08-31 fix a fault that stopped Volatility Rising until it was
  # put on again, so it is a lasting buff.
  # Cruisin' for a Bruisin' (98635 -> 43313), Extra Hurtin' (98755 -> 43217), Razor's Edge
  # (136686 -> 57315), Volatility Rising (137100 -> 57404, its 1 s tick 70827 gives 5 Volatility in
  # combat). Their rows (except Volatility Rising's, which checks 57404 is not on) do not check that the
  # buff is already on, so a buff already on, or one its persistence would take off at once, is not cast
  # again (`worth_casting?/6`).
  #
  # Volatile Injection's "While between ? and ? Volatility, you gain an Empower" from its fourth tier is the same
  # (GitHub #2911): one row for each tier 4 to 8 (222259, 222261, 222263, 222265, 222267 on the listeners 84001, 84003
  # to 84006, 15 s to 20 s) casts 83154 under 38897. That Empower's persistence is 39109: 38897 and a spell of group
  # 673 (the listeners and the ability's own buffs, which last as long), so it ends with the range or the ability.
  #
  # And the class tier rows whose buffs are ModifySpell rows (Spell.SpellModification): the Engineer's On
  # Start (58450) puts "Bio Shell is now instant" (69557, row 174680) and "Ricochet is now instant" (70521,
  # row 179192) on at tier 5 between 30 and 70 Volatility, the Esper's (75261) "Pyrokinetic Flame is now
  # instant" (78231, row 205153) at 3 Psi Points.
  @volatility_rows [98_635, 98_755, 136_686, 137_100, 222_259, 222_261, 222_263, 222_265, 222_267]
  @vital_changed_rows @volatility_rows ++ [
    210_339,
    210_455,
    210_642,
    141_708,
    141_700,
    147_349,
    147_382,
    148_129,
    148_130,
    147_855,
    147_856,
    147_232,
    147_235,
    174_680,
    179_192,
    205_153
  ]

  # Whirlwind's Empower tooltip excludes Whirlwind itself from the direct
  # hits that consume it. The cast and its ordinary damage proxy have
  # separate bases, and that proxy also belongs to direct-hit group 333.
  @proc_excluded_source_bases %{210_797 => [19_778, 37_163]}

  # Mental Overflow's row counts "casting a Finisher" (text 364214) by spell group 236, which also holds the
  # spells the finishers cast: Blade Dance's pulses, Reverie's and Mending Banner's proxies, Mental Boon's ticks.
  # Only the cast that paid asks for the points (`:paid?` in the source, `Zone.Instance` `cast_procs/3`): a second
  # request can come before the first one's 77117 has taken its last stack (10 ms), and gives a point too many.
  @paid_cast_rows [210_264]
  @proxy_effect 26

  # Flame Burst's fourth tier (the listener 59598) counts a cast only when a foe took one of its effect
  # rows (`:cast_landed`): "Landing a magic attack reduces Flame Burst's cooldown" (text 506166).
  @landed_cast_rows [142_941]
  @landed_cast_spells [59_598]

  @doc "Trigger ids by name."
  def triggers,
    do: %{
      death: @death,
      dealt_damage: @dealt_damage,
      dealt_defense_damage: @dealt_damage,
      took_damage: @took_damage,
      hit_taken: @hit_taken,
      spell_received: @spell_received,
      dealt_heal: @dealt_heal,
      left_combat: @left_combat,
      avoided: @avoided,
      vital_changed: @vital_changed,
      dealt_crit: @dealt_crit,
      dealt_periodic_crit: @dealt_crit,
      dealt_multi_hit: @dealt_multi_hit,
      took_multi_hit: @took_multi_hit,
      glanced: @glanced,
      dealt_multi_heal: @dealt_multi_heal,
      entered_stealth: @entered_stealth,
      left_stealth: @left_stealth,
      spell_landed: @spell_landed,
      spell_cast: @spell_cast,
      ability_used: @spell_cast,
      cast_landed: @spell_cast,
      cast_any: @cast_any,
      spell_used: @spell_used,
      actuators_spent: @spell_cast,
      crit_landed: @crit_landed,
      periodic_crit_landed: @crit_landed,
      heal_crit: @heal_crit,
      cast_interrupted: @cast_interrupted,
      interrupted_foe: @interrupted_foe,
      stunned_foe: @stunned_foe,
      resource_gained: @resource_gained,
      taunt_landed: @taunt_landed,
      moved: @moved,
      stopped: @stopped,
      cost_paid: @cost_paid,
      dashed: @dashed,
      killed_foe: @killed_foe,
      cc_break: @cc_break,
      crowd_controlled: @crowd_controlled,
      crowd_control_ended: @crowd_control_ended,
      rooted: @rooted,
      snared: @snared,
      shield_changed: @shield_changed,
      health_changed: @health_changed,
      buffed: @buffed,
      absorb_hit: @absorb_hit,
      absorb_broken: @absorb_broken,
      entered_combat: @entered_combat,
      took_crit: @took_crit,
      attack_deflected: @attack_deflected,
      dealt_physical: @dealt_physical,
      dealt_tech: @dealt_tech,
      dealt_magic: @dealt_magic,
      took_physical: @took_physical,
      took_tech: @took_tech,
      took_magic: @took_magic,
      took_heal: @took_heal,
      took_critical_damage: @took_critical_damage,
      shield_depleted: @shield_depleted,
      actuators_consumed: @actuators_consumed,
      killed_player: @killed_player,
      focus_changed: @focus_changed,
      focus_spent: @focus_spent,
      aura_gained: @aura_gained,
      aura_ended: @aura_ended,
      heal_landed: @spell_landed,
      purge_landed: @spell_landed
    }

  @doc """
  Can any event set off `aura`'s proc? Its trigger must be one `fire/6` is called with
  (`triggers/0`) and the proc must pass that event's listener gates (`@only_spells`,
  `@only_triggers` and the per-row lists). A proc on any other trigger never fires: its aura
  lies on the unit and does nothing (the AMP coverage test names those AMPs).
  """
  @spec listens?(map()) :: boolean()
  def listens?(%{proc: %{trigger: trigger}} = aura),
    do: Enum.any?(triggers(), fn {event, id} -> id == trigger and event_allowed?(event, id, aura) end)

  def listens?(_aura), do: false

  @doc """
  Does one of the aura spells `spell4_ids` listen for a cast that landed on a foe (`:cast_landed`)?
  `Spell.Caster` says so only for a player holding one.
  """
  @spec listens_for_landed_casts?([non_neg_integer()]) :: boolean()
  def listens_for_landed_casts?(spell4_ids), do: Enum.any?(spell4_ids, &(&1 in @landed_cast_spells))

  @doc "Does the unit have a verified vital-change listener?"
  @spec watches_vital_changes?(Auras.t()) :: boolean()
  def watches_vital_changes?(auras),
    do: Enum.any?(auras, fn {_id, aura} -> enabled?(aura, @vital_changed) end)

  @doc "Does a proc in `auras` listen for the holder's shield changing (trigger 154)?"
  @spec watches_shield_changes?(Auras.t()) :: boolean()
  def watches_shield_changes?(auras),
    do:
      Enum.any?(auras, fn {_id, aura} ->
        match?(%{proc: %{trigger: @shield_changed}}, aura) and event_allowed?(:shield_changed, @shield_changed, aura)
      end)

  @doc "Does a proc in `auras` listen for the holder's health changing (trigger 40)?"
  @spec watches_health_changes?(Auras.t()) :: boolean()
  def watches_health_changes?(auras),
    do:
      Enum.any?(auras, fn {_id, aura} ->
        match?(%{proc: %{trigger: @health_changed}}, aura) and event_allowed?(:health_changed, @health_changed, aura)
      end)

  @doc """
  Does a proc in `auras` listen for `event` (an atom of `triggers/0`)? For the events the zone fires
  only for a unit that listens (`:buffed`, `:absorb_hit`, `:absorb_broken`).
  """
  @spec watches?(Auras.t(), atom()) :: boolean()
  def watches?(auras, event) do
    id = Map.fetch!(triggers(), event)

    Enum.any?(auras, fn {_id, aura} ->
      match?(%{proc: %{trigger: ^id}}, aura) and event_allowed?(event, id, aura)
    end)
  end

  @doc """
  The spells `auras` holds at `now` because its unit entered stealth: those its trigger 217 procs
  cast (Blood Rush's 79269, which its damage proc asks for and its trigger 218 proc takes away).
  """
  @spec stealth_spells(Auras.t(), integer()) :: [non_neg_integer()]
  def stealth_spells(auras, now) do
    cast = for %{proc: proc} <- Auras.procs(auras, @entered_stealth), do: proc.spell4_id

    for {_id, aura} <- auras,
        aura.spell4_id in cast,
        not Auras.expired?(aura, now),
        uniq: true,
        do: aura.spell4_id
  end

  @doc """
  `trigger` (an atom of `triggers/0`) happened to the unit `holder` (guid)
  holding `auras`; `other` is the event's other unit (the unit damaged or the
  attacker), or nil. Returns `{auras, events, casts}`, `casts` being
  `{caster_guid, request}` for the zone to run (`Spell.Caster.cast/4`, not
  user-initiated).

  `opts[:source]` is the spell of the event (`%{spell4_id, root_spell4_id}`,
  a hit's), or nil: a proc that names spells fires only for one of them.
  `opts[:met?]` (`fn prerequisite, unit_guid, other_guid -> boolean`) tests
  the procs' conditions; without it they hold.

  For player death, pass `opts[:player_death_caster_alive?]` as a predicate on
  the mark owner's GUID. This permits only active Analyze Weakness death rows
  from a living owner other than the dying player.

  For a Multi-Hit taken, `opts[:owner_group?]` is a predicate on the mark
  owner's GUID: is the attacker the owner or in the owner's group? Without it
  no mark answers.
  """
  @spec fire(Auras.t(), atom(), non_neg_integer(), non_neg_integer() | nil, integer(), keyword()) ::
          {Auras.t(), [Auras.event()], [{non_neg_integer(), map()}]}
  def fire(auras, trigger, holder, other, now, opts \\ []) do
    random = Keyword.get(opts, :random, &:rand.uniform/0)
    source = Keyword.get(opts, :source)
    met? = Keyword.get(opts, :met?, fn _prerequisite, _unit, _other -> true end)
    id = Map.fetch!(triggers(), trigger)

    auras
    |> Auras.procs(id)
    |> filter_player_death(id, holder, now, Keyword.get(opts, :player_death_caster_alive?))
    |> filter_owner_group(id, Keyword.get(opts, :owner_group?, fn _owner -> false end))
    |> Enum.filter(
      &(trigger != :dealt_periodic_crit or Map.get(&1, :effect_id) == @storm_crit_proc_row)
    )
    |> Enum.filter(&event_allowed?(trigger, id, &1))
    |> Enum.filter(&(Auras.proc_ready?(&1, now) and source_matches?(trigger, &1, source)))
    |> Enum.reject(&source_excluded?(&1, source))
    |> Enum.filter(&conditions_met?(&1, holder, other, met?))
    |> Enum.filter(
      &(not recast_guarded?(trigger, &1) or worth_casting?(&1, auras, holder, other, met?, now))
    )
    |> Enum.filter(&affinity_held?(&1, holder, met?))
    |> newest_affinity_link()
    |> Enum.reduce({auras, [], []}, fn aura, {auras, events, casts} ->
      %{proc: proc} = aura

      if proc.spell4_id > 0 and random.() <= proc.chance do
        aura = remember_refund(aura, source)
        {auras, fired_events} = Auras.proc_fired(auras, aura, now)
        target = proc_target(aura, holder, other)

        # Always at the unit it names, the caster itself included: a cast with no target hits only the
        # rows aimed at the caster (targetFlags 1), so Sprint's Daze (40364, its rows aimed at the
        # target) found no one when the holder was the caster (#2206).
        request =
          %{spell4_id: proc.spell4_id, user_initiated: false}
          |> Map.merge(if target, do: %{target_id: target}, else: %{})

        {auras, events ++ fired_events, casts ++ [{proc_caster(aura, holder), request}]}
      else
        {auras, events, casts}
      end
    end)
  end

  @doc """
  Does the proc fire for an event of `source` (`fire/6`)? One that names no
  spells does; one that names spells only for a source whose spell or root
  spell is among them.
  """
  @spec set_off?(map(), map() | nil) :: boolean()
  def set_off?(proc, source) do
    case Map.get(proc, :filter) do
      nil -> true
      {selector, id} -> Enum.any?(source_spells(source), &CooldownModifier.matches?(selector, id, &1))
    end
  end

  @doc """
  Was the event's spell (`source`) cast by one of the procs in `auras` (the
  proc's spell or one it proxies, which has it as its root)? Such a hit sets
  off no procs (the moduledoc).
  """
  @spec from_proc?(Auras.t(), map() | nil) :: boolean()
  def from_proc?(auras, source) do
    case source_spells(source) do
      [] -> false
      spells -> Enum.any?(Map.values(auras), &(Map.get(Map.get(&1, :proc) || %{}, :spell4_id) in spells))
    end
  end

  defp source_spells(%{} = source),
    do: Enum.uniq(for key <- [:spell4_id, :root_spell4_id], id = Map.get(source, key), is_integer(id) and id > 0, do: id)

  defp source_spells(_source), do: []

  # Fissure's one-use helper only listens when the holder actually spends Actuators.
  defp event_allowed?(:actuators_spent, @spell_cast, %{spell4_id: 70_598, effect_id: 179_560}),
    do: true

  defp event_allowed?(:actuators_spent, _trigger, _aura), do: false

  # A cast that reached a foe: the rows that ask for a landed one, and they answer no other event.
  defp event_allowed?(:cast_landed, _trigger, aura), do: Map.get(aura, :effect_id) in @landed_cast_rows

  # A hit absorbed by a player's defenses can refund Tier 8 Gamma Rays. It does
  # not opt other damage procs into an event that dealt no health damage.
  defp event_allowed?(:dealt_defense_damage, @dealt_damage, aura), do: gamma_rays_refund?(aura)

  # A server-shown action bar's procs (the Settler Attribute and Resist stations, the Soldier's Weapon
  # Locker: 24 spells with an ActionBarSet row) cast 31317 "Settler Template - Remove Action Bar" when
  # the holder moves (trigger 11) or casts one of the bar's spells (trigger 10): they listen too,
  # to the executions only, so that one cast does not ask twice.
  defp event_allowed?(event, trigger, %{proc: %{spell4_id: @remove_action_bar}} = aura)
       when trigger in [@moved, @spell_cast] and event != :ability_used,
       do: enabled?(aura, trigger)

  # The class AMPs on trigger 10 act on "using an ability": once a cast, whatever its pulses and phases
  # (Runic Healing has four), as triggers 4 and 6 count casts. The other listeners keep every execution.
  defp event_allowed?(:ability_used, @spell_cast, aura), do: Map.get(aura, :spell4_id) in @cast_amps

  defp event_allowed?(:spell_cast, @spell_cast, aura) do
    spell4_id = Map.get(aura, :spell4_id)
    spell4_id in Map.fetch!(@only_spells, @spell_cast) and spell4_id not in @cast_amps
  end

  # A heal landing sets off only the AMPs whose rows name heals (`@heal_landed_amps`).
  defp event_allowed?(:heal_landed, @spell_landed, aura),
    do: enabled?(aura, @spell_landed) and Map.get(aura, :spell4_id) in @heal_landed_amps

  # A purge sets off only the proc that asks for one (`@purge_landed_procs`).
  defp event_allowed?(:purge_landed, @spell_landed, aura),
    do: Map.get(aura, :spell4_id) in @purge_landed_procs

  # A critical tick of a damage over time sets off the Esper's listeners on trigger 49, not the class
  # AMPs whose rows name direct hits (`@crit_landed_amps`).
  defp event_allowed?(:periodic_crit_landed, @crit_landed, aura),
    do:
      event_allowed?(:crit_landed, @crit_landed, aura) and
        Map.get(aura, :spell4_id) not in @crit_landed_amps

  # Only the Tier 8 Wound's retaliation listens alongside the heal-taking AMPs.
  defp event_allowed?(:took_heal, @took_heal, %{spell4_id: @ripsaw_wound} = aura),
    do: Map.get(aura, :effect_id) in @took_heal_rows

  defp event_allowed?(_event, trigger, aura) do
    enabled?(aura, trigger) and
      case Map.fetch(@only_spells, trigger) do
        {:ok, spells} -> Map.get(aura, :spell4_id) in spells
        :error -> true
      end
  end

  # The debit is the source check for this exact Fissure row. Group 82 contains
  # free proxies and omits paid higher Gamma Rays ranks and Flash.
  defp source_matches?(:actuators_spent, _aura, _source), do: true

  # Telekinetic Storm pays in a spell of its own (43248 and its tiers) that group 236 leaves out, between a base and
  # proxies that are in it and cost nothing: a paid cast counts by the spells its Proxy rows cast, too.
  defp source_matches?(_event, %{effect_id: row, proc: proc}, source) when row in @paid_cast_rows do
    match?(%{paid?: true}, source) and
      (set_off?(proc, source) or Enum.any?(proxied_spells(source.spell4_id), &set_off?(proc, %{spell4_id: &1})))
  end

  defp source_matches?(_event, aura, source), do: set_off?(aura.proc, source)

  defp proxied_spells(spell4_id) do
    for %{effectType: @proxy_effect} = row <- BezgelorData.Store.get_spell4_effects(spell4_id),
        id = Map.get(row, :dataBits00, 0),
        id > 0,
        do: id
  end

  defp filter_player_death(listeners, @death, holder, now, caster_alive?)
       when is_function(caster_alive?, 1) do
    Enum.filter(listeners, fn aura ->
      aura.effect_id in @player_death_rows and aura.caster_guid != holder and
        not Auras.expired?(aura, now) and caster_alive?.(aura.caster_guid)
    end)
  end

  defp filter_player_death(listeners, _trigger, _holder, _now, _caster_alive?), do: listeners

  # Critical Priority's mark answers its owner and the owner's group only.
  defp filter_owner_group(listeners, @took_multi_hit, owner_group?),
    do: Enum.filter(listeners, &owner_group?.(&1.caster_guid))

  defp filter_owner_group(listeners, _trigger, _owner_group?), do: listeners

  # A late beam can arrive after the 500 ms window. Psychic Frenzy has no window at all,
  # but its tooltip (293671) grants one point per blade, however many enemies it hits.
  defp remember_refund(aura, %{cast_root: root}) when is_integer(root) do
    if gamma_rays_refund?(aura) or match?(%{effect_id: 74_544}, aura),
      do: put_in(aura, [:proc, :refunded_cast], root),
      else: aura
  end

  defp remember_refund(aura, _source), do: aura

  defp source_excluded?(%{proc: %{refunded_cast: root}}, %{cast_root: root}), do: true

  # A hit on the primary target as one of its area's units too, beside the one it took as the primary target
  # (`Spell.Caster` `mark_second_entry/2`), is the same hit to an AMP that counts or rolls hits.
  defp source_excluded?(%{spell4_id: spell4_id}, %{landed_again?: true}) when spell4_id in @counted_hit_amps, do: true

  defp source_excluded?(aura, source) do
    case Map.get(@proc_excluded_source_bases, Map.get(aura, :effect_id)) do
      nil ->
        false

      bases ->
        Enum.any?(source_spells(source), fn id ->
          Enum.any?(bases, &CooldownModifier.matches?(0, &1, id))
        end)
    end
  end

  defp enabled?(%{spell4_id: spell4_id, effect_id: effect_id}, @glanced)
       when spell4_id in @glance_start_spells,
       do: effect_id in @glance_start_rows

  defp enabled?(%{spell4_id: 70_634} = aura, id),
    do: id == @avoided and Map.get(aura, :effect_id) == 179_699

  defp enabled?(aura, @dealt_multi_heal),
    do: Map.get(aura, :effect_id) in @multi_heal_rows

  defp enabled?(%{spell4_id: @medic_start} = aura, @dealt_damage), do: gamma_rays_refund?(aura)

  defp enabled?(aura, @vital_changed), do: Map.get(aura, :effect_id) in @vital_changed_rows

  # Trigger 4 (the holder finished casting a spell) is read for the rows checked against a tooltip only.
  defp enabled?(aura, @cast_any), do: Map.get(aura, :effect_id) in @cast_any_rows
  defp enabled?(aura, @cost_paid), do: Map.get(aura, :effect_id) in @cost_paid_rows
  defp enabled?(aura, id), do: id in Map.get(@only_triggers, Map.get(aura, :spell4_id), [id])

  # Group 622 on the refund row contains only Tier 8 Gamma Rays and its two lines.
  defp gamma_rays_refund?(%{spell4_id: @medic_start, effect_id: 212_574}), do: true
  defp gamma_rays_refund?(_aura), do: false

  # dataBits06 on the proc's target, dataBits09 on the holder (the moduledoc); 0 is none.
  defp conditions_met?(%{proc: proc} = aura, holder, other, met?) do
    target = proc_target(aura, holder, other)
    target_other = if target == holder, do: other, else: holder

    condition_met?(Map.get(proc, :target_condition, 0), target, target_other, met?) and
      condition_met?(Map.get(proc, :holder_condition, 0), holder, other, met?)
  end

  defp condition_met?(id, _unit, _other, _met?) when id in [0, nil], do: true
  defp condition_met?(_id, nil, _other, _met?), do: false
  defp condition_met?(id, unit, other, met?), do: met?.(id, unit, other)

  # Both players of an Affinity pair still hold a stack its Spellslinger (the unit that casts the
  # carrier's spells) put on them: the carriers themselves have no end.
  defp affinity_held?(%{spell4_id: spell} = aura, holder, met?)
       when spell in @affinity_carriers do
    slinger = proc_caster(aura, holder)
    Enum.all?([holder, aura.caster_guid], &met?.(@affinity_stack_condition, &1, slinger))
  end

  defp affinity_held?(_aura, _holder, _met?), do: true

  # A Spellslinger who cast Affinity on a second ally holds a link to each. One heal takes one stack
  # and restores one ally ("the other ally", 316675): the one it linked last.
  defp newest_affinity_link(listeners) do
    links =
      for %{spell4_id: spell, proc: %{target: t}} = aura
          when spell in @affinity_carriers and t in @holder_casts <- listeners,
          do: aura

    case links do
      [] ->
        listeners

      _ ->
        %{caster_guid: ally} = Enum.max_by(links, & &1.applied_at)
        listeners -- Enum.reject(links, &(&1.caster_guid == ally))
    end
  end

  # The unit that casts a proc's spell: the aura's caster, or the holder for Affinity's targets 17 and 18 and
  # Engulfed's 20.
  defp proc_caster(%{spell4_id: spell, proc: %{target: t}}, holder)
       when spell in @affinity_spells and t in @holder_casts,
       do: holder

  defp proc_caster(%{spell4_id: spell, proc: %{target: @holder_at_other}}, holder)
       when spell in @holder_at_other_spells,
       do: holder

  defp proc_caster(aura, _holder), do: aura.caster_guid

  @doc """
  The unit a proc's spell is cast at: the event's other unit for targets 4 and 12 and Engulfed's 20, the
  aura's caster for Affinity's 9 and 17, else the holder.
  """
  @spec proc_target(map(), non_neg_integer(), non_neg_integer() | nil) :: non_neg_integer()
  def proc_target(%{spell4_id: spell, proc: %{target: t}, caster_guid: caster}, _holder, _other)
      when spell in @affinity_spells and t in @targets_caster,
      do: caster

  def proc_target(%{proc: %{target: t}}, _holder, other) when t in @targets_other and is_integer(other), do: other

  def proc_target(%{spell4_id: spell, proc: %{target: @holder_at_other}}, _holder, other)
      when spell in @holder_at_other_spells and is_integer(other),
      do: other

  def proc_target(_aura, holder, _other), do: holder

  defp recast_guarded?(trigger, _aura) when trigger in [:health_changed, :focus_changed], do: true
  defp recast_guarded?(:vital_changed, aura), do: Map.get(aura, :effect_id) in @volatility_rows
  defp recast_guarded?(_trigger, _aura), do: false

  # A health or Focus proc casts its spell only when that changes something (designed; the client tables
  # say nothing about how often the server ran these checks). Fury's two buffs (57779, 87506) last until
  # their caster persistence (Focus at least / below 50%) fails, like the health buffs below:
  #
  #   * not while the holder already has the spell's lasting aura (no end) from the same caster.
  #     Superiority (57013), Brutality Mastery (60812), Energy Pulse's pulse (79284) and the Series A4
  #     heal (56944) last until their persistence fails, and their rows do not check that the buff is
  #     already on, so every hit would cast them again (a refresh that changes nothing but resends the
  #     buff);
  #   * not when the spell's own persistence (Spell4Aura) would take it off at once. That's All You
  #     Got? (row 92096) checks only that its Defense 41141 is not on; the Defense's caster
  #     persistence 30606 (health at least 70%) is what makes it "While above ? health". Without the
  #     check every health change below 70% would put the Defense on and the next persistence sweep
  #     (250 ms) would take it off again.
  defp worth_casting?(%{proc: %{spell4_id: spell4_id}} = aura, auras, holder, other, met?, now) do
    target = proc_target(aura, holder, other)
    row = BezgelorData.Store.get_spell4_aura(spell4_id) || %{}

    held? =
      target == holder and
        Enum.any?(auras, fn {_id, held} ->
          Map.get(held, :spell4_id) == spell4_id and Map.get(held, :caster_guid) == aura.caster_guid and
            is_nil(Map.get(held, :expires_at)) and not Auras.expired?(held, now)
        end)

    not held? and
      Enum.all?(
        [Map.get(row, :prerequisiteIdCasterPersistence, 0), Map.get(row, :prerequisiteIdTargetPersistence, 0)],
        &condition_met?(&1, target, holder, met?)
      )
  end
end
