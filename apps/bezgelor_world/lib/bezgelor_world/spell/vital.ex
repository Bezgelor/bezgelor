defmodule BezgelorWorld.Spell.Vital do
  @moduledoc """
  Class resources as spell vitals: a Warrior's Kinetic Energy, an Esper's Psi
  Points, an Engineer's Volatility, a Medic's Actuators, a Stalker's Suit Power,
  a Spellslinger's Spell Power, and Focus. NexusForever has no vitals
  ("Uncomment when Vitals are added"), so this is beyond the port, from the
  client's tables:

    * Spell effects of type VitalModifier change a vital: `dataBits00` is the
      Vital, `dataBits01` the amount as a signed 32-bit value (Relentless
      Strikes builds 180 Kinetic Energy; drain ticks are negative). Without an
      amount, `dataBits05` is a share of the vital's maximum (`max_share/1`).
    * Each class resource is one of the unit's Resource slots 0..7 (the
      client's `unit:GetResource(n)`; slot 7 is Dash). Slot n is Stat 2 + n
      (Dash: Stat 9), capped by property ResourceMax_n (9 + n; Dash: 38).
    * Vitals Resource0..6 (5..11) name a slot directly. The class-specific
      Vitals (Kinetic Cell 4, Suit Power 12, Actuator 13 and 18, Spell Surge 19,
      Volatility 26) name the slot whose Class.vitalEnumResource0n is that
      Vital: a Medic's Actuator (18) is slot 1, the same as Resource1 (6), so
      Gamma Rays' cost (18) and "Add 1 Power Core" (+1 to 6) meet. The
      ClassResources UI addon reads Esper, Engineer and Medic from slot 1,
      Stalker from 3 and Spellslinger from 4, which these tables agree with.
    * Focus (15) is Stat Focus (1), capped by property BaseFocusPool (5): the
      client's `GetMaxFocus` reads that property's value (unit property array
      at +0x5c0, 8 bytes each: 5 * 8 + 4 = +0x5ec, WildStar64.exe 0x14064a810).
    * Spells and prerequisites test them (Plasma Wall: Kinetic Energy > 250;
      Spell4 casterInnateRequirement) and spend them (Spell4 innateCostType /
      innateCost, see `costs/1`).

  Vitals are kept per player as `%{vital => value}` under their canonical id
  (Resource0..6 = 5..11, Dash 16, Focus 15); absent means 0.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{DamageCalculator, RunicHealing, SpellModification, SupportEffects}

  @health 1
  @shield 3
  @focus 15
  @dash 16

  # Stat Focus and property BaseFocusPool.
  @stat_focus 1
  @property_focus_pool 5

  # Property ResourceMax for Dash (NexusForever "Base Dash Energy", 38).
  @property_dash_max 38

  @doc "Vital Resource1: Kinetic Energy, Psi Points, Volatility, Actuators."
  def resource1, do: 6

  @doc "Vital Focus."
  def focus, do: @focus

  @doc """
  The canonical vital for `vital` as seen by a unit of `class_id`: Resource0..6
  (5..11), Dash (16), Focus (15), or `:error` for vitals that aren't resources
  (health, shields, ...) or that the class doesn't have.
  """
  @spec canonical(non_neg_integer(), non_neg_integer() | nil) :: {:ok, non_neg_integer()} | :error
  def canonical(vital, _class_id) when vital in 5..11 or vital in [@focus, @dash], do: {:ok, vital}

  def canonical(vital, class_id) when is_integer(class_id) do
    with {:ok, class} <- Store.get_class(class_id),
         slot when is_integer(slot) <-
           Enum.find(1..6, fn n -> Map.get(class, :"vitalEnumResource0#{n}") == vital end) do
      {:ok, 5 + slot}
    else
      _ -> :error
    end
  end

  def canonical(_vital, _class_id), do: :error

  @doc """
  The Stat and the property capping a vital (canonical or class-specific, see
  `canonical/2`): `{:ok, vital, stat, max_property}` or `:error`.
  """
  @spec resource(non_neg_integer(), non_neg_integer() | nil) ::
          {:ok, non_neg_integer(), non_neg_integer(), non_neg_integer()} | :error
  def resource(vital, class_id \\ nil) do
    case canonical(vital, class_id) do
      {:ok, @focus} -> {:ok, @focus, @stat_focus, @property_focus_pool}
      {:ok, @dash} -> {:ok, @dash, 9, @property_dash_max}
      {:ok, v} -> {:ok, v, 2 + v - 5, 9 + v - 5}
      :error -> :error
    end
  end

  # NexusForever CastResult CasterVitalCostResource0..6 (0x32..0x38), Focus
  # (0xA7), and Resource7 / Dash (0xB1). Health and shield capacity have their
  # own results; unsupported vitals report generic CasterVitalCost.
  @cast_result_vital_cost 0xAF

  @doc "The CastResult for a caster (of `class_id`) lacking `vital`."
  @spec cast_result(non_neg_integer(), non_neg_integer() | nil) :: non_neg_integer()
  def cast_result(vital, class_id \\ nil)

  def cast_result(@health, _class_id), do: 0x2C
  def cast_result(@shield, _class_id), do: 0xB0

  def cast_result(vital, class_id) do
    case canonical(vital, class_id) do
      {:ok, @focus} -> 0xA7
      {:ok, @dash} -> 0xB1
      {:ok, v} -> 0x32 + v - 5
      :error -> @cast_result_vital_cost
    end
  end

  @doc """
  Does `unit` meet a spell's caster requirements (`[vital, value, eval]` rows)?
  Returns `:ok` or `{:error, vital}`. Unknown comparisons or vitals not
  represented by the unit are left unchecked.

  With a legacy casting export, only the old minimum check is applied. That
  export cannot tell us whether a caster prerequisite waives a failed check.
  """
  @spec check_requirements(map(), [list()], :all | :legacy) :: :ok | {:error, non_neg_integer()}
  def check_requirements(unit, requirements, mode \\ :all) do
    Enum.find_value(requirements || [], :ok, fn
      [vital, required, 2] when mode == :legacy ->
        if value(unit, vital) < required, do: {:error, vital}

      [vital, required, eval] when mode == :all and eval in 0..9 and is_number(required) ->
        {current, maximum} = requirement_vital(unit, vital)

        cond do
          is_number(current) and eval < 5 ->
            unless compare_requirement(eval, current, required), do: {:error, vital}

          is_number(current) and is_number(maximum) and maximum > 0 ->
            unless compare_requirement(eval - 5, current * 100.0 / maximum, required),
              do: {:error, vital}

          true ->
            nil
        end

      _other ->
        nil
    end)
  end

  defp requirement_vital(unit, @health), do: {Map.get(unit, :health), Map.get(unit, :max_health)}
  defp requirement_vital(unit, @shield), do: {Map.get(unit, :shield), Map.get(unit, :max_shield)}

  defp requirement_vital(unit, vital) do
    vitals = Map.get(unit, :vitals) || %{}

    case resource(vital, Map.get(unit, :class)) do
      {:ok, canonical, _stat, property} ->
        {Map.get(vitals, canonical, 0.0), Map.get(Map.get(unit, :properties) || %{}, property)}

      :error ->
        {Map.get(vitals, vital), nil}
    end
  end

  # Build 16042's caster vital check converts evals 5..9 to percent of max
  # (0x1403b1c9e), then uses the same comparison table as evals 0..4 (0x1407a1750).
  # These aren't the comparison IDs in the separate Prerequisite table.
  defp compare_requirement(0, actual, required), do: actual == required
  defp compare_requirement(1, actual, required), do: actual > required
  defp compare_requirement(2, actual, required), do: actual >= required
  defp compare_requirement(3, actual, required), do: actual < required
  defp compare_requirement(4, actual, required), do: actual <= required

  @doc """
  A spell's innate costs (Spell4 innateCostType0/1, innateCost0/1,
  innateCostEMMId0/1) as `[%{vital, amount, emm}]`. `emm` > 0 marks a cost that
  also spends up to `emm` more of the vital when the caster has it (Mind Burst
  costs 1 Psi Point and spends up to 4 more: its effects are picked by how many
  extra it spent, see `emm_spent/3`).
  """
  @spec costs(map() | non_neg_integer()) :: [map()]
  def costs(%{id: id}), do: costs(id)

  def costs(spell4_id) when is_integer(spell4_id) do
    row = Store.get_spell4_casting(spell4_id)

    for i <- 0..1,
        vital = Map.get(row, :"innateCostType#{i}", 0),
        vital > 0,
        do: %{
          vital: vital,
          amount: Map.get(row, :"innateCost#{i}", 0),
          emm: Map.get(row, :"innateCostEMMId#{i}", 0)
        }
  end

  @doc """
  A spell's scaled innate costs. Build 16042 rounds scaled innate Focus to
  whole points for admission (0x1403b3320). The execution check and debit use
  that same cost.
  """
  @spec costs(map() | non_neg_integer(), map()) :: [map()]
  def costs(spell4, unit) do
    costs =
      spell4
      |> modified_costs(unit)
      |> RunicHealing.focus_costs(spell4, unit)
      |> scale_costs(unit, true)

    # Build 16042 tooltip 515178: the second Nano Field press uses no Suit
    # Power while the Tier 4 free-cost aura is active. Row 188986 targets the
    # second press's base (23531), and the zone's aura view excludes expired auras.
    cond do
      nano_field_contract?(spell4) and 73_025 in Map.get(unit, :auras, []) ->
        Enum.reject(costs, &(&1.vital == 8))

      emission_free?(spell4, unit) ->
        Enum.reject(costs, &(&1.vital == @focus))

      true ->
        costs
    end
  end

  # The innate costs after the unit's ModifySpell auras (Spell.SpellModification), each by its slot.
  defp modified_costs(spell4, %{spell_mods: [_ | _]} = unit) do
    id = spell4_id(spell4)
    row = Store.get_spell4_casting(id)

    for i <- 0..1,
        vital = Map.get(row, :"innateCostType#{i}", 0),
        vital > 0,
        do: %{
          vital: vital,
          amount: max(SpellModification.cost(id, i, Map.get(row, :"innateCost#{i}", 0), unit), 0),
          emm: Map.get(row, :"innateCostEMMId#{i}", 0)
        }
  end

  defp modified_costs(spell4, _unit), do: costs(spell4)

  # Emission at its fourth tier (GitHub #2588): "No Focus cost while below 2 Actuators" (build 16042
  # tooltip 514929, the LAS tier text of Spell4 60115). The client's data does it with the Medic's On
  # Start passive: on a vital change it casts "Emission - T4 Cost Modifier" (70574, a ModifySpell on
  # spell group 499) while Actuators < 2 (Prerequisite 43682) and removes it (70575) while they are > 1
  # (43681). Group 499 holds only Emission's tiers 5-9 and their second channel. Read here directly
  # from the caster's Actuators (Resource1) when the cost is taken: the passive's vital-change rows
  # are not read (Spell.Procs), and a cast's own Actuator debit fires no vital change.
  @emission_t4_group 499
  @emission_free_below 2

  defp emission_free?(spell4, unit) do
    id = spell4_id(spell4)

    is_integer(id) and Map.get(unit, :class) == 4 and
      @emission_t4_group in Store.get_spell4_groups(id) and
      (Map.get(Map.get(unit, :vitals) || %{}, resource1()) || 0) < @emission_free_below
  end

  defp spell4_id(%{id: id}), do: id
  defp spell4_id(id) when is_integer(id), do: id
  defp spell4_id(_spell4), do: nil

  defp nano_field_contract?(%{base_spell_id: base}), do: base == 23_531

  defp nano_field_contract?(id) when is_integer(id) do
    case Store.get(:spells, id) do
      {:ok, spell4} -> nano_field_contract?(spell4)
      :error -> false
    end
  end

  defp nano_field_contract?(_spell4), do: false

  # UnitProperty2 135 FocusCostModifier: default 1.0, a multiplier on what a spell costs in Focus.
  # The client's Character window shows it times 100 as a percentage, and the 9 AMPs that carry it
  # (Esper, Medic, Spellslinger "efficiency" ranks) add -0.02 to the 1.0 default. Only Focus costs
  # follow it: its name says Focus, and no table says it reaches the class resources.
  @property_focus_cost_modifier 135

  @doc """
  Scale threshold Focus costs by FocusCostModifier plus the Intensity cost bonus.
  Threshold amounts retain their precision. Other vitals and EMM extras are unchanged.
  """
  @spec scale_costs([map()], map()) :: [map()]
  def scale_costs(costs, unit), do: scale_costs(costs, unit, false)

  defp scale_costs(costs, unit, round_focus?) do
    Enum.map(costs, fn
      %{vital: @focus, amount: amount} = cost ->
        factor = property_factor(unit, @property_focus_cost_modifier) + intensity_focus_cost(unit)
        if factor == 1.0 do
          cost
        else
          scaled = amount * factor
          %{cost | amount: if(round_focus?, do: round(scaled), else: scaled)}
        end

      cost ->
        cost
    end)
  end

  # The client's Focus cost helper (0x140462a90) adds Intensity times
  # GameFormula 1267 datafloat01 (1.0 in build 16042, with a 0.5 fallback).
  defp intensity_focus_cost(unit) do
    case DamageCalculator.intensity(unit) do
      intensity when intensity == 0 ->
        0.0

      intensity ->
        scale =
          case Store.get_game_formula(1267) do
            {:ok, %{datafloat01: scale}} when is_number(scale) -> scale
            _ -> 0.5
          end

        intensity * scale
    end
  end

  @doc "A unit property used as a plain multiplier: its value (1.0 when the unit has none), never below 0."
  @spec property_factor(map(), non_neg_integer()) :: float()
  def property_factor(unit, property) do
    case (Map.get(unit, :properties) || %{}) |> Map.get(property) do
      value when is_number(value) -> max(value / 1, 0.0)
      _ -> 1.0
    end
  end

  @doc """
  A Spell4Thresholds row's vital costs (`vitalEnumCostType00/01`,
  `vitalCostValue00/01`) as `[%{vital, amount}]`: the row's non-zero costs. A
  threshold stage spends the row's costs when the stage is reached.
  """
  @spec threshold_costs(map()) :: [map()]
  def threshold_costs(row) do
    for i <- 0..1,
        vital = Map.get(row, :"vitalEnumCostType0#{i}", 0),
        vital > 0,
        amount = Map.get(row, :"vitalCostValue0#{i}", 0),
        amount > 0,
        do: %{vital: vital, amount: amount}
  end

  @doc "Can `unit` pay `costs`? `:ok` or `{:error, vital}`."
  @spec check_costs(map(), [map()]) :: :ok | {:error, non_neg_integer()}
  def check_costs(unit, costs) do
    Enum.find_value(costs, :ok, fn %{vital: vital, amount: amount} ->
      if value(unit, vital) < amount, do: {:error, vital}
    end)
  end

  @doc """
  What paying `costs` takes from `unit`: `{[{vital, amount}], emm_extra}` where
  `emm_extra` is the extra spent by an EMM cost (0 without one), or `nil` when
  the spell has no EMM cost (its effects aren't filtered by emmValue).
  """
  @spec spend(map(), [map()]) :: {[{non_neg_integer(), number()}], non_neg_integer() | nil}
  def spend(unit, costs) do
    Enum.map_reduce(costs, nil, fn
      %{vital: vital, amount: amount, emm: emm}, extra when emm > 0 ->
        spare = trunc(value(unit, vital) - amount)
        more = spare |> max(0) |> min(emm)
        {{vital, amount + more}, (extra || 0) + more}

      %{vital: vital, amount: amount}, extra ->
        {{vital, amount}, extra}
    end)
  end

  @doc """
  Does an effect apply for an EMM spend of `extra`? Spell4Effects emmComparison
  0 is "exactly emmValue" (Mind Burst's five damage rows for 1..5 Psi Points)
  and 1 "at least emmValue". Spells without an EMM cost (`nil`) apply every
  effect: their emm fields aren't meaningful (Crush's proxy has emmValue 4).
  """
  @spec emm_applies?(map(), non_neg_integer() | nil) :: boolean()
  def emm_applies?(_effect, nil), do: true

  def emm_applies?(effect, extra) do
    target = Map.get(effect, :emmValue, 0)

    case Map.get(effect, :emmComparison, 0) do
      1 -> extra >= target
      _ -> extra == target
    end
  end

  @doc "A unit's value of `vital` (0 if it has none)."
  @spec value(map(), non_neg_integer()) :: float()
  def value(unit, vital) do
    vitals = Map.get(unit, :vitals, %{})

    case canonical(vital, Map.get(unit, :class)) do
      {:ok, v} -> Map.get(vitals, v, 0.0)
      :error -> Map.get(vitals, vital, 0.0)
    end
  end

  @doc """
  A vital's current value and maximum on a spell unit, `{value, max}`, as the client's vital
  getters read them (WildStar64.exe 0x140466520 and 0x1404667c0, both a switch on the Vital):
  Health (1) the unit's health and maximum, ShieldCapacity (3) its shield and maximum, and a
  resource (`resource/2`: Focus, Resource0..7 and the class vitals) its value and max property.
  `:error` for any other vital.
  """
  @spec current_and_max(map(), non_neg_integer()) :: {number(), number()} | :error
  def current_and_max(unit, 1), do: {Map.get(unit, :health) || 0, Map.get(unit, :max_health) || 0}
  def current_and_max(unit, 3), do: {Map.get(unit, :shield) || 0, Map.get(unit, :max_shield) || 0}

  def current_and_max(unit, vital) do
    case resource(vital, Map.get(unit, :class)) do
      {:ok, v, _stat, max_property} ->
        {Map.get(Map.get(unit, :vitals) || %{}, v, 0.0),
         Map.get(Map.get(unit, :properties) || %{}, max_property, 0.0)}

      :error ->
        :error
    end
  end

  @doc """
  Change `vital` by `delta`, clamped to 0..its max property. Returns
  `{:changed, vitals, stat, value}` or `:unchanged` (no change, or not a
  resource of the class).

  The new value is kept as the client receives it (`as_sent/1`): the stat
  update carries a float32, and the client's own checks and displays read that.
  Kept at full precision, a Medic's Actuators refilled by 2/3 a second could
  stop at 1.9999999999999996, which the client is sent as 2.0 and shows as two
  full cubes (ClassResources.lua: cube n is full when GetResource(1) >= n),
  while the server refused a 2-Actuator cast.
  """
  @spec modify(map(), map(), non_neg_integer(), number(), non_neg_integer() | nil) ::
          {:changed, map(), non_neg_integer(), float()} | :unchanged
  def modify(vitals, properties, vital, delta, class_id \\ nil) do
    with {:ok, v, stat, max_property} <- resource(vital, class_id) do
      max = Map.get(properties, max_property, 0.0) / 1
      old = Map.get(vitals, v, 0.0)
      new = (old + delta) |> max(0.0) |> min(max) |> as_sent()

      if new == old,
        do: :unchanged,
        else: {:changed, Map.put(vitals, v, new), stat, new}
    else
      :error -> :unchanged
    end
  end

  # Resources that start full and refill over time, with the property giving
  # the share of the maximum regained per second (Endurance's base rate and
  # Dash's are the exceptions, see regen_base/1 and @regen_period_ms): Focus (BaseFocusRecovery In /
  # Out of Combat, 107 / 108), Suit Power (Resource3, ResourceRegenMultiplier_3,
  # 19: 0.07, retail's 7 a second; NexusForever's "Stalker - Base Suit Power
  # Regeneration Rate" seed is 0.035),
  # Spell Power (Resource4, ResourceRegenMultiplier_4, 20), Endurance (Resource0,
  # the sprint meter: ResourceRegenMultiplier_0, 16, NexusForever's "Player -
  # Base Endurance Regen" 0.0225) and Dash (Resource7: ResourceRegenMultiplier_7,
  # 39, NexusForever's "Player - Base Dash Energy Regen" 0.045). Kinetic
  # Energy's NexusForever "regen" seed (17 = 1.0) isn't used: Kinetic Energy
  # only drains. See docs/research/2026-10-13-sprint-and-dash.md.
  @endurance 5
  @regenerating [{@focus, {107, 108}}, {8, {19, 19}}, {9, {20, 20}}, {@endurance, {16, 16}}, {@dash, {39, 39}}]
  # Dash's rate is the share of its maximum regained every half second: 0.045
  # of 200 is 9 every 0.5 s, a full bar in about 11 s. The others are per second.
  @regen_period_ms %{@dash => 500}

  # Endurance's base rate (the seed's 0.0225 of ResourceRegenMultiplier_0, 16)
  # is the share of the maximum regained every 100 ms, not every second:
  # retail refilled the sprint meter from empty in about 4.4 s (old retail
  # recordings, timed in PR 447's discussion; the server took 44 s). Rates are
  # per second, so the base counts ten times per second (112.5 Endurance a
  # second) before aura modifiers apply. The zone adds it every 100 ms (11.25
  # of 500 a step, `regen_endurance/4`), since the client's sprint meter shows
  # the values it is sent and does not regenerate between them. See
  # regen_base/1 and docs/research/2026-10-13-sprint-and-dash.md.
  @endurance_regen 16
  @endurance_base_per_second 10

  # The Medic's Actuators (Vital Actuator, 18) start full and regenerate while
  # out of combat, as the Medic resource's own text says (client text 500710).
  # The pool is the Medic's Resource1 (`canonical(@actuator, class_id)` says
  # which slot a class's Actuator is, and `:error` for a class without one), so
  # no id table is needed to tell the Medic from the other classes' Resource1
  # builders. The rate is designed: the client and NexusForever give none.
  @actuator 18
  @actuator_regen_ms 1_500
  # Resource1 (vital 6), the slot every class's builder resource lives in.
  @builder 6

  @doc "Vital Resource0: Endurance, the sprint meter (Stat 2, max property 9)."
  def endurance, do: @endurance

  @doc "Vital Dash: dash energy, 100 per dash (Stat 9, max property 38)."
  def dash, do: @dash

  @doc "The regeneration property of a regenerating vital (nil for the others)."
  @spec regen_property(non_neg_integer()) :: non_neg_integer() | nil
  def regen_property(vital) do
    case List.keyfind(@regenerating, vital, 0) do
      {_vital, {_in_combat, out_of_combat}} -> out_of_combat
      nil -> nil
    end
  end

  @doc """
  Starting vitals for a player of `class_id`: regenerating resources (Focus,
  Suit Power, Spell Power, Endurance, Dash) full, and a Medic's Actuators full
  too, the rest 0. Returns `%{vital => value}` with only the resources the
  player has (a positive maximum).
  """
  @spec initial(map(), non_neg_integer() | nil) :: %{non_neg_integer() => float()}
  def initial(properties, class_id \\ nil) do
    regenerating =
      for {vital, _} <- @regenerating,
          {:ok, _v, _stat, max_property} = resource(vital),
          max = Map.get(properties, max_property, 0.0),
          max > 0,
          into: %{},
          do: {vital, max / 1}

    case actuator_max(properties, class_id) do
      {:ok, max} -> Map.put(regenerating, @builder, max / 1)
      :error -> regenerating
    end
  end

  @doc """
  A player's properties before aura modifiers, as regeneration reads them:
  Endurance's base rate (the ResourceRegenMultiplier_0 seed,
  `BezgelorWorld.Spell.PlayerProperties`) counts ten times a second, as
  retail's share every 100 ms. Only the seed is scaled, so flat modifiers
  (applied afterwards, `Spell.PropertyModifiers`) keep their per-second
  effect: Sprint Regeneration's +0.07 (Spell4 56942) adds 35 Endurance a
  second, not 350. Percentage modifiers scale the whole rate as before, and a
  flat -1.0 (Daze, 40364) still takes it below zero, so nothing regenerates.
  """
  @spec regen_base(map()) :: map()
  def regen_base(%{@endurance_regen => rate} = properties) do
    seed = Map.get(BezgelorWorld.Spell.PlayerProperties.base(nil, 1), @endurance_regen, 0.0)
    Map.put(properties, @endurance_regen, rate + seed * (@endurance_base_per_second - 1))
  end

  def regen_base(properties), do: properties

  @doc """
  Regenerate over `ms` milliseconds: `[{vital, delta}]` for the regenerating
  resources that aren't full, except the `blocked` ones (Endurance while
  sprinting, `BezgelorWorld.Zone.Mobility.regen_blocked/1`), and a Medic's
  Actuators (one per #{@actuator_regen_ms} ms) out of combat only.
  `properties` are the effective ones built on `regen_base/1`.
  """
  @spec regen(map(), map(), boolean(), non_neg_integer(), [non_neg_integer()], non_neg_integer() | nil) ::
          [{non_neg_integer(), float()}]
  def regen(vitals, properties, in_combat?, ms, blocked \\ [], class_id \\ nil) do
    regenerating(@regenerating, vitals, properties, in_combat?, ms, blocked) ++
      actuators(vitals, properties, in_combat?, ms, blocked, class_id)
  end

  @doc """
  Endurance's part of `regen/6` alone, over `ms` milliseconds: `[{vital,
  delta}]`, or `[]` when Endurance is full, `blocked` or has no rate. The zone
  calls it every 100 ms for the players whose sprint meter is refilling, and
  keeps Endurance out of its 500 ms `regen/6` (in `blocked`).
  """
  @spec regen_endurance(map(), map(), non_neg_integer(), [non_neg_integer()]) :: [
          {non_neg_integer(), float()}
        ]
  def regen_endurance(vitals, properties, ms, blocked \\ []) do
    @regenerating
    |> Enum.filter(&(elem(&1, 0) == @endurance))
    |> regenerating(vitals, properties, false, ms, blocked)
  end

  defp regenerating(resources, vitals, properties, in_combat?, ms, blocked) do
    for {vital, {in_combat, out_of_combat}} <- resources,
        vital not in blocked,
        {:ok, _v, _stat, max_property} = resource(vital),
        max = Map.get(properties, max_property, 0.0),
        max > 0,
        current = Map.get(vitals, vital, 0.0),
        current < max,
        rate = Map.get(properties, if(in_combat?, do: in_combat, else: out_of_combat), 0.0),
        rate > 0,
        do: {vital, rate * max * ms / Map.get(@regen_period_ms, vital, 1000)}
  end

  # A Medic's Actuators come back one per @actuator_regen_ms out of combat.
  defp actuators(_vitals, _properties, true, _ms, _blocked, _class_id), do: []

  defp actuators(vitals, properties, _in_combat?, ms, blocked, class_id) do
    with true <- @builder not in blocked,
         {:ok, max} <- actuator_max(properties, class_id),
         current = Map.get(vitals, @builder, 0.0),
         true <- current < max do
      [{@builder, min(max - current, ms / @actuator_regen_ms)}]
    else
      _ -> []
    end
  end

  # The slot a class's Actuators are, and their maximum (Resource1's
  # ResourceMax_1), or `:error` for a class without Actuators.
  defp actuator_max(properties, class_id) do
    with {:ok, @builder, _stat, max_property} <- resource(@actuator, class_id),
         max when max > 0 <- Map.get(properties, max_property, 0.0) do
      {:ok, max}
    else
      _ -> :error
    end
  end

  # Builder resources that drain out of combat (designed: the client and
  # NexusForever have no rate; the stance passive's -1200 Kinetic Energy,
  # Spell4Effects 108420, is a stance switch, not a decay): Kinetic Energy
  # Volatility (Engineer) and Psi Points (Esper), both Resource1 (vital 6). Out
  # of combat for @decay_delay_ms, each loses @decay_rate of its maximum per
  # second. The Medic's Actuators are left alone; the Warrior's Kinetic Energy
  # drains in combat too (`Zone.PlayerResources`).
  @decaying_classes [2, 3]
  @decay_delay_ms 3_000
  @decay_rate 0.1

  @doc """
  Out-of-combat decay over `ms`: `[{vital, delta}]` (negative) for a class's
  builder resource once the player has been out of combat for
  #{@decay_delay_ms} ms (`out_of_combat_ms`).
  """
  @spec decay(map(), map(), non_neg_integer() | nil, non_neg_integer(), non_neg_integer()) ::
          [{non_neg_integer(), float()}]
  def decay(vitals, properties, class_id, out_of_combat_ms, ms) do
    with true <- class_id in @decaying_classes and out_of_combat_ms >= @decay_delay_ms,
         {:ok, _v, _stat, max_property} <- resource(@builder),
         max when max > 0 <- Map.get(properties, max_property, 0.0),
         current when current > 0 <- Map.get(vitals, @builder, 0.0) do
      [{@builder, -min(current, @decay_rate * max * ms / 1000)}]
    else
      _ -> []
    end
  end

  @doc "The Stat a canonical resource vital is shown as (for stat updates)."
  @spec stat(non_neg_integer()) :: non_neg_integer() | nil
  def stat(vital) do
    case resource(vital) do
      {:ok, _v, stat, _max} -> stat
      :error -> nil
    end
  end

  @doc """
  `value` as the client receives it in a stat update (ServerEntityStatUpdateFloat
  writes a float32): the nearest float32, as a float.
  """
  @spec as_sent(number()) :: float()
  def as_sent(value) do
    <<sent::float-32>> = <<value::float-32>>
    sent
  end

  @doc "A VitalModifier amount: a uint32 data field read as signed."
  @spec signed(non_neg_integer() | nil) :: integer()
  def signed(nil), do: 0
  def signed(value) when value >= 0x8000_0000, do: value - 0x1_0000_0000
  def signed(value), do: value

  @doc """
  The share of the vital's maximum a VitalModifier row gives (> 0) or takes (< 0), or nil for a
  row that has none to read.

  `dataBits05` is a float: 0.04 is 4%. The tooltips print it as a percentage of the maximum
  ("Restore $(eff=65493.data05pct) of your maximum Focus", Meditate; "Losing
  $(eff=92093.data05pctabs) of your Max Health", To the Pain).

    * A row that also has a fixed amount in `dataBits01` keeps that amount only: no tooltip says
      what `dataBits05` adds to it (78 rows, mostly 1.0 or 60.0).
    * 100.0 fills the vital, read as a share or as a percentage ("System Restoration - Full
      Heal", 34473).
    * Between 1 and 100 the two readings differ (10.0 in "10% Heal", 45398), so nothing is read.
  """
  @spec max_share(map()) :: float() | nil
  def max_share(effect) do
    share = SupportEffects.bits_to_float(Map.get(effect, :dataBits05) || 0)

    cond do
      (Map.get(effect, :dataBits01) || 0) != 0 or share == 0 -> nil
      abs(share) <= 1.0 -> share
      share >= 100.0 -> 1.0
      true -> nil
    end
  end
end
