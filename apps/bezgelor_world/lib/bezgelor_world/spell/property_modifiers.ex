defmodule BezgelorWorld.Spell.PropertyModifiers do
  @moduledoc """
  UnitPropertyModifier auras applied to a unit's properties, as NexusForever's
  `SpellPropertyModifier` and `UnitEntity.CalculatePropertyValue`:

    * effect dataBits00 is the Property, dataBits01 a priority (higher first),
      dataBits02 a percentage (multiplier), dataBits03 a flat value and
      dataBits04 a per-level flat value (floats as raw bits);
    * a parameter of type 18 (ItemBudget) adds a flat amount of the level
      budget x the property's UnitProperty2 valuePerPoint x the parameter's
      value, as the client works out the amount it shows (0x1404de840: the
      level budget 0x14041f1b0, times valuePerPoint, row offset 0x20, for a
      type 11 effect; 0x140566ad0 case 0x12 multiplies it by the parameter
      value), rounded as the tooltip shows it. Smoked Cubacon's buff 34816
      holds its whole amount there. Applied only to the food buffs
      (`Spell.FoodBuffs`, 32 effects of 16 spells): the rule is confirmed
      from the client code, but the other type 18 modifiers (187 effects)
      are not yet released and stay as they were;
    * tank stance effect 220114 adds a share of the caster's Support Power
      (parameter type 13) to Strikethrough. The stance's periodic proxy
      refreshes the amount when it reapplies the aura. Healing Salve's
      Tier 8 rows 129904 and 129905 add it to Maximum Health the same way,
      fixed when the aura lands;
    * Stim Drone's Boost adds the effect's base value (Assault Power, Support
      Power and level, `DamageCalculator.base_value/3`) to Maximum Health,
      fixed when the aura lands: the amount its tooltip prints, and the one
      the heal beside it restores;
    * a modifier is flat (plus level scaling) when dataBits03 or an item
      budget, Support Power or base value amount is set, else a percentage
      when dataBits02 is; level scaling applies alongside either.

  A modifier whose tooltip names an amount per stack counts once for each stack of its aura
  (`Spell.StackingModifiers`): flat amounts add, percentages compound.

  The class rating conversions (type 145) add a fraction of one effective
  rating to another without reducing the source. Like type 11 modifiers, they
  end with their aura.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{DamageCalculator, FoodBuffs, StackingModifiers}

  # SpellEffectParameterType ItemBudget
  @item_budget 18
  @support_power 13
  # The tank stance's Strikethrough, and Healing Salve Tier 8's Maximum Health (normal, surged).
  @support_power_rows [220_114, 129_904, 129_905]
  # Stim Drone's Boost, Tier 0 to 8.
  @base_value_rows [
    86_849,
    142_959,
    142_961,
    142_963,
    142_965,
    142_967,
    142_969,
    142_971,
    142_973
  ]
  @unit_property_conversion 0x91

  # Percentages that add their change for each stack instead of compounding it (n stacks of x1.015 give
  # x(1 + 0.015 n)): Try and Hurt Me, Forceful Impact, Kinetic Rage, Illusion and Razor Disk, a reading of their
  # tooltips' `pctAdd` made before the retail logs were read (docs/design/designed-values.md).
  @added_multipliers [137_162, 137_224, 137_226, 217_981, 219_304, 221_395]
  # Atomic Rush's third tier (88550): text 769797 prints the amount of its second tier's row and this cap.
  @more_growing_rows [231_841]

  # Siege Morale's six auras write their one outgoing damage penalty to both
  # attack categories and damage types. Keep the category auras but count
  # only the matching damage-type penalty.
  @redundant_morale_category_rows [
    126_428,
    126_429,
    126_430,
    126_438,
    126_439,
    126_440,
    126_448,
    126_449,
    126_450,
    126_462,
    126_463,
    126_464,
    126_472,
    126_473,
    126_474,
    126_482,
    126_483,
    126_484
  ]

  @threat_multiplier 132
  # MoveSpeedMultiplier: stacks of a slow (Freezing Blast 88195, -0.15 up to 10 times) stop a unit, never turn it round.
  @move_speed 100
  @hyper_wave_threat_rows 178_272..178_280

  @doc "The modifier fields an aura needs, from its Spell4Effects row and the caster's current properties."
  @spec from_effect(map()) :: map()
  @spec from_effect(map(), map()) :: map()
  def from_effect(effect, caster \\ %{}) do
    property = property(effect)

    %{
      property: property,
      priority: Map.get(effect, :dataBits01, 0),
      percentage: percentage(effect),
      flat: float(Map.get(effect, :dataBits03, 0)) + parameter_amount(effect, caster),
      per_level: float(Map.get(effect, :dataBits04, 0)),
      budget: budget_scale(effect, property)
    }
    |> then(&if(weightless?(effect), do: Map.put(&1, :zero, true), else: &1))
  end

  # A row that multiplies GravityMultiplier by nothing: Drone Glide 55659 (row 132815), whose drone hangs in the air in a
  # recording. In the rows of other properties a multiplier of 0 is read as none.
  defp weightless?(%{dataBits00: 130, dataBits01: 1} = effect),
    do: Enum.all?([:dataBits02, :dataBits03, :dataBits04], &(Map.get(effect, &1, 0) in [0, nil]))

  defp weightless?(_effect), do: false

  @doc "A supported type 145 rating conversion, or nil for an unverified row."
  @spec conversion_from_effect(map()) :: map() | nil
  def conversion_from_effect(%{
        id: id,
        effectType: @unit_property_conversion,
        dataBits00: 47,
        dataBits01: 60,
        dataBits02: bits
      })
      when id in [157_947, 229_304] do
    # Power Converter (tooltip 533141) and Eradicate (450095).
    case float(bits) do
      fraction when fraction > 0.0 ->
        %{
          property: 60,
          priority: 0,
          percentage: 0.0,
          flat: 0.0,
          per_level: 0.0,
          budget: 0.0,
          conversion: {47, fraction}
        }

      _ ->
        nil
    end
  end

  def conversion_from_effect(_effect), do: nil

  # Hyper Wave's "Threat Generation buff" (70333-70341, one row per tier) names property 135, the Focus cost, and
  # an Engineer has no Focus. Its tooltip says "increase Threat generation by N%" and prints the row's own amount
  # (dataBits03: 1% at tier 1, 9% at tier 9), and every other threat buff names 132.
  defp property(%{id: id}) when id in @hyper_wave_threat_rows, do: @threat_multiplier
  defp property(effect), do: Map.get(effect, :dataBits00, 0)

  defp percentage(%{id: id}) when id in @redundant_morale_category_rows, do: 0.0
  defp percentage(effect), do: float(Map.get(effect, :dataBits02, 0))

  # Build 16042 tooltip 733241 and row 220114 agree on Support Power, not raw rating.
  # Tooltip 508690 prints 129904's parameter as its amount ("Increases Maximum Health by
  # $(eff=129904.input0pct)"), a share of Support Power; 129905 is the same row of the surged cast.
  # Other property auras with parameter 13 do not share this verified interpretation.
  defp parameter_amount(
         %{id: id, parameterType00: @support_power, parameterValue00: scale},
         caster
       )
       when id in @support_power_rows and is_number(scale),
       do: DamageCalculator.support_power(caster) * scale

  # Tooltips 324048 and 511251 to 511258 print the same amount for Stim Drone's heal and for its Boost ("Restore
  # $(eff=86849.input0pct) health", "Increases your Maximum Health by $(eff=86849.input0pct)"), and the two rows have
  # the same parameters. The row's dataBits02 is 1.0, no change.
  defp parameter_amount(%{id: id} = effect, caster) when id in @base_value_rows,
    do: DamageCalculator.base_value(caster, caster, effect)

  defp parameter_amount(_effect, _caster), do: 0.0

  # valuePerPoint x the summed ItemBudget parameter values (0.0 without one).
  # Limited to the food buff spells: the general rule (client 0x1404de840)
  # is confirmed but not yet released for the other type 18 modifiers.
  defp budget_scale(effect, property) do
    food? = FoodBuffs.buff_spell?(Map.get(effect, :spellId, 0))

    values =
      for i <- 0..3,
          food?,
          Map.get(effect, :"parameterType0#{i}") == @item_budget,
          do: (Map.get(effect, :"parameterValue0#{i}") || 0) / 1

    case Enum.sum(values) do
      sum when sum == 0 ->
        0.0

      sum ->
        case Store.get(:unit_properties, property) do
          {:ok, %{valuePerPoint: per_point}} when is_number(per_point) -> per_point * sum
          _ -> 0.0
        end
    end
  end

  @doc """
  `properties` (`%{property => value}`) with the modifiers of `auras` applied
  for a unit at `level`. `default` gives a property's value when absent.
  """
  @spec apply(map(), [map()], pos_integer(), (non_neg_integer() -> number())) :: map()
  def apply(properties, auras, level, default \\ fn _ -> 0.0 end) do
    {conversions, ordinary} =
      auras
      |> Enum.filter(&match?(%{modifier: %{}}, &1))
      |> Enum.map(&stacked/1)
      |> Enum.split_with(&Map.has_key?(&1, :conversion))

    ordinary
    |> Enum.sort_by(& &1.priority, :desc)
    |> Enum.reduce(properties, fn m, props ->
      value = Map.get_lazy(props, m.property, fn -> default.(m.property) end) / 1
      flat = m.flat + budget_amount(Map.get(m, :budget, 0.0), level)

      value =
        cond do
          Map.get(m, :zero, false) -> 0.0
          flat != 0.0 -> value + flat
          m.percentage != 0.0 -> value * m.percentage
          true -> value
        end

      value = if m.per_level != 0.0, do: value + m.per_level * level, else: value
      Map.put(props, m.property, if(m.property == @move_speed, do: max(value, 0.0), else: value))
    end)
    |> then(fn effective ->
      Enum.reduce(conversions, effective, fn %{
                                               property: destination,
                                               conversion: {source, fraction}
                                             },
                                             props ->
        amount = Map.get_lazy(effective, source, fn -> default.(source) end) * fraction
        Map.update(props, destination, default.(destination) + amount, &(&1 + amount))
      end)
    end)
  end

  # The Explorer Trailblazing buff (46279) "can stack up to five times": each stack adds its
  # percentage, so n stacks of x1.3 give x(1 + 0.3 n). Designed (docs/design/designed-values.md):
  # no client or retail source says how its stacks combine. The Cloudblazing buff (70728) reads "Increases
  # run speed by 20% and mount speed by 10% (stacks up to 5 times). Also increases jump height.", and is named
  # "x5 Stackable Jump Buff": its speeds stack and so does its jump height, a row of x1.05 (Skyblazing's, "x1",
  # is x2.0). Its gravity (x0.7, as Skyblazing's) counts once: five would turn it negative (#1314). Buffs whose
  # tooltip names no stacks keep one application
  # of their modifier until `:stack_property_modifiers` is `:all` (1,302 spells have a stack cap
  # above 1 and a property modifier); `:off` turns it off for the buff too.
  @trailblazing 46_279
  @cloudblazing 70_728
  # MoveSpeedMultiplier, MountSpeedMultiplier, JumpHeight
  @cloudblazing_stacked [100, 191, 129]

  defp stacked(%{modifier: m} = aura) do
    n = Map.get(aura, :stacks, 1) || 1
    row = Map.get(aura, :effect_id)

    cond do
      n <= 1 ->
        m

      row in @added_multipliers ->
        grown(m, n, added(m.percentage, n))

      row in @more_growing_rows or StackingModifiers.grows?(row) ->
        grown(m, n, compounded(m.percentage, n))

      stack_scaled?(Map.get(aura, :spell4_id), m.property) ->
        grown(m, n, added(m.percentage, n))

      true ->
        m
    end
  end

  # Each stack multiplies what the ones before it left, as the separate auras of two casters do. Retail logs: Holy
  # Roller's seven stacks of x1.01 take 5915 Support Power to 6342 (x1.01^7; adding would give 6329).
  defp compounded(percentage, n), do: :math.pow(percentage, n)

  defp added(percentage, _n) when percentage == 0.0, do: 0.0
  defp added(percentage, n), do: 1.0 + (percentage - 1.0) * n

  defp grown(m, n, percentage),
    do: %{
      m
      | percentage: percentage,
        flat: m.flat * n,
        per_level: m.per_level * n,
        budget: Map.get(m, :budget, 0.0) * n
    }

  defp stack_scaled?(spell4_id, property) do
    case Application.get_env(:bezgelor_world, :stack_property_modifiers, :trailblazing) do
      :off -> false
      _ when spell4_id == @cloudblazing -> property in @cloudblazing_stacked
      :all -> true
      :trailblazing -> spell4_id == @trailblazing
      _ -> false
    end
  end

  defp budget_amount(scale, _level) when scale == 0, do: 0.0

  defp budget_amount(scale, level) do
    amount = DamageCalculator.level_budget(level) * scale
    if amount >= 0, do: Float.floor(amount + 0.5), else: Float.ceil(amount - 0.5)
  end

  defp float(bits) when is_integer(bits) do
    case <<bits::unsigned-32>> do
      <<f::float-32>> -> f
      _ -> 0.0
    end
  end

  defp float(_), do: 0.0
end
