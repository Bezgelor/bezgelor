defmodule BezgelorWorld.Spell.SupportEffects do
  @moduledoc """
  Instant effects the other classes' starting abilities need, run by
  `BezgelorWorld.Spell.Caster` on each selected target. NexusForever has no
  handlers for these (beyond packet models), so each is designed from the
  client tables:

    * Heal (10): `DamageCalculator.heal/4` on a friendly, living player (the
      caster, or another player it can't attack; creatures aren't healed),
      capped at the missing health. The primary heal result travels in ServerSpellGo
      or an impact announce. The zone applies `{:heal, guid, amount}`.
      Mind Over Body, Reverie, Vitality Burst, Runic Healing, Crisis Wave, Emission.
      Periodic rows (tickTime > 0, Mending Probes' HoT) are left to the aura
      framework.
    * Absorption (29): an absorb shield of the same formula (no crit, no
      dataBits) plus dataBits01 as a flat float amount. The aura carries the
      grant and its duration. Damage spends the player's `:absorb` pool first.
      Phantasmal Armor, Runes of Protection, Spectral Form. Showing it as a
      buff (ServerSpellBuffsAdd) belongs to the aura framework.
    * ForcedMove (3) on the caster: moves it dataBits02 metres (a float, 20 for
      Gate) along its facing, as `{:forced_move, guid, position}` (with the row's time for a
      creature's own charge: `timed/3`); the zone moves
      it and tells everyone (ServerEntityCommand SetPosition). A row of kind 6, 7, 11, 14 or 15 is
      listed for a player instead, whose client flies it: when the player casts it on itself, or a
      non-player unit does that is not hostile to the player or whose spell does no damage, one row
      per cast (`lifts_player?/5`). Snow Blast's kind 12 row, a throw away from its caster, is
      listed the same way. A kind 4 or 12 row of `@thrown_away`, a throw away from the caster too, is
      listed for a player when the caster is not a player.
    * ProxyRandomExclusive (96): casts one of up to five spells (dataBits00,
      02, 04, ...), each with a weight (01, 03, 05, ...): the Spellslinger's
      auto-attack picks Pistol Shot 1 or 2 at 50/50.
    * ModifySpellCooldown (73) on the caster: `{:modify_cooldown, selector, id,
      mode, value}` for the caster to apply (dataBits00 the selector, 01 the id it
      selects by, 02 the mode, 03 a float; `Spell.CooldownModifier` says what each
      means): Charged Shot C1 clears its cooldown, Impale takes 1.5 s off Punish's.
    * CooldownReset (108): a row with no data ends every running cooldown of the unit it
      lands on, the caster's (`{:modify_cooldown, ...}`) or another unit's
      (`{:modify_cooldown_of, ...}`), as a ModifySpellCooldown that matches every cooldown and
      sets it to 0 ms. 8 of the 10 rows carry no data (Protogames Academy's "IA Cycle - Reset
      Cooldowns" 76329, which every Shield and Destroy of the first room's bosses proxies on
      the group; Mordechai's Treasure Hunter; the vending machines' drinks). The other two
      (72378, 74652) carry data whose meaning is not known, and do nothing. Designed
      (docs/design/designed-values.md, "CooldownReset").
    * ActivateSpellCooldown (146) on the caster: `{:activate_cooldown, base}` for the caster to start the
      cooldown of its ability `base`. One row has the type, 231973 of "Fusion Probe - Remove Fluff" (88590):
      dataBits00 0 and dataBits01 63410, the selector (Spell4Base) and the ability that the first press's
      ModifySpellCooldown row 231891 names as it cuts that cooldown to 1 s for the second press. dataBits02 (1)
      is not read. Derived from the name and those two rows (docs/design/designed-values.md, Fusion Probe).
    * Fluff (17): nothing, but listed in ServerSpellGo like NexusForever's
      empty Fluff handler (the client plays its visuals).
    * RavelSignal (81): nothing, listed in ServerSpellGo for the client. The client has a
      "Ravel" runtime of its own (a profile report string, `Spell4.ravelInstanceId`,
      `SoundZoneKit.ravelInstanceId`) and the row is a signal into it: `dataBits00` a
      mode (1 for 62% of the 5,262 rows, then 4, 5, 2, 3), `dataBits01` the signal
      (3,503 distinct values), `dataBits02` and up rarely set. Evidence that the
      server has nothing to do: NexusForever has no handler; `dataBits01` does not name
      a quest objective (the spells whose objective it is, 9 rows checked, name another
      quest's objectives) or a creature; the rows sit on spells whose credit comes from
      other rows (a Departures Terminal's Activate, Q3222's cast at its map marker, a
      quest ability's own SpellSuccess), so dropping the signal loses a visual, not
      progress. 61 quest items and about 40 quests carry one; none of the server's credit
      routes reads it. A creature's execution hands the units its rows reached and their
      signals to the creature's scripts (`Spell.Caster`, `on_ravel_signal`): a script that
      counts what the row marks, as the Protostar Hazard Training Course counts the hits of
      its hazards (signal 15625, in the phase that hurts).
    * ChangeDisplayName (82): nothing, listed in ServerSpellGo for its target; the client renames
      the unit. WildStar64.exe 1.7.8.16042: the reader of a target's effect entries (0x140718120)
      has a case of its own for type 82 (0x14071852e), whose 0x1405d9db0 looks up the row's
      `dataBits00` text (0x14034bdd0), finds the unit the effect is on, keeps its name (+0x150 of
      the effect) and sets the text as its name (0x14045b030). "Freeing Scanbot" (Spell4 31094,
      row 57386): the Trapped Scanbot becomes "Scanbot" (213169).
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerCombatLog
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Group.Manager, as: GroupManager
  alias BezgelorWorld.Spell.{
    AuraEffects,
    CooldownModifier,
    DamageCalculator,
    PersonalSpellModifiers,
    PropertyModifiers,
    SpellModification,
    Summons,
    Unit
  }

  alias BezgelorWorld.Zone.HealThreat

  @translocate BezgelorWorld.Zone.Translocate.base()
  @effect_forced_move 0x03
  @snow_blast 83_902
  @land_mine 39_279
  # The Disarm Explosions of the Marauder Mine and of the Exile Mine (`Scripts.DisarmedMines`).
  @disarmed_mines [26_443, 30_675]
  # Spells whose kind 4 row the player's client flies: Land Mine Proximity, the Knockback of the Nursery's Crumbling
  # Floor (`Scripts.CrumblingFloor`), and the blast of a rigged Cankertail (`Scripts.RiggedCankertails`). The strike of an
  # EDP station (`Scripts.BugZapper`) is a kind 12 row.
  @thrown_away [@land_mine, 70_394, 41_355, 36_374] ++ @disarmed_mines
  # The Retrorocket Pack's Fire Retrorockets (GitHub #3778), used in the flight out of the XAS cannon: until it lands the
  # client does not say where the player is, so a move of the server's copy would start at the cannon.
  @retrorockets 40_471
  # The damage types of Spell.Caster (@damage_types, @effect_transference, @effect_distributed_damage):
  # Damage, DistanceDependentDamage, Transference and DistributedDamage. A kind 11 row from a hostile
  # creature is listed only when its spell does none of these (`damaging_spell?/2`).
  @damage_types [0x08, 0x0C, 0x05, 0x21]
  @effect_proxy 0x1A
  @effect_heal 0x0A
  @effect_fluff 0x11
  @effect_absorption 0x1D
  @effect_modify_spell_cooldown 0x49
  @effect_cooldown_reset 0x6C
  @effect_activate_spell_cooldown 0x92
  # (a ModifySpellCooldown selector no row uses: it matches every cooldown, `CooldownModifier.matches?/3`)
  @every_cooldown -1
  @effect_proxy_random_exclusive 0x60
  @effect_heal_shields 0x76
  # HealShields dataBits04: the shield reboots, whatever the row restores (Analyze Weakness Tier 4's row 231544
  # restores nothing; "reboots your shield"). The shield's recharge starts at once (`PlayerResources.reboot_shield/1`).
  @reboots_shield 1
  @effect_modify_ability_charges 0x5A
  @effect_ravel_signal 0x51
  @effect_change_display_name 0x52

  # Spells whose RavelSignal row is not listed in ServerSpellGo (see apply/9 below).
  @ravel_signal_left_out [44_214]

  @combat_result_hit 2

  @doc "Effect types handled here."
  def types,
    do: [
      @effect_forced_move,
      @effect_heal,
      @effect_fluff,
      @effect_absorption,
      @effect_modify_spell_cooldown,
      @effect_cooldown_reset,
      @effect_activate_spell_cooldown,
      @effect_proxy_random_exclusive,
      @effect_heal_shields,
      @effect_modify_ability_charges,
      @effect_ravel_signal,
      @effect_change_display_name
    ]

  @doc "Effect types the server only lists in ServerSpellGo (the client acts on them)."
  def client_only_types, do: [@effect_ravel_signal, @effect_change_display_name]

  @doc """
  Heal `target` by `effect` from `caster` (an instant Heal or one HoT tick):
  NexusForever's formula, capped at the missing health. Returns the
  ServerSpellGo effect info and the actions (CombatLogHeal, `{:heal, guid,
  amount}`, `{:heal_landed, caster, target, source}` for a direct heal or shield heal, and
  `{:dealt_heal, caster, target, source}` for the caster's procs on a
  heal landed, `Spell.Procs` trigger 20, even when the target was at full health;
  `{:heal_crit, caster, target, source}` for a critical direct heal, trigger 147).
  Direct player health heals can also report a separate Multi-Heal and proc event.
  A timed heal keeps its rolls but settles both amounts against the target on impact,
  including the owner-specific healing modifiers active then.
  """
  @spec heal_target(map(), non_neg_integer(), map(), map(), map(), keyword()) :: {map(), list()}
  def heal_target(effect, effect_id, target, spell4, caster_unit, opts) do
    d = DamageCalculator.heal(caster_unit, target, effect, opts)
    # PvP Power adds to healing between members of a battleground team (Pvp.Combat).
    d =
      case BezgelorWorld.Pvp.Combat.heal_factor(caster_unit, target) do
        factor when factor == 1.0 -> d
        factor -> %{d | adjusted_damage: round(d.adjusted_damage * factor)}
      end

    heal = %{
      effect: effect,
      spell4: spell4,
      caster: caster_unit,
      roll: d,
      announce_cast_id: opts[:announce_cast_id],
      multi_heal_severity: roll_multi_heal_severity(caster_unit, target, d.adjusted_damage, opts),
      source: %{spell4_id: spell4.id, root_spell4_id: Keyword.get(opts, :root_spell4_id, 0)},
      # A direct heal (not a tick of a heal over time) also counts as a heal landed (Spell.Procs trigger 27).
      direct?: not Keyword.get(opts, :periodic, false)
    }

    info = %{entry: effect, effect_unique_id: effect_id}

    if opts[:defer_health_heal] do
      # Retain only attribution and the launch threat multiplier (property 132) until impact.
      caster =
        caster_unit
        |> Map.take([:guid, :type])
        |> Map.put(:properties, Map.take(Map.get(caster_unit, :properties) || %{}, [132]))

      heal = %{
        heal
        | caster: caster,
          spell4: %{id: spell4.id},
          effect: Map.take(effect, [:id, :threatMultiplier])
      }

      {Map.put(info, :hit_result, d.combat_result), [{:resolve_health_heal, target.guid, heal}]}
    else
      at = opts[:now] || System.monotonic_time(:millisecond)
      {result, actions} = land_health_heal(target, heal, at, Keyword.get(opts, :periodic, false))
      {Map.put(info, :damage, result), actions}
    end
  end

  @doc false
  @spec resolve_health_heal(map(), map(), integer()) :: {map(), [tuple()]}
  def resolve_health_heal(target, heal, at), do: land_health_heal(target, heal, at, true)

  defp land_health_heal(target, heal, at, primary_log?) do
    %{effect: effect, spell4: spell4, caster: caster_unit, roll: d, source: source} = heal
    missing = max(Map.get(target, :max_health, 0) - Map.get(target, :health, 0), 0)
    factor = PersonalSpellModifiers.heal_factor(caster_unit, target, at)
    amount = if factor == 1.0, do: d.adjusted_damage, else: trunc(d.adjusted_damage * factor)
    shield_room = shield_room(target)
    shielded = heal_to_shield(target, amount, shield_room)
    healed = min(amount - shielded, missing)
    overheal = amount - shielded - healed
    result = Map.merge(d, %{adjusted_damage: healed, overkill_amount: overheal})

    primary = cast_data(caster_unit, target, spell4, d.combat_result)

    actions =
      health_heal_actions(:heal, effect, caster_unit, target, primary, {healed, overheal, shielded}, primary_log?)

    landed =
      [{:dealt_heal, caster_unit.guid, target.guid, source}] ++
        if Map.get(heal, :direct?, false), do: [{:heal_landed, caster_unit.guid, target.guid, source}], else: []

    {extra_actions, extra_procs} =
      case max(round(amount * (heal.multi_heal_severity || 0.0)), 0) do
        0 ->
          {[], []}

        amount ->
          shielded = heal_to_shield(target, amount, shield_room - shielded)
          restored = min(amount - shielded, missing - healed)
          extra = cast_data(caster_unit, target, spell4, @combat_result_hit)

          extra_actions =
            health_heal_actions(
              :multi_heal,
              effect,
              caster_unit,
              target,
              extra,
              {restored, amount - shielded - restored, shielded}
            )

          # Like the primary heal, a positive extra heal lands even if it all overheals.
          {extra_actions, [{:dealt_multi_heal, caster_unit.guid, target.guid, source}]}
      end

    {result,
     actions ++
       extra_actions ++ crit_procs(d, caster_unit, target, source) ++
       heal_crit_procs(d, heal, caster_unit, target, source) ++ landed ++ extra_procs}
  end

  defp roll_multi_heal_severity(%{type: :player} = caster, %{type: :player}, amount, opts) do
    if Keyword.get(opts, :multi_heal, false),
      do: DamageCalculator.roll_multi_heal_severity(caster, amount, opts)
  end

  defp roll_multi_heal_severity(_caster, _target, _amount, _opts), do: nil

  # UnitProperty2 111 HealToShieldConversion ("Incoming Heal to Shield Conversion"), default 0: the share of a
  # health heal its target takes as shield instead. Reserve Power (Warrior AMP 61, row 141838, 0.2) says what a full
  # shield does (text 530923): what it cannot take is health again, so only what the shield has room for leaves the
  # heal. Players only: a shield heal lands on nothing else.
  @heal_to_shield_conversion 111

  defp heal_to_shield(%{type: :player} = target, amount, room) do
    share = Map.get(Map.get(target, :properties) || %{}, @heal_to_shield_conversion) || 0.0
    min(round(amount * min(max(share, 0.0), 1.0)), room)
  end

  defp heal_to_shield(_target, _amount, _room), do: 0

  # The unit with the health and shield that earlier rows of this execution left it (`Caster` `track_healing/3`).
  defp healed_so_far(unit) do
    unit
    |> Map.put(:health, Map.get(unit, :health_after, Map.get(unit, :health, 0)))
    |> Map.put(:shield, Map.get(unit, :shield_after, Map.get(unit, :shield, 0)))
  end

  defp shield_room(target),
    do: max((Map.get(target, :max_shield) || 0) - (Map.get(target, :shield) || 0), 0)

  # `{health restored, overheal, shield restored}` of one heal (`heal_to_shield/3` for the shield's part, which has
  # a log of its own, as a HealShields effect does). The threat is that of all it restored.
  defp health_heal_actions(kind, effect, caster, target, cast, {healed, overheal, shielded}, log? \\ true) do
    log = fn amount, overheal, type ->
      entry = {kind, %{amount: amount, overheal: overheal, effect_type: type, cast_data: cast}}
      {:to_all, :server_combat_log, encode(%ServerCombatLog{entry: entry})}
    end

    # The client logs the immediate primary heal from ServerSpellGo. Deferred
    # heals may replace this log with an impact announce in Spell.Caster.
    logs = if log?, do: [log.(healed, overheal, @effect_heal)], else: []
    heal = if healed > 0, do: [{:heal, target.guid, healed}], else: []

    shield =
      if shielded > 0,
        do: [log.(shielded, 0, @effect_heal_shields), {:heal_shield, target.guid, shielded}],
        else: []

    logs ++ heal ++ shield ++ HealThreat.action(caster, target, effect, healed + shielded, :heal)
  end

  @doc """
  Restore `target`'s shield by `effect` (a HealShields effect or tick).
  A deferred heal still includes the effect in ServerSpellGo, but resolves
  restoration, the combat log and threat from the target at impact.
  """
  @spec heal_shield_target(map(), non_neg_integer(), map(), map(), map(), keyword()) ::
          {map(), list()}
  def heal_shield_target(effect, effect_id, target, spell4, caster_unit, opts) do
    actions =
      case Keyword.pop(opts, :defer_shield_heal, false) do
        {true, opts} ->
          [
            {:resolve_shield_heal, target.guid,
             {effect, spell4, Unit.storable(caster_unit), opts}}
          ]
        {false, opts} -> shield_heal_actions(effect, target, spell4, caster_unit, opts)
      end

    {%{entry: effect, effect_unique_id: effect_id}, actions}
  end

  @doc "Resolve a shield heal and its log and threat against the given target state."
  @spec shield_heal_actions(map(), map(), map(), map(), keyword()) :: [tuple()]
  def shield_heal_actions(effect, target, spell4, caster_unit, opts) do
    d = DamageCalculator.heal(caster_unit, target, effect, Keyword.put(opts, :crit, false))
    restored = min(d.adjusted_damage, shield_room(target))

    log =
      encode(%ServerCombatLog{
        entry:
          {:heal,
           %{
             amount: restored,
             overheal: d.adjusted_damage - restored,
             effect_type: @effect_heal_shields,
             cast_data: cast_data(caster_unit, target, spell4, @combat_result_hit)
           }}
      })

    [{:to_all, :server_combat_log, log}] ++
      if(restored > 0, do: [{:heal_shield, target.guid, restored}], else: []) ++
      if(Map.get(effect, :dataBits04) == @reboots_shield,
        do: [{:reboot_shield, target.guid}],
        else: []
      ) ++
      HealThreat.action(caster_unit, target, effect, restored, :heal) ++
      shield_heal_landed(caster_unit, target, spell4, opts)
  end

  # A direct shield heal landed (Spell.Procs trigger 27: Invigorating Shields, Reboot, Hypercharge
  # name group 496, the Medic's shield heals), even one that restores nothing: Reboot's row reads the
  # target's shield itself. A tick of a shield heal over time does not count.
  defp shield_heal_landed(caster_unit, target, spell4, opts) do
    if Keyword.get(opts, :periodic, false),
      do: [],
      else: [
        {:heal_landed, caster_unit.guid, target.guid,
         %{spell4_id: spell4.id, root_spell4_id: Keyword.get(opts, :root_spell4_id, 0)}}
      ]
  end

  @doc """
  Run effect `type` on target `t` (at `index` in `targets`). `acc` is
  `{targets, actions, proxies}` as in `Caster`; returns the updated accumulator.
  """
  def apply(type, effect, effect_id, t, index, spell4, caster_unit, opts, acc)

  def apply(@effect_heal, effect, effect_id, t, index, spell4, caster_unit, opts, acc) do
    {targets, actions, proxies} = acc
    target = healed_so_far(t.unit)

    # Heals over time (tickTime: Mending Probes) belong to the aura framework.
    periodic? = (Map.get(effect, :tickTime, 0) || 0) > 0

    if not periodic? and healable?(target, caster_unit) do
      heal_opts = Keyword.put(opts, :multi_heal, not Keyword.get(opts, :periodic_origin, false))
      {info, new_actions} = heal_target(effect, effect_id, target, spell4, caster_unit, heal_opts)

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions ++ new_actions,
       proxies}
    else
      acc
    end
  end

  def apply(@effect_absorption, effect, effect_id, t, index, spell4, caster_unit, opts, acc) do
    {targets, actions, proxies} = acc
    target = t.unit

    if resource_healable?(target, caster_unit) do
      d = DamageCalculator.heal(caster_unit, target, effect, Keyword.put(opts, :crit, false))
      # The formula's part (the client's formula reads no dataBits for
      # Absorption) plus the flat dataBits01 amount (DamageCalculator.absorb_flat/1),
      # as the caster's ModifySpellEffect auras scale it (Shock Pulse's tier 8).
      amount =
        trunc(
          (d.adjusted_damage + DamageCalculator.absorb_flat(effect)) *
            SpellModification.absorb_multiplier(effect)
        )

      duration = Map.get(effect, :durationTime, 0) || 0

      # The zone grants the pool only when the player-cast aura lands.
      info = %{entry: effect, effect_unique_id: effect_id, time_remaining: if(duration > 0, do: duration, else: -1)}
      grant = if Map.get(caster_unit, :type) == :player, do: %{absorb: amount}, else: %{}
      aura = BezgelorWorld.Spell.AuraEffects.aura(effect, effect_id, spell4, caster_unit, grant)

      log =
        encode(%ServerCombatLog{
          entry:
            {:absorption,
             %{amount: amount, cast_data: cast_data(caster_unit, target, spell4, @combat_result_hit)}}
        })

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}),
       actions ++
         [
           {:to_all, :server_combat_log, log},
           {:apply_aura, target.guid, aura}
         ] ++ HealThreat.action(caster_unit, target, effect, amount, :absorb), proxies}
    else
      acc
    end
  end

  # A move the player's own client flies (ForcedMove kinds 6, 7, 11, 14 and 15, `lifts_player?/5`): the row is only
  # listed in ServerSpellGo, which the client turns into the move (docs/research/2026-10-13-leap-landing.md). The
  # server moves nothing: the rider's own movement says where it goes. A player is listed for a cast of its own (a
  # pad's spell it casts when it crosses the pad, `Zone.SpeedPads`, the Jet Boost of a power suit's bar, a toy), and
  # for one of a non-player, non-pet unit of the world that is not hostile to it (`Faction.units_hostile?/2`, the rule
  # combat uses) or whose spell does no damage (`damaging_spell?/2`: no Damage-type row in it or in a spell it
  # proxies). A hostile boss's damaging knock-up is not listed. A cast lists one such row for a player, the first in
  # effect order, so a spell with several (71951 has six) cannot stack its jumps.
  def apply(@effect_forced_move, effect, effect_id, t, index, spell4, caster_unit, opts, acc) do
    if lifts_player?(effect, t, spell4, caster_unit, elem(acc, 0)) do
      {targets, actions, proxies} = acc
      info = %{entry: effect, effect_unique_id: effect_id}

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions, proxies}
    else
      forced_move_action(effect, effect_id, t, index, spell4, caster_unit, Keyword.get(opts, :target_position), acc)
    end
  end

  # HealShields (118): the target's shield goes up by NexusForever's heal
  # formula (no crit), to its maximum (`Zone.PlayerResources.heal_shield/3`).
  # Emergency Reserves, Energize. dataBits04 = 1 also reboots it (`@reboots_shield`).
  # Periodic rows are Spell.AuraEffects'.
  def apply(@effect_heal_shields, effect, effect_id, t, index, spell4, caster_unit, opts, acc) do
    {targets, actions, proxies} = acc

    if healable?(t.unit, caster_unit) and Map.get(t.unit, :type) == :player do
      {info, new_actions} =
        heal_shield_target(effect, effect_id, healed_so_far(t.unit), spell4, caster_unit, opts)

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions ++ new_actions,
       proxies}
    else
      acc
    end
  end

  # ModifyAbilityCharges (90) on the caster: dataBits00 a Spell4Base,
  # dataBits01 the charges to add (the Warrior's Onslaught refills three
  # abilities' charges): `{:modify_charges, spell4_base_id, delta}`.
  def apply(@effect_modify_ability_charges, effect, effect_id, t, index, _spell4, caster_unit, _opts, acc) do
    {targets, actions, proxies} = acc

    if t.unit.guid == caster_unit.guid do
      info = %{entry: effect, effect_unique_id: effect_id}
      action = charge_modifier(effect)
      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions ++ [action], proxies}
    else
      acc
    end
  end

  # A RavelSignal row is left out of the ServerSpellGo of the spells in @ravel_signal_left_out: the
  # Spell4 44214 cast of the portal beside the Celestion arrival (objective_teleports.json, 37049)
  # is followed by a world change, and its signal is the one difference from the working portal
  # (33983) that the client crash of 2026-12-01 is suspected of. Designed, not client-tested.
  def apply(@effect_ravel_signal, _effect, _effect_id, _t, _index, %{id: id}, _caster_unit, _opts, acc)
      when id in @ravel_signal_left_out,
      do: acc

  # The Explorer's Translocate Beacon has no other row (`Zone.Translocate`).
  def apply(
        @effect_fluff,
        effect,
        effect_id,
        t,
        index,
        %{base_spell_id: @translocate},
        %{type: :player} = caster,
        _opts,
        acc
      ) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id}

    {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}),
     actions ++ [{:translocate, caster.guid}], proxies}
  end

  # (the spell of a personal station has no other row: `Spell.Summons.station/2`)
  def apply(type, effect, effect_id, t, index, spell4, caster_unit, _opts, acc)
      when type in [@effect_fluff, @effect_ravel_signal, @effect_change_display_name] do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id}
    station = if type == @effect_fluff, do: Summons.station(spell4, caster_unit), else: []

    {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions ++ station,
     proxies}
  end

  # A row that lasts carries its time in the Go, as any aura does; an instant one has none and goes out
  # with 0 (`Spell.Caster`, `time_remaining/2`).
  def apply(@effect_modify_spell_cooldown, effect, effect_id, t, index, spell4, caster_unit, _opts, acc) do
    {targets, actions, proxies} = acc

    if t.unit.guid == caster_unit.guid or Map.get(t.unit, :type) in [:player, :creature] do
      info = AuraEffects.timed(%{entry: effect, effect_unique_id: effect_id}, effect, spell4)
      modifier = CooldownModifier.from_effect(effect)

      changes =
        if t.unit.guid == caster_unit.guid do
          # Identify a restored aura so travel cannot shorten a running timer twice.
          case AuraEffects.cooldown_aura(effect, effect_id, t, spell4, caster_unit, modifier) do
            nil ->
              [modifier]

            %{cooldown_mod: _} = aura ->
              [{:apply_aura, t.unit.guid, aura}, {:lasting_cooldown_modifier, {spell4.id, effect.id}, modifier}]

            aura ->
              [{:apply_aura, t.unit.guid, aura}, modifier]
          end
        else
          # Affinity and the Engineer's bots change the target's running timers.
          {:modify_cooldown, selector, id, mode, value} = modifier
          [{:modify_cooldown_of, t.unit.guid, selector, id, mode, value}]
        end

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions ++ changes, proxies}
    else
      acc
    end
  end

  # ActivateSpellCooldown: the cooldown of the caster's ability dataBits01 starts (selector 0, a Spell4Base, as
  # `CooldownModifier`'s). A row with another selector or on another unit is not read: there is none.
  def apply(@effect_activate_spell_cooldown, effect, effect_id, t, index, _spell4, caster_unit, _opts, acc) do
    base = Map.get(effect, :dataBits01) || 0

    if t.unit.guid == caster_unit.guid and (Map.get(effect, :dataBits00) || 0) == 0 and base > 0 do
      {targets, actions, proxies} = acc
      info = %{entry: effect, effect_unique_id: effect_id}

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions ++ [{:activate_cooldown, base}],
       proxies}
    else
      acc
    end
  end

  # CooldownReset: every running cooldown of the unit the row lands on ends (a selector that matches
  # every cooldown, mode 3 with 0 ms: `Spell.CooldownModifier`). A row with data is not read.
  def apply(@effect_cooldown_reset, effect, effect_id, t, index, _spell4, caster_unit, _opts, acc) do
    {targets, actions, proxies} = acc

    action =
      cond do
        Enum.any?(0..9, &((Map.get(effect, :"dataBits0#{&1}") || 0) != 0)) -> nil
        t.unit.guid == caster_unit.guid -> {:modify_cooldown, @every_cooldown, 0, 3, 0.0}
        Map.get(t.unit, :type) in [:player, :creature] -> {:modify_cooldown_of, t.unit.guid, @every_cooldown, 0, 3, 0.0}
        true -> nil
      end

    case action do
      nil ->
        acc

      action ->
        info = %{entry: effect, effect_unique_id: effect_id}
        {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions ++ [action], proxies}
    end
  end

  def apply(@effect_proxy_random_exclusive, effect, effect_id, t, index, _spell4, caster_unit, opts, acc) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id, proxy: true}
    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

    choices =
      for i <- [0, 2, 4, 6, 8],
          spell = Map.get(effect, :"dataBits0#{i}", 0) || 0,
          spell > 0,
          do: {spell, Map.get(effect, :"dataBits0#{i + 1}", 0) || 0}

    case pick(choices, Keyword.get(opts, :random)) do
      nil ->
        {targets, actions, proxies}

      spell4_id ->
        target = if t.unit.guid == caster_unit.guid, do: %{}, else: %{target_id: t.unit.guid}
        proxy = Map.merge(%{spell4_id: spell4_id, proxy_effect_id: effect_id}, target)
        {targets, actions, proxies ++ [proxy]}
    end
  end

  # The kinds whose place only the player's client works out (its ForcedMove, WildStar64.exe 1.7.8 0x1405d6c10):
  # 11 an arc along the unit's facing; 6, 7 and 14 along the way the unit is moving at that moment (its velocity,
  # +0x1120), so a unit that stands still goes nowhere; 15 an arc to a unit (`flown_to/3`).
  @along_velocity [6, 7, 14]
  @arc_to_unit 15
  @client_flown [11, @arc_to_unit | @along_velocity]
  # dataBits05 bit 1: the unit a move is measured from is the caster, else the cast's primary target.
  @toward_caster 0x01

  # Is a row of those kinds listed for the player it lands on.
  defp lifts_player?(
         %{dataBits00: kind} = effect,
         %{unit: %{type: :player} = unit} = t,
         spell4,
         caster_unit,
         targets
       )
       when kind in @client_flown do
    cond do
      already_lifted?(t, effect) -> false
      kind == @arc_to_unit and flown_to(effect, targets, caster_unit) in [nil, unit.guid] -> false
      unit.guid == caster_unit.guid -> true
      true -> world_caster?(caster_unit, unit, Map.get(spell4, :id))
    end
  end

  # A kind 9 row of a pad's own spell (the hoverboard jump at Falkrin Dam 82857, `Zone.SpeedPads`): the client of the
  # rider who casts it flies it to the cast's primary target. Any other kind 9 row is moved as before.
  defp lifts_player?(
         %{dataBits00: 9} = effect,
         %{unit: %{type: :player, guid: guid}},
         _spell4,
         %{guid: guid},
         _targets
       ),
       do: pad_throw?(effect)

  # A kind 12 row (a throw straight away from the caster, dataBits01 to 02 metres far, up an arc of dataBits06) of
  # Snow Blast, which the cyclones of Ice-Shaper's Lair cast (`Scripts.Housing.IceShapersSquall`): the client flies
  # it as it does a kind 11 jump. Any other kind 12 row is moved as before.
  defp lifts_player?(
         %{dataBits00: 12},
         %{unit: %{type: :player} = unit},
         %{id: @snow_blast},
         caster_unit,
         _targets
       ),
       do: world_caster?(caster_unit, unit, @snow_blast)

  # The kind 4 row of Land Mine Proximity (the mines of the Volatile Field, `Zone.Hazards`): away from the mine, up an
  # arc of 18 m over 2.25 s. A retail recording shows the player thrown up by it, foe of the mine or not
  # (https://www.youtube.com/watch?v=hT6By_uK4Sc&t=1196); the client flies it. So it does the
  # Knockback of the Crumbling Floor above the Nursery, for who stands under the floor (25 m in 0.5 s, read from its row;
  # no recording shows somebody there), and Exploding Scrabs for who stands by a rigged body (5 m in 0.5 s, read from its
  # row; nobody stands there in the recordings either). Any other kind 4 row is moved as before. The kind 12 row of E.D.P.
  # Attack (Player) throws who used an EDP station out of turn 5 to 10 m back in 0.5 s, and the landing costs nothing
  # (https://www.youtube.com/watch?v=dLfSKeKixrU&t=1062, twice the same damage and no more).
  # The two Disarm Explosions throw 12 to 15 m away in 3 s. Their rows name no height (dataBits06) but a gravity
  # (dataBits04, 15), from which the client works one out: gravity * seconds² / 8, 17 m (WildStar64.exe 0x1405d6dca).
  defp lifts_player?(
         %{dataBits00: kind},
         %{unit: %{type: :player}},
         %{id: id},
         %{type: caster},
         _targets
       )
       when kind in [4, 12] and id in @thrown_away,
       do: caster != :player

  defp lifts_player?(_effect, _t, _spell4, _caster_unit, _targets), do: false

  # The unit a kind 15 row goes to. Not the unit it moves: the client divides by the distance between the two.
  defp flown_to(effect, targets, caster_unit) do
    if Bitwise.band(Map.get(effect, :dataBits05) || 0, @toward_caster) != 0,
      do: caster_unit.guid,
      else: Enum.find_value(targets, &(Bitwise.band(&1.flags, 0x02) != 0 and &1.unit.guid))
  end

  # A cast lists one of these rows per player: a later row of the same spell is not listed again.
  defp already_lifted?(t, effect) do
    spell_id = Map.get(effect, :spellId)

    Enum.any?(
      t.effects,
      &match?(%{entry: %{dataBits00: kind, spellId: ^spell_id}} when kind in @client_flown, &1)
    )
  end

  @doc """
  The players a cast throws, from the rows listed for its targets: `{:thrown, guid, delay_ms, ms}`, the row's delay
  before the arc begins (`delayTime`) and the arc's time (`flight_ms/1`). The first landing after such a throw costs no health
  (`BezgelorWorld.Zone.FallDamage.thrown/5`). A foe's throw is not among them, that of a unit which is neutral in the
  player's view and hates players included: whoever it throws lands as after any fall, unless the spell itself protects. The
  Land Mine's is among them: in the recording of its throws no landing costs any health. So are the disarmed mines'.
  """
  @spec thrown([map()], map()) ::
          [{:thrown, non_neg_integer(), non_neg_integer(), non_neg_integer()}]
  def thrown(targets, caster_unit) do
    for %{unit: %{type: :player} = unit, effects: effects} <- targets,
        %{entry: row} <- [Enum.find(effects, &client_flown?/1)],
        unit.guid == caster_unit.guid or Map.get(row, :spellId) in [@land_mine | @disarmed_mines] or
          not foe?(unit, caster_unit),
        do: {:thrown, unit.guid, Map.get(row, :delayTime) || 0, flight_ms(row)}
  end

  # How long the client flies the row. Kinds 11, 14 and 15 with an arc it hands to the player's own movement as a jump
  # (0x1403a0670): the speed upwards is what gravity 32 needs for the arc's height (dataBits06), whatever the row's time
  # (dataBits03, which Sky High leaves out), and the player's gravity brings it down. So a spell that also lowers the
  # gravity flies longer, and higher. The longer of the two times counts: the row's own is only right for the other kinds.
  @jumped [11, 14, 15]
  @unit_property_modifier 11
  @gravity_multiplier 130
  defp flight_ms(row) do
    time = Map.get(row, :dataBits03) || 0
    height = bits_to_float(Map.get(row, :dataBits06, 0))

    if row.dataBits00 in @jumped and height > 0.0,
      do: max(time, jump_ms(height, own_gravity(Map.get(row, :spellId)))),
      else: time
  end

  # Until the jump is back at the height it left: `gravity` times 32 for the first `lasts` seconds, then 32.
  defp jump_ms(height, {gravity, lasts}) do
    up = 8 * :math.sqrt(height)
    whole = up / (16 * gravity)

    seconds =
      if whole <= lasts do
        whole
      else
        at = up * lasts - 16 * gravity * lasts * lasts
        speed = up - 32 * gravity * lasts
        lasts + (speed + :math.sqrt(speed * speed + 64 * at)) / 32
      end

    round(seconds * 1000)
  end

  # The lower gravity a spell puts on the player it throws, and for how many seconds.
  defp own_gravity(spell_id) do
    Enum.find_value(BezgelorData.Store.get_spell4_effects(spell_id), {1.0, 0.0}, fn effect ->
      with %{effectType: @unit_property_modifier, dataBits00: @gravity_multiplier} <- effect,
           %{percentage: gravity} when gravity > 0.0 and gravity < 1.0 <-
             PropertyModifiers.from_effect(effect),
           ms when is_integer(ms) and ms > 0 <- Map.get(effect, :durationTime) do
        {gravity, ms / 1000}
      else
        _ -> nil
      end
    end)
  end

  # Whom the unit's casts can hurt, by the rule combat uses, but not a Friendly To All unit's: there the rule reaches
  # every player for the sake of its scripted hazards (`Faction.units_hostile?/2`), and the unit is no foe.
  defp foe?(player, unit) do
    Faction.units_hostile?(unit, player) and
      not Faction.friendly_to_all_faction?(Map.get(unit, :faction))
  end

  defp client_flown?(%{entry: %{effectType: @effect_forced_move, spellId: id}}) when id in @thrown_away, do: true

  defp client_flown?(%{entry: %{effectType: @effect_forced_move, dataBits00: kind} = row}),
    do: kind in @client_flown or pad_throw?(row)

  defp client_flown?(_effect), do: false

  defp pad_throw?(%{dataBits00: 9, spellId: id}), do: BezgelorWorld.Zone.SpeedPads.pad_spell?(id)
  defp pad_throw?(_effect), do: false

  # The caster is a unit of the world (not a player, nor a player's pet), and either not hostile to the
  # player or casting a spell that does no damage.
  defp world_caster?(caster_unit, unit, spell_id) do
    Map.get(caster_unit, :type) != :player and is_nil(Map.get(caster_unit, :owner_guid)) and
      (not Faction.units_hostile?(caster_unit, unit) or not damaging_spell?(spell_id))
  end

  # Does the spell hurt anything: a damage-type row in it, or in a spell it proxies (Cataclysm's damage
  # is in its proxied spell 72612). A Proxy row naming a Spell4Base (dataBits08 = 1) cannot be followed,
  # so counts as damage.
  defp damaging_spell?(spell_id, seen \\ []) do
    if spell_id in seen,
      do: false,
      else:
        Enum.any?(
          BezgelorData.Store.get_spell4_effects(spell_id),
          &damage_row?(&1, spell_id, [spell_id | seen])
        )
  end

  defp damage_row?(%{effectType: type}, _spell_id, _seen) when type in @damage_types, do: true

  defp damage_row?(%{effectType: @effect_proxy} = effect, spell_id, seen) do
    child = BezgelorWorld.Spell.ProxyRow.spell(effect)

    cond do
      Map.get(effect, :dataBits08, 0) == 1 -> true
      child > 0 and child != spell_id -> damaging_spell?(child, seen)
      true -> false
    end
  end

  defp damage_row?(_effect, _spell_id, _seen), do: false

  # A launch of the unit a player used: a ForcedMove row along the facing (kind 0 or 3) with a delay, in the unit's activate
  # spell. The player's own client flies it, held by a crowd control or not (WildStar64 1.7.8 0x1405d6c10 looks at none; it
  # only has to control the character), so the server moves nothing. The client keeps a row that has a delay until it is
  # told to carry it out: `{:execute_effect, guid, effect_id}`, in the impact the Caster times at the row's delayTime.
  # Taking the control for the flight would keep every key of the player's from working (the Retrorocket Pack of the XAS
  # cannon 37346, whose spell 40526 is the only one with such rows aimed at the caster; GitHub #3778).
  defp forced_move_action(effect, effect_id, t, index, spell4, caster_unit, aimed_at, {targets, actions, proxies} = acc) do
    info = %{entry: effect, effect_unique_id: effect_id}
    listed = fn info -> List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}) end

    cond do
      Map.get(spell4 || %{}, :id) == @retrorockets and t.unit.guid == caster_unit.guid ->
        {listed.(info), actions, proxies}

      launched_by_unit?(effect, t, spell4, caster_unit) ->
        {listed.(Map.put(info, :launch_delay, effect.delayTime)),
         actions ++ [{:execute_effect, t.unit.guid, effect_id}], proxies}

      true ->
        instant_forced_move(effect, effect_id, t, index, spell4, caster_unit, aimed_at, acc)
    end
  end

  defp launched_by_unit?(effect, t, spell4, caster_unit) do
    (Map.get(effect, :delayTime) || 0) > 0 and Map.get(effect, :dataBits00, 0) in [0, 3] and
      bits_to_float(Map.get(effect, :dataBits01, 0)) > 0.0 and t.unit.guid == caster_unit.guid and
      Map.get(caster_unit, :type) == :player and
      BezgelorWorld.Spell.AuraEffects.activate_spell?(Map.get(spell4, :id))
  end

  # A creature whose script moves it through this spell itself (`scripted_moves` in its script flags): its own
  # ForcedMove rows move nothing, on the server or the client (not listed), and the script moves and turns it (the
  # Cyclopean Parasite's Splattering Slime and Burrowing Assault, Scripts.InfestationCyclopean). Listed, the
  # Splattering Slime's kind 5 rows turned it half a turn where retail turns it a whole one (a client test).
  defp instant_forced_move(effect, effect_id, t, index, spell4, caster_unit, aimed_at, acc) do
    if scripted_move?(t, spell4, caster_unit),
      do: acc,
      else: move_unit(effect, effect_id, t, index, caster_unit, aimed_at, acc)
  end

  # A creature's own move takes its row's time (dataBits03, ms: Resounding Charge 53416 runs its 30 m in 2 s,
  # Bruising Rush 39867 its 15 m in 360 ms): `{:forced_move, guid, position, ms}`, which the zone makes along the
  # line (`Zone.CreatureCombat.carried/4`). Only an ordinary creature's (`timed_moves`, `Spell.Unit`), on itself. A hit
  # its spell casts at the landing waits for its own row (`Spell.Caster` `proxy_wait/3`: the Berserker Stalker's Pounce
  # 43864 is there in 250 ms, its hit 43865 comes at 350 ms).
  defp timed({:forced_move, guid, position} = move, effect, caster_unit) do
    ms = Map.get(effect, :dataBits03) || 0

    if ms > 0 and guid == caster_unit.guid and Map.get(caster_unit, :timed_moves, false),
      do: {:forced_move, guid, position, ms},
      else: move
  end

  defp scripted_move?(t, spell4, caster_unit) do
    t.unit.guid == caster_unit.guid and
      Map.get(spell4 || %{}, :id) in Map.get(caster_unit, :scripted_moves, [])
  end

  # For Tier 8 Whirlwind (53596), text 516891 gives the direction of kind 3 on another unit. Collapse's
  # Pull (texts 320951 and 514611 to 514618) names 72356, "Generic Pull - 10m", the same row but for its
  # dataBits05. Other moves of that kind still have no reading on a target.
  @move_ahead 3
  @ahead_pulls [53_596, 72_356]

  # Portable Black Hole's Large Pull (text 767162): every tier's hole casts it at the foe it opened on. The hole is at
  # the cast's primary target, where the 6 m circle of its damage lies too (88034, TelegraphDamage 16382, at the
  # target), not at the Engineer.
  @pulls_to_primary [88_035]

  # `aimed_at`: where a creature's cast was aimed when it started (nil for a player's).
  defp move_unit(effect, effect_id, t, index, caster_unit, aimed_at, acc) do
    {targets, actions, proxies} = acc

    bits =
      case Map.get(effect, :dataBits02, 0) do
        0 -> Map.get(effect, :dataBits01, 0)
        bits -> bits
      end

    distance = bits_to_float(bits)
    mode = Map.get(effect, :dataBits00, 0)

    # Other units are only pushed or pulled when hostile to the caster, but a player's pull also
    # brings in the members of the player's own group, or of its team in a match, that it reaches (Medic's
    # Extricate: "Restore ... health and Pull N party members", ForcedMove kind 9 on its telegraph's targets;
    # GitHub #2618).
    destination =
      cond do
        t.unit.guid == caster_unit.guid ->
          self_move(mode, caster_unit, distance, primary_target(targets, caster_unit) || aimed_point(caster_unit, aimed_at))

        ally_pull?(mode, t.unit, caster_unit) ->
          target_move(mode, t.unit, caster_unit, distance)

        fetched?(effect, t.unit, caster_unit) ->
          target_move(mode, t.unit, caster_unit, distance)

        # (not one immune to crowd control: a script's `cc_immune`, Wrathbone; nor a gathering
        # node, entity type 5, a fixed object: Grapple pulled a tree, issue 2577; nor a wreck there to be
        # destroyed, entity type 2). A player's pet between
        # two players counts as its owner (`Zone.Pets.with_owner_side/2`).
        Map.get(t.unit, :type) == :creature and Map.get(t.unit, :alive?, true) and
            not Map.get(t.unit, :cc_immune?, false) and Map.get(t.unit, :entity_type) not in [2, 5] and
            (BezgelorWorld.Zone.Duels.hostile?(t.unit, caster_unit) or
               BezgelorWorld.Pvp.Combat.hostile?(t.unit, caster_unit) or
               Faction.units_hostile?(caster_unit, t.unit)) ->
          cond do
            Map.get(effect, :spellId) in @pulls_to_primary ->
              pull_to_primary(t.unit, primary_target(targets, caster_unit))

            mode == @move_ahead and Map.get(effect, :spellId) in @ahead_pulls ->
              pull(t.unit, caster_unit, distance)

            true ->
              target_move(mode, t.unit, caster_unit, distance)
          end

        true ->
          nil
      end

    case destination do
      nil ->
        acc

      destination ->
        info = %{entry: effect, effect_unique_id: effect_id}

        {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}),
         actions ++ [timed({:forced_move, t.unit.guid, destination}, effect, caster_unit)], proxies}
    end
  end

  # A weighted pick among {spell4_id, weight}; equal chances when no weights.
  # A critical heal (combat result 1): the healer's procs on a critical (Spell.Procs trigger 145),
  # as for a critical hit (`Spell.Caster`).
  defp crit_procs(%{combat_result: 1}, caster_unit, target, source),
    do: [{:dealt_crit, caster_unit.guid, target.guid, source}]

  defp crit_procs(_d, _caster_unit, _target, _source), do: []

  # A critical direct heal (not a tick of a heal over time): the healer's procs on a critical heal
  # (Spell.Procs trigger 147: Spectral Shield, Burst Power, Hyper Shield).
  defp heal_crit_procs(%{combat_result: 1}, %{direct?: true}, caster_unit, target, source),
    do: [{:heal_crit, caster_unit.guid, target.guid, source}]

  defp heal_crit_procs(_d, _heal, _caster_unit, _target, _source), do: []

  defp pick([], _random), do: nil

  defp pick(choices, random) do
    total = choices |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    random = random || fn low, high -> low + :rand.uniform(high - low) - 1 end

    if total <= 0 do
      choices |> Enum.at(random.(0, length(choices))) |> elem(0)
    else
      roll = random.(0, total)

      Enum.reduce_while(choices, roll, fn {spell, weight}, left ->
        if left < weight, do: {:halt, {:picked, spell}}, else: {:cont, left - weight}
      end)
      |> case do
        {:picked, spell} -> spell
        _ -> choices |> List.last() |> elem(0)
      end
    end
  end

  @doc """
  Can `caster` heal `target`? Duel and team restrictions apply, but players
  may otherwise heal each other regardless of faction. Friendly creatures
  such as the Combat Training Room's M.A.C. can receive health heals. Players
  cannot heal creatures spawned solely for another player.
  A player's pet can heal itself and whom its owner can (`:heals_as`, `Zone.Pets.with_owner_power/2`).
  """
  @spec healable?(map(), map()) :: boolean()
  def healable?(target, caster) do
    healer = Map.get(caster, :heals_as) || caster

    # Check before AoeTargets ranks allies, so a private unit cannot take another ally's place.
    visible = Unit.shown_to_caster?(target, healer)

    # Not a duel opponent, and a duellist only by itself (Zone.Duels).
    visible and not BezgelorWorld.Zone.Duels.hostile?(target, caster) and
      not BezgelorWorld.Zone.Duels.interferes?(target, caster) and
      not BezgelorWorld.Pvp.Combat.opposed?(target, healer) and
      Map.get(target, :alive?, true) and (Map.get(target, :health, 1) || 0) > 0 and
      (target.guid == caster.guid or
         (Map.get(target, :type) in [:player, :creature] and
            not Faction.can_attack?(Map.get(target, :faction, 166), Map.get(healer, :faction, 166))) or
         (Map.get(target, :type) == :player and Map.get(healer, :type) == :player))
  end

  @doc "Check periodic shield and absorb eligibility without adding player resources to creatures."
  @spec resource_healable?(map(), map()) :: boolean()
  def resource_healable?(target, caster) do
    # Creatures have no absorb pool, and a player's periodic shield heal is not
    # given to one. Preserve existing creature-cast encounter auras.
    (Map.get(caster, :type) != :player or Map.get(target, :type) == :player) and
      healable?(target, caster)
  end

  # ForcedMove dataBits00 is the kind of move (designed reading of how the
  # tables use it; dataBits01/02 the distance, 03 the time, 06 the arc height):
  #   0, 3    - along the caster's facing (Gate 0 blinks 20 m, Leap 3 and
  #             Projected Spirit 3 jump)
  #   1       - the caster backwards: the client's test spells 1120 and 1121 are
  #             "Self Blink Forwards" (kind 0) and "Self Blink Backwards" (kind 1), and
  #             the Medic's Restrictor (1) says "Blink backward" (GitHub #2911)
  #   4, 12   - away: the caster backwards (Tactical Retreat, Fade Out, Urgent
  #             Withdrawal), any other target away from the caster (the 1,767
  #             "damage and knockback" rows)
  #   9, 10   - to the target: the caster to its primary target (Pounce,
  #             False Retreat's return), a target pulled to the caster
  #   8, 13   - a target pulled to the caster; the caster itself to its primary
  #             target (8 on the caster: Rip Blink to Target, Shadow Step,
  #             Burrowed Ambush, the creatures' lunging Bite and Strike)
  # Kinds 6, 7, 11, 14 and 15 on a player are its own client's to fly (`lifts_player?/5`). The rest (2 warp,
  # 5 knock-up, and those five and 0, 1 and, but for `@ahead_pulls`, 3 on another unit) move nothing here.
  @move_forward [0, 3]
  @move_away [4, 12]
  @self_back [1 | @move_away]
  @move_to [9, 10]
  @move_pull [8, 13]
  @stop_short 1.5
  @no_move 0.01

  # A blink or jump of a hair's breadth moves nothing: the row turns its unit in place (Gromka's
  # Fire Totems' Spin Left / Spin Right, 76211 / 76212, 0.000001 m; the housing Proto Hazards'
  # 0.001 m), and a move to where it stands would cut the turn short.
  defp self_move(mode, _caster, distance, _target) when mode in [1 | @move_forward] and abs(distance) < @no_move,
    do: nil

  defp self_move(mode, caster, distance, _target) when mode in @move_forward,
    do: forward(caster.position, yaw(caster), distance)

  defp self_move(mode, caster, distance, _target) when mode in @self_back,
    do: forward(caster.position, yaw(caster), -distance)

  # (onto a unit a script made untargetable, not short of it: a place to land with no body to stop at, Wrathbone's
  # Leap Target. Short of it, he stood 1.5 m off his perch and off the room's middle)
  defp self_move(mode, caster, _distance, %{position: to} = target) when mode in @move_to or mode in @move_pull,
    do: toward(caster.position, to, if(Map.get(target, :untargetable?, false), do: 0.0, else: @stop_short))

  defp self_move(_mode, _caster, _distance, _target), do: nil

  # A creature's move to its target whose target has left the cast's telegraphs (no primary target
  # now): it goes where the cast was aimed, as an ore wurm's Undermine burrows to its circle whether
  # the player stayed in it or not (a community tester, 2026-12-15).
  defp aimed_point(%{type: :creature}, {_, _, _} = at), do: %{position: at}
  defp aimed_point(_caster, _aimed_at), do: nil

  defp target_move(mode, target, caster, distance) when mode in @move_away do
    {x, y, z} = target.position
    {cx, _cy, cz} = caster.position
    {dx, dz} = {x - cx, z - cz}
    len = :math.sqrt(dx * dx + dz * dz)

    if len < 0.01,
      do: forward(target.position, yaw(caster), distance),
      else: {x + dx / len * distance, y, z + dz / len * distance}
  end

  defp target_move(mode, target, caster, _distance) when mode in @move_to or mode in @move_pull,
    do: toward(target.position, caster.position, @stop_short)

  defp target_move(_mode, _target, _caster, _distance), do: nil

  # A quest's hook brings the thing it is cast at, which is nobody's foe: the Grapply Hook (79640) and Gizmo's parts
  # ("All Broke Up" 9958). The caster aims it at one unit, so nothing beside that is moved.
  @fetching_spells [79_640]
  @fetched [70_247, 70_248, 70_249]
  defp fetched?(effect, unit, caster),
    do:
      Map.get(effect, :spellId) in @fetching_spells and Map.get(caster, :type) == :player and
        Map.get(unit, :creature_id) in @fetched

  # (whatever its faction: a group may hold both, and any player may heal any other; `healable?/2` leaves out duel
  # and match opponents)
  defp ally_pull?(mode, target, caster) do
    (mode in @move_to or mode in @move_pull) and Map.get(caster, :type) == :player and
      Map.get(target, :type) == :player and same_side?(caster, target) and healable?(target, caster)
  end

  # Two players of one group (a raid is one group too), or of one team in a battleground or an arena: a match
  # puts its teams in no group (`Matching.Manager.match_group/2`).
  defp same_side?(%{pvp_team: team}, %{pvp_team: team}) when team != nil, do: true

  defp same_side?(%{character_id: caster_id}, %{character_id: target_id})
       when is_integer(caster_id) and is_integer(target_id),
       do: target_id in GroupManager.members(caster_id)

  defp same_side?(_caster, _target), do: false

  # Toward the caster, `distance` at most and never nearer than the stop of the other pulls.
  defp pull(%{position: {x, _, z} = from}, %{position: {cx, _, cz} = to}, distance) do
    apart = :math.sqrt((cx - x) * (cx - x) + (cz - z) * (cz - z))
    toward(from, to, max(@stop_short, apart - distance))
  end

  # To the unit the cast was aimed at, short of it as the other pulls are; that unit stays where it is.
  defp pull_to_primary(_unit, nil), do: nil
  defp pull_to_primary(%{guid: guid}, %{guid: guid}), do: nil
  defp pull_to_primary(unit, primary), do: toward(unit.position, primary.position, @stop_short)

  # A point `stop` short of `to`, coming from `from` (height of `to`).
  defp toward({fx, _fy, fz}, {tx, ty, tz}, stop) do
    {dx, dz} = {tx - fx, tz - fz}
    len = :math.sqrt(dx * dx + dz * dz)

    if len <= stop,
      do: {fx, ty, fz},
      else: {tx - dx / len * stop, ty, tz - dz / len * stop}
  end

  defp primary_target(targets, caster) do
    Enum.find_value(targets, fn t ->
      if Bitwise.band(t.flags, 0x02) != 0 and t.unit.guid != caster.guid, do: t.unit
    end)
  end

  # Forward is (-sin yaw, -cos yaw) in x/z, as telegraphs are placed
  # (BezgelorCore.Telegraph.rotate_point of a +z offset).
  defp forward({x, y, z}, yaw, distance),
    do: {x - :math.sin(yaw) * distance, y, z - :math.cos(yaw) * distance}

  defp yaw(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_), do: 0.0

  defp cast_data(caster, target, spell4, result),
    do: %{caster_id: caster.guid, target_id: target.guid, spell4_id: spell4.id, combat_result: result}

  @doc false
  def bits_to_float(bits) when is_integer(bits) do
    case <<bits::unsigned-32>> do
      <<value::float-32>> -> value
      _ -> 0.0
    end
  end

  def bits_to_float(_), do: 0.0

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  @doc false
  def charge_modifier(%{effectType: @effect_modify_ability_charges} = effect) do
    {:modify_charges, Map.get(effect, :dataBits00, 0),
     BezgelorWorld.Spell.Vital.signed(Map.get(effect, :dataBits01, 0))}
  end

  def charge_modifier(_effect), do: nil
end
