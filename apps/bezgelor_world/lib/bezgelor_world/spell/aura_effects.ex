defmodule BezgelorWorld.Spell.AuraEffects do
  @moduledoc """
  Lasting effects and the effects that act on auras, run by
  `BezgelorWorld.Spell.Caster` on each selected target (as
  `BezgelorWorld.Spell.SupportEffects`). NexusForever has none of these
  beyond packet models; each is designed from the client tables (see
  docs/research/2026-10-10-spell-effects.md for the evidence per type).

  **Lasting** (an aura on the target, `{:apply_aura, guid, aura}`, listed in
  ServerSpellGo with its TimeRemaining so the client shows the buff):
  durationTime ms, or until removed when durationTime is 0 and the effect's
  flags have 0x2 (8,694 UnitPropertyModifier, 3,390 Fluff and 2,637 Proc rows
  are like that: stance passives, toggles such as Spell Surge's buff).

    * CCStateSet (4), UnitPropertyModifier (11), Fluff (17), as before; CC
      is blocked by interrupt armor (`BezgelorWorld.Spell.InterruptArmor`) and
      takes dataBits03 points of it. Daze (23) does not land on a unit under a spell
      of Spell4Group 338 (`daze_immune?/1`: the AMPs Unyielding and Balanced).
      (Creature2.ccStateImmunitiesFlags isn't extracted yet: no immunities.)
    * Heal (10) and Proxy (26) with a tickTime: a HoT (Mending Probes) and a
      periodic proxy (Volatile Injection's Volatility gain, the Juggernaut
      stance): `periodic` with kind `:heal` / `:proxy`, run by
      `BezgelorWorld.Spell.Caster.periodic_tick/3`. A periodic Proxy casts
      dataBits01 each tick (dataBits00, when set, is cast once as usual).
    * Proc (14): `proc` (dataBits00 the trigger, 01 the spell cast, 02 the
      chance as a float, 04 the window in ms and 05 the firings it allows in it,
      06 a condition on the proc's target, 07 and 08 the spells that set it off,
      09 a condition on the holder); see `BezgelorWorld.Spell.Procs`.
    * ModifyInterruptArmor (52): `interrupt_armor` dataBits00 points.
    * ModifySpell (55), the verified rows only, on the caster: `spell_mod` (the row), which changes
      the cast time, cooldown and costs of the spells it selects (`Spell.SpellModification`).
      ModifySpellEffect (56) the same way, for the duration and dataBits of the effect rows it selects.
    * ModifySpellCooldown (73): `cooldown_mod` changes matching personal and
      shared cooldowns as they start, as well as updating running timers on application.
    * SpellEffectImmunity (79): `effect_immunity` dataBits00, the SpellEffectType the
      holder is immune to (229 rows: 8 Damage in "Boss Immunity - Immune to Damage" and the
      tutorial's "Turret Immune" 85474, 4 CCStateSet in "Immune to CCStates", 3 ForcedMove
      in "Immune to Force Move", 2 SpellCounter in "Immune to Spell Counter (Interrupt)").
      `Spell.Caster` leaves an immune unit out of such rows from other casters.
    * SpellImmunity (32): `spell_immunity` `{selector, id}`, the spells the holder is immune
      to: dataBits00 the selector, dataBits01 the id. 0 a Spell4 (Fire Blast 48020, Hazmat
      Protection's Peasant's Pox 31220), 1 a Spell4Base (the mask carriers' Sprint 1316), 2 a
      spell group (Spell4Aura.spell4GroupListId): 2 the knockbacks of "Knockback Immunity", 34
      the stuns and 127 the interrupts of "Boss Interrupt Immunity", 36 the roots of "Immobile
      Counter". `Spell.Caster` leaves an immune unit out of every row of such a spell from
      other casters. The client builds nothing for the type (its effect factory takes the
      default case): designed reading of the columns, from the names.
    * Stealth (83): `stealth: true`, and `breaks_on_damage` when dataBits02 is 0: a hit that
      takes health from a player ends it (`Zone.Instance`). 1 holds through damage: Stealth On
      38784 has a row of each, 83834 (0) without the Assassin AMP 59389 and 95774 (1) with it
      ("taking damage will no longer break you out of Stealth"); Tactical Retreat's 38913
      ("Prevents damage taken from breaking Stealth") and Clone Stealth 61259 ("damage does not
      break Stealth") have 1; Concealment Seal 31473 has 0, and the one text of a "concealing
      sigil" (221029, matched by name) says "taking damage will remove you from stealth".
    * RestedXpDecorBonus (109), the buff of a house's decor: kept so the client shows it; the
      bonus itself is `BezgelorWorld.Zone.HousingBuffs`.
    * RewardPropertyModifier (50), on a player: `reward_bonus` {RewardProperty dataBits00, the
      float dataBits02}; the experience one (1) raises the player's XP gains while it lasts.
    * ReputationModify (37), lasting: `reputation_override` `{faction, amount}` (players:
      `BezgelorWorld.Zone.PlayerAuras.reputation_overrides/1`).
    * FactionSet (9): `faction_set` dataBits00, the Faction2 the unit is of while it lasts
      (players: `BezgelorWorld.Zone.PlayerAuras.faction/1`).
    * AggroImmune (77): `aggro_immune: true` while it has an end (`aggro_immune_row?/1`):
      creatures don't start a fight with a player who holds it
      (`BezgelorWorld.Zone.CreatureCombat.aggro_target/3`).
    * ActionBarSet (23): `action_bar` %{shortcut_set: slot, set_id: dataBits00}, an
      ActionBarShortcutSet the holder's client shows while the aura lasts, in an
      ActionSetLib.CodeEnumShortcutSet slot from dataBits02: 0 the FloatingSpellBar (7), a
      separate bar above the action bar (the quest bars: "Project Fears" 26722 floats on the retail
      recording of Show and Tell, where the VehicleBar slot would hide the action bar); 1 the
      VehicleBar (0), which takes the action bar's place (forms, suits, vehicles and carried things;
      retail recordings of Tower Defender and Making It Snow show it); 2 read as the slot itself, a
      pet mini bar (308, 96 and 1 of the 405 rows), `Zone.PlayerAuras`. 404 of the rows
      last (259 until removed, 145 timed); "Grant Tether" 72904 (Datascape) gives set 420.
    * ChangePlane (133): `planes` {dataBits00, dataBits01}, the plane masks its holder is
      seen in and sees while it lasts, read in the order of ServerPlaneVisibilitySpellSlingerVoid
      (PlanesCanBeSeen, PlanesCanSee; every row has the two equal). Units are in plane 1;
      Void Slip (Spell4Base 37920) and Avatus' Dimensional Rift move to 4, "Add Boss to
      Void" to 5 (both). A player's client is told (`BezgelorWorld.Zone.PlayerAuras`) and draws
      the Void's sky; a creature and a player who share no plane do not reach one another
      (`BezgelorWorld.Planes`). A timed row into the Void (`void_row?/1`) also drops its holder from every
      creature's threat list and gives `aggro_immune: true` while it lasts: Void Slip's tooltip,
      "drops the caster from any creature threat lists", has no ThreatModification row to do it.
    * Visual lasting effects listed for the client: DisguiseOutfit (112),
      Scale (18), ItemVisualSwap (76), FacilityModification (71),
      Disguise (31) and FullScreenEffect (95). A Disguise aura carries `disguise:` the
      Creature2 of its dataBits02, which the zone sends as a player's look
      (`BezgelorWorld.Zone.DisguiseAuras`): the client has no effect object of its own for
      type 31 and draws no new model by itself. On a unit a player used, a timed one also carries
      the display that unit shows (`used_look/4`). The others are client looks: the server
      keeps no display change. ItemVisualSwap: the client's effect factory (0x140718120) builds an effect
      object of its own for type 76 (case 11, vtable 0x140b6df10), so it draws the swap.

  **Acting on auras** (`{:remove_auras, guid, selector, reason, opts}`):

    * SpellForceRemove (80): dataBits00 1 = a spell group
      (Spell4GroupList), 2 = a Spell4, 3 = a Spell4Base; dataBits01 the id
      (Spell Surge's toggle-off removes group 615, its buff).
    * SpellForceRemoveChanneled (51, `{:stop_casts, guid, selector, spell4_id}`): the
      target's casts under way of a Spell4 (dataBits00 2) or Spell4Base (3) stop. A
      partial reading: dataBits02-05 are not read, and a row naming a spell that
      is only an aura removes nothing.
    * SpellDispel (53): up to dataBits01 applications of Spell4Base.spellClass
      dataBits03 (36 BuffDispellable, 38 DebuffDispellable). A player's that takes a
      buff off another unit also gives `{:purge_landed, caster, guid, source}`.
    * CCStateBreak (27): the CC states in the dataBits00 mask.
    * SpellCounter (2): the target's cast stops (`{:interrupt_cast, guid}`).
    * RemoveStealth (84): stealth auras.

  **Other**: ThreatModification (46) drops (mode 2) or scales (Calm's
  mode-0 telegraph rows) the caster's threat on the creature, SummonPet (98,
  `{:summon_pet, caster, effect}`).
  """

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Path.Settler
  alias BezgelorWorld.Spell.AoeTargets
  alias BezgelorWorld.Spell.{CCResilience, DiminishingReturns, InterruptArmor, Prerequisite, PropertyModifiers, SupportEffects, Tether}
  alias BezgelorWorld.Spell.{DesignedLinks, ForcedAction, PersonalSpellModifiers, SpellModification}
  alias BezgelorWorld.Spell.{Auras, Blind, ThreatControl, Transfusion}

  # Scene states a script puts on its players until it takes them off: the client's own flavor
  # spells for a scripted scene. Hycrest's intro: "Transimulator Synchronization" (57750, the
  # adventure hub's: a Fluff row until removed, the green hologram, its persistence a hub quest
  # and zone; 62968, the intro's: DisableCinematic 26 aimed at the player itself) while the
  # Caretaker speaks. The Emissary's blow: "Blackjacked" (28992, Disable for 30 s), which the script ends
  # sooner. A CCState row of one lands on the player that casts it, and no persistence
  # prerequisite takes one off: the script does. Designed (docs/design/designed-values.md).
  @scene_spells [28_992, 57_750, 62_968]

  @effect_vital_modifier 0x01
  @effect_heal_shields 0x76
  @effect_cc_state_set 0x04
  # CCState Taunt 13 and Detaunt 14: they land on a unit immune to crowd control too.
  @cc_taunts [13, 14]
  @effect_heal 0x0A
  @effect_unit_property_modifier 0x0B
  @effect_proc 0x0E
  @decimate_deflect_proc 179_699
  @effect_fluff 0x11
  # UnitStateSet (NexusForever 0x0F, no handler there): a lasting state the client shows as the spell's buff (Wrathbone's
  # Shielded, 76815: dataBits00 22). The state itself is not acted on; the buff is.
  @effect_unit_state_set 0x0F
  # RestedXpDecorBonus (NexusForever 0x6D, no handler there): the buff of a house's decor ("Comfort - Small", 38096). It
  # is kept on the player so the client shows it, with its own text ("Provides a small decor bonus to your rested XP.",
  # Spell4.localizedTextIdCasterIconSpellText); the bonus itself is `Zone.HousingBuffs`.
  @effect_rested_xp_decor_bonus 0x6D
  @effect_scale 0x12
  @effect_item_visual_swap 0x4C
  @effect_proxy 0x1A
  @effect_cc_state_break 0x1B
  @effect_threat_modification 0x2E
  @effect_modify_interrupt_armor 0x34
  @effect_spell_effect_immunity 0x4F
  @effect_spell_immunity 0x20
  @effect_spell_dispel 0x35
  @effect_modify_spell 0x37
  @effect_modify_spell_effect 0x38
  @effect_shield_overload 0x40
  @effect_facility_modification 0x47
  @effect_spell_force_remove 0x50
  @effect_spell_force_remove_channeled 0x33
  @effect_stealth 0x53
  # Stealth spells that also end the holder's fights: "Gadget - Vanish" (Spell4 52608 for the item
  # "Aileron's Veil", ItemSpecial 6347) reads "Causes the Stalker to instantly enter Stealth and
  # drop combat" (texts 473260 and 566301, its stackPriority and primary-target icon text columns).
  # The client's table has no ThreatModification row to do it (its one row is the Stealth 124435),
  # and before #2509 the generic stealth rule dropped it by accident. Listed by id because the text
  # id is in a Spell4 column the server does not load.
  @drops_combat_spells [52_608]
  @effect_action_bar_set 0x17
  @effect_forced_action 0x18
  @effect_threat_transfer 0x2F
  # The one row of "Esper - Pet - Geist - Enrage" (36737): mode 1, 0.75, no duration. The Geist's text prints it.
  @geist_enrage 85_699
  @effect_aggro_immune 0x4D
  @effect_delay_death 0x79
  @effect_unit_property_conversion 0x91
  @effect_disguise 0x1F
  @effect_full_screen_effect 0x5F
  @effect_remove_stealth 0x54
  @effect_summon_pet 0x62
  @effect_disguise_outfit 0x70
  @effect_change_plane 0x85
  # ChangePlane dataBits00: the Void (Void Slip, Dimensional Rift).
  @void_plane 4
  @effect_spell_counter 0x02
  @effect_reward_property_modifier 0x32
  @effect_faction_set 0x09
  @effect_reputation_modify 0x25
  @effect_personal_dmg_heal_mod 0x97
  @effect_modify_spell_cooldown 0x49

  @cc_daze 23
  # Spell4Group of the spells whose holder can't be Dazed (`daze_immune?/1`).
  @daze_immunity_group 338
  @flag_until_removed 0x2
  @translocate BezgelorWorld.Zone.Translocate.tiers()
  # (`own_state/2`)
  @own_states [85_541, 85_548]
  # Spell4.spellDuration 0xFFFFFFFF: no end (31165, a settler aura).
  @endless_duration 0xFFFF_FFFF

  @lasting [
    @effect_cc_state_set,
    @effect_unit_property_modifier,
    @effect_fluff,
    @effect_unit_state_set,
    @effect_rested_xp_decor_bonus,
    @effect_proc,
    @effect_threat_transfer,
    @effect_delay_death,
    @effect_modify_interrupt_armor,
    @effect_spell_effect_immunity,
    @effect_spell_immunity,
    @effect_stealth,
    @effect_aggro_immune,
    @effect_scale,
    @effect_item_visual_swap,
    @effect_facility_modification,
    @effect_disguise_outfit,
    @effect_change_plane,
    @effect_reward_property_modifier,
    @effect_faction_set,
    @effect_action_bar_set,
    @effect_personal_dmg_heal_mod,
    @effect_modify_spell_cooldown
  ]

  @instant [
    @effect_spell_counter,
    @effect_spell_force_remove,
    @effect_spell_force_remove_channeled,
    @effect_spell_dispel,
    @effect_cc_state_break,
    @effect_remove_stealth,
    @effect_threat_modification,
    @effect_summon_pet,
    @effect_reputation_modify
  ]

  @doc "Effect types whose visuals are all the server sends (listed in ServerSpellGo)."
  def visual_types,
    do: [
      @effect_scale,
      @effect_item_visual_swap,
      @effect_facility_modification,
      @effect_disguise_outfit,
      @effect_disguise,
      @effect_full_screen_effect
    ]

  @doc """
  Does this module handle `effect`? Lasting types when they last (a duration,
  or flag 0x2), periodic Heal and Proxy rows, and the instant types.
  """
  @spec handles?(map()) :: boolean()
  # The Explorer's Translocate Beacon: its one row has flag 0x2, but nothing stays on the Explorer. The press itself is
  # the zone's (`Spell.SupportEffects`, `Zone.Translocate`).
  def handles?(%{effectType: @effect_fluff, spellId: id}) when id in @translocate, do: false

  # Nano Field's second-press cost exemption, verified by Build 16042 tooltip 515178.
  def handles?(%{effectType: @effect_modify_spell, id: 188_986, dataBits00: 23_531} = effect),
    do: lasting?(effect)

  # Barrier's five-second Crisis Wave bonus, verified by build 16042 tooltip 640563.
  def handles?(%{effectType: @effect_modify_spell, id: 228_563, dataBits01: 747} = effect),
    do: lasting?(effect)

  # The verified ModifySpell rows (Spell.SpellModification): they change other spells while they last.
  def handles?(%{effectType: @effect_modify_spell, id: id} = effect) when is_integer(id),
    do: lasting?(effect) and SpellModification.row?(id)

  def handles?(%{effectType: @effect_modify_spell_effect, id: id} = effect) when is_integer(id),
    do: lasting?(effect) and SpellModification.row?(id)

  # The verified class rows apply a timed shield disable, not a shield drain.
  def handles?(%{effectType: @effect_shield_overload, id: id, durationTime: duration})
      when (id in [147_229, 176_991, 179_393] or id in 193_409..193_413 or id in 210_212..210_216) and
             is_integer(duration),
      do: duration > 0 and duration < @endless_duration

  # The Geist's Enrage (36737): the one instant ThreatTransfer row a pet casts at its owner (`run/8`).
  def handles?(%{effectType: @effect_threat_transfer, id: @geist_enrage, dataBits00: 1}), do: true

  def handles?(%{effectType: @effect_forced_action} = effect),
    do: lasting?(effect) and ForcedAction.rule(effect) != nil

  def handles?(%{effectType: @effect_unit_property_conversion} = effect),
    do: lasting?(effect) and is_map(PropertyModifiers.conversion_from_effect(effect))

  def handles?(effect) do
    type = Map.get(effect, :effectType, 0)

    cond do
      type in [@effect_heal, @effect_proxy, @effect_vital_modifier, @effect_heal_shields] -> periodic?(effect)
      type == @effect_cc_state_set -> true
      type in [@effect_disguise, @effect_full_screen_effect] -> true
      type == @effect_modify_spell_cooldown -> lasting?(effect) and shortens_cooldown?(effect)
      type in @lasting -> lasting?(effect)
      type in @instant -> true
      true -> false
    end
  end

  @doc """
  Does a ModifySpellCooldown (73) row only ever shorten the cooldowns it meets: mode 0 with a
  multiplier of 1 or less, or mode 2 with a negative delta? Only those are kept on the unit while
  they last (`Spell.CooldownModifier.fold/3`; `docs/design/designed-values.md`, ModifySpellCooldown).
  """
  @spec shortens_cooldown?(map()) :: boolean()
  def shortens_cooldown?(effect) do
    value = SupportEffects.bits_to_float(Map.get(effect, :dataBits03) || 0)

    case Map.get(effect, :dataBits02) || 0 do
      0 -> value >= 0 and value <= 1
      2 -> value < 0
      _ -> false
    end
  end

  @doc "Does this proc check its caster-apply prerequisite at event time?"
  def proc_caster_apply_at_event?(%{effectType: @effect_proc, id: @decimate_deflect_proc}),
    do: true

  def proc_caster_apply_at_event?(_effect), do: false

  # Decimate's On Start listener must survive action-set changes without losing
  # its throttle. Its caster-apply field checks the live bar when a deflect happens.
  defp proc_holder_condition(%{effectType: @effect_proc, id: @decimate_deflect_proc}),
    do: 29_902

  defp proc_holder_condition(effect), do: Map.get(effect, :dataBits09, 0)

  @doc "Does the effect last (a duration, or until removed)?"
  def lasting?(effect),
    do: (Map.get(effect, :durationTime) || 0) > 0 or Bitwise.band(Map.get(effect, :flags) || 0, @flag_until_removed) != 0

  @doc "Is the ChangePlane row a stay in the Void (dataBits00 4) for a time (Void Slip, Dimensional Rift)?"
  @spec void_row?(map()) :: boolean()
  def void_row?(effect),
    do:
      Map.get(effect, :effectType) == @effect_change_plane and Map.get(effect, :dataBits00) == @void_plane and
        (Map.get(effect, :durationTime) || 0) > 0

  @doc """
  Does an AggroImmune (77) row, once bounded by its spell's duration, keep creatures off its
  holder? Only with an end: 51 of the 67 rows last 1 to 60 s (and 62737 has its spell's
  10 s). The other 16 last until removed, and their removers are other spells (the
  SpellForceRemove of 31284 and 75769, a quest's own end) or a vehicle's end (Hycrest's
  "Piloting Security Bot" 49814, which `Zone.Mounts.aggro_immune?/1` stands in for): live, they would leave a player ignored by every creature until a
  zone change. Designed (docs/design/designed-values.md, "AggroImmune").
  """
  @spec aggro_immune_row?(map()) :: boolean()
  def aggro_immune_row?(effect) do
    duration = Map.get(effect, :durationTime) || 0
    duration > 0 and duration < @endless_duration
  end

  @doc "A periodic row: a tickTime and a duration (or until removed)."
  def periodic?(effect), do: (Map.get(effect, :tickTime) || 0) > 0 and lasting?(effect)

  @doc """
  Run `effect` on target `t` (at `index` in `targets`). `acc` is `{targets,
  actions, proxies}` as in `Caster`; returns the updated accumulator.
  """
  def apply(effect, effect_id, t, index, spell4, caster_unit, acc) do
    type = Map.get(effect, :effectType, 0)
    effect = bounded(effect, spell4)

    # Nothing from other players lands on a duellist (Zone.Duels.interferes?/2).
    # The caster's persistence prerequisite is a gate on lasting effects only
    # (Power Charge's 903, in combat): an instant row that carries one still
    # runs, because nothing of it lasts to persist.
    if target_met?(effect, type, t.unit, caster_unit) and
         caster_persistence_holds?(effect, caster_unit) and
         not BezgelorWorld.Zone.Duels.interferes?(t.unit, caster_unit),
       do: run(type, effect, effect_id, t, index, spell4, caster_unit, acc),
       else: acc
  end

  # A row's prerequisite on its target. A crowd control that lands only where there is none (Restraint's root, 29553)
  # takes the place of one that is ending (`Auras.cc_ending/2`): refused, the unit would be free until the field's next
  # pulse and then be held once more. One that asks for a state (the Ice Witch's Glaciate wants a root, 4016) finds it to its end.
  defp target_met?(effect, type, unit, caster) do
    id = Map.get(effect, :prerequisiteIdTargetApply, 0)
    Prerequisite.met?(id, unit, caster) or (type == @effect_cc_state_set and met_without_ending?(id, unit, caster))
  end

  defp met_without_ending?(id, %{cc_ending: [_ | _] = ending, cc_states: states} = unit, caster),
    do: Prerequisite.met?(id, %{unit | cc_states: states -- ending}, caster)

  defp met_without_ending?(_id, _unit, _caster), do: false

  @doc """
  A lasting cooldown reduction is kept only while its aura gates hold.
  SupportEffects still applies the instant change when the aura is gated.

  Any other row with an end (one that sets a cooldown: Rapid Fire's reset of its shared cooldown for 8 s) is held
  without a `:cooldown_mod`: no cooldown that starts reads it, but it keeps its cast on the holder for its time. The
  client counts the buff down by its longest row, and lost it with the cast's shorter ones.
  """
  def cooldown_aura(effect, effect_id, t, spell4, caster, modifier) do
    effect = bounded(effect, spell4)

    extra =
      cond do
        handles?(effect) -> %{cooldown_mod: modifier}
        (Map.get(effect, :durationTime) || 0) > 0 -> %{}
        true -> nil
      end

    if extra != nil and
         Prerequisite.met?(Map.get(effect, :prerequisiteIdTargetApply, 0), t.unit, caster) and
         caster_persistence_holds?(effect, caster) and
         not BezgelorWorld.Zone.Duels.interferes?(t.unit, caster) do
      aura(effect, effect_id, spell4, caster, extra)
    end
  end

  @doc """
  `info`, a ServerSpellGo entry of `effect`, with the TimeRemaining of a lasting row: its duration (`bounded/2`), or
  -1 when it lasts until removed. An instant row's entry is left without one.
  """
  @spec timed(map(), map(), map()) :: map()
  def timed(info, effect, spell4) do
    effect = bounded(effect, spell4)
    if lasting?(effect), do: Map.put(info, :time_remaining, time_of(Map.get(effect, :durationTime))), else: info
  end

  @doc """
  An until-removed effect (flag 0x2, no durationTime) of a spell with a
  duration of its own (Spell4.spellDuration: the Aura cast method's fields,
  Nullifier's 6 s field) lasts that long; only spells without one (stance
  passives, toggles) last until removed. The caster bounds the periodic
  Damage rows of such fields the same way (Telekinetic Storm's 7 s).

  A Settler improvement's spell is cast again and again on whoever is near
  (`BezgelorWorld.Path.Settler`): its effects hold from one cast to the next
  (`Settler.hold_ms/0`) and end when the player leaves or the improvement
  ends. Its AggroImmune row is not taken in (`aggro_immune_row?/1`).

  The mark a quest's ability leaves on the unit it uses, which keeps the same ability off that unit, ends with what
  the ability does to it (`own_mark?/2`).
  """
  @spec bounded(map(), map()) :: map()
  def bounded(effect, spell4) do
    spell_duration = Map.get(spell4, :duration) || 0

    cond do
      (Map.get(effect, :durationTime) || 0) != 0 or
          Bitwise.band(Map.get(effect, :flags) || 0, @flag_until_removed) == 0 ->
        effect

      own_mark?(effect, spell4) ->
        until_the_unit_is_free(effect, spell4)

      spell_duration in [0, @endless_duration] and
          Map.get(effect, :effectType) != @effect_aggro_immune and
          Settler.held_spell?(Map.get(spell4, :id)) ->
        Map.put(effect, :durationTime, Settler.hold_ms())

      spell_duration > 0 ->
        Map.put(effect, :durationTime, spell_duration)

      true ->
        effect
    end
  end

  # A quest ability's Fluff row that lies on the unit it uses until removed, when the ability's own target condition
  # refuses a unit that wears it (Toss Jetpack 43968 of 7880 and 7881, row 137955 and Prerequisite 23607). Nothing in the
  # tables takes the row off again: left on, the first player's use kept the unit from everybody else (GitHub #4034). Only
  # for a unit the ability uses up: that player does not see it again, and it must be there for the next. Punch Hooligans
  # 29093 of "Last Man Standing" 5026 (row 108409, Prerequisite 7162) has a script that takes the hooligan away and back.
  defp own_mark?(%{effectType: @effect_fluff, targetFlags: 2} = effect, %{id: spell4_id}) do
    casting = BezgelorData.Store.get_spell4_casting(spell4_id)
    condition = Map.get(casting, :prerequisiteIdTargetCast)

    # (a spell with a script of its own leaves its unit to that: `Scripts.BarHooligans`)
    Prerequisite.refuses_mark?(condition, spell4_id, Map.get(effect, :id)) and
      BezgelorWorld.Script.Registry.lookup(:spell, spell4_id) == [] and
      BezgelorWorld.Quest.ZoneAbilities.objectives_of(spell4_id) != [] and
      BezgelorWorld.Quest.ZoneAbilities.spends_unit?(spell4_id)
  end

  defp own_mark?(_effect, _spell4), do: false

  # The row ends when the last timed row of its spell on the unit does (43968: 5000 + 20,000 ms after the cast). A spell
  # without one leaves it as it is.
  defp until_the_unit_is_free(effect, %{id: spell4_id}) do
    delay = Map.get(effect, :delayTime) || 0

    ends =
      for %{targetFlags: 2, durationTime: ms} = row when is_integer(ms) and ms > 0 <-
            BezgelorData.Store.get_spell4_effects(spell4_id),
          do: (Map.get(row, :delayTime) || 0) + ms

    case Enum.max(ends, fn -> 0 end) - delay do
      ms when ms > 0 -> Map.put(effect, :durationTime, ms)
      _ -> effect
    end
  end

  # -- lasting --------------------------------------------------------------------

  defp run(@effect_cc_state_set, effect, effect_id, t, index, spell4, caster, acc) do
    cc = Map.get(effect, :dataBits00, 0)
    used? = used_unit_cc?(t, effect, spell4, caster)
    held? = used? and (Map.get(effect, :durationTime) || 0) == 0
    effect = if held?, do: until_other_rows_end(effect, spell4), else: effect

    cond do
      # A creature's crowd control on itself (its Moment of Opportunity,
      # Vulnerability, Zone.CombatHooks) lands; so does a row aimed at the caster alone
      # (`own_cc?/4`: the player who enters the XAS Retrofitted Cannon is Disabled for the
      # countdown) and a row of a unit's own activate spell on the unit a player used
      # (`used_unit_cc?/4`: the Pugilist knocked down) and a row of a player's area spell on the units its
      # own target group names (`group_cc?/4`: a snowball); otherwise CC needs a hostile target.
      not hostile?(t.unit, caster) and not self_cc?(t.unit, caster) and not used? and
          not own_cc?(t, effect, spell4, caster) and not scene_cc?(t, caster, spell4) and
          not group_cc?(t, effect, spell4, caster) ->
        acc

      InterruptArmor.interrupt?(cc) and InterruptArmor.blocks?(t.unit) ->
        # Blocked: the row's points of interrupt armor go instead (the target's
        # SpellGo entry is left out, so the client shows no CC).
        {targets, actions, proxies} = acc
        hit = {:interrupt_armor_hit, t.unit.guid, caster.guid, spell4.id, cc, InterruptArmor.points(effect)}
        {targets, actions ++ [hit], proxies}

      # Immune to crowd control (a script's `cc_immune`: Wrathbone): an interrupting state that got past the armor
      # interrupts his cast, which earns his Moment of Opportunity, and is not shown; nothing else lands. A Kick laid
      # him down and a Grapple rooted and pulled him; the reference videos show only the Moment of Opportunity's
      # standing pose (a tester, 2026-12-11). A Taunt and a Detaunt always land, through this and through interrupt
      # armor: they say whom he fights, they do not control him (a tester, 2026-12-15).
      Map.get(t.unit, :cc_immune?, false) and cc not in @cc_taunts and not self_cc?(t.unit, caster) ->
        if InterruptArmor.interrupt?(cc), do: add_action(acc, {:interrupt_cast, t.unit.guid}), else: acc

      # Immune to Daze: the state does not land; the spell's other rows do.
      cc == @cc_daze and daze_immune?(t.unit) ->
        acc

      lasting?(effect) ->
        # A Tether holds the unit to its anchor (Spell.Tether).
        extra =
          if cc == Tether.cc_state(),
            do: %{cc_state: cc, tether: Tether.for_effect(effect, caster)},
            else:
              cc
              |> snare_share(effect)
              |> Map.merge(ThreatControl.aura_fields(cc, effect))
              |> Map.merge(Blind.aura_fields(cc, effect))
              |> Map.put(:cc_state, cc)

        extra = if held?, do: Map.put(extra, :client_holds, true), else: extra
        extra = if outlives_removal?(effect), do: Map.put(extra, :outlives_removal, true), else: extra

        # The holder's CC resilience shortens it and its CC Duration Modifier can lengthen it
        # (Spell.CCResilience); with nothing of it left the state does not land.
        # (A state a player puts on itself is not shortened by its own resilience.)
        aura = aura(effect, effect_id, spell4, caster, extra)

        aura =
          if own_cc?(t, effect, spell4, caster) or scene_cc?(t, caster, spell4),
            do: aura,
            else: CCResilience.scale(aura, t.unit)

        case aura do
          nil ->
            acc

          aura ->
            # Every state is listed with the time it holds, not its row's: the client times the buff's icon, the
            # crowd-control bar and the Stun breakout by this effect's SpellGo time, which replaces its own table's
            # (0x1405d6880), and no later message shortens the icon (ServerSpellUpdateEffectDuration, 0x14053f620,
            # keeps the longer time). A Taunt or Detaunt the zone will shorten or refuse as it lands
            # (Spell.DiminishingReturns, `cc_next`) is listed shortened, or not at all.
            acc =
              case DiminishingReturns.expected(aura, t.unit) do
                :refused -> acc
                duration -> listed(acc, t, index, effect, effect_id, duration)
              end

            acc
            |> add_action({:apply_aura, t.unit.guid, aura})
            |> cc_move(cc, effect, effect_id, t, spell4)
        end

      # An instant CC (no duration: Interrupt 22, the Pull 18 of a grab): it
      # interrupts the target's cast when it is an interrupting state.
      InterruptArmor.interrupt?(cc) ->
        acc
        |> listed(t, index, effect, effect_id)
        |> add_action({:interrupt_cast, t.unit.guid})
        |> cc_move(cc, effect, effect_id, t, spell4)
        |> position_switch(cc, effect, t, caster)

      true ->
        acc |> listed(t, index, effect, effect_id) |> cc_move(cc, effect, effect_id, t, spell4)
    end
  end

  defp run(@effect_unit_property_modifier, effect, effect_id, t, index, spell4, caster, acc) do
    modifier = PropertyModifiers.from_effect(effect, caster)
    lasting(effect, effect_id, t, index, spell4, caster, acc, %{modifier: modifier})
  end

  # A VitalModifier with a tickTime (the Medic's Energize: +1 Actuator every
  # 2 s for 8 s): each tick changes the holder's vital. Listed with its time as
  # any lasting effect: the client makes a unit's buff from the times of the
  # cast's entries for it and none when they are all 0 (0x140717990), so a spell
  # with no other lasting row (the Stalker's Follow Up, 60868) showed no icon.
  defp run(@effect_vital_modifier, effect, effect_id, t, index, spell4, caster, acc),
    do:
      lasting(effect, effect_id, t, index, spell4, caster, acc, %{
        periodic: periodic(:vital, effect, spell4, caster)
      })

  # HealShields with a tickTime (the Juggernaut stance's shield regeneration).
  defp run(@effect_heal_shields, effect, effect_id, t, index, spell4, caster, acc) do
    if SupportEffects.resource_healable?(t.unit, caster),
      do:
        lasting(effect, effect_id, t, index, spell4, caster, acc, %{
          periodic: periodic(:heal_shield, effect, spell4, caster)
        }),
      else: acc
  end

  defp run(@effect_heal, effect, effect_id, t, index, spell4, caster, acc) do
    if SupportEffects.healable?(t.unit, caster),
      do: lasting(effect, effect_id, t, index, spell4, caster, acc, %{periodic: periodic(:heal, effect, spell4, caster)}),
      else: acc
  end

  defp run(@effect_proxy, effect, effect_id, t, _index, spell4, caster, acc) do
    spell = Map.get(effect, :dataBits01, 0)
    {targets, actions, proxies} = acc

    # dataBits00, when set, is cast once now as any proxy.
    proxies =
      case Map.get(effect, :dataBits00, 0) do
        0 ->
          proxies

        now_spell ->
          target = if t.unit.guid == caster.guid, do: %{}, else: %{target_id: t.unit.guid}
          proxies ++ [Map.merge(%{spell4_id: now_spell, proxy_effect_id: effect_id}, target)]
      end

    if spell > 0 do
      periodic =
        periodic(:proxy, effect, spell4, caster)
        |> Map.put(:spell4_id, spell)
        # A pulse on its caster (`Caster.pulse_targets/4`): each tick takes the units round it.
        |> then(&if(Map.get(effect, :pulse), do: Map.put(&1, :pulse, true), else: &1))

      # Not listed in ServerSpellGo (proxies aren't, NexusForever SendSpellGo).
      aura = aura(effect, effect_id, spell4, caster, %{periodic: periodic})
      {targets, actions ++ [{:apply_aura, t.unit.guid, aura}], proxies}
    else
      {targets, actions, proxies}
    end
  end

  defp run(@effect_proc, effect, effect_id, t, index, spell4, caster, acc) do
    proc = %{
      trigger: proc_trigger(Map.get(effect, :dataBits00, 0), spell4),
      spell4_id: Map.get(effect, :dataBits01, 0),
      chance: float(Map.get(effect, :dataBits02, 0), 1.0),
      target: Map.get(effect, :dataBits03, 0),
      cooldown_ms: Map.get(effect, :dataBits04, 0),
      times: Map.get(effect, :dataBits05, 0),
      window_at: nil,
      fired: 0,
      target_condition: Map.get(effect, :dataBits06, 0),
      filter: proc_filter(Map.get(effect, :dataBits07, 0), Map.get(effect, :dataBits08, 0), effect.id),
      holder_condition: proc_holder_condition(effect)
    }

    # A row whose proc the zone keeps on the allies round the holder (`Caster` `ally_listener_row/2`,
    # `Zone.AllyListeners`) does not listen on the holder itself.
    extra =
      if Map.get(effect, :ally_listener),
        do: %{ally_listener: %{proc: proc, spell4: spell4}},
        else: %{proc: proc}

    lasting(effect, effect_id, t, index, spell4, caster, acc, extra)
  end

  defp run(type, effect, effect_id, t, i, spell4, caster, acc)
       when type in [@effect_modify_spell, @effect_modify_spell_effect] do
    extra = if SpellModification.row?(effect), do: %{spell_mod: effect.id}, else: %{}

    if t.unit.guid == caster.guid,
      do: lasting(effect, effect_id, t, i, spell4, caster, acc, extra),
      else: acc
  end

  defp run(@effect_shield_overload, effect, effect_id, t, i, spell4, caster, acc),
    do: lasting(effect, effect_id, t, i, spell4, caster, acc, %{})

  defp run(@effect_forced_action, effect, effect_id, t, i, spell4, caster, acc),
    do:
      lasting(effect, effect_id, t, i, spell4, caster, acc, %{
        forced_action: ForcedAction.rule(effect)
      })

  defp run(@effect_unit_property_conversion, effect, effect_id, t, i, spell4, caster, acc) do
    if t.unit.guid == caster.guid do
      modifier = PropertyModifiers.conversion_from_effect(effect)
      lasting(effect, effect_id, t, i, spell4, caster, acc, %{modifier: modifier})
    else
      acc
    end
  end

  # The Geist's Enrage: dataBits01 (a float) of its owner's current threat goes to the pet that casts it, on every
  # creature (`Creatures.take_threat/5`). Nothing when the caster is not a pet of the target's.
  defp run(@effect_threat_transfer, %{id: @geist_enrage} = effect, effect_id, t, index, _spell4, caster, acc) do
    if Map.get(caster, :owner_guid) == t.unit.guid do
      acc
      |> listed(t, index, effect, effect_id)
      |> add_action({:threat, :all, caster.guid, {:take, t.unit.guid, float(effect.dataBits01, 0.0)}})
    else
      acc
    end
  end

  # ThreatTransfer (47) mode 0 (dataBits00): while it lasts, dataBits01 (a float) of the threat
  # its holder generates goes to the aura's caster instead (Engineer Code Red: 25% of the allies'
  # threat to the Engineer). The other modes are creature and pet ones.
  defp run(@effect_threat_transfer, effect, effect_id, t, index, spell4, caster, acc) do
    extra =
      case Map.get(effect, :dataBits00, 0) do
        0 -> %{threat_transfer: float(Map.get(effect, :dataBits01, 0), 0.0)}
        _ -> %{}
      end

    lasting(effect, effect_id, t, index, spell4, caster, acc, extra)
  end
  # DelayDeath (121): while the aura lasts, a hit that would kill its holder leaves it at 1 health
  # and nothing kills it for dataBits02 ms; the aura's caster casts dataBits01 on it. dataBits03 is
  # the Prerequisite the holder must meet (the "once every N s" debuff the cast puts on it).
  # dataBits00 2 is an "on death" effect, not a save (the client's tooltips: From the Grave "Upon
  # death, heal all allies", Final Salvo "Taking damage that kills you will grant...", Cheat Death
  # "Upon dying, enter an immobile spirit form... for 6 s", Self-Destruct "On death, deal..."): its
  # spell goes off, the holder is held for dataBits02 ms, then it dies. 0 and 1 save it.
  defp run(@effect_delay_death, effect, effect_id, t, index, spell4, caster, acc),
    do:
      lasting(effect, effect_id, t, index, spell4, caster, acc, %{
        delay_death: %{
          mode: Map.get(effect, :dataBits00, 0),
          spell4_id: Map.get(effect, :dataBits01, 0),
          hold_ms: Map.get(effect, :dataBits02, 0),
          prerequisite: Map.get(effect, :dataBits03, 0)
        }
      })

  defp run(@effect_modify_interrupt_armor, effect, effect_id, t, index, spell4, caster, acc),
    do:
      lasting(effect, effect_id, t, index, spell4, caster, acc, %{
        interrupt_armor: max(Map.get(effect, :dataBits00, 0), 0),
        interrupt_armor_max: max(Map.get(effect, :dataBits00, 0), 0)
      })

  defp run(@effect_spell_effect_immunity, effect, effect_id, t, index, spell4, caster, acc),
    do: lasting(effect, effect_id, t, index, spell4, caster, acc, %{effect_immunity: Map.get(effect, :dataBits00, 0)})

  # SpellImmunity (32): the spells the holder is immune to (`Spell.Caster.spell_immune?/3`).
  defp run(@effect_spell_immunity, effect, effect_id, t, index, spell4, caster, acc),
    do:
      lasting(effect, effect_id, t, index, spell4, caster, acc, %{
        spell_immunity: {Map.get(effect, :dataBits00) || 0, Map.get(effect, :dataBits01) || 0}
      })

  # AggroImmune (77): while it lasts, creatures do not start a fight with its holder (the
  # holoring speed boosts and course teleports, cinematic and quest "No Aggro" auras). Only a
  # row with an end counts (`aggro_immune_row?/1`); an endless one is still listed for the client.
  defp run(@effect_aggro_immune, effect, effect_id, t, index, spell4, caster, acc),
    do: lasting(effect, effect_id, t, index, spell4, caster, acc, %{aggro_immune: aggro_immune_row?(effect)})

  # Stealth (83): `stealth: true`. Stealth by itself keeps a player out of a fight starting only
  # (GitHub #2509); "Gadget - Vanish" 52608 also drops combat, by its own text.
  # dataBits02 is whether it holds through damage (the moduledoc).
  defp run(@effect_stealth, effect, effect_id, t, index, spell4, caster, acc) do
    stealth = %{stealth: true, breaks_on_damage: Map.get(effect, :dataBits02, 0) == 0}
    acc = lasting(effect, effect_id, t, index, spell4, caster, acc, stealth)

    if spell4.id in @drops_combat_spells,
      do: add_action(acc, {:threat, :all, t.unit.guid, :drop}),
      else: acc
  end

  defp run(@effect_action_bar_set, effect, effect_id, t, index, spell4, caster, acc) do
    bar = %{
      shortcut_set: bar_slot(Map.get(effect, :dataBits02, 0)),
      set_id: Map.get(effect, :dataBits00, 0)
    }

    lasting(effect, effect_id, t, index, spell4, caster, acc, %{action_bar: bar})
  end

  # DisguiseOutfit (112): the Creature2OutfitInfo in dataBits00 is worn over the unit's gear while the aura lasts (on a player:
  # `Zone.OutfitAuras`, Fragment Zero's Space Helmet), and the ItemDisplay in dataBits01 in the main weapon's place (the
  # Bone Pit's Spirit Zapper, the Galeras rocket launchers). dataBits02 is an ItemDisplay too, worn in its own slot (the
  # Engineer's ExoSuit). A creature's viewers are shown the outfit and the weapon (`CreatureView.worn/1`), but
  # not of a row of its own activate spell that lasts until removed, as with a Disguise row (`used_look/4`): nothing would
  # take the healed one's clothes off the Wounded Alchemists (66484, quest 6412) and Researchers (66599, 8841) again.
  defp run(@effect_disguise_outfit, effect, effect_id, t, index, spell4, caster, acc),
    do:
      lasting(
        effect,
        effect_id,
        t,
        index,
        spell4,
        caster,
        acc,
        if((Map.get(effect, :durationTime) || 0) == 0 and used_unit?(t, effect, spell4, caster),
          do: %{},
          else:
            Map.merge(
              %{
                outfit_info: Map.get(effect, :dataBits00, 0),
                weapon_display: Map.get(effect, :dataBits01, 0),
                body_display: Map.get(effect, :dataBits02, 0)
              },
              weapon_bar(spell4.id)
            )
        )
      )

  # ChangePlane (133): the planes its holder is seen in and sees while it lasts (the moduledoc).
  # Into the Void (dataBits00 4) for a time: Void Slip ("Transition into the Void for
  # 3.5 s. Removes all CC effects and drops the caster from any creature threat lists", Spell4 58428-58444)
  # and Avatus's Dimensional Rift. The client draws the Void's sky once it is told the planes
  # (`Zone.PlayerAuras`); the server drops the holder from every
  # creature's threat list as it lands and, while it lasts, no creature starts a fight with it
  # (`aggro_immune`). GitHub #1989: before, only the golden ring was drawn and the fight went on.
  # The dungeon "Add Boss to Void" rows (dataBits00 5, no duration) only change the planes.
  defp run(@effect_change_plane, effect, effect_id, t, index, spell4, caster, acc) do
    planes = {Map.get(effect, :dataBits00) || 0, Map.get(effect, :dataBits01) || 0}

    if void_row?(effect) do
      acc
      |> then(&lasting(effect, effect_id, t, index, spell4, caster, &1, %{planes: planes, aggro_immune: true}))
      |> add_action({:threat, :all, t.unit.guid, :drop})
    else
      lasting(effect, effect_id, t, index, spell4, caster, acc, %{planes: planes})
    end
  end

  # Tank Stomp (42050) belongs to the Flank Tank: cast for a pilot whose tank was destroyed since, it leaves nothing on them.
  @tank_stomp 42_050
  defp run(type, _effect, _effect_id, %{unit: %{type: :player}}, _index, %{id: @tank_stomp}, %{shown_as: nil}, acc)
       when type in [@effect_fluff, @effect_reward_property_modifier],
       do: acc

  # (These Kicks 72268, a Fluff row alone, brings a bar: `weapon_bar/1`)
  defp run(type, effect, effect_id, t, index, spell4, caster, acc)
       when type in [
              @effect_fluff,
              @effect_unit_state_set,
              @effect_rested_xp_decor_bonus,
              @effect_scale,
              @effect_item_visual_swap,
              @effect_facility_modification
            ],
       do: lasting(effect, effect_id, t, index, spell4, caster, acc, weapon_bar(spell4.id))

  # Disguise (31): the holder looks like Creature2 dataBits02 while the row lasts (NexusForever's
  # Disguise sets the target's display to that creature's). The client's effect factory
  # (0x140718120) has no case for type 31, so the effect object it builds only plays the spell's
  # visual; the new model comes from the server, as the CreatureId and DisplayInfo of
  # ServerEntityVisualUpdate (`BezgelorWorld.Zone.DisguiseAuras`). Listed in ServerSpellGo, and an
  # aura that carries the creature while the row lasts (the 544 Disguise rows nearly all have a
  # duration or flag 0x2). A unit a player used shows its display by itself, for a timed row of its own activate
  # spell (`used_look/4`).
  defp run(@effect_disguise, effect, effect_id, t, index, spell4, caster, acc) do
    effect = own_state(effect, spell4)
    disguise = Map.put(weapon_bar(spell4.id), :disguise, Map.get(effect, :dataBits02) || 0)

    if lasting?(effect),
      do: lasting(effect, effect_id, t, index, spell4, caster, acc, Map.merge(disguise, used_look(t, effect, spell4, caster))),
      else: listed(acc, t, index, effect, effect_id)
  end

  # FullScreenEffect (95): NexusForever's handler is empty; the client draws the screen effect for
  # durationTime (dataBits00 is its FullScreenEffect row). Listed in ServerSpellGo so the client
  # plays it, and an aura while the row lasts (the 136 rows nearly all have a duration or flag 0x2).
  defp run(@effect_full_screen_effect, effect, effect_id, t, index, spell4, caster, acc) do
    if lasting?(effect),
      do: lasting(effect, effect_id, t, index, spell4, caster, acc, %{}),
      else: listed(acc, t, index, effect, effect_id)
  end

  # -- acting on auras --------------------------------------------------------------

  @force_remove_selectors %{1 => :spell_group, 2 => :spell4, 3 => :spell4_base}

  defp run(@effect_spell_force_remove, effect, effect_id, t, index, spell4, caster, acc) do
    case {Map.fetch(@force_remove_selectors, Map.get(effect, :dataBits00, 0)),
          force_remove_opts(effect, caster)} do
      {{:ok, kind}, opts} when is_list(opts) ->
        selector = {kind, Map.get(effect, :dataBits01, 0)}
        opts = Keyword.merge(BezgelorWorld.Spell.Illusion.removal_opts(spell4, selector), opts)
        opts = keep_own(opts, landed_before(acc, t.unit.guid))

        acc
        |> listed(t, index, effect, effect_id)
        |> add_action({:remove_auras, t.unit.guid, selector, :removed, opts})

      _ ->
        acc
    end
  end

  # SpellForceRemoveChanneled (51): the target's casts under way of a Spell4 (dataBits00 2) or a
  # Spell4Base (3), dataBits01, stop (Quantum Cascade rank 2 ends the target's earlier Quantum
  # Cascade). The spell carrying the effect is left out: Locus of Power names its own base and
  # runs its full duration (a new one ends the earlier field: `Spell.Caster.end_earlier_fields/3`).
  # ponytail: left out by Spell4 id, so an earlier cast of that very Spell4 also goes on; pass the
  # cast id if a spell needs its own older casts stopped.
  defp run(@effect_spell_force_remove_channeled, effect, effect_id, t, index, spell4, _caster, acc) do
    case Map.fetch(@force_remove_selectors, Map.get(effect, :dataBits00, 0)) do
      {:ok, kind} when kind in [:spell4, :spell4_base] ->
        acc
        |> listed(t, index, effect, effect_id)
        |> add_action({:stop_casts, t.unit.guid, {kind, Map.get(effect, :dataBits01, 0)}, spell4.id})

      _ ->
        acc
    end
  end

  defp run(@effect_spell_dispel, effect, effect_id, t, index, spell4, caster, acc) do
    class = Map.get(effect, :dataBits03, 0)
    limit = max(Map.get(effect, :dataBits01, 1), 1)

    acc
    |> listed(t, index, effect, effect_id)
    |> add_action({:remove_auras, t.unit.guid, {:spell_class, class}, :dispelled, [limit: limit]})
    |> purge_landed(t.unit, class, spell4, caster)
  end

  defp run(@effect_cc_state_break, effect, effect_id, t, index, _spell4, _caster, acc) do
    acc
    |> listed(t, index, effect, effect_id)
    |> add_action({:remove_auras, t.unit.guid, {:cc_mask, Map.get(effect, :dataBits00, 0)}, :removed, []})
  end

  # SpellCounter (2): the target's cast stops, as an interrupting crowd control's does
  # (`{:interrupt_cast, guid}`). 200 rows, nearly all creature abilities ("[Neutralizer] ... -
  # Counterspell", "[Nuker] ..."). dataBits01-03 (3000-5000 ms, the same as a float, 1 to 15) are not
  # read: a lockout is a guess no data settles. A unit immune to SpellCounter (SpellEffectImmunity
  # dataBits00 2, "Immune to Spell Counter (Interrupt)") is left out by the caster. Another unit's cast
  # stops only when it is hostile, as with crowd control (`hostile?/2`, which also leaves out the
  # dead). 12 rows aim at the caster itself (Dash 25293-25296, Sprint 1316, the spaceship dashes,
  # 75132 "Cancel Cast"), for the dashes their only effect: those stop the caster's own cast, so a
  # dash ends a cast under way (owner's retest of 2026-12-08: a cast going on through a dash failed).
  # The caster's own counter is `{:interrupt_cast, guid, :own_cast}`: it spares the instant casts the
  # server set off that only wait for their execution (a proc, a proxy), so a dash does not stop the
  # buff its own dash proc just started (Speed Burst, Dash for Heals!; `Spell.Caster.counter_own/4`).
  defp run(@effect_spell_counter, effect, effect_id, t, index, _spell4, caster, acc) do
    cond do
      own_counter?(t.unit, caster) ->
        acc |> listed(t, index, effect, effect_id) |> add_action({:interrupt_cast, t.unit.guid, :own_cast})

      hostile?(t.unit, caster) ->
        acc |> listed(t, index, effect, effect_id) |> add_action({:interrupt_cast, t.unit.guid})

      true ->
        acc
    end
  end

  defp run(@effect_remove_stealth, effect, effect_id, t, index, _spell4, _caster, acc) do
    acc
    |> listed(t, index, effect, effect_id)
    |> add_action({:remove_auras, t.unit.guid, :stealth, :removed, []})
  end

  # Calm's mode-0 telegraph rows scale current threat by dataBits01 (0.75
  # on all ranks). Other mode-0 forms are not verified. Mode 2 is a full drop.
  defp run(@effect_threat_modification, effect, effect_id, t, index, _spell4, caster, acc) do
    change =
      case {Map.get(effect, :dataBits00, 0), effect} do
        {2, _} ->
          :drop

        {0, %{targetFlags: 0x04, dataBits01: bits}} ->
          factor = float(bits, 1.0)
          if factor > 0.0 and factor < 1.0, do: {:scale, factor}

        _ ->
          nil
      end

    if Map.get(t.unit, :type) == :creature and change != nil do
      acc
      |> listed(t, index, effect, effect_id)
      |> add_action({:threat, t.unit.guid, caster.guid, change})
    else
      acc
    end
  end

  # SummonPet on the caster: dataBits00 the pet's Creature2, the rest of the
  # row is kept for the zone (`BezgelorWorld.Zone.Pets`).
  defp run(@effect_summon_pet, effect, effect_id, t, index, spell4, caster, acc) do
    if t.unit.guid == caster.guid and Map.get(effect, :dataBits00, 0) > 0 do
      acc
      |> listed(t, index, effect, effect_id)
      |> add_action({:summon_pet, caster.guid, %{effect: effect, spell4_id: spell4.id}})
    else
      acc
    end
  end

  # RewardPropertyModifier (50), on a player while it lasts: `reward_bonus` {dataBits00 the
  # RewardProperty, dataBits02 as a float}, added to what that property rewards: 1 the experience
  # (the Settler's Experience Stations: +0.1 for 10, 20 or 30 minutes), 7 the reputation. The zone
  # reads the experience one (`Zone.PlayerQuests.grant_xp/3`).
  defp run(@effect_reward_property_modifier, effect, effect_id, t, index, spell4, caster, acc) do
    <<bonus::float-32>> = <<Map.get(effect, :dataBits02, 0)::unsigned-32>>

    if Map.get(t.unit, :type) == :player,
      do:
        lasting(effect, effect_id, t, index, spell4, caster, acc, %{
          reward_bonus: {Map.get(effect, :dataBits00, 0), bonus}
        }),
      else: acc
  end

  # ReputationModify (37, 70 rows): dataBits00 a Faction2, dataBits01 a float amount.
  # * dataBits02 1 ("Add Reputation - Gallow", "Reputation - Q418 - The Bloodied - Add Reputation"):
  #   the player gains that much reputation (`{:reputation_gain, ...}`, Progress).
  # * Otherwise the row lasts (a duration or until removed: "Hycrest Watch temporary faction
  #   adjust" +32000 for 6 s, "Settler Buff - Auroria Tract 1 - Canimid No Aggro" +32000 for
  #   15 minutes, "q2164 - Friendly To Garr" 999999): while it lasts the player's standing with the
  #   faction reads as that amount (`reputation_override`, the client's ServerReputationOverrideAdd;
  #   `BezgelorWorld.Zone.PlayerAuras.reputation_overrides/1`).
  defp run(@effect_reputation_modify, effect, effect_id, t, index, spell4, caster, acc) do
    faction = Map.get(effect, :dataBits00, 0)
    amount = float(Map.get(effect, :dataBits01, 0), 0.0)

    cond do
      faction <= 0 or amount == 0.0 or Map.get(t.unit, :type) != :player ->
        acc

      Map.get(effect, :dataBits02, 0) == 1 ->
        acc
        |> listed(t, index, effect, effect_id)
        |> add_action({:reputation_gain, t.unit.guid, faction, amount, spell4.id})

      lasting?(effect) ->
        lasting(effect, effect_id, t, index, spell4, caster, acc, %{
          reputation_override: {faction, amount}
        })

      true ->
        acc
    end
  end

  # FactionSet (9): while it lasts the unit is of Faction2 dataBits00 (`faction_set`): a quest's
  # disguise ("Q893 - Item - Crowe Bandit Disguise"), "Make player neutral to pumera", a
  # brawl's faction change. The zone applies it to players (`Zone.PlayerAuras.faction/1`)
  # and, with a duration, to creatures (`Zone.CreatureFactions`).
  defp run(@effect_faction_set, effect, effect_id, t, index, spell4, caster, acc) do
    effect = own_state(effect, spell4)

    case Map.get(effect, :dataBits00, 0) do
      faction when faction > 0 ->
        lasting(effect, effect_id, t, index, spell4, caster, acc, %{faction_set: faction})

      _ ->
        acc
    end
  end

  # PersonalDmgHealMod (151, 145 rows): while it lasts, the damage or healing between the unit and
  # the aura's caster is scaled by the float dataBits02. dataBits00 says which, read from the
  # tooltips that quote the rows (each spell has one row per damage type):
  #   3, 4, 5  physical, technology, magic damage the unit deals to the caster ("Weaken: Reduces
  #            damage dealt to you", Unsteady Miasma; "All damage dealt to the Medic reduced",
  #            Nerve Induction);
  #   6, 7, 8  physical, technology, magic damage the caster deals to the unit ("increasing all
  #            damage you deal to them", Analyze Weakness; "All technology damage you deal to foes
  #            inside the field", Nerve Induction: 7 alone);
  #   12       healing the caster gives the unit ("Healing received from the caster increased",
  #            Fusion Probe).
  # Rows with verified owner, direction and spell scope take precedence. The
  # generic decoder still handles unrestricted effects, including Analyze Weakness.
  @personal_codes [3, 4, 5, 6, 7, 8, 12]
  @analyze_weakness_damage_rows 231_591..231_617

  defp run(@effect_personal_dmg_heal_mod, effect, effect_id, t, index, spell4, caster, acc) do
    modifier =
      case PersonalSpellModifiers.rule(effect) do
        nil -> generic_personal_modifier(effect)
        rule -> %{personal_modifier: rule}
      end

    if is_map(modifier),
      do: lasting(effect, effect_id, t, index, spell4, caster, acc, modifier),
      else: acc
  end

  defp run(_type, _effect, _effect_id, _t, _index, _spell4, _caster, acc), do: acc

  # What this execution has put on the unit before its SpellForceRemove row stays: the row takes an earlier
  # cast's (an Experience Station's row names its own Spell4Base, 12446, after the row with the bonus; 171
  # spells name themselves this way, most of them a sky, a song or a look that replaces the one before).
  defp landed_before({_targets, actions, _proxies}, guid),
    do: for({:apply_aura, ^guid, %{effect_unique_id: id}} <- actions, do: id)

  defp keep_own(opts, []), do: opts
  defp keep_own(opts, ids), do: Keyword.put(opts, :keep, ids)

  # Tier 8 Nerve Induction's bonus row (Spell4 88227) names the spell group 783 (dataBits05): Discharge,
  # Collider, Atomize and Fissure, the four spells its tooltip lists (texts 767420, 767421). The bonus
  # "now stacks" (text 768223), so the aura's stacks add to it (`Auras.personal_mods/1`).
  @nerve_induction_bonus 230_911

  defp generic_personal_modifier(%{id: @nerve_induction_bonus} = effect) do
    %{
      personal_mod: %{
        code: effect.dataBits00,
        multiplier: float(effect.dataBits02, 1.0),
        at_impact: false,
        group: effect.dataBits05,
        stacking: true
      }
    }
  end

  defp generic_personal_modifier(effect) do
    code = Map.get(effect, :dataBits00, 0)
    multiplier = float(Map.get(effect, :dataBits02, 0), 1.0)

    if code in @personal_codes and Map.get(effect, :dataBits04, 0) == 0 and
         Map.get(effect, :dataBits05, 0) == 0 and multiplier > 0.0 do
      %{
        personal_mod: %{
          code: code,
          multiplier: multiplier,
          at_impact: Map.get(effect, :id) in @analyze_weakness_damage_rows
        }
      }
    end
  end

  @doc "The prerequisite an effect must still meet when forcing off an aura, if known."
  @spec force_remove_prerequisite(map()) :: pos_integer() | nil
  def force_remove_prerequisite(%{id: 217_947, dataBits04: 1}), do: 38_758
  def force_remove_prerequisite(_effect), do: nil

  # The off helper takes one stack of Rage. Recheck its gate so a tick already
  # due when Augmented Blade turns back on cannot take another stack.
  #
  # Blow Snow (77846, effect 203763) takes one stack of Snow Storage each second: "Consumes one stack per
  # second" (text 640364).
  defp force_remove_opts(%{id: 203_763}, _caster), do: [stacks: 1]

  # Affinity's removal (79085, effect 207532) takes one stack: "Remove a stack from yourself and the
  # ally with each heal" (text 316675). The Spellslinger casts both removals. Another Spellslinger's
  # stacks on the same ally are a separate application (stack groups 1463 and 1865, both type 0).
  defp force_remove_opts(%{id: 207_532}, caster), do: [stacks: 1, caster_guid: caster.guid]

  # The detonation holder checks the Medic's own Devastator Probes. Its children remove by
  # base spell across ranks, so keep the same owner restriction when consuming the probes.
  defp force_remove_opts(%{dataBits00: 3, dataBits01: 25_667}, caster),
    do: [caster_guid: caster.guid]

  defp force_remove_opts(effect, caster) do
    case force_remove_prerequisite(effect) do
      nil -> []
      gate -> if(Prerequisite.met?(gate, caster, caster), do: [stacks: effect.dataBits04], else: :blocked)
    end
  end

  # -- helpers ------------------------------------------------------------------

  defp lasting(effect, effect_id, t, index, spell4, caster, acc, extra) do
    aura = aura(effect, effect_id, spell4, caster, extra)
    acc |> listed(t, index, effect, effect_id) |> add_action({:apply_aura, t.unit.guid, aura})
  end

  @doc """
  The aura for `effect` landing from `caster` (the cast id is filled in by
  `Caster.execute/5`).
  """
  def aura(effect, effect_id, spell4, caster, extra) do
    Map.merge(
      %{
        effect_unique_id: effect_id,
        effect_id: effect.id,
        spell4_id: spell4.id,
        type: Map.get(effect, :effectType, 0),
        cc_state: nil,
        caster_guid: caster.guid,
        duration: Map.get(effect, :durationTime) || 0,
        persistence: persistence(effect, spell4)
      },
      extra
    )
    |> with_caster_owner(caster)
  end

  # A pet's effect says whose pet it was, for when the pet is gone before it (a duel's end, `Zone.DuelHooks`).
  defp with_caster_owner(aura, %{owner_guid: owner}) when is_integer(owner),
    do: Map.put(aura, :caster_owner, owner)

  defp with_caster_owner(aura, _caster), do: aura

  # A lasting effect whose caster-persistence prerequisite the caster doesn't
  # meet doesn't land (Power Charge's 903: a Medic's builder builds only "if
  # used while in combat").
  #
  # A condition comparing the caster with another unit (60, the stacks that unit put on it) reads the
  # caster itself: Augmented Blade's "Stack Removal" (82838) lands while the Warrior has stacks of the
  # "Kinetic Rage Stack" (79757) it put on itself (Prerequisite 38758; GitHub #2142).
  defp caster_persistence_holds?(effect, caster_unit) do
    if lasting?(effect),
      do:
        Prerequisite.met?(
          Map.get(effect, :prerequisiteIdCasterPersistence, 0),
          Map.put_new(caster_unit, :prerequisite_other, Map.get(caster_unit, :guid))
        ),
      else: true
  end

  # The prerequisites a lasting effect must keep meeting, checked by the zone
  # every tick (`Zone.PlayerAuras.check_persistence/3`): Spell4Effects
  # prerequisiteIdTargetPersistence and prerequisiteIdCasterPersistence, and
  # the Spell4 slot's own target and caster persistence rows. An aura on the
  # caster itself tests both against that unit, so Power Charge's combat gate
  # (903, prerequisite type 28) removes its stacks when the player leaves
  # combat, as Spell Surge's buff goes below 25 Spell Power (36425).
  defp persistence(_effect, %{id: id}) when id in @scene_spells, do: []

  # Transfusion's heal is on an ally and asks for the Medic's health: its ticks check it (`Transfusion.heals?/2`).
  defp persistence(effect, spell4) do
    row = BezgelorData.Store.get_spell4_aura(spell4.id)

    # A passive its ability's channel holds (Meditate's 55281) ends with the channel, not by this row.
    row_caster =
      if DesignedLinks.while_channeling?(spell4.id),
        do: 0,
        else: Map.get(row, :prerequisiteIdCasterPersistence, 0)

    [
      Map.get(effect, :prerequisiteIdTargetPersistence, 0),
      if(Transfusion.caster_condition?(effect), do: 0, else: Map.get(effect, :prerequisiteIdCasterPersistence, 0)),
      Map.get(row, :prerequisiteIdTargetPersistence, 0),
      row_caster
    ]
    |> Enum.filter(&(is_integer(&1) and &1 > 0))
    |> Enum.uniq()
  end

  # The aura stores the smaller caster (`Spell.Unit.storable/1`).
  defp periodic(kind, effect, spell4, caster) do
    stored = caster |> BezgelorWorld.Spell.Unit.storable() |> attacker()
    %{kind: kind, effect: effect, spell4: spell4, caster: stored, tick_ms: effect.tickTime}
  end

  defp attacker(unit) do
    Map.merge(%{level: 1, health: 0, max_health: 0, shield: 0, max_shield: 0, properties: %{}}, unit)
  end

  # The target's ServerSpellGo entry: TimeRemaining is the duration, or -1
  # for an aura that lasts until removed.
  defp listed({targets, actions, proxies}, t, index, effect, effect_id, duration_override \\ nil) do
    t = Enum.at(targets, index, t)
    duration = duration_override || Map.get(effect, :durationTime) || 0
    info = %{entry: effect, effect_unique_id: effect_id, time_remaining: time_of(duration)}
    {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions, proxies}
  end

  defp time_of(duration) when is_integer(duration) and duration > 0, do: duration
  defp time_of(_duration), do: -1

  defp add_action({targets, actions, proxies}, action), do: {targets, actions ++ [action], proxies}

  # A player's purge (a dispel of buffs, class 36) of another unit that is under one: its procs on that
  # spell landing are due (`Spell.Procs` `:purge_landed`). With nothing to take, none are.
  @buff_dispellable 36
  defp purge_landed(acc, %{guid: guid} = unit, @buff_dispellable, spell4, %{type: :player, guid: caster})
       when guid != caster do
    if Enum.any?(Map.get(unit, :auras) || [], &(Auras.spell_class(&1) == @buff_dispellable)) do
      source = %{spell4_id: spell4.id, root_spell4_id: spell4.id}
      add_action(acc, {:purge_landed, caster, guid, source})
    else
      acc
    end
  end

  defp purge_landed(acc, _unit, _class, _spell4, _caster), do: acc

  # The move of a Knockback (16), Pushback (17) or Pull (18) that lands on a creature: the caster
  # casts the spell its CCStateAdditionalData row (`dataBits07`, of the same state) names in
  # `dataInt00` at the target, as a proxy. Every such row names a "Generic Knockback / Pushback /
  # Pull" spell whose one row is a ForcedMove on its target (Grapple's 72: 36297, kind 9, to the
  # caster); the client's CC apply (0x14045de60) has no case for these states, so the move is the
  # server's, and a creature's position is the server's to send. A spell that already has a
  # ForcedMove row on its targets moves them itself and is left alone. Only creatures: the server
  # moves no player another unit casts a ForcedMove at (`SupportEffects`). Designed
  # (docs/design/designed-values.md, "Knockback, Pushback and Pull").
  # Tier 8 Whirlwind's Pushback row 210012 names Pull row 309. Follow its move spell
  # 53596, consistent with the direction in tooltip 516891.
  @cc_moves [16, 17, 18]
  @cc_pushback 17
  @cc_pull 18
  @effect_forced_move 0x03

  defp cc_move(acc, cc, effect, effect_id, t, spell4) when cc in @cc_moves do
    with :creature <- Map.get(t.unit, :type),
         %{ccStatesId: named, dataInt00: move_spell} when is_integer(move_spell) and move_spell > 0 <-
           BezgelorData.Store.cc_state_additional_data(Map.get(effect, :dataBits07)),
         true <- named == cc or (cc == @cc_pushback and named == @cc_pull),
         false <- moves_targets_itself?(Map.get(spell4, :id)) do
      {targets, actions, proxies} = acc
      proxy = %{spell4_id: move_spell, target_id: t.unit.guid, proxy_effect_id: effect_id}
      {targets, actions, proxies ++ [proxy]}
    else
      _ -> acc
    end
  end

  defp cc_move(acc, _cc, _effect, _effect_id, _t, _spell4), do: acc

  # A PositionSwitch (19) of a player's spell on its primary target (Spatial Shift, "Position Swap a
  # foe", text 196088): the two change places. The row holds no place, so the zone reads both when the
  # swap lands. Not a gathering node or a wreck there to be destroyed (entity types 5 and 2, fixed
  # objects). Creatures' rows are left alone:
  # some take every unit of a telegraph (Face in the Crowd 44447), and which one changes places is not
  # known. Designed (docs/design/designed-values.md, "Spatial Shift").
  @cc_position_switch 19
  @primary_target 0x02

  defp position_switch(
         acc,
         @cc_position_switch,
         %{targetFlags: @primary_target},
         %{unit: unit},
         %{type: :player} = caster
       ) do
    if Map.get(unit, :alive?, true) and Map.get(unit, :entity_type) not in [2, 5],
      do: add_action(acc, {:swap_positions, caster.guid, unit.guid}),
      else: acc
  end

  defp position_switch(acc, _cc, _effect, _t, _caster), do: acc

  defp moves_targets_itself?(spell_id) when is_integer(spell_id) do
    spell_id
    |> BezgelorData.Store.get_spell4_effects()
    |> Enum.any?(fn row ->
      Map.get(row, :effectType) == @effect_forced_move and
        Bitwise.band(Map.get(row, :targetFlags) || 0, 0x06) != 0
    end)
  end

  defp moves_targets_itself?(_spell_id), do: false

  # The unit is under a spell of Spell4Group 338. The AMPs Unyielding (59215) and Balanced (59346)
  # and the timed buffs of Reorient (57070) and the Steadfast rune (83533) last as a Fluff row, and
  # none has a row for the immunity; the group is what they share. Sprint's Daze proc (Spell4Effects
  # 89378, dataBits06) asks for a unit with no spell of it (Prerequisite 28239).
  defp daze_immune?(unit) do
    Enum.any?(
      Map.get(unit, :auras) || [],
      &(@daze_immunity_group in BezgelorData.Store.get_spell4_groups(&1))
    )
  end

  defp self_cc?(target, caster), do: target.guid == caster.guid and Map.get(caster, :type) == :creature

  # A CCState row whose only target is its caster (Spell4Effects targetFlags 1) lands on a player
  # caster when the spell is a world unit's activate spell (`activate_spell?/1`: the player used a
  # unit, as with the XAS cannon's 40526 "entering cannon", which Disables its caster 7.5 s), the
  # row names its state (`dataBits00`) and it is timed (`durationTime` > 0: an until-removed row
  # would hold the player until something removed it). The other 408 spells with such a row are
  # class abilities (Savage Strike's Grounded), action bar sets (gourds, Disable 60 s), toys,
  # disguises and titles: those stay as before, but for those with a rule of their own (`own_root?/4`,
  # `plug_cc?/3`, `polymorph_cc?/4`, `quest_cc?/4`, and the ride spells below).
  # Such a row lands also when the spell is one its ride's summoning spell casts on the player
  # (`:ride_spells` of the unit, `Zone.Mounts.ride_spells/1`), timed or until removed: the ride's
  # end removes it. The tutorial hoverboard's "Ability Disable" (85563) holds its rider's abilities
  # (AbilityRestriction) that way.
  defp own_cc?(t, effect, spell4, caster),
    do:
      own_slow?(t, effect, spell4, caster) or activate_cc?(t, effect, spell4, caster) or
        own_root?(t, effect, spell4, caster) or plug_cc?(t, spell4, caster) or tank_root?(t, spell4, caster) or
        polymorph_cc?(t, effect, spell4, caster) or quest_cc?(t, effect, spell4, caster)

  # A player turned into a creature cannot use their abilities: the AbilityRestriction (27) row aimed at the caster of
  # a spell with a Disguise row, both until removed, lands only if the spell itself ends when its holder
  # enters combat (its Spell4 `prerequisiteIdTargetPersistence` asks for no combat), so it never leaves a player
  # unable to fight back. Two spells have all of it, the splorg 47545 and the rowsdower 47578 of "Crafty Critter"
  # (8910), whose recording shows the action bar grey for as long as the player is one. The Veggie
  # Disguise 34861 and the Hobo Disguise 47019 have such a row and do not end in combat: they stay out as before.
  @cc_ability_restriction 27
  @type_in_combat 28
  @not_equal 2
  defp polymorph_cc?(t, effect, spell4, caster),
    do:
      t.unit.guid == caster.guid and Map.get(caster, :type) == :player and
        ability_restriction?(effect) and combat_disguise?(Map.get(spell4, :id))

  @doc "Whether a disguise locks the player's abilities until combat removes it."
  @spec combat_polymorph?(integer()) :: boolean()
  def combat_polymorph?(spell4_id) do
    combat_disguise?(spell4_id) and
      Enum.any?(BezgelorData.Store.get_spell4_effects(spell4_id), &ability_restriction?/1)
  end

  defp ability_restriction?(effect),
    do:
      Map.get(effect, :effectType) == @effect_cc_state_set and
        Map.get(effect, :dataBits00) == @cc_ability_restriction and
        Map.get(effect, :targetFlags) == 1 and
        (Map.get(effect, :durationTime) || 0) == 0

  defp combat_disguise?(spell4_id),
    do: until_removed_disguise?(spell4_id) and ends_in_combat?(spell4_id)

  defp until_removed_disguise?(spell4_id),
    do:
      Enum.any?(
        BezgelorData.Store.get_spell4_effects(spell4_id),
        &(Map.get(&1, :effectType) == @effect_disguise and (Map.get(&1, :durationTime) || 0) == 0 and lasting?(&1))
      )

  defp ends_in_combat?(spell4_id) do
    with %{prerequisiteIdTargetPersistence: id} when is_integer(id) and id > 0 <-
           BezgelorData.Store.get_spell4_aura(spell4_id),
         {:ok, row} <- BezgelorData.Store.get_prerequisite(id) do
      Enum.any?(
        0..2,
        &(Map.get(row, :"prerequisiteTypeId#{&1}") == @type_in_combat and
            Map.get(row, :"prerequisiteComparisonId#{&1}") == @not_equal)
      )
    else
      _ -> false
    end
  end

  # The Root of the Medic's Acerbic Injection (AMP 767; 60841, row 147526, 2 s) lands on the Medic: "When
  # dropping below 30% health you become Rooted and restore ... health" (text 532905). Its row has the same
  # shape as the class abilities' rows that stay out, so it is taken by id.
  @acerbic_injection 60_841
  @acerbic_injection_root 147_526
  @cc_root 2
  defp own_root?(t, effect, spell4, caster),
    do:
      t.unit.guid == caster.guid and Map.get(caster, :type) == :player and
        Map.get(spell4, :id) == @acerbic_injection and
        Map.get(effect, :id) == @acerbic_injection_root and
        Map.get(effect, :dataBits00) == @cc_root

  # Tank Root (40961, "Q7664": a Root of 15 s on its target) holds the Flank Tank its pilot sits in: the quest's script has
  # the pilot cast it on themselves (`Scripts.FlankTanks`). Off the tank it lands on nobody.
  @tank_root 40_961
  defp tank_root?(t, spell4, caster),
    do:
      t.unit.guid == caster.guid and Map.get(caster, :type) == :player and Map.get(spell4, :id) == @tank_root and
        match?(%{shown_as: {_, _}}, caster)

  # What the units of four housing plugs do to the player who uses them, each one row aimed at the target: the drinks
  # of the Tiki Lounge, Spell4 45013 "Packs a Punch" (Knockdown), 45014 "Blackout" (Blind) and 45015 "Disorient", 8 s
  # each (Scripts.Housing.TikiLounge), the Hobo Train's 47135 "Blind Drunk", 4 s (Scripts.Housing.HoboTrain), and the
  # Containment Unit's 75581 "Ghastly Distraction" (Disorient), 18 s (Scripts.Housing.ContainmentUnit).
  # And the Marauder Cove's vial, 82232 "Drinking" (Stun), 2 s (Scripts.Housing.MarauderCove).
  @housing_plug_cc [45_013, 45_014, 45_015, 47_135, 75_581, 82_232]
  defp plug_cc?(t, spell4, caster),
    do: t.unit.guid == caster.guid and Map.get(caster, :type) == :player and Map.get(spell4, :id) in @housing_plug_cc

  # A quest's own spell, which its script has the player cast: 31105 "Q3751_Knockdown", 6 s
  # (`Scripts.CitizenConcerns`). No unit's activate spell, so `activate_cc?/4` does not take it.
  @quest_holds [31_105]
  # And a challenge's, whose row is aimed at the primary target: 36772 "Ch511 - Disable", which holds the rider for the
  # 6 s before the race (`Scripts.RavenokRacer`).
  @race_holds [36_772]
  defp quest_cc?(t, effect, spell4, caster) do
    held =
      case Map.get(effect, :targetFlags) do
        1 -> @quest_holds
        2 -> @race_holds
        _ -> []
      end

    t.unit.guid == caster.guid and Map.get(caster, :type) == :player and Map.get(spell4, :id) in held
  end

  # A Snare aimed at the primary target (targetFlags 2) of a spell for "yourself or an ally"
  # (Spell4TargetMechanics 4) that lasts until removed lands on the player who casts it: such a spell
  # slows its own caster. Two spells have such a row, both a quest's: 37625 "Slowed - Q6597" ("You're
  # slowed by the trailing Ravenok!") and 38060 "Webwood Larvae - Q6893". Only the Snare: the same
  # shape with Disable (12) would hold the player until something removed it.
  #
  # Nine spells have a timed one. Only the Webbed Wood's two land so (`@timed_own_slows`): the entrails'
  # 45479 "Slowed by sticky spider entrails!" (8 s, Scripts.Housing.SpiderEntrails; a recording shows it
  # slow the player) and 46021, its 12 s twin. The others (Raid Key 69898, Short-Term Fortune 55245,
  # Holding a Spirit Bomb 80449, the Cupcake Disguises 88661 to 88664) are left out: no source we have
  # shows them slow their caster.
  @self_or_ally 4
  @timed_own_slows [45_479, 46_021]
  defp own_slow?(t, effect, spell4, caster) do
    t.unit.guid == caster.guid and Map.get(caster, :type) == :player and
      Map.get(effect, :dataBits00) == 21 and Map.get(effect, :targetFlags) == 2 and
      ((Map.get(effect, :durationTime) || 0) == 0 or Map.get(spell4, :id) in @timed_own_slows) and
      match?(
        {:ok, %{spell4TargetMechanicId: @self_or_ally}},
        BezgelorData.Store.get_spell4_base(Map.get(spell4, :base_spell_id))
      )
  end

  defp activate_cc?(t, effect, spell4, caster),
    do:
      t.unit.guid == caster.guid and Map.get(caster, :type) == :player and
        Map.get(effect, :targetFlags) == 1 and Map.has_key?(effect, :dataBits00) and
        (ride_spell?(spell4, caster) or
           ((Map.get(effect, :durationTime) || 0) > 0 and activate_spell?(Map.get(spell4, :id))))

  # A CCState row on the primary target (Spell4Effects targetFlags 2) of a creature's own activate spell
  # (Creature2 `spell4IdActivate00` to `03`), cast by the player who used it: it lands on the used unit,
  # hostile or not. "Beat Deadstar Pugilist" (87571) throws him down (Knockdown), and so he lies on the
  # recordings of "So, Ye Wanna Be a Pirate". Of the 2,125 activate spells six have such a row that names its
  # state: 87571, "Snap Out of It!" 24301 and "Slap" 29247 (Knockdown 4 s), "Freeing Traveler" 42461 (2 s),
  # "Totem Incineration" 43140 (Disable 5 s) and "Mugging" 54146 (Root 4 s). A row that names no state (`dataBits00`: Diffuse Bomb 29217, Bottle
  # Toss 40839) is not read as Stun here, as on the player's side (`activate_cc?/4`), and a unit in a fight is as
  # before. Never a player, never another unit of the spell's area. The unit's interrupt armor, immunity and
  # resilience count.
  defp used_unit_cc?(t, effect, spell4, caster),
    do: (Map.get(effect, :dataBits00) || 0) > 0 and used_unit?(t, effect, spell4, caster)

  # Is `t` the unit a player used, and `effect` a row its own activate spell aims at it?
  defp used_unit?(t, effect, spell4, caster) do
    creature = Map.get(t.unit, :creature_id)

    Map.get(caster, :type) == :player and Map.get(t.unit, :type) == :creature and is_integer(creature) and
      Map.get(effect, :targetFlags) == 2 and idle?(t.unit) and
      activated_with?(creature, Map.get(spell4, :id))
  end

  # (A dead or evading unit takes no aura: the client would show a state that nothing takes off.)
  defp idle?(unit),
    do:
      Map.get(unit, :alive?, true) and not Map.get(unit, :evading?, false) and
        not Map.get(unit, :fighting?, false)

  # A timed Disguise row of a creature's own activate spell on the unit a player used: the unit shows the display of the
  # row's creature while the aura lasts (`CreatureView.look/1`, `Zone.Creatures`). The client does not draw it by itself:
  # the robbed Drunkard (87572) kept his coat, which the recording of "So, Ye Wanna Be a Pirate" shows him without.
  # Four activate spells have such a row: 87571, 87572, 39242 (a Soulrot Elixir, unseen until its DespawnUnit row takes it at 3 s) and 42906 (a trap that
  # stands nowhere). Those that last until removed (32230, 32454, 34867, 47536, 55248, 75778, 75831, 75844) stay as they were.
  defp used_look(t, %{dataBits02: look} = effect, spell4, caster) when is_integer(look) do
    with true <- (Map.get(effect, :durationTime) || 0) > 0,
         true <- Map.get(spell4, :id) in @own_states or used_unit?(t, effect, spell4, caster),
         {:ok, %{creature2DisplayGroupId: group}} <- BezgelorData.Store.get_creature_full(look),
         display when display > 0 <- BezgelorData.Store.display_info_for_group(group) do
      %{look: display}
    else
      _ -> %{}
    end
  end

  defp used_look(_t, _effect, _spell4, _caster), do: %{}

  @doc "Is Spell4 `spell4_id` one of the activate spells of Creature2 `creature_id`?"
  @spec activated_with?(pos_integer(), term()) :: boolean()
  def activated_with?(creature_id, spell4_id) do
    activate_spell?(spell4_id) and own_activate_spell?(creature_id, spell4_id)
  end

  defp own_activate_spell?(creature_id, spell4_id) do
    case BezgelorData.Store.get_creature_full(creature_id) do
      {:ok, row} -> Enum.any?(0..3, &(Map.get(row, :"spell4IdActivate0#{&1}") == spell4_id))
      _ -> false
    end
  end

  # A crowd control row whose state the client leaves on when it is told "removed" while it still has the spell's effect
  # (dataBits02 bit 4, read at 0x14045dbff). 83 rows have it: the Loftite Lift (71222), Divekick's Surge (72088) and many
  # of Redmoon Terror's among them. `AuraPackets.cc_remove/2` takes such a state off without the word.
  @outlives_removal 0x4
  defp outlives_removal?(effect),
    do: Bitwise.band(Map.get(effect, :dataBits02) || 0, @outlives_removal) != 0

  # The calmed plants' spells (85541, 85548: `Scripts.EmberwoodExtinguisher`), which a plant casts on itself: its Disguise
  # and FactionSet rows last until the unit goes, 4 s later by the same spell. A creature shows neither for a row without
  # an end, so they get one that the unit does not live to see.
  @own_state_ms 30_000
  defp own_state(effect, %{id: id}) when id in @own_states do
    effect
    |> Map.put(:durationTime, @own_state_ms)
    |> Map.update(:flags, 0, &Bitwise.band(&1 || 0, Bitwise.bnot(@flag_until_removed)))
  end

  defp own_state(effect, _spell4), do: effect

  # An until-removed state on a used unit has nothing to take it off: it ends with the spell's other rows on the
  # unit (87571: its Fluff and SetBusy, 4 s). With no such row it does not last (an instant state).
  # The client keeps such a row until removed whatever time it is sent, so the aura is marked `client_holds`
  # (`AuraPackets.for_events/3` takes it off in the order the client needs).
  defp until_other_rows_end(effect, spell4) do
    lasts =
      for row <- BezgelorData.Store.get_spell4_effects(Map.get(spell4, :id)),
          Map.get(row, :targetFlags) == 2,
          reduce: 0,
          do: (acc -> max(acc, Map.get(row, :durationTime) || 0))

    effect
    |> Map.put(:durationTime, lasts)
    |> Map.update(:flags, 0, &Bitwise.band(&1 || 0, Bitwise.bnot(@flag_until_removed)))
  end

  defp ride_spell?(spell4, caster),
    do: Map.get(spell4, :id) in (Map.get(caster, :ride_spells) || [])

  defp scene_cc?(t, caster, spell4),
    do:
      t.unit.guid == caster.guid and Map.get(caster, :type) == :player and
        Map.get(spell4, :id) in @scene_spells

  # An area spell that names whom it is for (its AoE TargetGroup, `AoeTargets.in_group?/2`) controls them, hostile or not:
  # Snow Ball Barrage 84032 knocks down Snow Man's Land's Lopp Vandals, who are neutral, and other players among the forts,
  # friends of the caster too. A player's casts only: what a creature's do is unchanged (77692 and 78059 of the SuperMall
  # have such a row).
  defp group_cc?(t, effect, spell4, caster),
    do:
      Map.get(caster, :type) == :player and t.unit.guid != caster.guid and
        Bitwise.band(Map.get(effect, :targetFlags) || 0, 4) != 0 and Map.get(t.unit, :alive?, true) and
        AoeTargets.in_group?(Map.get(spell4, :id), t.unit)

  @doc """
  Is `spell4_id` the activate spell (`spell4IdActivate00` to `03`) of some Creature2? The set is
  read from the creature table once (37 of the 445 spells with a caster-only CCState row are in it).
  """
  @spec activate_spell?(term()) :: boolean()
  def activate_spell?(spell4_id), do: MapSet.member?(activate_spells(), spell4_id)

  @doc "The set `activate_spell?/1` reads, built once (at start-up by `BezgelorWorld.Warmup`)."
  @spec activate_spells() :: MapSet.t(pos_integer())
  def activate_spells do
    case :persistent_term.get({__MODULE__, :activate_spells}, nil) do
      nil ->
        set =
          for c <- BezgelorData.Store.list(:creatures_full),
              k <- 0..3,
              id = Map.get(c, :"spell4IdActivate0#{k}"),
              is_integer(id) and id > 0,
              into: MapSet.new(),
              do: id

        if MapSet.size(set) > 0, do: :persistent_term.put({__MODULE__, :activate_spells}, set)
        set

      set ->
        set
    end
  end

  # As Caster's damage check (NexusForever target.CanAttack(caster)).
  defp hostile?(target, caster) do
    BezgelorWorld.Spell.Unit.attackable?(target) and Map.get(target, :alive?, true) and
      (Map.get(target, :health, 1) || 0) > 0 and target.guid != caster.guid and
      (BezgelorWorld.Zone.Duels.hostile?(target, caster) or
         BezgelorWorld.Pvp.Combat.hostile?(target, caster) or
         (not (Map.get(target, :type) == :player and Map.get(caster, :type) == :player) and
            Faction.units_hostile?(caster, target)))
  end

  # A SpellCounter row aimed at its own caster (a dash): the living caster's cast stops.
  defp own_counter?(target, caster),
    do: target.guid == caster.guid and Map.get(target, :alive?, true) and (Map.get(target, :health, 1) || 0) > 0

  defp float(bits, default) when is_integer(bits) and bits > 0 do
    case <<bits::unsigned-32>> do
      <<f::float-32>> -> f
      _ -> default
    end
  end

  defp float(_bits, default), do: default

  # The spells that set a proc off (dataBits07 the selector, dataBits08 the id; `Spell.Procs`):
  # none named (0 and 0) is any spell.
  # A Snare (CCState 21) takes the share of Movement Speed its CCStateAdditionalData row
  # (dataBits07) gives in dataFloat00: the tooltips print it as "Reduces Movement Speed by".
  # A row that names none keeps no share.
  @cc_snare 21
  defp snare_share(@cc_snare, effect) do
    case BezgelorData.Store.cc_state_additional_data(Map.get(effect, :dataBits07)) do
      %{ccStatesId: @cc_snare,dataFloat00: share} when share > 0 -> %{snare: min(share / 1, 1.0)}
      _ -> %{}
    end
  end

  defp snare_share(_cc, _effect), do: %{}

  # Illusionary Blades' "Proc" (Spell4Base 58437, every tier) names trigger 13, whose meaning
  # no source gives. Its tooltip (text 406167) says what this one does: extra damage with each
  # hit of Psychic Frenzy or Blade Dance, the spells of the group the row names, so it fires as
  # dealt damage (12). Other trigger-13 rows are left alone.
  @illusion_proc_base 58_437
  defp proc_trigger(13, %{base_spell_id: @illusion_proc_base}), do: 12

  defp proc_trigger(trigger, _spell4), do: trigger

  # Fury's tooltip (532091) and Indomitable's row (141806) agree on any damage taken.
  # The other five empty group selectors belong to item effects with no such evidence.
  @fury_proc 141_744
  defp proc_filter(0, 0, _row), do: nil
  defp proc_filter(2, 0, @fury_proc), do: nil
  defp proc_filter(selector, id, _row), do: {selector, id}

  # ActionSetLib.CodeEnumShortcutSet: VehicleBar 0, PrimaryPetBar 1, PetMiniBar0..4 2-6,
  # FloatingSpellBar 7. An ActionBarSet row's slot word is not that enum: 0 is the floating bar and 1
  # the bar in the action bar's place (see the moduledoc). The stock add-ons draw no other bar in slot 1
  # than a pet's, so a player without a pet saw nothing there.
  @vehicle_bar 0
  @floating_spell_bar 7

  defp bar_slot(0), do: @floating_spell_bar
  defp bar_slot(1), do: @vehicle_bar
  defp bar_slot(slot), do: slot

  # A weapon worn with a DisguiseOutfit whose ability no row of the client names a bar for: its
  # aura shows the ActionBarShortcutSet that holds the ability, as an ActionBarSet row's does.
  # Rocket Launcher Equipped (47730), the Anti-Air Defense Tower's launcher, holds Steamglider
  # Flurry's ability, Target Painting (77109), the one button of set 448; retail cast it from the
  # challenge tracker's button, which this server does not show (`Zone.PlayerChallenges`). Designed
  # (docs/design/designed-values.md, "Steamglider Flurry").
  # (shown in the FloatingSpellBar slot, as an ActionBarSet row whose slot word is 0)
  # These Kicks (72268), the Strain Maw's, hold Give 'Em the Boot's kick (72335), which no set of the
  # client holds: set 1532, one button with another kick (71680, "Cosmic Kick"), stands in for it, and
  # its button casts the Strain Maw's (`bar_spell/2`). Designed (docs/design/designed-values.md, "Give
  # 'Em the Boot").
  #
  # The Bot Workshop's Spiderbot Disguise (41433) is one of the spells the client draws no buff icon for (Spell4 uiFlags
  # 0x2), so there is nothing to right-click, and no set of the client holds its own "Housing - Remove Disguise" (77189).
  # Set 416, one button with a cross (44749, which takes a Squirg off), stands in: of the client's buttons that
  # take something off, the one that may be pressed under the disguise's Ability Restriction. Designed
  # (docs/design/designed-values.md, "Bot Workshop").
  #
  # The hologram of the Lightning (70548), Ride the Lightning's (challenge 1038), holds Thunder Call (58634), the first
  # button of set 492, which no row names (docs/design/designed-values.md, "Ride the Lightning").
  @weapon_bars %{47_730 => 448, 72_268 => 1532, 41_433 => 416, 70_548 => 492}
  defp weapon_bar(spell4_id) do
    case Map.get(@weapon_bars, spell4_id) do
      nil -> %{}
      set_id -> %{action_bar: %{shortcut_set: bar_slot(0), set_id: set_id}}
    end
  end

  # Aura => the spells its bar's buttons cast in place of the ones the client's set names.
  @bar_stand_ins %{72_268 => %{71_680 => 72_335}, 41_433 => %{44_749 => 77_189}}

  @doc """
  The spell a bar button that names `spell4_id` casts for a player with these auras
  (`%{key => aura}`): the one an aura's stand-in bar is for (These Kicks: the Strain Maw's kick), else
  `spell4_id` itself.
  """
  @spec bar_spell(map() | nil, non_neg_integer()) :: non_neg_integer()
  def bar_spell(auras, spell4_id) do
    Enum.find_value(auras || %{}, spell4_id, fn {_key, aura} ->
      get_in(@bar_stand_ins, [Map.get(aura, :spell4_id), spell4_id])
    end)
  end
end
