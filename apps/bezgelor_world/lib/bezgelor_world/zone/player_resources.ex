defmodule BezgelorWorld.Zone.PlayerResources do
  @moduledoc """
  A player's class resources, ability charges and absorb shield as its zone
  instance keeps them (in its player info), as pure functions. Each returns
  the new player info and what to send: `{:to_all, opcode, binary}` (every
  player in the zone) or `{:to_player, opcode, binary}`.

    * Entry (`enter/2`): the resources that start full (Focus, Suit Power,
      Spell Power, Endurance, Dash, and a Medic's Actuators;
      `BezgelorWorld.Spell.Vital.initial/2`) and the abilities with charges
      (ServerSpellAbilityCharges with the held rank's available count, full
      unless the pool carries spent charges from the previous map).
    * `modify_vital/5`: a VitalModifier or a cost; the Stat update goes to
      everyone, except Endurance and Dash (Stats 2 and 9), which only the
      player's own sprint meter shows (the SprintMeter addon): to the player.
    * `regen/6`: Focus, Suit Power, Spell Power, Endurance and Dash refilling
      over time, and a Medic's Actuators out of combat (`regen_endurance/3`:
      Endurance alone, which the zone refills every 100 ms). A Warrior's Kinetic
      Energy drains on a clock of its own (`drain_kinetic/3`). Maximums and rates are
      the player's properties with its aura modifiers
      (`effective_properties/1`: a Walatiki carrier's -200 Dash maximum), and
      `clamp/2` lowers a resource whose maximum dropped.
    * Absorb shields (`add_absorb/3`, `stack_absorb/5`, `consume_absorb/3`,
      `absorb_left/2`): one active pool at a time. Each surviving aura keeps
      its own remainder and deadline if another grant takes over. What the
      active pool has left is Stat 22, sent to everyone when it changes
      (`show_absorb/3`).
  """

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerEntityStatUpdateFloat
  alias BezgelorWorld.Spell.{Charges, Vital}
  alias BezgelorWorld.Zone.SpecHooks

  # Resource1, a class's builder (a Warrior's Kinetic Energy), and the Warrior's class id.
  @builder 6
  @warrior 1
  @out_of_combat_builders [2, 3]

  @type outbound :: [{:to_all | :to_player, atom(), binary()}]

  @doc "Starting resources and charges for a player entering the zone."
  @spec enter(map(), non_neg_integer()) :: {map(), outbound()}
  def enter(info, guid) do
    vitals = Vital.initial(info.properties, player_class(info))
    stats = for {vital, value} <- vitals, do: stat_update(guid, Vital.stat(vital), value)

    charges = charge_packets(info)

    info =
      Map.merge(info, %{
        vitals: vitals,
        absorbs: %{},
        absorb_owner: nil,
        absorb_shown: 0,
        shield: nil,
        shield_hit_at: nil
      })

    shield = if shield_max(info) > 0, do: [shield_stat(guid, shield_max(info))], else: []
    {info, stats ++ shield ++ charges}
  end

  @doc """
  ServerSpellAbilityCharges for each of the player's abilities that has charges
  at the tier the player holds it at (the active set's), with the charges it
  has left. An ability can gain its charges at a later tier (Tremor, Spell4Base
  21806: a 7.5 s cooldown at tiers 1-4, two charges recharging in 7.5 s from
  tier 5, Spell4 49922), and the client shows none until it is told a count:
  sent on entry and whenever the tiers or the active set change.
  """
  @spec charge_packets(map()) :: outbound()
  def charge_packets(info) do
    held = Map.get(Map.get(info, :caster) || %{}, :charges, %{})

    for base when is_integer(base) <- get_in(info, [:spells, :abilities]) || [],
        {:ok, spell4} <- [Store.get_spell4_for_tier(base, SpecHooks.tier(info, base))],
        Charges.max(spell4) > 0 do
      {:to_caster, opcode, bin} = Charges.packet(spell4, Charges.count(held, spell4))
      {:to_player, opcode, bin}
    end
  end

  @doc "Change a vital (class-specific vitals resolve through the player's class)."
  @spec modify_vital(map(), non_neg_integer(), non_neg_integer(), number(), non_neg_integer() | nil) ::
          {map(), outbound()}
  def modify_vital(info, guid, vital, delta, class_id),
    do: modify_vital(info, guid, vital, delta, class_id, effective_properties(info))

  @doc "Raise Focus to a share of its effective maximum on revival."
  @spec restore_focus(map(), non_neg_integer(), float()) :: {map(), outbound()}
  def restore_focus(info, guid, fraction) do
    focus = Vital.focus()
    {:ok, ^focus, _, max_property} = Vital.resource(focus)
    properties = effective_properties(info)
    current = Vital.value(info, focus)
    minimum = (Map.get(properties, max_property) || 0.0) * fraction

    if current < minimum,
      do: modify_vital(info, guid, focus, minimum - current, nil, properties),
      else: {info, []}
  end

  defp modify_vital(info, guid, vital, delta, class_id, properties) do
    info = note_kinetic_gain(info, vital, delta)

    case Vital.modify(info.vitals, properties, vital, delta, class_id) do
      {:changed, vitals, stat, value} ->
        info = note_builder_gain(info, vitals)
        {%{info | vitals: vitals}, [stat_update(guid, stat, value)]}

      :unchanged ->
        {info, []}
    end
  end

  # Every Kinetic Energy gain restarts a Warrior's drain clock, one at the maximum too, which changes nothing else.
  # What is no gain (a cost, the drain, a lowered maximum) has no positive delta, and nothing regenerates it.
  defp note_kinetic_gain(info, vital, delta) when delta > 0 do
    if player_class(info) == @warrior and Vital.canonical(vital, @warrior) == {:ok, @builder},
      do: info |> Map.put(:kinetic_gain_at, now()) |> Map.delete(:kinetic_drain_at),
      else: info
  end

  defp note_kinetic_gain(info, _vital, _delta), do: info

  # Restart the other builders' decay clock only when the stored Resource1 goes up after clamping.
  defp note_builder_gain(info, vitals) do
    if player_class(info) in @out_of_combat_builders and
         Map.get(vitals, @builder, 0.0) > Map.get(info.vitals, @builder, 0.0),
       do: Map.put(info, :resource_gained_at, now()),
       else: info
  end

  # Kinetic Energy drains, in combat or out of it: 1,500 ms after the last gain, every
  # 250 ms, 40 while it is at 800 or more and 30 below, never more than is left, times
  # UnitProperty2 117 (SpellMechanicEnergyRegenOrDecayMultiplier, the Energy Decay AMPs).
  # Read from retail combat logs (docs/research/2026-12-29-kinetic-energy-decay.md).
  # A loss does not restart the clock: our choice, the logs do not settle it.
  # Not under Overdrive (42908; 76495 in the Levian Bay adventure): "Kinetic Energy does
  # not decay during Overdrive" (its tooltip). The clock runs on, so the drain goes on with
  # the next step when Overdrive ends.
  @no_decay_auras [42_908, 76_495]
  @decay_multiplier_property 117
  @kinetic_drain_delay_ms 1_500
  @kinetic_drain_tick_ms 250
  @kinetic_drain_high 800
  @kinetic_drain_high_step 40
  @kinetic_drain_step 30

  @doc """
  When a Warrior's Kinetic Energy takes its next drain step (monotonic ms), or nil without any to drain.
  Without a gain seen yet the drain waits from `now`.
  """
  @spec kinetic_due(map(), integer()) :: {map(), integer() | nil}
  def kinetic_due(info, now) do
    if player_class(info) == @warrior and Map.get(info.vitals, @builder, 0.0) > 0 do
      info = Map.put_new(info, :kinetic_gain_at, now)
      {info, kinetic_drained_to(info) + @kinetic_drain_tick_ms}
    else
      {info, nil}
    end
  end

  # The time the drain has been worked out up to: one step before the first is due, then the last step.
  defp kinetic_drained_to(info),
    do: Map.get(info, :kinetic_drain_at) || info.kinetic_gain_at + @kinetic_drain_delay_ms - @kinetic_drain_tick_ms

  @doc "The drain steps due by `now`: one when called on time (`kinetic_due/2`), the missed ones too when late."
  @spec drain_kinetic(map(), non_neg_integer(), integer()) :: {map(), outbound()}
  def drain_kinetic(info, guid, now) do
    case kinetic_due(info, now) do
      {info, due} when is_integer(due) and due <= now ->
        ticks = div(now - due, @kinetic_drain_tick_ms) + 1
        info = Map.put(info, :kinetic_drain_at, due + (ticks - 1) * @kinetic_drain_tick_ms)
        if decay_prevented?(info), do: {info, []}, else: drain_steps(info, guid, ticks)

      {info, _due} ->
        {info, []}
    end
  end

  defp drain_steps(info, guid, ticks) do
    properties = effective_properties(info)
    scale = max(Map.get(properties, @decay_multiplier_property, 1.0) || 1.0, 0.0)
    current = info.vitals[@builder]

    left =
      Enum.reduce(1..ticks, current, fn _, value ->
        step = if value >= @kinetic_drain_high, do: @kinetic_drain_high_step, else: @kinetic_drain_step
        max(value - step * scale, 0.0)
      end)

    modify_vital(info, guid, @builder, left - current, nil, properties)
  end

  @doc """
  A Warrior died: its Kinetic Energy is gone and its next drain step is off (the armed `:kinetic_step` message finds
  no mark and does nothing). Retail logs: docs/research/2026-12-29-kinetic-energy-decay.md.
  """
  @spec empty_kinetic(map(), non_neg_integer()) :: {map(), outbound()}
  def empty_kinetic(info, guid) do
    if player_class(info) == @warrior do
      info
      |> Map.drop([:kinetic_step, :kinetic_gain_at, :kinetic_drain_at])
      |> modify_vital(guid, @builder, -Map.get(info.vitals, @builder, 0.0), @warrior)
    else
      {info, []}
    end
  end

  defp decay_prevented?(info),
    do: info |> Map.get(:auras, %{}) |> Map.values() |> Enum.any?(&(Map.get(&1, :spell4_id) in @no_decay_auras))

  defp now, do: System.monotonic_time(:millisecond)

  @doc """
  The player's properties with its auras' UnitPropertyModifiers applied (the
  base properties when it has no modifier aura).
  """
  @spec effective_properties(map()) :: map()
  def effective_properties(info), do: effective_properties(info, &match?(%{modifier: %{}}, &1))

  defp effective_properties(info, include?) do
    modifiers = info |> Map.get(:auras, %{}) |> Map.values() |> Enum.filter(include?)

    if modifiers == [] do
      info.properties
    else
      # The character is a map or a Characters schema struct (no Access).
      # A scaled player's effective level (BezgelorWorld.LevelScaling), else its level.
      level = BezgelorWorld.LevelScaling.level(info)
      BezgelorWorld.Spell.PropertyModifiers.apply(info.properties, modifiers, level, &Store.unit_property_default/1)
    end
  end

  @doc """
  Lower each resource above its (effective) maximum to it, as after an aura
  cut the maximum (a Walatiki carrier's Dash maximum goes to 0).
  """
  @spec clamp(map(), non_neg_integer()) :: {map(), outbound()}
  def clamp(info, guid) do
    properties = effective_properties(info)

    Enum.reduce(Map.get(info, :vitals, %{}), {info, []}, fn {vital, value}, {info, out} ->
      with {:ok, _v, _stat, max_property} <- Vital.resource(vital),
           max when value > max <- (Map.get(properties, max_property) || 0.0) / 1 do
        {info, more} = modify_vital(info, guid, vital, max - value, nil, properties)
        {info, out ++ more}
      else
        _ -> {info, out}
      end
    end)
  end

  @doc """
  The player's class id (nil when the info carries no character).
  """
  @spec player_class(map()) :: non_neg_integer() | nil
  def player_class(info), do: info |> Map.get(:character, %{}) |> Map.get(:class)

  @doc """
  Regenerate over `ms` at monotonic time `now`. Out of combat, Volatility and
  Psi drain after the later of the last gain and combat exit (`Vital.decay/5`);
  Kinetic Energy has its own steps (`drain_kinetic/3`).
  Only changed resources are sent. The vitals in `skip` are left alone: the zone
  refills Endurance on its own shorter step (`regen_endurance/3`).
  """
  @spec regen(map(), non_neg_integer(), boolean(), non_neg_integer(), integer(), [non_neg_integer()]) ::
          {map(), outbound()}
  def regen(info, guid, in_combat?, ms, now \\ now(), skip \\ []) do
    properties = effective_properties(info)
    class = player_class(info)
    # Endurance's base rate counts per 100 ms; aura modifiers apply on top.
    regen_properties =
      effective_properties(Map.update(info, :properties, %{}, &Vital.regen_base/1))

    decay =
      if in_combat?,
        do: [],
        else: Vital.decay(info.vitals, properties, class, now - calm_since(info, now), ms)

    info.vitals
    |> Vital.regen(
      regen_properties,
      in_combat?,
      ms,
      skip ++ BezgelorWorld.Zone.Mobility.regen_blocked(info),
      class
    )
    |> Kernel.++(decay)
    |> Enum.reduce({info, []}, fn {vital, delta}, {info, out} ->
      {info, more} = modify_vital(info, guid, vital, delta, nil, properties)
      {info, out ++ more}
    end)
  end

  @doc """
  Endurance refilling over `ms` (the sprint meter: `Vital.regen_endurance/4`),
  with the same rate, maximum and blocks as `regen/6`. Nothing changes and
  nothing is sent when it is full, blocked (a held sprint, Daze) or the player
  has none.
  """
  @spec regen_endurance(map(), non_neg_integer(), non_neg_integer()) :: {map(), outbound()}
  def regen_endurance(info, guid, ms) do
    case endurance_gain(info, ms) do
      {delta, properties} -> modify_vital(info, guid, Vital.endurance(), delta, nil, properties)
      nil -> {info, []}
    end
  end

  @doc "Whether `regen_endurance/3` would add anything: Endurance is below its maximum and not blocked."
  @spec endurance_regenerating?(map()) :: boolean()
  def endurance_regenerating?(info), do: endurance_gain(info, 1) != nil

  # {Endurance gained over `ms`, the effective properties}, or nil. A full meter (nearly every
  # player, nearly always) is answered from the maximum alone, before the rate is worked out.
  defp endurance_gain(info, ms) do
    endurance = Vital.endurance()

    with %{vitals: %{^endurance => current} = vitals} <- info,
         properties = effective_properties(info),
         {:ok, _vital, _stat, max_property} = Vital.resource(endurance),
         true <- current < Map.get(properties, max_property, 0.0),
         # Endurance's base rate counts per 100 ms; aura modifiers apply on top.
         regen_properties =
           effective_properties(Map.update(info, :properties, %{}, &Vital.regen_base/1)),
         blocked = BezgelorWorld.Zone.Mobility.regen_blocked(info),
         [{^endurance, delta}] <- Vital.regen_endurance(vitals, regen_properties, ms, blocked) do
      {delta, properties}
    else
      _ -> nil
    end
  end

  # Monotonic timestamps can be negative or zero. Fall back to entry only when neither event exists.
  defp calm_since(info, now) do
    case {Map.get(info, :left_combat_at), Map.get(info, :resource_gained_at)} do
      {nil, nil} -> Map.get(info, :entered_at) || now
      {nil, gain} -> gain
      {exit, nil} -> exit
      {exit, gain} -> max(exit, gain)
    end
  end

  @doc "Keep an admitted aura's grant and make it active if it beats the current remainder."
  @spec add_absorb(map(), map(), integer()) :: map()
  def add_absorb(info, %{absorb: amount}, _now) when amount <= 0, do: info

  def add_absorb(info, %{absorb: amount, effect_unique_id: id, expires_at: expires_at}, now) do
    pools = absorbs(info)

    grant =
      case live_absorb(pools[id], now) do
        %{amount: left} = previous when left >= amount -> previous
        _ -> %{amount: amount, expires_at: expires_at, effect_unique_id: id}
      end

    hold_absorb(info, grant, now)
  end

  @doc """
  Add a stacking absorb's grant to what its earlier stacks have left (already carried to its effect id,
  `rebind_absorb/3`), for the new aura's whole duration. `stacks` is the count before this grant. At `cap`
  the pool grows to `cap` grants of this size at most, and never shrinks.
  """
  @spec stack_absorb(map(), map(), pos_integer(), pos_integer(), integer()) :: map()
  def stack_absorb(info, %{absorb: amount, effect_unique_id: id} = aura, stacks, cap, now) do
    left =
      case live_absorb(absorbs(info)[id], now) do
        %{amount: left} -> left
        nil -> 0
      end

    total = if stacks < cap, do: left + amount, else: max(left, min(left + amount, cap * amount))
    hold_absorb(info, %{amount: total, expires_at: aura.expires_at, effect_unique_id: id}, now)
  end

  # The grant becomes the active pool unless another one has as much left.
  defp hold_absorb(info, %{effect_unique_id: id} = grant, now) do
    owner =
      case active_absorb(info, now) do
        %{amount: left, effect_unique_id: owner} when left >= grant.amount -> owner
        _ -> id
      end

    put_absorbs(info, Map.put(absorbs(info), id, grant), owner)
  end

  @doc "Carry a recast aura's existing remainder and deadline to the new effect id."
  def rebind_absorb(info, from, to) do
    case Map.pop(absorbs(info), from) do
      {nil, _} ->
        info

      {pool, pools} ->
        owner = if info[:absorb_owner] == from, do: to, else: info[:absorb_owner]
        put_absorbs(info, Map.put(pools, to, %{pool | effect_unique_id: to}), owner)
    end
  end

  @doc "Discard absorb grants whose auras were removed."
  def retain_absorbs(%{absorbs: pools} = info, auras) when map_size(pools) > 0 do
    pools = Map.filter(pools, fn {id, _pool} -> is_map_key(auras, id) end)
    owner = if is_map_key(pools, info[:absorb_owner]), do: info[:absorb_owner]
    put_absorbs(info, pools, owner)
  end

  def retain_absorbs(info, _auras), do: info

  @doc "Spend only the current pool. A surviving grant can protect against the next hit."
  @spec consume_absorb(map(), non_neg_integer(), integer()) :: map()
  def consume_absorb(info, amount, now) do
    case active_absorb(info, now) do
      %{amount: left, effect_unique_id: id} = pool when left > amount ->
        put_absorbs(info, Map.put(absorbs(info), id, %{pool | amount: left - amount}), id)

      %{effect_unique_id: id} ->
        put_absorbs(info, Map.delete(absorbs(info), id), nil)

      nil ->
        info
    end
  end

  @doc "The active absorb at `now`, falling back to the largest unexpired survivor."
  @spec active_absorb(map(), integer()) :: map() | nil
  def active_absorb(%{absorbs: pools} = info, now) when map_size(pools) > 0 do
    live_absorb(pools[info[:absorb_owner]], now) ||
      pools
      |> Map.values()
      |> Enum.filter(&live_absorb(&1, now))
      |> Enum.max_by(&{&1.amount, -&1.effect_unique_id}, fn -> nil end)
  end

  def active_absorb(_info, _now), do: nil

  @doc "A spell snapshot of the active pool, then the pools available after each break."
  @spec absorb_pools(map(), integer()) :: [pos_integer()]
  def absorb_pools(info, now) do
    pools = absorbs(info)

    case active_absorb(info, now) do
      nil ->
        []

      %{amount: amount} when map_size(pools) == 1 ->
        [amount]

      %{amount: amount, effect_unique_id: owner} ->
        auras = info[:auras] || %{}
        application = fn pool -> absorb_application(auras, pool.effect_unique_id) end
        owner_application = absorb_application(auras, owner)

        survivors =
          pools
          |> Map.values()
          |> Enum.filter(&(live_absorb(&1, now) && application.(&1) != owner_application))
          |> Enum.sort_by(&{-&1.amount, &1.effect_unique_id})
          |> Enum.uniq_by(application)
          |> Enum.map(& &1.amount)

        [amount | survivors]
    end
  end

  @doc "The amount the active absorb has left at `now`, or 0."
  @spec absorb_left(map(), integer()) :: non_neg_integer()
  def absorb_left(info, now) do
    case active_absorb(info, now) do
      %{amount: amount} -> amount
      nil -> 0
    end
  end

  # Stat 22, which NexusForever leaves unnamed (`Unknown22`), read as the absorb left: the stat types after
  # InterruptArmour (21) line up with the vitals after InterruptArmor (0x14), of which Absorption is the first, and the
  # only captured spawns where it is not 0 cast an Absorption effect or stand beside a unit that does
  # (docs/design/designed-values.md).
  @stat_absorb 22

  @doc """
  Tell everyone what the player's absorb has left at `now` (Stat 22), if that is not what they were last told.
  Frenzy's absorb was seen in the client with it (docs/design/designed-values.md); where the client gets the maximum its
  frames ask for (`Unit:GetAbsorptionMax`) is unknown. Every change of the pools ends here: a grant, a hit, a removal,
  and a deadline that passed without one.
  """
  @spec show_absorb(map(), non_neg_integer(), integer()) :: {map(), outbound()}
  def show_absorb(info, guid, now) do
    left = absorb_left(info, now)

    if left == Map.get(info, :absorb_shown, 0),
      do: {info, []},
      else: {Map.put(info, :absorb_shown, left), [integer_stat(guid, @stat_absorb, left)]}
  end

  defp absorbs(info), do: Map.get(info, :absorbs, %{})

  # Depleting a pool removes its application, including any sibling absorb rows.
  defp absorb_application(auras, id) do
    case auras[id] do
      %{cast_key: cast, spell4_id: spell} -> {cast, spell}
      _ -> id
    end
  end

  defp put_absorbs(info, pools, owner),
    do: Map.merge(info, %{absorbs: pools, absorb_owner: owner})

  defp live_absorb(%{amount: amount, expires_at: expires_at} = pool, now)
       when amount > 0 and (is_nil(expires_at) or expires_at > now),
       do: pool

  defp live_absorb(_pool, _now), do: nil

  # -- shields --------------------------------------------------------------------
  #
  # A player's shield (Stat 20 Shield): up to ShieldCapacityMax (property 41,
  # from its shield item, `BezgelorWorld.ItemProperties`), full on entry.
  # Damage takes ShieldMitigationMax (175) of each hit from it first
  # (`DamageCalculator`); once ShieldRebootTime (178, 2500 ms by default) has
  # passed since the last hit (one on the health alone too, `damaged/2`) it
  # refills ShieldRegenPct (176, 0.25) of the maximum every ShieldTickTime
  # (177, 500 ms). All UnitProperty2 values.

  @stat_shield 20
  @shield_capacity_max 41
  @shield_regen_pct 176
  @shield_tick_time 177
  @shield_reboot_time 178

  @doc "The player's effective shield maximum (ShieldCapacityMax)."
  @spec shield_max(map()) :: non_neg_integer()
  def shield_max(info), do: shield_capacity(shield_properties(info))

  # Shield regeneration only needs capacity. Other modifiers cannot change property 41.
  defp shield_properties(info) do
    effective_properties(info, &match?(%{modifier: %{property: @shield_capacity_max}}, &1))
  end

  defp shield_capacity(properties) do
    value = Map.get(properties, @shield_capacity_max) || 0.0
    max(trunc(BezgelorWorld.Durability.f32(value)), 0)
  end

  # An untouched shield starts at its equipment cap. A larger temporary cap does not fill it.
  defp stored_shield(info), do: Map.get(info, :shield) || shield_capacity(info.properties)

  @doc "The shield left."
  @spec shield(map()) :: non_neg_integer()
  def shield(info), do: elem(shield_values(info), 0)

  @doc "The current shield and effective maximum."
  @spec shield_values(map()) :: {non_neg_integer(), non_neg_integer()}
  def shield_values(info), do: shield_values(info, shield_properties(info))

  @doc "The current shield and maximum from already computed effective properties."
  @spec shield_values(map(), map()) :: {non_neg_integer(), non_neg_integer()}
  def shield_values(info, properties) do
    max = shield_capacity(properties)
    {min(stored_shield(info), max), max}
  end

  @doc "Keep the previous current shield within the new cap and announce any decrease."
  @spec clamp_shield(map(), non_neg_integer(), non_neg_integer()) :: {map(), outbound()}
  def clamp_shield(info, guid, previous), do: clamp_shield(info, guid, previous, shield_max(info))

  @doc "Clamp the current shield when an equipment refresh lowers its effective capacity."
  @spec clamp_equipment_shield(map(), non_neg_integer(), map(), map()) :: {map(), outbound()}
  def clamp_equipment_shield(info, guid, previous_info, properties) do
    {previous, previous_max} = shield_values(previous_info)
    max = shield_capacity(properties)

    if max < previous_max, do: clamp_shield(info, guid, previous, max), else: {info, []}
  end

  defp clamp_shield(info, guid, previous, max) do
    value = min(previous, max)

    # A drop must become an explicit amount even when it equals the new equipment's default.
    info = if value < previous or value != stored_shield(info), do: Map.put(info, :shield, value), else: info
    outbound = if value < previous, do: [shield_stat(guid, value)], else: []
    {info, outbound}
  end

  @doc """
  The shield maximum changed from `old_max` (a player scaled to another level,
  `BezgelorWorld.LevelScaling`): the shield keeps its fraction of the new
  maximum, and the zone is told.
  """
  @spec rescale_shield(map(), non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {map(), outbound()}
  def rescale_shield(info, guid, old_shield, old_max) do
    max = shield_max(info)
    value = if old_max > 0, do: min(div(old_shield * max, old_max), max), else: max
    {Map.put(info, :shield, value), [shield_stat(guid, value)]}
  end

  @doc "Damage the shield took (`DamageCalculator` shield_absorb_amount)."
  @spec consume_shield(map(), non_neg_integer(), non_neg_integer(), integer()) :: {map(), outbound()}
  def consume_shield(info, guid, amount, now) do
    value = max(shield(info) - amount, 0)
    info = info |> Map.put(:shield, value) |> Map.put(:shield_hit_at, now)
    {info, [shield_stat(guid, value)]}
  end

  @doc """
  Damage landed on the player at `now`: the shield's reboot time counts from it, also when the shield is empty and
  took no part of it (GitHub #2861).
  """
  @spec damaged(map(), integer()) :: map()
  def damaged(info, now), do: Map.put(info, :shield_hit_at, now)

  @doc "A HealShields effect: the shield goes up by `amount`, to its maximum."
  @spec heal_shield(map(), non_neg_integer(), non_neg_integer()) :: {map(), outbound()}
  def heal_shield(info, guid, amount) do
    {current, max} = shield_values(info)
    value = min(current + amount, max)

    if value == current,
      do: {info, []},
      else: {Map.put(info, :shield, value), [shield_stat(guid, value)]}
  end

  @doc """
  A HealShields effect that reboots the shield: the wait since the last hit is over, so the shield
  recharges from the next tick (`regen_shield/4`). The next hit starts the wait again.
  """
  @spec reboot_shield(map()) :: map()
  def reboot_shield(info), do: Map.put(info, :shield_hit_at, nil)

  @doc "Shield regeneration over `ms` at `now`."
  @spec regen_shield(map(), non_neg_integer(), integer(), non_neg_integer()) :: {map(), outbound()}
  def regen_shield(info, guid, now, ms) do
    {current, max} = shield_values(info)
    hit_at = Map.get(info, :shield_hit_at)

    if max > 0 and current < max and (is_nil(hit_at) or now - hit_at >= property(info, @shield_reboot_time)) do
      tick = max(property(info, @shield_tick_time), 1.0)
      value = min(current + round(max * property(info, @shield_regen_pct) * ms / tick), max)
      {Map.put(info, :shield, value), [shield_stat(guid, value)]}
    else
      {info, []}
    end
  end

  defp property(info, id),
    do: (Map.get(info.properties, id) || BezgelorData.Store.unit_property_default(id)) / 1

  @doc "Stat 20 (Shield) for a unit, to everyone."
  def shield_stat(guid, value), do: integer_stat(guid, @stat_shield, value)

  @doc "The packet of a unit's Stat 20 (Shield)."
  @spec shield_packet(non_neg_integer(), non_neg_integer()) :: {atom(), binary()}
  def shield_packet(guid, value), do: stat_packet(guid, @stat_shield, value)

  defp integer_stat(guid, stat, value) do
    {opcode, data} = stat_packet(guid, stat, value)
    {:to_all, opcode, data}
  end

  defp stat_packet(guid, stat, value) do
    {:ok, writer} =
      BezgelorProtocol.Packets.World.ServerEntityStatUpdateInteger.write(
        %BezgelorProtocol.Packets.World.ServerEntityStatUpdateInteger{unit_id: guid, stat: stat, value: value},
        PacketWriter.new()
      )

    {:server_entity_stat_update_integer, PacketWriter.to_binary(writer)}
  end

  # Stats Resource0 (Endurance) and Dash: only the player's own sprint meter
  # shows them (the client raises SprintEnergyUpdated / DashEnergyUpdated for
  # them, WildStar64.exe 0x140429cb0), and they change every 250 ms while
  # sprinting, so they go to the player alone.
  @own_stats [2, 9]

  defp stat_update(guid, stat, value) do
    {:ok, writer} =
      ServerEntityStatUpdateFloat.write(
        %ServerEntityStatUpdateFloat{unit_id: guid, stat: stat, value: value / 1},
        PacketWriter.new()
      )

    to = if stat in @own_stats, do: :to_player, else: :to_all
    {to, :server_entity_stat_update_float, PacketWriter.to_binary(writer)}
  end
end
