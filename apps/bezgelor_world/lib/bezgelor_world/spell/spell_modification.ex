defmodule BezgelorWorld.Spell.SpellModification do
  @moduledoc """
  ModifySpell (Spell4Effects effectType 55): a lasting effect that changes numbers of other
  spells, as the client of build 16042 applies it.

  The row selects its spells by `dataBits00` (a Spell4Base: every Spell4 of it) or, when that is 0,
  `dataBits01` (a spell group: every Spell4 whose Spell4GroupList has it) (0x1405da6b0). What it
  changes is in `Spell4Modification` (`BezgelorData.Store.get_spell4_modifications/1`), rows keyed by
  the effect row: a parameter, a priority, a type and four floats `data00` to `data03`.

  The client keeps the rows of every ModifySpell on the player per selected Spell4, ordered by
  parameter, priority and type (a type 2 last in its priority; 0x1403fcb30), and rebuilds each such
  spell from them (0x1403d4210). For a parameter, starting from the table value (`base`), each
  priority in turn adds the deltas of its rows, all computed against the value the priority starts
  from (`cur`); a type 2 row of that priority bounds their sum. A row's delta (0x1403d6d70):

    * type 0: `x = (data00 - 1) x base + data01`. With `data03` set the row only lowers the value
      and not below `data02`: `max(min(x, 0), min(data02 - cur, 0))`; without it it only raises it
      and not above `data02`: `min(max(x, 0), max(data02 - cur, 0))`.
    * type 1: as type 0 with `x = (data00 - 1) x cur`, the bound `data01` and the flag `data02`.
    * type 2: the bound of its priority's sum: at least `data00` with `data01` set, at most without.
    * type 3: `data00`.

  The parameters read here are the cast time (0, ms), the cooldown (3, ms), the amounts of the caster's two vital
  requirements (5 and 6: `casterInnateRequirementValue0` and `Value1`, which 0x1407a18c0 reads where the cast check
  0x1403b1780 and the Lua `GetCasterInnateRequirements`, 0x1405eb7d0, read the amount) and the two innate costs (8 and 9: `innateCost0` and
  `innateCost1`). The tooltips that name a modification (`$(smod=N...)`,
  N the Spell4Modification row) agree: Neutralize's debuff "Suit Power cost increased by
  $(smod=399.mod01rawInt) for each stack" (type 0, +5), the Stalker's Utility AMPs "Suit Power costs
  are reduced by $(smod=419.mod00pctSub)" (type 1, 0.98), the Spellslinger's "Decreases the cooldown
  on your Path action by $(smod=425.mod0pctSub)" (type 0, 0.83 of the base).

  ModifySpellEffect (effectType 56) does the same to effect rows (`Spell4EffectModification`, the same
  fields and an effect type; the delta 0x1403d6f20 is 0x1403d6d70's, the rebuild 0x1403d4910). Its row
  selects (0x1405d8ea1) by `dataBits00` an effect row, or by `dataBits01` an effect group (the groups of
  an effect row's Spell4EffectGroupList), every modification row applying; or, with `dataBits04` set,
  by `dataBits02` a Spell4Base or `dataBits03` a spell group, each effect of their spells taking the
  modification rows of its effect type. The parameters read here are 4, the duration (Void Touch's buff
  "Void Touch duration increased by 4s per stack", the Warrior's Combat Tactics "Increases the duration of
  Overdrive and Juggernaut by $(emod=549.mod01ms)s"), and 6 to 15, `dataBits00` to `09` (0x1407a1c30),
  each read as its effect type's SpellEffectType says (a float, a signed or an unsigned integer).

  A stacked aura counts once per stack ("for each stack"), each stack after the ones before it. Only the rows of `@rows` run, each
  checked against its tooltip, but for Fusion Probe's 231994, which no tooltip names and which rests on the client's
  code; the others stay as they were (`docs/design/designed-values.md`,
  "ModifySpell"). Nano Field's and Barrier's rows keep their own handling (`Spell.Vital`,
  `Spell.Caster`).
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{CooldownModifier, Prerequisite}

  @param_cast_time 0
  @param_cooldown 3
  @param_requirement0 5
  @param_requirement1 6
  @param_cost0 8
  @param_cost1 9
  @params [
    @param_cast_time,
    @param_cooldown,
    @param_requirement0,
    @param_requirement1,
    @param_cost0,
    @param_cost1
  ]

  # The verified rows, by the tooltip that names them. The exception is the last, 231994: no tooltip names its
  # Spell4Modification rows, and it rests on the client's code.
  @rows [
    # Stalker, Neutralize's debuff (58664): "Suit Power cost increased by $(smod=399.mod01rawInt) for each
    # stack", on spell group 460 (Neutralize and the Stalker's Suit Power attacks).
    140_721,
    # Stalker, Utility AMPs 852 to 854 (59386 to 59388): "Suit Power costs are reduced by
    # $(smod=419.mod00pctSub)" (2, 4 and 6%), on spell group 327.
    148_031,
    148_050,
    148_054,
    # Spellslinger, AMP 277 (57796): "Decreases the cooldown on your Path action by
    # $(smod=425.mod0pctSub)" (17%), on spell group 458.
    148_947,
    # Stalker, AMP 865 Unfair Advantage (59400): "Attacks that consume Suit Power when used from Stealth
    # cost $(spell=59400.lasdata00) less Suit Power" (8, not below 1, group 327). Its On Start row 142276
    # (trigger 217, entering stealth) puts on 60985, whose row holds while the Stalker is stealthed (8127).
    148_126,
    # The class tier buffs (Spell.Procs), each named by its icon text: Engineer "$(spell=41341) is now
    # instant" (69557, Bio Shell, group 478, -3000 ms) and "$(spell=41429) is now instant" (70521,
    # Ricochet, group 494, -1250 ms); Esper "$(spell=36821) is now instant" (78231, Pyrokinetic Flame,
    # group 586, -1250 ms); Engineer "Next $(spell=41543) is free." (77119, Mortar Strike, base 25739,
    # -25 Volatility); Esper AMP 57747's Empower, "The Cast Time of Telekinetic Strike and Mind Over Body
    # are reduced by $(spell=57753.lasdata00)s" (57753, group 609, -250 ms).
    174_678,
    179_193,
    205_149,
    200_475,
    208_792,
    # Engineer, Thresher's tier 4 buff (70549, cast by `Spell.DesignedLinks`): "decreases $(spell=52133)'s
    # Volatility cost by $(spell=70549.lasData00pct)" (half, not below 1, on spell group 495: Thresher).
    179_296,
    # Medic, AMP 654 Running on Empty's buff (60674, cast by the AMP's trigger-103 proc): "While at 0
    # Actuators, your Shield Surge, Crisis Wave, and Rejuvenator have no Actuator cost. Shield Surge and
    # Crisis Wave have a 5s cooldown instead." The costs: bases 16757 (146738), 25579 (220579) and 24867
    # (220600). The cooldowns: 16757 (220580) and 25579 (220581), a type 2 bound of at least 5000 ms.
    # Each holds while Actuators are at most 0 (target persistence 38658).
    146_738,
    220_579,
    220_600,
    220_580,
    220_581,
    # Medic, Fusion Probe's marker (88570, 4 s, put on by the launch), by the client's code and not a tooltip: rows 536
    # and 537 set parameters 5 and 6, the amounts its cast check (0x1403b1780) compares, to 0. Spell group 784 (the nine
    # ranks of the ability) then wants 0 Actuators and 0 Focus, not 1 and 40. Text 769840 only says that casting again
    # detonates the probe early. The costs are the launch's (87959).
    231_994
  ]

  # The verified ModifySpellEffect rows, by the tooltip that names them.
  @effect_rows [
    # Spellslinger, Void Touch's buff (43317): "Void Touch duration increased by 4s per stack" (effect
    # 98945, at most 20 s).
    99_029,
    # Warrior AMPs, Combat Tactics (59184 to 59186): "Increases the duration of $(spell=42908) and
    # $(spell=32596) by $(emod=549.mod01ms)s" (0.8, 1.6 and 2.4 s on effect group 13).
    147_641,
    147_654,
    147_656,
    # Warrior AMP 104, Can't Stop, Won't Stop (59210): "Reduces Kinetic Energy decay and Kinetic Drain
    # effects by 20%" (the drains of effect group 23: 0.8 of dataBits01 and 02). And Smackdown's tier 8
    # (69571), "Reduce Kinetic Energy drain effects by 20%", the same row on the same group.
    228_531,
    174_723,
    # Engineer AMPs: Hardened Armor (57238 to 57240), "Increases Mitigation Percentage while in Mode:
    # Provoke by $(smod=555.mod1pct)" (+0.02 to effect 174533's value); Provocation Boost (57140 to
    # 57142), Mode: Provoke's threat (+0.02 to effect 93269's); Empowered Eradication (57118 to 57121),
    # "Increases Mode: Eradicate's Assault Power gain by $(smod=558.mod1pct)" (+0.01 to effect 104980's).
    136_481,
    159_911,
    159_913,
    158_887,
    158_910,
    158_912,
    160_024,
    160_051,
    160_053,
    # Engineer, Electro-Drill's Empower (87978): "Increases $(spell=87970) by $(smod=666.mod01pct) per
    # stack" (+0.1 to the damage rows of spell group 765). At Electro-Drill's tier 5 (87986) "$(spell=87978)
    # now affects $(spell=41477) and $(spell=41341)": the same on groups 769 (Quick Burst) and 782 (Bio
    # Shell's blast), held by 44288 (Electro-Drill's rank).
    230_321,
    231_205,
    231_755,
    # Warrior, Atomic Slash's tiers (88549, 88550): "the damage your $(spell=36227) deals is increased
    # by $(smod=673.mod01pct) per stack" (+0.15 to the damage rows of spell group 666).
    231_845,
    231_842,
    # Esper, Mind Burst's tier 8 (87516): "Empower: Increases $(spell=44641) damage by
    # $(spell=87516.lasdata00pct)" (+1.0 to the damage rows of spell group 752).
    228_936,
    # Engineer, Shock Pulse's tier 8 (70449): "Each beam that hits increases absorption effects you apply by
    # $(spell=42585.lasData02pct) for $(eff=178836.durationMS)s" (+0.1 to dataBits00 of the Absorption rows
    # of spell group 750; `absorb_multiplier/1`).
    178_836
  ]

  @doc "The ModifySpell rows that run here."
  @spec rows() :: [non_neg_integer()]
  def rows, do: @rows ++ @effect_rows

  @doc "Does a ModifySpell row run here?"
  @spec row?(map() | non_neg_integer()) :: boolean()
  def row?(%{id: id}), do: row?(id)
  def row?(id), do: id in @rows or id in @effect_rows

  @doc "The ModifySpell rows of a unit's auras, `{row id, stacks}`, in the order they landed."
  @spec auras([map()]) :: [{non_neg_integer(), pos_integer()}]
  def auras(auras) do
    for %{spell_mod: row} = aura <- Enum.sort_by(auras, &Map.get(&1, :effect_unique_id, 0)),
        do: {row, max(Map.get(aura, :stacks, 1) || 1, 1)}
  end

  @doc """
  A Spell4 as the unit's ModifySpell auras make it: its `cast_time`, its `cooldown` and the amounts of its
  `caster_innate_requirements` (its innate costs follow in `Spell.Vital.costs/2`, through `cost/4`).
  """
  @spec apply(map(), map()) :: map()
  def apply(spell4, unit) do
    case for_spell(Map.get(spell4, :id), unit) do
      [] ->
        spell4

      rows ->
        spell4
        |> put_value(:cast_time, value(rows, @param_cast_time, Map.get(spell4, :cast_time) || 0))
        |> put_value(:cooldown, value(rows, @param_cooldown, Map.get(spell4, :cooldown) || 0))
        |> put_requirements(rows)
    end
  end

  # `[vital, amount, eval]`, in the client's two slots.
  defp put_requirements(%{caster_innate_requirements: [_ | _] = requirements} = spell4, rows) do
    changed =
      requirements
      |> Enum.zip([@param_requirement0, @param_requirement1])
      |> Enum.map(fn {[vital, amount, eval], param} ->
        [vital, value(rows, param, amount), eval]
      end)

    %{spell4 | caster_innate_requirements: changed}
  end

  defp put_requirements(spell4, _rows), do: spell4

  @doc "The innate cost in `slot` (0 or 1) of a Spell4 after the unit's ModifySpell auras."
  @spec cost(non_neg_integer(), 0 | 1, number(), map()) :: number()
  def cost(spell4_id, slot, amount, unit) do
    case for_spell(spell4_id, unit) do
      [] -> amount
      rows -> value(rows, if(slot == 0, do: @param_cost0, else: @param_cost1), amount)
    end
  end

  @doc """
  An effect row as the unit's ModifySpellEffect auras make it: its `durationTime` and `dataBits00` to
  `dataBits09`.
  """
  @spec effect(map(), map()) :: map()
  def effect(row, %{spell_mods: [_ | _] = mods} = unit) do
    case for_effect(row, mods, unit) do
      [] -> row
      modifications -> modify_effect(row, modifications)
    end
  end

  def effect(row, _unit), do: row

  @doc """
  What `effect/2` made of an Absorption row's dataBits00 (a float), as a multiple of the table's own: 1.0
  for a row it left alone. The client's effect value reads no dataBits for Absorption
  (`DamageCalculator.base_value/3`), so the column counts only by how much a modification changes it.
  """
  @spec absorb_multiplier(map()) :: float()
  def absorb_multiplier(row) do
    bits = Map.get(row, :dataBits00, 0) || 0

    with {:ok, table} <- Store.get(:spell4_effects, Map.get(row, :id, 0)),
         table_bits when table_bits != bits <- Map.get(table, :dataBits00, 0) || 0,
         base when base > 0 <- decode(table_bits, 0) do
      decode(bits, 0) / base
    else
      _ -> 1.0
    end
  end

  defp for_effect(row, mods, unit) do
    for {mod_id, stacks} <- mods,
        mod_id in @effect_rows,
        {:ok, mod} <- [Store.get(:spell4_effects, mod_id)],
        {:ok, type_filter} <- [selects_effect(mod, row)],
        persists?(mod, unit),
        modification <- Store.get_spell4_effect_modifications(mod_id),
        type_filter == :any or Map.get(modification, :effectTypeEnum) == type_filter,
        stack <- 1..stacks,
        do: per_stack(modification, stack)
  end

  # 0x1405d8ea1: an effect row, an effect group (every modification row), or a Spell4Base or spell
  # group with dataBits04 set (the modification rows of the effect's type).
  defp selects_effect(mod, row) do
    spell4_id = Map.get(row, :spellId, 0)

    cond do
      (Map.get(mod, :dataBits00, 0) || 0) != 0 ->
        if mod.dataBits00 == Map.get(row, :id), do: {:ok, :any}, else: :error

      (Map.get(mod, :dataBits01, 0) || 0) != 0 ->
        groups = Store.get_spell4_effect_groups(Map.get(row, :spell4EffectGroupListId, 0) || 0)
        if mod.dataBits01 in groups, do: {:ok, :any}, else: :error

      (Map.get(mod, :dataBits04, 0) || 0) == 0 ->
        :error

      (Map.get(mod, :dataBits02, 0) || 0) != 0 ->
        if CooldownModifier.matches?(0, mod.dataBits02, spell4_id),
          do: {:ok, Map.get(row, :effectType)},
          else: :error

      (Map.get(mod, :dataBits03, 0) || 0) != 0 ->
        if CooldownModifier.matches?(2, mod.dataBits03, spell4_id),
          do: {:ok, Map.get(row, :effectType)},
          else: :error

      true ->
        :error
    end
  end

  @param_duration 4

  defp modify_effect(row, modifications) do
    types = Store.get_spell_effect_data_types(Map.get(row, :effectType, 0))

    row =
      if Enum.any?(modifications, &(&1.modificationParameterEnum == @param_duration)),
        do:
          Map.put(
            row,
            :durationTime,
            max(
              trunc_value(modifications, @param_duration, Map.get(row, :durationTime, 0) || 0),
              0
            )
          ),
        else: row

    Enum.reduce(0..9, row, fn i, row ->
      param = 6 + i

      if Enum.any?(modifications, &(&1.modificationParameterEnum == param)) do
        key = :"dataBits0#{i}"
        type = Enum.at(types, i)
        base = decode(Map.get(row, key, 0) || 0, type)
        Map.put(row, key, encode(float_value(modifications, param, base), type))
      else
        row
      end
    end)
  end

  # SpellEffectType dataType: 0 and 3 a float, 1 a signed integer, 2 an unsigned one (0x1407a1c30).
  defp decode(bits, type) when type in [0, 3] do
    <<f::float-little-32>> = <<bits::unsigned-little-32>>
    f
  end

  defp decode(bits, 1) do
    <<i::signed-little-32>> = <<bits::unsigned-little-32>>
    i * 1.0
  end

  defp decode(bits, _type), do: bits * 1.0

  defp encode(value, type) when type in [0, 3] do
    <<bits::unsigned-little-32>> = <<value::float-little-32>>
    bits
  end

  defp encode(value, 1) do
    <<bits::unsigned-little-32>> = <<trunc(value)::signed-little-32>>
    bits
  end

  defp encode(value, _type), do: max(trunc(value), 0)

  defp put_value(spell4, key, value) do
    if Map.has_key?(spell4, key) or value != 0, do: Map.put(spell4, key, value), else: spell4
  end

  # The Spell4Modification rows of the unit's ModifySpell auras that select this Spell4 and still
  # hold (the row's prerequisiteIdCasterPersistence), each once per stack.
  defp for_spell(spell4_id, %{spell_mods: [_ | _] = mods} = unit) when is_integer(spell4_id) do
    for {row_id, stacks} <- mods,
        row_id in @rows,
        {:ok, row} <- [Store.get(:spell4_effects, row_id)],
        selects?(row, spell4_id),
        persists?(row, unit),
        modification <- Store.get_spell4_modifications(row_id),
        Map.get(modification, :modificationParameterEnum) in @params,
        stack <- 1..stacks,
        do: per_stack(modification, stack)
  end

  defp for_spell(_spell4_id, _unit), do: []

  # The row's persistence prerequisites: its aura is on its own caster, so the caster's and the
  # target's are both the unit's.
  defp persists?(row, unit) do
    Prerequisite.met?(Map.get(row, :prerequisiteIdCasterPersistence, 0) || 0, unit) and
      Prerequisite.met?(Map.get(row, :prerequisiteIdTargetPersistence, 0) || 0, unit)
  end

  # Each further stack folds after the ones before it, as a priority of its own, so a row's bound holds
  # for the stacks together (designed: how the client counts a stacked aura is not established).
  defp per_stack(modification, stack),
    do: Map.update(modification, :priority, {0, stack}, &{&1 || 0, stack})

  defp selects?(row, spell4_id) do
    case Map.get(row, :dataBits00, 0) || 0 do
      0 -> CooldownModifier.matches?(2, Map.get(row, :dataBits01, 0) || 0, spell4_id)
      base -> CooldownModifier.matches?(0, base, spell4_id)
    end
  end

  @doc """
  The value of a parameter after the modifications (`rows`, Spell4Modification maps), from `base`
  (0x1403d4210, 0x1403d6d70), rounded to a whole number.
  """
  @spec value([map()], non_neg_integer(), number()) :: integer()
  def value(rows, param, base), do: rows |> float_value(param, base) |> round()

  defp trunc_value(rows, param, base), do: rows |> float_value(param, base) |> trunc()

  defp float_value(rows, param, base) do
    rows
    |> Enum.filter(&(Map.get(&1, :modificationParameterEnum) == param))
    |> Enum.group_by(&priority/1)
    |> Enum.sort_by(fn {priority, _} -> priority end)
    |> Enum.reduce(base * 1.0, fn {_priority, level}, cur ->
      {bounds, others} = Enum.split_with(level, &(Map.get(&1, :modificationTypeEnum) == 2))
      sum = others |> Enum.map(&delta(&1, base * 1.0, cur)) |> Enum.sum()

      sum =
        case bounds do
          [bound | _] -> bound_sum(bound, sum)
          [] -> sum
        end

      cur + sum
    end)
  end

  defp priority(row) do
    case Map.get(row, :priority, 0) do
      {_priority, _stack} = key -> key
      priority -> {priority || 0, 1}
    end
  end

  defp delta(%{modificationTypeEnum: 0} = row, base, cur) do
    x = (f(row, :data00) - 1.0) * base + f(row, :data01)
    limit(x, f(row, :data02) - cur, flag?(row, :data03))
  end

  defp delta(%{modificationTypeEnum: 1} = row, _base, cur) do
    x = (f(row, :data00) - 1.0) * cur
    limit(x, f(row, :data01) - cur, flag?(row, :data02))
  end

  defp delta(%{modificationTypeEnum: 3} = row, _base, _cur), do: f(row, :data00)
  defp delta(_row, _base, _cur), do: 0.0

  # Lowering (`down?`): no rise, and not below the bound; raising: no fall, and not above it.
  defp limit(x, to_bound, true), do: max(min(x, 0.0), min(to_bound, 0.0))
  defp limit(x, to_bound, false), do: min(max(x, 0.0), max(to_bound, 0.0))

  defp bound_sum(row, sum) do
    if flag?(row, :data01), do: max(f(row, :data00), sum), else: min(f(row, :data00), sum)
  end

  defp f(row, key), do: (Map.get(row, key) || 0) * 1.0

  # The client reads these flags as integers (cvttss2si): a value under 1 is unset.
  defp flag?(row, key), do: trunc(f(row, key)) != 0
end
