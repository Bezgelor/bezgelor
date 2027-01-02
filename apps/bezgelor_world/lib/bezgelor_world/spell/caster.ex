defmodule BezgelorWorld.Spell.Caster do
  @moduledoc """
  One unit's casting state and the cast lifecycle, as pure functions.

  Mirrors NexusForever `Spell` (Cast -> CheckCast -> SpellStart -> after CastTime
  Execute -> cooldown + SpellGo) and the cooldown parts of `SpellManager`. The
  zone instance owns a `Caster` per player and performs the returned actions:

    * `{:to_caster, opcode, payload}` - send to the casting player
    * `{:to_all, opcode, payload}` - send to every player in the zone (including the caster)
    * `{:to_others, opcode, payload}` - send to every player but the caster (the
      ServerSpellStart beside the caster's own ServerSpellConfirmCast)
    * `{:schedule, delay_ms, cast_id}` - call `execute/5` for `cast_id` after the delay
    * `{:cast_over, cast_id}` - the cast has ended for the server; its ServerSpellFinish follows as `{:late_finish, data}`
      (to everyone), once its auras are gone
    * `{:schedule_finish, delay_ms, cast_id}` - call `finish_due/4` for `cast_id` after the
      delay (ServerSpellFinish once the cast's effects, auras and proxied casts are done)
    * `{:damage, target_guid, amount, source}` - take `amount` health from a unit (a
      creature, or a player hit by a creature); the zone applies it and tells
      whoever sees it (health update, death). `source` is the hit's spell
      (`%{spell4_id, root_spell4_id}`, the root 0 when not known), which procs
      that name spells check (`Spell.Procs`); `{:dealt_crit, attacker, victim,
      source}`, `{:avoided, victim, attacker, source}`, `{:glanced, victim,
      attacker, source}` and `{:took_crit, victim, attacker, source}` carry it too
    * `{:spend_deflect, victim_guid, attack}` - a certain deflect (`Spell.ForcedAction`) took a
      hit of `attack` (sent just before its `:avoided`): one is spent for each attack
    * `{:schedule_queued, delay_ms, channel}` - call `cast_queued/4` for that
      global cooldown channel after the delay
    * `{:schedule_threshold, delay_ms, spell4_id}` - call `threshold_expired/4` after the delay
    * `{:apply_aura, target_guid, aura}` - a lasting effect (crowd control,
      property modifier, fluff) lands on a unit for `aura.duration` ms
    * `{:spell_success, spell4_id, target_guids}` - the spell executed, hitting
      those units (besides the caster): quest SpellSuccess objectives. A channel sends it
      with each pulse, a multiphase spell with each phase, but for the quest abilities that
      `cast_success/5` holds back to the last one
    * `{:cast_executed, spell4_id}` - a player's cast executed for the first time: once a cast,
      whatever its pulses and phases (the procs that count casts, `Spell.Procs` triggers 4 and 6)
    * `{:cast_landed, spell4_id, launcher}` - an execution reached a foe, sent only for a player holding a
      proc that asks for it (`Spell.Procs`); `launcher` is the spell that cast it, when that one's
      rows all aim at the caster, else `spell4_id`
    * `{:actuators_spent, spell4_id}` - a player executed a spell that paid an Actuator cost
    * `{:actuators_consumed, spell4_id}` - a player executed a spell whose own effect took its
      Actuators (Recharge), not a cost
    * `{:cast_settled, cast_id}` - a creature's cast laid a field that took nobody (`stand_field/10`): its creature waits
      for nothing more of it, though its Finish comes with the field's end
    * `{:spell_completed, spell4_id, target_guids}` - a creature's cast ran to its end
      (its last execution just ran: a single cast, the last channel pulse, the last
      multiphase phase) and was not interrupted; `target_guids` are the units that last
      execution hit. Sent after the `:spell_success` of that execution, only for
      creature casters (encounter scripts: `on_cast_completed`)
    * `{:unit_activated, player_guid, unit_guid}` - an Activate effect (0x07) of a
      player's spell hit a creature: the activation succeeded, so it counts (quest,
      path and activity objectives, scripts, lore). Once per activation cast: a cast
      started by ClientActivateUnitCast (`activate_unit` in the request) that no
      Activate row credits can emit it too, at the execution `credit_index/2` gives
      (`activation_actions/5`).
    * `{:set_busy, guid, busy?, duration_ms}` / `{:despawn_unit, guid, delay_ms}` - a SetBusy
      (0x6B) or DespawnUnit (0x61) effect hit a creature (`Spell.UnitEffects`)
    * `{:quest_advance_by_unit, target_guid, quest_id, objective_index, amount, unit_guid}` -
      `:quest_advance_step` of an activation cast (below) that hits the player: the step
      counts the activated unit once, as the activation's own credit does
    * `{:quest_advance_step, target_guid, quest_id, objective_index, amount}` - a
      QuestAdvanceObjective effect (0x2A) hit a unit: that player's quest objective at
      that index of the quest advances
    * `{:summon_mount, player_guid, effect}` - a SummonMount effect: the zone
      summons the player's mount (`BezgelorWorld.Zone.Mounts`), after ServerSpellGo
    * `{:give_schematic, player_guid, schematic_id}` - a GiveSchematic effect:
      the player learns a TradeskillSchematic2 (BezgelorWorld.Tradeskills).
    * `{:unlock_mount, player_guid, spell4_id}` - an UnlockMount effect: the
      mount spell joins the player's spells
    * `{:spec_grant, player_guid, grant}` - an UnlockActionBar (0x14),
      GiveAbilityPointsToPlayer (0x4E), UnlockInlaidAugment (0x7F) or
      GiveAugmentPowerToPlayer (0x80) effect: `grant` is `{:unlock_spec, n}`,
      `{:tier_points, n}`, `{:unlock_amp, id}` or `{:amp_power, n}`.
    * `{:appearance_effect, player_guid, kind, id}` - LearnDyeColor, UnlockPetFlair,
      UnlockVanityPet or SummonVanityPet (`:learn_dye | :unlock_pet_flair |
      :unlock_vanity_pet | :summon_vanity_pet`): `BezgelorWorld.Zone.AppearanceHooks`
    * `{:title_grant, player_guid, title_id}` - a TitleGrant effect (0x42,
      dataBits00 the CharacterTitle): the title joins the player's titles
    * `{:item_used, use}` - an item's cast executed for the first time: the item is used up
      (`BezgelorWorld.ItemUse`)
    * `{:item_used_first, use, cast_id}` - the only action of an execution that has not run yet: the
      item gives something to keep (`gives_to_keep?/1`), so it is used up now. Then `item_used/2` and
      the same execution again, or `item_missing/3`
    * `{:schedule_recharge, delay_ms, spell4_base_id, recharge_ref}` - call `recharge/5`
      after the delay if this is still the current timer
    * `{:modify_vital, guid, vital, delta}` - change a player's class resource
    * `{:vital_share, guid, vital, share}` - change a player's health, shield or class
      resource by a share of its maximum (0.04: 4%)
    * `{:rescue_heal, guid, share, spell4_id}` - the health a death save's spell gives, a share of the player's
      maximum, with a heal entry of the amount restored
    * `{:health_cost, guid, amount}` - health a player's own tick takes from it, which is no hit
      (`Spell.Transfusion`)
    * `{:heal, guid, amount}` - restore a player's health
    * `{:consume_absorb, guid, amount}` - damage the absorb shield took. Two
      ordered amounts are sent when the primary strike and Multi-Hit use different pools.
    * `{:absorb_hit, guid, amount, source}` - a player's absorb is about to take `amount` of a hit
      of `source` (sent just before its `:consume_absorb`; the absorb's procs, `Spell.Procs`)
    * `{:forced_move, guid, position}` - move a unit (Gate's blink)
    * `{:forced_move, guid, position, ms}` - a creature's own move, made in `ms` milliseconds (a charge)
    * `{:thrown, guid, delay_ms, ms}` - after the delay a player's client flies a move of the cast for so long (its
      landing costs nothing)
    * `{:teleport_unit, guid, position}` - a Teleport moves a creature within its zone
    * `{:swap_positions, caster_guid, target_guid}` - the two units change places (Spatial Shift)
    * `{:delayed_cast, delay_ms, request}` - call `cast/4` with `request` after the
      delay: a Proxy effect with its own delayTime (Leap's landing hit 700 ms after
      the jump), a player's or a creature's; or a player's Proxy effect that waits for its spell's missile
    * `{:impact, delay_ms, target_guid, actions, blocked}` - a hit the client times by the
      spell's missile or the caster's animation (`BezgelorWorld.Spell.HitTiming`): perform
      `actions` (the damage or heal, its combat log, the threat) after the delay, when the
      missile reaches `target_guid` or the swing connects, and only if that unit is still there
      and alive. `{:resolve_hit, guid, hit}` in `actions` settles damage against the target's
      current defenses and health on arrival and reports the result. `blocked` is nil or, for
      a targeted hit (`targeted_hit?/2`), what to perform when terrain covers the line at impact
      (`BezgelorWorld.Sight.clear?/3`): the player caster's Caster_Needs_LoS result.
      `{:if_jumping, guid, jumping?}` first in `actions`: they are done only if the player is in a jump
      at impact, or is not (`BezgelorWorld.Zone.Jump`)
    * `{:spawn_field_unit, field}` / `{:despawn_field_unit, guid}` - a ground-targeted cast's
      invisible unit at its point (`BezgelorWorld.Spell.FieldUnit`): create it before the
      cast's ServerSpellStart goes out (it is the cast's primary target), remove it when the
      cast ends; `{:despawn_field_unit, guid, ms}` removes it after a delay (a proxied cast
      still to come, or a circle still drawn there); `{:move_field_unit, guid, points, speed}` sends it
      along `points` at `speed` m/s (`BezgelorWorld.Spell.TravellingField`)
    * `{:summon_trap, owner_guid, trap}` - a SummonTrap effect (`BezgelorWorld.Spell.Traps`):
      the zone places the trap unit and casts its spell for the owner when a foe comes near
    * `{:summon_creature, owner_guid, summon}` - a SummonCreature effect (`BezgelorWorld.Spell.Summons`):
      the zone puts the creatures for the owner until the row's duration runs out

  Threshold (multi-tap) spells, castMethod 6 with a `thresholdTime` and
  Spell4Thresholds rows (e.g. Relentless Strikes 32078 -> 32079 -> 32080): the
  first press casts the spell and opens a window (ServerSpellThresholdStart);
  each further press inside it casts the next row's spell (parented to the
  first) and advances it (ServerSpellThresholdUpdate); after the last row, or
  when the window expires, it closes (ServerSpellThresholdClear with
  ProcessCooldown) and the first spell's cooldown starts. NexusForever has the
  packets but no logic; the flow follows the client's handlers (see
  docs/research/2026-10-10-spell-thresholds.md).

  A player cast blocked only by the global cooldown is queued (one slot per
  global cooldown channel, the latest press wins) and cast when the global
  cooldown ends, instead of being rejected. A default attack waits as well, never in a key press's place. The client expects this: it sends casts its own check reports as
  Queued (CastResult 0x13D). NexusForever rejects them (SpellGlobalCooldown), which the
  client shows as "You can't do that yet". The exceptions here, refused the same way, are an item use and a press of a
  spell whose own window is open (`window_open?/2`). A held key is pressed again by the zone
  (`Zone.Instance`, `:held_cast`): the client sends only the key going down and coming
  up.

  All times are monotonic milliseconds supplied by the caller.

  Execution (NexusForever `Spell.Execute`): place the telegraphs, select targets
  (the caster, the primary target, units inside each telegraph), run each
  Spell4Effects row on the targets its TargetFlags select, then send the combat
  logs and ServerSpellGo with the per-target effect results. Handled effects:
  Damage (8) and Proxy (26, the target casts another spell; only the caster can
  cast so far). Other effect types are skipped, as NexusForever skips effects it
  has no handler for.

  Cast methods beyond Normal and RapidTap (see `BezgelorWorld.Spell.CastMethod`):
  Channeled casts execute once per pulse and Multiphase casts once per phase
  (each with its ServerSpellGo, Multiphase ones with the phase index and the
  effects of that phase), then send ServerSpellFinish. ChargeRelease spells
  (Charged Shot) open a threshold window on the press whose stage advances
  with time (Spell4Thresholds thresholdDuration, ServerSpellThresholdUpdate);
  the release (`release/5`) or the window's end casts the stage's spell.

  Costs: Spell4 innate costs (`Vital.costs/1`) are checked when the cast starts
  and spent when it executes (each pulse of a channel; the phases of a
  multiphase cast that its SpellPhase rows mark, or its first phase that runs an
  effect when none is marked, `CastMethod.cost_phases/1`); an EMM cost spends extra and picks the
  effects (Mind Burst). A ChargeRelease stage's Spell4Thresholds row also
  carries vital costs (`Vital.threshold_costs/1`), checked when the press
  opens the window and spent as each stage is reached. Ability charges
  (`BezgelorWorld.Spell.Charges`) are used when a player starts the cast.
  Heal, Absorption, ForcedMove, ProxyRandomExclusive, ModifySpellCooldown and
  Fluff effects are in `BezgelorWorld.Spell.SupportEffects`.

  Not yet modelled: PressHold, auras (buffs, DoTs, HoTs, crowd control),
  cast prerequisites.
  """

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorProtocol.{PacketWriter, Teleport}
  alias BezgelorWorld.Zone.HealThreat
  alias BezgelorWorld.{Faction, Planes}
  alias BezgelorWorld.Zone.{ClientSideInteractions, Pets, SpeedPads, Translocate, WoundedUnits}

  alias BezgelorWorld.Spell.{
    Annihilation,
    AoeTargets,
    AuraEffects,
    CarriedBuffs,
    CastGroups,
    CastMethod,
    Charges,
    CooldownModifier,
    DamageCalculator,
    DefaultAttack,
    DesignedLinks,
    EffectCoverage,
    FieldUnit,
    FusionProbe,
    ForcedAction,
    GroundField,
    HitTiming,
    LinearProxy,
    MentalBoon,
    Missile,
    PersonalSpellModifiers,
    Prerequisite,
    Procs,
    ProxyRow,
    SettlerCampfire,
    SpellModification,
    StandingStill,
    Summons,
    SupportEffects,
    TelegraphRows,
    Tether,
    Transfusion,
    Traps,
    TravellingField,
    Unit,
    UnitEffects,
    Vital
  }

  alias BezgelorWorld.Path.SwatTools

  require Logger

  alias BezgelorProtocol.Packets.World.{
    ServerCombatLog,
    ServerSpellBuffRemove,
    ServerSpellCastResult,
    ServerSpellConfirmCast,
    ServerSpellCooldownStart,
    ServerSpellFinish,
    ServerSpellGo,
    ServerSpellInterrupted1,
    ServerSpellMissed,
    ServerSpellEffectExecute,
    ServerSpellThresholdClear,
    ServerSpellThresholdStart,
    ServerSpellThresholdUpdate,
    ServerSpellStart
  }

  # A creature's self-cast with no telegraph and no point takes its AoE targets round the creature
  # only for these spells (round_caster/2): Blade-Wind's Shock 40599 (Static Field's proxy); Wrathbone's
  # Ground and Pound 76742 / 82381 (a channel on himself, up to 5 targets in 200 m) and Super-Invulnotron's
  # Pillar - Damage 77139 (up to 20 in 200 m), which hit nobody without it (Protogames Academy, 2026-12-09);
  # and Protogames Academy's "IA Cycle - Reset Cooldowns" 76329 (each Shield and Destroy of the first
  # room's bosses proxies it on the boss: AoE constraints 517, 360 degrees, 200 m, 5 targets, so the
  # group's cooldowns reset as the cast begins). Ruins of Kel Voreth: Trogun's Surge of Primal Fire 58767 (proxied
  # by his Clobber / Smash / Volcanic Strike while he carries Essence of Primal Fire: AoE constraints 566, 360
  # degrees, 0-200 m, 40 targets; a community tester saw it hit for about 2k next to his swing).
  # ... and the Bruiser Bot's Blitz ("Blitz damage", tiers 1-9: 5 targets within 5 m of it),
  # and the heal of the Esper's Companion, Companionship 42223 (AoE constraints 789: 360 degrees, 60 m, the
  # 1 ally missing the most health), which its pet casts.
  @round_caster_spells [40_599, 76_742, 82_381, 77_139, 76_329, 58_767, 51_322, 42_223] ++ Enum.to_list(56_367..56_374)

  # The same for a player's spell: the pulse of the Rage Logic speeders' shield, 35859 (35858 proxies it on the rider
  # every 0.25 s for 6 s). It has no telegraph, only AoE constraints 263: 90 degrees ahead, 8 m, 10 targets. It hit nobody.
  @pulse_round_player_spells [35_859]

  # A unit such a pulse took is not taken again for this long, by the same rider. The pulses come every 0.25 s, but in a
  # retail recording an Overseerbot in the shield lost a pulse's 588 health only every 0.6 to 1 s, each time after it had
  # been thrown back (https://www.youtube.com/watch?v=FTnnJb4gIVo&t=356s). The client's data does not say why: designed.
  @pulse_pause_ms 750

  # CastResult (NexusForever Game.Static/Spell/CastResult.cs)
  @cast_result_spell_unknown 0x04
  @cast_result_spell_cancelled 0x06
  @cast_result_spell_already_casting 0x0D
  @cast_result_spell_global_cooldown 0x0E
  @cast_result_spell_cooldown 0x0F
  # Spell4CastResult.tbl: Prereq_CasterCast and Prereq_TargetCast.
  @cast_result_prereq_caster_cast 0x97
  @cast_result_prereq_target_cast 0x119
  # SpellCastResult SpellPrerequisites
  @cast_result_spell_prerequisites 0x11
  # CasterMovement is 0x22 (WildStar64.exe 0x14053e1b0 removes all of a spell's telegraphs
  # for this result only; 0x16 is ItemBad in the client's and NexusForever's lists).
  @cast_result_caster_movement 0x22
  # TargetUnknown (NexusForever CastResult 0x5A): the unit the cast names is not in the world.
  @cast_result_target_unknown 0x5A
  @cast_result_spell_no_charges 0xB6
  # Caster_Needs_LoS (Spell4CastResult 166, NexusForever CasterNeedsLoS): the client shows
  # "Your target must be within line of sight" (Spell4CastResult localizedTextIdDisplayText
  # 484592) through its cast-failure display (0x1405a5010 -> 0x1403a12a0).
  @cast_result_caster_needs_los 0xA6
  # TargetRangeMax (Spell4CastResult 105): "Target too far" (localizedTextIdDisplayText 119775).
  @cast_result_target_range_max 0x69
  # CastResult ClientSideInteractionFail (NexusForever CastResult 0x92)
  @cast_result_csi_fail 0x92
  # Spell4Base castMethod ClientSideInteraction: the cast waits for the
  # client's ClientSpellClientSideInteraction. Designed: a window that has not
  # started (no answer 3; the client keeps no time limit before its start) fails
  # after this long, as does a started one whose row has no time limit
  # (`ClientSideInteractions.time_limit/1`).
  @client_side_interaction 5
  @csi_open_limit_ms 120_000

  # SpellEffectTargetFlags
  @target_caster 0x01
  @target_primary 0x02
  @target_telegraph 0x04

  # SpellEffectType
  @effect_vital_modifier 0x01
  @effect_sap_vital 0x1E
  # SapVital dataBits00: Health.
  @vital_health 1
  @vital_shield 3
  @effect_damage_shields 0x8A
  @effect_damage 0x08
  # Heal (Spell.SupportEffects): a cast's damage or heal effect that selected no target is logged.
  @effect_heal 0x0A
  @effect_unit_property_modifier 0x0B
  @effect_modify_interrupt_armor 0x34
  @effect_heal_shields 0x76
  @effect_transference 0x05
  # Damage, DistanceDependentDamage and Transference: what a damage immunity (SpellEffectImmunity
  # dataBits00 8, "Immune to Damage") is shown for.
  @damage_types [@effect_damage, 0x0C, @effect_transference]
  # HousingPlantSeed: dataBits00 the plant sown in the garden ground it lands on.
  @effect_housing_plant_seed 135
  @effect_proxy 0x1A
  @effect_proxy_random_exclusive 0x60
  # ProxyLinearAE: a spell cast at points along a line (Spell.LinearProxy).
  @effect_proxy_linear_ae 0x13
  # DistributedDamage: a Damage its targets share (`dispatch_effect/6`).
  @effect_distributed_damage 0x21
  # Effect types the client logs from a spell result (factory 0x140718120).
  @client_hit_results [0x08, 0x0C, 0x21, 0x8A]
  # Resurrect (NexusForever HandleEffectResurrect): the dead player it hits is
  # offered a resurrection by the caster; dataBits00 is the health fraction as
  # a float (0.25 for the class resurrection spells 30330, 42838-42840).
  @effect_resurrect 0x10
  @effect_quest_advance_objective 0x2A
  # Activate: on every activate spell of a unit (Spell4IdActivate00..03 of
  # Creature2: 8,194 of 8,658 spells have the row, always on the primary target,
  # targetFlags 2). When the spell succeeds on the unit, the unit was used.
  @effect_activate 0x07
  @fluff 0x11
  @incendiary_grenade_activate 43_805
  # Spell4Visual 6562 attaches VisualEffect 9280 to the shack for 2 seconds.
  @incendiary_grenade_visual_ms 2_000
  @effect_pet_cast_spell 0x6F
  @effect_teleport 0x41
  @effect_rapid_transport 0x8B
  @effect_npc_force_ai_movement 117
  # HousingTeleport (NexusForever SpellEffectType 0x16, no handler): Recall -
  # House (Spell4 49882 / 38408) takes the caster to its residence.
  @effect_housing_teleport 0x16
  # HousingEscape (0x74, no handler in NexusForever): EscapeHouse (Spell4 41323,
  # the housing bar's Escape) takes the caster out of the residence.
  @effect_housing_escape 0x74
  # SupportStuck (130): the unstuck kills its caster; dataBits00 (a float) is 1.0 for the free one.
  @effect_support_stuck 130
  @effect_modify_spell_cooldown 0x49
  @effect_threat_modification 0x2E
  @effect_threat_transfer 0x2F
  @effect_summon_mount 0x24
  # SummonVehicle (SpellEffectType 6): dataBits00 Creature2, dataBits01 UnitVehicle, the same
  # layout as SummonMount. A quest unit's activate spell uses it for its ride (Storm the Gates,
  # 4670: the Mark IX Rocket Bike, activate spell 39310, Creature2 22404 on UnitVehicle 317).
  @effect_summon_vehicle 0x06
  @effect_unlock_mount 0x7D
  # GiveSchematic (NexusForever SpellEffectType 0x26): dataBits00 the TradeskillSchematic2
  @effect_give_schematic 0x26
  @effect_title_grant 0x42
  # AchievementAdvance: dataBits00 is the Achievement, dataBits01 the progress
  # (0 in two rows: one step); the player it hits advances it (Progress.Engine).
  @effect_achievement_advance 0x5C
  # GiveItemToPlayer: dataBits00 is the Item2, dataBits01 the count (at least one).
  @effect_give_item_to_player 0x2B
  # AddSpell: the player it hits learns Spell4 dataBits00 (the Riding Licenses' Riding Skill
  # passives); Disembark: the player it hits leaves its mount.
  @effect_add_spell 0x39
  @effect_disembark 0x84

  # PathXpModify: the player it hits gains dataBits00 path experience.
  @effect_path_xp_modify 0x5D
  # ModifyRestedXP: the player it hits gains dataBits00 (a float) levels' worth of rest experience.
  @effect_modify_rested_xp 0x86
  # Limited Action Set progress: UnlockActionBar (dataBits00 the action set; the
  # "Class - Action Set N Unlock" spells), GiveAbilityPointsToPlayer (dataBits00
  # tier points), UnlockInlaidAugment (dataBits00 the AMP), GiveAugmentPowerToPlayer
  # (dataBits00 AMP power; the AMP Power Upgrade items' Spell4 67476).
  @effect_unlock_action_bar 0x14
  @effect_give_ability_points 0x4E
  @effect_unlock_inlaid_augment 0x7F
  @effect_give_augment_power 0x80
  # ReputationModify: with dataBits02 1 the player gains the reputation (`AuraEffects`).
  @effect_reputation_modify 0x25
  # Appearance effects (BezgelorWorld.Zone.AppearanceHooks): dyes, pet flair, vanity pets.
  @effect_learn_dye_color 0x6E
  @effect_unlock_pet_flair 0x7B
  @effect_unlock_vanity_pet 0x88
  @effect_summon_vanity_pet 0x89
  @appearance_effects %{
    @effect_learn_dye_color => :learn_dye,
    @effect_unlock_pet_flair => :unlock_pet_flair,
    @effect_unlock_vanity_pet => :unlock_vanity_pet,
    @effect_summon_vanity_pet => :summon_vanity_pet
  }
  # What a player keeps for good (`gives_to_keep?/1`).
  @kept_effects [
    @effect_unlock_mount,
    @effect_give_schematic,
    @effect_title_grant,
    @effect_achievement_advance,
    @effect_give_item_to_player,
    @effect_add_spell,
    @effect_path_xp_modify,
    @effect_modify_rested_xp,
    @effect_unlock_action_bar,
    @effect_give_ability_points,
    @effect_unlock_inlaid_augment,
    @effect_give_augment_power,
    @effect_learn_dye_color,
    @effect_unlock_pet_flair,
    @effect_unlock_vanity_pet,
    @effect_housing_plant_seed
  ]

  # Tier 8 Shield Surge's heal, after its capacity proxy (Spell4Effects).
  @shield_surge_heal_effect 208_359

  # CombatResult
  @combat_result_avoid 0
  @combat_result_critical 1
  @combat_result_hit 2

  # Units are searched this far beyond a telegraph's own radius (hit radii and
  # the 3D distance used by the creature search).
  @search_margin 20.0

  # Times are monotonic ms, which are usually negative on the BEAM: "no cooldown"
  # is nil / absent, never 0.
  # GlobalCooldownEnum: the abilities' shared global cooldown, a channel of its own, none (see `blocking_channel/1`).
  @gcd_abilities 0
  @gcd_own 2
  @gcd_none 3

  # How long after the last click a default attack may still wait (`queue_attack/5`; designed: the client resends a
  # held button about every 380 ms and says nothing when it is let go).
  @attack_waits_ms 1_500

  defstruct global_cooldowns: %{},
            cooldowns: %{},
            shared_cooldowns: %{},
            shared_cooldown_resets: %{},
            pending: %{},
            queued: %{},
            thresholds: %{},
            charges: %{},
            finishing: %{},
            activated: [],
            cooldown_links: %{},
            pulsed: %{},
            pressed_at: nil,
            struck_at: nil,
            stray_releases: %{},
            blinked: nil

  @type t :: %__MODULE__{
          global_cooldowns: %{(channel() | :empty_swing) => integer()},
          cooldowns: %{non_neg_integer() => integer()},
          shared_cooldowns: %{pos_integer() => {pos_integer(), integer()}},
          # {shared cooldown, the Spell4 that holds it at zero} => until
          shared_cooldown_resets: %{{pos_integer(), pos_integer()} => integer()},
          pending: %{pos_integer() => map()},
          queued: %{channel() => request()},
          thresholds: %{non_neg_integer() => map()},
          charges: %{non_neg_integer() => map()},
          finishing: %{pos_integer() => finishing()},
          activated: [{pos_integer(), non_neg_integer()}],
          cooldown_links: %{non_neg_integer() => non_neg_integer()},
          pulsed: %{pos_integer() => integer()},
          # when the last cast began that the player started (not a proc's, a proxy's or a script's)
          pressed_at: integer() | nil,
          # when an execution last struck a hostile unit while the zone had the player out of combat (`strikes?/5`)
          struck_at: integer() | nil,
          stray_releases: %{non_neg_integer() => integer()},
          # the caster's last step too long to be a run, and when (`note_blink/2`)
          blinked: {integer(), {number(), number(), number()}} | nil
        }

  @typedoc """
  A cast whose last execution ran (or that opened a threshold window) and that
  hasn't had its ServerSpellFinish yet: `due` once its effects have run their course and
  its auras are gone, `held` while a threshold window it opened is open, `children` the
  casts it proxied that haven't finished, `impact_results` results that still need the cast
  on the client, `on_hit` proxies waiting for the first landed damage, `parent` the cast
  that proxied it, `aura_targets` units it put auras on, `outlived` a multiphase cast or a field that waits for them, `over`
  once it waits for nothing else, `field` it is a ChanneledField (`holds_unit?/1`),
  `standing` a field that takes who walks into it until its time is up (`stand_field/10`),
  `aura_wait` its own effects are over and an aura of it still lasts (set by `Zone.SpellFinish.due/4`).
  """
  @type finishing :: %{
          required(:due) => boolean(),
          required(:held) => boolean(),
          required(:children) => non_neg_integer(),
          optional(:impact_results) => non_neg_integer(),
          optional(:on_hit) => [map()],
          required(:parent) => pos_integer() | nil,
          optional(:aura_targets) => [non_neg_integer()],
          optional(:outlived) => boolean(),
          optional(:over) => boolean(),
          optional(:field) => boolean(),
          optional(:aura_wait) => boolean(),
          optional(:standing) => map()
        }

  @typedoc """
  A movement for `moved/3`: the time (monotonic ms), where the caster stood before and after it,
  optionally a function `carried.(unit_id) :: boolean` that says the player is carried by water
  and still within reach of the unit it is using (`Zone.Carried`), and optionally a map of what
  the log should say of the caster (`swimming`, `flags`).
  """
  @type motion ::
          {integer(), {number(), number(), number()}, {number(), number(), number()}}
          | {integer(), {number(), number(), number()}, {number(), number(), number()},
             (non_neg_integer() -> boolean()) | nil}
          | {integer(), {number(), number(), number()}, {number(), number(), number()},
             (non_neg_integer() -> boolean()) | nil, map()}

  @typedoc """
  A global cooldown channel (GlobalCooldownEnum); in `queued` also `:attack`, where a default attack
  waits when a key press has its channel's place (`queue_attack/5`).
  """
  @type channel :: non_neg_integer() | :attack

  @type request :: %{
          required(:spell4_base_id) => non_neg_integer(),
          optional(:tier) => pos_integer(),
          optional(:target_id) => non_neg_integer(),
          optional(:client_cast_id) => non_neg_integer(),
          optional(:confirm_cast) => boolean(),
          optional(:charge_key) => :hold | :toggle,
          optional(:spell4_id) => non_neg_integer(),
          optional(:periodic_origin) => boolean(),
          optional(:default_attack) => non_neg_integer() | nil,
          optional(:check_caster_state) => boolean(),
          optional(:refuse_on_global_cooldown) => boolean(),
          optional(:single_press) => boolean(),
          optional(:ground_position) => {number(), number(), number()},
          optional(:place_field_unit) => boolean(),
          optional(:point_ahead) => {float(), float(), float()},
          optional(:origin_unit) => %{
            guid: non_neg_integer(),
            position: {number(), number(), number()}
          },
          optional(:instant) => boolean(),
          optional(:proxy_point) => %{position: {number(), number(), number()}, yaw: number()}
        }

  @typedoc "The spell of a hit: the Spell4 whose effect landed and the cast its chain began with (0: not known)."
  @type source :: %{
          required(:spell4_id) => non_neg_integer(),
          required(:root_spell4_id) => non_neg_integer(),
          optional(:cast_root) => pos_integer(),
          optional(:landed_again?) => true,
          optional(:opener) => opener()
        }

  @typedoc """
  The stealth a cast broke as it started: its caster, and the spells the caster held only while
  stealthed (`Procs.stealth_spells/2`). The cast's effects and its hits' procs read it (`opener/4`).
  """
  @type opener :: %{caster: non_neg_integer(), spells: [non_neg_integer()]}

  @type action ::
          {:to_caster, atom(), binary()}
          | {:to_all, atom(), binary()}
          | {:to_others, atom(), binary()}
          | {:schedule, non_neg_integer(), pos_integer()}
          | {:schedule_finish, non_neg_integer(), pos_integer()}
          | {:cast_over, pos_integer()}
          | {:late_finish, binary()}
          | {:hold_facing, float()}
          | {:damage, non_neg_integer(), non_neg_integer(), source()}
          | {:node_refused, non_neg_integer(), non_neg_integer(), atom()}
          | {:modify_vital, non_neg_integer(), non_neg_integer(), integer()}
          | {:vital_share, non_neg_integer(), non_neg_integer(), float()}
          | {:rescue_heal, non_neg_integer(), float(), non_neg_integer()}
          | {:health_cost, non_neg_integer(), non_neg_integer()}
          | {:sap_vital, non_neg_integer(), non_neg_integer(), float()}
          | {:drain_shield, non_neg_integer(), pos_integer()}
          | {:schedule_queued, non_neg_integer(), channel()}
          | {:schedule_threshold, non_neg_integer(), non_neg_integer()}
          | {:spell_success, non_neg_integer(), [non_neg_integer()]}
          | {:cast_executed, non_neg_integer()}
          | {:cast_landed, non_neg_integer(), non_neg_integer()}
          | {:actuators_spent, non_neg_integer()}
          | {:actuators_consumed, non_neg_integer()}
          | {:cast_settled, pos_integer()}
          | {:spell_completed, non_neg_integer(), [non_neg_integer()]}
          | {:quest_advance_step, non_neg_integer(), non_neg_integer(), non_neg_integer(),
             pos_integer()}
          | {:quest_advance_by_unit, non_neg_integer(), non_neg_integer(), non_neg_integer(),
             pos_integer(), non_neg_integer()}
          | {:unit_activated, non_neg_integer(), non_neg_integer()}
          | {:unit_activated, non_neg_integer(), non_neg_integer(), pos_integer()}
          | {:set_busy, non_neg_integer(), boolean(), non_neg_integer()}
          | {:despawn_unit, non_neg_integer(), non_neg_integer()}
          | {:fuel_tank_blast, non_neg_integer()}
          | {:title_grant, non_neg_integer(), non_neg_integer()}
          | {:appearance_effect, non_neg_integer(), atom(),
             non_neg_integer() | {non_neg_integer(), pos_integer()}}
          | {:schedule_recharge, non_neg_integer(), non_neg_integer(), reference()}
          | {:heal, non_neg_integer(), non_neg_integer()}
          | {:dealt_multi_heal, non_neg_integer(), non_neg_integer(), source()}
          | {:consume_absorb, non_neg_integer(), non_neg_integer() | [pos_integer()]}
          | {:absorb_hit, non_neg_integer(), pos_integer(), source()}
          | {:forced_move, non_neg_integer(), tuple()}
          | {:forced_move, non_neg_integer(), tuple(), pos_integer()}
          | {:thrown, non_neg_integer(), non_neg_integer(), non_neg_integer()}
          | {:teleport_unit, non_neg_integer(), tuple()}
          | {:swap_positions, non_neg_integer(), non_neg_integer()}
          | {:delayed_cast, non_neg_integer(), map()}
          | {:impact, non_neg_integer(), non_neg_integer(), [tuple()], [tuple()] | nil}
          | {:fly_field_unit, non_neg_integer(), tuple(), pos_integer()}
          | {:spawn_field_unit, FieldUnit.t()}
          | {:despawn_field_unit, non_neg_integer()}
          | {:despawn_field_unit, non_neg_integer(), pos_integer()}
          | {:move_field_unit, non_neg_integer(), [tuple()], float()}
          | {:summon_trap, non_neg_integer(), map()}
          | {:summon_creature, non_neg_integer(), map()}
          | {:item_used, map()}
          | {:item_used_first, map(), pos_integer()}
          | {:progression_item_used, map(), term(), map()}

  @typedoc """
  How execution sees the world: `units_near.(position, radius)` returns candidate
  units (`BezgelorWorld.Spell.Unit` maps) and `unit.(guid)` one unit or nil.
  `units_near_where.(position, radius, keep?)`, when given, is `units_near` filtered by
  `keep?`, which reads only a unit's `guid`, `position`, `hit_radius`, `field_unit?` and, by
  `Unit.shown_to_caster?/2`, `spawn_def`. `in_view.(guid, position)` names the players on their own feet that have that
  creature, standing there, in view, a `MapSet` of guids. `aura_casts.(guid, spell4_id, caster_guid)` lists the unit's auras of
  a spell that one from that caster shares a place with (`Spell.Auras.one_place?/3`), each `%{cast_id, ticks?}`.
  `random` (C# `Random.Next` semantics) and `effect_id` let tests fix the
  damage rolls and effect ids.
  """
  @type world :: %{
          optional(:units_near) => (tuple(), float() -> [map()]),
          optional(:units_near_where) => (tuple(), float(), (map() -> boolean()) -> [map()]),
          optional(:nearest_where) => (tuple(), float(), (map() -> boolean()) -> map() | nil),
          optional(:unit) => (non_neg_integer() -> map() | nil),
          optional(:in_view) => (non_neg_integer(), tuple() -> MapSet.t(non_neg_integer())),
          optional(:aura_casts) => (non_neg_integer(), non_neg_integer(), non_neg_integer() ->
                                      [%{cast_id: non_neg_integer() | nil, ticks?: boolean()}]),
          optional(:footing) => (non_neg_integer() -> :ground | :air | :carried | :swimming),
          optional(:random) => (integer(), integer() -> integer()),
          optional(:effect_id) => (-> non_neg_integer())
        }

  @doc "New, idle caster."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc """
  A caster with spell cooldowns carried over from another zone instance
  (`%{spell4_id => remaining_ms}`): NexusForever's SpellManager belongs to the
  player, so cooldowns survive a teleport.
  """
  @spec with_cooldowns(t(), %{non_neg_integer() => non_neg_integer()}, integer()) :: t()
  def with_cooldowns(%__MODULE__{} = caster, remaining, now) do
    cooldowns = for {id, ms} <- remaining, ms > 0, into: caster.cooldowns, do: {id, now + ms}
    %{caster | cooldowns: cooldowns}
  end

  @doc "Spell cooldowns still running at `now`: `%{spell4_id => remaining_ms}`."
  @spec remaining_cooldowns(t(), integer()) :: %{non_neg_integer() => pos_integer()}
  def remaining_cooldowns(%__MODULE__{cooldowns: cooldowns}, now) do
    for {id, until} <- cooldowns, until > now, into: %{}, do: {id, until - now}
  end

  @doc "End all personal and shared timers and return the source and group of each live timer."
  @spec reset_cooldowns(t(), integer()) :: {t(), [{non_neg_integer(), pos_integer() | nil}]}
  def reset_cooldowns(%__MODULE__{} = caster, now) do
    personal = for {id, until} <- Enum.sort(caster.cooldowns), until > now, do: {id, nil}

    shared =
      for {group, {id, until}} <- Enum.sort(caster.shared_cooldowns), until > now, do: {id, group}

    {%{caster | cooldowns: %{}, shared_cooldowns: %{}, cooldown_links: %{}}, personal ++ shared}
  end

  @doc """
  A creature gave up its fight (it evades): its cooldowns, shared cooldowns and charges start anew ("All cooldowns on
  NPC's should now be properly being cleared on evasion", PN-09/29/2015). Everything else stays, the casts whose
  ServerSpellFinish is still to come (`finishing/1`) above all: the client drops a spell object for nothing else.
  """
  @spec evaded(t()) :: t()
  def evaded(%__MODULE__{} = caster),
    do: %{caster | cooldowns: %{}, shared_cooldowns: %{}, cooldown_links: %{}, charges: %{}}

  @doc "Shared cooldowns still running at now, by group with their source Spell4 and remaining ms."
  @spec remaining_shared_cooldowns(t(), integer()) :: %{pos_integer() => {pos_integer(), pos_integer()}}
  def remaining_shared_cooldowns(%__MODULE__{shared_cooldowns: cooldowns}, now) do
    for {id, {source, until}} <- cooldowns, until > now, into: %{}, do: {id, {source, until - now}}
  end

  @doc "Restore shared cooldowns carried over from another map."
  @spec with_shared_cooldowns(t(), %{pos_integer() => {pos_integer(), non_neg_integer()}}, integer()) ::
          t()
  def with_shared_cooldowns(%__MODULE__{} = caster, remaining, now) do
    cooldowns =
      for {id, {source, ms}} <- remaining, ms > 0, into: caster.shared_cooldowns,
          do: {id, {source, now + ms}}

    %{caster | shared_cooldowns: cooldowns}
  end

  @doc "Is a cast for the item use `key` (`%{guid: item guid, ...}`) still waiting to execute?"
  @spec item_use_pending?(t(), term()) :: boolean()
  def item_use_pending?(%__MODULE__{pending: pending}, key) do
    Enum.any?(pending, fn {_id, cast} -> match?(%{guid: ^key}, Map.get(cast, :item_use)) end)
  end

  @doc "CastResult codes used by this module."
  def cast_results do
    %{
      spell_unknown: @cast_result_spell_unknown,
      spell_cancelled: @cast_result_spell_cancelled,
      spell_already_casting: @cast_result_spell_already_casting,
      spell_global_cooldown: @cast_result_spell_global_cooldown,
      spell_cooldown: @cast_result_spell_cooldown,
      caster_movement: @cast_result_caster_movement,
      spell_no_charges: @cast_result_spell_no_charges
    }
  end

  @doc """
  Start casting. `unit` is the caster's entity (guid, position, rotation).
  `world` supplies a lookup for a spell's explicit target.
  Returns the new state and the actions to perform.
  """
  @spec cast(t(), request(), map(), integer(), world()) :: {t(), [action()]}
  def cast(caster, request, unit, now, world \\ %{})

  # A ClientCastSpell for a ChargeRelease ability says only that its key did something: the packet
  # of the press and that of the release are the same (`charge_key`, see `CastSpellHandler`). With
  # `:toggle` each tap sends one; with `:hold` the key going down sends one and its release another.
  # The state of the ability tells which this is.
  def cast(%__MODULE__{} = caster, %{charge_key: key} = request, unit, now, world) do
    request = Map.delete(request, :charge_key)
    base = Map.get(request, :spell4_base_id)
    client_cast_id = Map.get(request, :client_cast_id, 0)
    hold? = key == :hold

    cond do
      not charge_ability?(request) ->
        cast(caster, request, unit, now, world)

      charging?(caster, base) ->
        release(caster, base, unit, now, client_cast_id)

      hold? and key_down_queued?(caster, base) ->
        release(caster, base, unit, now, client_cast_id)

      # The key of a charge that was cancelled, or fired by itself, or whose press was refused, comes
      # up. (Answered like a press, which it is when that key's release never came: see `queue/5`.)
      hold? and Map.get(caster.stray_releases, base, now) > now ->
        {forget_stray_release(caster, base),
         drop_client_cast(client_cast_id, 0) ++ answer_charge_press(request, unit)}

      hold? ->
        request = Map.put(request, :key_down, true)
        {caster, actions} = cast(forget_stray_release(caster, base), request, unit, now, world)

        # A refused press is answered too, and its release is still to come.
        if charging?(caster, base) or key_down_queued?(caster, base),
          do: {caster, actions},
          else: {put_stray_release(caster, base, now), actions ++ answer_charge_press(request, unit)}

      true ->
        cast(forget_stray_release(caster, base), request, unit, now, world)
    end
  end

  def cast(%__MODULE__{} = caster, request, unit, now, world) do
    tier = Map.get(request, :tier, 1)
    client_cast_id = Map.get(request, :client_cast_id, 0)

    with :ok <- deferred_prerequisite(request, unit),
         :ok <- probe_out(caster, request),
         {:ok, pressed} <- fetch_spell4(request, tier),
         {:ok, switched} <- pet_switch(pressed, unit, request),
         {:ok, spell4} <- mechanic_alternate(switched, unit, request),
         # A pet switch is the button's own spell while the pet is out: its cooldown is its own.
         request = with_pressed(request, switched, spell4),
         :ok <- check_held_charge(caster, spell4, request, now),
         {:ok, spell4, cast_request, threshold} <- threshold_step(caster, spell4, request, now),
         cast_request = with_self_target(cast_request, spell4, unit),
         spell4 = apply_barrier_bonus(spell4, cast_request, unit),
         spell4 = apply_spell_mods(spell4, cast_request, unit),
         :ok <- check_threshold_costs(threshold, unit),
         :ok <- check_not_casting(caster, spell4, cast_request, threshold, now),
         :ok <- check_not_using(caster, spell4, cast_request, now),
         :ok <- triggered_target_limit(caster, spell4, cast_request, unit, world),
         :ok <- check_cast(caster, spell4, cast_request, unit, now, world) do
      cast_request =
        cast_request
        |> Map.put(:confirm_cast, confirm_cast?(cast_request, pressed, spell4))
        |> with_point_ahead(spell4, unit, world)

      {caster, cancel_actions} =
        if not user_initiated?(cast_request) and is_integer(Map.get(cast_request, :activate_unit)),
          do: cancel_pending_activation(caster, cast_request.activate_unit, unit),
          else: {caster, []}

      {caster, channel_actions} = end_channels(caster, spell4, cast_request, unit, now)

      cast_id = Map.get(cast_request, :aura_tick_of) || next_cast_id()
      {caster, actions} = start(caster, spell4, cast_request, unit, now, cast_id)
      {caster, charge_actions} = use_charge(caster, spell4, cast_request, unit, now)

      threshold =
        case threshold do
          {:open_charge, s, rows} -> {:open_charge, s, rows, cast_request}
          {:open, s, rows} -> {:open, s, rows, cast_request}
          _ -> threshold
        end

      {caster, threshold_actions} = advance_threshold(caster, threshold, cast_id, unit, now)
      {caster, passive_actions} = tier_passives(caster, spell4, cast_request, unit, now)
      {caster, probe_actions} = end_probe(caster, cast_request)

      {caster,
       cancel_actions ++
         channel_actions ++
         actions ++ charge_actions ++ threshold_actions ++ passive_actions ++ probe_actions}
    else
      # A delayed Proxy whose caster prerequisite no longer holds when it goes off casts
      # nothing (`deferred_caster_prerequisite/3`); the cast that proxied it can finish. Nor does
      # a proc held back by its limit per target (`triggered_target_limit/5`): the player pressed
      # nothing, so no CastResult says so.
      {:prerequisite_unmet, prerequisite_id} ->
        log_refused(unit, request, "prerequisite #{prerequisite_id} not met")
        release_parents(caster, [request], [])

      # A detonation of a Fusion Probe that has detonated, or went with its Medic (`end_probe/2`).
      {:probe_gone, guid} ->
        log_refused(unit, request, "Fusion Probe #{guid} is gone")
        release_parents(caster, [request], [])

      # A press while a ChargeRelease spell charges (the zone's repeat of a
      # held key): it keeps charging.
      {:ignore, _spell4_id} ->
        {caster, []}

      # A press of a spell the player is still casting (a double-tap of its key):
      # the cast goes on. The client's object for the press, if it made one, is
      # dropped by the refusal; a press with no client id (ClientCastSpellContinuous,
      # or the zone's repeat of a held key) is ignored without a word.
      {:already_casting, spell4_id} when client_cast_id > 0 ->
        result = cast_result(client_cast_id, spell4_id, @cast_result_spell_already_casting)
        release_parents(caster, [request], [result])

      {:already_casting, spell4_id} ->
        log_refused(unit, request, "already casting spell4 #{spell4_id}")
        {caster, []}

      # A press of another ability while a ChargeRelease spell is held (`check_held_charge/4`):
      # refused like a press mid-cast; a held key's resend (no client id) is dropped without a word.
      {:charging, spell4_id} when client_cast_id > 0 ->
        result = cast_result(client_cast_id, spell4_id, @cast_result_spell_already_casting)
        release_parents(caster, [request], [result])

      {:charging, spell4_id} ->
        log_refused(unit, request, "charging another spell, refused spell4 #{spell4_id}")
        {caster, []}

      :error ->
        log_refused(unit, request, "unknown spell")

        release_parents(caster, [request], [
          cast_result(client_cast_id, 0, @cast_result_spell_unknown)
        ])

      # An item use is refused on the global cooldown, not queued: the item is
      # consumed when the cast executes (BezgelorWorld.ItemUse). So is a press of the ability whose
      # own window is open (`window_open?/2`), and the second tap of the Translocate Beacon: kept, it would
      # use up the place the first has just saved.
      {:error, @cast_result_spell_global_cooldown, channel} ->
        log_refused(unit, request, "global cooldown (channel #{inspect(channel)})")

        if Map.get(request, :refuse_on_global_cooldown, false) or window_open?(caster, request) or
             Translocate.press?(request) do
          spell4_id = Map.get(request, :spell4_id, 0)

          release_parents(caster, [request], [
            cast_result(client_cast_id, spell4_id, @cast_result_spell_global_cooldown)
          ])
        else
          queue(caster, channel, request, unit, now)
        end

      # A default attack that comes too early waits (`check_default_attack/4`).
      {:attack_waits, channel, until} ->
        log_refused(unit, request, "the default attack waits #{until - now} ms")
        queue_attack(caster, channel, request, until, now)

      {:error, result, spell4_id} ->
        log_refused(
          unit,
          request,
          "CastResult 0x#{Integer.to_string(result, 16)} for spell4 #{spell4_id}"
        )

        release_parents(caster, [request], [cast_result(client_cast_id, spell4_id, result)])
    end
  end

  # The passives an ability's tier gives (`DesignedLinks.on_start/1`), put on a player with its
  # own press of the ability. A tap's tier is that of the ability's first press, its root spell.
  # A Multiphase ability's wait for its first execution (`launch_passives/4`).
  defp tier_passives(caster, spell4, request, %{type: :player} = unit, now) do
    if user_initiated?(request) and CastMethod.of(spell4) != CastMethod.multiphase() do
      root =
        case Store.get(:spells, Map.get(request, :root_spell4_id) || spell4.id) do
          {:ok, root} -> root
          _ -> spell4
        end

      root
      |> DesignedLinks.on_start()
      |> Enum.reduce({caster, []}, fn holder, {caster, acc} ->
        passive = %{spell4_id: holder, target_id: unit.guid, user_initiated: false}
        {caster, actions} = cast(caster, passive, unit, now)
        {caster, acc ++ actions}
      end)
    else
      {caster, []}
    end
  end

  defp tier_passives(caster, _spell4, _request, _unit, _now), do: {caster, []}

  # The passives a Multiphase press puts on as its first phase runs, ahead of what that phase casts.
  # Arcane Missiles launches at 500, 1000 and 1500 ms and its last missile lands up to 500 ms later:
  # its 2000 ms passives, put on with the press, ended as that missile landed.
  defp launch_passives(%{user_initiated: true, kind: :multiphase}, spell4, 0, %{type: :player} = unit),
    do: for(id <- DesignedLinks.on_start(spell4), do: %{spell4_id: id, target_id: unit.guid})

  defp launch_passives(_cast, _spell4, _index, _unit), do: []

  defp deferred_prerequisite(request, unit) do
    case Map.get(request, :caster_prerequisite, 0) do
      id when is_integer(id) and id > 0 ->
        if Prerequisite.met?(id, unit), do: :ok, else: {:prerequisite_unmet, id}

      _ ->
        :ok
    end
  end

  # A cast no player started is not held to its spell's cast prerequisites (`check_cast_prerequisites/6`),
  # but for a target prerequisite that is how often the proc may act on one target: Cheap Shot's.
  # The first cast's mark is on the target only once that cast executes: until then the cast itself, still
  # pending on the same target, holds back the next (two hits that land together).
  defp triggered_target_limit(caster, spell4, request, unit, world) do
    with false <- user_initiated?(request),
         id = Map.get(Store.get_spell4_casting(spell4.id), :prerequisiteIdTargetCast),
         true <- Prerequisite.limits_triggered_cast?(id),
         %{} = target <- cast_prerequisite_target(request, unit, world),
         true <-
           pending_on?(caster, spell4.id, target.guid) or not Prerequisite.met?(id, target, unit) do
      {:prerequisite_unmet, id}
    else
      _ -> :ok
    end
  end

  defp pending_on?(%{pending: pending}, spell4_id, target) do
    Enum.any?(pending, fn {_id, cast} ->
      match?(%{spell4: %{id: ^spell4_id}, target_id: ^target}, cast)
    end)
  end

  # A creature's own cast (a script's, its Moment of Opportunity proxy, a self cast)
  # that is refused or dropped says why at debug, since nothing else shows it.
  defp log_refused(%{type: :creature} = unit, request, why) do
    Logger.debug(
      "[Cast] creature #{Map.get(unit, :guid)} cast of #{inspect(Map.get(request, :spell4_id) || Map.get(request, :spell4_base_id))} refused: #{why}"
    )
  end

  # A press of a button of a bar the server shows (`Zone.Instance` `:bar_button`): nothing else shows
  # why the client's button did nothing.
  defp log_refused(unit, %{bar_button: true} = request, why) do
    Logger.info("[Cast] player #{Map.get(unit, :guid)} bar press of spell4 #{inspect(Map.get(request, :spell4_id))} refused: #{why}")
  end

  # (a player's use of a unit, `log_ended/4`)
  defp log_refused(%{type: :player} = unit, %{activate_unit: unit_id, spell4_id: spell4_id}, why) when is_integer(unit_id),
    do: Logger.info("[Cast] #{Map.get(unit, :guid)} use of unit #{unit_id} (spell4 #{spell4_id}) refused: #{why}")

  defp log_refused(_unit, _request, _why), do: :ok

  @doc """
  A threshold spell's window may have expired: close it (ServerSpellThresholdClear)
  and start the spell's cooldown. Ignored if it was closed or reopened since.
  """
  @spec threshold_expired(t(), non_neg_integer(), integer()) :: {t(), [action()]}
  def threshold_expired(%__MODULE__{} = caster, spell4_id, now),
    do: threshold_expired(caster, spell4_id, nil, now)

  @doc """
  A threshold timer fired (`{:schedule_threshold, ...}`). A RapidTap window
  that expired closes. A ChargeRelease window advances to the stages it has
  reached (ServerSpellThresholdUpdate) and, at its end, is released at its
  current stage as if the key were let go (`unit` is the caster; without it
  the window just closes).
  """
  @spec threshold_expired(t(), non_neg_integer(), map() | nil, integer()) :: {t(), [action()]}
  def threshold_expired(%__MODULE__{} = caster, spell4_id, unit, now) do
    case Map.get(caster.thresholds, spell4_id) do
      %{kind: :charge, expires_at: expires_at} = open when expires_at <= now ->
        caster = expect_stray_release(caster, open, now)

        if unit,
          do: fire_charge(caster, open, unit, now),
          else: close_threshold(caster, open, now)

      %{kind: :charge} = open ->
        charge_tick(caster, open, unit, now)

      %{expires_at: expires_at} = open when expires_at <= now ->
        {caster, closed} = close_threshold(caster, open, now, unit)
        {caster, linked} = unused_tap(caster, open, unit, now)
        {caster, closed ++ linked}

      _ ->
        {caster, []}
    end
  end

  # A tap window that ran out with no second press (`DesignedLinks.on_unused_tap/1`: False Retreat's
  # shorter cooldown). After the window closed, for the cooldown it changes starts there.
  defp unused_tap(caster, %{index: 0, spell4: spell4}, %{guid: guid} = unit, now) do
    for id <- DesignedLinks.on_unused_tap(spell4), reduce: {caster, []} do
      {caster, actions} ->
        request = %{
          spell4_id: id,
          target_id: guid,
          user_initiated: false,
          parent_spell4_id: spell4.id,
          root_spell4_id: spell4.id
        }

        {caster, more} = cast(caster, request, unit, now)
        {caster, actions ++ more}
    end
  end

  defp unused_tap(caster, _open, _unit, _now), do: {caster, []}

  @doc """
  The player let go of an ability's key, or tapped it a second time. A charging
  ChargeRelease spell of that Spell4Base fires at its last announced stage at once.
  While its press still waits for the global cooldown the release is kept with it: the
  charge then opens and fires its first stage when the cooldown ends, since no other
  release will come. Other releases do nothing (NexusForever ignores releases). The base
  is the one the press named (the action bar's, which a Spell Surge alternate does not
  change), falling back to the cast spell's own base.

  `client_cast_id` is the id of the ClientCastSpell that released it (0 for a
  ClientCastSpellContinuous). The client made a spell object of the stage for it, so the
  stage's cast confirms that object.
  """
  @spec release(t(), non_neg_integer(), map() | nil, integer(), non_neg_integer()) ::
          {t(), [action()]}
  def release(%__MODULE__{} = caster, spell4_base_id, unit, now, client_cast_id \\ 0) do
    case charge_of(caster, spell4_base_id) do
      {_id, open} when unit != nil -> fire_charge(caster, open, unit, now, client_cast_id)
      {_id, open} -> close_threshold(caster, open, now)
      nil -> {release_queued(caster, spell4_base_id, client_cast_id), []}
    end
  end

  # The key of a charge that is still queued came up (`released`: the packet's client id).
  defp release_queued(caster, base, client_cast_id) do
    queued =
      Map.new(caster.queued, fn {channel, request} ->
        if Map.get(request, :spell4_base_id) == base and not Map.has_key?(request, :released) and
             charge_ability?(request),
           do: {channel, Map.put(request, :released, client_cast_id)},
           else: {channel, request}
      end)

    %{caster | queued: queued}
  end

  # Is a press of a `:hold` key queued whose release has not come yet?
  defp key_down_queued?(caster, base) do
    Enum.any?(caster.queued, fn {_channel, request} ->
      Map.get(request, :spell4_base_id) == base and key_down?(request)
    end)
  end

  defp key_down?(request),
    do: Map.get(request, :key_down, false) and not Map.has_key?(request, :released)

  # How long after a charge ended without its key's release that release is still expected, for a
  # key whose press and release look the same. Past it the next packet is a new press. Designed.
  @stray_release_ms 2_000

  defp expect_stray_release(caster, %{key_down: true} = open, now),
    do: put_stray_release(caster, charge_base(open), now)

  defp expect_stray_release(caster, _open, _now), do: caster

  defp put_stray_release(caster, base, now),
    do: %{caster | stray_releases: Map.put(caster.stray_releases, base, now + @stray_release_ms)}

  defp forget_stray_release(caster, base),
    do: %{caster | stray_releases: Map.delete(caster.stray_releases, base)}

  # The client made a spell object for a ClientCastSpell that casts nothing: CastResult 0 (Ok) has
  # it drop the object (0x1405a5010) and shows no message (0x1403a12a0).
  defp drop_client_cast(id, spell4_id) when id > 0, do: [cast_result(id, spell4_id, 0)]
  defp drop_client_cast(_id, _spell4_id), do: []

  @doc "Is the ability of this press a ChargeRelease spell (Charged Shot, Vitality Burst, ...)?"
  @spec charge_ability?(request()) :: boolean()
  def charge_ability?(request) do
    case fetch_spell4(request, Map.get(request, :tier, 1)) do
      {:ok, spell4} -> CastMethod.of(spell4) == CastMethod.charge_release()
      :error -> false
    end
  end

  @doc "Whether a ChargeRelease spell pressed with that Spell4Base is charging."
  @spec charging?(t(), non_neg_integer()) :: boolean()
  def charging?(%__MODULE__{} = caster, spell4_base_id),
    do: charge_of(caster, spell4_base_id) != nil

  defp charge_of(caster, spell4_base_id) do
    Enum.find(caster.thresholds, fn {_id, open} ->
      Map.get(open, :kind) == :charge and charge_base(open) == spell4_base_id
    end)
  end

  # The Spell4Base a charge was pressed with (the bar's): a Spell Surge
  # alternate has a base of its own, but the release names the pressed one.
  defp charge_base(open) do
    Map.get(open, :base_spell4_id) || Map.get(open.spell4, :base_spell_id)
  end

  # A cast that is the pressed spell's class-mechanic alternate (a Spell Surge version) remembers the spell
  # the press named: the action bar shows that one, so its cooldown is the one the client has to be told.
  defp with_pressed(request, %{id: id}, %{id: id}), do: request

  defp with_pressed(request, %{id: pressed_id}, _alternate),
    do: Map.put(request, :pressed_spell4_id, pressed_id)

  @doc """
  The held key of `spell4_base_id` came up: forget the casts its repeats
  (`held_resend`, see `Zone.Instance`) queued behind a global cooldown. A queued
  press of the player's own stays.
  """
  @spec drop_held_resends(t(), non_neg_integer()) :: t()
  def drop_held_resends(%__MODULE__{} = caster, spell4_base_id) do
    queued =
      Map.reject(caster.queued, fn {_channel, request} ->
        Map.get(request, :held_resend) == true and
          Map.get(request, :spell4_base_id) == spell4_base_id
      end)

    %{caster | queued: queued}
  end

  @doc """
  Should the repeat of the held key of `spell4_base_id` wait (`Zone.Instance`,
  `:held_cast`)? It does while a press of the player's own is queued behind a global
  cooldown, or while the bar of a cast of another ability is still running (a cast
  that is no proxy or threshold step of another: `root_spell4_id` 0): a repeat would
  take the queued press's place, or start a cast that cuts the other one short. The
  held ability's own cast is left to `cast/4`, which knows its taps and charges. A waiting
  default attack does not hold it up: with the mouse button down as well one always waits. It has a
  place of its own, except an unarmed punch, whose place on the abilities' channel a repeat can take;
  the next click brings it back.

  It waits too while a channel the held ability's press set off through a proxy still
  runs (Flak Cannon: an instant press, 25623, whose Proxy casts the 2.5 s channel 41090):
  the channel is that ability's cast, and a repeat after the press's global cooldown
  would start a second channel beside it, since a repeat ends no channel (`end_channels/5`).
  So does the channel a default attack set off through that ability.
  """
  @spec held_repeat_waits?(t(), non_neg_integer(), integer()) :: boolean()
  def held_repeat_waits?(%__MODULE__{} = caster, spell4_base_id, now) do
    Enum.any?(caster.queued, fn {_channel, request} ->
      Map.get(request, :held_resend) != true and not default_attack?(request)
    end) or
      Enum.any?(caster.pending, fn {_id, cast} ->
        Map.get(cast, :started_at, now) + CastMethod.duration(cast.spell4) > now and
          if Map.get(cast, :root_spell4_id, 0) == 0,
            do: Map.get(cast.spell4, :base_spell_id) != spell4_base_id,
            else: proxied_channel_of?(cast, spell4_base_id)
      end)
  end

  # A Channeled cast that the ability `spell4_base_id` set off: the ability is its root spell when its key was
  # pressed, and the spell that cast it when a default attack cast the ability (the root is the attack then).
  defp proxied_channel_of?(%{spell4: spell4} = cast, spell4_base_id) do
    CastMethod.of(spell4) == CastMethod.channeled() and
      Enum.any?([:root_spell4_id, :parent_spell4_id], fn key ->
        match?({:ok, %{base_spell_id: ^spell4_base_id}}, Store.get(:spells, Map.get(cast, key, 0)))
      end)
  end

  @effect_spell_force_remove 0x50

  @doc """
  Is the pressed spell (`spell4_base_id` at its `tier`, or `spell4_id`) a toggle, one
  press turning it on and the next one off? The zone does not repeat a toggle's held key
  (`Zone.Instance`, `:held_cast`): a repeat after the cooldown would turn it off again.

  No table names toggles; they are told by their rows (designed): every row but a
  SpellForceRemove runs under a prerequisite, and a row under a caster prerequisite
  removes, itself or through the spell it proxies, what the rows under another caster
  prerequisite put on: the spell's own Spell4Base, a spell they proxy, or a spell group
  of one. Among the player abilities that is Augmented Blade and Power Link (Warrior,
  the Spell4Base and its proxy "Spell Remove"), Spell Surge (Spellslinger, group 615,
  its buff) and the three Stealths (Stalker, "Stealth - Cancel" takes "Stealth - On"),
  at every tier. A spell that also does something unconditionally (Smackdown's counter,
  Quick Draw's refresh) is no toggle.
  """
  @spec toggle?(request()) :: boolean()
  def toggle?(request) do
    case fetch_spell4(request, Map.get(request, :tier, 1)) do
      {:ok, spell4} -> toggle_rows?(spell4, Store.get_spell4_effects(spell4.id))
      :error -> false
    end
  end

  defp toggle_rows?(spell4, rows) do
    Enum.all?(rows, &(effect_type(&1) == @effect_spell_force_remove or gated?(&1))) and
      Enum.any?(rows, fn row ->
        p = caster_prerequisite(row)

        p > 0 and
          (turns_off?(row, spell4, rows, p) or
             (effect_type(row) == @effect_proxy and
                Enum.any?(
                  Store.get_spell4_effects(ProxyRow.spell(row)),
                  &turns_off?(&1, spell4, rows, p)
                )))
      end)
  end

  # A SpellForceRemove row under caster prerequisite `p` that takes what the rows under
  # another caster prerequisite put on (dataBits00 1 a group, 2 a Spell4, 3 a Spell4Base).
  defp turns_off?(row, spell4, rows, p) do
    on = Enum.filter(rows, &(caster_prerequisite(&1) not in [0, p]))
    off = Enum.filter(rows, &(caster_prerequisite(&1) == p))
    put_on = MapSet.difference(MapSet.new([spell4.id | proxied(on)]), MapSet.new(proxied(off)))
    object = Map.get(row, :dataBits01, 0)

    effect_type(row) == @effect_spell_force_remove and on != [] and
      case Map.get(row, :dataBits00, 0) do
        3 -> object == Map.get(spell4, :base_spell_id)
        2 -> object in put_on
        1 -> Enum.any?(put_on, &(object in Store.get_spell4_groups(&1)))
        _ -> false
      end
  end

  defp proxied(rows),
    do: for(row <- rows, effect_type(row) == @effect_proxy, do: ProxyRow.spell(row))

  defp effect_type(row), do: Map.get(row, :effectType, 0)
  defp caster_prerequisite(row), do: Map.get(row, :prerequisiteIdCasterApply, 0) || 0

  defp gated?(row),
    do: caster_prerequisite(row) > 0 or (Map.get(row, :prerequisiteIdTargetApply, 0) || 0) > 0

  @doc """
  An ability charge's recharge timer fired (`{:schedule_recharge, ...}`). `unit` is the caster's:
  its cooldown reduction scales the next recharge.
  """
  @spec recharge(t(), non_neg_integer(), integer(), map() | nil, map() | nil) :: {t(), [action()]}
  def recharge(%__MODULE__{} = caster, base, now, tiers \\ nil, unit \\ nil) do
    with %{spell4_id: last} <- Map.get(caster.charges, base),
         {{:ok, spell4}, publish?} <- charge_recharge_spell(base, last, tiers) do
      {charges, actions} =
        Charges.recharge(caster.charges, spell4, now, publish?, cooldown_reduction(unit))

      {%{caster | charges: charges}, actions}
    else
      _ -> {caster, []}
    end
  end

  @doc "Restore pools carried through a map change before sending their entry counts."
  @spec resume_charges(t(), map(), map(), integer()) :: {t(), [action()]}
  def resume_charges(%__MODULE__{} = caster, charges, tiers, now) do
    {charges, actions} =
      Enum.reduce(charges, {charges, []}, fn {base, %{spell4_id: last}}, {charges, actions} ->
        case charge_recharge_spell(base, last, tiers) do
          {{:ok, spell4}, _} ->
            {charges, timer} = Charges.resume(charges, spell4, now)
            {charges, timer ++ actions}

          {:error, _} ->
            {Map.delete(charges, base), actions}
        end
      end)

    {%{caster | charges: charges}, actions}
  end

  defp charge_recharge_spell(_base, last, nil), do: {Store.get(:spells, last), true}

  defp charge_recharge_spell(base, last, tiers) do
    with {:ok, spell4} <- charge_rank(base, tiers),
         true <- Charges.max(spell4) > 0 do
      {{:ok, spell4}, true}
    else
      _ -> {Store.get(:spells, last), false}
    end
  end

  defp charge_rank(base, tiers), do: Store.get_spell4_for_tier(base, Map.get(tiers, base, 1))

  @doc "Apply a reward spell's unconditional self charge effects without starting a cast."
  @spec apply_charge_reward(t(), non_neg_integer(), map()) :: {t(), [action()]}
  def apply_charge_reward(%__MODULE__{} = caster, spell4_id, tiers) do
    mods =
      for %{targetFlags: 1} = effect <- Store.get_spell4_effects(spell4_id),
          not gated?(effect),
          mod = SupportEffects.charge_modifier(effect) do
        EffectCoverage.record(effect)
        mod
      end

    modify_charges(caster, mods, tiers)
  end

  defp modify_charges(caster, mods, tiers) do
    Enum.reduce(mods, {caster, []}, fn {:modify_charges, base, delta}, {caster, acc} ->
      case charge_rank(base, tiers) do
        {:ok, spell4} ->
          {charges, actions} = Charges.add(caster.charges, spell4, delta)
          {%{caster | charges: charges}, acc ++ actions}

        :error ->
          {caster, acc}
      end
    end)
  end

  @doc "Charges left on an ability (its maximum when unused, 0 without charges)."
  @spec charges_left(t(), map()) :: non_neg_integer()
  def charges_left(%__MODULE__{charges: charges}, spell4), do: Charges.count(charges, spell4)

  @doc """
  The global cooldown `channel` a queued cast was waiting for has ended: cast it
  (it's queued again if the global cooldown was extended meanwhile).
  """
  @spec cast_queued(t(), channel(), map(), integer(), world()) :: {t(), [action()]}
  def cast_queued(%__MODULE__{} = caster, channel, unit, now, world \\ %{}) do
    case Map.pop(caster.queued, channel) do
      {nil, _} ->
        {caster, []}

      {request, queued} ->
        caster = %{caster | queued: queued}

        # The attack may have changed cooldown channels. Don't let an old
        # default-attack press replace an ability queued on the new channel.
        cond do
          stale_default_attack?(request, unit) or now - Map.get(request, :clicked_at, now) > @attack_waits_ms ->
            {caster, []}

          # A key press whose wait is over goes first, whichever of the two timers fires first.
          default_attack?(request) and key_press_waits?(caster) and
              not active?(Map.get(caster.global_cooldowns, @gcd_abilities), now) ->
            {caster, pressed} = cast_queued(caster, @gcd_abilities, unit, now, world)
            {caster, attacked} = cast_waited(caster, request, unit, now, world)
            {caster, pressed ++ attacked}

          true ->
            cast_waited(caster, request, unit, now, world)
        end
    end
  end

  # A charge whose key came up while it waited: open it, then release it at once (its first stage).
  # Still blocked, it is queued again with its release; refused, the release goes with it.
  defp cast_waited(caster, %{released: client_cast_id} = request, unit, now, world) do
    base = request.spell4_base_id
    {caster, opened} = cast(caster, Map.delete(request, :released), unit, now, world)

    # What opening it cost is not on `unit` yet.
    unit = Enum.reduce(opened, unit, &pay_threshold_debit(&1, &2))
    waiting? = not charging?(caster, base) and key_queued?(caster, base)
    {caster, fired} = release(caster, base, unit, now, if(waiting?, do: client_cast_id, else: 0))

    # The client made the release's object with no window open: it is of the root spell, not of the
    # stage, so the stage does not confirm it.
    dropped = if waiting?, do: [], else: drop_client_cast(client_cast_id, 0)
    {caster, dropped ++ opened ++ fired}
  end

  defp cast_waited(caster, request, unit, now, world), do: cast(caster, request, unit, now, world)

  defp key_queued?(caster, base),
    do: Enum.any?(caster.queued, fn {_channel, r} -> Map.get(r, :spell4_base_id) == base end)

  defp pay_threshold_debit({:modify_vital, guid, _, _} = debit, %{guid: guid} = unit),
    do: project_threshold_debit(debit, unit)

  defp pay_threshold_debit(_action, unit), do: unit

  defp stale_default_attack?(%{default_attack: normal, spell4_id: selected}, unit),
    do: DefaultAttack.for_cast(normal, unit) != selected

  defp stale_default_attack?(_request, _unit), do: false

  @doc "When global cooldown `channel` ends (nil if it isn't running)."
  @spec global_cooldown_until(t(), channel()) :: integer() | nil
  def global_cooldown_until(%__MODULE__{} = caster, channel \\ 0),
    do: Map.get(caster.global_cooldowns, channel)

  # -- thresholds ----------------------------------------------------------------

  # What a press of `spell4` casts: with its threshold window open, the next
  # Spell4Thresholds row's spell (parented to it); otherwise the spell itself,
  # opening a window if it's a threshold spell. Returns the threshold step to
  # apply once the cast starts. A `single_press` cast opens no window: the Stalker's
  # clone's Slash (38984) carries the player's Shred row, whose second press is "Shred -
  # 2nd hit" (38766); its tooltip gives the clone the slash each time.
  defp threshold_step(_caster, spell4, %{single_press: true} = request, _now),
    do: {:ok, spell4, request, nil}

  defp threshold_step(caster, spell4, request, now) do
    case Map.get(caster.thresholds, spell4.id) || other_version_chain(caster, spell4, request, now) do
      %{kind: :charge} ->
        {:ignore, spell4.id}

      %{expires_at: expires_at, index: index, rows: rows} = open when expires_at > now ->
        row = Enum.at(rows, index)

        case Store.get(:spells, row.spell4IdToCast) do
          {:ok, next} ->
            tap =
              Map.merge(request, %{
                spell4_id: next.id,
                parent_spell4_id: open.spell4.id,
                root_spell4_id: open.spell4.id
              })

            {:ok, next, tap, {:advance, open}}

          :error ->
            :error
        end

      _ ->
        case thresholds(spell4) do
          [] ->
            {:ok, spell4, request, nil}

          rows ->
            if CastMethod.of(spell4) == CastMethod.charge_release(),
              do: {:ok, spell4, request, {:open_charge, spell4, rows}},
              else: {:ok, spell4, request, {:open, spell4, rows}}
        end
    end
  end

  # A tap chain keeps the version its first tap had, normal or surged, when Spell Surge changes under it
  # (GitHub #3995), as a held charge does (`check_held_charge/4`): the open window of the pressed ability's
  # other version. A second chain opened beside the first let the first end without its cooldown.
  defp other_version_chain(caster, spell4, %{spell4_base_id: _} = request, now) do
    other = Map.get(request, :pressed_spell4_id) || mechanic_alternate_id(spell4)

    with true <- user_initiated?(request),
         %{kind: :tap, expires_at: expires_at} = open when expires_at > now <- Map.get(caster.thresholds, other) do
      open
    else
      _ -> nil
    end
  end

  defp other_version_chain(_caster, _spell4, _request, _now), do: nil

  defp thresholds(%{threshold_time: time} = spell4) when is_integer(time) and time > 0,
    do: Store.get_spell4_thresholds(spell4.id)

  defp thresholds(_spell4), do: []

  # A ChargeRelease press spends its first stage's Spell4Thresholds costs, so it
  # can't open a window it can't pay for (an innate cost's refusal).
  defp check_threshold_costs({:open_charge, spell4, [row | _]}, unit) do
    case Vital.check_costs(unit, threshold_costs(row, unit)) do
      :ok -> :ok
      {:error, vital} -> {:error, Vital.cast_result(vital, Map.get(unit, :class)), spell4.id}
    end
  end

  defp check_threshold_costs(_threshold, _unit), do: :ok

  defp threshold_costs(row, unit), do: row |> Vital.threshold_costs() |> Vital.scale_costs(unit)

  defp threshold_debits(unit, costs) do
    for %{vital: vital, amount: amount} <- costs,
        amount > 0,
        do: {:modify_vital, unit.guid, vital, -amount}
  end

  defp advance_threshold(caster, nil, _cast_id, _unit, _now), do: {caster, []}

  # ChargeRelease (Charged Shot 34718: stages after 0, 1000 and 1400 ms more,
  # 8200 ms at most): the window opens at stage 0 and a timer runs for each
  # later stage and for its end. The client counts the rows as its stages for
  # castMethod 7 and restarts its stage timer on each Update (0x1403bea90).
  defp advance_threshold(caster, {:open_charge, spell4, rows, request}, cast_id, unit, now) do
    open = %{
      kind: :charge,
      spell4: spell4,
      rows: rows,
      index: 0,
      opened_at: now,
      expires_at: now + spell4.threshold_time,
      request: Map.take(request, [:target_id, :client_cast_id]),
      base_spell4_id: Map.get(request, :spell4_base_id),
      key_down: Map.get(request, :key_down, false),
      pressed_spell4_id: Map.get(request, :pressed_spell4_id),
      ability_cooldown?: ability_cooldown?(request),
      cast_id: cast_id,
      caster_guid: Map.get(unit, :guid)
    }

    caster = hold(caster, cast_id)

    cost_actions = threshold_debits(unit, threshold_costs(hd(rows), unit))

    next_stage =
      case stage_at(open, 1) do
        nil -> []
        at -> [{:schedule_threshold, at - now, spell4.id}]
      end

    {%{caster | thresholds: Map.put(caster.thresholds, spell4.id, open)},
     cost_actions ++
       [
         {:to_caster, :server_spell_threshold_start,
          encode(%ServerSpellThresholdStart{
            spell4_id: spell4.id,
            root_spell4_id: spell4.id,
            server_unique_id: cast_id
          })}
       ] ++ next_stage ++ [{:schedule_threshold, spell4.threshold_time, spell4.id}]}
  end

  defp advance_threshold(caster, {:open, spell4, rows, request}, cast_id, unit, now) do
    open = %{
      kind: :tap,
      spell4: spell4,
      request: request,
      pressed_spell4_id: Map.get(request, :pressed_spell4_id),
      ability_cooldown?: ability_cooldown?(request),
      rows: rows,
      index: 0,
      expires_at: now + spell4.threshold_time,
      cast_id: cast_id,
      caster_guid: Map.get(unit, :guid)
    }

    caster = hold(caster, cast_id)

    {%{caster | thresholds: Map.put(caster.thresholds, spell4.id, open)},
     [
       {:to_caster, :server_spell_threshold_start,
        encode(%ServerSpellThresholdStart{
          spell4_id: spell4.id,
          root_spell4_id: spell4.id,
          server_unique_id: cast_id
        })},
       {:schedule_threshold, spell4.threshold_time, spell4.id}
     ]}
  end

  # The client shows threshold `index + 1` (stage 2 after the first tap).
  defp advance_threshold(caster, {:advance, open}, _cast_id, unit, now) do
    index = open.index + 1

    update =
      {:to_caster, :server_spell_threshold_update,
       encode(%ServerSpellThresholdUpdate{spell4_id: open.spell4.id, current_threshold: index})}

    if index >= length(open.rows) do
      {caster, clear} = close_threshold(caster, open, now, unit)
      {caster, [update | clear]}
    else
      open = %{open | index: index}
      {%{caster | thresholds: Map.put(caster.thresholds, open.spell4.id, open)}, [update]}
    end
  end

  # When a ChargeRelease window reaches stage `index`: each row's
  # thresholdDuration is the time from the previous stage (nil past the last).
  defp stage_at(%{rows: rows, opened_at: opened_at}, index) do
    if index < length(rows) do
      opened_at +
        (rows
         |> Enum.take(index + 1)
         |> Enum.map(&(Map.get(&1, :thresholdDuration, 0) || 0))
         |> Enum.sum())
    end
  end

  # Advance a charging window to the stages it has reached by `now`
  # (ServerSpellThresholdUpdate with the stage index; the client shows index + 1).
  # Each reached stage must be paid before the next one is considered.
  defp charge_tick(caster, _open, nil, _now), do: {caster, []}

  defp charge_tick(caster, open, unit, now) do
    {index, _unit, debits} =
      open.rows
      |> Enum.drop(open.index + 1)
      |> Enum.reduce_while({open.index, unit, []}, fn row, {index, unit, debits} = acc ->
        costs = threshold_costs(row, unit)

        if stage_at(open, index + 1) <= now and Vital.check_costs(unit, costs) == :ok do
          actions = threshold_debits(unit, costs)
          unit = Enum.reduce(actions, unit, &project_threshold_debit/2)
          {:cont, {index + 1, unit, Enum.reverse(actions, debits)}}
        else
          {:halt, acc}
        end
      end)

    if index == open.index do
      {caster, []}
    else
      open = %{open | index: index}

      # Do not repeatedly schedule a past-due stage we couldn't pay for.
      next =
        case stage_at(open, index + 1) do
          at when is_integer(at) and at > now -> [{:schedule_threshold, at - now, open.spell4.id}]
          _ -> []
        end

      {%{caster | thresholds: Map.put(caster.thresholds, open.spell4.id, open)},
       Enum.reverse(debits) ++
         [
           {:to_caster, :server_spell_threshold_update,
            encode(%ServerSpellThresholdUpdate{
              spell4_id: open.spell4.id,
              current_threshold: index
            })}
         ] ++ next}
    end
  end

  # The zone applies the actual debits after this call returns. Account for
  # them in any other due stage checks within this same call.
  defp project_threshold_debit({:modify_vital, _, vital, delta}, unit) do
    vitals = Map.get(unit, :vitals, %{})
    properties = Map.get(unit, :properties) || %{}

    case Vital.modify(vitals, properties, vital, delta, Map.get(unit, :class)) do
      {:changed, vitals, _, _} -> Map.put(unit, :vitals, vitals)
      :unchanged -> unit
    end
  end

  # Release only the stage already paid for and shown on the cast bar.
  # The stage spell is parented to the root and has no global cooldown of its own.
  defp fire_charge(caster, open, unit, now, client_cast_id \\ 0) do
    row = Enum.at(open.rows, open.index)

    # Closed first, so the stage cast isn't taken for another press.
    {caster, close_actions} = close_threshold(caster, open, now, unit)

    request =
      Map.merge(open.request, %{
        spell4_id: row.spell4IdToCast,
        parent_spell4_id: open.spell4.id,
        root_spell4_id: open.spell4.id,
        ignore_global_cooldown: true
      })

    request =
      if client_cast_id > 0,
        do: Map.merge(request, %{client_cast_id: client_cast_id, confirm_cast: true}),
        else: request

    {caster, cast_actions} = cast(caster, request, unit, now)
    {caster, cast_actions ++ close_actions}
  end

  # Close a window: ThresholdClear (ProcessCooldown) and the spell's cooldown,
  # which threshold spells start here rather than on their first execution.
  # The root cast's own auras last while the window is open: Charged Shot's
  # until-removed Fluff on the caster (34718, flag 0x2, no duration) would
  # otherwise hold its Finish for good, and the client stays in the charge
  # pose until the Finish (which ends the buffs its ServerSpellGo listed).
  defp close_threshold(caster, open, now, unit \\ nil) do
    {caster, clear} = clear_threshold(caster, open, now, unit)
    {caster, finish} = release_hold(caster, Map.get(open, :cast_id))
    # Key-up can reach the zone before the root's zero-delay execution. In that
    # case its aura does not exist yet, so clean it up when the root runs.
    caster =
      case open do
        %{kind: :charge, cast_id: id, caster_guid: guid} when is_map_key(caster.pending, id) ->
          put_in(caster.pending[id][:closed_window_guid], guid)

        _ ->
          caster
      end

    auras = window_auras(caster, open)
    check = if auras == [], do: [], else: [{:schedule_finish, 0, open.cast_id}]
    {caster, clear ++ auras ++ check ++ finish}
  end

  defp clear_threshold(caster, open, now, unit) do
    spell4 = open.spell4
    caster = %{caster | thresholds: Map.delete(caster.thresholds, spell4.id)}
    clear = threshold_clear(spell4.id, true)

    {caster, cooldown_actions} =
      start_cooldown(caster, spell4, now, unit, open, :after_threshold_clear)

    {caster, [clear | cooldown_actions]}
  end

  defp threshold_clear(spell4_id, process_cooldown?),
    do:
      {:to_caster, :server_spell_threshold_clear,
       encode(%ServerSpellThresholdClear{spell4_id: spell4_id, process_cooldown: process_cooldown?})}

  # The root's auras on its caster last only while its window is open.
  defp window_auras(caster, %{cast_id: cast_id, caster_guid: guid})
       when is_integer(cast_id) and is_integer(guid) do
    case Map.get(caster.finishing, cast_id) do
      %{aura_targets: [_ | _]} ->
        [{:remove_auras, guid, {:cast_id, cast_id}, :removed, []}]

      _ ->
        []
    end
  end

  defp window_auras(_caster, _open), do: []

  # The spell's own cooldown, scaled by the caster's CooldownReductionModifier (UnitProperty2 136,
  # default 1.0: a multiplier on the cooldown time; the 18 AMPs that carry it add -0.05 per rank).
  # Build 16042 scales the personal and shared cooldowns only of spells tagged 1, 2 or 7 (Assault,
  # Support, Utility; Spell4 spell4TagId00-04), as its cooldown start (0x14046b1e0) and
  # `Spell:GetCooldownTime` (0x1405ea630) both call 0x1404823c0 before multiplying by the property. The extractor
  # writes that as sharedCooldownUsesReduction on Spell4Aura: false means known untagged, true means
  # tagged, and an omitted flag means an older export (keeps the property's effect). The client's
  # recharge bar (0x1405a6e32, 0x1405a7160) asks for no tag, so a charge's recharge (`Spell.Charges`)
  # is scaled for every spell. Global cooldowns never are. A cooldown scaled to zero starts none.
  # Without a unit, use the table value.
  @property_cooldown_reduction 136

  defp cooldown_reduction(nil), do: 1.0
  defp cooldown_reduction(unit), do: Vital.property_factor(unit, @property_cooldown_reduction)

  defp cooldown_factor(unit, spell4_id) do
    case Store.get_spell4_aura(spell4_id)[:sharedCooldownUsesReduction] do
      false -> 1.0
      _ -> cooldown_reduction(unit)
    end
  end

  # (A buff that came with the player through a change of world starts none: its cast did, back there.)
  defp start_cooldown(caster, _spell4, _now, _unit, %{carried_rows: %{}}, _packet_timing), do: {caster, []}

  defp start_cooldown(
         caster,
         spell4,
         now,
         unit,
         %{ability_cooldown?: ability_cooldown?, pressed_spell4_id: pressed_id},
         packet_timing
       ) do
    factor = cooldown_factor(unit, spell4.id)
    cooldown = round((Map.get(spell4, :cooldown) || 0) * factor)

    # Selector 3 matches the source Spell4 of both timer types, not the timer key.
    groups =
      if ability_cooldown? or map_size(caster.shared_cooldown_resets) > 0,
        do: Store.get_spell4_cooldown_ids(spell4.id),
        else: []

    reset? = Enum.any?(caster.shared_cooldown_resets, fn {{group, _}, until} -> group in groups and active?(until, now) end)
    modifiers = if reset?, do: [], else: CooldownModifier.active_for(unit, spell4.id, now)
    personal = CooldownModifier.starting_time(cooldown, modifiers)

    {caster, actions} =
      if personal > 0 and not reset? do
        wire_ms =
          cooldown_packet_time(packet_timing, caster.cooldowns[spell4.id], now, cooldown, personal)

        # The action bar shows a surged spell's pressed id. Mirror the personal
        # cooldown there and keep the link for subsequent cooldown modifiers.
        {cooldowns, links, actions} =
          if is_integer(pressed_id) and pressed_id != spell4.id do
            pressed_base =
              if CooldownModifier.active_for(unit, pressed_id, now) == modifiers,
                do: cooldown,
                else: personal

            pressed_ms =
              cooldown_packet_time(packet_timing, caster.cooldowns[pressed_id], now, pressed_base, personal)

            {Map.put(caster.cooldowns, pressed_id, now + personal),
             Map.put(caster.cooldown_links, spell4.id, pressed_id), [cooldown_action(pressed_id, pressed_ms)]}
          else
            {caster.cooldowns, Map.delete(caster.cooldown_links, spell4.id), []}
          end

        {%{caster | cooldowns: Map.put(cooldowns, spell4.id, now + personal), cooldown_links: links},
         [cooldown_action(spell4.id, wire_ms) | actions]}
      else
        {caster, []}
      end

    if ability_cooldown? and not reset? do
      uses_reduction = Store.get_spell4_aura(spell4.id)[:sharedCooldownUsesReduction]

      {shared, packets} =
        for id <- groups,
            base_ms = shared_cooldown_time(id, cooldown, factor, uses_reduction),
            ms = CooldownModifier.starting_time(base_ms, modifiers),
            ms > 0,
            reduce: {caster.shared_cooldowns, []} do
          {shared, packets} ->
            {_, until} = Map.get(shared, id, {nil, nil})
            wire_ms = cooldown_packet_time(packet_timing, until, now, base_ms, ms)

            {Map.put(shared, id, {spell4.id, now + ms}),
             [cooldown_action(spell4.id, wire_ms, id) | packets]}
        end

      {%{caster | shared_cooldowns: shared}, actions ++ Enum.reverse(packets)}
    else
      {caster, actions}
    end
  end

  # Build 16042 (0x14046b2d0): only spells tagged 1, 2 or 7 scale
  # the shared duration or fall back to the personal timer for a zero row.
  # Legacy rows without the flag retain their personal-only cooldown behavior.
  defp shared_cooldown_time(id, personal, factor, uses_reduction) do
    case {Store.get_spell_cooldown_time(id), uses_reduction} do
      {0, true} -> personal
      {ms, true} when is_integer(ms) -> trunc(ms * factor)
      {ms, false} when is_integer(ms) -> ms
      _ -> 0
    end
  end

  # Build 16042's CooldownStart handler (0x14046a3d0) applies lasting modifiers
  # when creating a timer, so send the base duration for a fresh pre-Go start.
  # Running timers take the authoritative duration without applying the aura
  # again. ThresholdClear predicts its timers before we send their updates.
  defp cooldown_packet_time(:before_go, until, now, base_ms, ms),
    do: if(active?(until, now), do: ms, else: base_ms)

  defp cooldown_packet_time(:after_threshold_clear, _until, _now, _base_ms, ms), do: ms

  defp cooldown_action(spell4_id, ms, shared_id \\ nil) do
    {:to_caster, :server_spell_cooldown_start,
     encode(%ServerSpellCooldownStart{
       spell4_id: spell4_id,
       shared_cooldown_id: shared_id,
       time_remaining_ms: ms
     })}
  end

  # Queue a cast blocked by global cooldown `channel`. Only the first queued
  # cast schedules the wake-up; later presses replace the request.
  #
  # A `:hold` key's press of a ChargeRelease spell is answered with a ThresholdClear. Until the
  # client gets a threshold packet for its press it sends no release: it only marks it, and drops
  # its next press (0x1403be120, 0x1403bdb90; the set at +0x15a0). With no window open a Clear does
  # nothing else (0x1403bf4e0), so the release comes while the press waits.
  defp queue(caster, channel, request, unit, now) do
    caster =
      case caster.queued[channel] do
        %{spell4_base_id: base} = replaced ->
          if key_down?(replaced) and Map.get(request, :spell4_base_id) != base,
            do: put_stray_release(caster, base, now),
            else: caster

        _ ->
          caster
      end

    answer = if key_down?(request), do: answer_charge_press(request, unit), else: []

    actions =
      if Map.has_key?(caster.queued, channel),
        do: [],
        else: [
          {:schedule_queued, max((caster.global_cooldowns[channel] || now) - now, 0), channel}
        ]

    {%{caster | queued: Map.put(caster.queued, channel, request)}, answer ++ actions}
  end

  # A default attack that has to wait until `until`. One waits at a time. It never takes the place of a key
  # press: when one waits on its channel (an unarmed punch shares the abilities'), it waits beside it. A held key's presses go
  # first again and again, so it keeps the time of its click and is dropped when that is too long ago
  # (`cast_queued/5`); each new click takes its place.
  defp queue_attack(caster, channel, request, until, now) do
    request = Map.put_new(request, :clicked_at, now)

    case Enum.find(caster.queued, fn {_channel, queued} -> default_attack?(queued) end) do
      {slot, _older} ->
        {%{caster | queued: Map.put(caster.queued, slot, request)}, []}

      nil ->
        slot = if Map.has_key?(caster.queued, channel), do: :attack, else: channel

        {%{caster | queued: Map.put(caster.queued, slot, request)},
         [{:schedule_queued, max(until - now, 0), slot}]}
    end
  end

  # Is the request a player's default attack (`Spell.DefaultAttack`)?
  defp default_attack?(request),
    do: user_initiated?(request) and class_default_attack?(Map.get(request, :spell4_id))

  # Does a key press wait for the abilities' global cooldown?
  defp key_press_waits?(caster) do
    case caster.queued[@gcd_abilities] do
      nil -> false
      request -> not default_attack?(request)
    end
  end

  defp answer_charge_press(request, unit) do
    with {:ok, spell4} <- fetch_spell4(request, Map.get(request, :tier, 1)),
         {:ok, spell4} <- mechanic_alternate(spell4, unit, request) do
      [threshold_clear(spell4.id, false)]
    else
      _ -> []
    end
  end

  # Is the window (ClientSideInteraction) of the pressed ability itself open? Its press would restart it, as it does
  # after the global cooldown. Kept and cast as the cooldown ends, it could restart the window after the player had
  # stopped pressing and throw away the taps made since. In a retail recording a press inside the cooldown shows "You
  # cannot do that yet" and the window goes on (https://www.youtube.com/watch?v=RY8AU5eXZic&t=520). That the server
  # refuses a press the client does send is our choice (docs/design/designed-values.md).
  defp window_open?(caster, request) do
    spell4_id = Map.get(request, :spell4_id)

    is_integer(spell4_id) and
      Enum.any?(caster.pending, fn {_id, cast} ->
        Map.get(cast, :csi) == :waiting and cast.spell4.id == spell4_id
      end)
  end

  defp pending_spell4_id(%{spell4: %{id: id}}), do: id
  defp pending_spell4_id(_), do: nil

  @doc """
  Run the next execution of a pending cast (its cast time, pulse or phase
  came). `unit` is the caster (a `BezgelorWorld.Spell.Unit` map, or at least
  guid, position and rotation); `world` supplies the units it can hit.

  A single execution ends the cast. A channel pulse or a multiphase phase
  schedules the next one; the last sends ServerSpellFinish. A pulse whose
  cost the caster can't pay ends the cast (ServerSpellInterrupted1 with the
  vital's CastResult).
  """
  @spec execute(t(), pos_integer(), map(), integer(), world()) :: {t(), [action()]}
  def execute(%__MODULE__{} = caster, cast_id, unit, now, world \\ %{}) do
    pending = Map.get(caster.pending, cast_id)
    BezgelorWorld.Zone.SlowMessages.note_spell(pending_spell4_id(pending))

    case pending do
      # Cancelled or already executed; a field that stands looks at who is in it (`stand_field/10`).
      nil ->
        case Map.get(caster.finishing, cast_id) do
          %{standing: %{path: _} = field} ->
            check_travelling(caster, cast_id, field, unit, now, world)

          %{standing: %{until: until} = field} = entry when now < until ->
            if given_up?(field, unit),
              do: lift_field(caster, cast_id, entry),
              else: check_field(caster, cast_id, field, unit, now, world)

          _ ->
            {caster, []}
        end

      # A client-side interaction nobody answered by its time limit: it fails. (The
      # open window's timer, when the client's start answer moved the limit, changes nothing.)
      %{csi: :waiting} = cast ->
        if now >= Map.get(cast, :csi_deadline, 0) do
          log_ended(unit, cast_id, cast, "its client-side interaction got no answer in time")

          drop(
            caster,
            cast_id,
            cast,
            ended_early(cast_id, @cast_result_csi_fail, Map.get(unit, :guid))
          )
        else
          {caster, []}
        end

      # A creature that died or gave up the fight (evading) while casting:
      # the cast goes with it, rather than landing from a corpse or on a
      # player it has leashed away from.
      cast ->
        if Map.get(unit, :type) == :creature and
             (Map.get(unit, :alive?) == false or Map.get(unit, :evading?) == true),
           do: drop(caster, cast_id, cast, []),
           else: look_or_step(caster, cast_id, cast, unit, now, world)
    end
  end

  # A cast whose late steps ask who stood in its red as that vanished (`TelegraphRows.red_ends/2`) looks at those moments
  # too, between its steps.
  defp look_or_step(caster, cast_id, cast, unit, now, world) do
    case next_look(cast) do
      nil -> execute_step(caster, cast_id, cast, unit, now, world)
      look -> look_at_red(caster, cast_id, cast, unit, world, look)
    end
  end

  defp look_at_red(caster, cast_id, %{reds: reds} = cast, unit, world, look) do
    stood =
      for t <- TelegraphRows.reds_ending(cast.telegraphs, look), into: reds.stood do
        near = Telegraph.search_radius(t) + @search_margin
        units = units_near(world, t.position, near, &(&1.guid != unit.guid and in_area?(cast, t, &1)))
        {t.telegraph_damage, MapSet.new(units, & &1.guid)}
      end

    cast = %{cast | reds: %{looks: tl(reds.looks), stood: stood}}
    {%{caster | pending: Map.put(caster.pending, cast_id, cast)}, [{:schedule, until_next(cast, look), cast_id}]}
  end

  # The moment (ms after its start) a cast looks at its red before its next step, if it does.
  defp next_look(%{reds: %{looks: [look | _]}} = cast), do: if(look <= step_at(cast), do: look)
  defp next_look(_cast), do: nil

  defp step_at(cast), do: Enum.at(cast.steps, cast.step).at

  # From `at` (ms after its start) to the next step or look of the cast.
  defp until_next(cast, at), do: max((next_look(cast) || step_at(cast)) - at, 0)

  defp reds(spell4, %{type: :creature}, telegraphs) do
    case TelegraphRows.red_ends(spell4.id, telegraphs) do
      [] -> nil
      ends -> %{looks: ends, stood: %{}}
    end
  end

  defp reds(_spell4, _unit, _telegraphs), do: nil

  # Is this a hit after the red has gone, on a unit that was not in it as it vanished (`TelegraphRows.gone_red/3`)?
  defp came_late?(%{reds: %{stood: stood}} = cast, at, candidate) do
    seen = for t <- TelegraphRows.gone_red(cast.telegraphs, at, &in_area?(cast, &1, candidate)), do: stood[t.telegraph_damage]
    seen != [] and nil not in seen and not Enum.any?(seen, &MapSet.member?(&1, candidate.guid))
  end

  defp came_late?(_cast, _at, _candidate), do: false

  defp in_area?(cast, t, candidate) do
    within_height?(cast, t, candidate) and
      Telegraph.inside?(t, flat_position(cast, t, candidate.position), Map.get(candidate, :hit_radius, 1.0))
  end

  # A field a player laid at their feet (`@fields_at_caster`, Defense Grid; `@proxied_fields_at_caster`, Locus of
  # Power, whose only taker is its Esper) stands for its spell's duration: "granting
  # a Defense to allies inside the field" and, at tier 8, "Restore 31.75% shield to yourself and party members when they
  # enter the field". Its press took the units inside it then; every `@field_check_ms` after that the units that came in
  # take its rows, for the time the field has left, and those that went out lose what it put on them. Coming back in is
  # entering again: the tier 8 Proxy row (137988) has no prerequisite and no limit that says otherwise. The field is kept
  # with the cast's `finishing` entry, not among the pending casts: it is on the ground, so nothing interrupts it, and
  # a check costs nothing and starts no cooldown.
  # Designed (docs/design/designed-values.md): how often it looks, and that who leaves loses the Defense at once.
  # The hole Portable Black Hole opens at a foe (`@fields_at_target`) stands so too, for the foes in it.
  # So does a field that a creature's own ability lays to hurt who stands in it (`own_ability`, `Spell.GroundField`, GitHub
  # #2304): who leaves is rid of its ticks, and who comes in while the client draws it takes them for the time left. One of
  # a spell without an end (Smoldering Pool 42323) stands until its creature is gone, dies, gives up the fight or lays the
  # next one.
  @field_check_ms 250

  defp stand_field(caster, next, cast_id, cast, targets, telegraphs, params, unit, world, now) do
    duration = if ground_harm?(cast), do: GroundField.stands_ms(cast.spell4), else: Map.get(cast.spell4, :duration) || 0

    if stands?(cast) and is_map_key(caster.finishing, cast_id) and
         duration > 0 and duration < 0xFFFF_FFFF do
      field = %{
        cast: cast,
        telegraphs: telegraphs,
        params: params,
        until: now + duration,
        inside: for(t <- targets, in_field?(t), do: t.unit.guid)
      }

      field = if ground_harm?(cast), do: harmful_field(field, targets, unit, world), else: field

      # Its Finish, which takes the field unit away, waits for the field's end even with nobody left in it.
      next =
        Enum.map(next, fn
          {:schedule_finish, hold, ^cast_id} -> {:schedule_finish, max(hold, duration), cast_id}
          action -> action
        end)

      {caster, replaced} = end_earlier_fields(caster, cast_id, cast)

      # (a creature that stood for the cast of a field that took nobody waits no longer for it: its Finish comes late)
      settled = if ground_harm?(cast) and field.inside == [], do: [{:cast_settled, cast_id}], else: []

      {put_in(caster.finishing[cast_id][:standing], field),
       replaced ++ next ++ settled ++ [{:schedule, @field_check_ms, cast_id}]}
    else
      {caster, next}
    end
  end

  defp stands?(%{spell4: spell4} = cast),
    do:
      field_at_target?(spell4) or (Map.get(cast, :owns_field_unit) == true and field_at_caster?(spell4)) or
        ground_harm?(cast)

  # (a script's cast with `field: true` strikes who stands in it at each of its own ticks, `field_step/2`: it is over with them)
  defp ground_harm?(%{field: true}), do: false
  # (nor is a spell without an end whose ticks a script gives itself: a cast held on, a cast that leaves out its Proxy rows)
  defp ground_harm?(%{own_ability: true, spell4: spell4} = cast),
    do: GroundField.field?(spell4, at_self?(cast)) and not (GroundField.endless?(spell4) and ticks_scripted?(cast))

  defp ground_harm?(_cast), do: false

  defp ticks_scripted?(cast), do: repeats?(cast) or Map.get(cast, :skip_proxies, []) != []
  defp at_self?(cast), do: Map.get(cast, :at_self, false)

  # Is the field of a spell without an end over, with its creature dead or gone from the fight?
  defp given_up?(%{shown: _, cast: cast}, unit),
    do: GroundField.endless?(cast.spell4) and (Map.get(unit, :alive?) == false or Map.get(unit, :evading?) == true)

  defp given_up?(_field, _unit), do: false

  # Take a creature's standing field away before its time: whoever is in it is rid of it, and the client of what it draws.
  defp lift_field(caster, cast_id, %{standing: %{inside: inside}} = entry) do
    off = for guid <- inside, do: {:remove_auras, guid, {:cast_id, cast_id}, :removed, []}
    entry = entry |> Map.delete(:standing) |> Map.merge(%{due: true, field_circle_ms: 0})
    {caster, finish} = finish_if_released(caster, cast_id, entry)
    {caster, off ++ finish}
  end

  # Whoever it took is looked at, but for a target who had left its circle (`outside?/2`). The client shows the field to who
  # had its creature in view when it was laid, and as long as they do.
  defp harmful_field(field, targets, unit, world) do
    inside =
      for t <- targets,
          t.unit.guid != unit.guid,
          not FieldUnit.field_unit?(t.unit),
          not Map.get(t, :outside, false),
          uniq: true,
          do: t.unit.guid

    Map.merge(field, %{inside: inside, shown: in_view(world, unit)})
  end

  defp in_view(world, unit) do
    case Map.get(world, :in_view) do
      in_view when is_function(in_view, 2) -> in_view.(unit.guid, unit.position)
      _ -> :all
    end
  end

  # Where a creature's field lies at this look, and who is still shown it; any other field stays as it was laid.
  defp field_now(%{shown: shown} = field, unit, world) do
    telegraphs = lies_now(field, unit)

    shown =
      case {shown, in_view(world, unit)} do
        {:all, now} -> now
        {shown, :all} -> shown
        {shown, now} -> MapSet.intersection(shown, now)
      end

    %{field | telegraphs: telegraphs, shown: shown}
  end

  defp field_now(field, _unit, _world), do: field

  defp lies_now(%{cast: cast, telegraphs: telegraphs, params: params}, unit) do
    if GroundField.goes_with_caster?(telegraphs, at_self?(cast)),
      do: cast.spell4 |> telegraphs(unit) |> Enum.filter(&CastMethod.in_phase?(&1.telegraph_damage, params.phase)),
      else: telegraphs
  end

  @doc "Does the field that a creature laid with cast `cast_id` still stand?"
  @spec field_stands?(t(), term()) :: boolean()
  def field_stands?(%{finishing: finishing}, cast_id), do: match?(%{^cast_id => %{standing: %{shown: _}}}, finishing)

  @doc """
  Is `held` no longer in the field that the creature `unit` laid with cast `cast_id` (`field_stands?/2`), because they stepped
  out or because the client draws it no more? The field looks who is in it every #{@field_check_ms} ms; a tick that falls
  between two looks asks here, so it hurts nobody outside.
  """
  @spec left_field?(t(), term(), map(), map(), integer()) :: boolean()
  def left_field?(%{finishing: finishing}, cast_id, held, unit, now) do
    %{standing: %{cast: cast, params: params} = field} = Map.fetch!(finishing, cast_id)
    telegraphs = lies_now(field, unit)
    faded?(telegraphs, cast, now) or not in_telegraphs?(held, cast, telegraphs, params)
  end

  @doc """
  Is the field gone whose end an aura is marked with (`field_until`)? Its creature lives a new life and knows it no more. At
  its very end the field's Finish may come before its last tick, which still counts.
  """
  @spec field_gone?(integer(), integer()) :: boolean()
  def field_gone?(until, now), do: now + @field_check_ms < until

  # The auras a creature's field put on, marked with its end (`field_gone?/2`).
  defp mark_field_auras(actions, %{shown: _, until: until}), do: map_landed(actions, &mark_field_aura(&1, until))
  defp mark_field_auras(actions, _field), do: actions

  defp mark_field_aura({:apply_aura, target, aura}, until), do: {:apply_aura, target, Map.put(aura, :field_until, until)}
  defp mark_field_aura(action, _until), do: action

  # The telegraphs that take who comes in: of a creature's field those the client draws now, none once its creature is
  # dead or has given up the fight.
  defp taking_in(%{shown: _, cast: cast, telegraphs: telegraphs}, unit, now) do
    if Map.get(unit, :alive?) == false or Map.get(unit, :evading?) == true,
      do: [],
      else: GroundField.drawn(telegraphs, now - cast.started_at)
  end

  defp taking_in(%{telegraphs: telegraphs}, _unit, _now), do: telegraphs

  defp takes_in?(%{shown: shown} = field, guid, unit, world) do
    (shown == :all or not BezgelorCore.EntityId.player?(guid) or MapSet.member?(shown, guid)) and
      still_in_field?(guid, field, unit, world)
  end

  defp takes_in?(_field, _guid, _unit, _world), do: true

  # Two fields of one spell share one aura on a unit: the later one's takes the earlier one's off (`Auras`), so nobody takes
  # both. Who still stands in this field once the other's is gone is taken in again, however it went; who lost this field's
  # own aura (a cleanse) is not. A target who had left the other field's circle before it landed has its look alone, which
  # took this field's ticks off as well: who had them at the last look gets them back (`ticked`; two fields would take turns
  # on a unit no tick can be on, so one just given back counts only once its ticks are seen).
  defp taken_back(%{shown: _, cast: cast, inside: inside} = field, cast_id, unit_guid, world) do
    held =
      case Map.get(world, :aura_casts) do
        casts when is_function(casts, 3) -> Map.new(inside, &{&1, casts.(&1, cast.spell4.id, unit_guid)})
        _ -> %{}
      end

    was_yielded = Map.get(field, :yielded, [])
    had = was_yielded ++ Map.get(field, :ticked, inside)
    gone = for guid <- was_yielded, held[guid] == [], do: guid

    look_alone =
      for {guid, [_ | _] = auras} <- held,
          guid in had,
          Enum.all?(auras, &(not &1.ticks? and &1.cast_id != cast_id)),
          do: guid

    ticked = for {guid, auras} <- held, Enum.any?(auras, &(&1.ticks? and &1.cast_id == cast_id)), do: guid
    yielded = for {guid, auras} <- held, Enum.any?(auras, & &1.ticks?), Enum.all?(auras, &(&1.cast_id != cast_id)), do: guid

    Map.merge(field, %{yielded: yielded, ticked: ticked, given_back: look_alone, inside: inside -- (gone ++ look_alone)})
  end

  defp taken_back(field, _cast_id, _unit_guid, _world), do: field

  defp ticks_given(%{ticked: ticked, given_back: back} = field, came), do: %{field | ticked: ticked ++ (came -- back)}
  defp ticks_given(field, _came), do: field

  # When a field looks again, nil for never. A creature's field looks once more just before its end, so that who has left
  # it is spared the last tick, and no more when nobody is in it and nobody can come.
  @last_look_ms 20

  defp look_again(%{shown: shown, inside: inside, until: until, cast: cast}, unit, now) do
    wait = min(@field_check_ms, until - now - @last_look_ms)
    nobody? = inside == [] and (Map.get(unit, :alive?) == false or (shown != :all and MapSet.size(shown) == 0))
    # (one without an end is looked at as long as it stands, for its creature's end is its own)
    if wait > 0 and (not nobody? or GroundField.endless?(cast.spell4)), do: wait
  end

  defp look_again(field, _unit, now), do: if(now + @field_check_ms < field.until, do: @field_check_ms)

  # Of a look only who stands in the field counts, so a creature's field is not asked for the unit it was cast at. Whom a
  # script's cast spares (`spared:`, Icebox Mk. 2's Frost Blast, whose frost is the script's own) its field spares as well.
  defp looking(%{shown: _, cast: cast, inside: inside}),
    do: Map.merge(cast, %{spared: inside ++ Map.get(cast, :spared, []), target_id: 0})
  defp looking(%{cast: cast, inside: inside}), do: Map.put(cast, :spared, inside)

  # A new Locus of Power (40 s, a cooldown of 5 s below tier 4) ends the one its Esper laid before: each has a
  # SpellForceRemoveChanneled row that names their base (231500 to 231502), and a field that stands is not among the
  # pending casts that row stops. Its unit goes with it.
  # So does the next field of a creature's spell without an end (Noxious Ink grows every 5 s, each size a spell of one base).
  defp end_earlier_fields(caster, cast_id, %{spell4: %{base_spell_id: base} = spell4} = cast) do
    if GroundField.endless?(spell4) and ground_harm?(cast) do
      for {id, %{standing: %{shown: _, cast: %{spell4: %{base_spell_id: ^base}}}} = entry} <- caster.finishing,
          id != cast_id,
          reduce: {caster, []} do
        {caster, acc} ->
          {caster, lifted} = lift_field(caster, id, entry)
          {caster, acc ++ lifted}
      end
    else
      end_earlier_proxied(caster, cast_id, spell4)
    end
  end

  defp end_earlier_proxied(caster, cast_id, %{base_spell_id: base} = spell4) do
    earlier =
      for {id, %{standing: %{cast: %{spell4: %{base_spell_id: ^base}}}} = entry} <-
            caster.finishing,
          id != cast_id and proxied_field_spell?(spell4),
          do: {id, entry}

    Enum.reduce(earlier, {caster, []}, fn {id, entry}, {caster, acc} ->
      off =
        for guid <- entry.standing.inside, do: {:remove_auras, guid, {:cast_id, id}, :removed, []}

      {caster, finish} = finish_if_released(caster, id, %{entry | due: true, field_circle_ms: 0})
      {caster, acc ++ off ++ finish}
    end)
  end

  # A unit the field's area took (the field unit itself is only its primary target).
  defp in_field?(%{flags: flags, unit: unit}),
    do: Bitwise.band(flags, @target_telegraph) != 0 and not FieldUnit.field_unit?(unit)

  defp check_field(caster, cast_id, field, unit, now, world) do
    if let_go?(field.cast, cast_id, unit, world),
      do: {caster, []},
      else: look_in_field(caster, cast_id, field, unit, now, world)
  end

  # The circle under a player hung up by Slimy Feast's Loftite Lift ("Loftite Lift - Knock Clear Aura", 79400, 15 s):
  # its Proxy row casts Knock Clear (72451) at each foe of the boss who comes in and is not in a lift (a player, or a pet that
  # can be hurt), which takes the lift off up to five within 2 m of them, the nearest first. It lies at the player it was cast at, begins 2 s after
  # the lift and would outlast it: it stops with the lift (`let_go?/4`). The circle's Spell4Base => the lift's Spell4.
  @rescue_circles %{55_105 => 71_222}

  # Is the player a rescue circle was cast at free (rescued, dead, gone, or the lift ran out)? Then nobody is to be freed
  # there any more.
  defp let_go?(%{spell4: %{base_spell_id: base, id: id}, target_id: target}, cast_id, unit, world)
       when is_map_key(@rescue_circles, base) do
    case Map.get(world, :aura_casts) do
      casts when is_function(casts, 3) ->
        casts.(target, @rescue_circles[base], unit.guid) == [] or
          not Enum.any?(casts.(target, id, unit.guid), &(&1.cast_id == cast_id))

      _ ->
        false
    end
  end

  defp let_go?(_cast, _cast_id, _unit, _world), do: false

  defp look_in_field(caster, cast_id, %{cast: cast} = field, unit, now, world) do
    %{inside: inside} = field = field |> field_now(unit, world) |> taken_back(cast_id, unit.guid, world)
    over? = drawn_no_more?(field, now)
    {stayed, left} = Enum.split_with(inside, &(not over? and still_in_field?(&1, field, unit, world)))

    # Who is inside keeps their place among the spell's AoE target count.
    targets =
      case taking_in(field, unit, now) do
        [] ->
          []

        telegraphs ->
          {targets, _missed} =
            select_targets(looking(field), unit, telegraphs, world, field.params.phase)

          targets
      end

    entered =
      targets
      |> Enum.filter(&(in_field?(&1) and &1.unit.guid not in inside and takes_in?(field, &1.unit.guid, unit, world)))
      |> Enum.take(field_places(cast.spell4, stayed))

    off = for guid <- left, do: {:remove_auras, guid, {:cast_id, cast_id}, :removed, []}

    # (a row with a time of its own ends with the field as well: the hole's tier 4 mark, row 231493, 6 s)
    lasting = put_in(field.params[:aura_duration_ms], field.until - now)
    {caster, on} = enter_field(caster, cast_id, lasting, entered, unit, now, world)
    came = Enum.map(entered, & &1.unit.guid)

    field = ticks_given(%{field | inside: stayed ++ came}, came)

    caster =
      update_in(caster.finishing[cast_id], fn entry ->
        entry
        |> Map.put(:standing, field)
        |> Map.update(:aura_targets, came, &Enum.uniq(&1 ++ came))
      end)

    again = for wait <- [look_again(field, unit, now)], wait != nil, do: {:schedule, wait, cast_id}
    {caster, off ++ on ++ again}
  end

  # Spore Cloud (36320) is drawn for 2 s from when it lands and its spell lasts 6.5 s: nothing is hit outside of a telegraph.
  # The tick that falls on the end of the drawing still counts, so it is over one look later.
  defp drawn_no_more?(%{shown: _, cast: cast, telegraphs: telegraphs}, now), do: faded?(telegraphs, cast, now)
  defp drawn_no_more?(_field, _now), do: false

  defp faded?(telegraphs, cast, now), do: GroundField.over?(telegraphs, now - cast.started_at - @field_check_ms)

  defp field_places(spell4, stayed) do
    case Store.spell4_aoe_target_constraints(spell4.id) do
      %{targetCount: n} when is_integer(n) and n > 0 -> max(n - length(stayed), 0)
      _ -> 1_000
    end
  end

  defp still_in_field?(guid, %{cast: cast, telegraphs: telegraphs, params: params}, unit, world) do
    lookup = Map.get(world, :unit)

    held =
      cond do
        guid == unit.guid -> unit
        is_function(lookup, 1) -> lookup.(guid)
        true -> nil
      end

    held != nil and field_for?(cast, held, unit) and in_telegraphs?(held, cast, telegraphs, params)
  end

  defp in_telegraphs?(held, cast, telegraphs, params) do
    telegraphs
    |> TelegraphRows.hit_areas(params.phase)
    |> Enum.any?(&Telegraph.inside?(&1, flat_position(cast, &1, held.position), Map.get(held, :hit_radius, 1.0)))
  end

  # Whether a unit inside is still one the field is for: a foe for the black hole and a creature's field, an ally
  # for Defense Grid.
  defp field_for?(%{spell4: spell4} = cast, held, unit) do
    if field_at_target?(spell4) or Map.get(cast, :own_ability) == true,
      do: can_damage?(held, unit),
      else: SupportEffects.healable?(held, unit)
  end

  defp enter_field(caster, _cast_id, _field, [], _unit, _now, _world), do: {caster, []}

  # The field's rows on the units that came in. The spell's duration is the time the field has left, which its rows
  # last (`AuraEffects.bounded/2`). They are listed in a Go of the same cast, as each tick of `field_step/2` lists its
  # own, so the client shows their buff; it names no telegraphs, which the first Go placed.
  defp enter_field(caster, cast_id, %{cast: cast, params: params} = field, entered, unit, now, world) do
    # (the rows of a spell without an end have none: they go when who holds them leaves)
    spell4 = if GroundField.endless?(cast.spell4), do: cast.spell4, else: Map.put(cast.spell4, :duration, field.until - now)
    {targets, actions, proxies} = execute_effects(spell4, unit, entered, world, params)

    actions =
      Enum.map(actions, fn
        {:apply_aura, target, aura} -> {:apply_aura, target, aura |> Map.merge(%{cast_id: cast_id, single_cast: true}) |> own_ability_of(cast)}
        action -> action
      end)
      |> mark_field_auras(field)

    {caster, proxied} =
      Enum.reduce(proxies, {caster, []}, fn proxied, {caster, acc} ->
        request =
          proxied
          |> Map.drop([:proxy_effect_id, :proxy_delay_ms, :spread_ms])
          |> own_ability_of(cast)
          |> Map.merge(%{
            user_initiated: false,
            parent_spell4_id: spell4.id,
            root_spell4_id: root_spell4_id(cast, spell4),
            activate_root: params.cast_root
          })
          |> with_target_position(unit, world)

        {caster, more} = cast(caster, request, unit, now)
        {caster, acc ++ more}
      end)

    go =
      encode(%ServerSpellGo{
        server_unique_id: cast_id,
        primary_destination: Map.get(cast, :ground_position) || unit.position,
        target_infos: target_infos(targets, spell4, unit.guid, 0, true),
        initial_positions: field_go_positions(unit, cast),
        telegraph_positions: [],
        phase: params.phase
      })

    {caster, actions ++ [{:to_all, :server_spell_go, go}] ++ proxied}
  end

  # A field that moves (`Spell.TravellingField`, Electro-Drill's drill): its unit sets off along its path and, every
  # `@field_check_ms`, the units its area has passed over since the last look take its rows, each once. The first
  # look, where it starts, was the execution's own. Like a standing field it is kept with the `finishing` entry, so
  # neither the caster's moves nor an interrupt stop it. Its Spell4AoeTargetConstraints count is for the whole cast
  # (designed, docs/design/designed-values.md).
  defp send_field(caster, next, cast_id, %{owns_field_unit: true} = cast, targets, telegraphs, params, now, world) do
    with {distance, ms} = travel <- TravellingField.travel(cast.spell4),
         [%{yaw: yaw} | _] <- telegraphs,
         true <- is_map_key(caster.finishing, cast_id) do
      path = TravellingField.path(travel, cast.ground_position, yaw, Map.get(world, :world_id))

      field = %{
        cast: cast,
        telegraphs: telegraphs,
        params: params,
        started_at: now,
        until: now + max(Map.get(cast.spell4, :duration) || 0, ms),
        path: path,
        inside: for(t <- targets, in_field?(t), do: t.unit.guid)
      }

      move = {:move_field_unit, cast.field_unit.guid, Enum.map(path, &elem(&1, 1)), distance / ms * 1000}

      {put_in(caster.finishing[cast_id][:standing], field), [move | next] ++ [{:schedule, @field_check_ms, cast_id}]}
    else
      _ -> {caster, next}
    end
  end

  defp send_field(caster, next, _cast_id, _cast, _targets, _telegraphs, _params, _now, _world), do: {caster, next}

  defp check_travelling(caster, cast_id, %{cast: cast, inside: struck} = field, unit, now, world) do
    elapsed = now - field.started_at
    {passed, ahead} = Enum.split_while(field.path, fn {at, _position} -> at <= elapsed end)

    areas =
      for {_at, position} <- passed, t <- field.telegraphs, do: moved_area(t, cast.ground_position, position)

    # (no way made since a late look: with no area at all, the spell would take the units round where it set off)
    {targets, _missed} =
      if areas == [],
        do: {[], nil},
        else: select_targets(Map.put(cast, :spared, struck), unit, areas, world, field.params.phase)

    reached =
      targets
      |> Enum.filter(&(in_field?(&1) and &1.unit.guid not in struck))
      |> Enum.take(field_places(cast.spell4, struck))

    {caster, on} = enter_field(caster, cast_id, field, reached, unit, now, world)

    field = %{field | path: ahead, inside: struck ++ Enum.map(reached, & &1.unit.guid)}
    caster = put_in(caster.finishing[cast_id][:standing], field)

    {caster, on ++ next_look(ahead, elapsed, cast_id)}
  end

  # The looks keep to the drill's own time (a late one is not added to the next), and the last is where it stops.
  defp next_look([], _elapsed, _cast_id), do: []

  defp next_look(ahead, elapsed, cast_id) do
    {last, _position} = List.last(ahead)
    at = min((div(elapsed, @field_check_ms) + 1) * @field_check_ms, last)
    [{:schedule, at - elapsed, cast_id}]
  end

  defp moved_area(%Telegraph{position: {x, y, z}} = t, {fx, fy, fz}, {tx, ty, tz}),
    do: %{t | position: {x + tx - fx, y + ty - fy, z + tz - fz}}

  # A cast that ends without running to its end (failed, cancelled, interrupted, its
  # creature gone): out of the pending casts, and no longer keeping the cast that
  # proxied it from its ServerSpellFinish.
  defp drop(caster, cast_id, cast, actions) do
    {caster, release} =
      release_child(
        %{caster | pending: Map.delete(caster.pending, cast_id)},
        Map.get(cast, :parent_cast_id)
      )

    {caster, passives} = channel_passives_gone(caster, cast)
    {caster, actions ++ release ++ field_unit_gone(cast) ++ passives}
  end

  # Only a player's own press puts them on (`tier_passives/5`, `launch_passives/4`), or its hits
  # (`hit_links/4`).
  defp channel_passives(spell4, request, unit) do
    if user_initiated?(request) and Map.get(unit, :type) == :player,
      do: DesignedLinks.while_channeling(spell4),
      else: []
  end

  # A channel ended, at its last pulse or before: the passives that last only while it channels
  # (`DesignedLinks.while_channeling/1`) go with it. One whose own cast still waits to land is
  # dropped, or it would land with no channel left to end it. One that another pending channel holds
  # stays, waiting or landed: Quantum Cascade's last tick can run late and overlap the next press, whose
  # Empower replaces the first one's. (The ended cast is out of `caster.pending` by now.)
  defp channel_passives_gone(caster, %{channel_passives: [_ | _] = passives, caster_guid: guid}) do
    still_held = for {_id, %{channel_passives: held}} <- caster.pending, id <- held, do: id
    passives = passives -- still_held

    {waiting, pending} =
      Map.split_with(caster.pending, fn {_id, cast} ->
        not cast.user_initiated and cast.spell4.id in passives
      end)

    ended =
      Enum.flat_map(waiting, fn {id, _cast} ->
        ended_early(id, @cast_result_spell_cancelled, guid)
      end)

    # The hit that gave a dropped one (Frenzy's Tier 8 pulse) no longer waits for it with its Finish.
    {caster, actions} = release_parents(%{caster | pending: pending}, Map.values(waiting), ended)
    {caster, actions ++ for(id <- passives, do: {:remove_auras, guid, {:spell4, id}, :removed, []})}
  end

  defp channel_passives_gone(caster, _cast), do: {caster, []}

  # Would a hit give a buff that lasts only while its channel runs after that channel (`root`: its cast
  # id) has ended? The damage of a channel's last pulse lands after it, and nothing would take the buff
  # off again.
  defp channel_over?(caster, spell4_id, root),
    do:
      is_integer(root) and DesignedLinks.while_channeling?(spell4_id) and
        not is_map_key(caster.pending, root)

  # A cast that placed its own field unit (Spell.FieldUnit) takes it away when it ends: at its
  # ServerSpellFinish, or when it ends without running to its end. (`entry` is a cast or its
  # `finishing` entry.) While a cast it proxied at the unit is still to come, or its circle still drawn
  # there (`field_circle_ms/2`), the unit stays.
  defp field_unit_gone(%{field_circle_ms: ms} = entry) when ms > 0 do
    for {:despawn_field_unit, guid} <- field_unit_gone(Map.delete(entry, :field_circle_ms)),
        do: {:despawn_field_unit, guid, ms}
  end

  defp field_unit_gone(%{owns_field_unit: true, field_unit: %{guid: guid}}),
    do: [{:despawn_field_unit, guid}]

  defp field_unit_gone(%{field_unit: guid}) when is_integer(guid),
    do: [{:despawn_field_unit, guid}]

  defp field_unit_gone(_entry), do: []

  defp owned_field_unit(%{owns_field_unit: true, field_unit: %{guid: guid}}), do: guid
  defp owned_field_unit(_cast), do: nil

  # How long the casts `proxies` still need the field unit of `cast`, in ms from now: until a cast still to come goes
  # off
  # (its row's delayTime, its missile's flight), then its cast time and as long as its circles are drawn there, or, with
  # no circle, at most `@field_unit_lead_ms` more. The client
  # draws a TelegraphDamage row with 0x1000 (without 0x4000 and 0x140) at the InitialPosition of a unit it knows, and
  # looks the unit up again in every frame (WildStar64.exe 0x140547837, 0x14054b320): with the unit gone as the GOOP
  # Cannon's shot (69964, row 2120, 1 s) started, its circle was not drawn. A recording of the beta has the circle at
  # the point for more than a second after the goop landed (https://www.youtube.com/watch?v=RmmguYW-61w&t=291).
  @field_unit_lead_ms 100
  @telegraph_at_initial_position 0x1000
  @telegraph_not_there 0x4140
  @telegraph_drawn 0xC
  defp field_circle_ms(%{owns_field_unit: true, field_unit: %{guid: guid}}, proxies) do
    for %{target_id: ^guid, spell4_id: id} = proxied <- proxies,
        {:ok, spell4} <- [Store.get(:spells, id)],
        reduce: 0 do
      longest ->
        # (a cast still to come, its missile in the air, needs the unit too)
        delay = Map.get(proxied, :proxy_delay_ms, 0)
        drawn = drawn_at_target_ms(id)
        max(longest, delay + if(drawn > 0, do: (Map.get(spell4, :cast_time) || 0) + drawn, else: min(delay, @field_unit_lead_ms)))
    end
  end

  defp field_circle_ms(_cast, _proxies), do: 0

  # How long the client draws `spell4_id`'s circles at the InitialPosition of its primary target.
  defp drawn_at_target_ms(spell4_id) do
    for row <- Store.get_spell4_telegraphs(spell4_id),
        flags = Map.get(row, :telegraphDamageFlags) || 0,
        target = Map.get(row, :targetTypeFlags) || 0,
        Bitwise.band(flags, @telegraph_at_initial_position) != 0,
        Bitwise.band(flags, @telegraph_not_there) == 0,
        target == 0 or Bitwise.band(target, 0x2) != 0,
        Bitwise.band(Map.get(row, :displayFlags) || 0, @telegraph_drawn) != 0,
        reduce: 0,
        do: (longest -> max(longest, Map.get(row, :telegraphTimeEndMs) || 0))
  end

  # The Medic's Fusion Probe (Spell.FusionProbe) detonates once: a detonation, at the end of its flight or by the
  # second press, names the probe it is at (`probe`, `at_probe/2`), and is cast only while that probe is out.
  defp probe_out(caster, %{probe: guid}), do: if(probe_launch(caster, guid), do: :ok, else: {:probe_gone, guid})
  defp probe_out(_caster, _request), do: :ok

  # ... and the launch ends with it: no tick follows, and it gets its ServerSpellFinish. The detonation's own DespawnUnit
  # row takes the probe away as it goes off; should it not go off (its Medic dies first), the probe goes all the same.
  defp end_probe(caster, %{probe: guid}) do
    {cast_id, launch} = probe_launch(caster, guid)

    caster = %{
      caster
      | pending: Map.delete(caster.pending, cast_id),
        finishing: Map.delete(caster.finishing, cast_id)
    }

    {caster, release} = release_child(caster, Map.get(launch, :parent_cast_id) || Map.get(launch, :parent))
    {caster, [finish_packet(cast_id) | release] ++ [{:despawn_field_unit, guid, @field_unit_lead_ms}]}
  end

  defp end_probe(caster, _request), do: {caster, []}

  # The launch of the probe `guid`: its cast id with its pending cast or its `finishing` entry, or nil.
  defp probe_launch(caster, guid),
    do: Enum.find(probe_launches(caster), fn {_id, launch} -> launch.probe.field.guid == guid end)

  defp probe_launches(caster) do
    for casts <- [caster.pending, caster.finishing], {_id, %{probe: %{}}} = launch <- casts, do: launch
  end

  # The second press's detector takes the Medic's own probe, the nearest within its reach
  # (Spell4AoeTargetConstraints 326: one unit, the closest, within 100 m; prerequisite 44534: the probe).
  defp with_probe(targets, spell4, caster, unit, now) do
    here =
      if FusionProbe.detector?(spell4),
        do: for({_id, %{probe: probe}} <- probe_launches(caster), do: FusionProbe.at(probe, now)),
        else: []

    here
    |> Enum.filter(&(Telegraph.distance(unit.position, &1.position) <= marker_range(spell4)))
    |> Enum.min_by(&Telegraph.distance(unit.position, &1.position), fn -> nil end)
    |> case do
      nil -> {targets, nil}
      field -> {targets ++ [target(@target_telegraph, FieldUnit.unit(field))], field}
    end
  end

  # A cast proxied at the probe `field` lands where that is, and only while the probe is out (`probe_out/2`).
  defp at_probe(%{target_id: guid} = request, %{guid: guid} = field),
    do: Map.merge(request, %{ground_position: field.position, field_unit: field, probe: guid})

  defp at_probe(request, _field), do: request

  # The launch's own detonation comes at the end of the flight, not where the probe is as the launch goes off.
  defp at_flown_probe(request, %{probe: %{} = probe}, at), do: at_probe(request, FusionProbe.at(probe, at))
  defp at_flown_probe(request, _cast, _at), do: request

  # The probe sets off as its launch goes off.
  defp probe_flight(%{probe: %{} = probe} = cast) do
    to = FusionProbe.at(probe, probe.launched_at + probe.move_ms).position
    if Map.get(cast, :went, false), do: [], else: [{:fly_field_unit, probe.field.guid, to, probe.move_ms}]
  end

  defp probe_flight(_cast), do: []

  # A player's press of a spell (Spell4Base) whose cast bar is still running
  # doesn't cast it again, and never cancels the cast under way: a cast can't
  # interrupt itself (bez-ykw, and the owner's double-tapped Telekinetic Strike
  # and hoverboard summon). The client refuses such a press itself with
  # SpellAlreadyCasting (WildStar64.exe 0x1403afb10: while the caster's current
  # cast has more time left than the queue window, else Queued), so a press
  # that reaches us mid-cast is refused the same way. Checked before the global
  # cooldown, which the cast started: a press queued behind it would replay
  # later and cast the spell a second time.
  #
  # Once the bar has run (an instant cast at once; a cast waiting only for its
  # effect delay) the client counts the cast as done, and so does this check:
  # the press goes on to the usual checks (the auto-attack's held-button
  # resends queue behind its own global cooldown channel) and the earlier cast
  # still lands.
  #
  # Not for the cast methods whose presses belong to the cast
  # (`CastMethod.repress_belongs_to_cast?/1`: RapidTap's next tap, ChargeRelease's
  # held key), a press that threshold_step/4 turned into a threshold step, or
  # casts the player didn't start (proxies, procs, activations). A field left at its
  # point (`CastMethod.press_held_ms/1`) goes on by itself: its cooldown says when the
  # next may be placed.
  defp check_not_casting(caster, spell4, request, threshold, now) do
    base = Map.get(spell4, :base_spell_id)

    casting? =
      user_initiated?(request) and is_nil(threshold) and is_integer(base) and
        not CastMethod.repress_belongs_to_cast?(spell4) and
        Enum.any?(caster.pending, fn {_id, cast} ->
          Map.get(cast.spell4, :base_spell_id) == base and
            Map.get(cast, :started_at, now) + CastMethod.press_held_ms(cast.spell4) > now
        end)

    if casting?, do: {:already_casting, spell4.id}, else: :ok
  end

  # A press of the unit whose use is still in its cast bar leaves that cast alone, as a press of an ability does
  # (above). The client refuses such a press itself, except where the spell's propertyFlags let it cast while casting
  # (0x1 or 0x10: 230 units, the Hellfire Tanks of 5583 among them): there it sends every press, and each one began the
  # bar again, so a player who pressed quickly never finished. An open window (ClientSideInteraction) is replaced as before.
  defp check_not_using(caster, spell4, %{activate_unit: unit_id} = request, now) when is_integer(unit_id) do
    using? =
      not user_initiated?(request) and
        Enum.any?(caster.pending, fn {_id, cast} ->
          Map.get(cast, :activate_unit) == unit_id and cast.spell4.id == spell4.id and
            Map.get(cast, :csi) != :waiting and Map.get(cast, :started_at, now) + cast.spell4.cast_time > now
        end)

    if using?, do: {:already_casting, spell4.id}, else: :ok
  end

  defp check_not_using(_caster, _spell4, _request, _now), do: :ok

  # Check the original press before turning it into a threshold step. Item uses,
  # generated casts and a released charge's parented stage are not new presses.
  defp check_held_charge(caster, spell4, request, now) do
    pressed_base = Map.get(request, :spell4_base_id) || Map.get(spell4, :base_spell_id)

    if user_initiated?(request) and Map.get(request, :parent_spell4_id, 0) in [0, nil] and
         is_nil(Map.get(request, :item_use)) do
      another_held? =
        Enum.any?(caster.thresholds, fn {_id, open} ->
          open.kind == :charge and charge_base(open) != pressed_base and
            open.expires_at > now
        end)

      if another_held? do
        {:charging, spell4.id}
      else
        # The held key belongs to the root it opened, even if a rank or Spell
        # Surge change would now resolve it to a different Spell4.
        case charge_of(caster, pressed_base) do
          {id, _open} -> {:ignore, id}
          nil -> :ok
        end
      end
    else
      :ok
    end
  end

  # A new activation replaces the activation cast still in flight (or CSI window open),
  # whatever its unit (but see `check_not_using/4`): one press can't count twice, a unit's effects (a summoned mount)
  # can't run twice, and clicking five survivors doesn't start five casts that all finish.
  defp cancel_pending_activation(%__MODULE__{pending: pending} = caster, _unit_id, unit) do
    {cancelled, kept} =
      Enum.split_with(pending, fn {_id, cast} ->
        # (An instant cast only waits for its own scheduling: a click right after it is
        # another click, not a replacement.)
        is_integer(Map.get(cast, :activate_unit)) and
          (cast.spell4.cast_time > 0 or Map.get(cast, :csi) == :waiting)
      end)

    for {id, cast} <- cancelled, do: log_ended(unit, id, cast, "a new activation replaced it")

    actions =
      Enum.flat_map(cancelled, fn {id, _cast} ->
        ended_early(id, @cast_result_spell_cancelled, Map.get(unit, :guid))
      end)

    {%{caster | pending: Map.new(kept)}, actions}
  end

  @doc """
  The client answered a ClientSideInteraction cast (castMethod 5:
  ClientSpellClientSideInteraction after the yes/no or minigame window that
  ServerSpellStart opened, client 0x14053dd00; `answer` is
  `BezgelorWorld.Zone.ClientSideInteractions.answer/1`'s):

    * `:started` (3): the interaction is under way and its result follows. The
      cast keeps waiting, now within the interaction's own time limit
      (`ClientSideInteractions.time_limit/1`: the row's duration and a grace),
      or the designed open-window limit when the row has none;
    * `:succeeded` (1): the cast executes (ServerSpellGo, its effects; for a
      unit's activate spell its Activate effect makes the activation count,
      `{:unit_activated, player, unit}`);
    * `:failed` (0): it ends with ServerSpellInterrupted1 (ClientSideInteractionFail);
    * `:cancelled` (2, before it started): it ends with ServerSpellInterrupted1
      (SpellCancelled: our choice of result; the client has closed its window).
  """
  @spec client_side_interaction(
          t(),
          pos_integer(),
          ClientSideInteractions.answer(),
          map(),
          integer(),
          world()
        ) :: {t(), [action()]}
  def client_side_interaction(%__MODULE__{} = caster, cast_id, answer, unit, now, world \\ %{}) do
    case {Map.get(caster.pending, cast_id), answer} do
      # The client starts an interaction once (0x140779a70).
      {%{csi: :waiting, csi_started_at: _}, :started} ->
        {caster, []}

      {%{csi: :waiting} = cast, :started} ->
        limit = ClientSideInteractions.time_limit(cast.spell4) || @csi_open_limit_ms
        cast = Map.merge(cast, %{csi_started_at: now, csi_deadline: now + limit})

        Logger.debug(
          "[Cast] #{player_guid(unit)} cast #{cast_id} (spell4 #{cast.spell4.id}): its client-side " <>
            "interaction started, the result is due within #{limit} ms"
        )

        {%{caster | pending: Map.put(caster.pending, cast_id, cast)},
         [{:schedule, limit, cast_id}]}

      {%{csi: :waiting} = cast, :succeeded} ->
        cast = %{cast | csi: :done}
        caster = %{caster | pending: Map.put(caster.pending, cast_id, cast)}
        execute_step(caster, cast_id, cast, unit, now, world)

      {%{csi: :waiting} = cast, :cancelled} ->
        log_ended(
          unit,
          cast_id,
          cast,
          "its client-side interaction was cancelled before it started"
        )

        drop(
          caster,
          cast_id,
          cast,
          ended_early(cast_id, @cast_result_spell_cancelled, Map.get(unit, :guid))
        )

      {%{csi: :waiting} = cast, :failed} ->
        log_ended(unit, cast_id, cast, "its client-side interaction failed")

        drop(
          caster,
          cast_id,
          cast,
          ended_early(cast_id, @cast_result_csi_fail, Map.get(unit, :guid))
        )

      _ ->
        {caster, []}
    end
  end

  defp execute_step(caster, cast_id, cast, unit, now, world) do
    cast = field_step(cast, now)
    spell4 = cast.spell4
    steps = Map.get(cast, :steps, [%{at: 0, phase: -1}])
    index = Map.get(cast, :step, 0)
    step = Enum.at(steps, index)
    last? = index >= length(steps) - 1 and not repeats?(cast)

    cond do
      index == 0 and target_gone?(cast, unit, world) ->
        log_ended(unit, cast_id, cast, "its target #{cast.target_id} is gone")

        drop(
          caster,
          cast_id,
          cast,
          ended_early(cast_id, @cast_result_target_unknown, Map.get(unit, :guid))
        )

      index == 0 and Map.get(cast, :user_initiated) == true and
          Pets.bot_summon_blocked?(unit, spell4.id) ->
        # Another summon took the last slot after both casts started.
        drop(
          caster,
          cast_id,
          cast,
          ended_early(cast_id, @cast_result_prereq_caster_cast, unit.guid)
        )

      # A channel whose target an earlier pulse broke or that left the world ends there: a dug-in node
      # breaks with no death state (`quiet_node_break/2`) and is removed when gathered, so nothing else
      # tells the client, which kept the gathering tool's animation running to the channel's end. (A
      # unit gone before the first execution fails the cast, above.)
      index > 0 and (node_broken?(cast, world) or target_gone?(cast, unit, world)) ->
        end_early(caster, cast_id, cast)

      # A gathering tool's channel ends when its player has walked out of reach of the node: its
      # pulses no longer land (`primary_reach/4`), and the client kept the tool's beam going.
      index > 0 and tool_out_of_reach?(cast, unit, world) ->
        end_early(caster, cast_id, cast)

      # A cast that lives on stacks its caster holds ends when they are spent: each phase of Blow Snow uses one Snow
      # Storage (`stacks_spent?/2`).
      index > 0 and stacks_spent?(spell4, unit) ->
        end_early(caster, cast_id, cast)

      # The item goes first: the zone uses it up and runs this execution again (`item_used/2`), or the cast ends.
      index == 0 and item_first?(cast, spell4, last?) and
          match?({:ok, _, _}, pay(cast, step, unit)) ->
        {caster, [{:item_used_first, cast.item_use, cast_id}]}

      true ->
        execute_paid_step(
          caster,
          cast_id,
          cast,
          unit,
          now,
          world,
          spell4,
          steps,
          index,
          step,
          last?
        )
    end
  end

  # Whether the spell's own caster persistence row (Spell4 aura slot, prerequisiteIdCasterPersistence) asks for stacks of an
  # aura (`Prerequisite.stacks_only?/1`) the caster no longer has. Only such a row ends a cast under way; the other
  # persistence rows are the auras' (`Spell.AuraEffects`). Blow Snow (77846, prerequisite 36427: stacks of Snow Storage
  # 77849) is the one spell of several executions with such a row.
  defp stacks_spent?(spell4, unit) do
    id = spell4.id |> Store.get_spell4_aura() |> Map.get(:prerequisiteIdCasterPersistence, 0)
    is_integer(id) and id > 0 and Prerequisite.stacks_only?(id) and not Prerequisite.met?(id, unit)
  end

  defp node_broken?(cast, world) do
    with id when is_integer(id) and id != 0 <- Map.get(cast, :target_id),
         lookup when is_function(lookup, 1) <- Map.get(world, :unit),
         %{entity_type: 5, alive?: false} <- lookup.(id) do
      true
    else
      _ -> false
    end
  end

  defp tool_out_of_reach?(cast, unit, world) do
    with %{type: :player} <- unit,
         true <- BezgelorWorld.Harvest.Tools.tool_spell?(cast.spell4.id),
         id when is_integer(id) and id != 0 <- Map.get(cast, :target_id),
         lookup when is_function(lookup, 1) <- Map.get(world, :unit),
         %{} = target <- lookup.(id) do
      primary_reach(cast.spell4, unit, target, world) != :ok
    else
      _ -> false
    end
  end

  @doc "The node this caster's gathering tool is working on (`BezgelorWorld.Harvest.Tools`), nil when it is not."
  @spec gathering(t()) :: non_neg_integer() | nil
  def gathering(%__MODULE__{pending: pending}) do
    Enum.find_value(pending, fn {_id, cast} ->
      if BezgelorWorld.Harvest.Tools.tool_spell?(cast.spell4.id), do: Map.get(cast, :target_id)
    end)
  end

  # A cast whose last execution runs again every `repeat_ms` (`start/6`).
  defp repeats?(%{repeat_ms: ms}) when is_integer(ms) and ms > 0, do: true
  defp repeats?(_cast), do: false

  # A field (a script's cast with `field: true`): an Aura cast method spell whose telegraphs stay on the ground for the
  # spell's duration (Spell4.spellDuration) and strike whoever stands in them at each tick of its periodic rows. Its
  # execution runs again every tick (`repeat_ms`, the shortest tickTime of its periodic Damage and Transference rows) at
  # the telegraphs its cast placed, until the duration is up; the last tick is the execution that ends the cast. Each
  # execution's periodic rows strike once (`field_row/3`), so a unit that walks out takes no more ticks, and one that
  # walks in takes them from then on. Without it the engine puts such a row as an aura on the units in the telegraphs at
  # the one execution (`bound_periodic_damage/2`): it ticked on them for the whole duration wherever they went, and on
  # nobody who walked in later (Darkwitch Gurka's Afflicted Soil, upstream #2456). Designed (opt-in, the encounter
  # ability's `"field": true`; class fields such as Telekinetic Storm keep the aura). The field a Medic's Restrictor
  # leaves behind is one too (`laid_field?/3`): its periodic row is a Proxy, which casts its Snare at each tick. So are
  # Field Probes' two fields (`probe_field?/3`).
  #
  # The Medic's Fusion Probe (Spell.FusionProbe) is a laid field that flies: its launch lasts until removed, so its rows
  # say when it ends, and its area is where the probe is at each tick.
  defp field_step(%{flying_field: true, field_unit: %{} = field} = cast, now) do
    probe = Map.get(cast, :probe) || FusionProbe.new(cast.spell4, field, now)
    here = FusionProbe.at(probe, now)
    tick = field_tick(cast.spell4)

    cast =
      Map.merge(cast, %{
        probe: probe,
        field_unit: here,
        ground_position: here.position,
        telegraphs: Enum.map(cast.telegraphs, &%{&1 | position: here.position}),
        # (its launch was paid for as it went off; a tick is no pulse of a channel)
        costs: if(Map.get(cast, :went, false), do: [], else: cast.costs)
      })

    if now + tick < probe.launched_at + probe.life_ms,
      do: Map.put(cast, :repeat_ms, tick),
      else: cast |> Map.delete(:repeat_ms) |> Map.put(:hold_finish_ms, FusionProbe.finish_hold(probe, now))
  end

  defp field_step(%{field: true, spell4: spell4} = cast, now) do
    # A laid field that went off is on the ground: the unit its press was aimed at may walk off, die or be gone.
    cast =
      if Map.get(cast, :laid_field) == true and Map.get(cast, :went) == true and Map.get(cast, :field_unit) == nil,
        do: Map.merge(cast, %{target_id: 0, aimed_at: nil}),
        else: cast

    cast =
      case cast do
        %{field_until: until} when is_integer(until) ->
          cast

        _ ->
          tick = field_tick(spell4)
          duration = Map.get(spell4, :duration) || 0

          if tick > 0 and duration > tick,
            do:
              Map.merge(cast, %{field_until: now + duration, repeat_ms: tick, quiet_repeats: true}),
            else: Map.put(cast, :field_until, now)
      end

    # The tick whose next one would fall at or after the end is the last. A laid field stays drawn until its end.
    cond do
      not repeats?(cast) or now + cast.repeat_ms < cast.field_until ->
        cast

      Map.get(cast, :laid_field) == true ->
        cast |> Map.delete(:repeat_ms) |> Map.put(:hold_finish_ms, cast.field_until - now)

      true ->
        Map.delete(cast, :repeat_ms)
    end
  end

  defp field_step(cast, _now), do: cast

  # A cast that is one tick of an aura its unit has carried since it stands there (`BezgelorData.StandingAuras`; the request's
  # `aura_tick_of` is the id the client knows that aura by). The client was shown it with the unit
  # (`BezgelorProtocol.CreatureView`), so the tick sends no ServerSpellStart and no ServerSpellFinish, and a
  # ServerSpellGo only when it reaches somebody. It strikes players and units a player owns.
  defp aura_tick?(request), do: is_integer(Map.get(request, :aura_tick_of))

  defp aura_strikes?(%{aura_takes: guids}, guid, _unit) when is_list(guids), do: guid in guids
  defp aura_strikes?(_cast, _guid, unit), do: Faction.player_side?(unit)

  defp struck_entries_gone(_cast_id, []), do: []

  defp struck_entries_gone(cast_id, guids),
    do: [{:to_all, :server_spell_buff_remove, encode(%ServerSpellBuffRemove{server_unique_id: cast_id, targets: guids})}]

  # The tick of a field: the shortest tickTime of its periodic Damage, Transference and area Proxy rows (0: none).
  defp field_tick(spell4) do
    spell4.id
    |> Store.get_spell4_effects()
    |> Enum.filter(&(periodic_damage_row?(&1) or periodic_area_proxy?(&1) or probe_tick?(&1, spell4)))
    |> Enum.map(&Map.get(&1, :tickTime))
    |> Enum.min(fn -> 0 end)
  end

  defp periodic_damage_row?(row),
    do:
      Map.get(row, :effectType) in [@effect_damage, @effect_transference] and
        (Map.get(row, :tickTime) || 0) > 0

  defp probe_tick?(row, spell4), do: FusionProbe.launch?(spell4) and FusionProbe.tick_row?(row)

  # A Proxy row that casts its spell (dataBits01) at the units in the telegraphs every tickTime.
  defp periodic_area_proxy?(row),
    do:
      Map.get(row, :effectType) == @effect_proxy and (Map.get(row, :tickTime) || 0) > 0 and
        (Map.get(row, :dataBits01) || 0) > 0 and
        Bitwise.band(Map.get(row, :targetFlags) || 0, @target_telegraph) != 0

  # A held cast's Go (`repeat_ms`). With `quiet_repeats` an execution after the first that strikes nobody sends none: each
  # Go is a new execution on the client, which starts the spell's visuals on the caster again, and a Botherbot's Smashy,
  # held on every 250 ms, restarted four times a second (guess: that this is what kept its spin from showing as it ran;
  # Scripts.ProtogamesAcademy.Botherbot). An execution that strikes someone still sends its Go, for its hits.
  # A laid field's later ticks send none at all: the spell each casts at the units in it has its own.
  defp go_packet(%{laid_field: true, went: true}, _hit, _go), do: []
  defp go_packet(%{quiet_repeats: true, went: true}, [], _go), do: []
  defp go_packet(_cast, _hit, go), do: [{:to_all, :server_spell_go, go}]

  @doc """
  What a viewer who comes later is sent of the casts this caster holds on (`repeat_ms`), `[{opcode, packet}]`: each
  one's ServerSpellStart, and its first ServerSpellGo without the units it struck, both placed where the caster was at
  its last execution (a beam moves on). The client draws a held cast's telegraph from those two, once; whoever came
  into view after them saw nothing until it hit.
  """
  @spec held_view(t()) :: [{atom(), struct()}]
  def held_view(%{pending: pending}),
    do: for({_id, %{shown: shown}} when is_list(shown) <- pending, packet <- shown, do: packet)

  # A held cast went off: what `held_view/1` shows of it, from where its caster is now. (`shown` as the cast's start
  # left it: a field, which repeats only from its first execution on, has none.)
  defp went(%{pending: pending} = caster, cast_id, %{shown: [{_, start} | went]} = cast, go, unit)
       when is_map_key(pending, cast_id) do
    phase = for({:server_spell_go, first} <- went, do: first.phase) |> List.first(go.phase)
    go = %{go | target_infos: [], phase: phase}

    start = %{
      start
      | field_position: Map.get(cast, :ground_position) || drawn_at(cast.spell4, cast, unit) || unit.position,
        yaw: yaw(unit),
        initial_positions: placed(start.initial_positions, go.initial_positions, :unit_id),
        telegraph_positions:
          placed(start.telegraph_positions, go.telegraph_positions, :telegraph_id)
    }

    put_in(caster.pending[cast_id][:shown], [{:server_spell_start, start}, {:server_spell_go, go}])
  end

  defp went(caster, _cast_id, _cast, _go, _unit), do: caster

  # The positions of a start, each where the Go has the same unit or telegraph.
  defp placed(positions, now, key) do
    now = Map.new(now, &{&1[key], &1})

    Enum.map(positions, fn p ->
      case now[p[key]] do
        %{position: position, yaw: yaw} -> %{p | position: position, yaw: yaw}
        nil -> p
      end
    end)
  end

  # The caster turned to look at the cast's target where it stands now (a tracking cast, `track: true`); as it is
  # when the target is itself, gone, or not to be looked up.
  defp toward_target(unit, cast, world) do
    with id when is_integer(id) and id != 0 <- Map.get(cast, :target_id),
         false <- id == unit.guid,
         lookup when is_function(lookup, 1) <- Map.get(world, :unit),
         %{position: {_, _, _} = at} <- lookup.(id),
         {_, _, _} = from <- Map.get(unit, :position) do
      {_, pitch, roll} = Map.get(unit, :rotation) || {0.0, 0.0, 0.0}
      %{unit | rotation: {BezgelorCore.Telegraph.angle_to(from, at), pitch, roll}}
    else
      _ -> unit
    end
  end

  # A script's `strikes:` names the only creatures its telegraphs take.
  defp struck?(%{strikes: [_ | _] = ids}, candidate), do: Map.get(candidate, :creature_id) in ids
  defp struck?(_cast, _candidate), do: true

  # A cast with `max_height:` (a script's) takes only units within that many metres above or below its telegraph: the
  # Ruins of Kel Voreth's Phase Blast struck a player 20 m over its circle on the ground, inside the beam (a community
  # tester, in game; the telegraph test itself is flat). Without it every height counts, as before.
  defp within_height?(cast, %{position: {_, ty, _}}, %{position: {_, y, _}}) do
    case Map.get(cast, :max_height) do
      h when is_number(h) -> abs(y - ty) <= h
      _ -> true
    end
  end

  defp within_height?(_cast, _telegraph, _candidate), do: true

  # Where the cast's target stands now (a cast that follows it, `follow_target: true`), or stood as the cast began when
  # that unit is gone and the cast goes on without it (`finishes_without_target?/3`); nil without one.
  defp target_point(cast, unit, world) do
    with id when is_integer(id) and id != 0 <- Map.get(cast, :target_id),
         false <- id == unit.guid,
         lookup when is_function(lookup, 1) <- Map.get(world, :unit),
         %{position: {_, _, _} = at} <- lookup.(id) do
      at
    else
      _ -> if Map.get(cast, :at_player_side?), do: Map.get(cast, :target_position)
    end
  end

  # The unit the cast was aimed at is no longer in the world (it despawned, left or was removed
  # while the cast went off): the cast fails with TargetUnknown and none of its effects run, not
  # even those aimed at the caster (a quest item's QuestAdvanceObjective on the player counted a
  # Dominion Analyst the railgun had already despawned, Q3769). Without a world lookup (pure
  # tests) the target is taken as there.
  # (A cast's field unit is never gone while the cast runs: Spell.FieldUnit.)
  # A creature's cast at a player or a player's pet goes on without it (`finishes_without_target?/3`).
  defp target_gone?(%{field_unit: %{guid: id}, target_id: id}, _unit, _world), do: false

  defp target_gone?(cast, unit, world) do
    with id when is_integer(id) and id != 0 <- Map.get(cast, :target_id),
         false <- id == unit.guid,
         lookup when is_function(lookup, 1) <- Map.get(world, :unit) do
      lookup.(id) == nil and not finishes_without_target?(cast, unit, world)
    else
      _ -> false
    end
  end

  # A creature's cast that was aimed at a player or a player's pet (`note_targets/2`) finishes where it was aimed when
  # that unit is gone: its telegraphs lie where they were placed and take who stands in them, and the rows aimed at the
  # unit itself reach nobody. Only while the creature still fights someone else (the world's `fights_on?`): with the end
  # of its fight its cast ends. A cast at any other unit ends with that unit: scripts take their units away on purpose.
  # So does one that turns after its target (`track: true`, `toward_target/3`): with nobody to follow it has no aim.
  # Designed (docs/design/designed-values.md, Combat: creatures).
  defp finishes_without_target?(%{track: true}, _unit, _world), do: false

  defp finishes_without_target?(%{at_player_side?: true}, unit, world) do
    case Map.get(world, :fights_on?) do
      fights_on? when is_function(fights_on?, 1) -> fights_on?.(unit.guid)
      _ -> false
    end
  end

  defp finishes_without_target?(_cast, _unit, _world), do: false

  @doc """
  Notes in each of a creature's pending casts whether its target is a player or a player's pet (`player_side?`, asked
  with the target's unit id), while that unit is still there to ask about. Each cast is asked about once.
  """
  @spec note_targets(t(), (term() -> boolean())) :: t()
  def note_targets(%__MODULE__{pending: pending} = caster, player_side?) do
    noted =
      Map.new(pending, fn {id, cast} ->
        {id, Map.put_new_lazy(cast, :at_player_side?, fn -> player_side?.(Map.get(cast, :target_id)) end)}
      end)

    %{caster | pending: noted}
  end

  defp execute_paid_step(
         caster,
         cast_id,
         cast,
         unit,
         now,
         world,
         spell4,
         steps,
         index,
         step,
         last?
       ) do
    case pay(cast, step, unit) do
      {:error, vital} ->
        log_ended(unit, cast_id, cast, "the caster can't pay vital #{vital}")

        drop(
          caster,
          cast_id,
          cast,
          ended_early(
            cast_id,
            Vital.cast_result(vital, Map.get(unit, :class)),
            Map.get(unit, :guid)
          )
        )

      {:ok, cost_actions, emm} ->
        pending =
          if last?,
            do: Map.delete(caster.pending, cast_id),
            else:
              Map.put(
                caster.pending,
                cast_id,
                %{cast | step: min(index + 1, length(steps) - 1)}
                |> Map.put(:went, true)
                |> keep_vitals_paid_from(unit, cost_actions)
              )

        caster = %{caster | pending: pending}

        # Threshold spells start their cooldown when their window closes;
        # others on their first execution.
        {caster, cooldown_actions} =
          if index == 0 and thresholds(spell4) == [],
            do: start_cooldown(caster, spell4, now, unit, cast, :before_go),
            else: {caster, []}

        # Player telegraphs are placed at execution, at the caster's current
        # position and facing (NexusForever SelectTargets -> InitialiseTelegraphs);
        # a creature's were placed when its cast started.
        # A repeating cast's are placed again at each execution, where its caster now faces: a Fire Totem turns
        # while it holds its cone on (`repeat_ms`).
        # A tracking cast's (`track: true`) are placed again too, from the caster turned to its target as it stands
        # now: Wrathbone's Flame Breath follows the tank who moves during the cast.
        # A player's cast at another unit (`aimed_at/2`) places its target rows on that unit.
        aim = aim_point(cast, world)
        # A creature that follows its target (`follows_target`, an ore wurm): its target rows are
        # placed where the target is now, as the client draws them on the target, moving with it.
        followed = follow_point(cast, unit, world)
        placement = Map.get(cast, :ground_position) || aim || followed

        telegraphs =
          cond do
            # (a field's stay where its cast placed them: `field_step/2`)
            Map.get(cast, :field) == true and is_list(Map.get(cast, :telegraphs)) ->
              cast.telegraphs

            followed != nil ->
              telegraphs(spell4, drawing_unit(unit, cast), followed)

            repeats?(cast) ->
              telegraphs(spell4, drawing_unit(unit, cast), placement)

            Map.get(cast, :track, false) ->
              telegraphs(spell4, unit |> toward_target(cast, world) |> with_parent(cast), Map.get(cast, :ground_position))

            Map.get(cast, :follow_target, false) ->
              telegraphs(spell4, drawing_unit(unit, cast), target_point(cast, unit, world))

            # A turning cast's (`turning: true`) are placed again too, from the facing its caster has now: a script
            # turns it between executions (the Protostar Hazard Training Course's Cross CCW, whose arms sweep round).
            Map.get(cast, :turning, false) ->
              telegraphs(spell4, drawing_unit(unit, cast), placement)

            origin = Map.get(cast, :pre_move_origin) ->
              pre_move_telegraphs(spell4, unit, origin, placement, caster.blinked)

            true ->
              Map.get(cast, :telegraphs) ||
                spell4
                |> telegraphs(drawing_unit(unit, cast), placement)
                |> field_rows_at_origin(spell4, cast, with_parent(unit, cast), placement)
          end

        # A multiphase spell's telegraphs, like its effects, belong to phases
        # (TelegraphDamage.phaseFlags: Static Wave's ring closing in a step per
        # second, Thunder Cross's X growing outwards).
        telegraphs = TelegraphRows.of_step(telegraphs, spell4.id, step.phase)

        cast = cast |> spare_pulsed(caster, now) |> Map.put(:step_at, step.at)
        {targets, missed} = select_targets(cast, unit, telegraphs, world, step.phase)
        caster = note_pulsed(caster, cast, targets, now)

        # False Retreat's Return takes the caster's own marker (Spell.DesignedLinks).
        {targets, marker} =
          targets |> without_jumpers(spell4, unit) |> with_marker(spell4, cast, unit, world)

        {targets, probe} = with_probe(targets, spell4, caster, unit, now)

        if Map.get(cast, :telegraphs) && Map.get(unit, :type) == :creature,
          do: log_telegraph_hit(unit, cast_id, cast, telegraphs, targets, world)

        log_zero_targets(spell4, unit, targets, step.phase, emm, {telegraphs, world})

        # A player whose execution strikes a hostile unit is in combat from that hit on
        # (`strikes?/5`), and so are the casts it sets off, whenever they execute, and the
        # player's other casts until the zone has them in combat (`just_struck?/3`).
        strikes? = strikes?(unit, spell4, targets, step.phase, emm)
        caster = if strikes?, do: %{caster | struck_at: now}, else: caster
        engaged? = Map.get(cast, :engaged, false) or strikes? or just_struck?(caster, unit, now)

        unit = if engaged?, do: Map.put(unit, :in_combat?, true), else: unit

        # ... and the cast's later executions too (Pulse Blast's last hit reaches 13 m, its
        # first 29 m).
        caster =
          if engaged? and not last?,
            do: update_in(caster.pending[cast_id], &Map.put(&1, :engaged, true)),
            else: caster

        # A channel's first pulse is the attack from stealth; its later ones are not. The phases of
        # any other cast are one attack (Impale's damage is in its second).
        opener = if index == 0 or cast.kind != :channel, do: Map.get(cast, :opener)

        # "Your next Rive is a guaranteed critical hit" (Spell.ForcedAction): the buffs this cast uses
        # as it goes off. One that was cancelled or interrupted before never gets here, and keeps them.
        next_crits =
          if index == 0 and not Map.get(cast, :went, false),
            do: ForcedAction.used_next_crits(unit, spell4.id),
            else: []

        # "Gamma Rays and Triage have a 100% chance to Critically hit" (Surgical's Empower), as the cast
        # goes off: Gamma Rays' side beams go off with it, before the Empower that same cast may grant.
        group_crit? = ForcedAction.group_crit?(Map.get(unit, :group_crits, []), spell4.id)

        params = %{
          opener: opener,
          cast_id: cast_id,
          forced_crit: next_crits != [] or group_crit?,
          taxi_node: Map.get(cast, :taxi_node),
          visual_only: Map.get(cast, :visual_only, false),
          death_save: Map.get(cast, :death_save, false),
          phase: step.phase,
          emm: emm,
          root_spell4_id: root_spell4_id(cast, spell4),
          cast_root: Map.get(cast, :activate_root) || cast_id,
          attack: attack(cast, cast_id, unit, now),
          periodic_origin: Map.get(cast, :periodic_origin, false),
          lethal_crit_group: Map.get(cast, :lethal_crit_group),
          announce_cast_id: announce_cast_id(cast, cast_id),
          # (a field's last pulse puts nothing on that ends with the field, `CastMethod.ends_with_channel?/1`: designed)
          field_over: last? and cast.kind == :channel and CastMethod.pulsing_field?(spell4),
          go_shift: Map.get(cast, :go_shift, 0),
          carried_rows: Map.get(cast, :carried_rows),
          ground_position: Map.get(cast, :ground_position),
          skip_proxies: Map.get(cast, :skip_proxies, []),
          # Where a creature's cast was aimed when it started (its target-placed telegraphs): a move
          # to the target goes there when the target has left them (`SupportEffects`, ForcedMove).
          target_position: if(Map.get(unit, :type) == :creature, do: followed || Map.get(cast, :target_position)),
          # (a held cast: `held_area_proxy/3`)
          held: repeats?(cast),
          # (a field's tick, and whether this is a tick after its first: `field_row/3`)
          field:
            if(Map.get(cast, :field) == true,
              do: %{tick: field_tick(spell4), again: Map.get(cast, :went, false)}
            )
        }

        # Its rows' caster prerequisites find the stealth the press found, and an Esper who stood still
        # for the whole cast (Spell.StandingStill), for this cast's rows only.
        effect_caster = if opener, do: Map.put(unit, :stealthed?, true), else: unit
        effect_caster = StandingStill.caster(effect_caster, Map.get(cast, :standing_still))
        effect_caster = with_vitals_paid_from(effect_caster, cast)

        {targets, effect_actions, proxies} =
          execute_effects(spell4, effect_caster, targets, world, params)

        proxies =
          if Map.get(cast, :carried_rows) do
            []
          else
            proxies = proxies ++ ground_proxies(spell4, cast, targets, unit, params)
            proxies = proxies ++ empty_point_proxies(spell4, cast, proxies, telegraphs, unit, params)
            Enum.map(proxies, &laid_at_foe(&1, targets, unit))
          end

        # The field unit an empty-point shot is aimed at is placed now, ahead of its shot.
        field_spawns =
          for %{field_unit: field, field_spawned: true} <- proxies, do: {:spawn_field_unit, field}

        # It stands in for the foe the cast didn't find: listed as a telegraph target (0x4) of this
        # cast, with no effect, so the client plays the cast's visuals for its telegraph targets
        # (Spell4Visual targetTypeFlags 0x4, such as a ground effect) there, as on a foe it hit.
        # (Not a unit laid where a foe it did hit stands: `laid_at_foe/3`.)
        targets =
          targets ++
            for %{field_unit: field, field_spawned: true} = proxied <- proxies,
                not Map.has_key?(proxied, :laid_at_foe),
                do: @target_telegraph |> target(FieldUnit.unit(field)) |> Map.put(:target_shown, true)
        proxies = proxies |> at_marker(marker) |> Enum.map(&at_probe(&1, probe))

        # A Dazeroot hit by the horn's Buzzbing proxy counts once for challenge 480.
        # Spare that unit on later pulses of this channel, as for a scripted telegraph.
        caster =
          if spell4.id == 34_573 and not last? and proxies != [] do
            hit = for %{spell4_id: 35_485, target_id: id} <- proxies, do: id
            update_in(caster.pending[cast_id].spared, &(hit ++ &1))
          else
            caster
          end

        # Pulse Blast and Mortar Strike visit their overlapping areas strongest first.
        # Count a selected foe even on a deflect. The remaining slots and targets
        # travel with this cast only, as for Projected Spirit below.
        caster =
          if not last? and Map.get(unit, :type) == :player and
               Map.get(spell4, :base_spell_id) in [22_522, 25_653] do
            hit = for %{flags: @target_telegraph, unit: %{guid: id}} <- targets, do: id
            update_in(caster.pending[cast_id], &Map.update(&1, :reached, hit, fn before -> before ++ hit end))
          else
            caster
          end

        # A line that takes each unit once keeps whom it has cast its spell at (`@once_per_cast_lines`).
        caster =
          if once_per_cast_line?(spell4) and not last? do
            hit = for p <- proxies, do: Map.get(p, :target_id, unit.guid)
            update_in(caster.pending[cast_id], &Map.update(&1, :reached, hit, fn before -> before ++ hit end))
          else
            caster
          end

        effect_actions =
          map_landed(effect_actions, fn
            {:apply_aura, target, aura} ->
              {:apply_aura, target,
               aura
               |> of_cast(cast, cast_id)
               |> to_next_pulse(cast, spell4, index)
               |> with_closing_row(target, effect_actions)
               |> Tether.anchored(Map.get(cast, :origin_unit))
               # An unscripted creature's ability, or a player's: the Tether's anchor unit is placed (Zone.TetherAnchors).
               |> Tether.to_place(place_tether_anchor(cast, unit, target))
               |> with_subdue_at(Map.get(cast, :subdue_at))}

            # A look that lands late (`late_look/5`) is this cast's aura all the same.
            {:impact, ms, target, [{:apply_aura, target, %{disguise: _} = aura}], blocked} ->
              {:impact, ms, target, [{:apply_aura, target, of_cast(aura, cast, cast_id)}], blocked}

            # The cast a pet came from (its root, through the proxies): Spectral Swarm's
            # three Proxy rows each cast the summon, and those pets stand together
            # (Zone.Pets.summon/3).
            {:summon_pet, owner, spec} ->
              {:summon_pet, owner, Map.put(spec, :cast_root, params.cast_root)}

            action ->
              action
          end)

        effect_actions =
          effect_actions
          |> activation_actions(cast, spell4, unit, index)
          |> treatment_through(cast, spell4, unit, last?, targets)
          |> couple_fuel_tank_activation(spell4)
          |> count_before_it_goes()

        {caster, effect_actions} = dedupe_activations(caster, cast_id, cast, effect_actions)

        {item_actions, effect_actions} =
          item_execution(cast, spell4, unit.guid, index, last?, effect_actions)

        # ModifySpellCooldown effects change the caster's own cooldowns. The
        # client applies the effect itself when ServerSpellGo lists it
        # (Spell.CooldownModifier), so the new cooldowns are sent after the Go:
        # sent before, the client would apply a reduction twice.
        {cooldown_mods, effect_actions} =
          Enum.split_with(effect_actions, fn
            {:modify_cooldown, _, _, _, _} -> true
            {:lasting_cooldown_modifier, _, _} -> true
            _ -> false
          end)

        caster = drop_removed_resets(caster, unit.guid, effect_actions)

        carried = Map.get(cast, :restore_cooldown_auras, %{})
        {caster, before_restore, cooldown_changes} =
          modify_cooldowns(caster, cooldown_mods, carried, now)

        caster =
          if cooldown_mods == [],
            do: caster,
            else: remember_shared_cooldown_resets(caster, unit.guid, spell4.id, targets, now)

        # ActivateSpellCooldown effects start one of the caster's abilities' cooldowns.
        {activated, effect_actions} = Enum.split_with(effect_actions, &match?({:activate_cooldown, _}, &1))
        {caster, cooldown_changes} = activate_cooldowns(caster, activated, unit, now, cooldown_changes)

        # ModifyAbilityCharges effects change the caster's own charges.
        {charge_mods, effect_actions} =
          Enum.split_with(effect_actions, &match?({:modify_charges, _, _}, &1))

        {caster, charge_actions} =
          modify_charges(caster, charge_mods, Map.get(unit, :ability_tiers, %{}))

        modify_actions = charge_actions

        # Teleports go after ServerSpellGo: NexusForever's TeleportTo only
        # queues the map change, which happens after the cast has finished;
        # so does a summoned mount (added to the map at its next update).
        {teleports, effect_actions} =
          Enum.split_with(effect_actions, fn
            {tag, _, _} when tag in [:teleport, :summon_mount] -> true
            {:recall, _} -> true
            {:house_recall, _} -> true
            {:housing_escape, _} -> true
            _ -> false
          end)

        # Spells the tables don't link but the ability's tooltip does
        # (Spell.DesignedLinks: Pulse Blast's Volatility), at the last execution. A Fusion Probe's go with its
        # launch, not with the last tick of its flight: its Medic is marked while it is out (`Spell.FusionProbe`).
        links? = if is_map_key(cast, :probe), do: not Map.get(cast, :went, false), else: last?

        designed =
          if links?,
            do:
              Enum.map(DesignedLinks.on_finish(spell4), &Map.put(aimed_command(spell4, targets, unit, world), :spell4_id, &1)) ++
                Enum.map(DesignedLinks.on_finish_self(spell4), &%{spell4_id: &1, target_id: unit.guid}) ++
                Enum.map(DesignedLinks.on_finish_around(spell4), &%{spell4_id: &1, ground_position: unit.position}) ++
                Enum.map(DesignedLinks.on_finish_if_met(spell4, unit), &%{spell4_id: &1, target_id: unit.guid}),
            else: []

        # ... and at the first (Tier 8 Whirlwind's opening hit and pull).
        designed =
          if index == 0 and not Map.get(cast, :went, false),
            do: Enum.map(DesignedLinks.on_cast(spell4), &%{spell4_id: &1}) ++ designed,
            else: designed

        # ... and on the first landed damage of this shot (Quick Draw's Tier 4 Swiftness) or pulse
        # (Tier 8 Frenzy's Defense, while its channel runs).
        {designed, effect_actions} =
          spell4
          |> DesignedLinks.on_hit()
          |> Enum.reject(&channel_over?(caster, &1, params.cast_root))
          |> hit_links(designed, effect_actions, cast_id)

        # ... and once its move is done (Shield Boost's Defense). The zone moves the caster after this
        # execution, so the cast waits a moment: made now, its telegraph would lie where the caster was.
        designed =
          if last?,
            do: designed ++ Enum.map(DesignedLinks.after_move(spell4), &%{spell4_id: &1, spread_ms: 1}),
            else: designed

        # Barrier's proc row 228564 calls this self-removal spell on the next Crisis Wave.
        # Dispatch it for the successful modified cast only, not for a refused press.
        designed =
          if last? and Map.get(spell4, :barrier_bonus, false),
            do: [%{spell4_id: 87_439} | designed],
            else: designed

        # ... and Pounce with no foe in reach (DesignedLinks.unaimed/2, behind a switch).
        designed = designed ++ Enum.map(DesignedLinks.unaimed(spell4, proxies), &%{spell4_id: &1})

        # ... and the void casing a Magnum shot throws (DesignedLinks.casing/1).
        designed = if last?, do: designed ++ casing_requests(spell4, unit, world), else: designed

        # Restoring a buff does not trigger any of its cast's additional spells.
        designed = if Map.get(cast, :carried_rows), do: [], else: designed

        # A single cast's last execution keeps its ServerSpellFinish until the casts it
        # proxies have finished (`schedule_finish/6`): they carry its cast id.
        # (Not a laid field's: it ends with its duration, not with the last spell it cast. Nor Locus of Power's, whose
        # collapse leaves a debuff of 10 s.)
        proxied_field? = Map.get(cast, :owns_field_unit) == true and proxied_field_spell?(spell4)
        laid? = Map.get(cast, :laid_field) == true or proxied_field?
        tracked? = last? and Map.get(cast, :kind, :single) == :single and not laid?
        parent = if tracked?, do: %{parent_cast_id: cast_id}, else: %{}

        # What a default attack casts starts the abilities' global cooldown (`starts_global_cooldown?/1`).
        parent =
          if Map.get(cast, :launches_attack, false),
            do: Map.put(parent, :launched_by_attack, true),
            else: parent

        caster =
          if Map.get(cast, :launches_attack, false) and proxies == [],
            do: put_in(caster.global_cooldowns[:empty_swing], now + empty_swing_ms(spell4)),
            else: caster

        # Proxy effects: the caster casts the proxied spell with the target resolved
        # by the effect, which runs through the same loop (not
        # user-initiated, parented to this spell).
        {caster, proxy_actions, children} =
          (launch_passives(cast, spell4, index, unit) ++ proxies ++ designed)
          # An Illusion's Removal that a later cast of Illusionary Blades has overtaken.
          |> Enum.reject(
            &BezgelorWorld.Spell.Illusion.early_removal?(Map.get(&1, :spell4_id), unit, now)
          )
          # A spell the caster's script casts itself, on units of its own (`scripted_proxies`).
          |> Enum.reject(&scripted_proxy_spell?(&1, unit))
          # Proxies a script's cast leaves to the script (`skip_proxies`): Wrathbone's Magma Rock 76999 throws 77000 at
          # where its circle stopped, which the script knows and the cast's target (the player) does not.
          |> Enum.reject(&(Map.get(&1, :spell4_id) in Map.get(cast, :skip_proxies, [])))
          |> Enum.reduce({caster, [], 0}, fn proxied, {caster, acc, children} ->
            # A player's early Go (`go_shift`): the proxy still goes off when it did. The later
            # points of a ProxyLinearAE line (`spread_ms`) wait for any caster.
            own = Map.get(proxied, :proxy_delay_ms, 0) + Map.get(cast, :go_shift, 0)
            delay = proxy_wait(unit, proxied, own) + Map.get(proxied, :spread_ms, 0)

            request =
              proxied
              |> at_casters_tier(unit)
              |> Map.drop([:proxy_effect_id, :proxy_delay_ms, :spread_ms, :laid_at_foe])
              |> Map.merge(%{
                user_initiated: false,
                parent_spell4_id: spell4.id,
                root_spell4_id: root_spell4_id(cast, spell4),
                activate_root: params.cast_root,
                attack: params.attack
              })
              # A point cast by a helper unit (`proxy_helpers`) is not this cast's child: the helper's
              # cast never reports back to this caster.
              |> Map.merge(if(helper_point?(unit, proxied), do: %{}, else: parent))
              |> Map.put(:restore_cooldown_auras, carried)
              # The units a script's cast spares, its proxies spare too (Iruki's Meteor Fire field: 76271 proxies 76278,
              # whose periodic 76532 would otherwise go with whoever stood in it).
              |> Map.merge(
                if(Map.get(cast, :spared, []) != [], do: %{spared: cast.spared}, else: %{})
              )
              |> Map.merge(
                if(Map.get(cast, :keep_aura_open, false), do: %{keep_aura_open: true}, else: %{})
              )
              # The field a creature's ability lays with a Proxy row is of that ability (`stand_field/10`).
              |> own_ability_of(cast)
              |> with_target_position(unit, world)
              |> where_warned(cast)
              |> with_ground_position(cast, unit)
              |> at_flown_probe(cast, now + delay)
              |> with_drawn_telegraphs(cast, unit)
              |> with_origin_unit(cast)
              |> with_pre_move_origin(spell4, unit, delay, now)
              |> then(
                &if(params.periodic_origin, do: Map.put(&1, :periodic_origin, true), else: &1)
              )
              |> Map.put(:lethal_crit_group, params.lethal_crit_group)
              |> Map.put(:opener, opener)
              |> then(&if(engaged?, do: Map.put(&1, :engaged, true), else: &1))

            cond do
              # A ProxyLinearAE point of a creature with `proxy_helpers` (an ore wurm): the zone casts it
              # from a helper unit standing at the point (Zone.OreWurms.spew_helper/3), whatever its delay.
              helper_point?(unit, proxied) ->
                {caster, acc ++ [{:delayed_cast, delay, request}], children}

              Map.get(proxied, :on_hit, false) ->
                entry = Map.get(caster.finishing, cast_id, new_finishing())
                request = Map.delete(request, :on_hit)
                entry = Map.update(entry, :on_hit, [request], &(&1 ++ [request]))
                {put_in(caster.finishing[cast_id], entry), acc, children}

              delay > 0 ->
                {caster, acc ++ [{:delayed_cast, delay, request}], children + 1}

              true ->
                {caster, actions} = cast(caster, request, unit, now)
                started = if Enum.any?(actions, &match?({:schedule, _, _}, &1)), do: 1, else: 0
                {caster, acc ++ actions, children + started}
            end
          end)

        infos =
          target_infos(
            targets
            |> empty_point_target(cast)
            |> visual_target(cast, spell4, world)
            |> outside_telegraph(spell4, telegraphs)
            |> timed_proxies(spell4, proxy_actions)
            |> late_buff_times(spell4, unit),
            spell4,
            unit.guid,
            Map.get(cast, :go_shift, 0),
            visuals_in?(Map.get(cast, :target_visuals, true), step.phase)
          )

        go_positions = go_initial_positions(line_start(unit, spell4, cast), cast, aim, followed != nil, world)

        go =
          %ServerSpellGo{
            server_unique_id: cast_id,
            primary_destination: Map.get(cast, :ground_position) || unit.position,
            target_infos: infos,
            initial_positions: go_positions,
            telegraph_positions: go_telegraph_positions(telegraphs, cast, unit, go_positions),
            missile_infos: missile_infos(unit, spell4, targets),
            phase: step.phase
          }
          |> as_shown(unit, spell4.id)

        caster = if repeats?(cast), do: went(caster, cast_id, cast, go, unit), else: caster
        go = encode(go)

        # (A ground cast's field unit is its point, not a unit it hit: Spell.FieldUnit.)
        hit =
          for t <- targets,
              t.unit.guid != unit.guid,
              not FieldUnit.field_unit?(t.unit),
              uniq: true,
              do: t.unit.guid

        # (Each tick of a Fusion Probe that heals someone, its Medic too, sends one: it lists the heals.)
        go_actions =
          if Map.has_key?(cast, :probe) and Enum.any?(targets, &(&1.effects != [])),
            do: [{:to_all, :server_spell_go, go}],
            else: go_packet(cast, hit, go)

        # (from now, and such a field's unit goes only as the field ends: what is left of it then)
        stands = if proxied_field?, do: Map.get(spell4, :duration) || 0, else: 0
        ended = Map.put(cast, :field_circle_ms, max(field_circle_ms(cast, proxies) - stands, 0))
        # A multiphase cast's phases put on auras too, before its last execution or at it (Stagger's stun comes first),
        # and so do a field's pulses.
        cast_auras = phase_auras(cast, effect_actions)
        ended = Map.put(ended, :phase_auras, cast_auras)

        {caster, effect_actions} =
          if last?,
            do: {caster, effect_actions},
            else: caster |> keep_phase_auras(cast_id, cast_auras) |> in_flight(cast_id, effect_actions)

        {caster, next} =
          cond do
            not last? and index >= length(steps) - 1 ->
              {caster, [{:schedule, cast.repeat_ms, cast_id}]}

            not last? ->
              {caster, [{:schedule, until_next(%{cast | step: index + 1}, step.at), cast_id}]}

            # (the aura goes on, so its cast has no ServerSpellFinish; its entry on whom it struck ends here, or the client
            # would keep it there after they left the circle: the row lasts until it is removed)
            # (one that is for somebody stays on them: `aura_takes`)
            Map.get(cast, :aura_tick) == true and is_list(Map.get(cast, :aura_takes)) ->
              {caster, []}

            Map.get(cast, :aura_tick) == true ->
              struck = for %{unit_id: guid} <- infos, guid != unit.guid, do: guid
              {caster, struck_entries_gone(cast_id, struck)}

            # (a script's `hold_finish_ms` holds a proxied cast's Finish too: Wrathbone's Magma Rock circle, 77000, a
            # proxy of his cast, was taken down at its last execution, before the rock landed, a tester, 2026-12-11)
            Map.get(cast, :kind, :single) != :single and script_finish_hold(cast) == [] ->
              {caster, finish} = finish_after_impacts(caster, cast_id, ended, impact_results(effect_actions))
              {caster, channel_rows_gone(ended, cast_id) ++ finish}

            true ->
              schedule_finish(caster, cast_id, ended, spell4, effect_actions, if(laid?, do: 0, else: children))
          end

        {caster, next} =
          if last?,
            do: stand_field(caster, next, cast_id, cast, targets, telegraphs, params, unit, world, now),
            else: {caster, next}

        effect_actions = mark_field_auras(effect_actions, Map.get(Map.get(caster.finishing, cast_id, %{}), :standing))

        {caster, next} =
          if last?,
            do: send_field(caster, next, cast_id, cast, targets, telegraphs, params, now, world),
            else: {caster, next}

        {effect_actions, tool_used} = path_tool_action(unit, spell4, targets, effect_actions)

        # Queue the capacity proxy before arming the heal that depends on it.
        {shield_heals, effect_actions} = Enum.split_with(effect_actions, &shield_heal_impact?/1)

        {caster,
         field_spawns ++
           cost_actions ++
           actuator_spend_action(unit, spell4, cost_actions) ++
           item_actions ++
           cooldown_actions ++
           modify_actions ++
           go_before_auras(effect_actions, before_restore ++ go_actions) ++
           actuator_drain_action(unit, spell4, effect_actions) ++
           for(id <- next_crits, do: {:remove_auras, unit.guid, {:spell4, id}, :consumed, []}) ++
           SupportEffects.thrown(targets, unit) ++
           deflected(targets, cast_id) ++
           out_of_sight(missed, unit, root_spell4_id(cast, spell4)) ++
           use_too_far(missed, unit, cast) ++
           cooldown_changes ++
           cast_success(unit, spell4, Map.put(cast, :last?, last?), hit, targets) ++
           ravel_signal_action(unit, spell4, targets) ++
           tool_used ++
           recent_events(unit, infos) ++
           completed_action(last?, unit, spell4, hit) ++
           teleports ++ probe_flight(cast) ++ proxy_actions ++ shield_heals ++ next}
    end
  end

  # An execution's effects with its ServerSpellGo (`go`) ahead of the first aura they put on. The Go is what lists a
  # cast on its targets: the client looks a stack count (ServerSpellBuffsUpdate, 0x1405a5980) up by its cast and drops one
  # for a cast it was not told of yet. A creature's and a pet's actions run in this order (`Zone.Instance`,
  # `perform_creature_actions/3`), so its buff's count came first and the icon stayed at 1; a player's packets all go out
  # before its auras land. A crowd control's state may come on either side of the Go: the client pairs the two
  # (0x14045d440). The packets among the effects (combat log entries) stay ahead of the Go, as they were.
  defp go_before_auras(effect_actions, go) do
    {first, rest} = Enum.split_while(effect_actions, &(not match?({:apply_aura, _, _}, &1)))
    {packets, rest} = Enum.split_with(rest, &(elem(&1, 0) in [:to_all, :to_caster, :to_others]))
    first ++ packets ++ go ++ rest
  end

  # The attack an execution is part of, for the deflects that are counted by attack
  # (`ForcedAction.spend_deflect/3`): a cast with its phases, its damage rows and the casts it
  # proxies are one, each pulse of a channel or a held cast is one of its own (as for the attack
  # from stealth, `opener`). A tick of an aura a unit always carries is such a pulse: all its ticks have one cast id.
  # Designed (docs/design/designed-values.md, Sentinel).
  defp attack(cast, cast_id, unit, now) do
    if cast.kind == :channel or repeats?(cast) or Map.get(cast, :aura_tick) == true,
      do: {unit.guid, cast_id, now},
      else: Map.get(cast, :attack) || {unit.guid, cast_id}
  end

  # Items are used up at execution, not at cast start. A one-step item whose
  # only effect is a self-grant of ability progression must do both writes
  # together. Even a spell that produced no grant must not consume it.
  # (`item_used`: used up before this execution, `item_first?/3`)
  defp item_execution(%{item_use: use} = cast, spell4, guid, 0, last?, actions)
       when is_map(use) and not is_map_key(cast, :item_used) do
    if progression_item?(spell4, last?) do
      {grants, actions} = Enum.split_with(actions, &match?({:spec_grant, ^guid, _}, &1))

      grant =
        case grants do
          [{:spec_grant, ^guid, grant}] -> grant
          _ -> nil
        end

      request = %{spell4_id: spell4.id, client_cast_id: cast.client_cast_id}
      {[{:progression_item_used, use, grant, request}], actions}
    else
      {[{:item_used, use}], gifts_of_used_item(actions, guid)}
    end
  end

  # (the item is gone already: what is given for it still has to arrive)
  defp item_execution(%{item_use: use}, _spell4, guid, 0, _last?, actions) when is_map(use),
    do: {[], gifts_of_used_item(actions, guid)}

  defp item_execution(_cast, _spell4, _guid, _index, _last?, actions), do: {[], actions}

  # What its own spell gives an item's user takes the used item's place: it must not be lost to full bags.
  defp gifts_of_used_item(actions, guid) do
    Enum.map(actions, fn
      {:give_item, ^guid, item_id, count} -> {:give_item, guid, item_id, count, :item_used}
      action -> action
    end)
  end

  defp progression_item?(spell4, last?) do
    last? and
      match?(
        [%{effectType: type, targetFlags: @target_caster}]
        when type in [
               @effect_unlock_action_bar,
               @effect_unlock_inlaid_augment,
               @effect_give_ability_points,
               @effect_give_augment_power
             ],
        Store.get_spell4_effects(spell4.id)
      )
  end

  # Is the cast's item still to be used up before its first execution? One decision for the whole use, from the spell's own
  # rows: the later executions and the casts it sets off come after it.
  defp item_first?(%{item_use: use} = cast, spell4, last?)
       when is_map(use) and not is_map_key(cast, :item_used),
       do: not progression_item?(spell4, last?) and gives_to_keep?(spell4.id)

  defp item_first?(_cast, _spell4, _last?), do: false

  # "Feed" (87679) of an Autumn Park animal has no Activate row and does not count: the one it leads to (87680, which wants
  # two of the first on its target) has the row (`BezgelorWorld.Scripts.Housing.AutumnPark`).
  @first_feeding 87_679

  @doc """
  Does an item that casts this spell give a player something for good (a recipe, a mount, a title, another item, ...), in
  any of its executions or by a spell it leads to (`EffectCoverage.closure/1`)? Such an item is used up before the first
  execution (`{:item_used_first, use, cast_id}`), whichever step the gift comes in.
  """
  @spec gives_to_keep?(non_neg_integer()) :: boolean()
  def gives_to_keep?(spell4_id) do
    [spell4_id]
    |> EffectCoverage.closure()
    |> Enum.any?(fn id -> Enum.any?(Store.get_spell4_effects(id), &kept_effect?/1) end)
  end

  # (a ReputationModify without dataBits02 lasts for a time only: `AuraEffects`)
  defp kept_effect?(%{effectType: @effect_reputation_modify} = effect),
    do: Map.get(effect, :dataBits02, 0) == 1

  defp kept_effect?(effect), do: Map.get(effect, :effectType, 0) in @kept_effects

  @doc "The item of a cast that waits for it (`{:item_used_first, use, cast_id}`) is used up: `execute/5` runs it now."
  @spec item_used(t(), pos_integer()) :: t()
  def item_used(%__MODULE__{} = caster, cast_id),
    do: update_in(caster.pending[cast_id], &Map.put(&1, :item_used, true))

  @doc "The player no longer has the item of a cast that waits for it: the cast ends, and none of its steps runs."
  @spec item_missing(t(), pos_integer(), non_neg_integer()) :: {t(), [action()]}
  def item_missing(%__MODULE__{} = caster, cast_id, guid) do
    cast = Map.fetch!(caster.pending, cast_id)
    log_ended(guid, cast_id, cast, "its item is gone")
    drop(caster, cast_id, cast, ended_early(cast_id, @cast_result_spell_unknown, guid))
  end

  # The cast of a unit's activate spell (ClientActivateUnitCast, `activate_unit`): the
  # activation counts when the spell executes, not when the client asked. The quest steps
  # it takes count the unit once (`:quest_advance_by_unit`); a spell with no Activate
  # effect row (464 of the 8,658) credits the unit at its first execution instead, unless
  # it opens a minigame that has the row (`minigame_activates?/1`). A multiphase spell whose
  # Activate row waits for a later phase ("Burn Corpse" 45693, the end of its 3 s) credits
  # the unit there and not before (`credit_index/2`): a use broken off counts nothing. A treatment credits it
  # at its last pulse (`treatment_through/6`). A spell with which the unit refuses the player credits nothing
  # (`activate_refused`, `ClientSideInteractions.refusal?/2`: a patient without the medspray).
  defp activation_actions(actions, %{activate_unit: unit_id} = cast, spell4, unit, index)
       when is_integer(unit_id) and unit_id > 0 do
    actions =
      Enum.map(actions, fn
        {:quest_advance_step, target, quest_id, objective, amount} when target == unit.guid ->
          {:quest_advance_by_unit, target, quest_id, objective, amount, unit_id}

        action ->
          action
      end)

    # The Activate row did not name the unit: the spell has none (464 of 8,658), or it
    # targets "yourself or an ally" (169; the unit named by the client is not the
    # spell's target then, `select_targets/4`).
    if index == credit_index(cast, spell4) and
         not Enum.any?(actions, &(activation_target(&1) == unit_id)) and
         not Map.get(cast, :activate_refused, false) and
         not minigame_activates?(spell4) and
         not WoundedUnits.treatment?(spell4.id) and
         spell4.id != @first_feeding,
       do: actions ++ [{:unit_activated, unit.guid, unit_id}],
       else: actions
  end

  # A quest-gated item (Item2 quest2IdActivationRequired) used on a unit, the way "Use the Roll Call
  # Sheet to muster recruits" (4944, objective 7038) has the player use the item on each recruit: the
  # item's spell often has no Activate row (27237 of Item2 12573 has only a RavelSignal), so nothing
  # would ever say the unit was used. The item stands in for the unit's own activation: the unit is
  # credited at the cast's first execution, once, unless the spell's Activate row already named it.
  defp activation_actions(
         actions,
         %{item_use: %{item_id: item_id}, target_id: unit_id},
         %{id: spell4_id},
         unit,
         index
       )
       when is_integer(item_id) and is_integer(unit_id) and unit_id > 0 do
    actions = item_advances_by_unit(actions, spell4_id, item_id, unit.guid, unit_id)

    if index == 0 and Map.get(unit, :type) == :player and
         Store.item_quest_activation_required(item_id) > 0 and
         not Enum.any?(actions, &(activation_target(&1) == unit_id)),
       do: actions ++ [{:unit_activated, unit.guid, unit_id}],
       else: actions
  end

  defp activation_actions(actions, _cast, _spell4, _unit, _index), do: actions

  # The execution at which a cast credits the unit its Activate row did not name: the first phase of a multiphase spell
  # that such a row runs in, else the first execution. 12 of the units' 18 multiphase spells have the row in a later phase.
  defp credit_index(%{kind: :multiphase, steps: steps}, spell4) do
    rows = Enum.filter(Store.get_spell4_effects(spell4.id), &(effect_type(&1) == @effect_activate))
    Enum.find_index(steps, fn step -> Enum.any?(rows, &CastMethod.in_phase?(&1, step.phase)) end) || 0
  end

  defp credit_index(_cast, _spell4), do: 0

  # An activate spell that only opens a minigame: it has no Activate row and proxies a
  # ClientSideInteraction spell that has one (12 of the units' spells, all of them adventures'
  # and quests' "(Base)" with a "(CSI)": Hycrest's stabilizers 49352 -> 49353). The unit counts
  # when the minigame is won, not at the press.
  defp minigame_activates?(spell4) do
    spell4.id
    |> Store.get_spell4_effects()
    |> proxied()
    |> Enum.any?(fn child ->
      case Store.get(:spells, child) do
        {:ok, child4} ->
          CastMethod.of(child4) == @client_side_interaction and
            Enum.any?(Store.get_spell4_effects(child), &(effect_type(&1) == @effect_activate))

        _ ->
          false
      end
    end)
  end

  # A treatment (`WoundedUnits.treatment?/1`: the Ellevarian Medkit of "A Healing Hand", a 5 s
  # channel that heals every 0.5 s) has treated its unit when the channel is through and still
  # reaches it, not at its first pulse; one broken off counts nothing. The unit stays a moment
  # before its healer, healed.
  defp treatment_through(actions, %{activate_unit: unit_id}, spell4, unit, true, targets)
       when is_integer(unit_id) and unit_id > 0 do
    if WoundedUnits.treatment?(spell4.id) and
         Enum.any?(targets, &match?(%{unit: %{guid: ^unit_id}}, &1)),
       do: actions ++ [{:unit_activated, unit.guid, unit_id, WoundedUnits.treated_look_ms()}],
       else: actions
  end

  defp treatment_through(actions, _cast, _spell4, _unit, _last?, _targets), do: actions

  # A tank's proxy action owns its activation credit. If two arming casts finish
  # during the fuse, only the one the zone accepted may credit the shared tank.
  defp couple_fuel_tank_activation(actions, %{id: 34_728}) do
    case Enum.find(actions, &match?({:fuel_tank_blast, _}, &1)) do
      {:fuel_tank_blast, tank} -> Enum.reject(actions, &match?({:unit_activated, _, ^tank}, &1))
      nil -> actions
    end
  end

  defp couple_fuel_tank_activation(actions, _spell4), do: actions

  # The Loftite Railgun and Targeting Laser also advance their own objective
  # directly. Key that credit to the target, just like ordinary unit activation,
  # so both paths can run without counting that unit twice.
  defp item_advances_by_unit(actions, spell4_id, item_id, caster_guid, unit_id) do
    case item_advance_quest(spell4_id, item_id) do
      nil ->
        actions

      quest_id ->
        Enum.map(actions, fn
          {:quest_advance_step, ^caster_guid, ^quest_id, index, amount} ->
            {:quest_advance_by_unit, caster_guid, quest_id, index, amount, unit_id}

          action ->
            action
        end)
    end
  end

  # Reverse Polarity Beam (12635) shares 24501 but relies on generic activation.
  # The Railgun's separate credit for 3785 is not part of its own activation.
  defp item_advance_quest(24_501, item_id) when item_id in [6938, 12_639], do: 3769
  defp item_advance_quest(27_724, 12_689), do: 4982
  defp item_advance_quest(_spell4_id, _item_id), do: nil

  # One cast credits a unit once: the casts a spell proxies (`activate_root`) and a
  # channel's or multiphase cast's later executions repeat the Activate row (15 spells
  # have it only in a proxied child while the parent falls back; 78980 has it in both).
  @activated_kept 64

  defp dedupe_activations(caster, cast_id, cast, actions) do
    root = Map.get(cast, :activate_root) || cast_id

    {kept, activated} =
      Enum.reduce(actions, {[], caster.activated}, fn action, {acc, seen} ->
        case activation_target(action) do
          nil ->
            {[action | acc], seen}

          unit ->
            if {root, unit} in seen,
              do: {acc, seen},
              else: {[action | acc], [{root, unit} | seen]}
        end
      end)

    {%{caster | activated: Enum.take(activated, @activated_kept)}, Enum.reverse(kept)}
  end

  # The used unit stays before the player while the spell's own short visual plays on it: a Fluff row on the target with
  # a duration (Freeing, 64848: 1000 ms, in which the web cocoon bursts). A longer one is a state, not the use's look.
  # A quest's own ability that takes its unit away later (a DespawnUnit row with a delay) shows what it did to it until
  # then: the captive freed by Focused Totality of Willpower (56427, 10 s) thanks the player and fades.
  @used_look_max_ms 2_000

  defp unit_activated(player, unit, %{id: spell4_id}) do
    looks =
      for %{effectType: @fluff, targetFlags: flags, durationTime: ms} <- Store.get_spell4_effects(spell4_id),
          Bitwise.band(flags, 2) != 0,
          is_integer(ms) and ms in 1..@used_look_max_ms,
          do: ms

    leaves =
      if BezgelorWorld.Quest.ZoneAbilities.objectives_of(spell4_id) == [],
        do: 0,
        else: BezgelorWorld.Quest.ZoneAbilities.leaves_after_ms(spell4_id)

    case Enum.max([leaves | looks]) do
      0 -> {:unit_activated, player, unit}
      ms -> {:unit_activated, player, unit, ms}
    end
  end

  # A unit that its own activate spell takes away at once (a DespawnUnit row without a delay: the crates of Crimelords of
  # Whitevale's robberies, 24302 with 39360) is counted before it goes: the zone finds no unit to count after it.
  defp count_before_it_goes(actions) do
    going = for {:despawn_unit, unit, 0} <- actions, do: unit
    {before, rest} = Enum.split_while(actions, &(not match?({:despawn_unit, _, 0}, &1)))
    {used, rest} = Enum.split_with(rest, &(activation_target(&1) in going))
    before ++ used ++ rest
  end

  defp activation_target({:unit_activated, _player, unit}), do: unit
  defp activation_target({:unit_activated, _player, unit, _hide_delay}), do: unit
  defp activation_target(_action), do: nil

  # -- ServerSpellFinish (#392) -------------------------------------------------------

  # The client drops a spell object only on ServerSpellFinish (0x1403ee438 -> 0x14053e1b0
  # reason 8 -> 0x140561ad0), ServerSpellInterrupted, the last target's
  # ServerSpellBuffRemove, a failed ServerSpellCastResult or the caster's removal; it never
  # times one out. A Finish ends the spell on the client: reason 8 detaches its visual
  # effects without stopping them (0x14053ff40; only other reasons stop them, 0x14053fd20),
  # ends its flagged telegraphs and drops every target entry, and with them the buffs its
  # ServerSpellGo listed (the same 0x1407177b0 that ServerSpellBuffRemove runs per unit).
  # So a single cast gets its Finish after its last execution once its effects have run their
  # course (`finish_hold/1`), none of its auras is left on any unit, no threshold window it
  # opened is still open and the casts its Proxy effects started have finished (a precaution:
  # Leap's press, 0x4000000, keeps the caster's movement-controller flag set while it lasts,
  # 0x14053dd00 / 0x14053ff40, so the chain ends together after the landing). Channels and
  # multiphase casts wait for the hits still on their way, and multiphase casts and channeled fields for the auras they
  # put on (`finish_after_impacts/4`): with neither they get theirs at their last execution.

  # Effects longer than this (ForcedMove dataBits03 reaches 180,000,000 ms in the tables)
  # don't keep a cast open; an aura of the cast still does (`finish_due/4`).
  @max_finish_hold 60_000
  # Web Slinging (61382): its thread (Spell4ClientMissile 7978, 2500 ms) is gone as the player takes off in a recording
  # of the retail servers, and the client draws it until the Finish. Held for the 2 s of its ForcedMove row, the thread
  # trailed the player through the whole flight; the flight itself does not need the cast.
  @web_slinging 61_382
  # Land Mine Proximity (39279): the mine leaves with its DespawnUnit row, 400 ms after it goes off, but only once its
  # cast has ended (`Zone.Instance.despawn_after_casts/4`). Held for the 2.25 s of its throw, the mine stood there
  # unharmed after its own explosion; ended after 400 ms, the client drew no explosion. The flight does not need the
  # cast. (Client tests, 2026-12-25.)
  @land_mine 39_279
  @land_mine_ms 900
  # Re-check a cast's auras this long after the latest of them should have run out, and
  # this often while one lasts until removed.
  @aura_margin 100
  @aura_recheck_ms 30_000

  @doc """
  How long after its last execution a single cast's effects run (ms): the longest
  Spell4Effects delayTime + durationTime of its rows (for ForcedMove, delayTime + the move's
  time, dataBits03: Leap's jump 500 ms; its landing Proxy's delayTime 700 ms; for a row that
  lands as an aura only its delayTime, as `finish_due/4` waits for the aura), less the delay
  the execution already waited, at most #{@max_finish_hold} ms. 0 for an instant hit.
  """
  @spec finish_hold(map()) :: non_neg_integer()
  def finish_hold(%{id: @web_slinging}), do: 0
  def finish_hold(%{id: @land_mine} = spell4), do: @land_mine_ms - effect_delay(spell4)

  def finish_hold(spell4) do
    longest =
      spell4.id
      |> Store.get_spell4_effects()
      |> Enum.map(&effect_span/1)
      |> Enum.max(fn -> 0 end)

    (longest - effect_delay(spell4)) |> max(0) |> min(@max_finish_hold)
  end

  @effect_forced_move 0x03

  defp effect_span(effect) do
    delay = Map.get(effect, :delayTime) || 0

    # A row that lands as an aura (crowd control, a buff, a DoT) is waited for through the
    # aura itself (`finish_due/4`), so a Knockdown the target resisted doesn't hold the cast.
    duration =
      if aura_row?(effect) or Map.get(effect, :effectType) in [Traps.type() | UnitEffects.types()],
        do: 0,
        else: Map.get(effect, :durationTime) || 0

    move =
      if Map.get(effect, :effectType) == @effect_forced_move,
        do: Map.get(effect, :dataBits03) || 0,
        else: 0

    delay + max(duration, move)
  end

  defp aura_row?(effect) do
    AuraEffects.handles?(effect) or
      (Map.get(effect, :effectType) in [@effect_damage, @effect_transference] and
         (Map.get(effect, :tickTime) || 0) > 0)
  end

  # A field's crowd control that ends as its next pulse comes holds until that pulse (`CastMethod.lasts_to_pulse/3`).
  defp to_next_pulse(%{cc_state: cc, duration: ms} = aura, %{kind: :channel}, spell4, index)
       when is_integer(cc) and is_integer(ms),
       do: %{aura | duration: CastMethod.lasts_to_pulse(ms, spell4, index)}

  defp to_next_pulse(aura, _cast, _spell4, _index), do: aura

  # The cast an aura belongs to, and whether the client keeps the cast while the aura lasts (`periodic_tick/3`).
  defp of_cast(aura, cast, cast_id) do
    aura
    |> Map.merge(%{
      cast_id: cast_id,
      single_cast: Map.get(cast, :kind, :single) == :single,
      stacks: Map.get(cast, :aura_stacks, 1)
    })
    |> CarriedBuffs.mark(cast)
    |> held_on(cast)
    |> own_ability_of(cast)
  end

  # What a creature's own ability casts or puts on is its own too, so the field a Proxy row lays, at once or at each tick of
  # its aura (Radioactive Waste 71228, Spark 77670), is one to step out of.
  defp own_ability_of(made, %{own_ability: true}), do: Map.put(made, :own_ability, true)
  defp own_ability_of(made, _cast), do: made

  # An aura of a cast that is held on (`repeat_ms`; a field has its own ticks and its own end): each repeat brings its
  # rows again, and a visual that is still there is not put on a second time (`Spell.Auras.add/4`).
  defp held_on(aura, %{field: true}), do: aura
  defp held_on(aura, cast), do: if(repeats?(cast), do: Map.put(aura, :held_on, true), else: aura)

  # `Enum.map/2` over the actions of an execution and the crowd control that lands later (`land_later/4`).
  defp map_landed(actions, fun) do
    Enum.map(actions, fn
      {:impact, ms, target, [{:apply_aura, _, %{cc_state: _}} | _] = landed, blocked} ->
        {:impact, ms, target, Enum.map(landed, fun), blocked}

      action ->
        fun.(action)
    end)
  end

  defp schedule_finish(caster, cast_id, cast, spell4, effect_actions, children) do
    late_auras =
      for {:impact, ms, _, [{:apply_aura, target, aura} | _], _} <- effect_actions,
          is_map_key(aura, :cc_state) or is_map_key(aura, :disguise),
          do: {ms, target}

    # A script's `finish_ms` waits for no aura: the burst of a pressure valve (36182) has one without an end, which
    # the script's next cast takes away in the very moment the burst is to end.
    aura_targets =
      if script_finish(cast),
        do: [],
        else: Enum.uniq(for({:apply_aura, target, _aura} <- effect_actions, do: target) ++ Enum.map(late_auras, &elem(&1, 1)))

    impact_results = impact_results(effect_actions) + Map.get(cast, :impact_results, 0)

    entry =
      caster.finishing
      |> Map.get(cast_id, new_finishing())
      |> Map.merge(%{
        due: false,
        aura_targets: aura_targets,
        children: children,
        impact_results: impact_results,
        parent: Map.get(cast, :parent_cast_id),
        field_unit: owned_field_unit(cast),
        field_circle_ms: Map.get(cast, :field_circle_ms, 0)
      })
      |> Map.merge(Map.take(cast, [:probe]))

    # A missile still in flight or a swing still on its way (Spell.HitTiming) holds the cast until
    # it lands, and an aura that lands late a little longer, so `finish_due/4` finds it on its unit.
    hold =
      script_finish(cast) ||
        Enum.max(
          [
            own_finish_hold(cast, spell4)
            | for({:impact, ms, _, _, _} <- effect_actions, do: min(ms, @max_finish_hold))
          ] ++
            Enum.map(late_auras, fn {ms, _} -> min(ms + @aura_margin, @max_finish_hold) end) ++
            open_aura_hold(cast, spell4) ++ script_finish_hold(cast)
        )

    caster = %{caster | finishing: Map.put(caster.finishing, cast_id, entry)}

    cleanup =
      case cast do
        %{closed_window_guid: guid} -> window_auras(caster, %{cast_id: cast_id, caster_guid: guid})
        _ -> []
      end

    {caster, cleanup ++ [{:schedule_finish, hold, cast_id}]}
  end

  # How long the rows of its own spell hold a cast (`finish_hold/1`): not at all when it `ends_at_go`.
  defp own_finish_hold(%{ends_at_go: true}, _spell4), do: 0

  defp own_finish_hold(cast, spell4),
    do: min(finish_hold(spell4) + Map.get(cast, :go_shift, 0), @max_finish_hold)

  defp new_finishing, do: %{due: false, held: false, children: 0, parent: nil}

  # A cast asked to stay open for its aura's time (`keep_aura_open`): an Aura-method spell with a duration holds its
  # Finish that long, whoever holds its aura (none, when its script spares everyone).
  @cast_method_aura 10

  defp open_aura_hold(%{keep_aura_open: true}, spell4) do
    duration = Map.get(spell4, :duration) || 0

    if CastMethod.of(spell4) == @cast_method_aura and duration > 0 and duration < 0xFFFF_FFFF,
      do: [min(duration, @max_finish_hold)],
      else: []
  end

  defp open_aura_hold(_cast, _spell4), do: []

  # A script's cast that ends when the script says (`finish_ms`), whatever its rows still wait for.
  defp script_finish(%{finish_ms: ms}) when is_integer(ms) and ms >= 0, do: min(ms, @max_finish_hold)
  defp script_finish(_cast), do: nil

  defp script_finish_hold(%{hold_finish_ms: ms}) when is_integer(ms) and ms > 0, do: [min(ms, @max_finish_hold)]
  defp script_finish_hold(_cast), do: []

  @doc """
  A cast's `{:schedule_finish, ...}` timer fired. `auras_left.(guids)` says whether those
  units still hold an aura of this cast (the zone looks them up by the caster's guid and
  the cast id): `:none`, `{:until, monotonic_ms}` (the latest expiry) or `:indefinite`.
  With none left the cast is due: ServerSpellFinish to everyone, unless a threshold window
  it opened is still open (then when the window closes). Otherwise the timer is set again
  for when the auras should be gone.
  """
  @spec finish_due(
          t(),
          pos_integer(),
          ([non_neg_integer()] -> :none | {:until, integer()} | :indefinite),
          integer()
        ) ::
          {t(), [action()]}
  def finish_due(%__MODULE__{} = caster, cast_id, auras_left, now) do
    case Map.get(caster.finishing, cast_id) do
      %{aura_targets: targets} = entry ->
        case if(targets == [], do: :none, else: auras_left.(targets)) do
          :none -> finish_if_released(caster, cast_id, %{entry | due: true})
          {:until, at} -> {caster, [{:schedule_finish, max(at - now, 0) + @aura_margin, cast_id}]}
          :indefinite -> {caster, [{:schedule_finish, @aura_recheck_ms, cast_id}]}
        end

      _ ->
        {caster, []}
    end
  end

  @doc "Has it a cast that is not over: one still running, or one that waits for more than its auras (`let_go/2`)?"
  @spec open_casts?(t()) :: boolean()
  def open_casts?(%__MODULE__{finishing: finishing} = caster),
    do: casting?(caster) or Enum.any?(finishing, fn {_id, entry} -> not over?(entry) end)

  @doc """
  Has it a cast that keeps a creature due to leave in the world? Not a channeled field that only waits for its
  auras: such a creature goes at once, and the field's Finish goes out first (`finish_over/1`).
  """
  @spec holds_unit?(t()) :: boolean()
  def holds_unit?(%__MODULE__{finishing: finishing}),
    do: Enum.any?(finishing, fn {_id, entry} -> not (over?(entry) and Map.get(entry, :field, false)) end)

  # Over for the server, with only its packet to come (`let_go/2`)?
  defp over?(entry), do: Map.get(entry, :over, false)

  @doc "The ServerSpellFinish of every cast that is over and waits for its auras, now: its caster goes."
  @spec finish_over(t()) :: {t(), [action()]}
  def finish_over(%__MODULE__{finishing: finishing} = caster) do
    {over, waiting} = Map.split_with(finishing, fn {_id, entry} -> over?(entry) end)
    {%{caster | finishing: waiting}, for(id <- Map.keys(over), do: finish_packet(id))}
  end

  @doc "Casts waiting for their ServerSpellFinish (cast id => state)."
  @spec finishing(t()) :: %{pos_integer() => finishing()}
  def finishing(%__MODULE__{finishing: finishing}), do: finishing

  # A timed shot can carry either precomputed damage or a roll still subject to Sentinel.
  # Mark each impact of the shot, keeping one set of proxy requests on its finishing cast.
  # An immediate hit takes the ordinary proxy path and leaves nothing for later victims.
  defp hit_links([], designed, actions, _cast_id), do: {designed, actions}

  defp hit_links(ids, designed, actions, cast_id) do
    if List.keymember?(actions, :damage, 0) do
      {Enum.map(ids, &%{spell4_id: &1}) ++ designed, actions}
    else
      {actions, pending?} =
        Enum.map_reduce(actions, false, fn
          {:impact, ms, target, landed, blocked} = impact, pending? ->
            if List.keymember?(landed, :damage, 0) or List.keymember?(landed, :resolve_hit, 0),
              do: {{:impact, ms, target, [{:on_hit, cast_id} | landed], blocked}, true},
              else: {impact, pending?}

          action, pending? ->
            {action, pending?}
        end)

      links = for id <- ids, pending?, do: %{spell4_id: id, on_hit: true}
      {links ++ designed, actions}
    end
  end

  # All three shots can share one attack for Sentinel. Each has its own cast id.
  @doc false
  def cast_on_hit(caster, cast_id, unit, now) do
    case caster.finishing[cast_id] do
      %{on_hit: requests} = entry ->
        requests =
          Enum.reject(requests, fn request ->
            channel_over?(caster, request.spell4_id, Map.get(request, :activate_root))
          end)

        entry = Map.delete(entry, :on_hit)
        # (only a request that names this cast as its parent reports back to it: `release_child/2`)
        entry = %{entry | children: entry.children + Enum.count(requests, &is_map_key(&1, :parent_cast_id))}
        caster = put_in(caster.finishing[cast_id], entry)

        Enum.reduce(requests, {caster, []}, fn request, {caster, actions} ->
          {caster, more} = cast(caster, request, unit, now)
          {caster, actions ++ more}
        end)

      _ ->
        {caster, []}
    end
  end

  # Hold Finish through each marked impact, including one without a result announcement.
  @doc false
  def impact_result_ids([{:on_hit, cast_id} | _]), do: [cast_id]

  def impact_result_ids(actions) do
    for {kind, _, %{announce_cast_id: id}} <- actions,
        kind in [:resolve_hit, :resolve_health_heal],
        is_integer(id),
        do: id
  end

  defp impact_results(actions),
    do: Enum.sum(for {:impact, _, _, landed, _} <- actions, do: length(impact_result_ids(landed)))

  # The hits of an execution that is not the cast's last (a phase, a pulse): counted with the pending cast until they
  # land, and marked, since the cast can be interrupted before they do (`landing_results/2`).
  defp in_flight(caster, cast_id, actions) do
    case impact_results(actions) do
      0 ->
        {caster, actions}

      n ->
        caster = update_in(caster.pending[cast_id], &Map.update(&1, :impact_results, n, fn before -> before + n end))

        actions =
          Enum.map(actions, fn
            {:impact, ms, target, landed, blocked} ->
              {:impact, ms, target, Enum.map(landed, &mid_cast/1), blocked}

            action ->
              action
          end)

        {caster, actions}
    end
  end

  defp mid_cast({kind, target, result}) when kind in [:resolve_hit, :resolve_health_heal],
    do: {kind, target, Map.put(result, :mid_cast, true)}

  defp mid_cast(action), do: action

  @doc """
  What an impact lands, as the client can be told of it now. The client drops an announce for a cast it no longer has
  (0x140561c30), so a hit whose cast was interrupted while it was on its way goes as a combat log entry. So
  does every hit whose caster has left the zone and come back (`:gone`): its casts ended as it left (`leave/4`).
  """
  @spec landing_results(t() | nil | :gone, [tuple()]) :: [tuple()]
  def landing_results(:gone, landed) do
    Enum.map(landed, fn
      {kind, target, %{announce_cast_id: _} = result} -> {kind, target, %{result | announce_cast_id: nil}}
      action -> action
    end)
  end

  def landing_results(caster, landed) do
    Enum.map(landed, fn
      {kind, target, %{mid_cast: true, announce_cast_id: id} = result} ->
        if open_cast?(caster, id), do: {kind, target, result}, else: {kind, target, %{result | announce_cast_id: nil}}

      action ->
        action
    end)
  end

  defp open_cast?(%{pending: pending}, id) when is_map_key(pending, id), do: true
  defp open_cast?(%{finishing: %{} = finishing}, id), do: match?(%{impact_results: n} when n > 0, finishing[id])
  defp open_cast?(_caster, _id), do: false

  # A channel or a multiphase cast has run its last execution. Its ServerSpellFinish goes now, or once the last of its
  # `count` hits still on their way has landed: the client attaches each result to the cast (`announced?/2`).
  # A multiphase cast's waits for its auras as well, as a single cast's does: the Finish drops the buffs its Gos
  # listed, and on the retail servers Stagger's debuff stayed for its stun
  # (docs/design/designed-values.md, "A cast ends on the client"). Only the packet waits: for the server the cast is over
  # when its hits have landed (`let_go/2`).
  # So does a ChanneledField's (Tether Mine). A Channeled cast's does not: it is the caster's cast on the
  # client until its Finish (`CastMethod.finish_waits_for_auras?/1`).
  defp finish_after_impacts(caster, cast_id, cast, count) do
    auras = Map.get(cast, :phase_auras, [])

    entry =
      caster.finishing
      |> Map.get(cast_id, new_finishing())
      |> Map.merge(%{
        due: true,
        held: false,
        children: 0,
        impact_results: count + Map.get(cast, :impact_results, 0),
        parent: Map.get(cast, :parent_cast_id),
        field_unit: owned_field_unit(cast),
        field_circle_ms: Map.get(cast, :field_circle_ms, 0)
      })

    {caster, finish} =
      if auras == [] do
        finish_if_released(caster, cast_id, entry)
      else
        entry = Map.merge(entry, %{due: false, outlived: true, field: Map.get(cast, :kind) == :channel, aura_targets: auras})
        {caster, released} = let_go(put_in(caster.finishing[cast_id], entry), cast_id)
        # (its auras are on their units when the timer fires: no multiphase spell has one that lands later, and of the fields
        # only 30633's Knockdown, 400 ms after its pulse, which is not waited for)
        {caster, released ++ [{:schedule_finish, 0, cast_id}]}
      end

    {caster, passives} = channel_passives_gone(caster, cast)
    {caster, finish ++ passives}
  end

  # The units a multiphase cast or a channeled field has put auras on so far: in its earlier executions and in this one.
  defp phase_auras(%{kind: :multiphase} = cast, actions), do: aura_units(cast, actions)

  # (a unit's activation is the caster's cast on the client whatever its method: `use_creature_overrides`, 0x14053dd00)
  defp phase_auras(%{kind: :channel} = cast, actions) do
    if CastMethod.finish_waits_for_auras?(cast.spell4) and not activation?(cast),
      do: aura_units(cast, actions),
      else: []
  end

  defp phase_auras(_cast, _actions), do: []

  defp aura_units(cast, actions),
    do: Enum.uniq(Map.get(cast, :phase_auras, []) ++ for({:apply_aura, target, _aura} <- actions, do: target))

  defp keep_phase_auras(caster, _cast_id, []), do: caster
  defp keep_phase_auras(caster, cast_id, auras), do: put_in(caster.pending[cast_id][:phase_auras], auras)

  # A multiphase cast or a field whose hits have landed and whose auras go on (`outlived`) is over for the server
  # (`over`): its caster's facing (`{:cast_over, id}`), the cast that waits for it and its field unit wait no longer. Only its
  # packet is still to come (`{:late_finish, data}`, which ends nothing else).
  defp let_go(caster, cast_id) do
    case caster.finishing[cast_id] do
      %{outlived: true, impact_results: 0} = entry ->
        caster = put_in(caster.finishing[cast_id], Map.merge(entry, %{over: true, parent: nil, field_unit: nil}))
        {caster, release} = release_child(caster, entry.parent)
        {caster, [{:cast_over, cast_id} | release] ++ field_unit_gone(entry)}

      _ ->
        {caster, []}
    end
  end

  # The cast a hit that waits for its landing is announced for (`defer_hit_at_impact/7`): any that is still open then.
  # A tick of a standing aura made with a channel or multiphase spell is not: its entries on whom it struck go with its
  # last execution (`struck_entries_gone/2`), so its hits keep their combat log entry.
  defp announce_cast_id(%{aura_tick: true, kind: kind}, _cast_id) when kind != :single, do: nil
  defp announce_cast_id(_cast, cast_id), do: cast_id

  # The same for one that stops before its last execution with nothing gone wrong (its node broke, its stacks are spent).
  # A field's Finish does not wait then: the client lets its visuals go at the last ServerSpellGo it counts on
  # (0x140541130), and that one never comes.
  defp end_early(caster, cast_id, cast) do
    cast = if Map.get(cast, :kind) == :channel, do: Map.delete(cast, :phase_auras), else: cast
    finish_after_impacts(%{caster | pending: Map.delete(caster.pending, cast_id)}, cast_id, cast, 0)
  end

  # A field is over, and with it what its pulses put on that ends with it (`CastMethod.ends_with_channel?/1`).
  defp channel_rows_gone(%{kind: :channel, spell4: spell4} = cast, cast_id) do
    if CastMethod.pulsing_field?(spell4) and
         Enum.any?(Store.get_spell4_effects(spell4.id), &CastMethod.ends_with_channel?/1),
       do:
         for(
           guid <- Map.get(cast, :phase_auras, []),
           do: {:remove_auras, guid, {:channel_rows, cast_id}, :expired, [whole_application: false]}
         ),
       else: []
  end

  defp channel_rows_gone(_cast, _cast_id), do: []

  @doc false
  def finish_impact_result(caster, cast_id) do
    case {caster.pending[cast_id], caster.finishing[cast_id]} do
      # An earlier phase or pulse of a cast that goes on.
      {%{impact_results: n}, _} when n > 0 ->
        {put_in(caster.pending[cast_id].impact_results, n - 1), []}

      {_, %{impact_results: n} = entry} when n > 0 ->
        {caster, finish} = finish_if_released(caster, cast_id, %{entry | impact_results: n - 1})
        {caster, released} = let_go(caster, cast_id)
        {caster, finish ++ released}

      _ ->
        {caster, []}
    end
  end

  # The client must retain the cast until its last impact result has been sent.
  defp finish_if_released(caster, cast_id, %{due: true, held: false, children: 0} = entry)
       when not is_map_key(entry, :impact_results) or :erlang.map_get(:impact_results, entry) == 0 do
    caster = %{caster | finishing: Map.delete(caster.finishing, cast_id)}

    if over?(entry) do
      {:to_all, :server_spell_finish, data} = finish_packet(cast_id)
      {caster, [{:late_finish, data}]}
    else
      {caster, release} = release_child(caster, Map.get(entry, :parent))
      {caster, [finish_packet(cast_id) | release] ++ field_unit_gone(entry)}
    end
  end

  defp finish_if_released(caster, cast_id, entry),
    do: {%{caster | finishing: Map.put(caster.finishing, cast_id, entry)}, []}

  # A cast proxied by `parent` (a single cast's last execution) finished or was dropped.
  defp release_child(caster, nil), do: {caster, []}

  defp release_child(caster, parent) do
    case Map.get(caster.finishing, parent) do
      %{children: n} = entry ->
        finish_if_released(caster, parent, %{entry | children: max(n - 1, 0)})

      _ ->
        {caster, []}
    end
  end

  # A threshold window opened by `cast_id` (ServerSpellThresholdStart names the cast): the
  # cast stays until the window closes.
  defp hold(caster, cast_id) do
    entry = caster.finishing |> Map.get(cast_id, new_finishing()) |> Map.put(:held, true)
    %{caster | finishing: Map.put(caster.finishing, cast_id, entry)}
  end

  # The window closed: a cast that was due finishes now; one still running or waiting for
  # its auras goes on without the hold; one that never ran (cancelled) is forgotten.
  defp release_hold(caster, nil), do: {caster, []}

  defp release_hold(caster, cast_id) do
    case Map.get(caster.finishing, cast_id) do
      %{due: true} = entry ->
        finish_if_released(caster, cast_id, %{entry | held: false})

      # (a cast still running or waiting for its auras or proxies goes on)
      %{} = entry when is_map_key(entry, :aura_targets) or is_map_key(caster.pending, cast_id) ->
        {%{caster | finishing: Map.put(caster.finishing, cast_id, %{entry | held: false})}, []}

      _ ->
        {%{caster | finishing: Map.delete(caster.finishing, cast_id)}, []}
    end
  end

  defp finish_packet(cast_id),
    do: {:to_all, :server_spell_finish, encode(%ServerSpellFinish{server_unique_id: cast_id})}

  # A creature's cast ran to its end: its last execution (the one cast time, the last
  # channel pulse or the last multiphase phase) has run and nothing is pending. Scripts
  # hear it as `on_cast_completed`; a cast that was interrupted, cancelled or dropped
  # (the caster died or evaded) never gets here. Players' casts have no such listener.
  defp completed_action(true, %{type: :creature}, spell4, hit),
    do: [{:spell_completed, spell4.id, hit}]

  defp completed_action(_last?, _unit, _spell4, _hit), do: []

  # What a cast that went off is told to: the quest steps, and the procs that answer a cast. A buff that came with the
  # player through a change of world is no new cast.
  defp cast_success(_unit, _spell4, %{carried_rows: %{}}, _hit, _targets), do: []

  # A quest ability of castBarType 1 with several phases that `Quest.ZoneAbilities` links to a step counts in its last
  # phase. The Friendmaker tazer 38856 (at 1 s) and the Reprogrammed Nanites 29724 (at 3 s) have their rows on the
  # target in that phase. Told in each phase, one use counted as the bar began, and again for the next unit in reach.
  defp cast_success(%{type: :player} = unit, spell4, %{kind: :multiphase, last?: false} = cast, hit, targets) do
    if counts_at_its_end?(spell4),
      do: cast_executed(unit, spell4, cast),
      else: succeeded(unit, spell4, cast, hit, targets)
  end

  defp cast_success(unit, spell4, cast, hit, targets), do: succeeded(unit, spell4, cast, hit, targets)

  defp counts_at_its_end?(spell4) do
    BezgelorWorld.Quest.ZoneAbilities.objectives_of(spell4.id) != [] and
      match?({:ok, %{castBarType: 1}}, Store.get_spell4_base(Map.get(spell4, :base_spell_id)))
  end

  defp succeeded(unit, spell4, cast, hit, targets),
    do: [{:spell_success, spell4.id, hit}] ++ cast_executed(unit, spell4, cast) ++ cast_landed(unit, spell4, cast, targets)

  # A player's cast, said once: at its first execution (`:went` marks a cast that has executed before).
  defp cast_executed(%{type: :player}, spell4, cast) do
    if Map.get(cast, :went, false), do: [], else: [{:cast_executed, spell4.id}]
  end

  defp cast_executed(_unit, _spell4, _cast), do: []

  # An execution of a player holding a proc that asks for a landed cast: did a foe take one of its effect
  # rows (a deflected one too)? `:spell_success` also names a selected foe that no row reached: Charged
  # Shot's rows aim at its area, so a foe selected outside of it is not hit.
  defp cast_landed(%{type: :player} = unit, spell4, cast, targets) do
    if Procs.listens_for_landed_casts?(Map.get(unit, :auras) || []) and
         Enum.any?(targets, &(&1.effects != [] and strikable?(&1.unit, unit))),
       do: [{:cast_landed, spell4.id, launcher(cast, spell4)}],
       else: []
  end

  defp cast_landed(_unit, _spell4, _cast, _targets), do: []

  # The spell a landed cast counts as besides itself: the one that launched it, when all of that one's rows
  # aim at the caster and so reach no foe themselves (Ignite 34756 proxies its hit 34754).
  defp launcher(cast, spell4) do
    parent = Map.get(cast, :parent_spell4_id) || 0
    rows = if parent > 0, do: Store.get_spell4_effects(parent), else: []

    if rows != [] and Enum.all?(rows, &(Map.get(&1, :targetFlags) == @target_caster)),
      do: parent,
      else: spell4.id
  end

  # A creature's execution whose RavelSignal rows (`SupportEffects`, effect type 81) reached other units: the units
  # and their signals (`dataBits01`), for its scripts (`ScriptHooks.ravel_signal/5`). A row runs in the phases its
  # phaseFlags select, so the signal says which execution did what its row marks: the Protostar Hazard Training
  # Course's hazards carry signal 15625 in the phase that hurts (Bar 0deg Left, 45625, in its second phase, after
  # its 1.5 s telegraph), never in the telegraph's own.
  @ravel_signal 0x51
  defp ravel_signal_action(%{type: :creature, guid: caster}, spell4, targets) do
    signals =
      for t <- targets,
          t.unit.guid != caster,
          %{entry: %{effectType: @ravel_signal} = row} <- Map.get(t, :effects, []),
          uniq: true,
          do: {t.unit.guid, Map.get(row, :dataBits01) || 0}

    if signals == [], do: [], else: [{:ravel_signal, spell4.id, signals}]
  end

  defp ravel_signal_action(_unit, _spell4, _targets), do: []

  # A player's execution of a Soldier SWAT mission's tool (`Path.SwatTools`): the units one of its rows took effect on. A
  # unit that deflected all of its damage was not hit, though the tool's other rows (a stun, a Fluff) do not deflect. What flies
  # to its target (the Burrow Buster Grenade) hits it as it lands: then the unit goes with that impact.
  # `{effect_actions, actions}`.
  defp path_tool_action(%{type: :player, guid: player} = unit, spell4, targets, effect_actions) do
    if SwatTools.missions(spell4.id) == [] do
      {effect_actions, []}
    else
      hit =
        for t <- targets,
            t.unit.guid != player,
            {lost, landed} = Enum.split_with(t.effects, &Map.get(&1, :dropped, false)),
            Enum.any?(landed, &SwatTools.lands?(&1.entry)),
            not Enum.any?(lost, &Map.get(&1, :deflected, false)) or
              Enum.any?(landed, &(Map.has_key?(&1, :damage) or Map.has_key?(&1, :hit_result))),
            uniq: true,
            do: {t.unit.guid, tool_flight(landed, spell4, unit, t.unit)}

      {effect_actions, now} =
        Enum.reduce(hit, {effect_actions, []}, fn {guid, flight_ms}, {effect_actions, now} ->
          used = {:path_tool_hit, spell4.id, [guid]}

          case first_impact(effect_actions, guid) do
            nil when flight_ms > 0 -> {effect_actions ++ [{:impact, flight_ms, guid, [used], nil}], now}
            nil -> {effect_actions, now ++ [guid]}
            index -> {List.update_at(effect_actions, index, &put_elem(&1, 3, elem(&1, 3) ++ [used])), now}
          end
        end)

      {effect_actions, if(now == [], do: [], else: [{:path_tool_hit, spell4.id, now}])}
    end
  end

  defp path_tool_action(_unit, _spell4, _targets, effect_actions), do: {effect_actions, []}

  # The flight of a tool whose own rows do no damage (the Deep Water Devolver 32053), which the server applies at once: a
  # row with the missile flag comes with the spell's missile (`HitTiming.proxy_timing/3`).
  defp tool_flight(landed, spell4, %{position: {_, _, _} = from} = unit, %{position: {_, _, _} = to}) do
    Enum.find_value(landed, 0, fn %{entry: row} ->
      with %{} = timing <- HitTiming.proxy_timing(row, spell4, unit), do: HitTiming.impact_ms(timing, from, to)
    end)
  end

  defp tool_flight(_landed, _spell4, _unit, _target), do: 0

  # Where the first impact on the unit stands in `actions`; of those that land together, the last.
  defp first_impact(actions, guid) do
    impacts = for {{:impact, ms, ^guid, _, _}, index} <- Enum.with_index(actions), do: {ms, -index}
    if impacts != [], do: -elem(Enum.min(impacts), 1)
  end

  # Fissure's next-spender refund needs a paid Actuator cost (client vital 18),
  # not a generated spell in the same group or an execution that did not pay.
  # Dispatch at payment, before the paid hit can end a duel and clear combat.
  @actuator_vital 18
  defp actuator_spend_action(%{type: :player}, spell4, costs) do
    if Enum.any?(costs, &match?({:modify_vital, _, @actuator_vital, _}, &1)),
      do: [{:actuators_spent, spell4.id}],
      else: []
  end

  defp actuator_spend_action(_unit, _spell4, _costs), do: []

  # Recharge "Consumes up to 4 Actuators" (text 383170) by a VitalModifier row on its caster (228362 and its
  # tiers' 228397-228404: vital 18, -4), not by a cost: Core Damage's "Consuming an Actuator" is this too. Said
  # once an execution, as for a cost, and only when there was an Actuator to take.
  defp actuator_drain_action(%{type: :player, guid: guid} = unit, spell4, effect_actions) do
    drained? =
      Enum.any?(effect_actions, fn
        {:modify_vital, ^guid, @actuator_vital, delta} -> delta < 0
        _ -> false
      end)

    with true <- drained?,
         {current, _max} when current > 0 <- Vital.current_and_max(unit, @actuator_vital) do
      [{:actuators_consumed, spell4.id}]
    else
      _ -> []
    end
  end

  defp actuator_drain_action(_unit, _spell4, _effect_actions), do: []

  # What an execution costs: a single execution pays the spell's innate costs;
  # each channel pulse pays them again ("per tick", the client's channel cost
  # tooltip); a multiphase cast pays them in the phases its SpellPhase rows mark
  # (`CastMethod.cost_phases/1`: Runic Healing's four heals, 16 Focus each), or
  # once, in its first phase that runs an effect, when no phase is marked
  # (Bolt Caster's three bolts, 25 Volatility a cast). Returns the vital changes
  # and the EMM extra spent (nil without an EMM cost).
  defp pay(cast, step, unit) do
    costs =
      if BezgelorWorld.Spell.RunicHealing.tier_eight?(cast.spell4),
        do: cast_costs(cast.spell4, unit),
        else: Map.get(cast, :costs, [])

    cond do
      costs == [] ->
        {:ok, [], nil}

      Map.get(cast, :kind, :single) == :multiphase and not pays_in_phase?(cast, step.phase) ->
        {:ok, [], nil}

      true ->
        case Vital.check_costs(unit, costs) do
          :ok ->
            {spent, emm} = Vital.spend(unit, costs)

            {:ok,
             for(
               {vital, amount} <- spent,
               amount > 0,
               do: {:modify_vital, unit.guid, vital, -amount}
             ), emm}

          {:error, vital} ->
            {:error, vital}
        end
    end
  end

  # A multiphase cast that pays once, at its first phase, is one attack: what its rows ask of the resource it paid with
  # is asked of the amount it was paid from, in every phase. Tier 8 Bolt Caster ("While between 30 and 70 Volatility,
  # each hit deals ...") costs 25, so pressed at 50 its first bolt had the bonus and the other two, at 25, had not
  # (GitHub #990). Of the client's spells only it has both such a cost and a row under a condition on a resource.
  defp keep_vitals_paid_from(%{kind: :multiphase} = cast, unit, [_ | _] = cost_actions) do
    if CastMethod.cost_phases(cast.spell4) == :first do
      paid = for {:modify_vital, _guid, vital, _delta} <- cost_actions, do: vital
      Map.put(cast, :vitals_paid_from, Map.take(Map.get(unit, :vitals) || %{}, paid))
    else
      cast
    end
  end

  defp keep_vitals_paid_from(cast, _unit, _cost_actions), do: cast

  defp with_vitals_paid_from(unit, %{vitals_paid_from: paid}),
    do: Map.put(unit, :vitals, Map.merge(Map.get(unit, :vitals) || %{}, paid))

  defp with_vitals_paid_from(unit, _cast), do: unit

  defp pays_in_phase?(cast, phase) do
    case CastMethod.cost_phases(cast.spell4) do
      :first ->
        first =
          cast
          |> Map.get(:steps, [])
          |> Enum.map(& &1.phase)
          |> Enum.find(&phase_has_effects?(cast.spell4, &1))

        phase == first

      phases ->
        phase in phases
    end
  end

  defp phase_has_effects?(spell4, phase) do
    spell4.id
    |> Store.get_spell4_effects()
    |> Enum.any?(&(Map.get(&1, :effectType, 0) != @fluff and CastMethod.in_phase?(&1, phase)))
  end

  @doc """
  ModifySpellCooldown on a unit other than the caster (`{:modify_cooldown_of, ...}` from
  `Spell.SupportEffects`): the unit's own running cooldowns change, as the caster's do for its own
  rows. Returns the caster and the ServerSpellCooldownStart packets for its client.
  """
  @spec modify_cooldown(t(), {integer(), integer(), integer(), float()}, integer()) :: {t(), list()}
  def modify_cooldown(%__MODULE__{} = caster, {selector, id, mode, value}, now) do
    {caster, before, after_go} =
      modify_cooldowns(caster, [{:modify_cooldown, selector, id, mode, value}], %{}, now)

    {caster, before ++ after_go}
  end

  # ActivateSpellCooldown (SupportEffects): the ability's cooldown starts as a press at the caster's rank of it
  # starts one, over what is left of the last.
  defp activate_cooldowns(caster, activated, unit, now, packets) do
    Enum.reduce(activated, {caster, packets}, fn {:activate_cooldown, base}, {caster, packets} ->
      rank = Map.get(Map.get(unit, :ability_tiers) || %{}, base, 1)

      case Store.get_spell4_for_tier(base, rank) do
        {:ok, spell4} ->
          press = %{ability_cooldown?: true, pressed_spell4_id: nil}
          {caster, started} = start_cooldown(caster, SpellModification.apply(spell4, unit), now, unit, press, :before_go)
          {caster, packets ++ started}

        _ ->
          {caster, packets}
      end
    end)
  end

  # A SpellForceRemove on the caster ends the resets of the spells it names, as it ends their auras:
  # Rapid Fire's normal first tap (rows 227672-227679) takes the surged taps off, so the chain it opens
  # starts its cooldown (GitHub #3995).
  defp drop_removed_resets(%{shared_cooldown_resets: resets} = caster, _guid, _actions) when resets == %{}, do: caster

  defp drop_removed_resets(caster, guid, actions) do
    resets =
      for {:remove_auras, ^guid, {kind, _} = selector, _reason, _opts} when kind in [:spell_group, :spell4, :spell4_base] <-
            actions,
          reduce: caster.shared_cooldown_resets do
        resets ->
          named? = BezgelorWorld.Spell.Auras.selector(selector)
          Map.reject(resets, fn {{_group, spell4_id}, _until} -> named?.(%{spell4_id: spell4_id}) end)
      end

    %{caster | shared_cooldown_resets: resets}
  end

  # Finite ModifySpellCooldown resets to zero belong to the caster, not the tap window: they last their
  # own time, or until a spell takes theirs off (`drop_removed_resets/3`). Keep the longest surviving
  # reset when their lifetimes overlap.
  defp remember_shared_cooldown_resets(caster, guid, spell4_id, targets, now) do
    active = Map.filter(caster.shared_cooldown_resets, fn {_key, until} -> until > now end)

    resets =
      for %{unit: %{guid: ^guid}, effects: effects} <- targets,
          %{entry: %{effectType: 73, dataBits01: group, durationTime: duration} = row} <- effects,
          CooldownModifier.timed_shared_reset?(row),
          reduce: active do
        resets ->
          until = now + duration
          Map.update(resets, {group, spell4_id}, until, &max(&1, until))
      end

    %{caster | shared_cooldown_resets: resets}
  end

  # ModifySpellCooldown (SupportEffects, Spell.CooldownModifier): each of the
  # caster's running cooldowns the selector matches, whatever tier it was
  # cast at, gets the mode's new remaining time.
  defp modify_cooldowns(caster, mods, carried, now) do
    Enum.reduce(mods, {caster, [], []}, fn action, {caster, before, after_go} ->
      {{:modify_cooldown, selector, id, mode, value}, restoring?} =
        cooldown_application(action, carried, now)

      # SpellGo installs the aura on the client and may reapply the immediate
      # modifier there. Re-send the server's unchanged times after that Go.
      remaining = fn until ->
        if restoring?, do: until - now, else: CooldownModifier.remaining(mode, until - now, value)
      end

      changes =
        for {spell4_id, until} <- Enum.sort(caster.cooldowns),
            until > now,
            CooldownModifier.matches?(selector, id, spell4_id),
            do: {spell4_id, remaining.(until)}

      # A surged spell's pressed spell (started with it, see start_cooldown/6) follows its changes.
      changed = MapSet.new(changes, &elem(&1, 0))

      linked =
        for {spell4_id, remaining} <- changes,
            pressed = Map.get(caster.cooldown_links, spell4_id),
            pressed != nil,
            not MapSet.member?(changed, pressed),
            active?(caster.cooldowns[pressed], now),
            do: {pressed, remaining}

      changes = changes ++ Enum.uniq_by(linked, &elem(&1, 0))

      cooldowns =
        Enum.reduce(changes, caster.cooldowns, fn
          {spell4_id, 0}, cooldowns -> Map.delete(cooldowns, spell4_id)
          {spell4_id, remaining}, cooldowns -> Map.put(cooldowns, spell4_id, now + remaining)
        end)

      # The client matches every running timer's source Spell4, including a
      # shared timer's source (0x14046b96a), rather than using its group key.
      {shared, shared_changes} =
        for {group, {source, until}} <- Enum.sort(caster.shared_cooldowns),
            until > now,
            CooldownModifier.matches?(selector, id, source),
            new_ms = remaining.(until),
            reduce: {caster.shared_cooldowns, []} do
          {shared, changes} ->
            shared =
              if new_ms == 0,
                do: Map.delete(shared, group),
                else: Map.put(shared, group, {source, now + new_ms})

            {shared, [{source, new_ms, group} | changes]}
        end

      updates =
        Enum.map(changes, fn {spell4_id, ms} -> {spell4_id, ms, nil} end) ++
          Enum.reverse(shared_changes)

      # A live client timer accepts the absolute post-Go update. If Go would
      # zero it, the update instead creates a timer and applies the aura again.
      # Give reductions headroom before Go so that correction remains absolute.
      protection =
        for {spell4_id, ms, group} <- updates,
            restoring?,
            input = CooldownModifier.restoration_input(mode, ms, value),
            input > ms,
            do: cooldown_action(spell4_id, input, group)

      packets = for {spell4_id, ms, group} <- updates, do: cooldown_action(spell4_id, ms, group)

      # A carried pool already includes the reduction applied on the previous map.
      {charges, recharges} =
        if restoring?,
          do: {caster.charges, []},
          else: Charges.modify(caster.charges, selector, id, mode, value, now)

      {%{caster | cooldowns: cooldowns, shared_cooldowns: shared, charges: charges},
       before ++ protection, after_go ++ packets ++ recharges}
    end)
  end

  defp cooldown_application({:lasting_cooldown_modifier, key, modifier}, carried, now) do
    restoring? =
      case Map.fetch(carried, key) do
        {:ok, expiry} -> is_nil(expiry) or expiry > now
        :error -> false
      end

    {modifier, restoring?}
  end

  defp cooldown_application(modifier, _carried, _now), do: {modifier, false}

  @doc """
  The caster moved. Only a cast whose spell is interrupted by movement (Spell4
  propertyFlags 0x200, the client's Spell:IsMovingInterrupted) is cancelled, with
  ServerSpellInterrupted1 CasterMovement: a single cast still in its cast time,
  or a channel or multiphase cast. That is the client's own label: its tooltip
  calls such a spell "Stationary" and every other spell with a cast time
  "Mobile" (ToolTips.lua, "Mobility"), so a Mobile cast goes on while the caster
  moves (bez-i8x, the owner's decision; NexusForever cancels every cast with a
  cast time). A unit's activate spell follows its own flag (the unit's Creature2
  overrides carry no movement rule); a ClientSideInteraction window keeps its
  own rules (the client fails it).

  With `motion` (`{now, from, to}` or `{now, from, to, carried}`), a Stationary cast is kept
  through movement in its first `stationary_grace_ms/0` and through drift within
  `stationary_drift_m/0` (horizontal) of where the caster stood when the grace ended: a press
  made while running goes off (bez-vzd). With `carried.(unit_id)` true for the unit a cast
  activates, movement in water keeps it and its anchor becomes the new position, so swimming off
  afterwards is measured from there (in the first `stationary_grace_ms/0` the anchor goes again with
  a movement of the caster's own). Without `motion` any movement cancels it.
  """
  @spec moved(t(), non_neg_integer() | nil, motion() | nil) :: {t(), [action()]}
  def moved(%__MODULE__{} = caster, guid \\ nil, motion \\ nil) do
    caster = note_blink(caster, motion)

    carried = carried_of(motion)
    context = context_of(motion)

    {cancelled, kept} =
      caster.pending
      |> Enum.map(fn {id, cast} ->
        cast = no_longer_still(cast, motion)

        if interrupted_by_movement?(cast, motion),
          do: grace_moved(id, cast, motion, carried),
          else: {:keep, id, cast}
      end)
      |> Enum.split_with(&(elem(&1, 0) == :cancel))

    cancelled = for {_, id, cast} <- cancelled, do: {id, cast}
    kept = for {_, id, cast} <- kept, do: {id, cast}

    for {id, cast} <- cancelled,
        do: log_ended(guid, id, cast, movement_reason(cast, context))

    actions =
      Enum.flat_map(cancelled, fn {id, _cast} ->
        ended_early(id, @cast_result_caster_movement, guid)
      end)

    release_parents(
      %{caster | pending: Map.new(kept)},
      Enum.map(cancelled, &elem(&1, 1)),
      actions
    )
  end

  # A longer step between two reports of the client than this (metres) is a blink. A run is about 7 m/s, half as much
  # again with the sprint and 30 % with a Swiftness, 5.3 m at most in the 140 ms Gate's stun waits and the up to 250 ms
  # since the last report. Behind a stalled link the reports come all at once, but each is still a step of its own.
  @walked_at_most 5.5

  defp note_blink(caster, motion) when is_tuple(motion) do
    # (with or without what carries the player and the zone's context, `t:motion/0`)
    {now, from, to} = {elem(motion, 0), elem(motion, 1), elem(motion, 2)}
    if Telegraph.distance(from, to) > @walked_at_most, do: %{caster | blinked: {now, to}}, else: caster
  end

  defp note_blink(caster, _motion), do: caster

  # A cast that gives a bonus for standing still loses it at a step (Spell.StandingStill).
  defp no_longer_still(%{standing_still: %{} = still} = cast, motion) do
    to =
      case motion do
        {_now, _from, to, _carried} -> to
        {_now, _from, to, _carried, _context} -> to
        {_now, _from, to} -> to
        _ -> nil
      end

    %{cast | standing_still: StandingStill.moved(still, to)}
  end

  defp no_longer_still(cast, _motion), do: cast

  # Which pending casts movement interrupts: those whose spell has propertyFlags 0x200
  # ("Stationary"), a single cast only while it is still in its cast time (the wait for an
  # instant's effect delay is not a cast bar). A single cast stays pending for its cast time plus
  # the delay of its effect rows (`start/6`), so with `motion` the cast time is measured from
  # `started_at`: a unit's activate spell whose Activate row lands 2 s after its 2 s bar (the
  # Livingroot Menders of Mender Bender 6306, spell 44740) is no longer cancelled by the player
  # walking off while the animation plays. Without `motion` there is no clock, and a single cast
  # with a cast time is cancelled as before. A unit's activate spell (its cast time may be
  # the unit's) reads the spell's flag: the client's per-unit record (0x140561040) has the
  # cast time, text, ranges and visual group, no movement rule. A ClientSideInteraction
  # window still open waits for the client's answer, which fails it when the player strays.
  defp interrupted_by_movement?(cast, motion) do
    cond do
      Map.get(cast, :csi) == :waiting ->
        false

      not CastMethod.moving_interrupted?(cast.spell4) ->
        false

      Map.get(cast, :kind, :single) == :single ->
        cast.spell4.cast_time > 0 and in_cast_time?(cast, motion)

      true ->
        true
    end
  end

  defp in_cast_time?(cast, motion) do
    case motion do
      {now, _from, _to} -> in_cast_time_at?(cast, now)
      {now, _from, _to, _carried} -> in_cast_time_at?(cast, now)
      {now, _from, _to, _carried, _context} -> in_cast_time_at?(cast, now)
      _ -> true
    end
  end

  defp in_cast_time_at?(cast, now),
    do: now - Map.get(cast, :started_at, now) < cast.spell4.cast_time

  # A Stationary cast pressed while running goes off (bez-vzd, the owner's call): movement
  # in the first `stationary_grace_ms` of the cast doesn't cancel it (the run the player was
  # in and its stopping), nor does drift that keeps the caster within `stationary_drift_m`
  # (horizontally) of where it stood when the grace ended. Without `motion` (no clock or
  # positions) any movement cancels, as before.
  defp grace_moved(id, cast, nil, _carried), do: {:cancel, id, cast}

  defp grace_moved(id, cast, {now, from, to, carried}, _outer),
    do: grace_moved(id, cast, {now, from, to}, carried)

  defp grace_moved(id, cast, {now, from, to, carried, _context}, _outer),
    do: grace_moved(id, cast, {now, from, to}, carried)

  defp grace_moved(id, cast, {now, from, to}, carried) do
    cond do
      # A unit use in water (`Zone.Carried`): kept while carried, its anchor moves along so
      # that swimming off afterwards is measured from the last place it stood carried.
      carried != nil and Map.get(cast, :kind, :single) == :single and
        match?(%{activate_unit: unit_id} when is_integer(unit_id) and unit_id > 0, cast) and
          carried.(cast.activate_unit) ->
        {:keep, id, Map.put(cast, :stood_at, to)}

      now - Map.get(cast, :started_at, now) < stationary_grace_ms() ->
        # (the anchor is where the caster stands at the end of the grace, not where water carried it before)
        {:keep, id, Map.delete(cast, :stood_at)}

      true ->
        # Positions are known per movement packet: where the caster stood until this one is
        # where it stood when the grace ended, the first time a packet arrives past it.
        anchor = Map.get(cast, :stood_at) || from
        moved = horizontal_distance(anchor, to)

        if moved <= stationary_drift_m(),
          do: {:keep, id, Map.put(cast, :stood_at, anchor)},
          else: {:cancel, id, Map.put(cast, :moved_from_anchor, moved)}
    end
  end

  defp carried_of({_now, _from, _to, carried}) when is_function(carried, 1), do: carried

  defp carried_of({_now, _from, _to, carried, _context}) when is_function(carried, 1),
    do: carried

  defp carried_of(_motion), do: nil

  defp context_of({_now, _from, _to, _carried, context}) when is_map(context), do: context
  defp context_of(_motion), do: %{}

  # What a movement cancellation says of the caster: whether the zone knew it as swimming, the
  # last StateFlags its client sent (or unknown), and how far it moved from the cast's anchor.
  defp movement_reason(cast, context) do
    swimming =
      case Map.get(context, :swimming) do
        true -> "yes"
        false -> "no"
        _ -> "unknown"
      end

    flags =
      case Map.get(context, :flags) do
        flags when is_integer(flags) -> "0x" <> Integer.to_string(flags, 16)
        _ -> "unknown"
      end

    moved =
      case Map.get(cast, :moved_from_anchor) do
        d when is_number(d) -> "#{Float.round(d / 1, 2)} m"
        _ -> "unknown"
      end

    "the caster moved and the spell is interrupted by movement (propertyFlags 0x200); " <>
      "swimming #{swimming}, StateFlags #{flags}, moved #{moved} from the anchor"
  end

  defp horizontal_distance({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x2 - x1) ** 2 + (z2 - z1) ** 2)

  @stationary_grace_ms 1_000
  @stationary_drift_m 1.0

  @doc "Ms after a Stationary (0x40) cast starts during which movement doesn't cancel it."
  @spec stationary_grace_ms() :: non_neg_integer()
  def stationary_grace_ms,
    do: Application.get_env(:bezgelor_world, :stationary_cast_grace_ms, @stationary_grace_ms)

  @doc "Horizontal metres a Stationary (0x40) cast's caster may drift after the grace."
  @spec stationary_drift_m() :: number()
  def stationary_drift_m,
    do: Application.get_env(:bezgelor_world, :stationary_cast_drift_m, @stationary_drift_m)

  @doc """
  A delayed Proxy (`{:delayed_cast, ...}`) whose caster died, or is a creature that gave up that fight, before it was
  due: it is not cast. The cast that set it off no longer waits for it, and the unit it would have placed itself (an
  empty-point shot's) goes.
  """
  @spec drop_delayed(t(), request()) :: {t(), [action()]}
  def drop_delayed(caster, request) do
    {caster, actions} = release_parents(caster, [request], [])

    case request do
      %{places_field_unit: true, field_unit: %{guid: guid}} -> {caster, actions ++ [{:despawn_field_unit, guid}]}
      _ -> {caster, actions}
    end
  end

  # Casts that were cancelled no longer keep the casts that proxied them.
  defp release_parents(caster, casts, actions) do
    Enum.reduce(casts, {caster, actions}, fn cast, {caster, acc} ->
      {caster, release} = release_child(caster, Map.get(cast, :parent_cast_id))
      {caster, passives} = channel_passives_gone(caster, cast)
      {caster, acc ++ release ++ field_unit_gone(cast) ++ passives}
    end)
  end

  @doc """
  The player cancelled a cast (ClientSpellStopCast): NexusForever
  `UnitEntity.CancelSpellCast` cancels it with SpellCancelled. A ChargeRelease
  window can still be cancelled after its root cast has executed.
  """
  @spec stop(t(), non_neg_integer(), non_neg_integer() | nil) :: {t(), [action()]}
  def stop(%__MODULE__{} = caster, cast_id, guid \\ nil),
    do: stop(caster, cast_id, %{guid: guid}, System.monotonic_time(:millisecond))

  @doc false
  @spec stop(t(), non_neg_integer(), map(), integer()) :: {t(), [action()]}
  def stop(%__MODULE__{} = caster, cast_id, unit, now) do
    {caster, close} =
      cancel_charges(caster, unit, now, @cast_result_spell_cancelled, &(&1.cast_id == cast_id))

    stopped = Map.take(caster.pending, [cast_id])
    {caster, actions} = stop_pending(caster, cast_id, unit.guid)
    {caster, buffs} = early_end_buffs(caster, stopped, unit, now)
    {caster, actions ++ close ++ buffs}
  end

  defp stop_pending(caster, cast_id, guid) do
    case Map.pop(caster.pending, cast_id) do
      {nil, _} ->
        {caster, []}

      {cast, pending} ->
        log_ended(guid, cast_id, cast, "the client cancelled it (ClientSpellStopCast)")

        release_parents(
          %{caster | pending: pending},
          [cast],
          ended_early(cast_id, @cast_result_spell_cancelled, guid)
        )
    end
  end

  @doc """
  An interrupting crowd control landed or the caster died: pending casts and
  active ChargeRelease windows are cancelled.
  """
  @spec interrupt(t(), non_neg_integer(), non_neg_integer() | nil) :: {t(), [action()]}
  def interrupt(%__MODULE__{} = caster, cast_result, guid \\ nil),
    do: interrupt(caster, cast_result, %{guid: guid}, System.monotonic_time(:millisecond))

  @doc false
  @spec interrupt(t(), non_neg_integer(), map(), integer()) :: {t(), [action()]}
  def interrupt(%__MODULE__{} = caster, cast_result, unit, now) do
    {caster, close} = cancel_charges(caster, unit, now, cast_result, fn _open -> true end)
    {caster, actions} = interrupt_pending(caster, caster.pending, %{}, cast_result, unit.guid)
    {caster, actions ++ close}
  end

  @doc """
  The caster leaves the zone: as `interrupt/4`, and a cast that has run its last execution and waits for hits on their
  way gets its ServerSpellFinish now, whatever its cast method, and so does one that waits only for its auras. Those
  hits land only if the player is back under the same unit id by then, and as combat log entries (`landing_results/2`), so nothing would send it later, and the client
  keeps a cast, and its animation, until it is told of its end.
  """
  @spec leave(t(), non_neg_integer(), map(), integer()) :: {t(), [action()]}
  def leave(%__MODULE__{} = caster, cast_result, unit, now) do
    {caster, actions} = interrupt(caster, cast_result, unit, now)
    {caster, over} = finish_over(caster)
    waiting = for {id, %{impact_results: n}} when n > 0 <- caster.finishing, do: id

    Enum.reduce(waiting, {caster, actions ++ over}, fn id, {caster, actions} ->
      {caster, finish} = finish_without_hits(caster, id)
      {caster, actions ++ finish}
    end)
  end

  # (a cast that waits for this one finishes with it, `release_child/2`, but not while it waits for hits of its own)
  defp finish_without_hits(caster, id) do
    entry = Map.merge(caster.finishing[id], %{due: true, held: false, children: 0, impact_results: 0})
    finish_if_released(caster, id, entry)
  end

  @doc """
  An interrupting crowd control landed on a player: as `interrupt/4`, except that a field that went
  off (`field: true`, the Medic's Restrictor) stays, as in `interrupt_under_way/3`: it is on the
  ground, no longer the player's cast. So does what a Soldier's tool has set off (`on_its_own?/1`).

  `foe?`: another unit did it, so a charge that it ends starts its cooldown (GitHub #2868).
  """
  @spec interrupt_controlled(t(), non_neg_integer(), map(), integer(), boolean()) :: {t(), [action()]}
  def interrupt_controlled(%__MODULE__{} = caster, cast_result, unit, now, foe? \\ false) do
    {down, rest} =
      Map.split_with(caster.pending, fn {_id, cast} -> field_down?(cast) or on_its_own?(cast.spell4) end)

    {caster, close} = cancel_charges(%{caster | pending: rest}, unit, now, cast_result, fn _open -> true end, foe?)
    {caster, actions} = interrupt(caster, cast_result, unit, now)
    {%{caster | pending: Map.merge(caster.pending, down)}, actions ++ close}
  end

  @doc """
  The caster's own SpellCounter landed (a dash, Sprint, 75132 "Cancel Cast"): as `interrupt/4`,
  except an instant cast the server set off (not pressed by the player: a proc, a proxy) that only
  waits for its execution goes on. A dash's proc casts its buff when the dash starts and the dash's
  counter runs a moment later, at its execution: it stopped the buff (Speed Burst's Swiftness, Dash
  for Heals!' Beacon). Magnum's void casing goes on too (`DesignedLinks.casing?/1`): it has left the
  gun, and a dash is how a player reaches it. So does a Fusion Probe in flight (`Spell.FusionProbe`),
  and what a Soldier's tool has set off (`on_its_own?/1`).
  The player's own presses and every other cast under way stop as before.
  """
  @spec counter_own(t(), non_neg_integer(), map(), integer()) :: {t(), [action()]}
  def counter_own(%__MODULE__{} = caster, cast_result, unit, now) do
    {caster, close} = cancel_charges(caster, unit, now, cast_result, fn _open -> true end)

    {kept, stopped} =
      Map.split_with(caster.pending, fn {_id, cast} ->
        not Map.get(cast, :user_initiated, false) and
          (CastMethod.duration(cast.spell4) == 0 or DesignedLinks.casing?(cast.spell4) or
             is_map_key(cast, :probe) or on_its_own?(cast.spell4))
      end)

    {caster, actions} = interrupt_pending(caster, stopped, kept, cast_result, unit.guid)
    {caster, actions ++ close}
  end

  # The `stopped` casts are interrupted and the `kept` ones go on, but for a passive that waits to land
  # and whose channel is among the stopped (`channel_passives_gone/2` looks for it in the kept).
  defp interrupt_pending(caster, stopped, kept, cast_result, guid) do
    why = "interrupted (CastResult 0x#{Integer.to_string(cast_result, 16)})"
    for {id, cast} <- stopped, do: log_ended(guid, id, cast, why)

    actions = Enum.flat_map(stopped, fn {id, _cast} -> ended_early(id, cast_result, guid) end)
    release_parents(%{caster | pending: kept}, Map.values(stopped), actions)
  end

  @doc """
  An interrupting crowd control landed on a creature: the casts it has under way (a cast
  bar or a channel, `CastMethod.duration/1` above 0) are interrupted as by `interrupt/3`;
  instant casts that only wait for their execution go on, since there is nothing left to
  interrupt, and so does a field that went off (`field: true`), which is on the ground now.
  Returns the casts stopped (`%{cast_id => cast}`) as well.

  That keeps the Moment of Opportunity an interrupt starts (an instant self cast, executed
  a moment later) from being cancelled by the next interrupting effect of the same
  execution: a unit inside two hit areas of a spell is hit twice (`select_targets/4`), so
  the Medic's Paralytic Surge stunned the second NPE Sim-Turret twice and the second stun
  dropped its Moment of Opportunity (bug report 54).
  """
  @spec interrupt_under_way(t(), non_neg_integer(), non_neg_integer() | nil) ::
          {t(), [action()], map()}
  def interrupt_under_way(%__MODULE__{} = caster, cast_result, guid \\ nil) do
    # (a field that went off is on the ground, no longer the caster's cast bar: `field_step/2`)
    {down, rest} = Map.split_with(caster.pending, fn {_id, cast} -> field_down?(cast) end)
    under_way? = &(CastMethod.duration(&1) > 0)

    {caster, actions, stopped} =
      interrupt_matching(%{caster | pending: rest}, under_way?, cast_result, guid)

    {%{caster | pending: Map.merge(caster.pending, down)}, actions, stopped}
  end

  @doc """
  Is a cast under way that an interrupt would be seen to stop: one with a cast bar or a channel, as
  `interrupt_under_way/3` counts them? Not an instant cast that only waits for its execution, nor
  Magnum's void casing in the air (`DesignedLinks.casing?/1`): its cast time is a flight.
  """
  @spec under_way?(t()) :: boolean()
  def under_way?(%__MODULE__{pending: pending}),
    do: Enum.any?(pending, fn {_id, cast} -> casts?(cast.spell4) and not field_down?(cast) end)

  def under_way?(_caster), do: false

  # Is the unit seen casting this spell while it is pending?
  defp casts?(spell4),
    do: CastMethod.duration(spell4) > 0 and not DesignedLinks.casing?(spell4) and not on_its_own?(spell4)

  # What a Soldier's tool has set off, and is no longer the Soldier's cast: the Orbital Strike on its way ("Marked Target",
  # 44881 of Spell4Base 28991, 5 s; the locator's text says to get away from it) and the Field Zapper's device (39141 of
  # 23488, 20 s). Neither a dash nor a stun of the Soldier's stops them, and the Soldier is casting nothing meanwhile.
  @on_their_own [23_488, 28_991]

  defp on_its_own?(spell4), do: Map.get(spell4, :base_spell_id) in @on_their_own

  defp field_down?(cast), do: Map.get(cast, :field) == true and Map.get(cast, :went) == true

  @doc """
  The Spell4 id of the cast under way (one with a cast time or a channel, as `interrupt_under_way/3`
  counts them; not Magnum's void casing in the air, nor a Fusion Probe in flight), or 0 when there is
  none. Prerequisite type 191 compares it (`Spell.Prerequisite`).
  """
  @spec casting_spell4_id(t()) :: non_neg_integer()
  def casting_spell4_id(%__MODULE__{pending: pending}) do
    Enum.find_value(Map.values(pending), 0, fn cast ->
      if casts?(cast.spell4) and not is_map_key(cast, :probe), do: cast.spell4.id
    end)
  end

  def casting_spell4_id(_caster), do: 0

  @doc """
  The pending casts whose Spell4 `match?` selects are interrupted as by `interrupt/3`; the others
  go on (SpellForceRemoveChanneled). Returns the casts stopped (`%{cast_id => cast}`) as well.
  """
  @spec interrupt_matching(t(), (map() -> boolean()), non_neg_integer(), non_neg_integer() | nil) ::
          {t(), [action()], map()}
  def interrupt_matching(%__MODULE__{pending: pending} = caster, match?, cast_result, guid \\ nil) do
    {stopped, kept} = Map.split_with(pending, fn {_id, cast} -> match?.(cast.spell4) end)

    {caster, actions} = interrupt_pending(caster, stopped, kept, cast_result, guid)
    {caster, actions, stopped}
  end

  @doc """
  End a fighting vehicle's casts when its pilot gets out. A bar press waiting on the
  global cooldown has no cast id yet. A shot already in flight keeps its impact and Finish.
  """
  @spec cancel_vehicle_spells(t(), non_neg_integer(), [non_neg_integer()]) :: {t(), [action()]}
  def cancel_vehicle_spells(caster, vehicle, spells) do
    queued =
      Map.reject(caster.queued, fn
        {_, %{bar_button: true, spell4_id: id}} -> id in spells
        _ -> false
      end)

    # Viewers saw the vehicle as the caster in ServerSpellStart (as_shown/3).
    {caster, actions, _stopped} =
      interrupt_matching(caster, &(&1.id in spells), @cast_result_spell_cancelled, vehicle)

    {%{caster | queued: queued}, actions}
  end

  # A cancelled charge must not fire at key-up or on its timer, and starts no cooldown (GitHub
  # #2868): the ability did nothing yet. One that a foe interrupts does (`cooldown?`).
  defp cancel_charges(caster, unit, now, cast_result, match?, cooldown? \\ false) do
    caster.thresholds
    |> Map.values()
    |> Enum.filter(&(&1.kind == :charge and match?.(&1)))
    |> Enum.reduce({caster, []}, fn open, {caster, actions} ->
      {caster, clear} =
        if cooldown?,
          do: clear_threshold(caster, open, now, unit),
          else:
            {%{caster | thresholds: Map.delete(caster.thresholds, open.spell4.id)},
             [threshold_clear(open.spell4.id, false)]}

      caster = expect_stray_release(caster, open, now)
      remove_auras = window_auras(caster, open)
      {caster, end_root} = cancel_charge_root(caster, open.cast_id, cast_result, unit.guid)
      {caster, actions ++ end_root ++ clear ++ remove_auras}
    end)
  end

  # The root can already have executed while its charge window still holds it open.
  # End it now rather than schedule Finish, which the zone skips for a dead caster.
  defp cancel_charge_root(caster, cast_id, result, guid) do
    {root, finishing} = Map.pop(caster.finishing, cast_id)
    caster = %{caster | finishing: finishing}

    if root && not Map.has_key?(caster.pending, cast_id) do
      {caster, release} = release_child(caster, Map.get(root, :parent))
      {caster, ended_early(cast_id, result, guid) ++ release ++ field_unit_gone(root)}
    else
      {caster, []}
    end
  end

  @doc "Is anything being cast?"
  @spec casting?(t()) :: boolean()
  def casting?(%__MODULE__{pending: pending}), do: map_size(pending) > 0

  @doc """
  The ServerSpellStart bytes of a creature's casts that are still to strike, oldest first, for a player whose client
  has just been given the creature back: those before their first execution, and those with telegraphs until their last
  (a field that goes on, a ring in phases). Not a cast the caster holds on: every viewer has that from `held_view/1`.
  """
  @spec running_starts(t()) :: [binary()]
  def running_starts(%__MODULE__{pending: pending}) do
    pending
    |> Enum.filter(fn {_id, cast} ->
      is_binary(Map.get(cast, :start_packet)) and not is_list(Map.get(cast, :shown)) and
        (not Map.get(cast, :went, false) or Map.get(cast, :telegraphs) != nil)
    end)
    |> Enum.sort_by(fn {id, cast} -> {cast.started_at, id} end)
    |> Enum.map(fn {_id, cast} -> cast.start_packet end)
  end

  # NexusForever Spell.CheckCast (cooldown and global cooldown parts), plus the
  # caster's vital requirements (Spell4 casterInnateRequirement, which
  # NexusForever doesn't check). Vitals come before the global cooldown so a
  # cast that can't be afforded isn't queued.
  #
  # Also: ability charges (NexusForever CheckCast: SpellNoCharges) and the
  # innate costs (affordable when the cast starts; spent when it executes).
  #
  # A buff that came with the player through a change of world passed all this when it was cast: its spell's own
  # cooldown, which came along too, must not keep it off.
  defp check_cast(_caster, _spell4, %{carried_rows: %{}}, _unit, _now, _world), do: :ok

  defp check_cast(caster, spell4, request, unit, now, world) do
    requirements = Map.get(spell4, :caster_innate_requirements, [])
    casting = Store.get_spell4_casting(spell4.id)
    vital_override? = requirements not in [nil, []] and vital_prerequisite_override?(casting)

    with :ok <- check_caster_state(spell4, request, unit),
         false <- on_spell_cooldown?(caster, spell4, request, now),
         true <- Charges.available?(caster.charges, spell4) || :no_charges,
         :ok <- check_cast_vitals(requirements, casting, vital_override?, request, unit, world),
         :ok <- Vital.check_costs(unit, cast_costs(spell4, unit)),
         :ok <- check_bot_limit(spell4, request, unit),
         :ok <- check_cast_group(spell4, request, unit, world),
         :ok <- check_cast_prerequisites(spell4, casting, vital_override?, request, unit, world) do
      with :ok <- check_global_cooldown(caster, spell4, request, now) do
        if cooldown_to_come?(caster, spell4, request), do: {:error, @cast_result_spell_cooldown, spell4.id}, else: :ok
      end
    else
      true -> {:error, @cast_result_spell_cooldown, spell4.id}
      :no_charges -> {:error, @cast_result_spell_no_charges, spell4.id}
      {:caster_state, result} -> {:error, result, spell4.id}
      {:prerequisite, result} -> {:error, result, spell4.id}
      {:error, vital} -> {:error, Vital.cast_result(vital, Map.get(unit, :class)), spell4.id}
    end
  end

  # Build 16042 tooltip 640563 and modification rows 526/527: the next
  # Crisis Wave within Barrier's five-second window is instant and costs
  # no Actuators. Focus still applies, including normal Focus modifiers.
  defp apply_barrier_bonus(%{base_spell_id: 25_579} = spell4, request, %{guid: guid} = unit) do
    stacks = Map.get(unit, :aura_caster_stacks, %{})

    if ability_cooldown?(request) and Map.get(stacks, {87_437, guid}, 0) > 0,
      do: Map.merge(spell4, %{cast_time: 0, barrier_bonus: true}),
      else: spell4
  end

  defp apply_barrier_bonus(spell4, _request, _unit), do: spell4

  # The caster's ModifySpell auras (Spell.SpellModification): the cast time and cooldown of the
  # spells they select. Their costs follow in Spell.Vital.costs/2. Barrier's instant Crisis Wave stays
  # instant and takes the cooldown (Running on Empty's): the client folds every row into the spell.
  defp apply_spell_mods(%{barrier_bonus: true} = spell4, _request, unit),
    do: %{SpellModification.apply(spell4, unit) | cast_time: 0}

  defp apply_spell_mods(spell4, _request, unit), do: SpellModification.apply(spell4, unit)

  defp cast_costs(%{barrier_bonus: true} = spell4, unit),
    do: Enum.reject(Vital.costs(spell4, unit), &(&1.vital == 18))

  defp cast_costs(spell4, unit), do: Vital.costs(spell4, unit)

  # Keep the source Spell4 for exact-rank effects and packets, but a player
  # cannot bypass its personal cooldown by switching to another rank.
  defp on_spell_cooldown?(caster, spell4, request, now) do
    active?(caster.cooldowns[spell4.id], now) or
      (ability_cooldown?(request) and
         (rank_on_cooldown?(caster.cooldowns, Map.get(spell4, :base_spell_id), now) or
            Enum.any?(Store.get_spell4_cooldown_ids(spell4.id), fn group ->
              case caster.shared_cooldowns[group] do
                {_source, until} -> active?(until, now)
                nil -> false
              end
            end)))
  end

  # Has the player's own earlier press of this spell still to execute, and so to start its cooldown? Two presses can reach
  # the zone together; no global cooldown keeps the second one off for a spell without one (the rocket of 6181, 32565).
  # (A spell with charges may be pressed as often as it has them, and a press while the spell's own window is open starts it anew.)
  defp cooldown_to_come?(caster, spell4, request) do
    user_initiated?(request) and (Map.get(spell4, :cooldown) || 0) > 0 and Charges.max(spell4) == 0 and
      thresholds(spell4) == [] and
      Enum.any?(caster.pending, fn {_id, cast} ->
        cast.spell4.id == spell4.id and not Map.get(cast, :went, false) and Map.get(cast, :csi) != :waiting
      end)
  end

  defp rank_on_cooldown?(cooldowns, base_id, now)
       when map_size(cooldowns) > 0 and is_integer(base_id) and base_id > 0 do
    Enum.any?(Store.spell4_ids_for_base(base_id), &active?(cooldowns[&1], now))
  end

  defp rank_on_cooldown?(_cooldowns, _base_id, _now), do: false

  # A generated spell, a threshold follow-up or an item/activation keeps its
  # existing exact-spell rules, even if its data names an ability's group.
  defp ability_cooldown?(request) do
    user_initiated?(request) and Map.get(request, :parent_spell4_id, 0) in [0, nil] and
      is_nil(Map.get(request, :item_use)) and not activation?(request)
  end

  # The caster's state, for casts a player starts (including dash requests)
  # or a unit's activation:
  # first the states it must or must not be in (Spell4Conditions: a bit of
  # conditionMask is checked, the same bit of conditionValue says whether the
  # state must hold), then the crowd-control states that block the spell
  # (Spell4CCConditions, bit k of ccStateMask is CCState k), lowest first, the
  # order the client checks them in. Casts other spells start (proxies, procs)
  # are not checked. Sprinting is the combat sprint only (`Zone.Mobility.combat_sprinting?/1`):
  # nearly every class ability is refused during it, a few (Leap, Gate, Pounce) are not.
  # Falling, moving, vehicle, taxi, swimming and jumping are left to the client.
  defp check_caster_state(spell4, request, unit) do
    if user_initiated?(request) or activation?(request) or
         Map.get(request, :check_caster_state, false) do
      with :ok <- check_conditions(Map.get(spell4, :caster_conditions_id, 0), unit) do
        check_cc_conditions(Map.get(spell4, :caster_cc_conditions_id, 0), unit)
      end
    else
      :ok
    end
  end

  @doc """
  Does the caster's own state refuse `request` (`check_caster_state/3`: a state it must or must not
  be in, a crowd control that blocks the spell, such as AbilityRestriction)? Such a cast starts
  nothing, so nothing it does before it starts, such as taking its caster off a mount, happens.
  """
  @spec refused_by_state?(map(), map()) :: boolean()
  def refused_by_state?(request, unit) do
    case fetch_spell4(request, Map.get(request, :tier, 1)) do
      {:ok, spell4} -> check_caster_state(spell4, request, unit) != :ok
      _ -> false
    end
  end

  # Some bot ranks have different table prerequisites or none in older exports.
  # Apply the same roster limit as spawning without replacing those prerequisites.
  defp check_bot_limit(spell4, request, unit) do
    if user_initiated?(request) and Pets.bot_summon_blocked?(unit, spell4.id),
      do: {:prerequisite, @cast_result_prereq_caster_cast},
      else: :ok
  end

  # Build 16042 maps Spell4.propertyFlags bit 0x4 to the flag read by the
  # vital failure path (0x1403b1d20). Then the caster prerequisite can waive
  # a vital requirement, rather than being an additional requirement.
  defp vital_prerequisite_override?(casting),
    do: Bitwise.band(Map.get(casting, :propertyFlags) || 0, 0x4) != 0

  defp check_cast_vitals(requirements, casting, vital_override?, request, unit, world) do
    # Fresh casting rows for spells with vital requirements include the caster
    # prerequisite key even when zero. Old exports cannot supply the waiver.
    # Keep legacy vital checks for scripted and proc casts.
    mode =
      if user_initiated?(request) and Map.has_key?(casting, :prerequisiteIdCasterCast),
        do: :all,
        else: :legacy

    case Vital.check_requirements(unit, requirements, mode) do
      :ok ->
        :ok

      {:error, _vital} = error ->
        id = Map.get(casting, :prerequisiteIdCasterCast)

        if vital_override? and user_initiated?(request) and Prerequisite.handled?(id) and
             caster_waiver_met?(id, request, unit, world),
           do: :ok,
           else: error
    end
  end

  defp caster_waiver_met?(id, request, unit, world) do
    if Prerequisite.caster_only?(id),
      do: Prerequisite.met?(id, unit),
      else: Prerequisite.met?(id, unit, cast_prerequisite_target(request, unit, world))
  end

  # Each readiness prerequisite is shared by all nine ranks of its ability.
  # Keep the previous cast admission when the readiness source is disabled.
  @glance_readiness_prerequisites [20_897, 29_798]
  # A condition on the target the server does not check: the Aurin Frost Melter (28356, Thawing Out the
  # Wildlife 5061) wants its animal under Deep Freeze 28262. The client asks it and the create packet
  # answers (`BezgelorProtocol.StandingSpells` puts the aura on every spawn); the server still does not
  # ask it, so it can never say no.
  @unavailable_target_prerequisites [7_900]
  # The Spell4TargetMechanics target types whose primary target is the caster, whatever unit is selected (the
  # client picks it before it asks the target's condition: 0x14055bdc0, called from its cast check 0x14039a040).
  # 1, 3, 5 and 8 take the selected unit, 4 is a point on the ground.
  @target_types_on_caster [0, 2, 6, 7]

  defp readiness_unavailable?(id) when id in @glance_readiness_prerequisites,
    do: not innate_passives_enabled?()

  defp readiness_unavailable?(23_773), do: not innate_passives_enabled?()
  defp readiness_unavailable?(_id), do: false

  defp innate_passives_enabled?,
    do: !!Application.get_env(:bezgelor_world, :innate_passives, true)

  # A player's own press of a spell the client has for certain units only (`CastGroups`) is refused at any other unit, as
  # the client refuses it. A press that names no unit or its caster, a cast another spell starts, and the use of a unit
  # ask nothing.
  defp check_cast_group(spell4, request, %{type: :player} = unit, world) do
    # (the list first: a look at the target builds its whole unit)
    with true <- CastGroups.listed?(spell4.id),
         true <- user_initiated?(request) and Map.get(request, :parent_spell4_id, 0) in [0, nil],
         false <- activation?(request),
         %{guid: guid} = target when guid != unit.guid <- cast_prerequisite_target(request, unit, world) do
      cond do
        not CastGroups.allows?(spell4.id, creature_id(target)) -> {:prerequisite, @cast_result_spell_prerequisites}
        spent_friend?(spell4, target) -> {:prerequisite, @cast_result_prereq_target_cast}
        true -> :ok
      end
    else
      _ -> :ok
    end
  end

  defp check_cast_group(_spell4, _request, _unit, _world), do: :ok

  # A bush whose ambusher has just sprung: the client says "Prerequisites not met" there in a retail recording
  # (https://www.youtube.com/watch?v=xfD0It6ROes&t=109), Spell4CastResult 281's text ("Spell prerequisites not met" is 17's).
  defp spent_friend?(spell4, target), do: destroys_friend?(spell4.id) and match?(%{untargetable?: true}, target)

  defp creature_id(%{type: :player}), do: nil
  defp creature_id(unit), do: Map.get(unit, :creature_id)

  # The caster's prerequisite of a spell whose refusal must reach the player even where the extracted Spell4Casting
  # is older than the column (`prerequisiteIdCasterCast`): the client's own number, from Spell4.
  # The rocket launcher of Coming Down Hard (44248): a Watchtower within 25 m (18125).
  @client_caster_prerequisites %{44_248 => 18_125}

  defp caster_cast_prerequisite(casting, spell4_id) do
    case casting do
      %{prerequisiteIdCasterCast: id} -> id
      _ -> Map.get(@client_caster_prerequisites, spell4_id)
    end
  end

  # Check player presses before queueing or changing cast state, not the server's
  # triggered casts. As with effect target gates, leave undecoded conditions alone.
  defp check_cast_prerequisites(spell4, casting, vital_override?, request, unit, world) do
    if user_initiated?(request) and disguise_missing?(spell4, unit) do
      {:prerequisite, @cast_result_prereq_caster_cast}
    else
      check_row_prerequisites(spell4, casting, vital_override?, request, unit, world)
    end
  end

  # A spell whose own caster persistence row (Spell4Aura) asks for another spell's effect on its caster (type 102) is
  # not started without it. The client has one, Detonate Detonator Projection (32900, prerequisite 13624: the look
  # Clone gives, effect 62167), whose tooltip says "Must be disguised as a Blackheart Detonator.".
  @caster_effect_persistence [13_624]
  defp disguise_missing?(spell4, unit) do
    id = spell4.id |> Store.get_spell4_aura() |> Map.get(:prerequisiteIdCasterPersistence, 0)
    id in @caster_effect_persistence and not Prerequisite.met?(id, unit)
  end

  defp check_row_prerequisites(spell4, casting, vital_override?, request, unit, world) do
    if user_initiated?(request) do
      caster_id = caster_cast_prerequisite(casting, spell4.id)
      target_id = Map.get(casting, :prerequisiteIdTargetCast)
      check_caster? =
        not vital_override? and not readiness_unavailable?(caster_id) and
          Prerequisite.handled?(caster_id)

      check_target? =
        target_id not in @unavailable_target_prerequisites and Prerequisite.handled?(target_id)

      if check_caster? or check_target? do
        unit = Pets.cast_prerequisite_unit(unit, caster_id, spell4.id)

        # A self-targeted spell can carry a different unit selected in the client.
        target =
          cond do
            Store.spell4_target_type(spell4) in @target_types_on_caster -> unit
            not check_target? and Prerequisite.caster_only?(caster_id) -> nil
            true -> cast_prerequisite_target(request, unit, world)
          end

        cond do
          check_caster? and not Prerequisite.met?(caster_id, unit, target) ->
            {:prerequisite, @cast_result_prereq_caster_cast}

          check_target? and
              not cast_target_prerequisite_met?(target_id, spell4, request, target, unit, world) ->
            {:prerequisite, @cast_result_prereq_target_cast}

          true ->
            :ok
        end
      else
        :ok
      end
    else
      :ok
    end
  end

  # A creature's cast is asked the same condition on its target only when it is about a jump (type 86), of each unit it
  # hits, at each execution: Mondo's Monstrosity's Earthquake pulse 77247 has it there, not on its rows, and is aimed at
  # its target with no telegraph and no AoE constraints. Creature spells with another condition there land as they did.
  defp without_jumpers(targets, _spell4, %{type: :player}), do: targets

  defp without_jumpers(targets, spell4, unit) do
    id = Map.get(Store.get_spell4_casting(spell4.id), :prerequisiteIdTargetCast)

    if Prerequisite.asks_jump?(id) and Prerequisite.handled?(id),
      do: Enum.filter(targets, &(&1.unit.guid == unit.guid or Prerequisite.met?(id, &1.unit, unit))),
      else: targets
  end

  # CCState (Unit.CodeEnumCCState) -> the CastResult the client has for a caster
  # in that state.
  @cc_caster_results %{
    # Stun, Sleep, Root, Disarm, Silence, Polymorph, Fear, Hold, Knockdown
    0 => 73,
    1 => 75,
    2 => 77,
    3 => 79,
    4 => 81,
    5 => 200,
    6 => 85,
    7 => 204,
    8 => 158,
    # Vulnerability, VulnerabilityWithAct, Disorient, Disable, Taunt, Detaunt
    9 => 159,
    10 => 159,
    11 => 208,
    12 => 212,
    13 => 216,
    14 => 220,
    # Blind, Knockback, Pushback, Pull, PositionSwitch, Tether, Snare
    15 => 224,
    16 => 228,
    17 => 232,
    18 => 236,
    19 => 240,
    20 => 244,
    21 => 248,
    # Interrupt, Daze, Subdue, Grounded, DisableCinematic, AbilityRestriction
    22 => 260,
    23 => 266,
    24 => 271,
    25 => 292,
    26 => 297,
    27 => 302
  }

  defp check_cc_conditions(id, unit) when is_integer(id) and id > 0 do
    with {:ok, row} <- Store.get_spell4_cc_conditions(id),
         mask when is_integer(mask) and mask > 0 <- Map.get(row, :ccStateMask, 0),
         [state | _] <- blocking_states(mask, Map.get(unit, :cc_states) || []) do
      {:caster_state, Map.get(@cc_caster_results, state, @cast_result_spell_cancelled)}
    else
      _ -> :ok
    end
  end

  defp check_cc_conditions(_id, _unit), do: :ok

  defp blocking_states(mask, held) do
    held |> Enum.filter(&(&1 < 32 and Bitwise.band(mask, Bitwise.bsl(1, &1)) != 0)) |> Enum.sort()
  end

  # {bit, unit field, CastResult when it must not hold, when it must}
  @caster_conditions [
    {0x01, :dead?, 57, 58},
    {0x02, :in_combat?, 59, 60},
    {0x10, :stealthed?, 65, 66},
    {0x400, :combat_sprinting?, 314, 313}
  ]

  defp check_conditions(id, unit) when is_integer(id) and id > 0 do
    case Store.get_spell4_conditions(id) do
      {:ok, row} ->
        mask = Map.get(row, :conditionMask, 0) || 0
        value = Map.get(row, :conditionValue, 0) || 0

        Enum.find_value(@caster_conditions, :ok, fn {bit, field, must_not, must} ->
          held = caster_condition(unit, field)
          wanted = Bitwise.band(value, bit) != 0

          cond do
            Bitwise.band(mask, bit) == 0 -> nil
            held == wanted -> nil
            held -> {:caster_state, must_not}
            true -> {:caster_state, must}
          end
        end)

      :error ->
        :ok
    end
  end

  defp check_conditions(_id, _unit), do: :ok

  defp caster_condition(unit, :dead?), do: Map.get(unit, :alive?, true) == false
  defp caster_condition(unit, field), do: Map.get(unit, field) == true

  defp cast_prerequisite_target(%{target_id: guid}, %{guid: guid} = unit, _world), do: unit

  defp cast_prerequisite_target(%{target_id: guid}, _unit, %{unit: lookup})
       when is_integer(guid) and guid > 0 and is_function(lookup, 1),
       do: lookup.(guid)

  defp cast_prerequisite_target(_request, _unit, _world), do: nil

  # Self-or-ally spells apply their target effects to the caster if the
  # selected unit cannot receive them. A vanished explicit target is still
  # TargetUnknown at execution, not a self-cast.
  defp cast_target_prerequisite_met?(id, spell4, request, target, unit, world) do
    target =
      cond do
        not self_or_ally?(spell4) ->
          target

        is_nil(target) ->
          if Map.get(request, :target_id) in [0, nil], do: unit

        SupportEffects.healable?(target, unit) and
            primary_reach(spell4, unit, target, world) == :ok ->
          target

        true ->
          unit
      end

    not is_map(target) or Prerequisite.met?(id, target, unit)
  end

  # A player-started cast of an ability with charges uses one.
  defp use_charge(caster, spell4, request, unit, now) do
    if user_initiated?(request) do
      {charges, actions} = Charges.use(caster.charges, spell4, now, cooldown_reduction(unit))
      {%{caster | charges: charges}, actions}
    else
      {caster, []}
    end
  end

  # A global cooldown block reports its channel (the cast is queued on it).
  # Unlike NexusForever, casts proxied by another spell aren't blocked: the
  # global cooldown belongs to the cast the player started. What a default attack
  # casts was held up with the attack itself (`check_default_attack/4`).
  defp check_global_cooldown(caster, spell4, request, now) do
    channel = blocking_channel(spell4)

    cond do
      not user_initiated?(request) or ignores_global_cooldown?(request) or channel == nil ->
        :ok

      class_default_attack?(spell4.id) ->
        check_default_attack(caster, spell4, channel, now)

      active?(Map.get(caster.global_cooldowns, channel), now) or
          (channel == @gcd_abilities and attack_under_way?(caster) and
             not Map.get(request, :refuse_on_global_cooldown, false)) ->
        {:error, @cast_result_spell_global_cooldown, channel}

      true ->
        :ok
    end
  end

  # Keys and clicks have one global cooldown in the client. Its check (0x1403b14c0) refuses a spell of enum 0 or 2
  # while any global cooldown runs; a class's default attack is enum 2, and the click (0x140397850) sends nothing
  # when refused. Only the last moments let both through as Queued (0x13D), so the server holds them until the
  # end. The attack itself starts none (0x14046afc0 returns for an enum above 1), whatever time its row names (Sword
  # Strike's 1000 ms); the builder or the hit it casts, enum 0, does with its ServerSpellStart (0x1405a51a0). So the
  # builder's cooldown is the pace of a held button: Relentless Strikes' 750 ms, 565 from Tier 4 on.
  #
  # The attack also waits for the cast bar of the builder it would cast again: Telekinetic Strike's bar is 1250 ms and
  # its global cooldown 1000, and the client lets a click through during a cast (propertyFlags 0x1,
  # `CastMethod.cast_while_casting?/1`). The bar of a builder that is an instant press with a channel behind it (Flak
  # Cannon) is that channel's: a click ends no channel (`end_channels/5`), so one after the press's 1250 ms started a
  # second beside the 2.5 s one still pulsing.
  #
  # A swing that casts nothing (no builder on the action set and nobody to hit) starts no cooldown either, and the
  # client resends it every 380 ms: the next one waits as long as after the hit it would have cast (designed). It
  # holds up nothing but the default attack, and with a builder on the action set there is none.
  defp check_default_attack(caster, spell4, channel, now) do
    shared =
      [
        Map.get(caster.global_cooldowns, @gcd_abilities),
        Map.get(caster.global_cooldowns, :empty_swing) | builder_bars(caster, spell4)
      ]
      |> Enum.filter(&active?(&1, now))

    cond do
      shared != [] -> {:attack_waits, channel, Enum.max(shared)}
      attack_under_way?(caster) or key_press_waits?(caster) -> {:attack_waits, channel, now}
      true -> :ok
    end
  end

  # The global cooldown of the hit a default attack casts with no builder: its Proxy (or ProxyRandomExclusive) row that
  # names a Spell4, not a Spell4Base.
  defp empty_swing_ms(attack) do
    hits =
      for %{effectType: type, dataBits00: id} = row <- Store.get_spell4_effects(attack.id),
          type in [@effect_proxy, @effect_proxy_random_exclusive],
          (Map.get(row, :dataBits08) || 0) != 1,
          {:ok, hit} <- [Store.get(:spells, id)],
          do: Store.get_spell_cooldown_time(hit.global_cooldown_id) || 0

    Enum.max(hits, fn -> 0 end)
  end

  # When the bars of the pending casts of `attack`'s builders end, or of the channels these set off
  # (`proxied_channel_of?/2`), from their keys or from an attack. The builders
  # are the abilities its Proxy rows name by Spell4Base (dataBits08 1).
  defp builder_bars(%{pending: pending}, attack) when map_size(pending) > 0 do
    bases =
      for %{effectType: @effect_proxy, dataBits08: 1, dataBits00: base} <-
            Store.get_spell4_effects(attack.id),
          do: base

    for {_id, cast} <- pending,
        Map.get(cast.spell4, :base_spell_id) in bases or
          Enum.any?(bases, &proxied_channel_of?(cast, &1)),
        do: Map.get(cast, :started_at, 0) + CastMethod.duration(cast.spell4)
  end

  defp builder_bars(_caster, _attack), do: []

  # A default attack that has not executed yet: its builder, and with it the global cooldown, is about to
  # start. A press handled before that (two packets in one read) waits for it.
  defp attack_under_way?(caster),
    do: Enum.any?(caster.pending, fn {_id, cast} -> Map.get(cast, :launches_attack, false) end)

  # A cast the player pressed starts a global cooldown, and so does what their default attack casts.
  defp starts_global_cooldown?(request) do
    (user_initiated?(request) or Map.get(request, :launched_by_attack, false)) and
      not ignores_global_cooldown?(request)
  end

  # GlobalCooldownEnum ("this isn't entirely correct, research
  # GlobalCooldownEnum", NexusForever, which only applies enum 0). Read from
  # the tables: 0 is the abilities' shared global cooldown; 2 is a channel of
  # its own, used by every class's auto-attack (spell4IdAttackPrimary00, e.g.
  # Sword Strike 55543 with a 1000 ms "global" cooldown: the unarmed punch
  # it replaces is literally "Punch - 1 Sec GCD", enum 0) and by quest items
  # and portals. A class's auto-attack starts no cooldown on it (`launches_attack?/2`):
  # the client resends it about every 380 ms while the button is held, it waits for the
  # abilities' global cooldown, and what it casts starts that one
  # (`check_default_attack/4`). Enums 1 and 3 aren't blocked (NexusForever).
  #
  # Enum 3 starts no global cooldown either, whatever its globalCooldownId: a spell of enum 3
  # neither waits for the abilities' global cooldown nor holds the next ability up. The client
  # does the same: the routine that starts its global cooldown for a cast (0x14046afc0) returns
  # at once for an enum above 1 (`cmp dword [info+0x24], 1; ja`), and only then reads the
  # globalCooldownId (info+0x28, from the Spell4 row's +0x15c and +0x128, 0x140568805). So
  # enums 0 and 1 start one and 2 and 3 do not. (NexusForever starts it for every enum and
  # checks it for enum 0 only, Spell.cs Cast and CheckCast.) Enum 3 is on every class innate
  # ability's activate spell (the Warrior's Stance: Onslaught 46867, SpellCoolDown 109 =
  # 1500 ms) and on 34 abilities the classes learn (SpellLevel), 32 of them with a row of
  # 250 to 1500 ms (Kick, Grapple, Power Link, Crush, Urgency, Preparation and the like).
  # Started on the abilities' channel, Onslaught's 1500 ms held up the abilities it had just
  # refreshed. Proxied casts are not user-initiated and start none whatever
  # their enum, except what a default attack casts (`starts_global_cooldown?/1`).
  # Enum 1 (Bum Rush, Breaching Strikes, Spatial Shift) starts the abilities' channel, as in
  # the client. (`@gcd_abilities`, `@gcd_own` and `@gcd_none`, above the struct.)
  defp blocking_channel(%{global_cooldown_enum: @gcd_own}), do: @gcd_own
  defp blocking_channel(%{global_cooldown_enum: @gcd_abilities}), do: @gcd_abilities
  defp blocking_channel(_spell4), do: nil

  # The channel a cast's global cooldown starts on, or nil for none.
  defp starting_channel(%{global_cooldown_enum: @gcd_own}), do: @gcd_own
  defp starting_channel(%{global_cooldown_enum: @gcd_none}), do: nil
  defp starting_channel(_spell4), do: @gcd_abilities

  # A player's press of another ability ends the channel they are running (report 995; designed,
  # docs/design/designed-values.md): the channel is interrupted as by ClientSpellStopCast when
  # the new cast starts, so a refused press, or one still waiting behind a global cooldown,
  # leaves it. Only Channeled spells: a ChanneledField is a placed field the player does not
  # stand channeling (Voidspring, Restraint). Not for casts the player did not press (proxies,
  # procs), a held key's repeat, item uses, activations, the casts with a global cooldown of
  # their own (the default attack, which the client resends while the button is held), or a spell
  # the client lets be cast while another cast runs (`CastMethod.cast_while_casting?/1`,
  # propertyFlags 0x10 or 0x1: Atomize leaves Discharge pulsing, report 1992).
  #
  # Preparation ends on whatever the player casts, those exceptions included
  # (`DesignedLinks.any_cast_ends?/1`), and on a dash, which is no ability press but carries
  # `check_caster_state` (`Zone.Instance`'s `run_mobility/3`; sprinting does not).
  defp end_channels(caster, spell4, request, unit, now) do
    player? = Map.get(unit, :type) != :creature
    pressed? = player? and user_initiated?(request)
    dash? = player? and Map.get(request, :check_caster_state, false)

    ends? =
      pressed? and not activation?(request) and
        is_nil(Map.get(request, :item_use)) and Map.get(request, :held_resend) != true and
        Map.get(spell4, :global_cooldown_enum) != @gcd_own and
        not CastMethod.cast_while_casting?(spell4)

    if pressed? or dash? do
      {caster, actions, stopped} =
        interrupt_matching(
          caster,
          &(CastMethod.of(&1) == CastMethod.channeled() and
              (ends? or DesignedLinks.any_cast_ends?(&1))),
          @cast_result_spell_cancelled,
          Map.get(unit, :guid)
        )

      {caster, buffs} = early_end_buffs(caster, stopped, unit, now)
      {caster, actions ++ buffs}
    else
      {caster, []}
    end
  end

  # The buffs of channels the player ended before their time (`DesignedLinks.on_early_end/1`).
  # Crowd control and death end casts through `interrupt/4` and give none.
  # The first pulse starts the cooldown, and it is a message the zone sends itself: a second press
  # that came with the first is handled before it. Such an end starts the cooldown here, or the buff
  # would be free.
  defp early_end_buffs(caster, stopped, unit, now) do
    for {_id, %{spell4: spell4} = cast} <- stopped,
        id <- DesignedLinks.on_early_end(spell4),
        reduce: {caster, []} do
      {caster, actions} ->
        {caster, cooldown} =
          if Map.get(cast, :went, false),
            do: {caster, []},
            else: start_cooldown(caster, spell4, now, unit, cast, :before_go)

        request = %{
          spell4_id: id,
          user_initiated: false,
          parent_spell4_id: spell4.id,
          root_spell4_id: root_spell4_id(cast, spell4)
        }

        {caster, more} = cast(caster, request, unit, now)
        {caster, actions ++ cooldown ++ more}
    end
  end

  # Is the cast a class's default attack, which casts its builder or a hit?
  defp launches_attack?(spell4, request) do
    user_initiated?(request) and Map.get(spell4, :global_cooldown_enum) == @gcd_own and
      class_default_attack?(spell4.id)
  end

  @class_attack_fields [
    :spell4IdAttackPrimary00,
    :spell4IdAttackPrimary01,
    :spell4IdAttackUnarmed00,
    :spell4IdAttackUnarmed01
  ]

  defp class_default_attack?(spell4_id) when spell4_id in [0, nil], do: false

  defp class_default_attack?(spell4_id) do
    Enum.any?(Store.list(:classes), fn class ->
      Enum.any?(@class_attack_fields, &(Map.get(class, &1) == spell4_id))
    end)
  end

  defp start(caster, spell4, request, unit, now, cast_id) do
    spell4 = spell4 |> with_activate_cast_time(request) |> with_activate_range(request)

    # A class's default attack starts none of its own, only what it casts does (`check_default_attack/4`).
    launches_attack? = launches_attack?(spell4, request)

    global_cooldown =
      case starts_global_cooldown?(request) and not launches_attack? and
             Store.get_spell_cooldown_time(spell4.global_cooldown_id) do
        ms when is_integer(ms) and ms > 0 -> ms
        _ -> 0
      end

    # (a buff that came with the player through a change of world was won when it was cast)
    carried? = is_map(Map.get(request, :carried_rows))
    csi? = CastMethod.of(spell4) == @client_side_interaction and not carried?

    # A player's cast goes off (ServerSpellGo, on which the client plays the swing's weapon
    # trail and sound) without waiting for the effect delay; its effects still land when they
    # did when the Go waited (`go_shift`, `go_timing/3`). A creature's cast still waits, and so
    # does a spell the player's press did not start itself (`early_go?/2`).
    # (A cast for its visuals alone with a time, `visual_ms:`, runs no row to wait for.)
    held = if Map.get(request, :visual_ms), do: 0, else: effect_delay(spell4)

    early =
      if early_go?(unit, request) and not csi? and early_go_spell?(spell4), do: held, else: 0

    # Restore the surviving rows once without replaying the original delay, channel or phases.
    schedule =
      if carried?,
        do: %{kind: :single, steps: [%{at: 0, phase: -1}]},
        else: CastMethod.schedule(spell4, spell4.cast_time + held - early)

    go_shift = if schedule.kind == :single, do: early, else: 0

    # (before the positions of the start, which name a ground cast's field unit)
    ground = ground_position(spell4, request, unit)
    {request, field, own_field?} = field_unit(spell4, request, ground, unit)

    # NexusForever Spell.Cast: a non-player caster's telegraphs are placed when
    # the cast starts ("non-player entities will be stood still to cast") and
    # shown with ServerSpellStart, so players see where a boss ability will land
    # and can leave it; execution hits whoever is inside them then. Players'
    # telegraphs are placed at execution.
    # A moving hazard can resolve contact in its script. Jolt's offset rows
    # describe the whole ring, whereas each wisp already stands on that ring.
    direct = Map.get(unit, :type) == :creature and Map.get(request, :direct, false)

    start_telegraphs =
      if Map.get(unit, :type) == :creature and not direct,
        do:
          spell4
          |> telegraphs(
            drawing_unit(unit, request),
            Map.get(request, :target_position) || point_of(request),
            locked_aim_yaw(spell4, unit, request)
          )
          |> keep_drawn(Map.get(request, :drawn_telegraphs)),
        else: []

    # Where the start says its caster and its target are (InitialPositions).
    start_positions = start_initial_positions(unit, spell4, request, start_telegraphs)

    probe_field? = probe_field?(spell4, request, unit)
    laid? = probe_field? or laid_field?(spell4, request, unit)

    # A laid field's telegraphs are placed now, where its caster stands and faces before it moves, and so are those of a
    # device set down (`set_down?/3`).
    placed_telegraphs =
      if laid? or set_down?(spell4, request, unit),
        do: telegraphs(spell4, drawing_unit(unit, request), ground),
        else: start_telegraphs

    # What the start names in its TelegraphPositions: also the field a player's channel stands in
    # (`standing_field/3`), which nothing places again.
    shown_telegraphs =
      if start_telegraphs == [] and schedule.kind == :channel and Map.get(unit, :type) == :player,
        do: standing_field(spell4, placed_unit(unit, request), ground || Map.get(request, :target_position)),
        else: start_telegraphs

    lethal_crit_group = lethal_crit_group(request, unit, now)

    # The armed Stalker default attack (55198) preserves stealth on its launcher. What it casts is
    # asked as a press is, so a click breaks stealth as the key does. Do not mark the proxy's wire
    # cast as a user press.
    check_stealth = user_initiated?(request) or Map.get(request, :launched_by_attack, false)

    cast = %{
      spell4: spell4,
      client_cast_id: Map.get(request, :client_cast_id, 0),
      target_id: Map.get(request, :target_id, 0),
      # A player's cast the server makes at another unit (`aimed_at/2`): that unit, and where it
      # stood when the cast was made (`with_target_position/3`).
      aimed_at: aimed_at(unit, request),
      target_position: Map.get(request, :target_position),
      # The point a ground-targeted cast is aimed at (`ground_position/3`), or nil.
      ground_position: ground,
      # Its invisible unit at the point (Spell.FieldUnit), and whether this cast placed it.
      field_unit: field,
      owns_field_unit: own_field?,
      # Cast at the field unit an empty-point shot placed (`empty_point_proxies/6`).
      empty_point: Map.get(request, :places_field_unit, false) == true,
      root_spell4_id: Map.get(request, :root_spell4_id, 0),
      # The spell that cast this one (`launcher/2`), 0 for a press.
      parent_spell4_id: Map.get(request, :parent_spell4_id, 0),
      # false: set off by the server (a proxy, a periodic, a script), not pressed by the player.
      user_initiated: user_initiated?(request),
      # true: a DelayDeath cast it on the player it kept alive (`Zone.Instance`): `rescue_heal/3`.
      death_save: Map.get(request, :death_save, false),
      # The passives its press puts on that end with its channel (`channel_passives_gone/2`).
      caster_guid: unit.guid,
      channel_passives: channel_passives(spell4, request, unit),
      # The spell the press named when this cast is its class-mechanic alternate (`with_pressed/3`).
      pressed_spell4_id: Map.get(request, :pressed_spell4_id),
      # (what Field Probes' fields cast at their ticks is a periodic's, as when an aura on each unit cast it)
      periodic_origin: probe_field? or Map.get(request, :periodic_origin, false),
      lethal_crit_group: lethal_crit_group,
      opener: opener(request, unit, spell4, check_stealth),
      ability_cooldown?: ability_cooldown?(request),
      # SpellParameters.TaxiNode (Rapid Transport), for the RapidTransport effect.
      taxi_node: Map.get(request, :taxi_node),
      # (a cast for its visuals alone, `visual_only: true`: a staged scene's; no effect row runs)
      visual_only: Map.get(request, :visual_only, false),
      # (and over with its Go, `ends_at_go: true`: none of its rows runs, so nothing of them holds its Finish)
      ends_at_go: Map.get(request, :ends_at_go, false),
      # (and its target listed in the Go, `visual_target: true`: `visual_target/2`)
      visual_target: Map.get(request, :visual_target, false),
      visual_ms: Map.get(request, :visual_ms),
      started_at: now,
      # Its caster has not moved since it began, for the spells that ask (Spell.StandingStill).
      standing_still: StandingStill.start(spell4, unit),
      # How much earlier than the effect delay a player's Go went out (`start/6`): what the
      # effects, the proxies and the Finish add back.
      go_shift: go_shift,
      # Executions (CastMethod.schedule/2) and the innate costs each pays.
      kind: schedule.kind,
      steps: schedule.steps,
      step: 0,
      # When it looks who stands in its red, and who did (`look_at_red/6`); nil for most.
      reds: reds(spell4, unit, placed_telegraphs),
      costs: if(carried?, do: [], else: cast_costs(spell4, unit)),
      direct: direct,
      telegraphs: if(placed_telegraphs == [] and not direct, do: nil, else: placed_telegraphs),
      # A creature's: the InitialPositions its start names, for its Gos (`go_initial_positions/5`).
      start_positions: if(Map.get(unit, :type) == :creature, do: start_positions),
      pre_move_origin: Map.get(request, :pre_move_origin),
      # Where its caster stood and faced as it began: its field position (`field_rows_at_origin/5`).
      field_origin: field_origin(placed_unit(unit, request)),
      # ClientSideInteraction casts (castMethod 5): waiting for the client's answer
      # until `csi_deadline` (the client's start answer moves it).
      csi: if(csi?, do: :waiting),
      csi_deadline: if(csi?, do: now + @csi_open_limit_ms),
      # The unit a ClientActivateUnitCast named: the activation counts when this cast succeeds.
      activate_unit: Map.get(request, :activate_unit),
      # (and it does not count at all: `ClientSideInteractions.refusal?/2`)
      activate_refused: Map.get(request, :activate_refused, false),
      # The cast that started the chain of casts this one proxies from (one credit per unit per chain).
      activate_root: Map.get(request, :activate_root),
      # The attack this cast is part of, when another cast proxied it (`attack/4`).
      attack: Map.get(request, :attack),
      # An item use (BezgelorWorld.ItemUse): the item is used up when the cast executes.
      item_use: Map.get(request, :item_use),
      # The single cast that proxied this one (its ServerSpellFinish waits for this cast).
      parent_cast_id: Map.get(request, :parent_cast_id),
      # The unit the cast comes from when that is not the caster (`%{guid, position}`): the trap
      # that set it off (Zone.Traps). A Tether it lands is anchored there (Spell.Tether).
      origin_unit: Map.get(request, :origin_unit),
      # An unscripted creature's ability (Zone.CreatureAbilityRotation): a Tether it lands that names
      # an anchor unit has that unit placed by the zone and is anchored on it (Zone.TetherAnchors).
      place_tether_anchor: Map.get(request, :place_tether_anchor, false),
      # A creature's own ability (`Zone.CreatureCombat`) or a script's cast (`Zone.ScriptHooks`): the field it lays is left
      # by stepping out of it (`stand_field/10`).
      own_ability: Map.get(request, :own_ability, false),
      # Cast at its own caster: the telegraphs of its target lie at the caster (`GroundField.field?/2`).
      at_self: Map.get(request, :target_id) == Map.get(unit, :guid),
      # Where a Subdue it lands drops the player's weapon (`{x, y, z}`), when the cast says
      # (a script's); else the zone places it (Zone.SubdueHooks).
      subdue_at: Map.get(request, :subdue_at),
      # Units its telegraphs do not take (a script's: Gromka's Flame Waves spare a player they burned less than a
      # tick ago, so each wave burns each player at most once a tick however often it looks).
      spared: Map.get(request, :spared, []),
      # The Creature2 ids its telegraphs take, no other unit (a script's: a Hot Drop pod strikes the breach's creatures
      # alone, whoever stands in its circle when it lands). nil: everyone. Its proxies are not told.
      strikes: Map.get(request, :strikes),
      # Spell4 ids its Proxy rows do not cast (a script's, which casts them itself: `skip_proxies`).
      skip_proxies: Map.get(request, :skip_proxies, []),
      # true: an Aura-method cast stays open (no ServerSpellFinish) for its spell's duration even when no unit holds
      # its aura, so the client keeps drawing its telegraphs (a script's, passed on to its proxies: Icebox Mk. 2's
      # Frost Blast Aura 76576, whose frost the script deals and which takes nobody itself; `schedule_finish/6`).
      keep_aura_open: Map.get(request, :keep_aura_open, false),
      # Its Finish no sooner than this many ms after its last execution (a script's, which knows when what it draws is
      # over: Wrathbone's Magma Rock landing 77000, whose circle stays until the rock lands after its last phase).
      hold_finish_ms: Map.get(request, :hold_finish_ms),
      # Its Finish this many ms after its last execution, also when its rows would hold it longer (a script's, which casts
      # the spell of a late Proxy row itself: a pressure valve's burst in Rage Logic, 36182, 7 s of flames and not 14).
      finish_ms: Map.get(request, :finish_ms),
      # false: its Go plays no target visuals on the units it lands on (a script's marker cast at a player,
      # `target_infos/5`).
      target_visuals: Map.get(request, :target_visuals, true),
      # false: its Start and Go name no TelegraphPositions, so the client draws none of the rows it places only
      # there (telegraphDamageFlags 0x4000); the telegraphs still select its targets (a script's: a Bomb-O-Tron's
      # Explosion, which players run towards, not away from).
      draw_telegraphs: Map.get(request, :draw_telegraphs, true),
      # Its telegraphs measure only the ground they cover, not height (a script's: a Flame Wave, an unit that does
      # not follow the floor, burns whoever its script found on the ground under it, dips included).
      flat: Map.get(request, :flat, false),
      # Its last execution runs again every `repeat_ms` until the cast is dropped, in place of its
      # ServerSpellFinish (a script's: a still Fire Totem holds its Flamethrower, an endless spell whose damage
      # ticks every 0.5 s, on as one cast; cast again each tick, the client drew its cone afresh each time).
      repeat_ms: Map.get(request, :repeat_ms),
      # A point of a ProxyLinearAE line (`%{position, yaw}`): the cast's telegraphs are placed
      # there, facing along the line (`placed_unit/2`).
      proxy_point: Map.get(request, :proxy_point),
      # true: a repeat of the held cast that strikes nobody sends no ServerSpellGo (`go_packet/3`).
      quiet_repeats: Map.get(request, :quiet_repeats, false),
      # It follows its target: the caster does not hold its facing and its telegraphs are placed again at execution,
      # toward where the target then stands (a script's: Wrathbone's Flame Breath on the tank).
      track: Map.get(request, :track, false),
      # Its target-placed telegraphs (targetTypeFlags 0x2) go where its target stands at each execution, as the client
      # draws them on the moving target (a script's: the Ruins of Kel Voreth's Phase Blast on a beam that follows a
      # player; placed once at the cast's start, its later pulses struck the beam's first spot).
      follow_target: Map.get(request, :follow_target, false),
      # Only units within this many metres of its telegraphs' height (`within_height?/3`), or nil for any.
      max_height: Map.get(request, :max_height),
      # Its telegraphs are placed again at each execution from the caster's facing then (a script's: it turns the
      # caster between executions, `execute_step/6`).
      turning: Map.get(request, :turning, false),
      # (a script's: the foes within this radius of the caster are its "telegraph" targets when it has no telegraph)
      around: Map.get(request, :around),
      # (with `around`: only players, and no creature near is built to find them: Wrathbone's two hundred bombs each
      # going off at the room's players)
      around_players: Map.get(request, :around_players, false),
      # (a script's: every player in the instance, wherever they stand, is a "telegraph" target when it has no
      # telegraph; nothing near is looked for: Inevitable Destruction's bombs and Flamelings)
      all_players: Map.get(request, :all_players, false),
      # Each of its hit areas takes the units inside it, also areas of identical geometry (a script's: Smashy's two
      # circles hit twice), `select_targets/5`.
      every_area: Map.get(request, :every_area, false),
      # A field: its telegraphs strike whoever stands in them at each tick, for the spell's duration (`field_step/2`).
      field: laid? or Map.get(request, :field, false) == true,
      # A field a player's ability left behind (`laid_field?/3`) or Field Probes laid (`probe_field?/3`).
      laid_field: laid?,
      # (the Medic's Fusion Probe, which flies off from there: Spell.FusionProbe)
      flying_field: laid? and FusionProbe.launch?(spell4),
      # The stacks its lasting effects land with, when the Proxy row that cast it says (`proxied_spell/1`).
      aura_stacks: Map.get(request, :aura_stacks, 1),
      # A buff that came with the player through a change of world: the rows it has left (`Spell.CarriedBuffs`).
      carried_rows: Map.get(request, :carried_rows),
      carried_stacks: Map.get(request, :carried_stacks, 1),
      carried_ends: Map.get(request, :carried_ends),
      carried_ticks: Map.get(request, :carried_ticks),
      restore_cooldown_auras: Map.get(request, :restore_cooldown_auras, %{}),
      # Set off by an execution that struck a hostile unit: its caster is in combat (`strikes?/5`).
      engaged: Map.get(request, :engaged, false),
      # A default attack: what it casts starts the abilities' global cooldown (`starts_global_cooldown?/1`).
      launches_attack: launches_attack?
    }

    # One tick of an aura its unit always carries (`aura_tick?/1`): the tick of a field that began long ago (`field_step/2`,
    # `field_row/3`, `go_packet/3`). It strikes only players and units a player owns; with `aura_takes` the players named
    # there, who keep what it does to them until it is taken off them (`Zone.AirCircles`).
    cast = Map.merge(cast, %{aura_tick: aura_tick?(request), aura_takes: Map.get(request, :aura_takes)})

    cast =
      if cast.aura_tick,
        do: Map.merge(cast, %{field: true, field_until: now, went: true, quiet_repeats: true}),
        else: cast

    channel = starting_channel(spell4)

    global_cooldowns =
      if global_cooldown > 0 and channel != nil,
        do:
          Map.put(
            caster.global_cooldowns,
            channel,
            later(Map.get(caster.global_cooldowns, channel), now + global_cooldown)
          ),
        else: caster.global_cooldowns

    caster = %{
      caster
      | global_cooldowns: global_cooldowns,
        pressed_at: if(user_initiated?(request), do: now, else: caster.pressed_at),
        pending: Map.put(caster.pending, cast_id, cast)
    }

    start =
      %ServerSpellStart{
        server_unique_id: cast_id,
        spell4_id: spell4.id,
        root_spell4_id: Map.get(request, :root_spell4_id, 0),
        parent_spell4_id: Map.get(request, :parent_spell4_id, 0),
        caster_id: unit.guid,
        # NexusForever sends the caster as primary target for player casts; a
        # creature's attack names its victim (the client animates it at them), unless
        # the spell targets its caster (`self_cast?/2`).
        primary_target_id: if(self_cast?(unit, spell4), do: unit.guid, else: primary_target(unit, request)),
        field_position: ground || drawn_at(spell4, request, unit) || unit.position,
        yaw: field_yaw(unit, request),
        initial_positions: start_positions,
        telegraph_positions:
          if(Map.get(request, :draw_telegraphs, true) == false,
            do: [],
            else: Enum.map(shown_telegraphs, &telegraph_position(&1, unit, start_positions))
          ),
        user_initiated_spell_cast: user_initiated?(request),
        use_creature_overrides: activation?(request)
      }
      |> as_shown(unit, spell4.id)

    start_packet = encode(start)

    # (a held cast's, for who comes into view later: `held_view/1`)
    caster =
      if repeats?(cast),
        do: put_in(caster.pending[cast_id][:shown], [{:server_spell_start, start}]),
        else: caster

    started =
      if Map.get(unit, :stealthed?, false),
        do: [{:cast_started, unit.guid, spell4.id, check_stealth}],
        else: []

    # A unit's activate spell from ClientActivateUnitCast: the client built its own object for
    # it as for a pressed ability (0x14039c430 casts through the press path 0x1403988d0, which
    # keeps the object pending, and sends that object's id), with the unit's overrides and the
    # unit as its primary target. ServerSpellConfirmCast binds and starts that object, so the
    # player plays the unit's activate animation. A ClientSideInteraction keeps
    # ServerSpellStart, which opens its window (`Zone.ClientSideInteractions`).
    request =
      if activation?(request) and Map.get(request, :client_cast_id, 0) > 0 and not csi?,
        do: Map.put(request, :confirm_cast, true),
        else: request

    start_request = Map.put(request, :field_position, ground || drawn_at(spell4, request, unit) || unit.position)

    # (a creature's is kept for a player whose client has the creature back while the cast runs, `running_starts/1`)
    caster =
      if Map.get(unit, :type) == :creature,
        do: put_in(caster.pending[cast_id][:start_packet], start_packet),
        else: caster

    # The field unit is created first: the client looks the primary target up as the start arrives.
    spawn =
      if own_field? and not Map.get(request, :field_spawned, false),
        do: [{:spawn_field_unit, field}],
        else: []

    # A creature's telegraphed cast: it turns to the facing its telegraphs were placed with, and
    # holds it until the cast is done (`Zone.CreatureCombat.hold_facing/2`). The client draws a
    # caster-placed row (TelegraphDamage targetTypeFlags 0x1) on the caster each frame along its
    # current heading (0x140546e60 -> 0x14054b1b0 -> 0x1405b42d0), so the turn goes out first and
    # holds; without it the client drew it along whatever way it saw the creature face, while the
    # hit was tested along the yaw sent. A turret is not turned: the client aims it itself
    # (`Zone.CreatureCombat` `unturned/2`). A script's cast with `hold_facing: true` holds its facing so too, with no
    # telegraph: the Protogames Academy's Shield and Destroy, which Gromka turned after the players through (a tester
    # on the client, 2026-12-07). `hold_facing: {x, y, z}` turns it to look at that point first: Gromka faces the middle
    # of her room for each one, wherever her Teleport left her (a tester on the client, 2026-12-08).
    hold =
      case Map.get(request, :hold_facing) do
        {x, _, _} = at when is_number(x) ->
          [{:hold_facing, BezgelorCore.Telegraph.angle_to(unit.position, at)}]

        true ->
          [{:hold_facing, yaw(unit)}]

        _ ->
          if start_telegraphs != [] and not Map.get(request, :track, false), do: [{:hold_facing, yaw(unit)}], else: []
      end

    if start_telegraphs != [] and not cast.aura_tick,
      do: log_telegraph_start(unit, cast_id, spell4, request, start_telegraphs)

    # (the aura already lies round its unit: nothing turns and nothing starts)
    begins =
      if cast.aura_tick,
        do: [],
        else: hold ++ spawn ++ start_packets(start_request, cast_id, unit, {start_positions, shown_telegraphs}, start_packet)

    {caster,
     begins ++
       started ++
       [{:schedule, if(csi?, do: @csi_open_limit_ms, else: until_next(cast, 0)), cast_id}]}
  end

  # Magnum's void casing (`DesignedLinks.casing/1`): the marker its catch asks for goes on the shooter,
  # and the casing is cast at the point it falls to, on a positional unit there.
  defp casing_requests(spell4, %{position: {_, _, _} = position} = unit, world) do
    with %{recharge: recharge, marker: marker} <- DesignedLinks.casing(spell4),
         {:ok, casing} <- Store.get(:spells, recharge) do
      random = Map.get(world, :random) || fn low, high -> low + :rand.uniform(high - low) - 1 end
      point = DesignedLinks.casing_point(casing, position, yaw(unit), random)

      [
        %{spell4_id: marker, target_id: unit.guid},
        %{spell4_id: recharge, ground_position: point, place_field_unit: true}
      ]
    else
      _ -> []
    end
  end

  defp casing_requests(_spell4, _unit, _world), do: []

  # A ground cast placed by the player or by an explicit scripted request gets the spell's
  # positional unit at that point (Spell.FieldUnit) as its primary target. A proxy that already
  # carries the parent's field unit does not allocate another one.
  # (A cast at an empty-point shot's field unit is placed by that shot: `empty_point_proxies/6`.)
  defp field_unit(_spell4, %{field_unit: %{guid: _} = field} = request, _ground, _unit),
    do: {request, field, Map.get(request, :places_field_unit, false) == true}

  defp field_unit(spell4, request, {_, _, _} = ground, unit) do
    with true <-
           user_initiated?(request) or Map.get(request, :place_field_unit, false) or
             laid_field?(spell4, request, unit) or proxied_field?(spell4, request, unit) or
             set_down?(spell4, request, unit) or
             TravellingField.travels?(spell4),
         # (a trap's field faces as the trap does, whichever way its owner has turned since: `placed_unit/2`)
         %{} = field <- FieldUnit.new(spell4, ground, placed_unit(unit, request)) do
      {Map.merge(request, %{target_id: field.guid, field_unit: field}), field, true}
    else
      _ -> {request, nil, false}
    end
  end

  defp field_unit(_spell4, request, _ground, _unit), do: {request, nil, false}

  # Spell4TargetMechanics targetType 4: the player places the spell on the ground and the client
  # sends that point (ClientMoveToCast for an ability, ClientCastObjectiveAbility for a quest
  # ability). The client draws such a spell's target-placed telegraphs (TelegraphDamage
  # targetTypeFlags 0x2) at the cast's field position, ServerSpellStart's FieldPosition or
  # ServerSpellConfirmCast's Position (spell +0x160; 0x140541130 -> 0x140543630 in mode 1 keeps
  # +0x160 as the shape's position for targetType 4). See
  # docs/research/2026-10-21-ground-targeted-casts.md.
  @target_type_ground 4
  @target_type_no_unit 0
  @target_type_caster_area 2

  # Where a creature's cast at another unit has the client draw the rows of the spell's target (targetTypeFlags 0x2): for a
  # spell of targetType 4, 7 or 8 that is the cast's field position, not the unit it names as its target (0x140541130). They
  # hit where that unit stood as the cast began (`telegraphs/3`), so the field position is that point too: with the
  # creature's own the circle was drawn at its feet and the hit landed on the player (Toxic Web 43845, Pulverize 36283).
  # A spell of targetType 7 or 8 whose rows all lie at the field position (0x8) hits round a creature that casts it
  # (`telegraphs/3`), so its field position stays the creature's own.
  @target_types_at_point [4, 7, 8]

  defp drawn_at(spell4, request, %{type: :creature}) do
    with {_, _, _} = point <- Map.get(request, :target_position) || point_of(request),
         type when type in @target_types_at_point <- Store.spell4_target_type(spell4),
         true <- type == @target_type_ground or Enum.any?(Store.get_spell4_telegraphs(spell4.id), &at_target?/1) do
      point
    else
      _ -> nil
    end
  end

  defp drawn_at(_spell4, _request, _unit), do: nil

  # A ground point beyond the spell's range by more than this is pulled back onto that circle
  # (designed: the client checks the range itself; this only bounds a point sent from afar).
  @ground_reach_margin 5.0

  # The point a cast is aimed at on the ground: a user-initiated cast's client-given point when its
  # spell is ground-targeted (pulled back within reach), the point a ground cast passed to the
  # casts it proxies at its caster, the point ahead of the caster that a trap's spell names
  # (`with_point_ahead/4`), and the caster's own position for a field laid there
  # (`@fields_at_caster`). nil for every other cast (the caster's position stands).
  defp ground_position(_spell4, %{point_ahead: {_, _, _} = point}, _unit), do: point

  defp ground_position(spell4, %{ground_position: {_, _, _} = point} = request, unit) do
    cond do
      not user_initiated?(request) -> point
      Store.spell4_target_type(spell4) == @target_type_ground -> within_reach(point, unit, spell4)
      true -> nil
    end
  end

  # A field a player lays at their own feet, which stays there when they move: the Warrior's
  # Defense Grid (Spell4Base 35526, an Aura spell whose positional unit is 16623; its tooltip,
  # "Create a field at your location"). Other Aura spells with a positional unit (Nerve Induction)
  # are not shown to be placed fields, so they stay as they were.
  # So is the circle of the Stalker's False Retreat (Spell4Base 23587, positional unit 4064), "Drop a
  # marker at your position for 5s": its one row drawn after the Go (TelegraphDamage 9465, 8 m, 5 s,
  # targetTypeFlags 0x2) is drawn on the primary target and moves with it (0x140547e2a). With the
  # caster named there it went along with the Stalker (#1686).
  @fields_at_caster [35_526, 23_587]

  defp ground_position(%{base_spell_id: base}, request, %{position: {_, _, _} = position})
       when base in @fields_at_caster do
    if user_initiated?(request), do: position, else: nil
  end

  # The same kind of field, which the player's ability proxies at them: the Esper's Locus of Power (87948, 88378 and
  # 88379 of Spell4Base 63010, castMethod Aura, positional unit 12045, the telegraph at the field's position), cast by
  # a Proxy row of the pressed 63009: a place to stand in (text 766988, GitHub #2911). It ran at the
  # Esper with no point and no unit, so it was no place to stand in, and the collapse of tier 8 (88382), which that
  # unit is to be the target of, had none.
  @proxied_fields_at_caster [63_010]

  defp ground_position(%{base_spell_id: base} = spell4, request, unit)
       when base in @proxied_fields_at_caster,
       do: if(proxied_field?(spell4, request, unit), do: unit.position, else: nil)

  # A field that moves sets off from its caster, whether pressed or proxied by its ability; one laid by a proxy
  # (`laid_field?/3`, `set_down?/3`) stays where the player stands.
  defp ground_position(spell4, request, %{position: {_, _, _} = position} = unit) do
    if TravellingField.travels?(spell4) or laid_field?(spell4, request, unit) or set_down?(spell4, request, unit),
      do: position,
      else: nil
  end

  defp ground_position(_spell4, _request, _unit), do: nil

  @doc """
  Is the caster the primary target of a player's press of `spell4`, whatever unit is selected? Its target mechanic is
  "self" (Spell4TargetMechanics targetType 0) and it has a row for the primary target alone (targetFlags 0x2 without 0x1),
  the visual rows aside. The client sends the selected unit with every press, so Field Probes and Nullifier, whose Proxy
  rows cast their fields so, laid none when that unit was out of their range or none was selected (GitHub #2288). They
  are the only abilities with such rows: the primary target of the other "self" ones gets nothing.
  """
  @spec self_press?(map()) :: boolean()
  def self_press?(spell4),
    do: Store.spell4_target_type(spell4) == @target_type_no_unit and primary_target_rows?(spell4)

  defp primary_target_rows?(%{id: id}) do
    Enum.any?(Store.get_spell4_effects(id), fn row ->
      flags = Map.get(row, :targetFlags) || 0

      Map.get(row, :effectType) != @fluff and Bitwise.band(flags, @target_primary) != 0 and
        Bitwise.band(flags, @target_caster) == 0
    end)
  end

  @doc """
  Is `spell4` the tool of a Soldier's SWAT mission that is used on the Soldier, whatever unit is selected? As
  `self_press?/1`, also with an area that starts at the caster (targetType 2). Two are: the lightning staff 51752 ("SWAT:
  Lightning Strike", 1723), whose shield is a row for the primary target, and the Field Zapper 2000 39140 (1188), whose
  field is one. Pressed with no unit selected neither did anything.
  """
  @spec self_tool?(map()) :: boolean()
  def self_tool?(%{id: id} = spell4) do
    BezgelorData.Paths.swat_tool_spell?(id) and
      Store.spell4_target_type(spell4) in [@target_type_no_unit, @target_type_caster_area] and
      primary_target_rows?(spell4)
  end

  # (The key of a quest's ability, an item and a unit's activate spell are used on the unit they name. A Soldier's tool
  # comes by that key too.)
  @doc false
  def with_self_target(request, spell4, %{type: :player, guid: guid}) do
    self? = if is_map_key(request, :objective_ability), do: &self_tool?/1, else: &self_press?/1

    if user_initiated?(request) and not activation?(request) and not is_map_key(request, :item_use) and self?.(spell4),
       do: Map.put(request, :target_id, guid),
       else: request
  end

  def with_self_target(request, _spell4, _unit), do: request

  # A player's press of a spell that places its trap ahead of the caster (Rejuvenator, `Traps.point_ahead/4`): the
  # client sends no point for it, so the server takes the one the spell's rows give.
  defp with_point_ahead(request, spell4, %{type: :player} = unit, world) do
    world = world || %{}
    footing = Map.get(world, :footing, fn _guid -> :ground end)

    with true <- user_initiated?(request),
         true <- Traps.placed_ahead?(spell4),
         {_, _, _} = point <- Traps.point_ahead(spell4, unit, Map.get(world, :world_id), footing.(unit.guid)) do
      Map.put(request, :point_ahead, point)
    else
      _ -> request
    end
  end

  defp with_point_ahead(request, _spell4, _unit, _world), do: request

  # The field a player's ability proxies and leaves behind where the player stands at that moment: "Medic -
  # Restrictor - Field" (Spell4Base 22866, positional unit 16623, its telegraph 1659 at the field's position), which
  # Restrictor casts in the execution that blinks the Medic away: "Blink backward and leave behind a field that lasts
  # for ...s. Apply a Snare to foes inside the field every ...s" (GitHub #2911). It strikes whoever stands in it at
  # each tick (`field_step/2`). Listed by base: other fields with a periodic Proxy are not shown to be laid this way.
  @laid_fields [22_866]

  defp laid_field?(%{base_spell_id: base}, request, %{type: :player, position: {_, _, _}})
       when base in @laid_fields,
       do: not user_initiated?(request)

  # The Medic's Fusion Probe ("Fusion Probe - Aura", every rank, positional unit 75688) starts where the Medic stands
  # and flies off (Spell.FusionProbe).
  defp laid_field?(spell4, request, %{type: :player, position: {_, _, _}}),
    do: FusionProbe.launch?(spell4) and not user_initiated?(request)

  defp laid_field?(_spell4, _request, _unit), do: false

  # The device a player's tool sets down where they stand: the Field Zapper 2000 (39141 of Spell4Base 23488, proxied by the
  # tool 39140 of the path mission 1188; positional unit 25319 "Field Zapper 2000"). Its cast method is ChanneledField: 20 s,
  # a pulse each second at whoever is within 10 m. Its telegraph is drawn at the field's position (targetTypeFlags 0x8). The
  # pulses followed the Soldier (GitHub #3864). Listed by base, as above.
  @set_down [23_488]

  defp set_down?(%{base_spell_id: base}, request, %{type: :player, position: {_, _, _}})
       when base in @set_down,
       do: not user_initiated?(request)

  defp set_down?(_spell4, _request, _unit), do: false

  # The two fields that Field Probes proxies, for allies ("Medic - Field Probes - Ben Field", Spell4Base 25601) and for
  # foes ("... - Det Field", 35779), every tier: text 361255, "Grants a Beacon to allies and a Wound to enemies" (GitHub
  # #2911). Their rows are those of Restrictor's field: the Aura cast method, positional unit 16623, a duration, and
  # Proxy rows that cast Beacon or Wound (4 s) every 0.5 s at the units in the telegraph. So each takes whoever stands
  # in it at each tick (`field_step/2`). Both lie ahead of the Medic, where the press draws its telegraph, of the same
  # shape and offset (14 x 14, 8 m ahead): their rows go to the primary target (targetTypeFlags 0x2), and that of the
  # press is the Medic (`self_press?/1`).
  @probe_fields [25_601, 35_779]

  defp probe_field?(%{base_spell_id: base}, request, %{type: :player, position: {_, _, _}})
       when base in @probe_fields,
       do: not user_initiated?(request)

  defp probe_field?(_spell4, _request, _unit), do: false

  defp proxied_field?(%{base_spell_id: base}, request, %{type: :player, position: {_, _, _}})
       when base in @proxied_fields_at_caster,
       do: not user_initiated?(request)

  defp proxied_field?(_spell4, _request, _unit), do: false

  defp proxied_field_spell?(spell4),
    do: Map.get(spell4, :base_spell_id) in @proxied_fields_at_caster

  defp field_at_caster?(%{base_spell_id: base} = spell4),
    do: base in @fields_at_caster or proxied_field_spell?(spell4)

  # Field Probes' fields begin 1 m ahead of the Medic, whom retail's took from their first tick (64 of the 69 fields of
  # tier 8 in retail logs): the Medic counts with their whole hit radius, not half, and a hand's breadth for rounding.
  @probe_field_margin 0.1

  defp own_hit_radius(%{spell4: %{base_spell_id: base}}, unit) when base in @probe_fields,
    do: 2 * (Map.get(unit, :hit_radius, 1.0) + @probe_field_margin)

  defp own_hit_radius(_cast, unit), do: Map.get(unit, :hit_radius, 1.0)

  # The hole of Portable Black Hole ("Engineer - Portable Black Hole - AOE", every tier: 88034, 88143 to 88150), opened
  # at the foe it is cast at: "pulls in up to ... foes ... and collapses over 6s. Foes caught within the event horizon
  # will take ... damage every 1s" (text 767162). An Aura spell of 6 s with a positional unit (39854), its area the
  # 6 m circle of TelegraphDamage 16382. The pull comes after its damage rows have chosen their foes, so the foes it
  # brings in are found by the field's later looks (`stand_field/10`, GitHub #2911). Listed by base: other Aura spells
  # placed at their target are not shown to work so.
  # The rescue circles (`let_go?/4`) are such fields too.
  @fields_at_target [63_072 | Map.keys(@rescue_circles)]

  defp field_at_target?(spell4), do: Map.get(spell4, :base_spell_id) in @fields_at_target

  defp within_reach({x, y, z} = point, %{position: {cx, _cy, cz}}, spell4) do
    range = Map.get(spell4, :max_range) || 0.0
    reach = range + @ground_reach_margin
    distance = :math.sqrt((x - cx) ** 2 + (z - cz) ** 2)

    if range > 0 and distance > reach,
      do: {cx + (x - cx) * reach / distance, y / 1, cz + (z - cz) * reach / distance},
      else: point
  end

  defp within_reach(point, _unit, _spell4), do: point

  # The player's own client made a spell object when it sent the cast (#393): it gets
  # ServerSpellConfirmCast, which binds that object to the cast id and starts it, and
  # everyone else ServerSpellStart. Answering it with ServerSpellStart too (NexusForever)
  # gives the client a second object for the cast and leaves its own one in its pending
  # list for the session (WildStar64.exe 0x1405a4e60 / 0x14055de80 against 0x1405a51a0).
  defp start_packets(
         %{confirm_cast: true} = request,
         cast_id,
         unit,
         {start_positions, start_telegraphs},
         start_packet
       ) do
    confirm =
      encode(%ServerSpellConfirmCast{
        client_spell_cast_unique_id: request.client_cast_id,
        server_unique_id: cast_id,
        primary_target_id: primary_target(unit, request),
        position: Map.get(request, :field_position, unit.position),
        yaw: yaw(unit),
        initial_positions: start_positions,
        telegraph_positions: Enum.map(start_telegraphs, &telegraph_position(&1, unit, start_positions))
      } |> as_shown(unit, Map.get(request, :spell4_id)))

    [
      {:to_caster, :server_spell_confirm_cast, confirm},
      {:to_others, :server_spell_start, start_packet}
    ]
  end

  defp start_packets(_request, _cast_id, _unit, _shown, start_packet),
    do: [{:to_all, :server_spell_start, start_packet}]

  # A cast the player's client predicted, as the server casts it: from a ClientCastSpell
  # with a client cast id (the handler sets `confirm_cast`), user-initiated, and the very
  # spell pressed or its class mechanic's alternate (a Spell Surge press casts the surged
  # spell, but the client's object is still the one it made for the press). A threshold
  # tap, a ChargeRelease stage or a proxy is another spell than that one: those get
  # ServerSpellStart, as before. A ClientCastObjectiveAbility names its spell by id (`spell4_id`)
  # and its handler sets `confirm_cast` too: the client made the same object for that press
  # (0x14039b7a5 calls 0x1403988d0).
  defp confirm_cast?(request, pressed, spell4) do
    Map.get(request, :confirm_cast, false) == true and Map.get(request, :client_cast_id, 0) > 0 and
      user_initiated?(request) and
      (pressed.id == spell4.id or spell4.id == mechanic_alternate_id(pressed) or
         spell4.id == pet_switch_id(pressed))
  end

  # Spell4.spell4IdPetSwitch: the spell a summon's button casts while a pet it summoned is out
  # (Artillerybot 42814 -> Barrage 51365, Bruiserbot 42894 -> Blitz 35501).
  defp pet_switch_id(spell4) do
    case Map.get(Store.get_spell4_aura(spell4.id), :spell4IdPetSwitch) do
      id when is_integer(id) and id > 0 -> id
      _ -> nil
    end
  end

  @doc "The spell the button of summon `spell4_id` casts while its pet is out (Spell4.spell4IdPetSwitch), or nil."
  @spec pet_button(non_neg_integer()) :: map() | nil
  def pet_button(spell4_id) do
    with id when is_integer(id) <- pet_switch_id(%{id: spell4_id}),
         {:ok, button} <- Store.get(:spells, id) do
      button
    else
      _ -> nil
    end
  end

  # A press of a summon whose pet is out casts its pet switch spell, as the client does: its
  # button and its cast (0x1405a4b80, 0x140564600) take the row's spell4IdPetSwitch when one
  # of the player's pets was summoned by that very Spell4 (0x1403a8000, the pets its
  # ServerPetSpawned listed). The ClientCastSpell names only the Ability slot, so the server
  # makes the same swap; otherwise the press summoned the bot again (#985). `pet_spells`: the
  # summoning Spell4 of each of the unit's pets.
  defp pet_switch(spell4, unit, %{spell4_base_id: _} = request) do
    with true <- user_initiated?(request),
         alt when is_integer(alt) <- pet_switch_id(spell4),
         true <- spell4.id in Map.get(unit, :pet_spells, []),
         {:ok, switched} <- Store.get(:spells, alt) do
      {:ok, switched}
    else
      _ -> {:ok, spell4}
    end
  end

  defp pet_switch(spell4, _unit, _request), do: {:ok, spell4}

  # Spell4.spell4IdMechanicAlternateSpell: the spell a class mechanic (Spell
  # Surge) turns a press into.
  defp mechanic_alternate_id(spell4) do
    case Map.get(Store.get_spell4_aura(spell4.id), :spell4IdMechanicAlternateSpell) do
      id when is_integer(id) and id > 0 -> id
      _ -> nil
    end
  end

  # Spell4Effects delayTime: the effects land that long after the cast goes off
  # (Kick 166 ms, Relentless Strikes' strike 266 ms), when the animation's blow
  # connects. NexusForever ignores it, so damage showed at the start of the
  # swing (2026-10-10 client test). Execution, and with it ServerSpellGo and
  # the effects, waits for the earliest effect's delay; a row with a later one waits
  # the rest: a hit or a heal by `late/2`, a move by `move_delay/2`, a crowd control by
  # `late_cc/2`, a proxy by `proxy_delay/2`.
  #
  # A spell whose rows only take a unit away (DespawnUnit) does not wait for their delay: the zone
  # waits it out (`Spell.UnitEffects`), and the client plays the Go-stage visuals at the Go. "Level
  # Up and Leave" (35262, Tender Kaiya) has a burst of light then, and a golden light with a start
  # delay of its own, 5 s, as she goes. Held back as well, its Go would come 5 s late.
  #
  # A player's ServerSpellGo no longer waits (`early_go?/2`): the client plays
  # the spell's Go visuals (the weapon trail, the swing sound) when the Go
  # arrives, so a Go held for the delay put them a quarter second behind the
  # swing animation the ServerSpellConfirmCast had already started. The cast
  # keeps the delay as `go_shift`: the hits land that much later (`go_timing/3`),
  # ServerSpellGo tells the client to hold their numbers back as long (EffectInfo
  # DelayTime, `target_infos/4`), and proxies and the Finish wait for it too, so
  # the damage comes exactly when it did.
  #
  # Nor does a counter whose delayTime is the wait for its own first tick. Attrition's (the Medic AMP's
  # 60755, row 147079: delayTime and tickTime 60 s, while in combat) is put on as combat starts: "While
  # remaining in combat for 60 s you restore 20 focus ..." (text 532846), and the AMP starts it only
  # while it is not on yet (row 141648, Prerequisite 31395). Held back, it landed after a minute and
  # ticked after two, and a fight begun meanwhile started another.
  @effect_despawn_unit 0x61
  @effect_faction_set 0x09
  @delay_is_first_tick [60_755]

  defp effect_delay(%{id: spell4_id}) when spell4_id in @delay_is_first_tick, do: 0

  defp effect_delay(spell4) do
    effects = Store.get_spell4_effects(spell4.id)

    if Enum.all?(effects, &(Map.get(&1, :effectType) == @effect_despawn_unit)),
      do: 0,
      else: effects |> Enum.map(&(Map.get(&1, :delayTime) || 0)) |> Enum.min()
  end

  # Rows this close to the spell's earliest land with it: the 10 ms of Triage's and Reap's second row order them, no
  # more.
  @same_moment_ms 50

  # Area spells whose late hit still lands with their first row, each with its reason. Such a hit takes those who stood
  # in the circle at the start, also one who has walked out since. They can go once such a row chooses its targets when
  # it lands.
  @lands_with_the_first [
    # Conjure Twister (Ultimate Protogames, 9 m), the hit 3 s later: the client's data holds the player in the air for
    # those 3 s and hurts at the fall; our server lifts nobody (`Spell.AuraEffects` `cc_move/6` moves creatures only),
    # so they walk out of a circle that is no longer drawn.
    75_924,
    # Knock Up And Away (Aileron, Datascape, rings of 3 m), the second hit 1.25 s later, during the throw: a throw we
    # don't make (`Spell.SupportEffects` moves no player for a creature), the rings are gone by then.
    46_801,
    46_802,
    # The Ceiling Plant's Knock Up (Redmoon Terror, 2 m), the hit 2 s later, at the end of the throw: the same.
    86_857,
    # Two Soldier tools, a player's hit on creatures: the Cave Thumper (5 m) 3 s after it is planted, Arachnapocalypse
    # (8 m) 3.5 s after its cast. A creature walks out meanwhile. (The client draws both circles until the hit.)
    52_952,
    39_998
  ]

  # How long after the execution, which waited for the spell's earliest row (`effect_delay/1`), an instant hit or heal
  # (`go_delayed_row?/1`) is due by its own delayTime, in ms: Extricate's heal 500. 0 for a row that closes a periodic
  # one (`closing_row_delay/2`) or breaks a turned unit (`turned_damage_timing/2`), which wait by rules of their own.
  defp late(_effect, %{id: id}) when id in @lands_with_the_first, do: 0

  defp late(%{delayTime: delay} = effect, spell4)
       when is_integer(delay) and delay >= @same_moment_ms do
    late = delay - effect_delay(spell4)

    if late >= @same_moment_ms and go_delayed_row?(effect) and
         closing_row_delay(effect, spell4) == 0 and
         turned_damage_timing(effect, spell4) == nil,
       do: late,
       else: 0
  end

  defp late(_effect, _spell4), do: 0

  # Such a row lands that much later, on top of its missile or swing (`{:impact, ms, ...}`), and ServerSpellGo's
  # DelayTime says so (`target_infos/5`).
  defp late_row(timing, effect, spell4) do
    case late(effect, spell4) do
      0 -> timing
      ms when timing == nil -> %{missile: nil, animation_ms: ms}
      ms -> %{timing | animation_ms: timing.animation_ms + ms}
    end
  end

  # Does this cast's ServerSpellGo go out at once rather than after the effect delay? Only a
  # player's own press (an ability the client animates from its ServerSpellConfirmCast, whose
  # delay is the swing's time to its blow: Kick 166 ms, Smackdown 433 ms). A spell a press, an
  # aura, a proc or the server sets off for the player (`user_initiated: false`: proxies, periodic
  # proxies, procs, designed links) has no swing of its own, and its delay is when it is due:
  # Core Decay 3 s, the Series C heals 5 s, Insight's suit power removal 5 s. Only its hits and
  # heals and its proxies were held back for the shift, so an early Go put every other row (a
  # vital change, an aura removed, crowd control) the whole delay early. Such a cast waits, as
  # before 1.1.1.
  defp early_go?(%{type: :player}, request), do: user_initiated?(request)

  defp early_go?(_unit, _request), do: false

  # A spell with a delayed Transference row (Nano Virus: 300 ms) keeps its Go at the delay: the
  # client is only known to hold back the results of `go_delayed_row?/1`'s types by their
  # DelayTime, so an early Go could show a Transference's damage and heal before the hit.
  defp early_go_spell?(spell4) do
    spell4.id
    |> Store.get_spell4_effects()
    |> Enum.all?(fn effect ->
      Map.get(effect, :effectType) != @effect_transference or
        (Map.get(effect, :delayTime) || 0) == 0
    end)
  end

  # A row's hit timing (`HitTiming.timing/3`, `move_delay/2`) after an early Go (`go_shift`): a
  # row already timed waits the shift longer, and an instant hit or heal the client holds back
  # by its DelayTime (`go_delayed_row?/1`) waits the shift; the rest land at the Go, as before.
  defp go_timing(timing, effect, params) do
    case Map.get(params, :go_shift, 0) do
      shift when is_integer(shift) and shift > 0 ->
        cond do
          timing != nil -> %{timing | animation_ms: timing.animation_ms + shift}
          go_delayed_row?(effect) -> %{missile: nil, animation_ms: shift}
          true -> nil
        end

      _ ->
        timing
    end
  end

  # A row whose result the client shows after its EffectInfo DelayTime (Spell.HitTiming): an
  # instant (not periodic) Damage, Heal, DistanceDependentDamage, DistributedDamage, HealShields
  # or DamageShields.
  defp go_delayed_row?(effect) do
    Map.get(effect, :effectType) in Missile.timed_types() and
      (Map.get(effect, :tickTime) || 0) == 0
  end

  # A ground cast's field unit (Spell.FieldUnit): the client sends its missiles there (0x140545760)
  # and takes the target-placed telegraphs' rotation from it.
  defp primary_target(_unit, %{field_unit: %{guid: guid}, target_id: guid}), do: guid

  defp primary_target(%{type: :creature}, %{target_id: target})
       when is_integer(target) and target > 0,
       do: target

  # A unit's activate spell names the unit: the client looks up the unit's overrides (its
  # activate cast time, text and visual group) by the primary target (0x14053d1f0).
  defp primary_target(_unit, %{activate_unit: unit_id}) when is_integer(unit_id) and unit_id > 0,
    do: unit_id

  # A cast the server makes at a unit other than the caster (a proxy row's spell cast at each unit
  # the proxy hit, a periodic proxy's tick on its holder) names that unit as its primary target. The
  # client sends a spell's missiles of `originUnitEnum` 0 and `targetFlags` 0x2 from the caster to
  # the primary target (0x140545760): with the caster named, Mending Probes' HoT (41334, missile
  # 5333, a revolver) flew from the Medic to the Medic on every ally's cast, so the probes only
  # circled the Medic. docs/research/2026-10-23-mending-probes.md.
  defp primary_target(%{guid: guid}, %{user_initiated: false, target_id: target})
       when is_integer(target) and target > 0 and target != guid,
       do: target

  # The probe's casts at a unit (`as_shown/3`) name that unit: a recording shows Clone's beam run from the probe to
  # the detonator and the red glow on the detonator (target visual 12819). With the caster named, the probe glowed itself.
  defp primary_target(unit, request), do: probe_aim(unit, request) || ability_aim(unit, request) || unit.guid

  # The unit a press of the probe's bar is aimed at, for a spell that takes one (Clone 32888, Create Projection 33665),
  # or nil: the press of Detonate, a "Self" spell, carries whatever unit is selected too.
  @target_type_unit 1
  defp probe_aim(%{shown_as: {_probe, spells}, guid: guid}, %{spell4_id: id, target_id: target})
       when is_integer(target) and target > 0 and target != guid do
    with true <- id in spells, {:ok, spell4} <- Store.get(:spells, id), @target_type_unit <- Store.spell4_target_type(spell4) do
      target
    else
      _ -> nil
    end
  end

  defp probe_aim(_unit, _request), do: nil

  # The unit a quest ability is pressed at (ClientCastObjectiveAbility, for a spell whose target mechanic is a unit), or nil. The
  # client flies the spell's missile to the primary target and plays the target visuals on it: with the player named, the
  # Lopp Grenade (69084) went up over the thrower and did not burst on the canister ("Soulrot Survivor" 7907; a retail
  # recording, https://www.youtube.com/watch?v=TgZX9iYvPZw&t=1764, against a client test, 2026-12-26). A row the client draws on
  # the target lies round that unit too (`aimed_at/2`): the 5 m circle of the Sticky Grenade 29855.
  defp ability_aim(%{guid: guid}, %{objective_ability: true, spell4_id: id, target_id: target})
       when is_integer(target) and target > 0 and target != guid do
    with {:ok, spell4} <- Store.get(:spells, id), @target_type_unit <- Store.spell4_target_type(spell4),
      do: target,
      else: (_ -> nil)
  end

  defp ability_aim(_unit, _request), do: nil

  # The class mechanic's alternate spell (Spell4.spell4IdMechanicAlternateSpell):
  # a Spellslinger under Spell Surge (a spell of spell group 615, its buff)
  # casts the surged version of an ability it presses (Quick Draw 43468 ->
  # 76002), whose innate cost is the 25 Spell Power (vital 19, Spell Surge).
  # So does its default attack with the ability it casts.
  @spell_surge_group 615

  defp mechanic_alternate(spell4, unit, %{spell4_base_id: _} = request) do
    with true <- user_initiated?(request) or Map.get(request, :launched_by_attack, false),
         alt when is_integer(alt) and alt > 0 <- mechanic_alternate_id(spell4),
         true <-
           Enum.any?(
             Map.get(unit, :auras, []),
             &(@spell_surge_group in Store.get_spell4_groups(&1))
           ),
         {:ok, surged} <- Store.get(:spells, alt) do
      {:ok, surged}
    else
      _ -> {:ok, spell4}
    end
  end

  defp mechanic_alternate(spell4, _unit, _request), do: {:ok, spell4}

  defp fetch_spell4(%{spell4_id: id}, _tier), do: Store.get(:spells, id)
  defp fetch_spell4(request, tier), do: Store.get_spell4_for_tier(request.spell4_base_id, tier)

  defp active?(until, now), do: is_integer(until) and until > now

  # A direct attack can break stealth as soon as it starts. Keep Lethal's
  # confirmed bonus with that attack, including its nonperiodic damage proxies.
  defp lethal_crit_group(%{periodic_origin: true}, _unit, _now), do: nil

  defp lethal_crit_group(%{user_initiated: false} = request, _unit, _now),
    do: Map.get(request, :lethal_crit_group)

  defp lethal_crit_group(
         _request,
         %{type: :player, stealthed?: true, forced_actions: auras},
         now
       ),
       do: ForcedAction.lethal_crit_group(auras, now)

  defp lethal_crit_group(_request, _unit, _now), do: nil

  @doc """
  Does a cast of the Spell4 end its caster's stealth? spellCastStealthChange 2 keeps it; 0 and 1 end
  it (designed reading), but see `tier_keeps_stealth?/2`.
  """
  @spec breaks_stealth?(non_neg_integer()) :: boolean()
  def breaks_stealth?(spell4_id) do
    change = Map.get(Store.get_spell4_aura(spell4_id), :spellCastStealthChange, 0)
    change != 2 and not tier_keeps_stealth?(spell4_id, change)
  end

  # Abilities whose lower tiers keep stealth: Stalker Preparation 32921 (a channel that only
  # gives Suit Power) carries spellCastStealthChange 1 at tiers 1-4 (in-game T0-T3) and 0 at
  # tiers 5-9 (T4-T8), where its channel also heals (effect 180779) and its text says "Breaks
  # Stealth" (515003). It is the one player ability whose tiers differ there. On these, 1 keeps
  # stealth; 0 still breaks it.
  @tiered_stealth_bases [32_921]

  defp tier_keeps_stealth?(spell4_id, 1) do
    case Store.get(:spells, spell4_id) do
      {:ok, %{base_spell_id: base}} -> base in @tiered_stealth_bases
      _ -> false
    end
  end

  defp tier_keeps_stealth?(_spell4_id, _stealth_change), do: false

  # The stealth this cast is about to break. The zone takes stealth off as the cast starts, before
  # any of its effects run, so what they need of it is kept with the cast (`t:opener/0`) and with
  # the casts it proxies, as Lethal's bonus is. nil when the cast breaks none: one that keeps
  # stealth, or finds none, reads the caster as it is.
  defp opener(%{periodic_origin: true}, _unit, _spell4, _check_stealth), do: nil

  defp opener(_request, %{type: :player, stealthed?: true} = unit, spell4, true) do
    if breaks_stealth?(spell4.id),
      do: %{caster: unit.guid, spells: Map.get(unit, :stealth_spells, [])}
  end

  defp opener(%{user_initiated: false} = request, _unit, _spell4, _check_stealth),
    do: Map.get(request, :opener)

  defp opener(_request, _unit, _spell4, _check_stealth), do: nil

  defp user_initiated?(request), do: Map.get(request, :user_initiated, true)

  # The cast of a unit's activate spell (ClientActivateUnitCast, a ClientSideInteraction's
  # follow-up): ServerSpellStart sets "use creature overrides".
  defp activation?(request),
    do: is_integer(Map.get(request, :activate_unit)) and request.activate_unit > 0

  # The unit's Creature2 activateSpellCastTime replaces the spell's cast time, as in the
  # client (`Zone.ClientSideInteractions.activate_cast_time/3`).
  # (and a buff that came with the player through a change of world is on at once)
  defp with_activate_cast_time(spell4, %{carried_rows: %{}}), do: %{spell4 | cast_time: 0}

  # A cast the server makes with no cast bar (`instant: true`): a quest's form (Quest.StepForms).
  defp with_activate_cast_time(spell4, %{instant: true}), do: %{spell4 | cast_time: 0}

  defp with_activate_cast_time(spell4, %{activate_cast_time: ms}) when is_integer(ms) and ms > 0,
    do: %{spell4 | cast_time: ms}

  defp with_activate_cast_time(spell4, _request), do: spell4

  # Nor does the spell's range hold for a unit whose Creature2 row offers the use from farther
  # (`Zone.ClientSideInteractions.activate_range/3`): held to the spell's 5 m, a use of a Hellfire Tank from the
  # 15 m its prompt has reached nothing ("Heavy Armor" 5583, #4137). A row with less narrows nothing: the
  # client keeps that rule itself, and its player may have moved since.
  defp with_activate_range(%{max_range: own} = spell4, %{activate_range: range})
       when is_number(own) and own > 0 and is_number(range) and range > own,
       do: %{spell4 | max_range: range}

  defp with_activate_range(spell4, _request), do: spell4

  @doc """
  Does a creature's cast of Spell4 `spell4_id` on itself take its AoE targets round the creature
  (`@round_caster_spells`)? Such a spell picks its own targets, so it is cast at the creature.
  """
  @spec round_caster_spell?(non_neg_integer()) :: boolean()
  def round_caster_spell?(spell4_id), do: spell4_id in @round_caster_spells

  # A creature's cast on itself with no telegraph and no point takes its AoE targets round the
  # creature (Blade-Wind's Shock 40599, proxied on himself by Static Field every 4 s: 360 degrees,
  # 50 m, 5 targets). Such a cast had no "telegraph" target at all; other casts keep theirs.
  # Only the spells in @round_caster_spells do this: the same rule for every creature spell of
  # this kind (629 of them in our creature data) waits for a survey of what it turns on.
  defp round_caster(%{ground_position: {_, _, _}} = cast, _unit), do: cast

  defp round_caster(%{spell4: %{id: id}} = cast, %{
         type: :creature,
         guid: guid,
         position: {_, _, _} = at
       })
       when id in @round_caster_spells do
    if Map.get(cast, :target_id) in [0, nil, guid],
      do: Map.put(cast, :ground_position, at),
      else: cast
  end

  # A class pet's heal for its owner, which its strike proxies at the pet itself (the Geist's and the Phantoms'
  # lifesteal, `AoeTargets.owner_heal?/2`): the circle is round the pet and takes its owner alone.
  defp round_caster(
         %{ground_position: nil, target_id: id, spell4: spell4} = cast,
         %{type: :creature, heals_as: %{guid: _}, guid: guid, position: {_, _, _} = at} = pet
       )
       when id in [0, nil, guid] do
    if not Map.get(cast, :user_initiated, true) and AoeTargets.owner_heal?(spell4, pet),
      do: circle_of_constraints(cast, at) || cast,
      else: cast
  end

  defp round_caster(%{spell4: %{id: id}, target_id: target} = cast, %{type: :player, guid: guid, position: {_, _, _} = at})
       when id in @pulse_round_player_spells and target in [0, nil, guid],
       do: Map.put(cast, :ground_position, at)

  # A player's cast aimed at no unit, whose effects are all threat rows (ThreatModification 46,
  # ThreatTransfer 47) aimed at the spell's telegraph targets (0x4), and which places no telegraph but
  # has an AoE target constraints circle: the circle is round the caster. Tactical Retreat's 34298
  # ("Stalker - Drop Threat for Tactical Retreat": a 10 m circle of 10 units) and the Engineer's Code
  # Red 41602 with its tiers. The client's press names no unit, and without a point no telegraph target
  # was taken, so the row landed on nobody and Tactical Retreat dropped no threat at all (GitHub #2509).
  # The units come from `AoeTargets.select/4`, as for any cast placed at a point. Of the client's spells,
  # 26 have only threat rows. Of the others, but for the exceptions below, only a server-made cast of a spell
  # that starts its area at the caster and harms, heals or controls the units in it does this (GitHub #2911: From
  # the Grave 57807, My Turn's Stun 41021, Urgency 41704 / 41705); the rest wait for a survey, as the creature
  # rule above does.
  #
  # Mental Boon's area spells and Transfusion's, cast by their ticks, are exceptions: the tooltips
  # settle whom they take (`Spell.MentalBoon`, `Spell.Transfusion`).
  #
  # Detonate Detonator Projection (32900, Detonator Duplicates 6346) is a player's blast where they stand, whatever
  # they have targeted: no telegraph, its constraints (169) a 10 m circle of 10 units, for the hut's target unit
  # (`AoeTargets`, `@aoe_groups`). The tool 42792 of quest 8214 has the same shape: its mechanic starts the area at
  # the caster, it has no telegraph, and its constraints hold the circle.
  @round_player_spells [32_900, 42_792]
  defp round_caster(%{ground_position: nil, spell4: %{id: id}} = cast, %{type: :player, position: {_, _, _} = at})
       when id in @round_player_spells,
       do: Map.put(cast, :ground_position, at)

  defp round_caster(
         %{ground_position: nil, target_id: id, spell4: spell4} = cast,
         %{type: :player, guid: guid, position: {_, _, _} = at}
       )
       when id in [0, nil, guid] do
    constraints = Store.spell4_aoe_target_constraints(spell4.id)

    cond do
      (threat_rows_only?(spell4) or MentalBoon.area_spell?(spell4) or Transfusion.area_spell?(spell4)) and
        is_number(constraints && constraints.maxRange) and constraints.maxRange > 0 ->
        Map.put(cast, :ground_position, at)

      # A cast the server makes for the player (a proc, a proxy, an on-death spell) of a spell whose own
      # target mechanic starts the area at the caster (`AoeTargets.starts_at_caster?/1`).
      not Map.get(cast, :user_initiated, true) and AoeTargets.starts_at_caster?(spell4) ->
        circle_of_constraints(cast, at) || cast

      true ->
        cast
    end
  end

  defp round_caster(cast, _unit), do: cast

  # The units a pulse of @pulse_round_player_spells leaves out: those it took less than @pulse_pause_ms ago.
  defp spare_pulsed(%{spell4: %{id: id}} = cast, caster, now) when id in @pulse_round_player_spells,
    do: Map.put(cast, :pulsed, for({guid, at} <- caster.pulsed, now - at < @pulse_pause_ms, do: guid))

  defp spare_pulsed(cast, _caster, _now), do: cast

  defp not_pulsed(units, %{pulsed: guids}), do: Enum.reject(units, &(&1.guid in guids))
  defp not_pulsed(units, _cast), do: units

  defp note_pulsed(caster, %{spell4: %{id: id}, pulsed: guids}, targets, now) when id in @pulse_round_player_spells do
    taken = for %{unit: %{guid: guid}, flags: @target_telegraph} <- targets, into: %{}, do: {guid, now}
    %{caster | pulsed: caster.pulsed |> Map.take(guids) |> Map.merge(taken)}
  end

  defp note_pulsed(caster, _cast, _targets, _now), do: caster

  # A player's ability that proxies its hit at the unit it took (Esper Crush 32812: the cone's closest foe,
  # then Proxy 42297, "the 4 closest foes within 4 m" of it; Engineer's Unstable Anomaly 34669 the same, 5 m)
  # casts a spell with no telegraph of its own and a Spell4AoeTargetConstraints circle (`maxRange`, 360
  # degrees): the circle is round that unit, which has no place among the 4 (`AoeTargets.counts_others?/1`).
  # Without the point such a cast hit only its primary target (reports #1007). Returns the cast placed at the
  # unit, or nil when this is not such a cast.
  defp circle_at_proxy_target(%{ground_position: {_, _, _}}, _unit, _world), do: nil

  # A Soldier's SWAT tool (the Burrow Buster Grenade 28564 of "SWAT: Fire in the Hole", mission 1028,
  # issue 992) is the player's own cast with the same shape: no telegraph, its damage aimed at the
  # telegraph targets, a constraints circle (10 m, 10 targets). It is thrown at the unit the player
  # has targeted, or lands at the Soldier's feet with none.
  defp circle_at_proxy_target(
         %{user_initiated: true, spell4: %{id: spell4_id}} = cast,
         %{type: :player} = unit,
         world
       ) do
    with true <- BezgelorData.Paths.swat_tool_spell?(spell4_id),
         {_, _, _} = at <- swat_tool_point(cast, unit, world) do
      circle_of_constraints(cast, at)
    else
      _ -> nil
    end
  end

  defp circle_at_proxy_target(
         %{user_initiated: false, target_id: id} = cast,
         %{type: :player, guid: guid},
         world
       )
       when is_integer(id) and id != 0 and id != guid do
    with lookup when is_function(lookup, 1) <- Map.get(world, :unit),
         %{position: {_, _, _} = at} <- lookup.(id) do
      circle_of_constraints(cast, at)
    else
      _ -> nil
    end
  end

  defp circle_at_proxy_target(_cast, _unit, _world), do: nil

  # A SWAT tool closes what a mission asks it to close in one hit (the Burrow Buster Grenade and the
  # Canimid Burrows, "SWAT: Fire in the Hole"). A burrow has the health of a level 12 creature (about
  # 5000) and the grenade deals about 150, so one hit would leave it open (the mission counts the
  # hit by itself, `Path.SwatTools`); no source says how retail closed it. Designed: the hit takes the unit's whole health.
  defp swat_closes(
         %{id: spell4_id},
         %{type: :creature, creature_id: creature_id, health: health},
         dealt
       )
       when is_integer(creature_id) and is_integer(health) and health > dealt do
    if BezgelorData.Paths.swat_tool_spell?(spell4_id) and
         MapSet.member?(BezgelorData.Paths.soldier_kill_targets(), creature_id),
       do: health,
       else: dealt
  end

  defp swat_closes(_spell4, _victim, dealt), do: dealt

  # The cast placed at `at` when its AoE target constraints are a circle (`maxRange` above 0, 360
  # degrees or none), else nil.
  defp circle_of_constraints(cast, at) do
    with %{maxRange: max, angle: angle} when is_number(max) and max > 0 <-
           Store.spell4_aoe_target_constraints(cast.spell4.id),
         true <- is_nil(angle) or angle == 360 or AoeTargets.whole_circle?(cast.spell4) do
      Map.put(cast, :ground_position, at)
    else
      _ -> nil
    end
  end

  # Where a SWAT tool lands: at the unit the player targeted (not itself), or at the player.
  defp swat_tool_point(cast, unit, world) do
    with id when is_integer(id) and id != 0 <- Map.get(cast, :target_id),
         false <- id == unit.guid,
         lookup when is_function(lookup, 1) <- Map.get(world, :unit),
         %{position: {_, _, _} = at} <- lookup.(id) do
      at
    else
      _ -> Map.get(unit, :position)
    end
  end

  # A ChargeRelease stage's cast: its press had the global cooldown.
  defp ignores_global_cooldown?(request), do: Map.get(request, :ignore_global_cooldown, false)

  defp root_spell4_id(%{root_spell4_id: root}, _spell4) when is_integer(root) and root > 0,
    do: root

  defp root_spell4_id(_cast, spell4), do: spell4.id

  # -- targets and effects (NexusForever SelectTargets / ExecuteEffects) --------

  defp spell4_id_of(%{spell4: %{id: id}}), do: id
  defp spell4_id_of(_cast), do: nil

  # Targets in selection order: %{flags, unit, effects: []}, and why the cast's primary target
  # was not hit (nil when it was, or there was none): `BezgelorWorld.Sight.reaches/4`.
  defp select_targets(cast, unit, telegraphs, world, phase) do
    # (Not what is in another plane: a player in the Void and an ordinary creature, BezgelorWorld.Planes.)
    world = Planes.reachable(world, unit)

    {primary, missed} =
      case cast do
        # A ground cast's field unit stands where it was placed (Spell.FieldUnit).
        %{field_unit: %{guid: id} = field, target_id: id} ->
          {[target(@target_primary, FieldUnit.unit(field))], nil}

        _ ->
          with id when is_integer(id) and id != 0 <- cast.target_id,
               false <- id == unit.guid,
               lookup when is_function(lookup, 1) <- Map.get(world, :unit),
               %{} = target <- lookup.(id) do
            case primary_reach(cast.spell4, unit, target, world) do
              :ok -> {[target(@target_primary, target)], nil}
              why -> {[], why}
            end
          else
            _ -> {[], nil}
          end
      end

    # A spell often has several Spell4Telegraph rows: hit areas and decals for the client to draw.
    # Rows with TelegraphDamageFlags 0x40 are never drawn by the client; when an execution has any,
    # they are its hit areas and the rest are decals (Telekinetic Strike: one hidden row, two decals,
    # one hit). Without one, every row is a hit area. A unit is one target however many of an
    # execution's hit areas hold it (below), unless a script asks for every area. In a phase of a
    # multiphase cast, a row of every phase beside the phase's own rows is the lane they advance in, a
    # decal (Crushing Rush, #1999). See BezgelorWorld.Spell.TelegraphRows and
    # docs/research/2026-10-13-telegraph-rows.md.
    # Lanes a Proxy child hits with its own hidden row are that child's, not the cast's (Gamma Rays).
    hit_areas =
      telegraphs
      |> TelegraphRows.without_proxy_lanes(spell4_id_of(cast), phase)
      |> TelegraphRows.hit_areas(phase)

    telegraphed =
      for t <- hit_areas,
          candidate <-
            units_near(
              world,
              t.position,
              Telegraph.search_radius(t) + @search_margin,
              fn candidate ->
                candidate.guid != unit.guid and not FieldUnit.field_unit?(candidate) and
                  Unit.shown_to_caster?(candidate, unit) and
                  candidate.guid not in Map.get(cast, :spared, []) and
                  candidate.guid not in Map.get(cast, :reached, []) and
                  in_area?(cast, t, candidate) and not came_late?(cast, Map.get(cast, :step_at), candidate)
              end
            ),
          # (asked of the whole unit: the light one the search above looks at has no creature id)
          struck?(cast, candidate),
          do: {t, candidate.guid, target(@target_telegraph, candidate)}

    # The tick of an aura a unit always carries strikes players and units a player owns only (`aura_tick?/1`).
    telegraphed =
      if Map.get(cast, :aura_tick) == true,
        do: Enum.filter(telegraphed, fn {_t, guid, target} -> aura_strikes?(cast, guid, target.unit) end),
        else: telegraphed

    # "Yourself and ... party members" (Empowering Probes, Reverie, Void Pact): the client's data names these areas
    # (`AoeTargets.for_party?/1`). The caster has its own row flag. Checked before the places are given out, so a
    # nearer or worse hurt stranger takes none.
    telegraphed =
      if telegraphed != [] and Map.get(unit, :type) == :player and AoeTargets.for_party?(cast.spell4) do
        Enum.filter(telegraphed, fn {_t, _guid, target} -> Unit.party_member?(target.unit, unit, world) end)
      else
        telegraphed
      end

    # "Yourself or an ally" (Triage, Runic Healing, the Esper's banners): the caster is one of the units such an
    # area chooses from, the only one when nobody else is near (Spell.AoeTargets `counts_caster/2`, GitHub #2777).
    telegraphed =
      case hit_areas != [] and AoeTargets.counts_caster(cast.spell4, unit) do
        false ->
          telegraphed

        where ->
          own =
            for t <- hit_areas,
                where == :always or
                  Telegraph.inside?(t, flat_position(cast, t, unit.position), own_hit_radius(cast, unit)),
                do: {t, unit.guid, target(@target_telegraph, unit)}

          own ++ telegraphed
      end

    # The hit areas of one execution are one area: a unit inside several of them is one target
    # (NexusForever adds one per row). Paralytic Surge's square and cone (rows 2888, 2889) draw one
    # shape, and its tooltip deals its damage and Stun once and destroys the Stun row's dataBits03
    # interrupt armor (1 at tier 1): selected per row, a foe in both took both twice (issue 1559).
    telegraphed =
      # (`every_area:`, a script's: each hit area takes a unit inside it: Smashy's two 6 m circles struck
      # twice on retail footage, a tester, 2026-12-10)
      if Map.get(cast, :every_area, false),
        do: telegraphed,
        else: Enum.uniq_by(telegraphed, fn {_t, guid, _target} -> guid end)

    # The dash has already moved the caster. Check from the lane's start in every
    # phase, before a blocked ally can take a place or earn a cooldown reduction.
    # Blocked is an ally out of sight behind a step the dash cannot cross: a gentle
    # mound hides an ally too, but the Esper dashes over it (`Sight.steep?/3`).
    telegraphed =
      if once_per_cast_line?(cast.spell4) do
        from = line_start(unit, cast.spell4, cast).position

        Enum.filter(telegraphed, fn {_t, guid, target} ->
          to = target.unit.position

          guid == unit.guid or BezgelorWorld.Sight.clear?(world[:world_id], from, to) or
            not BezgelorWorld.Sight.steep?(world[:world_id], from, to)
        end)
      else
        telegraphed
      end

    telegraphed = Enum.map(telegraphed, fn {_t, _guid, target} -> target end)
    # Mortar Strike takes its primary in the centre, separately from the four
    # area slots. Its Tier 8 outer-ring proxy also names the primary role.
    {primary, telegraphed} =
      if Map.get(cast.spell4, :base_spell_id) == 25_653 and Map.get(unit, :type) == :player do
        {if(phase == 0, do: primary, else: []), Enum.reject(telegraphed, &(&1.unit.guid == cast.target_id))}
      else
        {primary, telegraphed}
      end

    in_hit_areas = MapSet.new(telegraphed, & &1.unit.guid)

    {primary, telegraphed} = pounce_targets(cast.spell4, cast.target_id, unit, primary, telegraphed)

    # An area spell takes at most its AoE target count of the units in its hit areas (Mending
    # Probes: "yourself and 4 allies"), the ones it is for, by its selection rule (Spell.AoeTargets).
    taken =
      cast
      |> AoeTargets.limit(unit, Enum.map(telegraphed, & &1.unit), &can_damage?/2)
      |> MapSet.new(& &1.guid)

    telegraphed = Enum.filter(telegraphed, &MapSet.member?(taken, &1.unit.guid))

    # The caster has one entry, its own (below): taken by the area, it is hit by the rows aimed at the telegraph too.
    {own, telegraphed} = Enum.split_with(telegraphed, &(&1.unit.guid == unit.guid))
    took_caster? = own != []

    # A cast placed at a point with no telegraph takes its "telegraph" targets by the spell's AoE
    # target constraints round the point (Spell.AoeTargets).
    # Not when the primary target was out of reach (`missed`): the foes round it are not hit either.
    circle =
      if telegraphs == [] and missed == nil and not Map.get(cast, :direct, false),
        do: circle_at_proxy_target(cast, unit, world)

    # A chain (Chain Lightning) goes on from the unit it hit to another one: that unit is not one of those its
    # circle chooses from, nor a telegraph target (`AoeTargets.chain?/1`).
    chain? = circle != nil and AoeTargets.chain?(cast.spell4)
    # Nor is it when the spell's own rows hit it beside the area: its count is of the others ("the target and 4 foes").
    circle =
      if circle != nil and (chain? or AoeTargets.counts_others?(cast.spell4)),
        do: Map.put(circle, :excluded_from_circle, cast.target_id),
        else: circle

    # A script's cast with `around: radius` and no telegraph (Wrathbone's Ground and Pound, whose rows hurt
    # "telegraph" targets with no shape and no AoE constraints) takes every foe within that radius of the caster.
    telegraphed =
      cond do
        Map.get(cast, :direct, false) ->
          []

        telegraphs != [] ->
          telegraphed

        Map.get(cast, :all_players, false) or (is_number(Map.get(cast, :around)) and is_tuple(Map.get(unit, :position))) ->
          near =
            cond do
              Map.get(cast, :all_players, false) ->
                all_players(world)

              Map.get(cast, :around_players, false) ->
                players_near(world, unit.position, cast.around)

              true ->
                units_near(world, unit.position, cast.around)
            end

          for candidate <- near,
              candidate.guid != unit.guid,
              not FieldUnit.field_unit?(candidate),
              candidate.guid not in Map.get(cast, :spared, []),
              can_damage?(candidate, unit),
              do: target(@target_telegraph, candidate)

        # A player's proxied cast with no telegraph takes the units round the unit it was cast at, the
        # unit itself being its primary target (below).
        circle != nil ->
          for u <- AoeTargets.select(circle, unit, world, &can_damage?/2),
              u.guid != cast.target_id,
              do: target(@target_telegraph, u)

        true ->
          Enum.map(
            cast |> round_caster(unit) |> AoeTargets.select(unit, world, &can_damage?/2) |> not_pulsed(cast),
            &target(@target_telegraph, &1)
          )
      end

    # A creature's spell with no telegraph at all whose effects aim at
    # "telegraph" targets (the Bruiser Bot's Crush: a channel proxying its hit,
    # targetFlags 4, no Spell4Telegraph row) hits its primary target: with no
    # shape there is nothing else it could mean. Designed (NexusForever would
    # hit nothing); players' spells keep the strict reading.
    # Not in a step in which the client draws none of the shapes of a spell that has some (`TelegraphRows.empty_step?/2`).
    primary =
      if telegraphs == [] and Map.get(unit, :type) == :creature and
           not TelegraphRows.empty_step?(spell4_id_of(cast), phase),
        do: Enum.map(primary, &%{&1 | flags: Bitwise.bor(@target_primary, @target_telegraph)}),
        else: primary

    # A creature's telegraphed cast whose rows aim at its primary target only together with the
    # telegraph (targetFlags 0x6, none at the primary target alone) hits that target only inside
    # a hit area: a player who left the XT-9 Probe's Laser Barrage circle (41187, drawn on them)
    # was hit anyway (issue 1964). Designed; NexusForever takes the primary target wherever it is.
    primary =
      if hit_areas != [] and Map.get(unit, :type) == :creature and
           primary_only_with_telegraph?(cast.spell4) do
        Enum.filter(primary, &MapSet.member?(in_hit_areas, &1.unit.guid))
      else
        primary
      end

    # (A field that a creature's ability lays has a row for its primary target alone as well, the look of the field: a target
    # who has left the circle is kept for that one, `outside?/2`.)
    primary =
      if hit_areas != [] and ground_harm?(cast),
        do: Enum.map(primary, &Map.put(&1, :outside, not MapSet.member?(in_hit_areas, &1.unit.guid))),
        else: primary

    # The unit that circle is round is inside it: it is hit by the rows aimed at the telegraph too.
    primary =
      if circle != nil and not chain?,
        do: Enum.map(primary, &%{&1 | flags: Bitwise.bor(&1.flags, @target_telegraph)}),
        else: primary

    # A bot's command (Blitz's, Barrage's) takes one foe of its lane, the closest: cast at the unit its button took,
    # that is the one, however near another stands. Blitz interrupts the target the bot leaps to (tooltip 281281).
    {primary, telegraphed} =
      if primary != [] and aimed_by_server?(cast, unit) and DesignedLinks.bot_command?(cast.spell4),
        do: {Enum.map(primary, &%{&1 | flags: Bitwise.bor(&1.flags, @target_telegraph)}), []},
        else: {primary, telegraphed}

    # Spells for "yourself or an ally" (Spell4TargetMechanic 4: Mind Over Body,
    # Phantasmal Armor) land on the caster unless an ally is targeted. That is a
    # press's rule: a cast the server aims at another unit (a proxy row's spell cast
    # at each unit it hit, a periodic proxy's tick, a script's cast) is for that unit,
    # and aimed at a foe it lands on no one. Blade-Wind's Lightning Strike proxies
    # his opening 63171 (mechanic 4) at the players under it: it held him 8.5 s.
    # Rows meant for the caster aim at it (targetFlags 0x1) and still reach it.
    {caster_flags, primary} =
      cond do
        not self_or_ally?(cast.spell4) or
            Enum.any?(primary, &SupportEffects.healable?(&1.unit, unit)) ->
          {@target_caster, primary}

        aimed_by_server?(cast, unit) ->
          {@target_caster, []}

        true ->
          {Bitwise.bor(@target_caster, @target_primary), []}
      end

    # A cast that names its own caster as the primary target (a pad's boost cast
    # on the rider, a self-buff the client aimed at itself): the caster is also
    # the primary target, so effect rows aimed at the primary target (the pad
    # boosts' UnitPropertyModifier with targetFlags 2) land on it. Without the
    # flag those rows had no target and were dropped. The flag only selects
    # rows: the client names its own guid on nearly every press (a Discharge
    # at a mob too), so it must not reach the wire, where 0x4 plays the
    # spell's hit reactions on the caster (`target_info_flags/3`).
    caster_target =
      if Map.get(cast, :target_id) == unit.guid and
           unit.guid not in Map.get(cast, :reached, []) and
           Bitwise.band(caster_flags, @target_primary) == 0,
         do: Map.put(target(Bitwise.bor(caster_flags, @target_primary), unit), :self_named, true),
         else: target(caster_flags, unit)

    caster_target =
      if took_caster?,
        do:
          caster_target
          |> Map.put(:flags, Bitwise.bor(caster_target.flags, @target_telegraph))
          |> Map.put(:taken_by_area, true),
        else: caster_target

    # The spell of a pad the rider stepped into (Zone.SpeedPads) whose rows aim at the units in its circle and which has
    # no Spell4Telegraph row (31082, the Primal Air Vortices of the Bloodtalon Perch): the pad's trigger is that circle
    # and the rider is in it.
    caster_target =
      if telegraphs == [] and Map.get(caster_target, :self_named, false) and
           SpeedPads.pad_spell?(spell4_id_of(cast)),
         do: Map.update!(caster_target, :flags, &Bitwise.bor(&1, @target_telegraph)),
         else: caster_target

    {[caster_target | primary] ++ telegraphed, missed}
  end

  # Pounce: the leap takes one foe; both landing spells share hidden circle 5691
  # (25 m), but their constraints and tooltip 385821 agree on 5 m, plus
  # the foe's hit radius, as `AoeTargets` reads such a range. The targeted
  # landing has four places in addition to its primary, the foe leapt to. That one
  # is held to the spell's range alone (`primary_reach/4`), not to the 5 m: a position
  # report sent before the leap can put the Stalker back at the start when it lands.
  # The creature the player has selected, or that the leap took, is a foe also when it is neutral.
  defp pounce_targets(%{base_spell_id: base} = spell, selected, %{type: :player} = caster, primary, area)
       when base in [26_865, 26_872, 55_762] do
    range = Store.spell4_aoe_target_constraints(spell.id)[:maxRange] || 0

    foe? = fn %{unit: target} ->
      can_damage?(target, caster) and
        (pounce_foe?(target, caster) or (target.guid == selected and target[:entity_type] != 5))
    end

    near? = fn %{unit: target} ->
      Telegraph.distance(caster.position, target.position) <= range + (target[:hit_radius] || 1.0)
    end

    if base == 55_762 do
      primary = Enum.filter(primary, foe?)
      others = Enum.reject(area, fn t -> Enum.any?(primary, &(&1.unit.guid == t.unit.guid)) end)
      {primary, Enum.filter(others, &(near?.(&1) and foe?.(&1)))}
    else
      {primary, Enum.filter(area, &(near?.(&1) and foe?.(&1)))}
    end
  end

  defp pounce_targets(_spell, _selected, _caster, primary, area), do: {primary, area}

  # A neutral bystander can be attackable without being a foe. One that some content asks
  # the player to kill is a foe, and so is a target dummy. PvP, duels and their pets already
  # passed the combat checks above.
  defp pounce_foe?(%{entity_type: 5}, _caster), do: false

  defp pounce_foe?(target, caster) do
    Faction.player_side?(target) or Map.get(target, :fighting?, false) or
      Faction.client_disposition(caster[:faction] || 166, target[:faction] || 166, caster[:reputation] || %{}) == :hostile or
      Faction.kill_target?(target[:creature_id]) or Faction.target_dummy?(target)
  end

  # A hostile primary target between a player and a creature, either way, is hit only within
  # the spell's reach, in the player's view of the creature and in line of sight (BezgelorWorld.Sight):
  # a creature does not hit a player who can't see it, and a player's cast doesn't land on a
  # creature out of its range. Checked at each execution; a hit the client times (a missile, a
  # swing) checks the line again when it lands (`on_impact/6`). So is a friend a path mission
  # counts by its tool (`Paths.counting_tool?/1`). Other pairs (allies, pets,
  # players in a duel) are as before. `:ok`, or why not.
  defp primary_reach(spell4, unit, target, world) do
    with true <- player_creature_pair?(unit, target),
         why when why != :ok <-
           BezgelorWorld.Sight.reaches(unit, target, spell4, Map.get(world, :world_id)),
         false <- why == :no_line_of_sight and Missile.vehicle_speed(unit, spell4.id) != nil,
         true <- can_damage?(target, unit) or BezgelorData.Paths.counting_tool?(spell4.id) do
      Logger.debug(
        "[Spell] #{unit.type} #{unit.guid} spell4 #{spell4.id}: primary target #{target.guid} not hit (#{inspect(why)})"
      )

      why
    else
      _ -> :ok
    end
  end

  # A player and a creature, either way round.
  defp player_creature_pair?(unit, target),
    do:
      {Map.get(unit, :type), Map.get(target, :type)} in [
        {:creature, :player},
        {:player, :creature}
      ]

  @doc """
  Is target `t` (`%{flags, unit}`) of a cast by `caster_unit` a targeted hit, one that lands only
  in line of sight (`BezgelorWorld.Sight`): the cast's primary target, a player and a creature
  hostile to each other? A telegraph's targets are not. (A hit of a creature's own activate
  spell, cast on it by a player, is not checked again as it lands: `own_use?/3`.)
  """
  @spec targeted_hit?(map(), map()) :: boolean()
  def targeted_hit?(%{flags: flags, unit: target}, caster_unit),
    do:
      Bitwise.band(flags, @target_primary) != 0 and target.guid != caster_unit.guid and
        player_creature_pair?(caster_unit, target) and can_damage?(target, caster_unit)

  # A player whose targeted hit the terrain kept from its target is told so: Caster_Needs_LoS,
  # which the client shows as "Your target must be within line of sight". No client cast id:
  # the cast was confirmed already, and an id would drop the pending cast it names
  # (0x1405a5010). A creature's caster has no one to tell.
  defp out_of_sight(:no_line_of_sight, unit, spell4_id), do: line_of_sight_result(unit, spell4_id)
  defp out_of_sight(_why, _unit, _spell4_id), do: []

  # A player whose use of a unit found it out of reach as the cast went off is told so. The use can still
  # count: `activation_actions/5` does not ask whether the unit was reached.
  defp use_too_far({:out_of_range, _, _}, %{type: :player}, %{activate_unit: unit_id, spell4: spell4})
       when is_integer(unit_id) and unit_id > 0,
       do: [cast_result(0, spell4.id, @cast_result_target_range_max)]

  defp use_too_far(_why, _unit, _cast), do: []

  defp line_of_sight_result(%{type: :player}, spell4_id),
    do: [cast_result(0, spell4_id, @cast_result_caster_needs_los)]

  defp line_of_sight_result(_unit, _spell4_id), do: []

  @target_mechanic_self_or_ally 4

  # A creature's spell whose target mechanic is the caster itself (Spell4TargetMechanics targetType 2: the
  # tooltip's "Self", a Lashing Horror's Slashing Frenzy 39866, Tainted Frenzy 72400, Fetid Gnash 72401) names the
  # caster as its primary target. The client draws a TelegraphDamage row with targetTypeFlags 0 (Slashing Frenzy's
  # cone 2310) on the primary target: with the victim named, the horror's cone stood on the player, pointing away
  # from the horror (a community tester's screenshot, 2026-12-13).
  @target_type_self 2

  defp self_cast?(%{type: :creature}, spell4), do: Store.spell4_target_type(spell4) == @target_type_self
  defp self_cast?(_unit, _spell4), do: false

  @doc "Is Spell4 `spell4_id` for \"yourself or an ally\" (Spell4Base target mechanic 4)?"
  @spec self_or_ally_spell?(non_neg_integer()) :: boolean()
  def self_or_ally_spell?(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, spell4} -> self_or_ally?(spell4)
      _ -> false
    end
  end

  defp self_or_ally?(%{base_spell_id: base}) do
    case Store.get_spell4_base(base) do
      {:ok, entry} -> Map.get(entry, :spell4TargetMechanicId) == @target_mechanic_self_or_ally
      :error -> false
    end
  end

  defp self_or_ally?(_spell4), do: false

  # Every effect row of the spell that aims at the primary target (0x2) aims at the telegraph
  # (0x4) too, and at least one does.
  defp primary_only_with_telegraph?(%{id: id}) do
    rows =
      for row <- Store.get_spell4_effects(id),
          Bitwise.band(Map.get(row, :targetFlags, 0) || 0, @target_primary) != 0,
          do: Map.get(row, :targetFlags, 0) || 0

    rows != [] and Enum.all?(rows, &(Bitwise.band(&1, @target_telegraph) != 0))
  end

  defp primary_only_with_telegraph?(_spell4), do: false

  # Every effect row of the spell is a threat row (ThreatModification 46, ThreatTransfer 47) aimed at its
  # telegraph targets (0x4), and there is at least one: the spell is written for the units round its
  # point (`round_caster/2`).
  defp threat_rows_only?(%{id: id}) do
    rows = Store.get_spell4_effects(id)

    rows != [] and
      Enum.all?(rows, fn row ->
        effect_type(row) in [@effect_threat_modification, @effect_threat_transfer] and
          Bitwise.band(Map.get(row, :targetFlags, 0) || 0, @target_telegraph) != 0
      end)
  end

  defp threat_rows_only?(_spell4), do: false

  # A cast the server made at a unit other than its caster (as `primary_target/2` reads it).
  defp aimed_by_server?(%{user_initiated: false, target_id: id}, %{guid: guid}),
    do: is_integer(id) and id > 0 and id != guid

  defp aimed_by_server?(_cast, _unit), do: false

  defp target(flags, unit), do: %{flags: flags, unit: unit, effects: []}

  defp units_near(world, position, radius) do
    case Map.get(world, :units_near) do
      fun when is_function(fun, 2) -> fun.(position, radius)
      _ -> []
    end
  end

  # Every player in the world (its `players`), wherever they stand.
  defp all_players(world) do
    case Map.get(world, :players) do
      fun when is_function(fun, 0) -> fun.()
      _ -> []
    end
  end

  # The zone's lightweight units omit :type. Use its player list for
  # player-only effects (Tempest), avoiding a full scan of nearby creatures.
  defp players_near(%{players: players}, position, radius) when is_function(players, 0),
    do: Enum.filter(players.(), &(Telegraph.distance(position, &1.position) <= radius))

  defp players_near(world, position, radius),
    do: Enum.filter(units_near(world, position, radius), &(Map.get(&1, :type) == :player))

  # The units near `position` that `keep?` takes. `keep?` reads only a unit's guid, position, hit
  # radius, field-unit flag and whom it is there for, so a world with `units_near_where` (the zone's) can answer it before
  # building each creature's whole unit; otherwise `units_near` filtered, the same units in order.
  defp units_near(world, position, radius, keep?) do
    case Map.get(world, :units_near_where) do
      fun when is_function(fun, 3) -> fun.(position, radius, keep?)
      _ -> world |> units_near(position, radius) |> Enum.filter(keep?)
    end
  end

  # A player's cast that selected no target for one of its damage or heal effects: the debug log
  # then says the spell4 id and how many targets each effect of that execution selected (0
  # included), which tells a cast that went off at nothing from one whose damage was dropped
  # later.
  defp log_zero_targets(spell4, unit, targets, phase, emm, {telegraphs, world}) do
    if Map.get(unit, :type) == :player and Logger.compare_levels(Logger.level(), :debug) != :gt do
      counts =
        spell4.id
        |> Store.get_spell4_effects()
        |> Enum.filter(&(CastMethod.runs_in_phase?(spell4.id, &1, phase) and Vital.emm_applies?(&1, emm)))
        |> Enum.map(fn effect ->
          selected =
            Enum.count(targets, &(Bitwise.band(&1.flags, Map.get(effect, :targetFlags, 0)) != 0))

          {effect, selected}
        end)

      if Enum.any?(counts, fn {effect, selected} ->
           selected == 0 and Map.get(effect, :effectType) in [@effect_damage, @effect_heal]
         end) do
        per_effect =
          Enum.map_join(counts, ", ", fn {effect, selected} ->
            "#{Map.get(effect, :id, 0)}:#{Map.get(effect, :effectType, 0)}:#{selected}"
          end)

        Logger.debug(
          "[Spell] spell4 #{spell4.id} selected no target for a damage or heal effect " <>
            "(effect:id:type:targets #{per_effect}); #{aim_note(unit, telegraphs, world)}"
        )
      end
    end
  end

  # A `flat` cast measures a unit as if it stood at the telegraph's own height.
  defp flat_position(%{flat: true}, %{position: {_, y, _}}, {x, _, z}), do: {x, y, z}
  defp flat_position(_cast, _t, position), do: position

  # Where the caster stood and faced, and the nearest unit it could have hurt within
  # the search radius of the execution's shapes, with its distance and its angle off
  # the caster's facing (bez-vnq: a cone that missed because the server's yaw was stale).
  defp aim_note(unit, telegraphs, world) do
    {x, y, z} = unit.position
    yaw = yaw(unit)
    radius = Enum.reduce(telegraphs, 0.0, &max(&2, Telegraph.search_radius(&1))) + @search_margin

    nearest =
      nearest_unit(
        world,
        unit.position,
        radius,
        &(&1.guid != unit.guid and can_damage?(&1, unit))
      )

    where = "caster at (#{fmt(x)}, #{fmt(y)}, #{fmt(z)}) yaw #{fmt(yaw)}"

    case nearest do
      nil ->
        where <> ", no hostile unit within #{fmt(radius)} m"

      target ->
        off = Telegraph.angle_to(unit.position, target.position) - yaw
        degrees = :math.atan2(:math.sin(off), :math.cos(off)) * 180 / :math.pi()

        where <>
          ", nearest hostile #{target.guid} at #{fmt(Telegraph.distance(unit.position, target.position))} m, " <>
          "#{fmt(degrees)} deg off facing"
    end
  end

  # The nearest unit near `position` that `accept?` takes: a world with `nearest_where` (the zone's) finds it
  # without building every unit; otherwise the nearest of `units_near` filtered.
  defp nearest_unit(world, position, radius, accept?) do
    case Map.get(world, :nearest_where) do
      fun when is_function(fun, 3) ->
        fun.(position, radius, accept?)

      _ ->
        world
        |> units_near(position, radius)
        |> Enum.filter(accept?)
        |> Enum.min_by(&Telegraph.distance(position, &1.position), fn -> nil end)
    end
  end

  defp fmt(n), do: :erlang.float_to_binary(n / 1, decimals: 1)

  # Does a player's execution strike a hostile unit: a damage, transference or proxy row of its
  # phase reaching a selected unit the player can damage? The zone puts a player in combat on its
  # next creature tick (up to 250 ms) after a creature takes it on, so the execution that opened a
  # fight saw its caster out of combat, and so did the casts it set off: an Engineer's first Pulse
  # Blast at a new creature, and a Flak Cannon's first shot, built no Volatility ("Add N
  # Volatility", InCombat 903).
  # One that strikes nothing (a blast at the air) leaves the caster as the zone has it.
  #
  # Smackdown's hit (69574) and its counter (78236, InCombat 903) are two Proxy rows of one cast, due together: the
  # counter is no cast of the hit's, and a Smackdown that opened the fight was not counted (`just_struck?/3`).
  @striking_effects [@effect_damage, 0x0C, @effect_transference, @effect_proxy]

  # Two creature ticks (250 ms each): the zone has the player in combat by then, or the strike began no fight.
  @struck_ms 500

  defp just_struck?(%{struck_at: at}, %{type: :player}, now) when is_integer(at), do: now - at < @struck_ms
  defp just_struck?(_caster, _unit, _now), do: false

  defp strikes?(%{type: :player, in_combat?: true}, _spell4, _targets, _phase, _emm), do: false

  defp strikes?(%{type: :player} = unit, spell4, targets, phase, emm) do
    rows =
      spell4.id
      |> Store.get_spell4_effects()
      |> Enum.filter(fn row ->
        Map.get(row, :effectType) in @striking_effects and CastMethod.runs_in_phase?(spell4.id, row, phase) and
          Vital.emm_applies?(row, emm)
      end)

    hostile =
      if rows == [], do: [], else: for(t <- targets, strikable?(t.unit, unit), do: t.flags)

    Enum.any?(rows, fn row ->
      Enum.any?(hostile, &(Bitwise.band(Map.get(row, :targetFlags, 0) || 0, &1) != 0))
    end)
  end

  defp strikes?(_unit, _spell4, _targets, _phase, _emm), do: false

  # A unit other than the caster that it can damage. A unit without the fields that tells (an
  # activation target the caller only gave a position) is not.
  defp strikable?(%{guid: guid}, %{guid: guid}), do: false

  defp strikable?(%{entity_type: _, alive?: _, health: _} = target, unit),
    do: can_damage?(target, unit)

  defp strikable?(_target, _unit), do: false

  # Run every effect row on its targets. Returns the targets with their effect
  # results, the actions (combat logs, damage) and the spells proxied to the caster.
  defp execute_effects(spell4, caster_unit, targets, world, params) do
    params = Map.put(params, :spell4, spell4)
    phase = Map.get(params, :phase, -1)
    emm = Map.get(params, :emm)

    if(params[:visual_only], do: [], else: Store.get_spell4_effects(spell4.id))
    |> CarriedBuffs.rows(params[:carried_rows])
    # A multiphase execution runs its phase's effects (Whiplash's slashes strike in their first phase
    # only: `CastMethod.once_on_primary?/2`); an EMM spend picks among the effects by how much it spent.
    |> Enum.filter(&(CastMethod.runs_in_phase?(spell4.id, &1, phase) and Vital.emm_applies?(&1, emm)))
    |> Enum.reject(&(Map.get(params, :field_over, false) and CastMethod.ends_with_channel?(&1) and AuraEffects.lasting?(&1)))
    |> Enum.flat_map(&field_row(&1, spell4, Map.get(params, :field)))
    |> Enum.map(
      &(&1
        |> SpellModification.effect(caster_unit)
        |> bound_periodic_damage(spell4)
        |> cap_duration(Map.get(params, :aura_duration_ms))
        |> pulse_row(spell4, caster_unit)
        |> ally_listener_row(caster_unit))
    )
    |> then(fn rows ->
      Enum.reduce(
        rows,
        {mark_second_entry(targets, rows), [], []},
        &run_row(&1, rows, spell4, caster_unit, &2, world, params)
      )
    end)
  end

  # The primary target that stands in the cast's area is listed twice, once for each role. A row aimed at both roles
  # takes it once: Flash Bang's Damage and Blind rows (110720, 110721, targetFlags 0x6) hit a lone foe twice and took 2
  # interrupt armor for the tooltip's 1 (GitHub #2911). Its entry as the primary target takes the row, marked
  # `:in_area` for the row, and one entry as an area target sits the row out. Of two damage rows, one for each role
  # (Bio Shell 55347, Target Acquisition 38093), it takes its own (`run_beside_own_row/7`).
  defp run_row(row, rows, spell4, caster_unit, {targets, _actions, _proxies} = acc, world, params) do
    case takes_own_row(row, rows, targets, caster_unit) do
      [] -> run_row_once(row, spell4, caster_unit, acc, world, params)
      own -> run_beside_own_row(row, own, spell4, caster_unit, acc, world, params)
    end
  end

  # A damage row for the area alone, run without the primary targets that take a damage row of their own (`own`, their
  # guids): their place in the area sits the row out.
  defp run_beside_own_row(row, own, spell4, caster_unit, {targets, actions, proxies}, world, params) do
    held =
      for {%{flags: flags, unit: %{guid: guid}}, index} <- Enum.with_index(targets),
          guid in own and Bitwise.band(flags, @target_telegraph) != 0,
          do: {index, flags}

    out =
      Enum.reduce(held, targets, fn {index, flags}, ts ->
        List.update_at(ts, index, &%{&1 | flags: Bitwise.band(flags, Bitwise.bnot(@target_telegraph))})
      end)

    {targets, actions, proxies} = run_effect(row, spell4, caster_unit, {out, actions, proxies}, world, params)

    {Enum.reduce(held, targets, fn {index, flags}, ts -> List.update_at(ts, index, &%{&1 | flags: flags}) end), actions,
     proxies}
  end

  # The primary targets that sit out `row`, a damage row of a player's cast aimed at the area alone, for a damage row
  # aimed at the primary target alone: one of the same moment (delayTime and tickTime) whose conditions hold. Retail
  # logs show one hit in every landing of Bio Shell and in 1,722 of 1,898 of Target Acquisition, whose others have no
  # second hit of its own row's strength (docs/design/designed-values.md). Its own row decides: missed or immune, the area's does not make up for it. When
  # its conditions fail, the area's row lands. Rows of other effect types are not a pair, and both land. A creature's
  # cast keeps both rows: no log says which of the two its primary target takes.
  defp takes_own_row(row, rows, targets, %{type: :player} = caster_unit) do
    own = if damage_row_for?(row, @target_telegraph), do: Enum.filter(rows, &own_row?(&1, row, caster_unit)), else: []

    for %{flags: flags, unit: %{guid: guid}} = target <- targets,
        Bitwise.band(flags, @target_primary) != 0,
        Enum.any?(own, &target_apply?(&1, target, targets, caster_unit)),
        do: guid
  end

  defp takes_own_row(_row, _rows, _targets, _caster_unit), do: []

  defp own_row?(own, row, caster_unit),
    do: damage_row_for?(own, @target_primary) and moment(own) == moment(row) and caster_apply?(own, caster_unit)

  # A damage row aimed at `role` and not at the other of the primary target and the area.
  defp damage_row_for?(row, role),
    do:
      Map.get(row, :effectType) in @damage_types and
        Bitwise.band(Map.get(row, :targetFlags) || 0, Bitwise.bor(@target_primary, @target_telegraph)) == role

  defp moment(row), do: {Map.get(row, :delayTime) || 0, Map.get(row, :tickTime) || 0}

  defp run_row_once(row, spell4, caster_unit, {targets, actions, proxies} = acc, world, params) do
    case listed_twice(targets, Map.get(row, :targetFlags) || 0) do
      [] ->
        run_effect(row, spell4, caster_unit, acc, world, params)

      pairs ->
        once =
          Enum.reduce(pairs, targets, fn {primary, area}, ts ->
            ts
            |> List.update_at(primary, &Map.put(&1, :in_area, true))
            |> List.update_at(area, &%{&1 | flags: 0})
          end)

        {targets, actions, proxies} =
          run_effect(row, spell4, caster_unit, {once, actions, proxies}, world, params)

        restored =
          Enum.reduce(pairs, targets, fn {primary, area}, ts ->
            ts
            |> List.update_at(primary, &Map.delete(&1, :in_area))
            |> List.update_at(area, &%{&1 | flags: @target_telegraph})
          end)

        {restored, actions, proxies}
    end
  end

  # The units a row aimed at `row_flags` would take both as the primary target and as an area target: the indexes of the
  # two entries.
  defp listed_twice(targets, row_flags) do
    if Bitwise.band(row_flags, @target_telegraph) == 0 do
      []
    else
      for {%{flags: flags, unit: %{guid: guid}}, primary} <- Enum.with_index(targets),
          Bitwise.band(flags, @target_primary) != 0 and Bitwise.band(flags, row_flags) != 0,
          area = Enum.find_index(targets, &(&1.flags == @target_telegraph and &1.unit.guid == guid)),
          do: {primary, area}
    end
  end

  # Where a damage row hits the primary target that stands in the cast's area and another lands on it as one of the
  # area's units too (`run_row/7`: rows of different moments), the area's hit says so (`source()` `:landed_again?`): the
  # AMPs that count hits take the two for one (`Spell.Procs`).
  defp mark_second_entry(targets, rows) do
    primary =
      if Enum.any?(rows, &primary_damage_row?/1),
        do: for(%{flags: @target_primary, unit: %{guid: guid}} <- targets, do: guid),
        else: []

    Enum.map(targets, fn
      %{flags: @target_telegraph, unit: %{guid: guid} = unit} = target ->
        if guid in primary, do: %{target | unit: Map.put(unit, :landed_again?, true)}, else: target

      target ->
        target
    end)
  end

  defp primary_damage_row?(row),
    do:
      Map.get(row, :effectType) in @damage_types and
        Bitwise.band(Map.get(row, :targetFlags) || 0, @target_primary) != 0

  # A field's rows at one of its ticks (`field_step/2`): a periodic Damage or Transference row strikes once; a periodic
  # Proxy row aimed at the units in its telegraphs casts its spell (dataBits01) once at each; another row aimed
  # at the units in its telegraphs that would last the spell (flag 0x2, no durationTime: Afflicted Soil's snare) lasts
  # two ticks, so it holds while the unit stands in the field and runs out soon after it leaves; the rows aimed
  # elsewhere (the caster's Fluff) run at the first tick only.
  defp field_row(row, _spell4, nil), do: [row]

  defp field_row(row, spell4, %{tick: tick, again: again?}) do
    telegraph? = Bitwise.band(Map.get(row, :targetFlags) || 0, @target_telegraph) != 0

    lasting? =
      (Map.get(row, :durationTime) || 0) == 0 and
        Bitwise.band(Map.get(row, :flags) || 0, 0x2) != 0

    cond do
      periodic_damage_row?(row) or probe_tick?(row, spell4) -> [Map.put(row, :tickTime, 0)]
      periodic_area_proxy?(row) -> [Map.merge(row, %{dataBits00: row.dataBits01, dataBits01: 0, tickTime: 0})]
      not telegraph? and again? -> []
      telegraph? and lasting? and tick > 0 -> [Map.put(row, :durationTime, 2 * tick)]
      true -> [row]
    end
  end

  # A row with a time of its own ends with the field that put it on (`check_field/6`: Portable Black Hole's Tier 4 mark).
  defp cap_duration(effect, ms) when is_integer(ms) and ms > 0 do
    case Map.get(effect, :durationTime) do
      duration when is_integer(duration) and duration > ms -> Map.put(effect, :durationTime, ms)
      _ -> effect
    end
  end

  defp cap_duration(effect, _ms), do: effect

  @endless_duration 0xFFFF_FFFF

  @doc """
  A damage row of `spell4` as an execution runs it (`run_effect/6` after this).

  A field's periodic damage lasts the field (`AuraEffects.bounded/2`): the Damage and
  Transference rows with a tickTime, no durationTime and flag 0x2 of a spell with a duration
  (519 rows, 81 of player abilities, all of the Aura cast method: Telekinetic Storm 7 s,
  Pyrokinetic Flame 6 s, Unsteady Miasma 3 s). Without a durationTime the row was taken for an
  instant hit and struck once. Designed: a spell of endless duration (0xFFFFFFFF, 158 rows)
  keeps its single hit rather than tick for good.
  """
  @spec bound_periodic_damage(map(), map()) :: map()
  def bound_periodic_damage(effect, spell4) do
    if Map.get(effect, :effectType) in [@effect_damage, @effect_transference] and
         (Map.get(effect, :tickTime) || 0) > 0 and
         (Map.get(spell4, :duration) || 0) < @endless_duration,
       do: AuraEffects.bounded(effect, spell4),
       else: effect
  end

  # A periodic Proxy row aimed at the units in the spell's telegraphs, lasting the spell (flag 0x2), of a spell of
  # endless duration: each execution proxies its spell (dataBits01) once at every unit then in the telegraphs, like
  # an instant Proxy row, instead of leaving an endless aura on them. A script holds such a spell on with `repeat_ms`
  # at the row's tickTime, and each repeat finds the units in the area anew (Wrathbone's Magma Shards: 77004 ticks
  # Magma Shard 77006 every 0.5 s on whoever stands in the shard's 2 m circle; Fragment Zero's defence beams: 78327
  # casts 78328 every 0.25 s in a 3 m circle). As an aura, the shard's circle left the tick on everyone it touched
  # once, for good, however far they ran (playtest, 2026-12-09). Designed, as the endless spells' periodic Damage
  # rows keep their single hit (`bound_periodic_damage/2`). Only a held cast
  # (`repeat_ms`, `params.held`) is rewritten: 117 endless spells of other content carry such a row (Skullcano's
  # Molten Torrent 39391, class spells), and those keep what they did before (review of 2026-12-12).
  defp held_area_proxy(effect, spell4, params) do
    if params[:held] == true and Map.get(effect, :effectType) == @effect_proxy and (Map.get(effect, :tickTime) || 0) > 0 and
         Bitwise.band(Map.get(effect, :flags) || 0, 0x2) != 0 and
         Bitwise.band(Map.get(effect, :targetFlags) || 0, @target_telegraph) != 0 and
         (Map.get(effect, :durationTime) || 0) == 0 and (Map.get(spell4, :duration) || 0) == @endless_duration and
         (Map.get(effect, :dataBits01) || 0) > 0,
       do: Map.merge(effect, %{dataBits00: effect.dataBits01, dataBits01: 0, tickTime: 0}),
       else: effect
  end

  # A player's spell that lasts until removed (an AMP's augment spell) with a periodic Proxy row
  # aimed at telegraph targets and AoE target constraints: Danger Zone 58912 ("While within 8m of
  # a foe gain an Empower", every 500 ms, constraints 299: 5 foes within 8 m), the Warrior's
  # Fortitude 59166, No Escape 59121 and Recklessness 59122 (the item special Speed Burst 82165
  # has the same shape). The spell is put on its caster once, when no foe is near, so its telegraph
  # took no unit and the row never ran. Designed (docs/design/designed-values.md, "A lasting spell's periodic Proxy at the
  # units round its holder"): the row goes on the caster (`:pulse`), and each tick casts its spell
  # at the units the constraints take round the caster then (`pulse_targets/4`).
  defp pulse_row(row, %{duration: @endless_duration} = spell4, %{type: :player}) do
    flags = Map.get(row, :targetFlags, 0) || 0

    with @effect_proxy <- Map.get(row, :effectType),
         true <- (Map.get(row, :tickTime) || 0) > 0,
         true <-
           Bitwise.band(flags, @target_telegraph) != 0 and
             Bitwise.band(flags, @target_caster) == 0,
         %{maxRange: max} when is_number(max) and max > 0 <-
           Store.spell4_aoe_target_constraints(spell4.id) do
      row |> Map.put(:targetFlags, @target_caster) |> Map.put(:pulse, true)
    else
      _ -> row
    end
  end

  defp pulse_row(row, _spell4, _caster_unit), do: row

  @doc """
  The units a tick of a pulse (a periodic Proxy row put on its caster, `:pulse`) casts its
  spell at: the units `spell4`'s AoE target constraints take round `caster_unit` now (foes, by
  the spell's disposition, `Spell.AoeTargets`), that meet the row's target prerequisite
  (dataBits07) with the caster as the other unit, at most dataBits04 of them; none when the
  caster misses the row's caster prerequisite (dataBits06).
  """
  @spec pulse_targets(map(), map(), map(), world()) :: [map()]
  def pulse_targets(effect, spell4, %{position: {_, _, _} = at} = caster_unit, world) do
    if Prerequisite.met?(Map.get(effect, :dataBits06, 0), caster_unit) do
      %{ground_position: at, spell4: spell4}
      |> AoeTargets.select(caster_unit, world, &can_damage?/2)
      |> Enum.filter(&proxy_target_holds?(Map.get(effect, :dataBits07, 0), &1, caster_unit))
      |> then(fn units ->
        case proxy_limit(effect) do
          :infinity -> units
          n -> Enum.take(units, n)
        end
      end)
    else
      []
    end
  end

  def pulse_targets(_effect, _spell4, _caster_unit, _world), do: []

  # The Medic AMP Emergency (58932, "When an ally within 15m of you takes damage ..."): its Proc row
  # 147326 is aimed at the telegraph targets of a spell that lasts until removed and is cast once, when
  # the AMP goes on. The allies who stood there then kept the proc for good, however far they went, and
  # nobody who came later got it. The row goes on the caster (`:ally_listener`), where it listens for
  # nothing, and the zone keeps its proc on the allies in range (`Zone.AllyListeners`). Only this row:
  # the other lasting Proc rows aimed at telegraph targets are not AMPs'.
  @ally_listener_rows [147_326]

  defp ally_listener_row(%{id: id} = row, %{type: :player}) when id in @ally_listener_rows,
    do: Map.merge(row, %{targetFlags: @target_caster, ally_listener: true})

  defp ally_listener_row(row, _caster_unit), do: row

  @doc """
  The units an ally listener's proc belongs on now: the ones `spell4`'s AoE target constraints take
  round `caster_unit` (`Spell.AoeTargets`; never the caster), none while it is dead.
  """
  @spec ally_listener_targets(map(), map(), world()) :: [map()]
  def ally_listener_targets(spell4, %{position: {_, _, _} = at, health: health} = caster, world)
      when health > 0,
      do:
        AoeTargets.select(
          %{ground_position: at, spell4: spell4},
          caster,
          world,
          &can_damage?/2
        )

  def ally_listener_targets(_spell4, _caster_unit, _world), do: []

  @doc """
  Run one Spell4Effects row of `spell4` on the selected `targets` (as
  `execute/5` does for each row): the effect dispatch, without a zone.
  `acc` is `{targets, actions, proxies}`: the targets (`%{flags, unit,
  effects}`, the flags saying which of the row's targetFlags each matches),
  the actions so far and the proxied casts so far; returns it updated. A row
  no handler takes returns `acc` unchanged (the semantic registry's
  generalisation test, `test/semantics/generalisation_test.exs`, runs every
  row through this).
  """
  @spec run_effect(map(), map(), map(), {list(), list(), list()}, world(), map()) ::
          {list(), list(), list()}
  def run_effect(
        effect,
        spell4,
        caster_unit,
        {targets, actions, proxies} = acc,
        world \\ %{},
        params \\ %{}
      ) do
    effect = held_area_proxy(effect, spell4, params)
    flags = Map.get(effect, :targetFlags, 0)
    type = Map.get(effect, :effectType, 0)

    # SpellEffectImmunity and SpellImmunity (Spell.AuraEffects): a target immune to the row's
    # effect type, or to its spell (`spell_immune?/3`), is left out of it (its flags cleared for
    # this row only); a damage row shows it immune.
    case for(
           {t, i} <- Enum.with_index(targets),
           Bitwise.band(t.flags, flags) != 0,
           outside?(t, flags) or immune?(t.unit, type, caster_unit) or spell_immune?(t.unit, spell4, caster_unit),
           do: i
         ) do
      [] ->
        dispatch_effect(effect, spell4, caster_unit, acc, world, params)

      immune ->
        masked =
          Enum.reduce(immune, targets, fn i, ts -> List.update_at(ts, i, &%{&1 | flags: 0}) end)

        logs =
          if type in @damage_types,
            do:
              for(
                i <- immune,
                t = Enum.at(targets, i),
                not outside?(t, flags),
                do: immune_log(caster_unit, t.unit, spell4)
              ),
            else: []

        {after_targets, actions, proxies} =
          dispatch_effect(
            effect,
            spell4,
            caster_unit,
            {masked, actions ++ logs, proxies},
            world,
            params
          )

        restored =
          Enum.reduce(immune, after_targets, fn i, ts ->
            List.update_at(ts, i, &%{&1 | flags: Enum.at(targets, i).flags})
          end)

        {restored, actions, proxies}
    end
  end

  # The target of a creature's field who had left its circle: no row the telegraph takes part in is for them.
  defp outside?(target, flags),
    do: Map.get(target, :outside, false) and Bitwise.band(flags, @target_telegraph) != 0

  # Immune to the effect type: an aura of SpellEffectImmunity on the unit (`:effect_immunities`,
  # Spell.Unit), against effects from anyone but the unit itself (designed: a boss's
  # "Immune to CCStates" does not stop its own Moment of Opportunity).
  defp immune?(unit, type, caster_unit),
    do:
      unit.guid != caster_unit.guid and
        MapSet.member?(Map.get(unit, :effect_immunities) || MapSet.new(), type)

  @doc """
  Is `unit` immune to `spell4` (a SpellImmunity aura, `:spell_immunities`, `Spell.AuraEffects`)
  when `caster_unit` casts it? Selector 0 names the Spell4, 1 its Spell4Base, 2 a spell group
  it is in. Not against the unit's own spells.
  """
  @spec spell_immune?(map(), map(), map()) :: boolean()
  def spell_immune?(unit, spell4, caster_unit) do
    case Map.get(unit, :spell_immunities) do
      [_ | _] = immunities when unit.guid != caster_unit.guid ->
        Enum.any?(immunities, &spell_matches?(&1, spell4))

      _ ->
        false
    end
  end

  defp spell_matches?({0, id}, spell4), do: spell4.id == id
  defp spell_matches?({1, id}, spell4), do: Map.get(spell4, :base_spell_id) == id
  defp spell_matches?({2, group}, spell4), do: group in Store.get_spell4_groups(spell4.id)
  defp spell_matches?(_immunity, _spell4), do: false

  # CombatLogImmune: the client shows the hit as immune.
  defp immune_log(caster_unit, victim, spell4) do
    log =
      encode(%ServerCombatLog{
        entry:
          {:immune,
           %{
             cast_data: %{
               caster_id: caster_unit.guid,
               target_id: victim.guid,
               spell4_id: spell4.id,
               combat_result: @combat_result_avoid
             }
           }}
      })

    {:to_all, :server_combat_log, log}
  end

  defp lethal_stealth_crit?(%{lethal_crit_group: group} = params, spell4)
       when is_integer(group) do
    group in Store.get_spell4_groups(spell4.id) or
      group in Store.get_spell4_groups(Map.get(params, :root_spell4_id, spell4.id))
  end

  defp lethal_stealth_crit?(_params, _spell4), do: false

  defp dispatch_effect(effect, spell4, caster_unit, {targets, actions, proxies}, world, params) do
    random = Map.get(world, :random)
    # The cast its chain began with names a hit's spell for the procs (`source()`).
    calc_opts =
      [
        root_spell4_id: Map.get(params, :root_spell4_id, 0),
        cast_root: Map.get(params, :cast_root),
        attack: Map.get(params, :attack),
        periodic_origin: Map.get(params, :periodic_origin, false),
        lethal_stealth_crit: lethal_stealth_crit?(params, spell4),
        forced_crit: Map.get(params, :forced_crit, false),
        death_save: Map.get(params, :death_save, false),
        opener: Map.get(params, :opener)
      ] ++
        if(random, do: [random: random], else: []) ++
        if(Map.get(params, :target_position), do: [target_position: params.target_position], else: [])

    support_effects = SupportEffects.types()
    flags = Map.get(effect, :targetFlags, 0)
    type = Map.get(effect, :effectType, 0)
    EffectCoverage.record(effect)

    cond do
      type == @effect_support_stuck ->
        free? = Map.get(effect, :dataBits00, 0) != 0

        stuck =
          for %{unit: %{type: :player, guid: guid}, flags: target_flags} <- targets,
              Bitwise.band(target_flags, flags) != 0,
              do: {:support_stuck, guid, free?}

        {targets, actions ++ stuck, proxies}

      type in [
        @effect_teleport,
        @effect_rapid_transport,
        @effect_housing_teleport,
        @effect_housing_escape
      ] ->
        effect_id = next_effect_id(world)

        targets
        |> Enum.with_index()
        |> Enum.reduce({targets, actions, proxies}, fn {t, index}, acc ->
          if Bitwise.band(t.flags, flags) != 0,
            do: apply_travel_effect(type, effect, effect_id, t, index, params, acc),
            else: acc
        end)

      # A SummonVehicle the rule does not allow (summon_vehicle_ok?/1) is ignored, as before it was handled.
      type == @effect_summon_vehicle and not summon_vehicle_ok?(effect) ->
        {targets, actions, proxies}

      type in [
        @effect_summon_mount,
        @effect_summon_vehicle,
        @effect_unlock_mount,
        @effect_give_schematic
      ] ->
        effect_id = next_effect_id(world)

        targets
        |> Enum.with_index()
        |> Enum.reduce({targets, actions, proxies}, fn {t, index}, acc ->
          if Bitwise.band(t.flags, flags) != 0,
            do: apply_mount_effect(type, effect, effect_id, t, index, spell4, acc),
            else: acc
        end)

      # Lasting effects (auras) and the effects that act on them
      # (Spell.AuraEffects): crowd control, property modifiers, fluff, HoTs,
      # periodic proxies, procs, interrupt armor, stealth, dispels.
      # A repeating Proxy (dataBits01, on a tickTime) a script's cast leaves to the script (`skip_proxies`): a Magma
      # Shard's circle 77004 shows, and the shard picks whom its 77006 hurts (Scripts.ProtogamesAcademy.Shrapnel).
      type == @effect_proxy and (Map.get(effect, :tickTime) || 0) > 0 and
          Map.get(effect, :dataBits01) in Map.get(params, :skip_proxies, []) ->
        {targets, actions, proxies}

      AuraEffects.handles?(effect) and type != @effect_modify_spell_cooldown and
          (AuraEffects.proc_caster_apply_at_event?(effect) or
             aura_caster_apply?(effect, caster_unit)) ->
        effect_id = next_effect_id(world)
        root_ms = root_after_pull(effect, spell4)
        row = if root_ms, do: effect, else: late_cc(effect, spell4)

        targets
        |> Enum.with_index()
        |> Enum.reduce({targets, actions, proxies}, fn {t, index}, acc ->
          if Bitwise.band(t.flags, flags) != 0 do
            applied =
              AuraEffects.apply(
                row,
                effect_id,
                current_target(acc, index),
                index,
                spell4,
                caster_unit,
                acc
              )
              |> swap_at_delay(Map.get(params, :go_shift, 0))

            if root_ms,
              do: land_later(acc, applied, index, root_ms + Map.get(params, :go_shift, 0)),
              else: late_look(applied, acc, effect, t, spell4)
          else
            acc
          end
        end)

      # Activate (NexusForever has no handler): the player's spell succeeded on a
      # unit, so the unit was used: `{:unit_activated, player, unit}` credits its
      # quest, path and activity objectives (Zone.Instance.unit_activated/3). Only a
      # player's cast on a creature counts; a creature's cast with the row does not.
      # PetCastSpell (NexusForever has no handler): the player's pets of the summon spell
      # dataBits00 cast dataBits01 (the Engineer's "Artillery Bot - Player Cast - Barrage": the
      # Artillerybot of 42814 casts its target finder 49502). The zone finds the pets.
      type == @effect_pet_cast_spell ->
        # The foe the player's cast took, for a press with no unit targeted.
        taken = Enum.find_value(targets, 0, &if(&1.unit.guid != caster_unit.guid, do: &1.unit.guid))

        pet_casts =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :player,
              Map.get(effect, :dataBits00, 0) > 0 and Map.get(effect, :dataBits01, 0) > 0,
              do:
                {:pet_cast, t.unit.guid, Map.get(effect, :dataBits00),
                 Map.get(effect, :dataBits01), taken}

        {targets, actions ++ pet_casts, proxies}

      type == @effect_activate and Map.get(caster_unit, :type) == :player ->
        fire? = Map.get(effect, :id) == @incendiary_grenade_activate

        {targets, activations} =
          Enum.map_reduce(targets, [], fn t, activations ->
            if Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :creature do
              if fire? do
                # SpellGo omits units without effects. Report the grenade hit, which
                # attaches its visual to the shack, and credit the activation now.
                info = %{entry: effect, effect_unique_id: next_effect_id(world)}

                action =
                  {:unit_activated, caster_unit.guid, t.unit.guid, @incendiary_grenade_visual_ms}

                {%{t | effects: t.effects ++ [info]}, [action | activations]}
              else
                {t, [unit_activated(caster_unit.guid, t.unit.guid, spell4) | activations]}
              end
            else
              {t, activations}
            end
          end)

        {targets, actions ++ Enum.reverse(activations), proxies}

      # NPCForceAIMovement (NexusForever has no handler): the player's pets go to the cast's
      # ground point and hold it (Go To Location 41693, its only player spell; Zone.Pets).
      type == @effect_npc_force_ai_movement and Map.get(caster_unit, :type) == :player and
          is_tuple(params[:ground_position]) ->
        {targets, actions ++ [{:pets_go_to, caster_unit.guid, params[:ground_position]}], proxies}

      # SetBusy and DespawnUnit (NexusForever has no handler): the unit a creature spell lands on
      # is marked busy / leaves (Spell.UnitEffects has the evidence; Zone.Instance applies them).
      type in UnitEffects.types() ->
        {with_leaving(targets, effect, caster_unit, world), actions ++ UnitEffects.actions(effect, targets), proxies}

      # SummonTrap (NexusForever has no handler): a trap unit where the row lands (Tether Mine at
      # its field unit) that casts its spell for the caster when a foe comes near (Spell.Traps).
      type == Traps.type() ->
        cast_id = Map.get(params, :cast_id)
        {targets, actions ++ Traps.actions(effect, targets, caster_unit, spell4, cast_id), proxies}

      # HousingPlantSeed: the seed is sown in the garden ground it lands on (Zone.HousingPlugs).
      type == @effect_housing_plant_seed ->
        plants = for t <- targets, Bitwise.band(t.flags, flags) != 0, do: {:housing_plant, caster_unit.guid, t.unit.guid, Map.get(effect, :dataBits00, 0)}
        {targets, actions ++ plants, proxies}

      # SummonCreature (NexusForever has no handler): creatures put where the row lands or its telegraph lies, for the
      # caster, for the row's duration (Spell.Summons: Fear Fetish Mojo's Moodie Fear Fetish). A row
      # whose caster prerequisite the caster is known not to meet puts nothing: of "Create Portal -
      # Capital City"'s two rows, the Exile one (prerequisite 19) for a Dominion caster (GitHub #2589).
      # One the server cannot decide is put, as before.
      type == Summons.type() ->
        if Prerequisite.decide(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit) == false,
          do: {targets, actions, proxies},
          else: {targets, actions ++ Summons.actions(effect, targets, caster_unit, spell4, Map.get(params, :target_position)), proxies}

      # SettlerCampfire (NexusForever has no handler): the Settler's Campfire puts the fire of
      # its tier at the placed point for the row's duration (Spell.SettlerCampfire).
      type == SettlerCampfire.type() ->
        {targets, actions ++ SettlerCampfire.actions(effect, targets, caster_unit, spell4),
         proxies}

      # QuestAdvanceObjective (NexusForever has no handler): dataBits00 the Quest2 id,
      # dataBits01 the 0-based index of the objective in the quest, dataBits02 the amount, for
      # each player it hits (PlayerQuests.objective_advanced/4 has the evidence).
      type == @effect_quest_advance_objective and
          Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit) ->
        quest_id = Map.get(effect, :dataBits00, 0)
        index = Map.get(effect, :dataBits01, 0)
        amount = max(Map.get(effect, :dataBits02, 1), 1)

        advances =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and quest_id != 0 and
                Prerequisite.met?(Map.get(effect, :prerequisiteIdTargetApply, 0), t.unit),
              do: {:quest_advance_step, t.unit.guid, quest_id, index, amount}

        {targets, actions ++ advances, proxies}

      # Resurrect: `{:resurrect_request, target, caster, fraction, spell4_id}`
      # for each player it hits (BezgelorWorld.Zone.DeathHooks.rez_request/5).
      type == @effect_resurrect ->
        fraction =
          case <<Map.get(effect, :dataBits00, 0) || 0::unsigned-32>> do
            <<f::float-32>> when f > 0 and f <= 1 -> f
            _ -> 0.25
          end

        requests =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :player and
                t.unit.guid != caster_unit.guid,
              do:
                {:resurrect_request, t.unit.guid, caster_unit.guid, fraction,
                 Map.get(spell4, :id, 0)}

        {targets, actions ++ requests, proxies}

      # AchievementAdvance: each player it hits advances achievement dataBits00 by
      # dataBits01 (at least one): `{:achievement_advance, target, id, amount}`.
      type == @effect_achievement_advance ->
        achievement_id = Map.get(effect, :dataBits00, 0)
        amount = max(Map.get(effect, :dataBits01, 1), 1)

        advances =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and achievement_id != 0 and
                Map.get(t.unit, :type) == :player,
              do: {:achievement_advance, t.unit.guid, achievement_id, amount}

        {targets, actions ++ advances, proxies}

      # GiveItemToPlayer: each player it hits gets dataBits01 (at least one) of Item2
      # dataBits00 (the Soldier's Weapon Locker: 55643 gives the Atom Neutralizer Gun 37259):
      # `{:give_item, target, item_id, count}` (`Zone.Instance`); from an item that is used up, see `item_execution/6`.
      type == @effect_give_item_to_player ->
        item_id = Map.get(effect, :dataBits00, 0)
        count = max(Map.get(effect, :dataBits01, 1), 1)

        gifts =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and item_id != 0 and
                Map.get(t.unit, :type) == :player,
              do: {:give_item, t.unit.guid, item_id, count}

        {targets, actions ++ gifts, proxies}

      # AddSpell: each player it hits learns Spell4 dataBits00 (`{:learn_spell, target, id}`):
      # the Advanced and Expert Riding Licenses (60333, 60338) teach the Riding Skill passives
      # 75441 and 75442, which modify the MountSpeedMultiplier while the player rides
      # (`Zone.Mounts`).
      type == @effect_add_spell ->
        spell = Map.get(effect, :dataBits00, 0)

        learns =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and spell != 0 and
                Map.get(t.unit, :type) == :player,
              do: {:learn_spell, t.unit.guid, spell}

        {targets, actions ++ learns, proxies}

      # Disembark: each player it hits leaves its mount (the Riding Licenses end with it, so the
      # next summon rides at the new speed). Firefly Flourish's row (35740) asks its caster not to be
      # on a hoverboard (prerequisite 38811), so a rider of one keeps it.
      type == @effect_disembark and
          Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit) ->
        dismounts =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :player,
              do: {:dismount, t.unit.guid}

        {targets, actions ++ dismounts, proxies}

      # PathXpModify: each player it hits gains dataBits00 experience on its active path
      # (`{:path_xp, target, amount}`): "Uncovering Discovery" 1, "Path XP Reward - Battlegrounds"
      # 10, "PTR Path Level Up" 30.
      type == @effect_path_xp_modify ->
        amount = Map.get(effect, :dataBits00, 0)

        gains =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and amount > 0 and
                Map.get(t.unit, :type) == :player,
              do: {:path_xp, t.unit.guid, amount}

        {targets, actions ++ gains, proxies}

      # ModifyRestedXP: each player it hits gains dataBits00 (a float) levels' worth of rest
      # experience (`{:rested_xp, target, levels}`): "Fills Rest XP Bar" (the Flask of R&R) 5.0,
      # "Bonus Rest XP" (the Primal Elixir) 1.5.
      type == @effect_modify_rested_xp ->
        <<levels::float-32>> = <<Map.get(effect, :dataBits00, 0)::unsigned-32>>

        gains =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :player,
              do: {:rested_xp, t.unit.guid, levels}

        {targets, actions ++ gains, proxies}

      # TitleGrant (NexusForever HandleEffectTitleGrant): dataBits00 is the
      # CharacterTitle, granted to each player it hits.
      type == @effect_title_grant and
          Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit) ->
        title_id = Map.get(effect, :dataBits00, 0)

        grants =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and title_id != 0 and
                Map.get(t.unit, :type) == :player,
              do: {:title_grant, t.unit.guid, title_id}

        {targets, actions ++ grants, proxies}

      # Action set progress (BezgelorWorld.Zone.SpecHooks.grant/3), for each
      # player the effect hits.
      type in [
        @effect_unlock_action_bar,
        @effect_give_ability_points,
        @effect_unlock_inlaid_augment,
        @effect_give_augment_power
      ] and
          Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit) ->
        value = Map.get(effect, :dataBits00, 0)

        grant =
          case type do
            @effect_unlock_action_bar -> {:unlock_spec, value}
            @effect_give_ability_points -> {:tier_points, value}
            @effect_unlock_inlaid_augment -> {:unlock_amp, value}
            @effect_give_augment_power -> {:amp_power, value}
          end

        grants =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :player,
              do: {:spec_grant, t.unit.guid, grant}

        {targets, actions ++ grants, proxies}

      # LearnDyeColor, UnlockPetFlair, UnlockVanityPet and SummonVanityPet
      # (NexusForever SpellEffectHandler): dataBits00 is the GenericUnlockEntry,
      # PetFlair, Spell4 (the pet's spell) or Creature2 respectively, applied to
      # each player the effect hits (`{:appearance_effect, guid, kind, id}`; a pet that goes again has `{id, ms}`).
      is_map_key(@appearance_effects, type) ->
        kind = Map.fetch!(@appearance_effects, type)
        id = Map.get(effect, :dataBits00, 0)

        hits =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and id != 0 and Map.get(t.unit, :type) == :player,
              do: {:appearance_effect, t.unit.guid, kind, lasting(kind, id, effect)}

        {targets, actions ++ hits, proxies}

      # Effects gated on the caster (e.g. the Warrior auto-attack's proxies)
      # only run when it meets their prerequisite.
      type in [
        @effect_vital_modifier,
        @effect_sap_vital,
        @effect_damage_shields,
        @effect_damage,
        @effect_proxy,
        @effect_proxy_linear_ae,
        @effect_transference,
        @effect_distributed_damage
      ] and caster_apply?(effect, caster_unit) ->
        effect_id = next_effect_id(world)
        timing =
          turned_damage_timing(effect, spell4) || HitTiming.timing(effect, spell4, caster_unit) ||
            transference_delay(effect, spell4, caster_unit)

        timing = late_row(timing, effect, spell4)
        closing_ms = closing_row_delay(effect, spell4)
        timing = timing |> closing_row_timing(closing_ms) |> go_timing(effect, params)

        # DistributedDamage (Warrior Rive, Stalker Maelstrom; no handler before, so they did no
        # damage): the units the row hits share its damage evenly (designed split), each up to the row's cap.
        calc_opts =
          if type == @effect_distributed_damage do
            hit = Enum.count(targets, &(Bitwise.band(&1.flags, flags) != 0))
            Keyword.put(calc_opts, :share, distributed_share(effect, hit))
          else
            calc_opts
          end

        targets
        |> Enum.with_index()
        |> caster_last(type, effect)
        |> Enum.reduce({targets, actions, proxies}, fn {t, index}, acc ->
          lands = Bitwise.band(t.flags, flags) != 0 and lands(effect, t, caster_unit, timing, acc)

          if lands do
            opts =
              defer_hit_at_impact(
                calc_opts,
                timing,
                t,
                caster_unit,
                spell4.id,
                acc,
                params[:announce_cast_id]
              )
              |> defer_closing_hit(closing_ms, params[:announce_cast_id])

            on_impact(
              acc,
              type
              |> apply_effect(effect, effect_id, t, index, spell4, caster_unit, opts, acc)
              |> closing_row(closing_ms, t, caster_unit, spell4, params[:cast_id]),
              timing,
              t,
              caster_unit,
              Map.put(params, :lands, lands)
            )
          else
            acc
          end
        end)

      type in support_effects and
          Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit) ->
        effect_id = next_effect_id(world)
        timing = HitTiming.timing(effect, spell4, caster_unit) || move_delay(effect, spell4)
        timing = late_row(timing, effect, spell4)
        {timing, calc_opts} = shield_heal_timing(timing, effect, spell4, calc_opts)
        closing_ms = closing_row_delay(effect, spell4)
        timing = timing |> closing_row_timing(closing_ms) |> go_timing(effect, params)

        targets
        |> Enum.with_index()
        |> Enum.reduce({targets, actions, proxies}, fn {t, index}, acc ->
          # Reverie's and Regenerative Pulse's two Heal rows are for a target above a share of its health
          # and for one at or below it: `t.unit.health` is the health before this execution's heals
          # (they only move `:health_after`), so one of the two lands.
          lands =
            Bitwise.band(t.flags, flags) != 0 and
              (type != @effect_heal or target_apply?(effect, t, targets, caster_unit)) and
              support_lands(effect, t, caster_unit, timing, acc)

          if lands do
            opts =
              defer_health_heal_at_impact(
                calc_opts,
                type,
                timing,
                t,
                caster_unit,
                acc,
                params[:announce_cast_id]
              )
              |> defer_closing_heal(type, closing_ms, params[:announce_cast_id])

            result =
              on_impact(
                acc,
                SupportEffects.apply(
                  type,
                  effect,
                  effect_id,
                  current_target(acc, index),
                  index,
                  spell4,
                  caster_unit,
                  opts,
                  acc
                )
                |> random_proxy_waits(effect, effect_id, spell4)
                |> execute_effects(params[:cast_id])
                |> closing_row(closing_ms, t, caster_unit, spell4, params[:cast_id]),
                timing,
                t,
                caster_unit,
                Map.put(params, :lands, lands)
              )

            if type in [@effect_heal, @effect_heal_shields],
              do: track_healing(result, acc, t.unit.guid),
              else: result
          else
            acc
          end
        end)

      true ->
        {targets, actions, proxies}
    end
  end

  # A crowd-control row with a delayTime later than the spell's earliest row (Incapacitate's: 400 ms)
  # is put on with the execution, which runs at the earliest delay, and would end that much early: it
  # is not listed from its own moment. The client's own time for the effect is the row's delay plus its
  # duration (docs/research/2026-12-06-buff-time.md), so the state lasts the extra delay longer. A row
  # at the earliest delay (Kick's Knockdown) is as before. A Root that follows a Pull lands at its own
  # delay instead (`root_after_pull/2`). Designed (docs/design/designed-values.md, "Knockback, Pushback
  # and Pull").
  @effect_cc_state_set 0x04
  @cc_root 2
  @cc_pull 18

  # How long after the execution the timed Root of a spell that pulls first lands, or nil for any
  # other row: Grapple pulls at 266 ms and roots at 532 ms, Collapse (from tier 4) pulls at once and
  # roots at 700 ms.
  defp root_after_pull(%{effectType: @effect_cc_state_set, dataBits00: @cc_root, durationTime: ms} = effect, spell4)
       when is_integer(ms) and ms > 0 do
    delay = Map.get(effect, :delayTime) || 0

    pulled_before? =
      spell4.id
      |> Store.get_spell4_effects()
      |> Enum.any?(
        &(Map.get(&1, :effectType) == @effect_cc_state_set and
            Map.get(&1, :dataBits00) == @cc_pull and
            (Map.get(&1, :delayTime) || 0) < delay)
      )

    if pulled_before?, do: delay - effect_delay(spell4)
  end

  defp root_after_pull(_effect, _spell4), do: nil

  # The auras a row put on its target land `ms` later, as a timed hit does. ServerSpellGo still lists
  # the row now, for the wait and its duration: the client's own time for it.
  defp land_later({_, before, _}, {targets, actions, proxies} = applied, index, ms) do
    {auras, now} =
      actions |> Enum.drop(length(before)) |> Enum.split_with(&match?({:apply_aura, _, _}, &1))

    case auras do
      [] ->
        applied

      [{:apply_aura, guid, _aura} | _] ->
        targets =
          List.update_at(targets, index, fn t ->
            %{t | effects: List.update_at(t.effects, -1, &Map.update!(&1, :time_remaining, fn left -> left + ms end))}
          end)

        {targets, before ++ now ++ [{:impact, ms, guid, auras, nil}], proxies}
    end
  end

  defp late_cc(%{effectType: @effect_cc_state_set, durationTime: ms} = effect, spell4) when is_integer(ms) and ms > 0 do
    late = (Map.get(effect, :delayTime) || 0) - effect_delay(spell4)
    if late > 0, do: %{effect | durationTime: ms + late}, else: effect
  end

  defp late_cc(effect, _spell4), do: effect

  # A player's Disguise (31) with a delayTime later than the spell's earliest row is put on that much later, as a timed
  # hit lands (`{:impact, ms, unit, actions}`): the server sends the look itself (`Zone.DisguiseAuras`), so the client's
  # own timing of the row does not delay it. Clone Blackheart Detonator (32888) makes the pilot a detonator 4 s after the
  # cast, when its beam is over, and a recording shows that. A creature's look is as before.
  #
  # It is sent `@look_lead_ms` early: the client shows the new model 0.5 to 0.9 s after the packet (measured), and what a
  # spell keeps on the unit is lost with the old one. Clone's hologram (VisualEffect 14182, startDelay 4200) went on the
  # probe and was gone from the detonator that replaced it, whose colours were then its own.
  @look_lead_ms 800
  @effect_disguise 0x1F
  defp late_look({targets, actions, proxies} = acc, {_, before, _}, %{effectType: @effect_disguise} = effect, t, spell4) do
    late = (Map.get(effect, :delayTime) || 0) - effect_delay(spell4)
    landed = Enum.drop(actions, length(before))

    if late > 0 and landed != [] and Map.get(t.unit, :type) == :player do
      # A combat polymorph plays a flash first. Applying the model lead would erase that gap.
      delay = if AuraEffects.combat_polymorph?(spell4.id), do: late, else: max(late - @look_lead_ms, 0)
      {targets, before ++ [{:impact, delay, t.unit.guid, landed, nil}], proxies}
    else
      acc
    end
  end

  defp late_look(acc, _before, _effect, _t, _spell4), do: acc

  # A player's ServerSpellGo goes out ahead of the spell's delay (`go_shift`): a position swap waits
  # the shift out, so it comes at its row's delayTime (Spatial Shift: 300 ms) with the Disorient.
  defp swap_at_delay({targets, actions, proxies}, shift) when shift > 0 do
    actions =
      Enum.map(actions, fn
        {:swap_positions, _caster, target} = swap -> {:impact, shift, target, [swap], nil}
        action -> action
      end)

    {targets, actions, proxies}
  end

  defp swap_at_delay(acc, _shift), do: acc

  # A hit the client times by the spell's missile or the caster's animation (Spell.HitTiming)
  # lands when the missile arrives or the swing connects: what the row did to the unit (the health
  # it took or gained, its combat log, the threat) waits in `{:impact, ms, unit_guid, actions}`.
  # ServerSpellGo registers the target and effect at once. Deferred damage and healing leave
  # the result to the impact so the client cannot queue a stale number. `before` is the accumulator
  # the row started from. A targeted hit lands only if the
  # terrain does not cover the line when it lands (the zone checks, `BezgelorWorld.Sight`); if it
  # does, the player caster is told why instead (`out_of_sight/3`).
  # A ForcedMove row moves its unit at its own delayTime, not with the rows the execution waited
  # for (`effect_delay/1`): the move changes where the casts proxied before it put their
  # telegraphs. Gate (34355) stuns along its path (Proxy 30436 at 140 ms, a 4 by 19 m rectangle
  # ahead of the caster) and blinks 20 m forward at 200 ms; moved at 140 ms, the stun was placed
  # at the landing point and hit nothing the Spellslinger passed through (bez-h1e7: no Spellslinger
  # could interrupt the Sim-Turret in front of them). The move lands as a timed hit does
  # (`{:impact, ms, unit, actions}`), on a unit still there and alive.
  defp move_delay(effect, spell4) do
    with @effect_forced_move <- Map.get(effect, :effectType),
         ms when ms > 0 <- (Map.get(effect, :delayTime) || 0) - effect_delay(spell4) do
      %{missile: nil, animation_ms: ms}
    else
      _ -> nil
    end
  end

  # A player's instant Transference row lands at its own delayTime when the spell has an earlier row:
  # the client times no result for the type (`HitTiming` has none), so the row's delay is all there is.
  # Psychic Frenzy from its fourth tier (55377) puts its Proc "Focus Add" (36163) on the caster at
  # 0 ms and strikes at 200 ms; landed with the execution, the first blade of a chain struck before
  # the proc was on and gave no Psi Point (#2911). Up to the third tier the strike is a Damage row,
  # timed by the swing. Creatures' rows land with the execution, as before.
  defp transference_delay(%{effectType: @effect_transference} = effect, spell4, %{type: :player}) do
    late = (Map.get(effect, :delayTime) || 0) - effect_delay(spell4)

    if late > 0 and (Map.get(effect, :tickTime) || 0) == 0,
      do: %{missile: nil, animation_ms: late},
      else: nil
  end

  defp transference_delay(_effect, _spell4, _caster), do: nil

  # A pet that goes again by itself: Betsy's Kite (87413) is the one SummonVanityPet row with a durationTime, 26 s.
  defp lasting(:summon_vanity_pet, id, %{durationTime: ms}) when is_integer(ms) and ms > 0,
    do: {id, ms}

  defp lasting(_kind, id, _effect), do: id

  # The share of a DistributedDamage row's damage each of the `hit` units takes: an even one, but no more than
  # dataBits03 (a float; 0.7 for Tier 8 Rive, as text 767235 says). What the cap leaves over is dealt to
  # nobody. 1.0 and more caps nothing, nor does a row without one.
  defp distributed_share(effect, hit) do
    even = 1 / max(hit, 1)
    cap = SupportEffects.bits_to_float(Map.get(effect, :dataBits03))
    if cap > 0, do: min(even, cap), else: even
  end

  # An instant Damage row that comes due as the spell's own FactionSet runs out: the EMP pistol of Turret Short
  # Circuit (29225) makes a turret an Exile's for 15 s and breaks it at 15 s. It lands at its own delay, wherever
  # the caster is by then (`late`: no line of sight is asked for). Landed with the cast it broke the turret at once.
  defp turned_damage_timing(%{effectType: @effect_damage} = effect, spell4) do
    case turned_damage_delay(effect, spell4) do
      0 -> nil
      ms -> %{missile: nil, animation_ms: ms, late: true}
    end
  end

  defp turned_damage_timing(_effect, _spell4), do: nil

  defp turned_damage_delay(effect, spell4) do
    delay = Map.get(effect, :delayTime) || 0

    turned? =
      delay > 0 and (Map.get(effect, :tickTime) || 0) == 0 and
        Enum.any?(Store.get_spell4_effects(spell4.id), fn row ->
          Map.get(row, :effectType) == @effect_faction_set and (Map.get(row, :durationTime) || 0) in 1..delay
        end)

    if turned?, do: delay - effect_delay(spell4), else: 0
  end

  # Shield Surge gives the capacity proxy an earlier row delay. Resolve the heal
  # at its own delay, with the target's shield state at impact rather than at Go.
  # (10 ms, less than `@same_moment_ms`: `late/2` leaves it alone.)
  defp shield_heal_timing(timing, %{id: @shield_surge_heal_effect} = effect, spell4, opts) do
    delay = max((Map.get(effect, :delayTime) || 0) - effect_delay(spell4), 0)

    if delay > 0 do
      timing = timing || %{missile: nil, animation_ms: 0}

      {%{timing | animation_ms: timing.animation_ms + delay},
       Keyword.put(opts, :defer_shield_heal, true)}
    else
      {timing, opts}
    end
  end

  defp shield_heal_timing(timing, _effect, _spell4, opts), do: {timing, opts}

  # An instant Heal row that comes due as the spell's own heal over time runs out (Rejuvenator tier 8's
  # 77067: a 3000 ms Heal over time and a Heal at 3000 ms, "when Rejuvenator expires") closes it. It
  # lands at its own delay, and only if no later cast has renewed that heal over time by then
  # (`{:closing_row, slot, application}` in the impact, which the zone checks): the
  # field casts the spell again every 500 ms, and landed with each cast the row healed at every pulse.
  # An instant Damage row beside the spell's own damage over time is the same: Nullifier's Affliction
  # from tier 4 (77103 to 77107: 2000 ms of damage and a Damage row at 2000 ms, "when Nullifier
  # expires"), which its field applies again every second. A row that flies with the spell's missile
  # (flags 0x1: the quest weapon 41664) keeps the missile's time.
  @row_flag_missile 0x1

  defp closing_row_delay(%{effectType: type} = effect, spell4)
       when type in [@effect_heal, @effect_damage] do
    late = (Map.get(effect, :delayTime) || 0) - effect_delay(spell4)

    closes? =
      late > 0 and (Map.get(effect, :durationTime) || 0) == 0 and
        Bitwise.band(Map.get(effect, :flags) || 0, @row_flag_missile) == 0 and
        Enum.any?(Store.get_spell4_effects(spell4.id), fn row ->
          Map.get(row, :effectType) == type and (Map.get(row, :tickTime) || 0) > 0 and
            Map.get(row, :durationTime) == late
        end)

    if closes?, do: late, else: 0
  end

  defp closing_row_delay(_effect, _spell4), do: 0

  defp closing_row_timing(timing, 0), do: timing
  defp closing_row_timing(nil, ms), do: %{missile: nil, animation_ms: ms}
  defp closing_row_timing(timing, ms), do: %{timing | animation_ms: timing.animation_ms + ms}

  defp closing_row(result, 0, _t, _caster_unit, _spell4, _cast_id), do: result

  defp closing_row({targets, actions, proxies}, _ms, t, caster_unit, spell4, cast_id) do
    slot =
      case BezgelorWorld.Spell.Auras.rule(spell4.id) do
        %{grouped: true, shared: true, cap: 1, group: group} -> {t.unit.guid, group}
        _ -> {t.unit.guid, caster_unit.guid, spell4.id}
      end

    closing = {:closing_row, slot, {caster_unit.guid, spell4.id, cast_id}}
    {targets, actions ++ [closing], proxies}
  end

  # Give the periodic row the same marker as its scheduled impact. Only the zone knows whether
  # the aura wins its slot, and the aura may already have expired when the impact is processed.
  defp with_closing_row(%{periodic: %{kind: :heal}} = aura, target, actions),
    do: mark_closing(aura, target, actions)

  defp with_closing_row(%{periodic: %{}, type: @effect_damage} = aura, target, actions),
    do: mark_closing(aura, target, actions)

  defp with_closing_row(aura, _target, _actions), do: aura

  defp mark_closing(aura, target, actions) do
    closing =
      Enum.find_value(actions, fn
        {:impact, _, ^target, landed, _} -> List.keyfind(landed, :closing_row, 0)
        _ -> nil
      end)

    if closing, do: Map.put(aura, :closing_row, closing), else: aura
  end

  defp shield_heal_impact?({:impact, _, _, [{:resolve_shield_heal, _, _}], _}), do: true
  defp shield_heal_impact?(_action), do: false

  # Timed player health heals keep their rolls, but the landing decides what is overheal.
  defp defer_health_heal_at_impact(
         opts,
         @effect_heal,
         %{} = timing,
         %{unit: %{type: :player}} = t,
         %{type: :player} = caster,
         {targets, _, _},
         cast_id
       ) do
    case impact_delay(timing, t, caster, targets) do
      0 ->
        opts

      ms when ms <= @max_finish_hold ->
        Keyword.merge(opts, defer_health_heal: true, announce_cast_id: cast_id)

      _ ->
        Keyword.put(opts, :defer_health_heal, true)
    end
  end

  defp defer_health_heal_at_impact(opts, _type, _timing, _t, _caster, _acc, _cast_id), do: opts

  # Keep the roll, but settle live defenses and personal marks on arrival.
  defp defer_hit_at_impact(opts, %{} = timing, t, caster, spell4_id, {targets, _, _}, cast_id) do
    if live_hit_state?(t.unit, caster, [spell4_id, opts[:root_spell4_id]]) do
      case impact_delay(timing, t, caster, targets) do
        0 ->
          opts

        ms when ms <= @max_finish_hold ->
          Keyword.merge(opts, defer_hit: true, announce_cast_id: cast_id)

        _ ->
          Keyword.put(opts, :defer_hit, true)
      end
    else
      opts
    end
  end

  defp defer_hit_at_impact(opts, _timing, _t, _caster, _spell4_id, _acc, _cast_id), do: opts

  # The client does not know that a closing hit waits (`closing_row_delay/2`): with its damage in the
  # ServerSpellGo it would show the number at once, and one for every renewal. It is announced as it lands.
  defp defer_closing_hit(opts, 0, _cast_id), do: opts

  defp defer_closing_hit(opts, _ms, cast_id),
    do: Keyword.merge(opts, defer_hit: true, announce_cast_id: cast_id)

  # The same for a closing heal, whoever is healed: a pet's or an escort's came with the cast.
  defp defer_closing_heal(opts, @effect_heal, ms, cast_id) when ms > 0,
    do: Keyword.merge(opts, defer_health_heal: true, announce_cast_id: cast_id)

  defp defer_closing_heal(opts, _type, _ms, _cast_id), do: opts

  defp live_hit_state?(%{type: :player, absorb_pools: _}, _caster, _spells), do: true

  # Harvest nodes use an exact health pulse. Preserve the existing path for
  # them and for NPC hits that cannot be affected by a personal mark.
  defp live_hit_state?(
         %{type: :creature, entity_type: entity_type, personal_damage_modifiers: _} = target,
         %{type: :player} = caster,
         spells
       )
       when entity_type != 5,
       do: PersonalSpellModifiers.live_npc_hit?(caster, target, spells)

  defp live_hit_state?(_target, _caster, _spells), do: false

  defp on_impact(_before, acc, nil, _t, _caster_unit, _params), do: acc

  defp on_impact(
         {_, before, _},
         {targets, actions, proxies} = acc,
         timing,
         t,
         caster_unit,
         params
       ) do
    landed = Enum.drop(actions, length(before))

    ms = impact_delay(timing, t, caster_unit, targets)

    # A vehicle's rocket (`Missile.vehicle_speed/2`) homes in: the ground stops it neither here nor in `primary_reach/4`.
    # A closing row (`closing_row_delay/2`) belongs to an aura already on the target: like the aura's
    # ticks, it needs no line when it lands. The cast itself was checked by `primary_reach/4`.
    # A hit on the primary target that is the area's too (`run_row/7`) lands as an area hit does.
    blocked =
      if targeted_hit?(t, caster_unit) and not Map.get(t, :in_area, false) and
           not List.keymember?(landed, :closing_row, 0) and not Map.get(timing, :late, false) and
           not match?(%{missile: %{homing: true}}, timing),
        do: line_of_sight_result(caster_unit, Map.get(params, :root_spell4_id, 0))

    # What a unit's own activate spell does to the unit needs no line as it lands (`own_use?/3`).
    blocked = if not own_use?(t.unit, caster_unit, Map.get(params, :spell4)), do: blocked

    if landed == [] or ms == 0,
      do: acc,
      else: {targets, before ++ [{:impact, ms, t.unit.guid, jump_question(params) ++ landed, blocked}], proxies}
  end

  # Does the row land on `t`, by its target prerequisite? One that asks for a jump (type 86) and lands later than now
  # (a missile, a swing, the row's own delay) is asked it when it lands, not here: who jumps in between is spared, who
  # comes down in between is hit. The answer is then `{:if_jumping, guid, jumping?}`, which goes ahead of what the row
  # does in its `{:impact, ...}` and which the zone asks as it lands. The prerequisite's other conditions are asked here.
  defp lands(effect, t, caster_unit, timing, {targets, _actions, _proxies}) do
    id = Map.get(effect, :prerequisiteIdTargetApply, 0)

    if timing != nil and Prerequisite.asks_jump?(id) and Prerequisite.handled?(id) and
         impact_delay(timing, t, caster_unit, targets) > 0 do
      met? = fn jump -> Prerequisite.met?(id, Map.put(t.unit, :jump, jump), caster_unit) end

      case {met?.(nil), met?.(BezgelorWorld.Zone.Jump.started())} do
        {same, same} -> same
        {_standing, jumping} -> {:if_jumping, t.unit.guid, jumping}
      end
    else
      target_apply?(effect, t, targets, caster_unit)
    end
  end

  # A push, heal or other support row is not asked its target prerequisite, unless that asks for a jump (type 86):
  # Seismic Tremor's push (row 75899) goes past a player who jumped, as its damage does. The other push rows with a
  # target prerequisite land as they did.
  defp support_lands(effect, t, caster_unit, timing, acc) do
    not Prerequisite.asks_jump?(Map.get(effect, :prerequisiteIdTargetApply, 0)) or
      lands(effect, t, caster_unit, timing, acc)
  end

  defp jump_question(%{lands: {:if_jumping, _, _} = question}), do: [question]
  defp jump_question(_params), do: []

  defp impact_delay(timing, t, caster, targets),
    do: HitTiming.impact_ms(timing, caster.position, impact_position(targets, t, caster))

  # Where the missile flies to: the unit hit, or the spell's primary target when the unit hit is
  # the caster (0x140543460).
  defp impact_position(targets, %{unit: %{guid: guid}}, %{guid: guid} = caster_unit) do
    case Enum.find(
           targets,
           &(&1.unit.guid != guid and Bitwise.band(&1.flags, @target_primary) != 0)
         ) do
      %{unit: unit} -> unit.position
      nil -> caster_unit.position
    end
  end

  defp impact_position(_targets, t, _caster_unit), do: t.unit.position

  # An effect the caster's client keeps until it is due (`{:execute_effect, guid, effect_id}`): the message that sets it off.
  defp execute_effects({targets, actions, proxies}, cast_id) do
    actions =
      Enum.map(actions, fn
        {:execute_effect, guid, effect_id} ->
          {:to_caster, :server_spell_effect_execute,
           encode(%ServerSpellEffectExecute{server_unique_id: cast_id, unit_id: guid, effect_unique_id: effect_id})}

        action ->
          action
      end)

    {targets, actions, proxies}
  end

  # The target at `index` as the effects so far left it.
  defp current_target({targets, _actions, _proxies}, index), do: Enum.at(targets, index)

  # A Rapid Transport is paid for when it goes: its teleport names the TaxiNode (`taxi_node`),
  # whose fare (`BezgelorWorld.RapidTransport`) is taken as the trip is made.
  defp fare(@effect_rapid_transport, location, params),
    do: Map.put(location, :taxi_node, params[:taxi_node])

  defp fare(_type, location, _params), do: location

  # Teleport (dataBits00 = WorldLocation2, facing unchanged) and RapidTransport
  # (the cast's TaxiNode -> its WorldLocation2, facing as the entry) on a player
  # target: NexusForever SpellEffectHandler.HandleEffectTeleport /
  # HandleEffectRapidTransport call Player.TeleportTo; the zone has the
  # target's connection do it (`{:teleport, guid, location}`). NexusForever's
  # RapidTransport builds the facing quaternion from Facing0 twice (always yaw
  # 0 for these entries); the entry's real facing is used here.
  #
  # A creature a Teleport lands on is moved (`{:teleport_unit, guid, position}`; the zone moves it
  # as a ForcedMove does) only when its script asked for that spell (the unit's `teleport_to`,
  # Spell4 id => `:location`, the spell's WorldLocation, or a position of its own): Gromka's Teleport
  # (Bottom) 76206 and (Top) 76207 name the two ends of her room. Designed: other dungeons' data and
  # scripts name Teleport spells that have never moved a creature here, none of them tried, and a
  # WorldLocation may be in another world.
  defp apply_travel_effect(type, effect, effect_id, t, index, params, acc) do
    {targets, actions, proxies} = acc

    location =
      case type do
        # A Teleport without a WorldLocation is the Recall spell: to the bind
        # point (the zone resolves it, BezgelorWorld.Zone.ServiceHooks.recall/2).
        @effect_teleport ->
          case Map.get(effect, :dataBits00, 0) do
            0 ->
              {:ok, :recall}

            world_location ->
              with {:ok, location} <- Teleport.world_location(world_location),
                   do: {:ok, %{location | rotation: nil}}
          end

        # The residence: the zone resolves it (BezgelorWorld.Zone.HousingHooks.recall/2).
        @effect_housing_teleport ->
          {:ok, :house}

        @effect_housing_escape ->
          {:ok, :escape}

        @effect_rapid_transport ->
          with node_id when is_integer(node_id) <- params[:taxi_node],
               {:ok, node} <- Store.get_taxi_node(node_id),
               do: Teleport.world_location(node.worldLocation2Id)
      end

    case {Map.get(t.unit, :type), location} do
      {:player, {:ok, :recall}} ->
        info = %{entry: effect, effect_unique_id: effect_id}
        targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
        {targets, actions ++ [{:recall, t.unit.guid}], proxies}

      {:player, {:ok, :house}} ->
        info = %{entry: effect, effect_unique_id: effect_id}
        targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
        {targets, actions ++ [{:house_recall, t.unit.guid}], proxies}

      {:player, {:ok, :escape}} ->
        info = %{entry: effect, effect_unique_id: effect_id}
        targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
        {targets, actions ++ [{:housing_escape, t.unit.guid}], proxies}

      {:player, {:ok, location}} ->
        info = %{entry: effect, effect_unique_id: effect_id}
        targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
        travel = {:teleport, t.unit.guid, fare(type, location, params)}
        {targets, actions ++ [travel], proxies}

      {:creature, {:ok, %{position: position}}} when type == @effect_teleport ->
        case Map.fetch(Map.get(t.unit, :teleport_to) || %{}, Map.get(effect, :spellId)) do
          {:ok, asked} ->
            to = if asked == :location, do: position, else: asked
            info = %{entry: effect, effect_unique_id: effect_id}
            targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
            {targets, actions ++ [{:teleport_unit, t.unit.guid, to}], proxies}

          :error ->
            acc
        end

      _ ->
        acc
    end
  end

  @doc """
  Does a SummonVehicle effect (SpellEffectType 0x06) summon its vehicle for the caster? Only when the effect targets the
  caster itself (targetFlags bit 1: a row with targetFlags 2 would summon for whoever the spell hits,
  e.g. a Chua Cruiser for a player an NPC's spell lands on), and the UnitVehicle in dataBits01 has a
  pilot seat (numberPilots > 0) for the rider to board. The caster must be a player (checked where
  the effect is applied, `apply_mount_effect/7`).
  """
  @spec summon_vehicle_ok?(map()) :: boolean()
  def summon_vehicle_ok?(effect) do
    Bitwise.band(Map.get(effect, :targetFlags, 0), 1) != 0 and
      case Store.get_unit_vehicle(Map.get(effect, :dataBits01, 0)) do
        {:ok, %{numberPilots: pilots}} when is_integer(pilots) and pilots > 0 -> true
        _ -> false
      end
  end

  # SummonMount (NexusForever HandleEffectSummonMount: dataBits00 Creature2,
  # dataBits01 UnitVehicle, dataBits04 the pilot's ItemDisplay) and UnlockMount
  # (HandleEffectUnlockMount: dataBits00 the mount's Spell4) on a player: the
  # zone summons the mount (`{:summon_mount, guid, effect}`) or adds the mount
  # spell to the player's spells (`{:unlock_mount, guid, spell4_id}`).
  defp apply_mount_effect(type, effect, effect_id, t, index, spell4, acc) do
    {targets, actions, proxies} = acc

    if Map.get(t.unit, :type) == :player do
      info = %{entry: effect, effect_unique_id: effect_id}
      targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

      action =
        case type do
          # SummonVehicle takes the same summon as SummonMount (Zone.Mounts.summon/3).
          type when type in [@effect_summon_mount, @effect_summon_vehicle] ->
            {:summon_mount, t.unit.guid,
             %{
               spell4_id: spell4.id,
               creature_id: Map.get(effect, :dataBits00, 0),
               vehicle_id: Map.get(effect, :dataBits01, 0),
               item_display_id: Map.get(effect, :dataBits04, 0)
             }}

          @effect_unlock_mount ->
            {:unlock_mount, t.unit.guid, Map.get(effect, :dataBits00, 0)}

          # A schematic item or recipe (BezgelorWorld.Zone.TradeskillHooks)
          @effect_give_schematic ->
            {:give_schematic, t.unit.guid, Map.get(effect, :dataBits00, 0)}
        end

      {targets, actions ++ [action], proxies}
    else
      acc
    end
  end

  # A self modifier can require the absence of a row of the very buff this cast replaces.
  # Skyblazing checks its jump row for both jump and gravity. The earlier copy is still in
  # the snapshot, but the cast removes it and keeps only its own new rows (AuraEffects.keep_own).
  defp aura_caster_apply?(effect, caster) do
    id = caster_prerequisite(effect)
    Prerequisite.met?(id, caster) or replacing_modifier?(effect, id, caster)
  end

  defp replacing_modifier?(
         %{effectType: @effect_unit_property_modifier, targetFlags: 1, spellId: spell},
         id,
         %{auras: active} = caster
       ) do
    with {:ok, %{prerequisiteTypeId0: 102, prerequisiteComparisonId0: 2, objectId0: row}} <-
           Store.get_prerequisite(id),
         {:ok, %{spellId: ^spell}} <- Store.get(:spell4_effects, row),
         true <- Enum.any?(Store.get_spell4_effects(spell), &removes_self?(&1, spell)) do
      Prerequisite.met?(id, %{caster | auras: Enum.reject(active, &(&1 == spell))})
    else
      _ -> false
    end
  end

  defp replacing_modifier?(_, _, _), do: false

  defp removes_self?(
         %{effectType: @effect_spell_force_remove, targetFlags: 1, dataBits00: 2, dataBits01: spell},
         spell
       ),
       do: true

  defp removes_self?(_, _), do: false

  # A damage, vital, transference or proxy row's prerequisite on its caster (prerequisiteIdCasterApply).
  # A condition on another unit (type 60, the stacks that unit put on the caster) reads the caster itself, as
  # an aura's caster persistence does (`AuraEffects`): Chain Lightning (70410, 80424) bounces while the
  # Engineer has fewer than 5 stacks of 80425 (Prerequisite 37947), which those spells put on their own
  # caster. With no other unit the condition never held, so it never bounced (GitHub #2911).
  defp caster_apply?(effect, caster_unit) do
    Prerequisite.met?(
      Map.get(effect, :prerequisiteIdCasterApply, 0),
      Map.put_new(caster_unit, :prerequisite_other, Map.get(caster_unit, :guid))
    )
  end

  # A damage, heal, vital, transference or proxy row's prerequisite on its target (prerequisiteIdTargetApply),
  # checked with the caster as the other unit: Impale's and Stagger's positional rows (type 108)
  # land only from where they ask. A prerequisite with a condition type `Spell.Prerequisite` has no
  # rule for is not checked, so an unknown condition never stops a hit.
  # One kind is: a player's damage row that takes a share of its target's maximum health and names the creatures it is
  # for (IsCreature, 38). Those rows are a quest's or a challenge's tool (the Bug Bomb 61266 takes three times the health
  # of a Honey Pod), and on anybody else they would kill whatever they touch (GitHub #3878).
  # `targets` are the execution's, with what its rows before this one did to them.
  defp target_apply?(effect, t, targets, caster_unit) do
    id = Map.get(effect, :prerequisiteIdTargetApply, 0)

    cond do
      id in [0, nil] ->
        true

      Prerequisite.handled?(id) ->
        Prerequisite.met?(id, Map.put(t.unit, :multi_hit_landed?, multi_hit_landed?(targets, t.unit.guid)), caster_unit)

      players_health_share?(effect, caster_unit) and Prerequisite.names_creatures?(id) ->
        Prerequisite.met_by_creature?(id, t.unit, caster_unit)

      creatures_row_on_player?(effect, t.unit, caster_unit) and Prerequisite.names_creatures?(id) ->
        Prerequisite.met_by_creature?(id, t.unit, caster_unit)

      true ->
        true
    end
  end

  # Has a damage row of this execution landed a Multi-Hit on the unit (Prerequisite type 271)? Read from the hit itself, so
  # nothing is rolled again. A hit that is still on its way has its roll already (`land_damage/6`). Any of the unit's
  # entries counts: a primary target in the area may have been hit as either.
  defp multi_hit_landed?(targets, guid) do
    Enum.any?(targets, fn %{unit: unit, effects: effects} ->
      unit.guid == guid and
        Enum.any?(effects, &(match?(%{damage: %{multi_hit: %{}}}, &1) or Map.get(&1, :multi_hit?, false)))
    end)
  end

  # (parameter type 7: the target's maximum health)
  @target_max_health 7
  @effect_parameter_types [:parameterType00, :parameterType01, :parameterType02, :parameterType03]
  defp players_health_share?(%{effectType: type} = effect, %{type: :player})
       when type in [@effect_damage, @effect_distributed_damage],
       do: Enum.any?(@effect_parameter_types, &(Map.get(effect, &1) == @target_max_health))

  defp players_health_share?(_effect, _caster_unit), do: false

  # The other kind: a creature's damage row that meets a player, or a unit of a player's. An attack can have one more row
  # for a kind of creature (Molten Torrent 39391 takes twice the health of Mordechai's turrets, Rupture 44171 four fifths of
  # a Logic Essence's), and a player is none of them (GitHub #2595). A creature that meets such a row is asked nothing, as
  # before: ours can stand for the one the row names under another id.
  # One prerequisite is left out: Murk's and Gurk's, 6742, on the damage of Grund Smash (39558) and Reckless Charge. The
  # three hits Grund Smash has for players (184849 to 184851, Spell4 39559) are aimed at a primary target its proxied cast
  # does not have here, so its lane would hurt nobody.
  @creatures_rows_left [6_742]
  defp creatures_row_on_player?(%{effectType: type, prerequisiteIdTargetApply: id}, unit, %{type: :creature})
       when type in [@effect_damage, @effect_distributed_damage] and id not in @creatures_rows_left,
       do: match?(%{type: :player}, unit) or is_integer(Map.get(unit, :owner_guid))

  defp creatures_row_on_player?(_effect, _unit, _caster_unit), do: false

  # A Proxy row's target prerequisite (dataBits07), checked with the caster as the other unit.
  # One with a condition `Spell.Prerequisite` has no rule for (`handled?/1`) is not checked, so an
  # unknown condition never stops a proxy that started before. A periodic Proxy row runs through
  # `Spell.AuraEffects`, and `periodic_tick/3` checks it on each tick.
  defp proxy_target_holds?(id, target, caster),
    do: id in [0, nil] or not Prerequisite.handled?(id) or Prerequisite.met?(id, target, caster)

  # A counter's Proxy that asks for its own spell's stacks (Prerequisite type 60 on the spell the row
  # belongs to) counts the stack this execution puts on the target (GitHub #2588). The two such rows
  # are the Medic's tier counters: Discharge's "T4 Counter" (59980, row 212803: 3 stacks -> the extra
  # hit 41254) and Emission's "T8 Counter/Heal" (52223, row 212854: 3 stacks -> the extra heal 80392).
  # Each tick of the ability adds one stack (cap 3, 600 ms), and the tooltips give the bonus "after
  # landing a hit with all ticks"; read before that stack, the count stays one short on the last tick
  # and the bonus never came. (`id` is that prerequisite.)
  @prerequisite_spell_stack 60

  defp with_own_stack(id, target, %{id: spell4_id}, caster_unit) do
    if counts_own_stacks?(id, spell4_id) do
      key = {spell4_id, caster_unit.guid}
      stacks = Map.get(target, :aura_caster_stacks) || %{}
      cap = max(BezgelorWorld.Spell.Auras.rule(spell4_id).cap, 1)
      Map.put(target, :aura_caster_stacks, Map.put(stacks, key, min(Map.get(stacks, key, 0) + 1, cap)))
    else
      target
    end
  end

  defp with_own_stack(_id, target, _spell4, _caster_unit), do: target

  # A Proxy row's caster prerequisite (dataBits06). One that asks for its own spell's stacks reads those
  # the caster put on itself, with the one this execution adds, as `with_own_stack/4` does on a target.
  # Two rows ask so: Collider's Residual Energy (79729, row 210176: at least 2 stacks -> 79730, the
  # Actuator; GitHub #1874) and a deprecated Quantum Cascade counter (60094, row 208408). Any other is
  # checked with `other` as the other unit, the caster under the auras this execution puts on it
  # (`with_own_aura/3`).
  defp proxy_caster_holds?(effect, spell4, caster_unit, other) do
    id = Map.get(effect, :dataBits06, 0)

    if counts_own_stacks?(id, Map.get(spell4, :id)) do
      Prerequisite.met?(id, with_own_stack(id, caster_unit, spell4, caster_unit), caster_unit)
    else
      Prerequisite.met?(id, with_own_aura(id, caster_unit, spell4), other)
    end
  end

  # A Proxy row whose caster prerequisite asks that the caster is under the row's own spell (type 15) counts
  # the aura this execution puts on it, as `with_own_stack/4` counts the stack. One row asks so:
  # the Warrior's "Atomic Spear - Fluff" (50150, row 228532), cast by each Glance. It puts itself on for 5 s
  # (row 119199, orderIndex 0) and then (orderIndex 2) proxies the counter 58556 under 37033, which asks for
  # 50150; read before that aura, the first Glance gave no stack ("Each Glance increases damage dealt by the
  # next Atomic Spear", text 517878; GitHub #2911).
  defp with_own_aura(id, caster_unit, %{id: spell4_id}) do
    if Prerequisite.asks_under_spell?(id, spell4_id) and puts_on_caster?(spell4_id),
      do: Map.update(caster_unit, :auras, [spell4_id], &[spell4_id | &1 || []]),
      else: caster_unit
  end

  defp with_own_aura(_id, caster_unit, _spell4), do: caster_unit

  defp puts_on_caster?(spell4_id) do
    Enum.any?(Store.get_spell4_effects(spell4_id), fn row ->
      (Map.get(row, :durationTime) || 0) > 0 and (Map.get(row, :delayTime) || 0) == 0 and
        Bitwise.band(Map.get(row, :targetFlags) || 0, @target_caster) != 0
    end)
  end

  defp counts_own_stacks?(id, spell4_id) when is_integer(id) and id > 0 do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        Enum.any?(0..2, fn i ->
          Map.get(row, :"prerequisiteTypeId#{i}") == @prerequisite_spell_stack and
            Map.get(row, :"objectId#{i}") == spell4_id
        end)

      _ ->
        false
    end
  end

  defp counts_own_stacks?(_id, _spell4_id), do: false

  # Whirlwind's Empower and Tier 8 Unstable Anomaly's High Voltage follow the
  # damage row on the same target. A fully absorbed hit still has a damage result.
  @unstable_anomaly_high_voltage_proxy 228_832
  @landed_stack_proxy_rows [
    209_929,
    209_930,
    209_931,
    209_932,
    209_933,
    @unstable_anomaly_high_voltage_proxy
  ]
  defp proxy_target_eligible?(%{id: id}, %{effects: effects}, _caster)
       when id in @landed_stack_proxy_rows,
    do: Enum.any?(effects, &match?(%{entry: %{effectType: @effect_damage}, damage: %{}}, &1))

  # Ruin's bonus proxy runs between the normal and stealth DoT rows. Either DoT needs a
  # damageable target that is not immune, even if the target still appears in the telegraph.
  defp proxy_target_eligible?(%{id: 229_867}, %{unit: target}, caster),
    do: can_apply_periodic_damage?(target, caster) and not immune?(target, @effect_damage, caster)

  # The burst of a scanned Fiera Flower or Beryl Bush (scan buffs 27890 and 41351, rows 89956 and 92739: 40516 and
  # 41352, within 3 m). The plant defends itself against "any unprotected organics nearby"; the rows take everyone
  # but a scanbot (prerequisite 14480) and the target mechanic has the flag for allies. Cast by the scientist, they
  # would only hurt the foes beside it, so they stay off.
  defp proxy_target_eligible?(%{id: id}, _target, _caster) when id in [89_956, 92_739], do: false

  defp proxy_target_eligible?(effect, %{unit: target}, %{type: :player}),
    do: not ProxyRow.second_column?(effect) or swat_tool_target?(effect, target)

  defp proxy_target_eligible?(effect, _target, caster), do: casts_proxy_row?(effect, caster)

  # A Soldier's SWAT tool whose Proxy row names its hit in `dataBits01` (the Spider Scorcher 30898, the
  # Flamethrower 32176) burns only the creatures its mission counts (docs/design/designed-values.md).
  defp swat_tool_target?(effect, target) do
    tool = Map.get(effect, :spellId)

    not BezgelorData.Paths.swat_tool_spell?(tool) or
      MapSet.member?(BezgelorData.Paths.swat_tool_targets(tool), Map.get(target, :creature_id))
  end

  # Soldier mission 1712: Plant Explosives proxies a ground hazard from the Fuel Tank,
  # not a player attack. The ordinary proxy moves the blast to the player and cannot hit them.
  defp apply_effect(
         @effect_proxy,
         %{id: 69_065, dataBits00: 34_729} = effect,
         effect_id,
         %{unit: %{creature_id: 31_125, guid: tank}} = target,
         index,
         %{id: 34_728},
         %{type: :player},
         _opts,
         {targets, actions, proxies}
       ) do
    info = %{entry: effect, effect_unique_id: effect_id, proxy: true}
    targets = List.replace_at(targets, index, %{target | effects: target.effects ++ [info]})
    {targets, actions ++ [{:fuel_tank_blast, tank}], proxies}
  end

  # A proxy makes the caster cast another spell (NexusForever has the *target*
  # cast it; the tables disagree: spells proxied from telegraph targets put
  # their effects on the primary target or the caster, as Relentless Strikes'
  # hit does with its Kinetic Energy grant, Vital on the caster). On a target
  # other than the caster, that target is the proxied cast's primary target.
  #
  # dataBits04 caps the proxied casts per execution (0xFFFFFFFF: no cap; the
  # tooltips print a count above 1, Epiphany's "up to 3 allies healed"). A 1
  # caps a proxied spell that lands only on the caster (Relentless Strikes'
  # Kinetic Energy, one grant however many foes); one that acts on its primary
  # target, the unit the row hit, is cast once per unit (`proxy_limit/1`).
  # dataBits06 is a caster prerequisite (all 470 non-zero
  # values are Prerequisite ids) and dataBits07 a prerequisite on the target,
  # checked with the caster as the other unit (all 257 non-zero values are
  # Prerequisite ids): Fissure's 180568 proxies the Devastator Probes detonation
  # only onto a target carrying a probe of this Medic (29942).
  # dataBits03 is the chance of the cast (`proxy_chance_met?/3`), rolled once everything else allows it.
  defp apply_effect(@effect_proxy, effect, effect_id, t, index, spell4, caster_unit, opts, acc) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id, proxy: true}
    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

    target =
      cond do
        t.unit.guid != caster_unit.guid -> %{target_id: t.unit.guid}
        # A creature's cast that named itself as its target (a script's self cast, its
        # Moment of Opportunity) whose Proxy row aims at the primary target (not the
        # caster) and meets its target prerequisite proxies a spell that names itself
        # too, so the proxied spell's rows aimed at the primary target land on it (the
        # tutorial turret's Moment of Opportunity 85472 proxies Turret Immune, targetFlags
        # 2, after 15 s). Other proxies keep no target, as before.
        self_proxy?(effect, t, caster_unit, spell4) -> %{target_id: caster_unit.guid}
        true -> %{}
      end

    fired = Enum.filter(proxies, &(&1.proxy_effect_id == effect_id))

    room? =
      case proxy_limit(effect) do
        :per_unit -> not Enum.any?(fired, &(Map.get(&1, :target_id) == target[:target_id]))
        limit -> length(fired) < limit
      end

    deferred = deferred_caster_prerequisite(effect, spell4, caster_unit)

    # A proxy that names its caster as the target is checked against that caster: Affinity's restore
    # (79244) asks for a stack the Spellslinger put on itself (36977, type 130).
    other = if target[:target_id] == caster_unit.guid, do: caster_unit

    proxies =
      if room? and not scripted_proxy?(effect, caster_unit) and
           proxy_target_eligible?(effect, t, caster_unit) and
           (deferred > 0 or proxy_caster_holds?(effect, spell4, caster_unit, other)) and
           proxy_target_holds?(
             Map.get(effect, :dataBits07, 0),
             with_own_stack(Map.get(effect, :dataBits07, 0), t.unit, spell4, caster_unit),
             caster_unit
           ) and proxy_chance_met?(effect, caster_unit, opts) do
        proxies ++
          [
            effect
            |> proxied_spell()
            |> Map.merge(target)
            |> Map.put(:proxy_effect_id, effect_id)
            |> Map.put(
              :proxy_delay_ms,
              proxy_delay(effect, spell4) + missile_delay(effect, spell4, caster_unit, Map.get(t.unit, :position))
            )
            |> with_caster_prerequisite(deferred)
          ]
      else
        proxies
      end

    {targets, actions, proxies}
  end

  # ProxyLinearAE: the caster casts dataBits00 at each point of a line from the unit the row hit,
  # along the caster's facing turned by dataBits01 (Spell.LinearProxy), one point after another
  # (`spread_ms`, which every caster waits for). Each cast lands at its point (`ground_position`,
  # and `proxy_point` for its telegraphs placed at the caster). The row's own delayTime is waited
  # for as a Proxy's is (`proxy_delay/2`).
  defp apply_effect(
         @effect_proxy_linear_ae,
         effect,
         effect_id,
         t,
         index,
         spell4,
         caster_unit,
         _opts,
         acc
       ) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id, proxy: true}
    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

    proxies =
      case {LinearProxy.spell4_id(effect), Map.get(t.unit, :position)} do
        {id, {_, _, _} = origin} when id > 0 ->
          proxies ++
            for point <- LinearProxy.points(effect, origin, yaw(caster_unit)) do
              %{
                spell4_id: id,
                proxy_effect_id: effect_id,
                proxy_delay_ms: proxy_delay(effect, spell4),
                spread_ms: point.at_ms,
                ground_position: point.position,
                proxy_point: %{position: point.position, yaw: point.yaw}
              }
            end

        _ ->
          proxies
      end

    {targets, actions, proxies}
  end

  # VitalModifier that gives its caster Health as a share of its maximum health: no dataBits01, and
  # parameter type 8 (caster maximum health) as the row's only parameter. Amplification Spike
  # raises the maximum by 20 to 30 % and gives gain / (1 + gain) of it (0.16667 to 0.23077),
  # "health equal to the amount gained": a share of the maximum its own Boost has raised. So the
  # zone takes the maximum when it applies this, after the actions of the rows before it.
  defp apply_effect(
         @effect_vital_modifier,
         %{dataBits00: 1, parameterType00: 8, parameterValue00: share} = effect,
         effect_id,
         %{unit: %{guid: guid}} = t,
         index,
         spell4,
         %{guid: guid},
         opts,
         {targets, actions, proxies}
       )
       when share > 0 and not is_map_key(effect, :dataBits01) and
              not is_map_key(effect, :parameterType01) do
    info = %{entry: effect, effect_unique_id: effect_id}
    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
    {targets, actions ++ [rescue_heal({:sap_vital, guid, 1, share}, spell4, opts)], proxies}
  end

  # VitalModifier: change the target's Vital dataBits00 by dataBits01 (signed), or by a share of
  # its maximum (dataBits05, `Vital.max_share/1`).
  # The zone applies it (players only) and tells the client the new value.
  defp apply_effect(
         @effect_vital_modifier,
         effect,
         effect_id,
         t,
         index,
         spell4,
         caster,
         opts,
         acc
       ) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id}
    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

    action = vital_change(t.unit.guid, effect, vital_modifier_stacks(effect, caster))

    {targets, actions ++ [rescue_heal(action, spell4, opts)], proxies}
  end

  # DistributedDamage: a Damage whose amount the units it hits share (`opts[:share]`, set in
  # dispatch_effect/6; DamageCalculator reads the row's dataBits00/01 as for Damage).
  defp apply_effect(
         @effect_distributed_damage,
         effect,
         effect_id,
         t,
         index,
         spell4,
         caster_unit,
         opts,
         acc
       ),
       do:
         apply_effect(@effect_damage, effect, effect_id, t, index, spell4, caster_unit, opts, acc)

  # SapVital: the target's Vital dataBits00 changes by a share of its maximum, dataBits02 (a
  # float, percent). dataBits03 1 gives it, and a negative percent then takes it; 0 and 2 take it.
  # The zone applies it. dataBits01 and 04 are not read.
  # Health a player takes from another player is a hit, and lands only between two who may fight, as Damage does.
  defp apply_effect(@effect_sap_vital, effect, effect_id, t, index, _spell4, caster_unit, _opts, acc) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id}

    percent =
      case <<Map.get(effect, :dataBits02, 0) || 0::unsigned-32>> do
        <<f::float-32>> -> f
        _ -> 0.0
      end

    sign = if Map.get(effect, :dataBits03, 0) == 1, do: 1, else: -1
    percent = if sign == -1, do: abs(percent), else: percent
    vital = Map.get(effect, :dataBits00, 0)
    share = sign * percent / 100

    if vital == @vital_health and share < 0 and not may_take_health?(t.unit, caster_unit) do
      acc
    else
      targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
      action = if share != 0 and vital > 0, do: [{:sap_vital, t.unit.guid, vital, share}], else: []
      {targets, actions ++ action, proxies}
    end
  end

  # DamageShields: the target's shield alone loses the row's value (`DamageCalculator.base_damage/3`, the client's own
  # formula). All five rows of the client are aimed at the caster. Three are what an imbuement's item special costs its
  # wearer (82315, 82319, 82337); nothing casts the other two yet: Reserve Capacitor (82322) and the Warrior's Energized
  # Arms set (82710) wait for triggers the server does not read for them (150, and 10 of 82706). Not rolled, not mitigated
  # (designed: docs/design/designed-values.md, "Imbuements"). The zone applies it.
  defp apply_effect(@effect_damage_shields, effect, effect_id, t, index, _spell4, caster_unit, _opts, acc) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id}
    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
    amount = DamageCalculator.base_damage(attacker(caster_unit), attacker(t.unit), effect)
    {targets, actions ++ if(amount > 0, do: [{:drain_shield, t.unit.guid, amount}], else: []), proxies}
  end

  # Damage over time (a tickTime and a duration): an aura on the target that
  # deals the effect's damage every tick for the duration (`periodic_tick/3`,
  # driven by the zone). The SpellGo entry shows it as a debuff.
  defp apply_effect(@effect_damage, effect, effect_id, t, index, spell4, caster_unit, opts, acc)
       when is_map_key(effect, :tickTime) and
              :erlang.map_get(:tickTime, effect) > 0 and
              is_map_key(effect, :durationTime) and
              :erlang.map_get(:durationTime, effect) > 0 do
    {targets, actions, proxies} = acc

    if can_apply_periodic_damage?(t.unit, caster_unit) or own_burn?(t.unit, caster_unit, spell4) do
      info = %{entry: effect, effect_unique_id: effect_id, time_remaining: effect.durationTime}
      targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

      aura = %{
        effect_unique_id: effect_id,
        effect_id: effect.id,
        spell4_id: spell4.id,
        type: @effect_damage,
        cc_state: nil,
        caster_guid: caster_unit.guid,
        duration: effect.durationTime,
        periodic: %{
          effect: effect,
          spell4: spell4,
          caster: attacker(BezgelorWorld.Spell.Unit.storable(caster_unit)),
          tick_ms: effect.tickTime,
          root_spell4_id: Keyword.get(opts, :root_spell4_id, 0)
        }
      }

      {targets, actions ++ [{:apply_aura, t.unit.guid, aura}], proxies}
    else
      acc
    end
  end

  # Transference (5, the Stalker's Nano Virus): Damage that restores its caster by what it did times dataBits05 (a float,
  # 1.0; `drains/3`); periodic rows too (the DoT's ticks heal). Designed: NexusForever has no handler. A hit's and
  # a tick's combat log is the client's Transference entry.
  defp apply_effect(@effect_transference, effect, effect_id, t, index, spell4, caster_unit, opts, acc) do
    {_targets, before, _proxies} = acc
    # (what its hits on earlier targets restored counts: each entry says what this hit gives)
    opts = Keyword.put(opts, :drain_to, restored_by(caster_unit, before))
    apply_effect(@effect_damage, effect, effect_id, t, index, spell4, caster_unit, opts, acc)
  end

  defp apply_effect(@effect_damage, effect, effect_id, t, index, spell4, caster_unit, opts, acc) do
    {targets, actions, proxies} = acc
    # `current_unit/2` answers with the unit's first entry, so this entry's own mark is put back (`mark_second_entry/2`).
    victim =
      targets
      |> current_unit(t.unit)
      |> Map.delete(:landed_again?)
      |> Map.merge(Map.take(t.unit, [:landed_again?]))

    info = %{entry: effect, effect_unique_id: effect_id}

    {info, new_actions} =
      cond do
        # (dropped, as for an invulnerable unit: a pet the spell does nothing else to is not shown as hit)
        spares_pet?(victim, spell4) ->
          {Map.put(info, :dropped, true), []}

        can_damage?(victim, caster_unit) or friendly_hit?(victim, spell4) ->
          damage_target(victim, caster_unit, effect, spell4, info, opts)

        # An evading creature (leashed, running home) is immune: the client
        # shows it (CombatLogImmune) and nothing lands.
        Map.get(victim, :evading?, false) and victim.alive? ->
          log =
            encode(%ServerCombatLog{
              entry:
                {:immune,
                 %{
                   cast_data: %{
                     caster_id: caster_unit.guid,
                     target_id: victim.guid,
                     spell4_id: spell4.id,
                     combat_result: @combat_result_avoid
                   }
                 }}
            })

          {Map.put(info, :dropped, true), [{:to_all, :server_combat_log, log}]}

        true ->
          {info, []}
      end

    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

    # A launch preview is not a landed hit and must not suppress later effect rows.
    targets =
      if opts[:defer_hit],
        do: targets,
        else: track_health(targets, victim.guid, Map.get(info, :damage))

    {targets, actions ++ new_actions, proxies}
  end

  # Health that a death save's spell gives by a VitalModifier row (To the Pain, 41133; quest 6341's Flame of Faith,
  # 42084) is told as a heal of that spell. A Heal row's amount is in the ServerSpellGo; the client has nothing to
  # show of a VitalModifier's (its effect class has no show method, WildStar64.exe 0x1407187a4), so the health rose
  # and no message said by what.
  defp rescue_heal({kind, guid, @vital_health, share} = action, spell4, opts)
       when kind in [:vital_share, :sap_vital] and share > 0 do
    if Keyword.get(opts, :death_save, false), do: {:rescue_heal, guid, share, spell4.id}, else: action
  end

  defp rescue_heal(action, _spell4, _opts), do: action

  defp vital_change(guid, effect, stacks) do
    vital = Map.get(effect, :dataBits00, 0)

    case Vital.max_share(effect) do
      nil -> {:modify_vital, guid, vital, Vital.signed(Map.get(effect, :dataBits01, 0)) * stacks}
      share -> {:vital_share, guid, vital, share}
    end
  end

  # Rage's 250 ms child drains 5 Kinetic Energy for each current stack.
  # Per-caster counts count an application, not each of its three effect rows.
  defp vital_modifier_stacks(%{id: 210_352}, %{guid: guid} = caster),
    do: caster |> Map.get(:aura_caster_stacks, %{}) |> Map.get({79_757, guid}, 0)

  defp vital_modifier_stacks(_effect, _caster), do: 1

  # Periodic VitalModifier rows checked to give their amount for each stack. Invigorate (70831, Tier 8
  # Whiplash and Shred): "Regenerating 1 Suit Power every 1s per stack" (text 574709). A stack cap alone does
  # not say so: the other rows keep one application's amount (docs/design/designed-values.md).
  @verified_stack_vital_ticks [181_092]
  defp vital_tick_stacks(%{effect_id: id, stacks: stacks}) when id in @verified_stack_vital_ticks, do: stacks
  defp vital_tick_stacks(_aura), do: 1

  # dataBits00 is the Spell4 to cast, or with dataBits08 = 1 a Spell4Base cast at
  # the caster's tier (`at_casters_tier/2`; the Warrior auto-attack proxies Relentless Strikes, base
  # 18309, this way; read as a Spell4 id, 18309 is an unrelated Brawler stun).
  # The proxy effect's own delayTime beyond the delay the whole execution already waited
  # (`effect_delay/1`): the proxied spell is cast that much later (`{:delayed_cast, ms, request}`),
  # a creature's with the exceptions of `proxy_wait/3` (#303).
  #
  # Designed: the Fire Extinguisher's water (34673, "SWAT: Emberwood Extinguisher") takes 750 ms to put a plant out. Its
  # row names no delay; in the recording of the beta the count comes more than 0.5 s and less than 1 s after the cone
  # (https://www.youtube.com/watch?v=xxmGd8y-ACY, 0:30.5 to 0:31.25). The 34716 it casts has a channelInitialDelay of 1 s.
  defp proxy_delay(_effect, %{id: 34_673}), do: 750

  defp proxy_delay(effect, spell4),
    do: max((Map.get(effect, :delayTime) || 0) - effect_delay(spell4), 0)

  # A ProxyRandomExclusive row's own delayTime is waited for as a Proxy's is: "Recommended Doses" (8062, 7757) takes
  # the gun in hand at once and shoots 500 ms later (41093, 69507; recordings of both).
  defp random_proxy_waits({targets, actions, proxies}, %{effectType: @effect_proxy_random_exclusive} = effect, id, spell4) do
    ms = proxy_delay(effect, spell4)

    proxies =
      if ms > 0,
        do: Enum.map(proxies, &if(&1[:proxy_effect_id] == id, do: Map.put(&1, :proxy_delay_ms, ms), else: &1)),
        else: proxies

    {targets, actions, proxies}
  end

  defp random_proxy_waits(result, _effect, _effect_id, _spell4), do: result

  # The flight of the missile a player's Proxy row waits for (`HitTiming.proxy_timing/3`), to where the row lands: the
  # Mortar Strike's blast comes as the shell does. Not waited for (docs/design/designed-values.md, "A missile's
  # flight before a proxied hit"): a row with the caster among its targets, and one whose spell gives its caster a
  # class resource and nothing else (a Psi Point): a queued finisher would go off before it (GitHub #1488). A creature's
  # cast does not wait (GitHub #303).
  defp missile_delay(effect, spell4, %{type: :player, position: {_, _, _} = from} = unit, {_, _, _} = to) do
    with 0 <- Bitwise.band(Map.get(effect, :targetFlags, 0) || 0, @target_caster),
         %{} = timing <- HitTiming.proxy_timing(effect, spell4, unit),
         false <- own_resource?(Map.get(effect, :dataBits00, 0)) do
      HitTiming.impact_ms(timing, from, to)
    else
      _ -> 0
    end
  end

  defp missile_delay(_effect, _spell4, _unit, _to), do: 0

  defp own_resource?(spell4_id) do
    rows = Store.get_spell4_effects(spell4_id)

    rows != [] and Enum.all?(rows, &(Map.get(&1, :targetFlags) == @target_caster)) and
      Enum.any?(rows, &(Map.get(&1, :effectType) == @effect_vital_modifier))
  end

  # A Proxy row's caster prerequisite (dataBits06) is tested when the proxy goes off: a proxy
  # delayed by its row's delayTime carries it to its cast (`cast/4`), which casts nothing when it no longer holds. Tested
  # when the row ran, a prerequisite on what an earlier proxy of the same cast puts on could never
  # hold: Tactical Retreat 38912 proxies its 2 s stealth 38913 at 250 ms and "Stealth - Stalker -
  # On" 38784 at 2000 ms under 30001 (SpellObj group 512, a group of 38913), so the lasting stealth
  # is cast only while the short one is still up. Returns the prerequisite id to defer, or 0.
  defp deferred_caster_prerequisite(effect, spell4, unit) do
    prerequisite = Map.get(effect, :dataBits06, 0) || 0

    if prerequisite > 0 and
         proxy_wait(unit, proxied_spell(effect), proxy_delay(effect, spell4)) > 0,
       do: prerequisite,
       else: 0
  end

  defp with_caster_prerequisite(request, 0), do: request
  defp with_caster_prerequisite(request, id), do: Map.put(request, :caster_prerequisite, id)

  # A proxied spell the caster's script casts itself (`scripted_proxies` in its script flags, `Spell.Unit`): the
  # Proxy row does not cast it too. Wrathbone's Magma Rock (77003) proxies the eight shard circles (77004, 77018 ...
  # 77030) at the units it hits; his script spawns the shards, and each holds its own circle on while it flies
  # (`Scripts.ProtogamesAcademy.Shrapnel`). Cast by the rock, a circle was a spell nobody held on, so its periodic Proxy
  # row stayed on the player the rock hit as an endless aura, and Magma Shard (77006) ticked on them for good,
  # wherever they went (playtest, 2026-12-16: only after a hit by the falling rock).
  defp scripted_proxy_spell?(%{spell4_id: id}, %{scripted_proxies: [_ | _] = ids}), do: id in ids
  defp scripted_proxy_spell?(_proxied, _unit), do: false

  # Follow-up spells that never wait for a creature, each with its reason.
  @at_once_by_name [
    # The Elementalists' Living Fireball (Siege of Tempest Refuge), 3 s after 29286: it has no telegraph of its own and
    # hits its marked player wherever they stand, also outside the drawn circle, so 3 s to step out would help nobody.
    29_287,
    # Laveka's Absorb Healing End Bomb (Redmoon Terror), 10 s after the debuff 75608 of her skeletons' breath: a 6 s
    # stun with nothing drawn. The debuff's text (749242) says it comes only if the debuff is not removed in that time;
    # we read: by healing through what it absorbs (effect type 144). The server has no healing absorption yet: with it,
    # this entry goes and the bomb waits for its row, if the debuff is still there.
    75_610,
    # The Operants' Chest Burst (Initialization Core Y-83), 40 s after Strain Incubation (49303): the encounter's
    # script times that burst itself and calls it off for a player who was cleansed.
    48_608
  ]

  # How long a proxied spell due `ms` after its cast went off is waited for. It has to come where and when the row says:
  # Leap's ForcedMove (43051) proxies its landing hit (43046, 700 ms), and the landing is where the jump ends, not at
  # take-off. The same for a creature: the Forgemaster's fire (58767) lands with his swing, 866 ms in. A creature's row
  # less than `@same_moment_ms` later goes off at once, as its hits do (such delays order the rows).
  defp proxy_wait(%{type: :creature}, %{spell4_id: id}, _ms) when id in @at_once_by_name, do: 0
  defp proxy_wait(%{type: :creature}, _proxied, ms) when ms < @same_moment_ms, do: 0
  defp proxy_wait(_unit, _proxied, ms), do: ms

  # What a bot's button commands its bot with is cast at the one unit the button took (`DesignedLinks.aimed_command?/1`):
  # its target, which comes first when the bot may be sent at it (`bot_target?/4`: not at a friend or a corpse), else
  # the foe it found. A foe nearer than the target is in the button's shape too, and made the bot act twice. With no
  # unit taken it is cast on the caster, as any designed link.
  defp aimed_command(spell4, targets, unit, world) do
    with true <- DesignedLinks.aimed_command?(spell4),
         %{unit: %{guid: guid}} <-
           Enum.find(targets, &(aimed_at?(&1) and bot_target?(&1.unit, unit, spell4, Map.get(world, :world_id)))) ||
             Enum.find(targets, &(in_telegraph?(&1) and strikable?(&1.unit, unit))) do
      %{target_id: guid}
    else
      _ -> %{}
    end
  end

  defp aimed_at?(%{flags: flags}), do: Bitwise.band(flags, @target_primary) != 0
  defp in_telegraph?(%{flags: flags}), do: Bitwise.band(flags, @target_telegraph) != 0

  @doc """
  May `owner` send its bot at `target` (`Spell.Unit` maps) with the button spell `button`: a unit the owner may hurt
  (`damageable?/2`: alive and a foe) that the button reaches (`BezgelorWorld.Sight.reaches/4`; the view range for a
  `button` with no range or nil)? A press with any other unit selected sends the bot at the foe the press took.
  """
  @spec bot_target?(map(), map(), map() | nil, non_neg_integer() | nil) :: boolean()
  def bot_target?(target, owner, button, world_id),
    do: strikable?(target, owner) and BezgelorWorld.Sight.reaches(owner, target, button, world_id) == :ok

  # A point of a ProxyLinearAE line that the zone casts from a helper unit at the point: the client
  # draws such a spell's caster rows on its caster, wherever the server says it lands (Spew
  # Titanium Ore 40577's 15 circles all under the wurm; a community tester, 2026-12-15).
  defp helper_point?(unit, proxied),
    do: Map.get(unit, :proxy_helpers, false) == true and Map.has_key?(proxied, :proxy_point)

  # Personal Defense Unit's caster-targeted proxy delivers mitigation whose effect rows
  # target the child's primary unit, not its caster. All of its ranks use this layout.
  # So does the Medic's Restrictor (Spell4Base 22861) at its eighth tier (GitHub #2588): its
  # caster-aimed row 179953 casts "Restrictor - T8" (70663), whose one row (179829, aimed at the
  # primary target) is the Deflect the tier text grants the Medic ("Grants a Defense for 4s.
  # Defense: Increases Deflect Chance by ...", Spell4 60010's LAS tier text).
  # And Projected Spirit's (21812, GitHub #2911): its row casts the line heal (`@once_per_cast_lines`) at the
  # Esper, and the line's own row, aimed at its primary target and its area, is the heal "to yourself".
  @self_proxy_bases [28_614, 22_861, 21_812]

  defp self_proxy?(%{targetFlags: @target_caster}, _target, %{type: :player}, %{
         base_spell_id: base
       })
       when base in @self_proxy_bases,
       do: true

  # Mending Probes' eighth tier (GitHub #2588): when the probes' HoT saves its holder from death
  # (row 180618, type 121) it casts "Mending Probes - T8 Proxy" (79535) at the holder, and that spell's
  # two Proxy rows, aimed at its primary target, cast "Recently Saved" (77637) and the detonation
  # (60225, "Detonate triggers upon taking damage that would normally cause death", Spell4 60169's
  # tier text). When the holder is the Medic who cast the probes, the primary target is the caster
  # and the proxies went out with no target: the detonation healed no one and left the probes on.
  # Flash's detonation of the probes, from their fourth tier, has the same shape (GitHub #2911):
  # Flash casts "Mending Probes - Detonate Holder" (70756) at each holder, the Medic included, and
  # its five rows, one for each rank of the probes, cast the detonations 60221 to 60225.
  # The Medic's AMP Health Probes (GitHub #2911): a critical hit taken casts "Health Probes - Proxy"
  # (60890) at the Medic, whose one row, 147738, aimed at the caster, casts the probe (60886). The
  # probe's SummonTrap row is aimed at the primary target, so with no target no probe was placed. It is
  # the only Proxy row aimed at the caster whose spell places a trap.
  @self_proxy_rows [147_738, 209_364, 209_365, 180_595, 180_596, 180_597, 180_598, 180_599]

  defp self_proxy?(%{id: id}, _target, _caster_unit, _spell4) when id in @self_proxy_rows, do: true

  # Any other Proxy row a player's spell aims at the caster alone, when all that its spell does to its
  # primary target is heal it, change its properties or give it interrupt armor (GitHub #2911). The tooltips
  # give those rows to the caster: Decimate "gain a Defense for $(eff=113225.durationMS)s" (row 113229 casts
  # 48113), Stim Drone "Restore $(eff=86849.input0pct) health and grant a Boost to yourself" (row 86847
  # casts 39566). A spell that does anything else to its primary target (a field's visual, a forced move,
  # another proxy) keeps no target, as before.
  @self_support_effects [
    @effect_heal,
    @effect_unit_property_modifier,
    @effect_modify_interrupt_armor
  ]

  defp self_proxy?(%{targetFlags: @target_caster} = effect, _target, %{type: :player}, _spell4) do
    rows = proxied_primary_rows(effect)
    rows != [] and Enum.all?(rows, &(Map.get(&1, :effectType) in @self_support_effects))
  end

  # Affinity restores the Spellslinger with the same spells as the ally: "Proc - Proxy Heal" (Spell4Base
  # 54965) proxies "Proc - Heal" (54847), which proxies the stack removal, every row aimed at the
  # primary target. When that is the Spellslinger itself, the proxies pass it on.
  @affinity_restore_bases [54_965, 54_847]

  defp self_proxy?(%{targetFlags: @target_primary}, _t, %{type: :player}, %{base_spell_id: base})
       when base in @affinity_restore_bases,
       do: true

  # A creature's explicitly self-targeted Primary proxy passes itself on as the target
  # (the tutorial turret's Moment of Opportunity 85472 proxies Turret Immune this way).
  defp self_proxy?(effect, t, caster_unit, _spell4) do
    flags = Map.get(effect, :targetFlags, 0) || 0

    Map.get(caster_unit, :type) == :creature and Map.get(t, :self_named, false) and
      Bitwise.band(flags, @target_primary) != 0 and Bitwise.band(flags, @target_caster) == 0 and
      Prerequisite.met?(Map.get(effect, :prerequisiteIdTargetApply, 0), caster_unit)
  end

  # A ground-targeted cast aimed at no unit: its Proxy rows aimed at the primary target cast their
  # spell once, at the point (`with_ground_position/3` passes it on): GOOP Cannon 36528's row 176863
  # casts 69964, whose 5 m circle lands there. Designed: retail put an invisible unit at the point
  # (Spell4Base creature2IdPositionalAoe, Creature2 "Invisible Unit for Field Spell Visuals") as the
  # cast's primary target; until that unit exists, the point stands in for it for Proxy rows only.
  defp ground_proxies(spell4, %{ground_position: {_, _, _} = point}, targets, unit, params) do
    if Enum.any?(targets, &(Bitwise.band(&1.flags, @target_primary) != 0)) do
      []
    else
      for effect <- Store.get_spell4_effects(spell4.id),
          Map.get(effect, :effectType) == @effect_proxy,
          Map.get(effect, :id) != @unstable_anomaly_high_voltage_proxy,
          casts_proxy_row?(effect, unit),
          CastMethod.in_phase?(effect, Map.get(params, :phase, -1)),
          Vital.emm_applies?(effect, Map.get(params, :emm)),
          flags = Map.get(effect, :targetFlags, 0) || 0,
          Bitwise.band(flags, @target_primary) != 0 and Bitwise.band(flags, @target_caster) == 0,
          deferred = deferred_caster_prerequisite(effect, spell4, unit),
          deferred > 0 or Prerequisite.met?(Map.get(effect, :dataBits06, 0), unit),
          do:
            effect
            |> proxied_spell()
            |> Map.put(
              :proxy_delay_ms,
              proxy_delay(effect, spell4) + missile_delay(effect, spell4, unit, point)
            )
            |> with_caster_prerequisite(deferred)
    end
  end

  defp ground_proxies(_spell4, _cast, _targets, _unit, _params), do: []

  # A row that names its spell in `dataBits01` (`Spell.ProxyRow`) casts it for a player. A creature's cast leaves it
  # alone, as it always did (docs/design/designed-values.md); Mental Boon's and Annihilation's rows were read before.
  defp casts_proxy_row?(effect, %{type: type}) when type != :player,
    do: not ProxyRow.second_column?(effect) or from_data_bits01(effect) != nil

  defp casts_proxy_row?(_effect, _unit), do: true

  # Empty-point shots: a player spell that proxies its AoE onto each foe in a telegraph ahead (a
  # Proxy row aimed at telegraph targets) and, on retail, still fired it when no foe was there, at
  # the telegraph point farthest from the caster (a circle at the end of its lane, or the lane's end:
  # `far_end/2`).
  # The spell's base names a positional unit (Spell4Base creature2IdPositionalAoe). As for a ground
  # cast (Spell.FieldUnit), a cast that found no foe places that unit at the point and casts the
  # AoE at it, and the unit goes when that cast finishes. The unit is placed with the cast and the
  # AoE is cast at least `@field_unit_lead_ms` later (after its missile's flight, when that is longer): cast in the
  # same instant, the client dropped the first one. Proxy rows in `@not_at_empty_point` reward a foe hit and are not
  # cast at the point.
  #
  # Empty-point shots are kept to the spells listed.
  @shots_at_empty_point [
    # Rapid Fire: taps 1, 2 and 4, the T8 extra tap, and their Surged versions
    21_056,
    21_057,
    21_059,
    23_306,
    53_001,
    53_002,
    53_004,
    62_207,
    # Bio Shell
    25_538,
    # Pyrokinetic Flame
    22_282,
    # Mortar Strike
    25_739,
    # Telekinetic Storm's Hit, which the ability proxies onto the caster
    27_426,
    # Unstable Anomaly
    20_639,
    # Unsteady Miasma
    25_680,
    # Warden, for allies: "a line target [that] will attach a Warden to the end of the line or the ally with the
    # most missing health" (patch notes, 2016-08-15; GitHub #1126)
    19_379
  ]
  # Focus Point Add (Pyrokinetic Flame's Focus per foe hit)
  @not_at_empty_point [30_900]

  defp empty_point_proxies(%{base_spell_id: base} = spell4, cast, proxies, telegraphs, %{type: :player} = unit, params)
       when base in @shots_at_empty_point do
    rows =
      for effect <- Store.get_spell4_effects(spell4.id),
          Map.get(effect, :effectType) == @effect_proxy,
          Bitwise.band(Map.get(effect, :targetFlags, 0) || 0, @target_telegraph) != 0,
          CastMethod.in_phase?(effect, Map.get(params, :phase, -1)),
          Prerequisite.met?(Map.get(effect, :dataBits06, 0), unit),
          ProxyRow.spell(effect) not in @not_at_empty_point,
          Vital.emm_applies?(effect, Map.get(params, :emm)),
          do: effect

    # The cast's other Proxy rows (one on the caster, say) don't count: only a shot of its
    # telegraph-target row that found a foe does.
    shots = Enum.map(rows, &proxied_spell/1)
    fired? = Enum.any?(proxies, fn p -> Enum.any?(shots, &(Map.take(p, Map.keys(&1)) == &1)) end)

    with false <- fired?,
         nil <- Map.get(cast, :ground_position),
         [_ | _] <- telegraphs,
         {_, _, _} = point <-
           telegraphs |> Enum.map(&far_end(&1, unit)) |> Enum.max_by(&Telegraph.distance(unit.position, &1)),
         %{} = field <- FieldUnit.new(spell4, point, unit) do
      for effect <- rows,
          do:
            effect
            |> proxied_spell()
            |> Map.merge(%{
              target_id: field.guid,
              field_unit: field,
              places_field_unit: true,
              field_spawned: true,
              ground_position: field.position,
              target_position: field.position,
              proxy_delay_ms:
                max(
                  proxy_delay(effect, spell4) + missile_delay(effect, spell4, unit, point),
                  @field_unit_lead_ms
                )
            })
    else
      _ -> []
    end
  end

  defp empty_point_proxies(_spell4, _cast, _proxies, _telegraphs, _unit, _params), do: []

  # A field a player's shot lays where the foe it hit stands (Unsteady Miasma's 41491, GitHub #2413): the spell its Proxy
  # row casts is one for a point (`@target_type_field`) with a telegraph the client draws at the field position
  # (`@telegraph_at_field`), and its base names a positional unit. As for a shot that found no foe
  # (`empty_point_proxies/6`), that unit is placed and the spell cast at it. Cast at the foe itself, its field position
  # was the caster's: the area lay round the player.
  defp laid_at_foe(%{spell4_id: id, target_id: foe} = proxied, targets, %{type: :player, guid: guid} = unit)
       when is_integer(foe) and foe not in [0, guid] and not is_map_key(proxied, :field_unit) and
              not is_map_key(proxied, :ground_position) do
    with {:ok, spell4} <- Store.get(:spells, id),
         true <- field_at_point?(spell4),
         %{unit: %{position: {_, _, _} = point}} <- Enum.find(targets, &(&1.unit.guid == foe)),
         %{} = field <- FieldUnit.new(spell4, point, unit) do
      Map.merge(proxied, %{
        target_id: field.guid,
        field_unit: field,
        places_field_unit: true,
        field_spawned: true,
        laid_at_foe: true,
        ground_position: field.position,
        target_position: field.position,
        proxy_delay_ms: max(Map.get(proxied, :proxy_delay_ms, 0), @field_unit_lead_ms)
      })
    else
      _ -> proxied
    end
  end

  defp laid_at_foe(proxied, _targets, _unit), do: proxied

  # The point of a telegraph farthest along the caster's facing: a rectangle's (shape 7, a lane
  # from the caster) far end, its zPositionOffset plus its length (param02) ahead; any other
  # shape's position. A spell whose only row is its lane has no circle at the end to place at.
  @shape_rectangle 7
  defp far_end(%{telegraph_damage: %{damageShapeEnum: @shape_rectangle} = td}, unit) do
    length = Map.get(td, :param02, 0) || 0
    td = Map.update(td, :zPositionOffset, length, &((&1 || 0) + length))
    BezgelorCore.Telegraph.new(td, unit.position, yaw(unit)).position
  end

  defp far_end(%{position: position}, _unit), do: position

  # False Retreat's Return (Spell.DesignedLinks.marker_creature/2): the caster's own marker, the
  # nearest living unit of the creature the first press summoned that the caster owns, within the
  # Return's AoE range (Spell4AoeTargetConstraints maxRange, else its range), is its telegraph
  # target. nil marker for every other execution.
  defp with_marker(targets, spell4, cast, unit, world) do
    with id when is_integer(id) <-
           DesignedLinks.marker_creature(spell4, root_spell4_id(cast, spell4)),
         range = marker_range(spell4),
         %{} = marker <- marker(world, unit, id, range) do
      targets =
        if Enum.any?(targets, &(&1.unit.guid == marker.guid)),
          do: targets,
          else: targets ++ [target(@target_telegraph, marker)]

      {targets, marker}
    else
      _ -> {targets, nil}
    end
  end

  @doc false
  # (Public for the test that holds it to the search over whole units.) The caster's marker: the
  # nearest living unit of creature `id` it owns within `range`. The units near are tested on their
  # position first (`units_near/4`: only those within `range` are built whole), then on the rest.
  def marker(world, unit, id, range) do
    world
    |> units_near(
      unit.position,
      range + @search_margin,
      &(Telegraph.distance(unit.position, &1.position) <= range)
    )
    |> Enum.filter(fn u ->
      Map.get(u, :creature_id) == id and Map.get(u, :owner_guid) == unit.guid and
        Map.get(u, :alive?, true)
    end)
    |> Enum.min_by(&Telegraph.distance(unit.position, &1.position), fn -> nil end)
  end

  defp marker_range(spell4) do
    case Store.spell4_aoe_target_constraints(spell4.id) do
      %{maxRange: max} when is_number(max) and max > 0 -> max / 1
      _ -> (Map.get(spell4, :max_range) || 0.0) / 1
    end
  end

  # The casts proxied at the marker carry its position as their point, so the Damage Proxy they
  # cast at the caster takes its foes round the marker (`with_ground_position/3`).
  defp at_marker(proxies, nil), do: proxies

  defp at_marker(proxies, %{guid: guid, position: position}) do
    Enum.map(proxies, fn
      %{target_id: ^guid} = proxied -> Map.put(proxied, :ground_position, position)
      proxied -> proxied
    end)
  end

  # A creature whose script casts this proxied spell itself (`scripted_proxies` in its script flags): the
  # row casts nothing. The Cyclopean Parasite's Splattering Slime (57008) jumps twice and lands 57129 at each
  # landing; the row would cast it once, where the jumps begin (Scripts.InfestationCyclopean).
  defp scripted_proxy?(effect, %{scripted_proxies: [_ | _] = ids}),
    do: Map.get(effect, :dataBits08, 0) != 1 and ProxyRow.spell(effect) in ids

  defp scripted_proxy?(_effect, _unit), do: false

  # A Proxy row with a number of casts gives them to the others its area took before the caster: Epiphany "plants a
  # lesser thought seed in up to 3 allies healed", and the Esper takes a seed only when one is left.
  defp caster_last([{%{taken_by_area: true}, _} = own | others], @effect_proxy, effect) do
    if is_integer(proxy_limit(effect)), do: others ++ [own], else: [own | others]
  end

  defp caster_last(targets, _type, _effect), do: targets

  # How many casts a Proxy row makes in one execution: `:infinity`, a count, or `:per_unit` (one
  # for each unit it hit). Whiplash 39157 ("damage twice to $(spell=39157.aoeTc) foes", 5) has its
  # damage only in the slashes its Proxy rows cast at the telegraph targets, dataBits04 1, each a
  # Damage row aimed at its primary target; read as a cap of 1, one foe took them (issue 1234).
  # 1 is the column's usual value (8,500 of 16,929 Proxy rows) and the abilities that proxy their
  # hit this way say they hit several (Cripple, Flash Freeze, Chill, Collapse, Atomic Surge's damage
  # over time, Medic's Flash). Designed (docs/design/designed-values.md).
  defp proxy_limit(effect) do
    case Map.get(effect, :dataBits04, 0) do
      1 -> if proxied_acts_on_primary?(effect), do: :per_unit, else: 1
      n when is_integer(n) and n > 0 and n < 0xFFFF_FFFF -> n
      _ -> :infinity
    end
  end

  # A Proxy row's dataBits03, a float32 fraction, is the chance of its cast: the tooltips print it as one, "There is a
  # $(eff=143767.data03pct) chance that the cooldown of all Support Abilities are reduced" (Reaver, 0.3), and the spells
  # named "Combo Point 45% Chance" (30312) to "60% Chance" hold 0.45 to 0.6. 281 of the 16,929 rows have one between 0
  # and 1; the rest hold 1.0, 100.0, 1000.0 or 0 and always cast (GitHub #236). A player's cast rolls it only where the
  # spell modifies a cooldown (ModifySpellCooldown); the others cast each time, as before
  # (docs/design/designed-values.md).
  defp proxy_chance_met?(effect, caster_unit, opts) do
    chance = SupportEffects.bits_to_float(Map.get(effect, :dataBits03))

    if chance > 0 and chance < 1 and
         (Map.get(caster_unit, :type) != :player or proxies_cooldown_modifier?(effect)) do
      random = Keyword.get(opts, :random, fn low, high -> low + :rand.uniform(high - low) - 1 end)
      random.(0, 10_000) < round(chance * 10_000)
    else
      true
    end
  end

  # The chance of a periodic row, at each tick: of an aura a creature put on. One of a player's, or of a caster who is
  # gone, casts each time, as before.
  defp periodic_chance_met?(%{caster_guid: caster, periodic: p}, victim, opts) do
    unit = if victim.guid == caster, do: victim, else: Keyword.get(opts, :caster_unit)

    Map.get(unit || %{}, :type, :player) == :player or
      proxy_chance_met?(Map.get(p, :effect, %{}), unit, opts)
  end

  defp proxies_cooldown_modifier?(effect) do
    case proxied_spell(effect) do
      %{spell4_id: id} ->
        id
        |> Store.get_spell4_effects()
        |> Enum.any?(&(Map.get(&1, :effectType) == @effect_modify_spell_cooldown))

      _ ->
        false
    end
  end

  # Has the spell a Proxy row casts a row aimed at its primary target (0x2)?
  defp proxied_acts_on_primary?(effect), do: proxied_primary_rows(effect) != []

  # The rows aimed at the primary target (0x2) of the spell a Proxy row casts.
  defp proxied_primary_rows(effect) do
    id =
      case proxied_spell(effect) do
        %{spell4_base_id: base} ->
          case Store.get_spell4_for_tier(base, 1) do
            {:ok, %{id: id}} -> id
            _ -> nil
          end

        %{spell4_id: id} ->
          id
      end

    if is_integer(id) and id > 0,
      do:
        Enum.filter(
          Store.get_spell4_effects(id),
          &(Bitwise.band(Map.get(&1, :targetFlags, 0) || 0, @target_primary) != 0)
        ),
      else: []
  end

  # Whose anchor a Tether of this cast places (`Tether.to_place/2`): a player's on another unit always
  # does, a creature's when its request says so.
  defp place_tether_anchor(_cast, %{type: :player, guid: guid}, target) when guid != target,
    do: :player

  defp place_tether_anchor(cast, _unit, _target), do: Map.get(cast, :place_tether_anchor, false)

  defp proxied_spell(effect) do
    spell =
      case Map.get(effect, :dataBits08, 0) do
        1 -> %{spell4_base_id: ProxyRow.spell(effect), tier: 1}
        _ -> %{spell4_id: ProxyRow.spell(effect)}
      end

    # dataBits09: the stacks the spell lands with (`of_cast/3`). Steadfast's row 229951 casts Evasion 87860 with 3, as
    # its tooltip says ("Grants ... stacks", text 451998). Derived (docs/design/designed-values.md).
    case Map.get(effect, :dataBits09, 0) do
      n when is_integer(n) and n > 1 -> Map.put(spell, :aura_stacks, n)
      _ -> spell
    end
  end

  # A proxy that names a Spell4Base is cast at the tier its caster's active action set holds that ability at, as its
  # key is (`Zone.SpecHooks.with_tier/2`): what a class's default attack casts. Everything read by the spell follows
  # (its global cooldown, combo, channel, tier links). A unit without tiers (a creature) casts the first.
  defp at_casters_tier(%{spell4_base_id: base} = proxied, unit),
    do: Map.put(proxied, :tier, Map.get(Map.get(unit, :ability_tiers) || %{}, base, 1))

  defp at_casters_tier(proxied, _unit), do: proxied

  # The rows that cast the spell in dataBits01 once whoever casts them; nil for any other (`casts_proxy_row?/2`).
  defp from_data_bits01(effect),
    do: MentalBoon.proxied_spell4_id(effect) || Annihilation.proxied_spell4_id(effect)

  # NexusForever HandleEffectDamage: target.CanAttack(caster); between a player
  # and a creature, the player's view of the creature's faction (the client's
  # rule, Faction.units_hostile?/2). Players can't be attacked by players
  # (NexusForever Player.CanAttack is always false), except by their opponent
  # in an active duel (Zone.Duels.hostile?/2), whatever their factions.
  defp can_damage?(victim, caster_unit) do
    # (a unit that is there for one player alone does no other player, nor their pet, damage: they are not sent it)
    Unit.attackable?(victim) and victim.alive? and victim.health > 0 and
      not Map.get(victim, :evading?, false) and Unit.shown_to_caster?(caster_unit, victim) and
      (BezgelorWorld.Zone.Duels.hostile?(victim, caster_unit) or
         BezgelorWorld.Pvp.Combat.hostile?(victim, caster_unit) or
         (not (Map.get(victim, :type) == :player and Map.get(caster_unit, :type) == :player) and
            Faction.units_hostile?(caster_unit, victim)))
  end

  # Spells whose Damage row is meant for a friendly unit, so it lands whatever the factions (derived: the client
  # tables). Administering Medicine (29487, Infestation's tracker ability) heals a contaminated shiphand, a friendly
  # unit, and its second row (Damage, physical, 1.5 s after the cast, 10000 + 9 x the target's maximum health) kills
  # them: the client shows that killing blow as the body bursting into flesh (FinishingMoveDeathVisual, giblets), as
  # retail footage shows (a community tester). Bone Clamp (40784, Grond's Bone Cages in Kel Voreth): a cage and a
  # Bloodsucker Flea are both of faction 691, and the spell's first row (1000% of the target's maximum health, target
  # prerequisite 26328: the fleas 33837, 37200, 56485 and 56575 only) is how a cage kills the flea a player leads into it.
  # Insta-Gib (64892, "Get Along Little Dawngrazer" 7191): 300 % of its target's maximum health, with the target mechanic of a
  # spell for an ally (4), for the grazer the Friendmaker tazer has made a friend (`BezgelorWorld.Scripts.FriendmakerTazer`).
  # The Decloaking Grenade (34684, "Flush the Ambush" 6625): 200 % of its target's maximum health, 750 ms after the burst, for a
  # Suspicious Bush, which is nobody's foe; the recordings show the number and the bush is gone (`BezgelorWorld.Scripts.SuspiciousBushes`).
  @friendly_damage_spells [29_487, 34_684, 40_784, 64_892]

  @doc "Does the spell destroy by its own damage the friendly unit it is meant for (`@friendly_damage_spells`)?"
  @spec destroys_friend?(non_neg_integer()) :: boolean()
  def destroys_friend?(spell4_id), do: spell4_id in @friendly_damage_spells

  # Road Kill's two spells (`BezgelorWorld.Zone.RunOver`): what kills the one run over, and what that costs the vehicle, which
  # its pilot casts on themselves in the vehicle's place.
  @run_over_kill 38_731
  @run_over_wear 45_009

  # (Not for a class pet, which no quest means, nor for a player: a press can name its own caster as the target.)
  defp friendly_hit?(%{hurtable_pet?: true}, _spell4), do: false

  defp friendly_hit?(victim, spell4),
    do:
      (spell4.id == @run_over_wear or (destroys_friend?(spell4.id) and Map.get(victim, :type) != :player)) and
        Unit.attackable?(victim) and victim.alive? and victim.health > 0

  # Spells whose Damage row does a class pet none. Experiment X-89's Shattering Shockwave (47271): "Shattering Shockwave no
  # longer damages pets" (patch notes of 31 July 2014). It still aims at a pet the boss fights.
  @pet_sparing_spells [47_271]

  defp spares_pet?(victim, spell4), do: Map.get(victim, :hurtable_pet?, false) and spell4.id in @pet_sparing_spells

  # Such a row on the friend it is meant for is no attack to be deflected (designed): with the 5 % every creature deflects,
  # one flea in twenty lived in a Bone Cage, which is spent after it. A player in the cage is a foe and deflects as before.
  # Nor is what a vehicle runs over (`Zone.RunOver`): each one touched dies in the recordings.
  # Nor what a unit's own activate spell does to the unit a player used (`own_use?/3`).
  defp killing_row?(_victim, _caster_unit, %{id: @run_over_kill}), do: true

  # (A creature never deflects one, also where the player could fight it: a Roughback Grazer, a kill target.)
  defp killing_row?(victim, caster_unit, spell4),
    do:
      own_use?(victim, caster_unit, spell4) or
        (friendly_hit?(victim, spell4) and
           (Map.get(victim, :type) != :player or not can_damage?(victim, caster_unit)))

  # Is `spell4` one of the activate spells of the creature `victim`, cast by a player? (That the cast is its use is not
  # asked.) Its damage is the use's work, no
  # attack: the charge a player lays on a Hellfire Tank ("Heavy Armor" 5583, Spell4 35719: 200 % of its health, 3 s after
  # the use) destroys it also when the player has run on by then, as in the recordings
  # (https://www.youtube.com/watch?v=YA0Gyn870aI&t=509). So the unit does not deflect it, and it needs no line of sight as
  # it lands (`on_impact/6`). Designed (docs/design/designed-values.md, Combat).
  defp own_use?(%{type: :creature, creature_id: creature_id}, %{type: :player}, %{id: spell4_id})
       when is_integer(creature_id),
       do: AuraEffects.activated_with?(creature_id, spell4_id)

  defp own_use?(_victim, _caster_unit, _spell4), do: false

  defp may_take_health?(%{type: :player, guid: victim} = unit, %{type: :player, guid: caster} = caster_unit)
       when victim != caster,
       do: can_damage?(unit, caster_unit)

  defp may_take_health?(_unit, _caster_unit), do: true

  # Damage over time a player's spell puts on the player: Powder Burns (40706), which the XAS cannon leaves on who it fires,
  # 5 % of the maximum health a second for 10 s (a retail recording: https://www.youtube.com/watch?v=OQuXy0yw_fA&t=436).
  @own_burns [40_706]
  defp own_burn?(victim, caster_unit, spell4),
    do: spell4.id in @own_burns and victim.guid == caster_unit.guid and not Map.get(victim, :invulnerable?, false)

  defp can_apply_periodic_damage?(victim, caster_unit),
    do: can_damage?(victim, caster_unit) and not Map.get(victim, :invulnerable?, false)

  @doc "May `caster_unit`'s spells hurt `victim` (Spell.Unit snapshots)? (`Zone.Traps`.)"
  @spec damageable?(map(), map()) :: boolean()
  def damageable?(victim, caster_unit), do: can_damage?(victim, caster_unit)

  # A hit between players of a running battleground: PvP Power / Defense.
  defp pvp_scale(d, factor) when factor == 1.0, do: d

  defp pvp_scale(d, factor) do
    scale = &max(round(&1 * factor), 0)
    d = %{d | adjusted_damage: scale.(d.adjusted_damage)}

    case Map.get(d, :multi_hit) do
      %{raw_scaled_damage: m} = multi -> %{d | multi_hit: %{multi | raw_scaled_damage: scale.(m)}}
      _ -> d
    end
  end

  # A unit a script made `invulnerable` (a boss behind its shield) takes the hit but no damage: it is dropped here, so
  # no number shows (the zone refused it after the Go had shown one: a tester on the client, 2026-12-08). The spell's
  # other effects, an interrupt among them, still land.
  defp damage_target(%{invulnerable?: true}, _caster_unit, _effect, _spell4, info, _opts),
    do: {Map.put(info, :dropped, true), []}

  # A gathering node takes damage only from a player who may gather it (Zone.Harvest): a refused
  # hit lands nothing and shows no number, and the zone tells the player why.
  defp damage_target(victim, caster_unit, effect, spell4, info, opts) do
    case BezgelorWorld.Zone.Harvest.refusal(victim, caster_unit) do
      nil ->
        land_damage(
          victim,
          caster_unit,
          effect,
          spell4,
          info,
          tool_pulse(opts, victim, caster_unit, spell4)
        )

      reason ->
        {Map.put(info, :dropped, true), [{:node_refused, caster_unit.guid, victim.guid, reason}]}
    end
  end

  # What running a creature over costs the vehicle is the same at each one (503 of 5037 in a recording).
  defp tool_pulse(opts, _victim, _caster_unit, %{id: @run_over_wear}), do: Keyword.merge(opts, exact: true, down: true)

  # A gathering tool's pulse on its node lands the client's own share of the node's health, times
  # the configured multiplier, rolled for spread, crit and Multi-Hit; the share is of the node kind's base
  # health, not of this node's own (Harvest.Tools.base_health/1, DamageCalculator).
  defp tool_pulse(opts, victim, caster_unit, spell4) do
    if BezgelorWorld.Harvest.Tools.node_pulse?(victim, caster_unit, spell4.id),
      do:
        Keyword.merge(opts,
          exact: true,
          rolls: true,
          share: BezgelorWorld.Harvest.Tools.configured_multiplier(),
          target_max_health: BezgelorWorld.Harvest.Tools.base_health(victim)
        ),
      else: opts
  end

  # A dug-in mining or relic node (BezgelorData.BurrowedNodes) broken by the hit is not told to the client as
  # killed: its model has no dug-in death, and the client stood the crab up and let it fall over. The node is
  # gathered and removed instead (Zone.Harvest.destroyed/4, Zone.Creatures).
  defp quiet_node_break(d, %{entity_type: 5, creature_id: creature_id} = victim) do
    if BezgelorData.BurrowedNodes.burrowed?(creature_id) and not Map.get(victim, :scurried?, false) do
      not_killed(d)
    else
      d
    end
  end

  # Nor is one that gives up instead of dying (a script's `yields_at:`) or never dies (`undying:`), however large the hit.
  defp quiet_node_break(d, %{yields?: true}), do: not_killed(d)
  defp quiet_node_break(d, _victim), do: d

  defp not_killed(d) do
    d = %{d | killed_target: false}

    case d do
      %{multi_hit: %{} = multi} -> %{d | multi_hit: Map.put(multi, :killed_target, false)}
      _ -> d
    end
  end

  defp land_damage(victim, caster_unit, effect, spell4, info, opts) do
    # The hit's spell, for the procs that name the spells setting them off (Spell.Procs).
    source = %{spell4_id: spell4.id, root_spell4_id: Keyword.get(opts, :root_spell4_id, 0)}

    # One activation for Gamma Rays' three beams or all the foes of a Psychic Frenzy blade.
    source =
      case {caster_unit, opts[:cast_root]} do
        {%{class: class}, root} when class in [3, 4] and is_integer(root) -> Map.put(source, :cast_root, root)
        _ -> source
      end

    # Impale hits each foe with a cast of its own: what a kill gives once for each press needs the press.
    source =
      if DesignedLinks.on_kill(source) != [], do: Map.put(source, :press, opts[:cast_root]), else: source

    # The hit's procs need the broken stealth only for the spells it held.
    source =
      case opts[:opener] do
        %{spells: [_ | _]} = opener -> Map.put(source, :opener, opener)
        _ -> source
      end

    source = if Map.get(victim, :landed_again?), do: Map.put(source, :landed_again?, true), else: source

    opts = Keyword.put(opts, :spell4_id, spell4.id)
    opts = if opts[:defer_hit], do: Keyword.put(opts, :defer_shield, true), else: opts

    # (nor does a short-circuited turret, which breaks as its 15 s are over: `turned_damage_timing/2`)
    no_deflect? =
      killing_row?(victim, caster_unit, spell4) or
        (Map.get(victim, :type) == :creature and turned_damage_delay(effect, spell4) > 0)

    opts = if no_deflect?, do: Keyword.put(opts, :no_deflect, true), else: opts

    result = DamageCalculator.calculate(attacker(caster_unit), victim, effect, opts)

    # A certain deflect (Sentinel's Guard) takes the hit the usual roll let through. A deferred hit is
    # still on its way: whether one is left for it is known when it arrives (`resolve_hit/3`).
    forced? =
      result != :deflect and not Keyword.get(opts, :defer_hit, false) and
        not Keyword.get(opts, :periodic, false) and not Keyword.get(opts, :no_deflect, false) and
        ForcedAction.deflects_attack?(victim, opts[:attack])

    case if(forced?, do: :forced_deflect, else: result) do
      :deflect ->
        {Map.merge(info, %{dropped: true, deflected: true}),
         deflect_actions(victim, caster_unit, spell4, source)}

      :forced_deflect ->
        {Map.merge(info, %{dropped: true, deflected: true}),
         [
           {:spend_deflect, victim.guid, opts[:attack]}
           | deflect_actions(victim, caster_unit, spell4, source)
         ]}

      {:hit, d} ->
        if opts[:defer_hit] do
          # Go creates the target and effect for the missile, but must not queue
          # a floating number based on defenses that can change before impact.
          {caster, effect, spell4} = damage_impact_snapshot(victim, caster_unit, effect, spell4)

          hit = %{
            roll: d,
            caster: caster,
            effect: effect,
            spell4: spell4,
            source: source,
            attack: opts[:attack],
            announce_cast_id: if(announce_damage_effect?(effect), do: opts[:announce_cast_id])
          }

          {Map.merge(info, %{hit_result: d.combat_result, multi_hit?: is_map_key(d, :multi_hit)}),
           [{:resolve_hit, victim.guid, hit}]}
        else
          pvp_factor = BezgelorWorld.Pvp.Combat.damage_factor(caster_unit, victim)
          d = pvp_scale(d, pvp_factor)

          {damage, _dealt, actions} =
            hit_actions(victim, caster_unit, effect, spell4, d, source, opts)

          {Map.put(info, :damage, damage), actions}
        end
    end
  end

  # A deflected attack: its combat log, and the procs and the fight it starts (`Zone.Instance`).
  defp deflect_actions(victim, caster_unit, spell4, source) do
    log =
      encode(%ServerCombatLog{
        entry:
          {:deflect,
           %{
             multi_hit: false,
             cast_data: damage_cast_data(caster_unit, victim, spell4, @combat_result_avoid)
           }}
      })

    [{:to_all, :server_combat_log, log}, {:avoided, victim.guid, caster_unit.guid, source}]
  end

  @property_threat_multiplier 132

  # A rolled hit on a creature needs launch state for Lifesteal, Transference,
  # threat and source attribution. The zone supplies live control auras and marks.
  # (A pet in a match has its owner's team, `Zone.Pets.with_owner_side/2`: a hit on it is scaled as one on a player.)
  defp damage_impact_snapshot(%{type: :creature} = victim, caster, effect, spell4) when not is_map_key(victim, :pvp_team) do
    # After the roll only RatingLifesteal, BaseLifesteal and ThreatMultiplier are read.
    properties = Map.take(Map.get(caster, :properties, %{}), [25, 137, @property_threat_multiplier])

    {
      caster
      |> Map.take([
        :guid,
        :type,
        :level,
        :combat_level,
        :health,
        :max_health,
        :shield,
        :max_shield,
        :threat_transfers,
        :personal_mods
      ])
      |> Map.put(:properties, properties),
      Map.take(effect, [:id, :effectType, :threatMultiplier, :dataBits01, :dataBits05]),
      %{id: spell4.id}
    }
  end

  defp damage_impact_snapshot(_victim, caster, effect, spell4) do
    # Keep launch PvP Offense and combat data. The zone supplies live controls and marks.
    fields = [
      :guid,
      :type,
      # (whom a Transference heals: `drains/3`)
      :creature_id,
      :level,
      :combat_level,
      :properties,
      :health,
      :max_health,
      :shield,
      :max_shield,
      :threat_transfers,
      :personal_mods,
      :pvp_team,
      :pvp_active
    ]

    {Map.take(caster, fields), effect, spell4}
  end

  @doc false
  def resolve_hit(victim, hit, opts \\ []) do
    attack = Map.get(hit, :attack) || make_ref()

    if ForcedAction.deflects_attack?(victim, attack),
      do: [
        {:spend_deflect, victim.guid, attack}
        | deflect_actions(victim, hit.caster, hit.spell4, hit.source)
      ],
      else: land_hit(victim, hit, opts)
  end

  defp land_hit(victim, hit, opts) do
    %{roll: d, caster: caster, effect: effect, spell4: spell4, source: source} = hit

    # Keep the roll and caster's PvP Offense from launch. Read the target's
    # PvP Defense at impact and scale the damage left after its current shield.
    pvp_factor = BezgelorWorld.Pvp.Combat.damage_factor(caster, victim)
    opts = Keyword.merge(opts, spell4_id: spell4.id, root_spell4_id: source.root_spell4_id)
    d = DamageCalculator.apply_hit_modifiers(d, caster, victim, opts)
    d = victim |> DamageCalculator.apply_shield(d) |> pvp_scale(pvp_factor)

    {_damage, _dealt, actions} =
      hit_actions(victim, caster, effect, spell4, d, source,
        defer_hit: true,
        announce_cast_id: hit.announce_cast_id,
        drain_to: opts[:drain_to]
      )

    actions
  end

  @doc false
  def resolve_health_heal(target, heal, at) do
    {result, [primary_log | rest]} = SupportEffects.resolve_health_heal(target, heal, at)

    if heal.announce_cast_id do
      # Heal's client result handler produces both the primary floater and log.
      [announce_effect_result(heal.announce_cast_id, heal.effect.id, target.guid, result) | rest]
    else
      [primary_log | rest]
    end
  end

  defp damage_cast_data(caster, victim, spell4, result),
    do: %{caster_id: caster.guid, target_id: victim.guid, spell4_id: spell4.id, combat_result: result}

  defp hit_actions(victim, caster_unit, effect, spell4, d, source, opts) do
    cast_data = &damage_cast_data(caster_unit, victim, spell4, &1)
    {d, dealt} = DamageCalculator.land(victim, d)
    drains = drains(caster_unit, effect, d)
    d = quiet_node_break(d, victim)
    dealt = swat_closes(spell4, victim, dealt)
    absorbed = d.absorbed_amount
    # When the Multi-Hit is the killing blow, its own entry says so, not the main hit's.
    killed = d.killed_target and not (get_in(d, [:multi_hit, :killed_target]) || false)

    periodic? = Keyword.get(opts, :periodic, false)
    deferred? = Keyword.get(opts, :defer_hit, false)
    announce_cast_id = opts[:announce_cast_id]
    # The caster with the health and shield it has now, where they are known. (A tick strikes with the caster as it was
    # when its aura landed: `opts[:caster_unit]` is the caster now.)
    drain_to = opts[:drain_to] || opts[:caster_unit] || caster_unit

    packets =
      cond do
        deferred? and announce_cast_id ->
          # The announce supplies the primary result. Multi-Hit has its own log and floater.
          result = d |> Map.delete(:multi_hit) |> Map.put(:killed_target, killed)
          [announce_effect_result(announce_cast_id, effect.id, victim.guid, result) | multi_log(d, cast_data)]

        # (a tick too: the client shows no number for a plain damage entry, and makes one from this)
        Map.get(effect, :effectType) == @effect_transference ->
          [transference_log(d, cast_data, drain_to, drains) | multi_log(d, cast_data)] ++
            multi_drain_log(drain_to, spell4, drains)

        periodic? or deferred? or Map.get(effect, :effectType) not in @client_hit_results ->
          log =
            encode(%ServerCombatLog{
              entry:
                {:damage,
                 %{
                   mitigated_damage: d.adjusted_damage,
                   raw_damage: d.raw_damage,
                   shield: d.shield_absorb_amount,
                   absorption: d.absorbed_amount,
                   overkill: d.overkill_amount,
                   glance: d.glance_amount,
                   target_vulnerable: Map.get(d, :target_vulnerable, false),
                   killed: killed,
                   periodic: periodic?,
                   damage_type: d.damage_type,
                   effect_type: @effect_damage,
                   cast_data: cast_data.(d.combat_result)
                 }}
            })

          [{:to_all, :server_combat_log, log} | multi_log(d, cast_data)]

        true ->
          # The client already logs the immediate hit and Multi-Hit from ServerSpellGo.
          []
      end

    multi_absorbed = get_in(d, [:multi_hit, :absorbed_amount]) || 0

    consumed =
      cond do
        multi_absorbed > 0 and absorbed == List.first(DamageCalculator.absorb_pools(victim)) ->
          [{:consume_absorb, victim.guid, [absorbed, multi_absorbed]}]

        absorbed + multi_absorbed > 0 ->
          [{:consume_absorb, victim.guid, absorbed + multi_absorbed}]

        true ->
          []
      end

    # A player's absorb took the hit: its procs (triggers 130 and 131, `Spell.Procs`) read the hit's
    # spell, so the zone gets it before the pool is spent (it tells a hit the pool held from one that
    # destroyed it).
    consumed =
      if consumed != [] and match?(%{type: :player}, victim),
        do: [{:absorb_hit, victim.guid, absorbed + multi_absorbed, source} | consumed],
        else: consumed

    log_creature_hit(caster_unit, victim, d, dealt)

    # The shield took its part (DamageCalculator: ShieldMitigationMax).
    shielded = d.shield_absorb_amount + (get_in(d, [:multi_hit, :shield_absorb_amount]) || 0)

    consumed =
      if shielded > 0,
        do: consumed ++ [{:consume_shield, victim.guid, shielded}],
        else: consumed

    # (A hit in flight keeps its caster without a class, `damage_impact_snapshot/4`, so none is asked for here.
    # Only Gamma Rays' refund answers such a hit, `Spell.Procs` `event_allowed?/3`; an Esper's sets off nothing.)
    damage_source =
      if dealt == 0 and not periodic? and is_map_key(source, :cast_root) and
           match?(%{type: :player}, victim) and match?(%{type: :player}, caster_unit) and
           absorbed + multi_absorbed + shielded > 0,
         do: Map.put(source, :defense_only?, true),
         else: source

    # The hit's damage type (1 physical, 2 technology, 3 magic) and whether it is a tick: the procs on
    # dealing and taking damage of a type read them (triggers 229-234, `Spell.Procs`).
    damage_source =
      if is_map(damage_source) and d.damage_type in 1..3,
        do: Map.merge(damage_source, %{damage_type: d.damage_type, periodic: periodic?}),
        else: damage_source

    {d, dealt,
     packets ++
       consumed ++
       [{:damage, victim.guid, dealt, damage_source}] ++
       threat(victim, caster_unit, effect, dealt, shielded) ++
       lifesteal_heal(caster_unit, dealt + shielded) ++
       crit_procs(d, caster_unit, victim, source) ++ took_crit_procs(d, caster_unit, victim, source, periodic?) ++
       multi_procs(d, caster_unit, victim, source) ++
       glance_procs(d, caster_unit, victim, source, periodic: periodic?) ++
       cc_breaks(victim, dealt) ++
       drain_heal(caster_unit, drains)}
  end

  # The Transference entry of a hit or a tick (type 15, FloaterTransference in the client): the damage and, for a
  # caster it heals, the heal it gives (`drains/3`): what the caster misses of the vital as it struck, and the rest as
  # overheal. At full health that is all of it, with an amount of 0, as the retail servers logged it. It has no
  # periodic mark; the client's table for it holds none.
  defp transference_log(d, cast_data, caster_unit, {vital, amount, _multi} = drains) do
    {{healed, overheal}, _multi} = drain_split(caster_unit, drains)

    heals =
      if amount > 0,
        do: [%{unit_id: caster_unit.guid, amount: healed, overheal: overheal, vital: vital}],
        else: []

    log =
      encode(%ServerCombatLog{
        entry:
          {:transference,
           %{
             mitigated_damage: d.adjusted_damage,
             shield: d.shield_absorb_amount,
             absorption: d.absorbed_amount,
             overkill: d.overkill_amount,
             glance: d.glance_amount,
             target_vulnerable: Map.get(d, :target_vulnerable, false),
             damage_type: d.damage_type,
             heals: heals,
             cast_data: cast_data.(d.combat_result)
           }}
      })

    {:to_all, :server_combat_log, log}
  end

  # The Multi-Hit's own combat log entry (the client's CombatLogMultiHit, type 6): the extra
  # hit's landed amounts, as a plain hit.
  defp multi_log(%{multi_hit: %{adjusted_damage: amount} = multi} = d, cast_data) do
    log =
      encode(%ServerCombatLog{
        entry:
          {:multi_hit,
           %{
             mitigated_damage: amount,
             raw_damage: multi.raw_damage,
             shield: multi.shield_absorb_amount,
             absorption: multi.absorbed_amount,
             overkill: multi.overkill_amount,
             target_vulnerable: Map.get(d, :target_vulnerable, false),
             killed: multi.killed_target,
             damage_type: d.damage_type,
             effect_type: @effect_damage,
             cast_data: cast_data.(@combat_result_hit)
           }}
      })

    [{:to_all, :server_combat_log, log}]
  end

  defp multi_log(_d, _cast_data), do: []

  # A critical hit (combat result 1): the attacker's procs on a critical hit (Spell.Procs trigger 145).
  defp crit_procs(%{combat_result: 1}, caster_unit, victim, source),
    do: [{:dealt_crit, caster_unit.guid, victim.guid, source}]

  defp crit_procs(_d, _caster_unit, _victim, _source), do: []

  # A critical direct hit: the victim's procs on taking a critical hit (Spell.Procs trigger 146). A
  # critical tick of a damage over time sets off none (the AMPs' rows name direct hits, group 333).
  defp took_crit_procs(%{combat_result: 1}, caster_unit, victim, source, false),
    do: [{:took_crit, victim.guid, caster_unit.guid, source}]

  defp took_crit_procs(_d, _caster_unit, _victim, _source, _periodic?), do: []

  # Prerequisite 92: kind 8 the player's SpellGo has targets, kind 6 one of them is a critical.
  defp recent_events(%{type: :player, guid: guid}, [_ | _] = infos) do
    crit? = Enum.any?(infos, &(Map.get(&1, :combat_result, @combat_result_hit) == @combat_result_critical))
    [{:recent_event, guid, 8}] ++ if(crit?, do: [{:recent_event, guid, 6}], else: [])
  end

  defp recent_events(_unit, _infos), do: []

  # A Multi-Hit: the attacker's procs on a Multi-Hit (trigger 251; Atomize becomes usable).
  defp multi_procs(%{multi_hit: %{}}, caster_unit, victim, source),
    do: [{:dealt_multi_hit, caster_unit.guid, victim.guid, source}]

  defp multi_procs(_d, _caster_unit, _victim, _source), do: []

  # An attack that glanced: the victim's procs on a glance (trigger 249; Feedback becomes
  # usable). A damage-over-time tick is no attack here.
  defp glance_procs(%{glance_amount: glanced}, caster_unit, victim, source, opts) when glanced > 0 do
    if Keyword.get(opts, :periodic, false),
      do: [],
      else: [{:glanced, victim.guid, caster_unit.guid, source}]
  end

  defp glance_procs(_d, _caster_unit, _victim, _source, _opts), do: []

  # Crowd control that a hit breaks: CCStates.defaultBreakProbability is 1.0 for Sleep (CCState 1) and 0
  # for the other 27 states, and the client's tooltips for Sleep say damage wakes (texts 14341, 77509, 192082).
  # So a hit, or a damage-over-time tick, that takes health off a sleeping unit (player or creature: both
  # snapshots carry `cc_states`) removes the Sleep effect, and only it: the cast's other lasting effects
  # stay. A hit an absorb takes whole deals 0 and wakes no one (designed). Script damage
  # (`Zone.Instance` `script_effect({:damage, ...})`) does not go through here and wakes no one either.
  @cc_sleep 1

  defp cc_breaks(victim, dealt) when dealt > 0 do
    if @cc_sleep in Map.get(victim, :cc_states, []),
      do: [
        {:remove_auras, victim.guid, {:cc_mask, Bitwise.bsl(1, @cc_sleep)}, :removed,
         [whole_application: false]}
      ],
      else: []
  end

  defp cc_breaks(_victim, _dealt), do: []

  # Lifesteal (`DamageCalculator.lifesteal/1`: RatingLifesteal 25 over BaseLifesteal 137, GameFormula
  # 1233): a player heals for its lifesteal share of what each hit took off the victim's health and
  # shield (an absorb's part and overkill don't count), direct hits and damage-over-time ticks alike.
  # Before, the stat was computed for the character sheet and never healed. Each such hit sends the
  # client's own LifeSteal entry (type 9, the CombatLogLifeSteal event: unit, health stolen,
  # absorption 0), with the whole share as its number, as retail did after every player hit (#473's
  # captures); the zone caps the heal itself at full health and gives a dead player nothing
  # (`Zone.Instance` heal_player). Designed: which part of a hit counts, and that creatures'
  # lifesteal is not applied.
  defp lifesteal_heal(%{type: :player, guid: guid} = caster, taken) when taken > 0 do
    case round(taken * DamageCalculator.lifesteal(attacker(caster))) do
      amount when amount > 0 ->
        log = encode(%ServerCombatLog{entry: {:life_steal, %{unit_id: guid, amount: amount}}})
        [{:to_all, :server_combat_log, log}, {:heal, guid, amount}]

      _ ->
        []
    end
  end

  defp lifesteal_heal(_caster, _taken), do: []

  # A creature's hit on a player, at debug: the numbers the combat log carries (dealt after the
  # absorb and shield, absorbed, shield-mitigated) and where the player was left, so a report of
  # "the mob isn't damaging me" can be read against what the server actually applied.
  defp log_creature_hit(caster_unit, victim, d, dealt) do
    if Map.get(caster_unit, :type) == :creature and Map.get(victim, :type) == :player do
      health = max((Map.get(victim, :health, 0) || 0) - dealt, 0)
      shield = max((Map.get(victim, :shield, 0) || 0) - Map.get(d, :shield_absorb_amount, 0), 0)
      absorb = max((Map.get(victim, :absorb, 0) || 0) - Map.get(d, :absorbed_amount, 0), 0)

      Logger.debug(
        "[Combat] creature #{caster_unit.guid} hit player #{victim.guid} for #{dealt} " <>
          "(absorbed #{Map.get(d, :absorbed_amount, 0)}, " <>
          "shield-mitigated #{Map.get(d, :shield_absorb_amount, 0)}, " <>
          "mitigated #{Map.get(d, :adjusted_damage, 0)}); " <>
          "player health #{health}/#{Map.get(victim, :max_health, 0)}, shield #{shield}, absorb #{absorb}"
      )
    end
  end

  # Threat from damage to a creature: the damage (Zone.Creatures.damage/5)
  # times the effect's threatMultiplier and the caster's ThreatMultiplier
  # property (132, the Warrior's Juggernaut stance x2.75); the difference goes
  # as `{:threat, creature, attacker, {:add, amount}}`. NexusForever counts
  # damage only. The part a creature's shield took counts as the health does, so a shield
  # does not change what a hit is worth (designed; Zone.CreatureShield).
  defp threat(%{type: :creature} = victim, caster, effect, dealt, shielded) when dealt + shielded > 0 do
    multiplier =
      row_threat(effect) *
        (Map.get(Map.get(caster, :properties, %{}), @property_threat_multiplier, 1.0) || 1.0)

    total = (dealt + shielded) * multiplier
    # ThreatTransfer auras on the attacker send their share to their casters
    # (`Zone.HealThreat.split/3`), who go onto the list if they are not on it.
    {kept, given} = HealThreat.split(Map.get(caster, :threat_transfers, []), caster.guid, total)

    own =
      case round(kept) - dealt do
        0 -> []
        extra -> [{:threat, victim.guid, caster.guid, {:add, extra}}]
      end

    own ++ for {to, amount} <- given, do: {:threat, victim.guid, to, {:transfer, amount}}
  end

  defp threat(_victim, _caster, _effect, _dealt, _shielded), do: []

  # The Geist's own attacks, tiers 1 to 9 ("Esper - Pet - Geist - Auto Attack #1").
  @geist_attacks [36_174 | Enum.to_list(55_896..55_903)]

  # A pet stands on no threat list: its hits count for its owner (`Zone.Pets`). The raised threat of the Geist's rows
  # ("Geist generates 400% Threat", text 291623) would draw enemies onto the Esper it is meant to keep them off, so its
  # hits count for what they dealt (designed). The Bruiser Bot's stays with its Engineer, who tanks with it.
  defp row_threat(%{spellId: spell}) when spell in @geist_attacks, do: 1.0
  defp row_threat(effect), do: Map.get(effect, :threatMultiplier, 1.0) || 1.0

  # The creatures a Transference of their own heals. The rule is the client's for every caster, but what it does to a
  # fight has to be seen in numbers first, so each joins the list by name: Elyona the Mad (52295), whose Afflicted Soil
  # heals her in a recording of the live game (GitHub #3673).
  @healed_creatures [52_295]

  # What a Transference's hit and its Multi-Hit each heal their caster, a player or a creature of the list: all that the
  # hit did to the target, to its health, its shield and its absorb, without the overkill, times dataBits05 (a float,
  # 1.0), rounded down. No other effect drains. dataBits01 says what it restores: 1 the health, 2 the shield (Energy
  # Siphon 82335 and three more rows), which are the Vitals 1 and 3. `{vital, hit, multi}`.
  @drains_to_shield 2
  defp drains(%{type: type} = caster, %{effectType: @effect_transference} = effect, d)
       when type == :player or (type == :creature and caster.creature_id in @healed_creatures) do
    ratio =
      case <<Map.get(effect, :dataBits05, 0) || 0::unsigned-32>> do
        <<f::float-32>> when f > 0 -> f
        _ -> 1.0
      end

    drain = fn hit, shield ->
      trunc((hit.adjusted_damage - hit.overkill_amount + hit.absorbed_amount + shield) * ratio)
    end

    # (a creature's shield takes its part of a Multi-Hit too, a player's does not)
    multi =
      case d do
        %{multi_hit: %{adjusted_damage: _} = multi} -> drain.(multi, multi.shield_absorb_amount)
        _ -> 0
      end

    vital = if Map.get(effect, :dataBits01) == @drains_to_shield, do: @vital_shield, else: @vital_health
    {vital, drain.(d, d.shield_absorb_amount), multi}
  end

  defp drains(_caster, _effect, _d), do: {@vital_health, 0, 0}

  # Each drain as {healed, overheal}, by what the caster misses of the vital as it struck: the Multi-Hit's gets what the
  # hit's has left. The zone caps the heal itself (`Zone.Instance` heal_player, `Zone.PlayerResources.heal_shield/3`).
  defp drain_split(caster, {vital, main, multi}) do
    {has, most} = if vital == @vital_shield, do: {:shield, :max_shield}, else: {:health, :max_health}
    missing = max((Map.get(caster, most) || 0) - (Map.get(caster, has) || 0), 0)
    healed = min(main, missing)
    more = min(multi, missing - healed)
    {{healed, main - healed}, {more, multi - more}}
  end

  # The shield goes up as by any shield heal, a broken one too, and its reboot time runs on.
  defp drain_heal(_caster, {_vital, main, multi}) when main + multi <= 0, do: []
  defp drain_heal(caster, {@vital_shield, main, multi}), do: [{:heal_shield, caster.guid, main + multi}]
  defp drain_heal(caster, {_vital, main, multi}), do: [{:heal, caster.guid, main + multi}]

  # The unit with what `actions`, those of its cast so far, restore to it, the hits still to land with them.
  defp restored_by(%{guid: guid} = unit, actions) do
    Enum.reduce(actions, unit, fn
      {:heal, ^guid, amount}, unit -> restored(unit, :health, :max_health, amount)
      {:heal_shield, ^guid, amount}, unit -> restored(unit, :shield, :max_shield, amount)
      {:impact, _ms, _target, landed, _blocked}, unit -> restored_by(unit, landed)
      _action, unit -> unit
    end)
  end

  defp restored(unit, has, most, amount) do
    now = Map.get(unit, has) || 0
    Map.put(unit, has, min(now + amount, max(Map.get(unit, most) || 0, now)))
  end

  # The Multi-Hit's drain, after its damage: the client's CombatLogMultiHeal (type 13). It names no vital, and a shield's
  # is no HealShields entry either: WildStar Logs, which tells those apart, has none among Energy Siphon's.
  defp multi_drain_log(_caster, _spell4, {_vital, _main, multi}) when multi <= 0, do: []

  defp multi_drain_log(caster, spell4, drains) do
    {_main, {healed, overheal}} = drain_split(caster, drains)
    cast_data = damage_cast_data(caster, caster, spell4, @combat_result_hit)

    log =
      encode(%ServerCombatLog{
        entry: {:multi_heal, %{amount: healed, overheal: overheal, effect_type: @effect_heal, cast_data: cast_data}}
      })

    [{:to_all, :server_combat_log, log}]
  end

  # Periodic Proxy rows on their own caster whose ticks go at that caster as their target: a tick with no target hits
  # only the proxied spell's rows aimed at the caster (targetFlags 1), and these proxy spells aim at the target.
  # Energy Banks' heal over time (79967, the Warrior AMP's proc casts it at the holder) ticks its heal 80305
  # (targetFlags 2) every second; without a target it never healed. Opt-in: 458 periodic Proxy rows aim at the
  # target, many of them creature self-auras whose ticks must not hit their own caster.
  @self_aimed_periodic_proxies [211_142]

  # A periodic Proxy row's caster prerequisite (dataBits06) and target prerequisite (dataBits07) hold on
  # every tick, as they do for an instant Proxy (`apply_effect/9`). Sprint 1316's row ticking
  # "Warrior - Kinetic Drive - Add Cell" (40931) is for a Warrior in combat (24579): without the
  # check every class gained Resource1 from it (#2208). With no caster unit (the caster has left the
  # zone) the tick is not held back, as before, nor by a caster prerequisite with a condition
  # `Spell.Prerequisite` has no rule for (types 24, 27 and 47: 12 rows, among them Avatus's Raging
  # Rapid 47327), which ticked before the check and would never tick again.
  defp periodic_proxy_holds?(_effect, _victim, nil), do: true

  defp periodic_proxy_holds?(effect, victim, caster_unit) do
    caster_prerequisite = Map.get(effect, :dataBits06, 0)

    (caster_prerequisite in [0, nil] or not Prerequisite.handled?(caster_prerequisite) or
       Prerequisite.met?(caster_prerequisite, caster_unit)) and
      proxy_target_holds?(Map.get(effect, :dataBits07, 0), victim, caster_unit)
  end

  @doc """
  One tick of a periodic aura on `victim` (a unit map), from the caster as it
  was when the aura landed (`periodic.caster`):

    * damage over time (kind `:damage`, the default): the combat log (marked
      periodic) and `{:damage, guid, amount, source}`; with `caster_present: true`,
      a tick the client can attach to its cast goes as
      ServerSpellEffectResultAnnounce instead of the log (`announced?/2`).
      With `damage_allowed?: false`, the tick produces no actions.
    * heal over time (`:heal`, Mending Probes): the combat log and
      `{:heal, guid, amount}` (`SupportEffects.heal_target/6`); with
      `caster_present: true`, a tick of a single cast's aura goes as
      ServerSpellEffectResultAnnounce instead of its first log entry
      (`announced_cast?/1`), and the client draws its number from that;
    * periodic proxy (`:proxy`): `{:proxy_tick, caster_guid, request}`, the
      aura's caster casting `periodic.spell4_id` (at the holder when that is
      another unit), which the zone runs. Its descendants keep the periodic
      origin even when their own effects are instant.
  """
  @spec periodic_tick(map(), map(), keyword()) :: [action()]
  def periodic_tick(aura, victim, opts \\ [])

  # A pulse (`pulse_row/3`) on its holder, the caster: the zone takes the units round it
  # (`pulse_targets/4`) and casts the spell at each.
  def periodic_tick(%{periodic: %{kind: :proxy, pulse: true} = p} = aura, victim, _opts) do
    if Map.get(victim, :alive?, true),
      do: [
        {:proxy_pulse, aura.caster_guid,
         %{spell4_id: p.spell4_id, effect: p.effect, spell4: p.spell4}}
      ],
      else: []
  end

  def periodic_tick(%{periodic: %{kind: :proxy} = p} = aura, victim, opts) do
    row = Map.get(Map.get(p, :effect) || %{}, :id)

    target =
      if victim.guid == aura.caster_guid and row not in @self_aimed_periodic_proxies,
        do: %{},
        else: %{target_id: victim.guid}

    if Map.get(victim, :alive?, true) and periodic_proxy_enabled?(aura, victim) and
         periodic_proxy_holds?(Map.get(p, :effect, %{}), victim, Keyword.get(opts, :caster_unit)) and
         periodic_chance_met?(aura, victim, opts),
      do: [
        {:proxy_tick, aura.caster_guid,
         Map.merge(
           %{spell4_id: p.spell4_id, user_initiated: false, periodic_origin: true},
           target
         )
         |> own_ability_of(aura)}
      ],
      else: []
  end

  def periodic_tick(%{periodic: %{kind: :vital, effect: effect} = p} = aura, victim, _opts) do
    cost = Transfusion.health_cost(effect, Map.get(p, :caster))

    cond do
      not Map.get(victim, :alive?, true) -> []
      cost != nil -> [{:health_cost, victim.guid, cost}]
      true -> [vital_change(victim.guid, effect, vital_tick_stacks(aura))]
    end
  end

  def periodic_tick(%{periodic: %{kind: :heal_shield} = p} = aura, victim, opts) do
    if victim.alive? and victim.health > 0 do
      {_info, actions} =
        SupportEffects.heal_shield_target(
          p.effect,
          aura.effect_unique_id,
          victim,
          p.spell4,
          p.caster,
          opts
        )

      actions
    else
      []
    end
  end

  def periodic_tick(%{periodic: %{kind: :heal} = p} = aura, victim, opts) do
    if victim.alive? and victim.health > 0 and Transfusion.heals?(p.effect, opts[:caster_unit]) do
      {info, actions} =
        SupportEffects.heal_target(
          p.effect,
          aura.effect_unique_id,
          victim,
          p.spell4,
          p.caster,
          [periodic: true] ++ opts
        )

      if Keyword.get(opts, :caster_present, false) and announced_cast?(aura),
        do: announce_heal_tick(actions, aura, p.effect, victim, info),
        else: actions
    else
      []
    end
  end

  def periodic_tick(%{periodic: p} = aura, victim, opts) do
    if victim.alive? and victim.health > 0 and Keyword.get(opts, :damage_allowed?, true) do
      {caster_present?, opts} = Keyword.pop(opts, :caster_present, false)
      info = %{entry: p.effect, effect_unique_id: aura.effect_unique_id}

      {info, actions} =
        damage_target(victim, p.caster, p.effect, p.spell4, info, [periodic: true] ++ opts)

      if caster_present? and announced?(aura, p.effect),
        do: announce_tick(actions, aura, p.effect, victim, info),
        else: actions
    else
      []
    end
  end

  # Can the client attach a tick's ServerSpellEffectResultAnnounce? It looks up the cast by id
  # (0x140561c30), the unit's target entry under it and the effect object with that effect id, and
  # drops the message silently when any is missing. So: an aura of a single cast (a channel's
  # ServerSpellFinish waits for its hits, not for its auras, and drops every target entry; a multiphase
  # cast's waits for both, but its ticks are still told in the combat log), an effect type the client
  # builds a damage object for (0x140718120: Damage 8,
  # DistanceDependentDamage 12, DistributedDamage 33, 138; not Transference 5), and a caster still
  # in the zone (the zone says, `caster_present:`). Any other tick keeps its combat log entry (a
  # Transference's is the one the client makes its number from, `transference_log/4`).
  defp announced?(aura, effect), do: announced_cast?(aura) and announce_damage_effect?(effect)

  defp announced_cast?(aura),
    do: Map.get(aura, :single_cast, false) and (Map.get(aura, :cast_id) || 0) > 0

  # A captured Blade tick must not build Rage once the cutoff holds or Blade
  # has already been removed. 37374 is the cutoff proc's prerequisite.
  defp periodic_proxy_enabled?(%{effect_id: 210_304, spell4_id: blade}, holder),
    do: blade in Map.get(holder, :auras, []) and not Prerequisite.met?(37_374, holder)

  # Rage's drain and Try and Hurt Me's stack builder are on their own caster.
  # Honor their verified tick gates without changing unrelated periodic proxies.
  @conditional_stack_proxy_rows [137_160, 210_337]
  defp periodic_proxy_enabled?(%{effect_id: id, periodic: %{effect: effect}}, holder)
       when id in @conditional_stack_proxy_rows,
       do: Prerequisite.met?(Map.get(effect, :dataBits06, 0), holder)

  defp periodic_proxy_enabled?(_aura, _holder), do: true

  defp announce_damage_effect?(effect),
    do: Map.get(effect, :effectType) in @client_hit_results and (Map.get(effect, :id) || 0) > 0

  # A damage tick shows as ServerSpellEffectResultAnnounce (the cast, the effect, the unit and the
  # result), in place of its damage combat log entry: the client makes the floating number and
  # the log line from it (0x1405d79f0). A tick that was avoided keeps its log.
  defp announce_tick(actions, aura, effect, victim, %{damage: d}) do
    {logs, rest} = Enum.split_with(actions, &match?({:to_all, :server_combat_log, _}, &1))

    if length(logs) == 1,
      do: [announce_effect_result(aura.cast_id, effect.id, victim.guid, d) | rest],
      else: actions
  end

  defp announce_tick(actions, _aura, _effect, _victim, _info), do: actions

  # A tick of a heal over time is told as a delayed direct heal is (`resolve_health_heal/3`): its result, in place of
  # the first combat log entry, which is that heal's own. For the entry alone the client shows no number. The
  # shield's part of the heal and a Multi-Heal keep their entries, in their order.
  defp announce_heal_tick([{:to_all, :server_combat_log, _} | rest], aura, effect, victim, %{damage: result}),
    do: [announce_effect_result(aura.cast_id, effect.id, victim.guid, result) | rest]

  defp announce_heal_tick(actions, _aura, _effect, _victim, _info), do: actions

  defp announce_effect_result(cast_id, effect_id, target, result) do
    announce =
      encode(%BezgelorProtocol.Packets.World.ServerSpellEffectResultAnnounce{
        server_unique_id: cast_id,
        spell4_effect_id: effect_id,
        target_id: target,
        results: [result]
      })

    {:to_all, :server_spell_effect_result_announce, announce}
  end

  defp attacker(unit) do
    Map.merge(
      %{level: 1, health: 0, max_health: 0, shield: 0, max_shield: 0, properties: %{}},
      unit
    )
  end

  # The latest health of a unit hit earlier in this execution.
  defp current_unit(targets, unit) do
    Enum.find_value(targets, unit, fn t ->
      if t.unit.guid == unit.guid and Map.has_key?(t.unit, :health_after), do: t.unit
    end)
    |> case do
      %{health_after: h} = u -> %{u | health: h}
      u -> u
    end
  end

  defp track_health(targets, _guid, nil), do: targets

  defp track_health(targets, guid, damage) do
    Enum.map(targets, fn t ->
      if t.unit.guid == guid do
        health = Map.get(t.unit, :health_after, t.unit.health)

        pools = DamageCalculator.absorb_pools(t.unit)
        {_, pools} = DamageCalculator.spend_absorb(pools, Map.get(damage, :absorbed_amount, 0))
        {_, pools} = DamageCalculator.spend_absorb(pools, get_in(damage, [:multi_hit, :absorbed_amount]) || 0)

        unit =
          t.unit
          |> Map.put(:health_after, max(health - damage.adjusted_damage, 0))
          |> Map.put(:absorb, List.first(pools, 0))
          |> Map.replace(:absorb_pools, pools)

        %{t | unit: unit}
      else
        t
      end
    end)
  end

  # The client plays a spell's target visuals only on a TargetInfo's unit, and a target that took
  # no effect yet (a periodic AoE whose first tick comes later) gets no TargetInfo. A cast at an
  # empty-point shot's field unit (`empty_point_proxies/6`) has no other target, so its visuals
  # had nowhere to play: the field unit, its primary target, is always listed (`target_shown`).
  defp empty_point_target(targets, %{empty_point: true, field_unit: %{guid: id}}) do
    Enum.map(targets, fn
      %{unit: %{guid: ^id}} = t -> Map.put(t, :target_shown, true)
      t -> t
    end)
  end

  defp empty_point_target(targets, _cast), do: targets

  # A cast for its visuals alone that names its target (`visual_target: true`, a script's
  # `{:visual, who, spell4_id, as_target: true}`): no effect reaches the target, so it would be left
  # out of the Go, and the client plays a spell's target visuals (Spell4Visual targetTypeFlags 2) only
  # on a unit the Go lists with 0x4 (`target_info_flags/3`). It is listed with no effect, or, with a time
  # (`as_target: ms`), with the spell's rows and that time left: the client then shows the spell's icon counting down.
  defp visual_target(targets, %{visual_only: true, visual_target: true, target_id: id} = cast, spell4, world) do
    Enum.map(targets, fn
      %{unit: %{guid: ^id}} = t -> t |> Map.put(:target_shown, true) |> timed_rows(cast, spell4, world)
      t -> t
    end)
  end

  # The Covert-A-Tron (28343, "Bug Sweep" 5074 and "Spy Hunter" 5075) waits half a second for its row on the player, a Proxy, and
  # recordings have the spell's icon over the player's health for that long (hVUE_kVAb2I 14:28.7 to 14:29.3). The client shows it
  # for a row the Go lists with the time left.
  @shows_its_wait [28_343]
  defp visual_target(targets, _cast, %{id: id}, world) when id in @shows_its_wait do
    waits =
      for row <- Store.get_spell4_effects(id),
          Bitwise.band(Map.get(row, :targetFlags) || 0, 0x01) != 0,
          delay = Map.get(row, :delayTime) || 0,
          delay > 0,
          do: {row, delay}

    Enum.map(targets, fn t ->
      if Bitwise.band(t.flags, 0x01) != 0 do
        listed =
          for {row, delay} <- waits, do: %{entry: row, effect_unique_id: next_effect_id(world), time_remaining: delay}

        %{t | effects: t.effects ++ listed}
      else
        t
      end
    end)
  end

  defp visual_target(targets, _cast, _spell4, _world), do: targets

  # A unit that a player's spell takes away (a DespawnUnit row on it) is hit, also when the spell does nothing else to it: the
  # row is listed on it in the Go, for the client plays a spell's target visuals only on a unit the Go lists. The Lopp
  # Grenade (69084) has no other row that is listed ("Soulrot Survivor" 7907).
  defp with_leaving(targets, %{effectType: @effect_despawn_unit} = effect, %{type: :player}, world) do
    Enum.map(targets, fn t ->
      if Bitwise.band(t.flags, Map.get(effect, :targetFlags) || 0) != 0 and Map.get(t.unit, :type) == :creature,
        do: %{t | effects: t.effects ++ [%{entry: effect, effect_unique_id: next_effect_id(world)}]},
        else: t
    end)
  end

  defp with_leaving(targets, _effect, _caster_unit, _world), do: targets

  defp timed_rows(target, %{visual_ms: ms}, spell4, world) when is_integer(ms) do
    rows =
      for row <- Store.get_spell4_effects(spell4.id),
          do: %{entry: row, effect_unique_id: next_effect_id(world), time_remaining: ms}

    %{target | effects: rows}
  end

  defp timed_rows(target, _cast, _spell4, _world), do: target

  # A cast with a telegraph whose rows for the primary target alone (targetFlags 0x2) are all Fluff, and whose
  # other effects are for its telegraph targets (0x4): the Sim-Turret's Charging (86978) puts a Fluff on whom it
  # aims at, wherever they stand, and hurts who stands in its line. A primary target the telegraph did not take
  # was not hit: it is marked, and its entry goes without 0x4 (`target_info_flags/3`), so the client plays no hit
  # reaction and no impact on it. One it did take has a second entry, with 0x4. The missile does not go by the
  # flag (0x140545760). Not a ground cast's field unit, nor a unit listed for its visuals (`target_shown`).
  defp outside_telegraph(targets, spell4, [_ | _]) do
    if fluff_for_primary?(spell4) do
      Enum.map(targets, fn
        %{flags: @target_primary, unit: unit} = t ->
          if Map.get(t, :target_shown, false) or FieldUnit.field_unit?(unit),
            do: t,
            else: Map.put(t, :not_hit, true)

        t ->
          t
      end)
    else
      targets
    end
  end

  defp outside_telegraph(targets, _spell4, _telegraphs), do: targets

  defp fluff_for_primary?(%{id: id}) do
    {for_primary, others} =
      id
      |> Store.get_spell4_effects()
      |> Enum.split_with(&(Bitwise.band(Map.get(&1, :targetFlags, 0) || 0, @target_primary) != 0))

    for_primary != [] and
      Enum.all?(for_primary, &(effect_type(&1) == @fluff and not aimed_at_telegraph?(&1))) and
      Enum.any?(others, &(effect_type(&1) != @fluff and aimed_at_telegraph?(&1)))
  end

  defp fluff_for_primary?(_spell4), do: false

  defp aimed_at_telegraph?(row), do: Bitwise.band(Map.get(row, :targetFlags, 0) || 0, @target_telegraph) != 0

  # The targets ServerSpellGo leaves out because every effect on them was dropped, when one of
  # those was deflected: 0x07FB names them for the cast with miss reason 0 (Dodge), which the
  # client hands to its miss display for each such target (Packets.World.ServerSpellMissed; the
  # "Deflect" floater it ends in is from The Genesis Prime's notes, unconfirmed). It follows the
  # Go, while the client still knows the cast. A target that keeps another effect (a stun that
  # was not deflected) stays in the Go and is not named.
  defp deflected(targets, cast_id) do
    misses =
      for t <- targets,
          t.effects != [],
          Enum.all?(t.effects, &Map.get(&1, :dropped, false)),
          Enum.any?(t.effects, &Map.get(&1, :deflected, false)),
          uniq: true,
          do: %{unit_id: t.unit.guid, reason: ServerSpellMissed.reason_dodge(), time_ms: 0}

    case misses do
      [] ->
        []

      misses ->
        packet = encode(%ServerSpellMissed{server_unique_id: cast_id, misses: misses})
        [{:to_all, ServerSpellMissed.opcode(), packet}]
    end
  end

  # Project only heals that land now, including the extra heal, on health and on the shield. Timed actions
  # are wrapped by on_impact/6 and use the zone's health and shield when they arrive.
  defp track_healing({targets, actions, proxies}, {_, before, _}, guid) do
    targets =
      for action <- Enum.drop(actions, length(before)), reduce: targets do
        targets ->
          case action do
            {:heal, ^guid, amount} -> project_heal(targets, guid, :health_after, :health, amount)
            {:heal_shield, ^guid, amount} -> project_heal(targets, guid, :shield_after, :shield, amount)
            _ -> targets
          end
      end

    {targets, actions, proxies}
  end

  defp project_heal(targets, guid, after_key, key, amount) do
    Enum.map(targets, fn
      %{unit: %{guid: ^guid} = unit} = target ->
        value = Map.get(unit, after_key) || Map.get(unit, key) || 0
        %{target | unit: Map.put(unit, after_key, value + amount)}

      target ->
        target
    end)
  end

  # A creature's periodic row that starts later than its spell's first row lasts that much longer on the server
  # (`Spell.Auras.first_tick/2`): its buff's time says so. The client counts a row's delay in as well when it is given
  # no time (docs/research/2026-12-06-buff-time.md).
  defp late_buff_times(targets, spell4, %{type: :creature}) do
    late = fn
      %{entry: entry, time_remaining: ms} = effect when is_integer(ms) and ms > 0 ->
        %{
          effect
          | time_remaining: ms + (BezgelorWorld.Spell.Auras.late_start(spell4.id, entry.id) || 0)
        }

      effect ->
        effect
    end

    Enum.map(targets, &%{&1 | effects: Enum.map(&1.effects, late)})
  end

  defp late_buff_times(targets, _spell4, _unit), do: targets

  # A stacking, delayed telegraph proxy (Concentrated Blade) has no lasting aura. List the
  # wait on the cast that owns it, only on the foe for whom the child was actually scheduled.
  # Each Go then has its own timer even when a second blade leaves before the first hits.
  defp timed_proxies(targets, _spell4, []), do: targets

  defp timed_proxies(targets, spell4, actions) do
    waits =
      for {:delayed_cast, ms, %{spell4_id: child, target_id: guid}} when ms > 0 <- actions,
          into: %{},
          do: {{guid, child}, ms}

    if map_size(waits) > 0 and
         match?(%{type: 3, cap: cap} when cap > 1, BezgelorWorld.Spell.Auras.rule(spell4.id)) do
      Enum.map(targets, fn target ->
        effects =
          Enum.map(target.effects, fn
            %{
              proxy: true,
              entry: %{
                effectType: @effect_proxy,
                targetFlags: @target_telegraph,
                delayTime: delay,
                dataBits00: child
              }
            } = effect when delay > 0 ->
              case Map.fetch(waits, {target.unit.guid, child}) do
                {:ok, ms} -> effect |> Map.delete(:proxy) |> Map.put(:time_remaining, ms)
                :error -> effect
              end

            effect ->
              effect
          end)

        %{target | effects: effects}
      end)
    else
      targets
    end
  end

  # NexusForever SendSpellGo: targets with effects; targets whose every effect
  # was dropped (deflected) are left out; proxy effects aren't listed. After a
  # player's early Go (`go_shift`), a hit or heal the client times carries the
  # shift as its DelayTime, so the client shows the number when the server lands it;
  # so does one whose own delayTime comes later than the spell's earliest (`late/2`). The
  # client adds the missile's or the swing's time itself (`Spell.HitTiming`), not the row's.
  defp target_infos(targets, spell4, caster_guid, go_shift, visuals?) do
    self_target? = self_target?(spell4)

    targets
    |> Enum.filter(fn t ->
      Map.get(t, :target_shown, false) or
        (t.effects != [] and Enum.any?(t.effects, &(not Map.get(&1, :dropped, false))))
    end)
    |> Enum.map(fn t ->
      sent = Enum.reject(t.effects, &(Map.get(&1, :dropped, false) or Map.get(&1, :proxy, false)))
      longest = sent |> Enum.map(&(Map.get(&1, :time_remaining) || 0)) |> Enum.max(fn -> 0 end)

      longest =
        if longest == 0 and not Enum.any?(sent, &lasting_entry?/1), do: :none, else: longest

      %{
        unit_id: t.unit.guid,
        target_flags:
          quiet(
            target_info_flags(t, caster_guid, self_target?),
            t.unit.guid != caster_guid and not visuals?
          ),
        instance_count: 1,
        combat_result: target_combat_result(t.effects),
        effects:
          Enum.map(sent, fn e ->
            %{
              spell4_effect_id: e.entry.id,
              effect_unique_id: e.effect_unique_id,
              delay_time: delay_time(e, spell4, go_shift),
              time_remaining: time_remaining(e, longest),
              damage: Map.get(e, :damage)
            }
          end)
      }
    end)
  end

  # A launch its player's client flies (`Spell.SupportEffects`, `launched_by_unit?/4`): with a DelayTime of 0 the client
  # makes the move as the Go comes, whatever its own table holds; with one it waits for ServerSpellEffectExecute.
  defp delay_time(%{launch_delay: ms}, spell4, go_shift),
    do: max(ms - if(go_shift > 0, do: 0, else: effect_delay(spell4)), 1)

  defp delay_time(e, spell4, go_shift), do: go_delay(e.entry, spell4, go_shift)

  defp go_delay(entry, spell4, go_shift) do
    turned =
      if Map.get(entry, :effectType) == @effect_damage,
        do: turned_damage_delay(entry, spell4),
        else: 0

    row = if go_delayed_row?(entry), do: go_shift + late(entry, spell4), else: 0
    turned + row
  end

  @doc """
  A ServerSpellGo TargetInfo's TargetFlags: the unit's selection flags (caster 0x1,
  primary target 0x2, telegraph 0x4) with 0x4 set on every unit that is a target of the
  spell. The client plays a spell's target visuals (Spell4Visual targetTypeFlags 2: hit
  reactions such as Default_Wound_U2D, impact models) on a TargetInfo's unit only when its
  flags have 0x4 (WildStar64.exe 0x140541130, `(entry[5] & 4) != 0` in each target loop),
  and 16,218 of the spells with such visuals reach their target only as the primary target
  (no telegraph: the Yeti auto-attack 33251), so 0x4 can't mean "found by a telegraph" on the
  wire. The caster's own entry gets it only when it is the spell's target: a self-or-ally
  spell landing on the caster, or a spell whose every effect row aims at the caster (Absorption
  Shield, Tactical Retreat: target visuals and no other target). A spell that hits a unit and
  also gives the caster something (Brawler Rush, Relentless Strikes' Kinetic Energy) leaves the
  caster's entry at 0x1, so the hit reactions don't play on the caster. Nor does a primary target get
  it that the cast's telegraph did not take and only a Fluff reached (`not_hit`, #1622). Designed (#394):
  NexusForever writes 1 for every entry, which the client never plays target visuals for.
  """
  @spec target_info_flags(map(), non_neg_integer(), boolean()) :: non_neg_integer()
  def target_info_flags(%{flags: role, unit: %{guid: guid}} = t, caster_guid, self_target?) do
    # A caster that is primary only because the press named it (`self_named`) isn't the
    # spell's target on the wire.
    role =
      if Map.get(t, :self_named, false),
        do: Bitwise.band(role, Bitwise.bnot(@target_primary)),
        else: role

    cond do
      Map.get(t, :not_hit, false) ->
        role

      guid != caster_guid ->
        Bitwise.bor(role, @target_telegraph)

      self_target? or Bitwise.band(role, @target_primary) != 0 ->
        Bitwise.bor(role, @target_primary + @target_telegraph)

      true ->
        role
    end
  end

  # Every effect row of the spell aims at the caster alone (targetFlags 0x1).
  defp self_target?(%{id: id}) do
    case Store.get_spell4_effects(id) do
      [] ->
        false

      rows ->
        Enum.all?(
          rows,
          &(Bitwise.band(Map.get(&1, :targetFlags, 0) || 0, Bitwise.bnot(@target_caster)) == 0)
        )
    end
  end

  defp self_target?(_spell4), do: false

  # `target_visuals`: true, false, or the phases (orderIndex) whose Go plays them (a script's: Wrathbone's Meteor Strike
  # 76820 lands a Fluff on whoever stands in its circle at its first phase, 0.5 s in, and hurts at its second; the first
  # Go played the hit reaction on players not yet hit, a tester, 2026-12-10).
  defp visuals_in?(phases, phase) when is_list(phases), do: phase in phases
  defp visuals_in?(visuals?, _phase), do: visuals? != false

  # A script's cast with `target_visuals: false`: 0x4 off another unit's entry, so its target visuals don't play there.
  defp quiet(flags, true), do: Bitwise.band(flags, Bitwise.bnot(@target_telegraph))
  defp quiet(flags, false), do: flags

  # A TargetInfo's CombatResult: Critical (1) when a hit on the unit was critical, else Hit.
  # The client plays a spell's critical target visuals (Default_Wound_Critical) for a critical
  # entry on the cast's primary target (0x14053e5a0 picks visual stage 4 for it; 0x140541130).
  defp target_combat_result(effects) do
    if Enum.any?(effects, fn e ->
         result = Map.get(e, :hit_result) || get_in(e, [:damage, :combat_result])
         result == @combat_result_critical and not Map.get(e, :dropped, false)
       end),
       do: @combat_result_critical,
       else: @combat_result_hit
  end

  # NexusForever GlobalSpellManager.NextEffectId: unique per server.
  defp next_effect_id(%{effect_id: fun}) when is_function(fun, 0), do: fun.()

  defp next_effect_id(_world),
    do: Bitwise.band(System.unique_integer([:positive, :monotonic]), 0xFFFFFFFF)

  # A cast's ServerUniqueId, unique across every caster on the server (players and
  # creatures alike), as NexusForever's GlobalSpellManager.NextCastingId. The client
  # keeps all spell objects in one map keyed by this id (0x140561c30) and drops none
  # until ServerSpellFinish; a ServerSpellStart whose id it already holds re-uses that
  # object (0x140561780 -> 0x14053fbf0) and replays the OLD spell's start visuals on
  # the OLD caster (0x14053dd00). Per-caster counters starting at 1 made a creature's
  # swing replay one of the player's earlier abilities on the player, which cut
  # Leap's landing (docs/research/2026-10-14-leap-landing-cut.md). Kept in 1..2^32-1
  # (the field is a uint32; 0 means "no cast" to the client).
  defp next_cast_id, do: rem(System.unique_integer([:positive, :monotonic]) - 1, 0xFFFFFFFF) + 1

  defp later(nil, time), do: time
  defp later(current, time), do: max(current, time)

  defp cast_result(client_cast_id, spell4_id, result) do
    {:to_caster, :server_spell_cast_result,
     encode(%ServerSpellCastResult{
       client_spell_cast_unique_id: client_cast_id,
       spell4_id: spell4_id,
       cast_result: result
     })}
  end

  # NexusForever Spell.CancelCast: to the caster only, CasterUnitId left 0.
  # A player's cast that ends before its last execution has run, logged at debug with
  # why: a Discharge pressed while running died on the next movement packet and the
  # log only said it had started (bez-vzd). `who` is the player's guid or the caster's
  # unit (nothing is logged for a creature, or with nil).
  defp log_ended(nil, _cast_id, _cast, _why), do: :ok

  defp log_ended(%{} = unit, cast_id, cast, why),
    do: log_ended(player_guid(unit), cast_id, cast, why)

  defp log_ended(guid, cast_id, cast, why) do
    ran = Map.get(cast, :step, 0)
    steps = length(Map.get(cast, :steps, [nil]))

    # (the use of a unit at info: to its player nothing happened, and the log is all there is to go on)
    Logger.log(
      if(Map.get(cast, :activate_unit), do: :info, else: :debug),
      "[Cast] #{guid} cast #{cast_id} (spell4 #{cast.spell4.id}) ended after #{ran} of " <>
        "#{steps} execution(s): #{why}"
    )
  end

  defp player_guid(%{type: :player, guid: guid}), do: guid
  defp player_guid(_unit), do: nil

  # One line when a creature's telegraphed cast starts and one when it goes off, at info level, for
  # reading a playtest from the server log: where the telegraphs were placed and sent (position,
  # yaw: the yaw the creature is turned to, unless it is a turret, which is never turned), where
  # the target stood, and at the end where the target stood in each hit area's frame (`along` its
  # facing, `across` it, `up`) and whether it was inside.
  defp log_telegraph_start(unit, cast_id, spell4, request, telegraphs) do
    shapes =
      Enum.map_join(
        telegraphs,
        " ",
        &"#{&1.telegraph_damage.id}@#{tfmt(&1.position)}/yaw #{tfmt(&1.yaw)}"
      )

    Logger.info(
      "[Telegraph] start creature #{unit.guid} (#{Map.get(unit, :creature_id)}, entity type #{Map.get(unit, :entity_type)}) " <>
        "cast #{cast_id} spell4 #{spell4.id} at #{tfmt(unit.position)} yaw #{tfmt(yaw(unit))}" <>
        if(Map.get(unit, :entity_type) == 13,
          do: " (turret: not turned, aims itself)",
          else: " (turned)"
        ) <>
        " target #{Map.get(request, :target_id, 0)} at #{tfmt(Map.get(request, :target_position))}; telegraphs #{shapes}"
    )
  end

  defp log_telegraph_hit(unit, cast_id, cast, telegraphs, targets, world) do
    target_id = Map.get(cast, :target_id, 0)

    target =
      with id when is_integer(id) and id > 0 <- target_id,
           lookup when is_function(lookup, 1) <- Map.get(world || %{}, :unit),
           %{position: {_, _, _}} = t <- lookup.(id),
           do: t,
           else: (_ -> nil)

    frames =
      for t <- TelegraphRows.hit_areas(telegraphs), target != nil do
        {tx, ty, tz} = t.position
        {px, py, pz} = target.position
        {dx, dz} = {px - tx, pz - tz}
        # Forward is (-sin yaw, -cos yaw); across is perpendicular to it.
        along = -dx * :math.sin(t.yaw) - dz * :math.cos(t.yaw)
        across = -dx * :math.cos(t.yaw) + dz * :math.sin(t.yaw)
        inside = Telegraph.inside?(t, target.position, Map.get(target, :hit_radius, 1.0))

        "#{t.telegraph_damage.id}: along #{tfmt(along)} across #{tfmt(across)} up #{tfmt(py - ty)} inside #{inside}"
      end

    hit = Enum.uniq(for %{unit: %{guid: g}} <- targets, g != unit.guid, do: g)
    # (a creature it is cast at is no hit worth a line: Kel Voreth's Phase Blasters cast at their beams, five channels
    # firing every 0.5 s)
    struck = if target != nil and Map.get(target, :type) != :player, do: hit -- [target_id], else: hit

    # A fire that takes nobody is logged at debug: a held cast fires every few hundred ms (Fragment Zero's defence beams).
    Logger.log(
      if(struck == [], do: :debug, else: :info),
      "[Telegraph] fire creature #{unit.guid} cast #{cast_id} spell4 #{cast.spell4.id} at #{tfmt(unit.position)}: " <>
        "targets #{inspect(hit)}; target #{target_id} at #{tfmt(target && target.position)} #{Enum.join(frames, "; ")}"
    )
  end

  defp tfmt(nil), do: "-"
  defp tfmt({x, y, z}), do: "(#{tfmt(x)}, #{tfmt(y)}, #{tfmt(z)})"
  defp tfmt(n) when is_float(n), do: :erlang.float_to_binary(n, decimals: 2)
  defp tfmt(n), do: to_string(n)

  defp interrupted(cast_id, result) do
    {:to_caster, :server_spell_interrupted1,
     encode(%ServerSpellInterrupted1{
       server_unique_id: cast_id,
       cast_result: result,
       cancel_cast: true
     })}
  end

  # A cast that ends before running to its end (cancelled by moving, interrupted, the caster
  # dead, an activation replaced, a failed client-side interaction, a cost it can't pay, its
  # target gone): the caster gets ServerSpellInterrupted1 as before, and everyone else who was
  # sent its ServerSpellStart (every pending cast was, `start_packets/5`) gets one too, naming
  # the caster. Before, only the caster was told, so the others' clients kept the spell object,
  # its cast animation and its particles until the caster left their view (bez-s052: a Medic
  # whose Discharge was cancelled by moving kept casting for everyone nearby). The others get
  # CastResult CasterMovement (0x22), as a dead creature's viewers do (`Zone.Instance`
  # `stop_dead_creature_casts/2`): the client's end of a spell (0x1405a5550 -> 0x14053e1b0)
  # ends every telegraph of the spell only for that result, and any result but 8 (Finish)
  # stops the cast's visuals. A creature's casts ignore the second packet (its zone path has
  # its own viewer packets).
  @cast_result_ended_for_viewers 0x22
  defp ended_early(cast_id, result, caster_guid) do
    [
      interrupted(cast_id, result),
      {:to_others, :server_spell_interrupted1,
       encode(%ServerSpellInterrupted1{
         server_unique_id: cast_id,
         cast_result: @cast_result_ended_for_viewers,
         caster_unit_id: caster_guid || 0,
         cancel_cast: true
       })}
    ]
  end

  defp initial_position(unit), do: %{unit_id: unit.guid, position: unit.position, yaw: yaw(unit)}

  # ServerSpellStart's and ServerSpellConfirmCast's InitialPosition for the caster. The client
  # draws a TelegraphDamage row with 0x1000 (and not 0x4000) at each InitialPosition whose
  # TargetFlags share a bit with the row's targetTypeFlags, fixed where that position was, and
  # draws the other caster rows (targetTypeFlags 0x1) on the caster, moving with them
  # (WildStar64.exe 0x140546e60; the positions are kept by unit at spell +0x350, 0x14053d890,
  # and a Go replaces them, 0x14053e5a0). A player's cast places its telegraphs when it executes. When neither
  # `aimed_at/2` nor `aimed_field/2` finds a unit, its start names the caster as the primary target (0x2) and not
  # as caster (0x1): with 0x1
  # the Esper's Telekinetic Strike (Spell4 32893), whose drawn rows are 125 on the caster and 133
  # (0x1000) at the caster's position, left 133 where the cast began while 125 followed a moving
  # player (player report, 2026-12-05). The Go still sends 0x1 and 133 is drawn where the strike
  # went off. Creatures' casts are placed at their start and keep both bits.
  @initial_primary_target 0x2
  @initial_caster 0x1

  defp start_initial_positions(%{type: :creature} = unit, spell4, request, telegraphs) do
    case creature_aim(unit, spell4, request, telegraphs) do
      nil -> [initial_position(unit)]
      aim -> creature_positions(unit, aim)
    end
  end

  defp start_initial_positions(unit, _spell4, request, _telegraphs) do
    case {aimed_at(unit, request), aimed_field(unit, request)} do
      {nil, nil} ->
        if Map.get(unit, :type) == :player,
          do: [Map.put(initial_position(unit), :target_flags, @initial_primary_target)],
          else: [initial_position(unit)]

      {nil, field} ->
        aimed_initial_positions(unit, field.guid, field.position, field_yaw(unit, request))

      {target, _field} ->
        aimed_initial_positions(unit, target, Map.get(request, :target_position))
    end
  end

  # The other unit a creature's cast is aimed at, `%{guid, position, yaw}` where it stood when the cast began, or nil: for
  # a cast at itself, at a field unit, or at a unit whose place is not known. The client places the rows on the primary
  # target (targetTypeFlags 0x2 or 0) that have telegraphDamageFlags 0x1000, and the effect models of the target, at the
  # InitialPosition of that unit: with the creature named as both (0x3), Fire Storm's (34074) circles lay under the
  # creature and its fire had no place. A cast that is placed again at each execution from its caster (`repeat_ms`,
  # `turning`, `track`) names its caster alone, as its telegraphs lie there.
  defp creature_aim(%{guid: guid} = unit, spell4, request, telegraphs) do
    placed_again? =
      is_integer(Map.get(request, :repeat_ms)) or Map.get(request, :turning, false) or Map.get(request, :track, false)

    with false <- placed_again? or Map.has_key?(request, :field_unit),
         false <- self_cast?(unit, spell4) and not drawn_at_target_place?(spell4),
         target when is_integer(target) and target != guid <- primary_target(unit, request),
         {_, _, _} = position <- Map.get(request, :target_position) do
      # (its telegraphs kept where its parent drew them, `keep_drawn/2`: so is its target)
      case request do
        %{drawn_at: %{guid: ^target} = drawn, drawn_telegraphs: [_ | _] = kept} ->
          if Enum.any?(telegraphs, &(&1 in kept)), do: drawn, else: aim(target, position, unit, request)

        _ ->
          aim(target, position, unit, request)
      end
    else
      _ -> nil
    end
  end

  # Has the spell a circle the client leaves at its primary target's InitialPosition? A "Self" spell with one is cast at
  # somebody all the same (Mnemesis' Derez 47741, Flash Freeze 76556): its hit falls there (`telegraphs/4`).
  @telegraph_at_telegraph_position 0x4000
  defp drawn_at_target_place?(spell4) do
    Enum.any?(Store.get_spell4_telegraphs(spell4.id), fn td ->
      flags = Map.get(td, :telegraphDamageFlags) || 0

      at_target?(td) and not TelegraphRows.hidden?(td) and Bitwise.band(flags, @telegraph_at_initial_position) != 0 and
        Bitwise.band(flags, @telegraph_at_telegraph_position) == 0
    end)
  end

  defp aim(target, position, unit, request),
    do: %{guid: target, position: position, yaw: Map.get(request, :target_yaw) || yaw(unit)}

  defp creature_positions(unit, aim) do
    [
      Map.put(initial_position(unit), :target_flags, @initial_caster),
      %{unit_id: aim.guid, target_flags: @initial_primary_target, position: aim.position, yaw: aim.yaw}
    ]
  end

  # The yaw the target rows of a creature's ground-locked cast at another unit are placed with: that unit's, as its
  # InitialPosition has it. nil: placed as any other cast's.
  defp locked_aim_yaw(spell4, unit, request) do
    with true <- ground_locked?(spell4),
         %{yaw: yaw} <- creature_aim(unit, spell4, request, []) do
      yaw
    else
      _ -> nil
    end
  end

  # Has the spell a telegraph the client leaves where it was first drawn: at an InitialPosition (telegraphDamageFlags
  # 0x1000), at a TelegraphPositions entry (0x4000) or at the field position (targetTypeFlags 0x8)?
  @telegraph_locked 0x5000
  defp ground_locked?(spell4) do
    Enum.any?(
      Store.get_spell4_telegraphs(spell4.id),
      &(at_field?(&1) or Bitwise.band(Map.get(&1, :telegraphDamageFlags) || 0, @telegraph_locked) != 0)
    )
  end

  # A player's cast whose primary target is a field unit (`Spell.FieldUnit`): the cast that placed it, or one proxied
  # at it. The InitialPositions name that unit as primary target, at the point. With the player named
  # instead, the client drew the target's rows that have telegraphDamageFlags 0x1000 at the player's feet: the circle of
  # the GOOP Cannon's shot (69964, row 2120; #1446). A recording of the beta has it at the point from the
  # start of the cast until over a second after the goop lands (https://www.youtube.com/watch?v=RmmguYW-61w&t=289).
  defp aimed_field(%{type: :player}, %{field_unit: %{guid: guid, position: _} = field, target_id: guid}), do: field
  defp aimed_field(_unit, _request), do: nil

  # The yaw at a cast's field position: its caster's, but for the field a trap laid, which faces as the trap does.
  defp field_yaw(unit, request) do
    if aimed_field(unit, request), do: yaw(placed_unit(unit, request)), else: yaw(unit)
  end

  # A player's cast the server makes at another unit: a proxy row's spell cast at the unit the
  # proxy hit. Its primary target is that unit (`primary_target/2`), and its InitialPositions name
  # the caster as caster (0x1) and the unit as primary target (0x2) where it stands. Naming only
  # the caster (0x2 in the start, 0x3 in the Go) made the client draw the spell's target rows
  # (TelegraphDamage targetTypeFlags 0x2) under the player, and a start without 0x1 played none of
  # the spell's caster visuals (Spell4Visual targetTypeFlags 0x1), such as its sound. A probe's press at a unit (`as_shown/3`)
  # and a quest ability's (`ability_aim/2`) are aimed at it too, but the start names the caster alone: the press does not say
  # where the unit stands. The unit or nil.
  defp aimed_at(%{type: :player, guid: guid} = unit, request) do
    with true <- not user_initiated?(request) or (probe_aim(unit, request) || ability_aim(unit, request)) != nil,
         false <- Map.has_key?(request, :field_unit) and not Map.get(request, :places_field_unit, false),
         target when is_integer(target) and target > 0 and target != guid <- Map.get(request, :target_id) do
      target
    else
      _ -> nil
    end
  end

  defp aimed_at(_unit, _request), do: nil

  # Where a player's cast at another unit is placed when it executes: where that unit stands now,
  # or, if it is no longer found, where it stood when the cast was made. nil for other casts.
  defp aim_point(%{aimed_at: target} = cast, world) when is_integer(target) do
    with lookup when is_function(lookup, 1) <- Map.get(world || %{}, :unit),
         %{position: {_, _, _} = position} <- lookup.(target) do
      position
    else
      _ -> Map.get(cast, :target_position)
    end
  end

  defp aim_point(_cast, _world), do: nil

  # Where the target of a creature with `follows_target` (an ore wurm) is now, or nil: Undermine's
  # circle is drawn on the player and moves with them, so it hits, and the wurm comes up, where they
  # are when it goes off (a community tester, 2026-12-15: the wurm came up where the circle had been).
  defp follow_point(%{target_id: target} = cast, %{follows_target: true} = unit, world)
       when is_integer(target) and target > 0 do
    if target == unit.guid, do: nil, else: aim_point(Map.put(cast, :aimed_at, target), world)
  end

  defp follow_point(_cast, _unit, _world), do: nil

  defp aimed_initial_positions(unit, target, position, yaw \\ nil)

  defp aimed_initial_positions(unit, _target, nil, _yaw),
    do: [Map.put(initial_position(unit), :target_flags, @initial_caster)]

  defp aimed_initial_positions(unit, target, {_, _, _} = position, yaw) do
    [
      Map.put(initial_position(unit), :target_flags, @initial_caster),
      %{unit_id: target, target_flags: @initial_primary_target, position: position, yaw: yaw || yaw(unit)}
    ]
  end

  # ServerSpellGo's InitialPositions: the caster (0x3), or for a player's cast at another unit
  # (`aimed_at/2`) the caster and that unit where it now stands, or for one at a field unit the caster and the point.
  # A creature's: those of its start for a ground-locked spell, whose telegraphs stay there (each Go overwrites them, and
  # the effects of a later phase are placed at them); else where the caster and the target are now. A cast whose
  # telegraphs are placed again (`repeat_ms`, `turning`, `track`, `follow_target`, `follows_target`) moves with them.
  defp go_initial_positions(unit, %{start_positions: [_ | _] = began} = cast, _aim, followed?, world) do
    moves? =
      followed? or repeats?(cast) or Enum.any?([:turning, :track, :follow_target], &(Map.get(cast, &1, false) == true))

    cond do
      not moves? and ground_locked?(cast.spell4) ->
        began

      match?([_, _], began) ->
        [_, target] = began
        creature_positions(unit, target_now(target, world))

      true ->
        [initial_position(unit)]
    end
  end

  defp go_initial_positions(unit, cast, aim, _followed?, _world) do
    case {Map.get(cast, :aimed_at), aimed_field(unit, cast)} do
      {nil, nil} -> [initial_position(unit)]
      {nil, field} -> aimed_initial_positions(unit, field.guid, field.position, field_yaw(unit, cast))
      {target, _field} -> aimed_initial_positions(unit, target, aim)
    end
  end

  # Where the target of a start is now, or where it was when it is gone.
  defp target_now(%{unit_id: guid} = began, world) do
    with lookup when is_function(lookup, 1) <- Map.get(world || %{}, :unit),
         %{position: {_, _, _} = position} = target <- lookup.(guid) do
      %{guid: guid, position: position, yaw: yaw(target)}
    else
      _ -> %{guid: guid, position: began.position, yaw: began.yaw}
    end
  end

  # The InitialPositions of the Go a field sends for who came in: a creature's ground-locked field stays where it was laid.
  defp field_go_positions(unit, %{start_positions: [_ | _] = began, spell4: spell4} = cast),
    do: if(ground_locked?(spell4) and not repeats?(cast), do: began, else: [initial_position(unit)])

  defp field_go_positions(unit, _cast), do: [initial_position(unit)]

  # TelegraphDamage.targetTypeFlags 0x2: the shape is placed on the spell's
  # target, not its caster (designed reading of the client table: 1 on cones
  # and rings around a boss, 2 on the circles that land under a player -
  # Lightning Strike 38751/39596, Torrent 36042, Lightning Rod 39796). A
  # creature's cast with a known target position uses it, and a ground-targeted
  # cast its ground point (`ground_position/3`).
  @telegraph_at_target 0x2

  # TelegraphDamage.targetTypeFlags 0x8: the shape is placed at the spell's field position, the
  # point a ground-targeted cast was aimed at. The client (WildStar64.exe 1.7.8.16042) files a
  # spell's TelegraphDamage rows by these flags (index built at 0x14056259e: 0x1 group 0, 0x2 group
  # 1, 0x4 group 2, 0x8 group 3) and places each group in a mode (0x140541130 -> 0x140543630): group
  # 0 on the caster, group 1 on the target, group 3 at the field position (call at 0x1405423a2). A
  # row with none of the flags is in no group, so the client places it nowhere.
  @telegraph_at_field 0x8
  # TelegraphDamage.telegraphDamageFlags 0x100: the ground reticle, the shape the client shows while the player
  # aims a ground-targeted spell. The client draws each such row of the spell at the ground point under the mouse
  # (0x14053a210: the traced point, kept at +0x6D10, is the place it gives every row with 0x100 and not 0x40, and
  # the point it sends with the cast) and reads neither the row's targetTypeFlags nor its size there. No cast
  # draws the row afterwards (0x140542d90). 117 ground spells have one with targetTypeFlags 1, the caster.
  @telegraph_ground_reticle 0x100
  @target_type_ground_spell 4
  # Spell4TargetMechanics targetType 8 (mechanic 19, 830 of whose 864 bases name a positional unit): the spell another
  # one casts at a point, as Unsteady Miasma does its field 41491 and the Artillerybot its Barrage 34589.
  @target_type_field 8

  # targetTypeFlags 0x4 alone (the client's group 2): the client draws the shape on every unit the Go
  # lists as a telegraph target (flags 0x4; 0x140541a83 tests the bit, the call at 0x140541ab5 draws it), so
  # it shows what the spell took and takes nothing itself. Read so for an Engineer's bot only: the
  # Artillerybot's target finder (49502, one target within 1000 m) took a foe within 7 m of the bot, or none.
  # About 40 creature spells have such a row and still hit round their caster.
  @telegraph_on_targets 0x4

  @doc """
  The spell's telegraphs placed for `unit` (position and yaw), as
  `BezgelorCore.Telegraph`s; those whose TelegraphDamage targets the spell's
  target (targetTypeFlags 0x2) at `target_position` when it is given (a
  creature's target, or the point a ground-targeted cast was placed at).

  For a ground-targeted spell (target type 4) placed at a point, the rows the client draws at the
  field position (0x8) are at that point too, and so are the rows it draws nowhere (no flag; designed:
  a ground cast's shape is where it was aimed) and the rows of the ground reticle (telegraphDamageFlags
  0x100, whatever their target flag: the client shows them at the aimed point while the player aims).
  The Mark IX Rocket Bike's Rocket Barrage (36177, row
  9327: no flag, a 5 m circle) landed under the pilot instead of where it was aimed.

  `target_yaw` is given for a creature's ground-locked cast at another unit: the rows on the target face that way (as the
  creature does, or as the warning before it did), and those with no target flag, which the client draws on the primary
  target, are at it too.
  """
  @spec telegraphs(map(), map(), tuple() | nil, float() | nil) :: [BezgelorCore.Telegraph.t()]
  def telegraphs(spell4, unit, target_position \\ nil, target_yaw \\ nil) do
    # The caster's own hit radius comes off a cone's start and goes onto its radius
    # (NexusForever Telegraph.casterHitRadius): a unit against the caster's body is in the cone. A creature's cone ends where
    # the client draws it all the same (`BezgelorCore.Telegraph.inside?/3`).
    opts = [caster_hit_radius: Map.get(unit, :hit_radius) || 0.0, whole_lane_edge: players_lane?(unit)]
    # (and the field row of a trap placed ahead of its caster: `Traps.placed_ahead?/1`)
    at_point? =
      target_position != nil and
        (Store.spell4_target_type(spell4) == @target_type_ground_spell or Traps.placed_ahead?(spell4))

    # A player's spell for a point (Unsteady Miasma's field): its field rows lie there.
    field_at_point? =
      target_position != nil and Map.get(unit, :type) == :player and
        Store.spell4_target_type(spell4) == @target_type_field

    place = fn td ->
      flags = Map.get(td, :targetTypeFlags) || 0

      if target_position != nil and
           (Bitwise.band(flags, @telegraph_at_target) != 0 or (field_at_point? and at_field?(td)) or
              (target_yaw != nil and flags == 0) or
              (at_point? and
                 (flags == 0 or Bitwise.band(flags, @telegraph_at_field) != 0 or
                    ground_reticle?(td)))),
         do:
           BezgelorCore.Telegraph.new(
             td,
             target_position,
             if(flags in [0, @telegraph_at_target], do: target_yaw || yaw(unit), else: yaw(unit)),
             opts
           ),
         else: BezgelorCore.Telegraph.new(td, unit.position, yaw(unit), opts)
    end

    spell4.id
    |> Store.get_spell4_telegraphs()
    |> Enum.reject(&(Map.get(unit, :bot?, false) and Map.get(&1, :targetTypeFlags) == @telegraph_on_targets))
    |> Enum.map(place)
    |> then(&if(CastMethod.of(spell4) == CastMethod.multiphase(), do: TelegraphRows.mark_segments(&1), else: &1))
    |> then(&if(opts[:whole_lane_edge], do: &1, else: TelegraphRows.drawn_by(&1, Enum.map(parent_rows(unit), place))))
  end

  defp parent_rows(%{cast_by_spell: id}), do: Store.get_spell4_telegraphs(id)
  defp parent_rows(_unit), do: []

  # Whose lanes take a unit's whole hit radius at their edge, and whose cones may reach past what the client draws
  # (`BezgelorCore.Telegraph.inside?/3`): a player's, also from a
  # vehicle they ride, and their class pet's. Every other creature's take half of it: a scripted boss's, an enemy
  # vehicle's or turret's, and those of a helper that a spell called (`Zone.Summons`), whoever called it.
  defp players_lane?(%{type: :creature} = unit), do: Map.get(unit, :owner_guid) != nil
  defp players_lane?(_unit), do: true

  # A spell for a point (`@target_type_field`) with a row the client draws at its field position.
  defp field_at_point?(spell4) do
    Store.spell4_target_type(spell4) == @target_type_field and
      Enum.any?(Store.get_spell4_telegraphs(spell4.id), &at_field?/1)
  end

  defp at_field?(td), do: Bitwise.band(Map.get(td, :targetTypeFlags) || 0, @telegraph_at_field) != 0

  defp ground_reticle?(td),
    do: Bitwise.band(Map.get(td, :telegraphDamageFlags) || 0, @telegraph_ground_reticle) != 0

  # A proxy a creature or a player casts at a unit its spell hit: where that unit stands
  # (for telegraphs placed on the target).
  defp with_target_position(%{target_id: id} = request, %{type: type} = unit, world)
       when type in [:creature, :player] and is_integer(id) and id != 0 do
    with false <- id == unit.guid,
         lookup when is_function(lookup, 1) <- Map.get(world || %{}, :unit),
         %{position: {_, _, _} = position} <- lookup.(id) do
      Map.put(request, :target_position, position)
    else
      _ -> request
    end
  end

  defp with_target_position(request, _unit, _world), do: request

  # The field a creature's ability lays with a Proxy row lies where that ability drew its warning, not where its target has
  # run to since: Angry Swarm (56074) shows its circle for 2 s and the swarm (56075) has a row of its own, which
  # `keep_drawn/2` does not know.
  defp where_warned(
         %{own_ability: true, target_id: id, target_position: {_, _, _}} = request,
         %{target_id: id, target_position: {_, _, _} = warned, telegraphs: [_ | _] = telegraphs}
       ) do
    drawn? = &(at_target?(&1.telegraph_damage) and not TelegraphRows.hidden?(&1.telegraph_damage))

    with true <- Enum.any?(telegraphs, drawn?),
         {:ok, spell4} <- Store.get(:spells, request.spell4_id),
         true <- GroundField.field?(spell4) do
      Map.put(request, :target_position, warned)
    else
      _ -> request
    end
  end

  defp where_warned(request, _cast), do: request

  # A ground cast's proxy at its caster or at no unit lands at the same point (its own
  # target-placed telegraphs are drawn and hit there); one at a unit is aimed at that unit.
  # A proxy at the cast's field unit (Spell.FieldUnit) lands at its point too, and names the unit as
  # its own primary target.
  defp with_ground_position(request, %{field_unit: %{guid: guid} = field}, _unit)
       when :erlang.map_get(:target_id, request) == guid,
       do: Map.merge(request, %{ground_position: field.position, field_unit: field})

  defp with_ground_position(request, %{ground_position: {_, _, _} = point}, unit) do
    if Map.get(request, :target_id, 0) in [0, unit.guid],
      do: Map.put_new(request, :ground_position, point),
      else: request
  end

  defp with_ground_position(request, _cast, _unit), do: request

  # A creature's warning on its target is often followed by a spell it proxies at execution that
  # carries the same TelegraphDamage and the damage (Girrok's Hurl Boulder 45260 -> 58752). That
  # spell must land where the warning was drawn, not where the target has stepped to since.
  defp with_drawn_telegraphs(request, %{telegraphs: [_ | _] = telegraphs} = cast, %{type: :creature}) do
    case Enum.filter(telegraphs, &laid_at_target?(&1.telegraph_damage, cast.spell4)) do
      [] ->
        request

      drawn ->
        request = request |> Map.put(:drawn_telegraphs, drawn) |> shown_where_drawn(drawn, cast)

        case Map.get(cast, :start_positions) do
          [_, %{unit_id: guid, position: at, yaw: yaw}] ->
            # (rows of its own at that target face as the warning did, not as the target has turned since: Tri-Shot
            # 39037 -> 74369, whose outer circles lie 8 m to each side)
            request = if Map.get(request, :target_id) == guid, do: Map.put(request, :target_yaw, yaw), else: request
            Map.put(request, :drawn_at, %{guid: guid, position: at, yaw: yaw})

          _ ->
            request
        end
    end
  end

  defp with_drawn_telegraphs(request, _cast, _unit), do: request

  # That spell has the client draw its circle there too (`drawn_at/3`, `creature_aim/4`), when all its rows at the
  # target are the warning's: the Warbot's Missile Swarm 38589 -> 38625. One with rows of its own lands there as well when it
  # has no cast time and the client left the warning in its place: Tri-Shot 39037 -> 74369, Marauder Mortar 46782 -> 52767.
  # With one, it is a warning of its own.
  defp shown_where_drawn(%{target_id: id} = request, drawn, %{target_id: id, target_position: {_, _, _} = warned} = cast) do
    with {:ok, spell4} <- Store.get(:spells, request.spell4_id),
         [_ | _] = own <- Enum.filter(Store.get_spell4_telegraphs(spell4.id), &laid_at_target?(&1, spell4)),
         kept = Enum.map(drawn, & &1.telegraph_damage),
         true <- Enum.all?(own, &(&1 in kept)) or lands_at_once?(spell4, kept, cast) do
      Map.put(request, :target_position, warned)
    else
      _ -> request
    end
  end

  defp shown_where_drawn(request, _drawn, _cast), do: request

  # (a cast that goes with its target has its circles where that is, and so has a warning the client draws on the target, with
  # neither 0x1000 nor 0x4000: Golgox's 56877 -> 76817, Mortar Barrage 51960 -> 52010)
  defp lands_at_once?(spell4, warned, cast) do
    drawn = Enum.reject(warned, &TelegraphRows.hidden?/1)

    (Map.get(spell4, :cast_time) || 0) == 0 and drawn != [] and Enum.all?(drawn, &left_in_place?/1) and not repeats?(cast) and
      not Enum.any?([:turning, :track, :follow_target], &(Map.get(cast, &1, false) == true))
  end

  defp left_in_place?(td), do: Bitwise.band(Map.get(td, :telegraphDamageFlags) || 0, @telegraph_locked) != 0

  # Does the row lie at the target of a creature's cast (`telegraphs/4`)? One with no target flag does for a ground-locked
  # spell and for one at a point.
  defp laid_at_target?(td, spell4) do
    at_target?(td) or
      ((Map.get(td, :targetTypeFlags) || 0) == 0 and
         (ground_locked?(spell4) or Store.spell4_target_type(spell4) == @target_type_ground))
  end

  # Of a cast's own telegraphs, those its parent already drew keep the parent's place and facing.
  defp keep_drawn(telegraphs, nil), do: telegraphs

  defp keep_drawn(telegraphs, drawn),
    do:
      Enum.map(telegraphs, fn t ->
        Enum.find(drawn, t, &(&1.telegraph_damage == t.telegraph_damage))
      end)

  defp at_target?(td),
    do: Bitwise.band(Map.get(td, :targetTypeFlags) || 0, @telegraph_at_target) != 0

  # The unit a cast comes from (a trap, Zone.Traps) is passed on to the casts it proxies.
  defp with_origin_unit(request, %{origin_unit: %{} = origin}),
    do: Map.put_new(request, :origin_unit, origin)

  defp with_origin_unit(request, _cast), do: request

  # A proxy scheduled *before* its parent spell's ForcedMove (Gate 34355's stun proxy 30436 at 140 ms
  # against the ForcedMove at 200 ms) hits along the path the dash crosses. The caster's client makes the
  # dash the moment Gate goes off and sends its new position, so the proxy's own execution would place its
  # telegraphs at the landing point: the proxy takes the caster's place and facing as the parent went off.
  # A proxy at or after the ForcedMove (Leap 43051's landing hit 43046 at 700 ms) is placed where the
  # caster then stands, as before.
  defp with_pre_move_origin(request, spell4, unit, proxy_delay_ms, now) when proxy_delay_ms > 0 do
    move_at =
      spell4.id
      |> Store.get_spell4_effects()
      |> Enum.find_value(fn effect ->
        if Map.get(effect, :effectType) == @effect_forced_move,
          do: Map.get(effect, :delayTime) || 0
      end)

    if is_integer(move_at) and proxy_delay_ms < move_at,
      do: Map.put(request, :pre_move_origin, %{position: unit.position, yaw: yaw(unit), at: now}),
      else: request
  end

  defp with_pre_move_origin(request, _spell4, _unit, _proxy_delay_ms, _now), do: request

  # A landing farther than this (metres) beside the pressed path is not on it. A run to the side takes the caster 2.7 m
  # off it in the 390 ms of `@walked_at_most`.
  @beside_path 3.0

  # The proxy's telegraphs placed where the caster stood and faced when the parent went off. The dash
  # rectangle (damageShapeEnum 7) is cut to how far along it the client has landed, when it has already reported
  # the dash, so a blink that stopped at a wall stuns nothing past the wall. The path stays whole for a caster whose
  # client has not reported a blink since (a run is none: cut to a step of it, Gate stunned nobody when it was
  # pressed on the move, GitHub #1230), and for one who landed beside it: turned just before the blink, the client
  # went another way, which says nothing about a wall on this one. So does one who is hardly ahead of the press: the
  # server moved the player meanwhile (a pull), and the next report is a long step back.
  defp pre_move_telegraphs(spell4, unit, %{position: origin, yaw: origin_yaw, at: pressed}, ground, blinked) do
    placed =
      unit
      |> Map.merge(%{position: origin, rotation: {origin_yaw, 0.0, 0.0}})
      |> then(&telegraphs(spell4, &1, ground))

    with {at, landing} when at >= pressed <- blinked,
         {ahead, beside} when ahead > @walked_at_most and abs(beside) <= @beside_path <- along(origin, origin_yaw, landing) do
      Enum.map(placed, &clamp_to_traveled(&1, ahead))
    else
      _ -> placed
    end
  end

  # How far `position` lies ahead of `origin` along `yaw`, and how far beside that line, in the plane.
  defp along({ox, _, oz} = origin, yaw, {x, _, z}) do
    {ax, _, az} = Telegraph.point_for_telegraph(origin, yaw + :math.pi() / 2, 1.0)
    {(x - ox) * (ax - ox) + (z - oz) * (az - oz), (x - ox) * (az - oz) - (z - oz) * (ax - ox)}
  end

  defp clamp_to_traveled(%Telegraph{telegraph_damage: %{damageShapeEnum: 7} = td} = t, traveled) do
    z_offset = (Map.get(td, :zPositionOffset) || 0) / 1
    length = (Map.get(td, :param02) || 0) / 1
    %{t | telegraph_damage: Map.put(td, :param02, max(0.0, min(length, traveled - z_offset)))}
  end

  defp clamp_to_traveled(t, _traveled), do: t

  defp field_origin(%{position: {_, _, _} = position} = unit), do: %{position: position, yaw: yaw(unit)}
  defp field_origin(_unit), do: nil

  # A player's Multiphase or channeled cast keeps its field rows (targetTypeFlags 0x8) where it began, in every
  # phase or pulse: the client draws them at the spell's field position (`@telegraph_at_field`), which our
  # ServerSpellStart gives as the caster's place and facing then. Tier 8 Bum Rush (58512) Snares along
  # its 20 m rush with four 5 m segments, one per phase, 0 to 15 m ahead of the start, and moves the
  # caster in the first of them: placed at the caster again, the other three lay past the landing point.
  # A channel's pulses are the same: Annihilation's field (41624) stands where the Medic cast it.
  # Rows on the caster (0x1) or on a target (0x2) are placed at each execution, as before.
  defp field_rows_at_origin(telegraphs, spell4, %{kind: kind, field_origin: %{} = origin}, unit, placement)
       when kind in [:multiphase, :channel] do
    began = placed_at(unit, origin)

    telegraphs
    |> Enum.zip(telegraphs(spell4, began, placement))
    |> Enum.map(fn {now, at_origin} ->
      if Map.get(now.telegraph_damage, :targetTypeFlags) == @telegraph_at_field or once_per_cast_line?(spell4),
        do: at_origin,
        else: now
    end)
  end

  defp field_rows_at_origin(telegraphs, _spell4, _cast, _unit, _placement), do: telegraphs

  defp placed_at(unit, origin), do: Map.merge(unit, %{position: origin.position, rotation: {origin.yaw, 0.0, 0.0}})

  # The caster as a Go's InitialPositions name it. The client draws the lane of a line that stays where the dash
  # began (`@once_per_cast_lines`) at that position: its drawn row 1304 has telegraphDamageFlags 0x1000 without
  # 0x4000 (see `initial_position/1`), and by the first Go the dash has put the unit at its landing point.
  # A player's channel that is a standing field (`standing_field?/1`) names where it began too: the client lays a new
  # copy of the field's visual at that position on every pulse, so the caster's present place strewed them along the way.
  defp line_start(%{type: :player} = unit, spell4, %{kind: :channel, field_origin: %{} = origin}),
    do: if(standing_field?(spell4), do: placed_at(unit, origin), else: unit)

  defp line_start(unit, spell4, %{field_origin: %{} = origin}),
    do: if(once_per_cast_line?(spell4), do: placed_at(unit, origin), else: unit)

  defp line_start(unit, _spell4, _cast), do: unit

  # Projected Spirit's line heal (Spell4Base 22180: 36696 and its tiers), "Dash forward, restoring ... health to
  # yourself and $(spell=36696.aoeTc) allies" (GitHub #2911). The ability casts it as it moves the Esper 25 m, and it
  # runs along the dash: phases 0 to 3 have the hidden segments 1-6, 6-11, 11-16 and 16-25 m ahead, 200 ms apart, and
  # phase 4 has only the drawn lane, 1-25 m, over all of them. Placed at the Esper again in each phase, as rows on the
  # caster (targetTypeFlags 0x1) are, they lay past the landing point and nobody on the way was healed; and a unit in
  # a segment was healed again by the lane. So its rows stay where the dash began, and one cast takes a unit once and
  # at most its AoE target count of allies in all (`:reached`, `AoeTargets.limit/4`). No other live player spell has
  # a Multiphase line on its caster that is cast with a dash. (Its Proxy row casts at three units a phase, `proxy_limit/1`;
  # who is left over in a segment is taken by the lane.)
  @once_per_cast_lines [22_180]

  defp once_per_cast_line?(%{base_spell_id: base}), do: base in @once_per_cast_lines
  defp once_per_cast_line?(_spell4), do: false

  # A Subdue (CCState 24) keeps the point its cast chose for the dropped weapon (Zone.SubdueHooks).
  defp with_subdue_at(%{cc_state: 24} = aura, {_, _, _} = at), do: Map.put(aura, :subdue_at, at)
  defp with_subdue_at(aura, _at), do: aura
  # A cast at a point of a ProxyLinearAE line (`proxy_point`) places its telegraphs there, facing
  # along the line, as if cast from that point; any other cast places them at its caster. So does the field a trap
  # lays (`Zone.Traps.request/2`), at the trap, facing as it does.
  defp placed_unit(unit, %{proxy_point: %{position: {_, _, _} = position, yaw: yaw}}) do
    rotation =
      case Map.get(unit, :rotation) do
        {_, pitch, roll} -> {yaw, pitch, roll}
        _ -> {yaw, 0.0, 0.0}
      end

    Map.merge(unit, %{position: position, rotation: rotation})
  end

  defp placed_unit(unit, _cast_or_request), do: unit

  # ... and, of a creature's, by which spell it was cast, which may draw what it strikes with (`telegraphs/3`).
  defp drawing_unit(unit, cast_or_request), do: unit |> placed_unit(cast_or_request) |> with_parent(cast_or_request)

  defp with_parent(%{type: :creature} = unit, %{parent_spell4_id: id}) when is_integer(id) and id > 0,
    do: Map.put(unit, :cast_by_spell, id)

  defp with_parent(unit, _cast_or_request), do: unit

  defp point_of(%{proxy_point: %{position: {_, _, _} = position}}), do: position
  defp point_of(_request), do: nil

  # telegraphDamageFlags 0x4000: the client draws the row only at a TelegraphPositions entry.
  @telegraph_at_sent_position 0x4000

  # Is the spell a field that stands where it was cast: are all its rows field rows (targetTypeFlags 0x8) that the
  # client draws only where the server says (0x4000)? Of the players' channels, Annihilation's field alone (Spell4Base
  # 25820, every tier).
  defp standing_field?(spell4) do
    rows = Store.get_spell4_telegraphs(spell4.id)
    rows != [] and Enum.all?(rows, &at_sent_field_position?/1)
  end

  defp standing_field(spell4, unit, placement),
    do: if(standing_field?(spell4), do: telegraphs(spell4, unit, placement), else: [])

  defp at_sent_field_position?(td),
    do: at_field?(td) and Bitwise.band(Map.get(td, :telegraphDamageFlags) || 0, @telegraph_at_sent_position) != 0

  # The client looks up the entry of a row it draws only at one (telegraphDamageFlags 0x4000) by row and unit: unit 0 for
  # a field row (targetTypeFlags 0x8; an entry with any other unit is not found and the row is not drawn; WildStar64.exe
  # 0x140547091 and 0x140547111), else the unit of an InitialPosition whose TargetFlags share a bit with the row's
  # targetTypeFlags, 0x2 for a row with none (0x140547394 to 0x1405473c3). `positions` are the InitialPositions of the
  # same packet.
  defp telegraph_position(%BezgelorCore.Telegraph{} = t, unit, positions) do
    td = t.telegraph_damage

    %{
      telegraph_id: td.id,
      attached_unit_id: if(at_sent_field_position?(td), do: 0, else: placed_at_unit(td, unit, positions)),
      position: t.position,
      yaw: t.yaw
    }
  end

  defp placed_at_unit(td, unit, positions) do
    wanted =
      case Map.get(td, :targetTypeFlags) || 0 do
        0 -> @initial_primary_target
        flags -> flags
      end

    Enum.find_value(positions, unit.guid, fn position ->
      flags = Map.get(position, :target_flags, @initial_caster + @initial_primary_target)
      if Bitwise.band(flags, wanted) != 0, do: position.unit_id
    end)
  end

  # ServerSpellGo's TelegraphPositions. A player's channeled cast lists none: the client already
  # draws the channel's telegraphs on the caster, moving with them, and a Go that named positions
  # left a second, fixed copy where the first pulse went off for the rest of the channel (player
  # report, 2026-12-01: one telegraph stood where the cast began while the one doing the damage,
  # placed at each pulse from where the player then was, followed them). Creatures', and players'
  # other casts, keep them. (A channel that is a standing field has them in its start, and the client
  # keeps those for the life of the cast: a Go only adds entries, 0x14053e7a0.)
  # A cast with `draw_telegraphs: false` lists none either.
  defp go_telegraph_positions(telegraphs, cast, unit, positions) do
    cond do
      Map.get(cast, :draw_telegraphs, true) == false ->
        []

      Map.get(unit, :type) == :player and Map.get(cast, :kind) == :channel ->
        []

      true ->
        Enum.map(telegraphs, &telegraph_position(&1, unit, positions))
    end
  end

  # Yaw is the first rotation component (as the client sends it in SetRotation).
  defp yaw(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_), do: 0.0

  # The flights of a vehicle's rockets (`Missile.served_speed/1`), one for each unit hit but the pilot. No other cast
  # names one: a Go of any other spell is what it was.
  defp missile_infos(%{position: from} = unit, spell4, targets) do
    speed = Missile.vehicle_speed(unit, spell4.id)

    if speed,
      do:
        for(
          %{unit: %{guid: guid, position: to}} <- targets,
          guid != unit.guid,
          do: %{from: from, to: to, target_id: guid, travel_ms: round(BezgelorCore.AI.distance(from, to) / speed * 1000)}
        ),
      else: []
  end

  # A pilot inside a remote-controlled probe (`Quest.RemoteProbes`) or a Flank Tank (`Quest.FlankTanks`) is not seen;
  # the vehicle is (`:shown_as`, its guid). What the client plays on the caster, Clone's beam or Create Projection's
  # hologram, it plays on the unit the packets name, so those of the spells `Zone.Mounts.shown_spells/1` lists name the
  # vehicle, as the recordings show it. The server's own bookkeeping keeps the player, and so do the player's other
  # spells, whose buffs outlive the ride.
  defp as_shown(packet, %{shown_as: {probe, spells}, guid: guid}, spell4_id) do
    if spell4_id in spells, do: name_probe(packet, guid, probe), else: packet
  end

  defp as_shown(packet, _unit, _spell4_id), do: packet

  defp name_probe(packet, guid, probe) do
    swap = &if(&1 == guid, do: probe, else: &1)
    each = fn list, key -> Enum.map(list, &Map.update!(&1, key, swap)) end

    Enum.reduce(
      [
        caster_id: swap,
        primary_target_id: swap,
        initial_positions: &each.(&1, :unit_id),
        telegraph_positions: &each.(&1, :attached_unit_id),
        target_infos: &each.(&1, :unit_id)
      ],
      packet,
      fn {field, change}, packet ->
        if is_map_key(packet, field), do: Map.update!(packet, field, change), else: packet
      end
    )
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  # A ServerSpellGo entry's TimeRemaining: the effect's own time; -1 for one that lasts until removed
  # (`AuraEffects.lasting?/1`). An instant effect (a RavelSignal, a hit) carries the longest time
  # of its target's entries, or -1 beside an effect that lasts until removed. The client times a
  # buff by the unsigned maximum of its entries, so a -1 beside a timed effect left the buff with no
  # time (Kick's Knockdown): docs/research/2026-12-06-buff-time.md. An entry of 0 there does not take
  # the buff off (docs/research/2026-12-28-instant-cut-beside-buff.md); the target's time is kept for
  # these rows because it is what was seen to work in the client.
  # On a target with nothing timed or lasting (`longest` is `:none`: a hit alone) it gets 0, so the
  # client's record of the spell there ends at once. A -1 kept the spell on the unit until removed,
  # which nothing removes: every foe Chill's hit (43609) took kept a "Chill" debuff, and the foe its
  # snare (43612) took showed two (#1784).
  # An instant cooldown change (ModifySpellCooldown) gets 0 even beside a buff: with a time the client keeps the row on
  # its list of lasting changes (0x14046b812), and so shortened the cooldowns that started during the buff, and a
  # running recharge once for every copy of the buff. The buff keeps the time of its other rows.
  defp time_remaining(e, longest) do
    cond do
      Map.get(e, :time_remaining, -1) > 0 -> e.time_remaining
      BezgelorWorld.Spell.AuraEffects.lasting?(e.entry) -> -1
      Map.get(e.entry, :effectType) == @effect_modify_spell_cooldown -> 0
      longest == :none -> 0
      longest > 0 -> longest
      true -> -1
    end
  end

  # An entry the server keeps on the unit: a lasting effect, or one with a time of its own (an aura
  # with no duration carries -1). A hit, a RavelSignal and the like carry none.
  defp lasting_entry?(e),
    do: Map.has_key?(e, :time_remaining) or BezgelorWorld.Spell.AuraEffects.lasting?(e.entry)
end
