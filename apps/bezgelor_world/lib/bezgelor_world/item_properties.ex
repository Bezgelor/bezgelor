defmodule BezgelorWorld.ItemProperties do
  @moduledoc """
  The unit properties an item gives when equipped, ported from NexusForever
  `ItemInfo.CalculateProperties` (item power, explicit stat budgets, and the
  implicit assault/support rating, armor, max health or shield values).

  `player/1` sums the equipped items' properties, as NexusForever
  `Player.CalculatePropertyValue` adds item properties to the base value.
  A done imbuement adds its property bonus (`BezgelorWorld.Imbuements.budgets/2`).
  """

  alias BezgelorData.{RandomStats, ScaledItems, Store}
  alias BezgelorDb.ItemNumber

  # Property
  @base_health 7
  @assault_rating 35
  @support_rating 36
  @shield_capacity_max 41
  @armor 42
  @pvp_offensive_rating 48
  @pvp_defensive_rating 49
  @shield_mitigation_max 175
  @shield_regen_pct 176
  @shield_reboot_time 178
  @shield_properties [
    @shield_capacity_max,
    @shield_mitigation_max,
    @shield_regen_pct,
    @shield_reboot_time
  ]

  # ItemStatType
  @stat_standard 1
  @stat_random 2

  # UnitProperty2 flag: item stat budgets apply to properties with it.
  @property_budgeted 0x04
  # SecondaryItemFlags.Unknown0400: shield items.
  @secondary_shield 0x400
  # ItemFlags.PlayerVsPlayer
  @item_pvp 0x8000
  # EquippedItem.Shields
  @slot_shields 15
  # Equipped slots whose items have assault and support rating, besides armor (client 0x14040dff6): weapon
  # attachment, support system, implant and primary weapon. A gadget's slot is not one of them.
  @rated_slots 0x10580

  @family_armor 1
  @family_weapon 2
  @family_26 26
  @family_runes 33

  @doc """
  Summed properties (`%{property_id => value}`) of equipped items: Item2 ids,
  or stored items (`%{item_id, circuit}`; crafted gear's circuit choices and
  the power level of the core it was made with count, and so do a level of
  the copy's own, `BezgelorData.ScaledItems`, and the random stats of an item
  with a number, `BezgelorDb.ItemNumber`).

  `max_power_level` caps every item's power level (a player scaled down to a
  lower level, `BezgelorWorld.LevelScaling`); `{:scale, factor}` multiplies them (a boosted
  player, `BezgelorWorld.LevelScaling.boost_level/2`); nil leaves them as they are.
  """
  @spec sum([non_neg_integer() | map()], pos_integer() | nil) :: %{non_neg_integer() => float()}
  def sum(items, max_power_level \\ nil) do
    items
    |> Enum.map(fn
      %{item_id: id} = item ->
        circuit = Map.get(item, :circuit)
        progress = Map.get(item, :imbuement_progress)
        saved = ScaledItems.saved(item)

        properties(id, circuit, max_power_level, saved, ItemNumber.of(item))
        |> merge(rune_properties(Map.get(item, :runes), max_power_level))
        |> merge(imbuement_properties(id, circuit, progress, max_power_level, saved))

      id ->
        properties(id, nil, max_power_level)
    end)
    |> Enum.reduce(%{}, fn props, acc -> Map.merge(acc, props, fn _k, a, b -> a + b end) end)
  end

  defp merge(a, b), do: Map.merge(a, b, fn _k, x, y -> x + y end)

  # The properties of the runes installed in an item (set bonuses are not modelled).
  defp rune_properties(%{"installed" => installed}, max_power_level) do
    installed
    |> Enum.reject(&(&1 == 0))
    |> Enum.map(&properties(&1, nil, max_power_level))
    |> Enum.reduce(%{}, &merge/2)
  end

  defp rune_properties(_, _max_power_level), do: %{}

  @doc """
  The rune set bonuses of equipped items, as `{offsets, scalars}`
  (`%{property_id => value}`). A set's power is the sum of the itemSetPower
  of its runes installed in the items; each of the set's bonuses whose
  requiredPower that reaches gives its property offset, or multiplies the
  property by its scalar. Bonuses that grant a spell are not applied here.
  """
  @spec set_bonuses([map()]) :: {%{non_neg_integer() => float()}, %{non_neg_integer() => float()}}
  def set_bonuses(items) do
    items
    |> reached_set_bonuses()
    |> Enum.filter(&((Map.get(&1, :unitProperty2Id, 0) || 0) > 0))
    |> Enum.reduce({%{}, %{}}, fn bonus, {offsets, scalars} ->
      property = bonus.unitProperty2Id
      offset = Map.get(bonus, :offset, 0) || 0
      scalar = Map.get(bonus, :scalar, 0) || 0

      cond do
        offset != 0 -> {Map.update(offsets, property, offset / 1, &(&1 + offset)), scalars}
        scalar != 0 -> {offsets, Map.update(scalars, property, scalar / 1, &(&1 * scalar))}
        true -> {offsets, scalars}
      end
    end)
  end

  @doc "The spells (Spell4 ids) the reached rune set bonuses of equipped items grant."
  @spec set_spells([map()]) :: [pos_integer()]
  def set_spells(items) do
    for bonus <- reached_set_bonuses(items),
        spell = Map.get(bonus, :spell4Id, 0) || 0,
        spell > 0,
        uniq: true,
        do: spell
  end

  # Every bonus of every set whose power the installed runes reach.
  defp reached_set_bonuses(items) do
    items
    |> Enum.flat_map(&installed_runes(Map.get(&1, :runes)))
    |> Enum.reduce(%{}, fn rune, powers ->
      case rune_set(rune) do
        {set, power} -> Map.update(powers, set, power, &(&1 + power))
        nil -> powers
      end
    end)
    |> Enum.flat_map(fn {set, power} -> active_set_bonuses(set, power) end)
  end

  defp installed_runes(%{"installed" => installed}) when is_list(installed),
    do: Enum.filter(installed, &(is_integer(&1) and &1 > 0))

  defp installed_runes(_), do: []

  defp rune_set(rune_item_id) do
    with {:ok, %{itemRuneInstanceId: id}} <- Store.get(:item_rune_links, rune_item_id),
         {:ok, instance} <- Store.get(:item_rune_instances, id),
         set when is_integer(set) and set > 0 <- Map.get(instance, :itemSetId, 0) do
      {set, Map.get(instance, :itemSetPower, 0) || 0}
    else
      _ -> nil
    end
  end

  defp active_set_bonuses(set, power) do
    case Store.get(:item_sets, set) do
      {:ok, %{bonuses: ids}} ->
        for id <- ids,
            {:ok, bonus} <- [Store.get(:item_set_bonuses, id)],
            required = Map.get(bonus, :requiredPower, 0) || 0,
            required > 0 and required <= power,
            do: bonus

      _ ->
        []
    end
  end

  @doc """
  Properties (`%{property_id => value}`) an Item2 id gives when equipped.
  `circuit` is a crafted item's stored circuit data
  (`BezgelorWorld.Crafting.Circuit.crafted_data/3`): its sockets give the
  properties the maker chose, scaled by their charge, at the power level of
  the core it was made with, and its Assault/Support split replaces the
  item's own. `max_power_level` caps its power level (see `sum/2`). `saved` is
  the copy's own level (`BezgelorData.ScaledItems.saved/1`), nil without one.
  `number` is the item's number (`BezgelorDb.ItemNumber.of/1`), which its random
  stats follow from; without one its random slots give nothing.
  """
  @spec properties(
          non_neg_integer(),
          map() | nil,
          pos_integer() | nil,
          ScaledItems.saved() | nil,
          non_neg_integer() | nil
        ) :: %{non_neg_integer() => float()}
  def properties(item_id, circuit \\ nil, max_power_level \\ nil, saved \\ nil, number \\ nil) do
    case item_info(item_id, circuit, max_power_level, saved) do
      nil ->
        %{}

      info ->
        # (the stats its maker chose come first, as in the item message)
        random = if circuit == nil, do: RandomStats.roll(item_id, number), else: []
        {properties, budgets} = explicit(Map.put(info, :random, random))
        implicit(info, properties, budgets)
    end
  end

  # What an item's done imbuements add: each property reward is a stat budget, scaled like the
  # item's own (client FUN_14040ce50: item power x valuePerPoint x reward value).
  defp imbuement_properties(item_id, circuit, progress, max_power_level, saved) do
    budgets = BezgelorWorld.Imbuements.budgets(item_id, progress)

    with true <- budgets != %{},
         %{} = info <- item_info(item_id, circuit, max_power_level, saved) do
      property_values(budgets, info)
    else
      _ -> %{}
    end
  end

  # What the stat formulas need to know of an item, or nil for an unknown one.
  defp item_info(item_id, circuit, max_power_level, saved) do
    with {:ok, item} <- Store.get(:items, item_id),
         item = ScaledItems.row(item, saved),
         {:ok, family} <- Store.get(:item_families, item.family_id),
         {:ok, category} <- Store.get(:item_categories, item.category_id),
         {:ok, type} <- Store.get(:item_types, item.type_id) do
      slot =
        case Store.get(:item_slots, Map.get(type, :itemSlotId, 0)) do
          {:ok, s} -> s
          :error -> nil
        end

      circuit = circuit_info(item_id, circuit)

      info = %{
        item: item,
        circuit: circuit,
        scaled?: saved != nil,
        family_id: family.id,
        category: category,
        slot: slot,
        power_level: capped(circuit_level(circuit) || item.power_level || 0, max_power_level),
        secondary_flags:
          Bitwise.bor(
            Bitwise.bor(Map.get(family, :flags, 0), Map.get(category, :flags, 0)),
            Map.get(type, :flags, 0)
          ),
        support: circuit_support(circuit) || support_power(item_id)
      }

      Map.put(info, :item_power, item_power(info))
    else
      _ -> nil
    end
  end

  # -- item power ---------------------------------------------------------------

  defp item_power(info) do
    formula_id =
      cond do
        info.scaled? -> scaled_formula(info.power_level)
        info.family_id == @family_runes and info.power_level < 50 -> 991
        info.family_id == @family_runes and info.power_level < 130 -> 65
        info.family_id == @family_runes -> 253
        info.power_level < 50 -> 1028
        info.power_level < 130 -> 1027
        true -> 1255
      end

    power_curve(formula(formula_id), info.power_level) *
      slot_value(info.slot, :armorModifier, 1.0)
  end

  # Items with a level of their own have their own curves (the client's 0x14041ec10, next to 0x14041e670 for the
  # others): 2387, then 2388 and 2390 from the level each of the two starts at (its dataint0).
  defp scaled_formula(level) do
    cond do
      level < formula(2388).dataint0 -> 2387
      level < formula(2390).dataint0 -> 2388
      true -> 2390
    end
  end

  # e^(f01 x p) x f0 + p^f03 x f02, with p = power level - dataint0
  defp power_curve(f, power_level) do
    p = power_level - f.dataint0
    :math.exp(f.datafloat01 * p) * f.datafloat0 + pow(p, f.datafloat03) * f.datafloat02
  end

  # -- explicit stats (ItemBudget x ItemStat) -------------------------------------

  defp explicit(%{circuit: {circuit_info, data}} = info) do
    budgets = BezgelorWorld.Crafting.Circuit.stat_budgets(circuit_info, data)
    {property_values(budgets, info), budgets}
  end

  defp explicit(info) do
    with {:ok, budget} <- Store.get(:item_budgets, Map.get(info.item, :budget_id, 0)),
         {:ok, stat} <- Store.get(:item_stats, Map.get(info.item, :stat_id, 0)) do
      random = Map.new(info.random, fn {slot, _place, property} -> {slot, property} end)

      # Two slots with the same stat add up, as in the client (0x40db30, 0x40e610).
      budgets =
        [stat.types, stat.data, budget.budgets]
        |> Enum.zip()
        |> Enum.with_index()
        |> Enum.reduce(%{}, fn
          {{@stat_standard, property, amount}, _slot}, acc ->
            Map.update(acc, property, amount / 1, &(&1 + amount))

          {{@stat_random, _group, amount}, slot}, acc when is_map_key(random, slot) ->
            Map.update(acc, random[slot], amount / 1, &(&1 + amount))

          _, acc ->
            acc
        end)

      {property_values(budgets, info), budgets}
    else
      _ -> {%{}, %{}}
    end
  end

  defp property_values(budgets, info) do
    for {property, amount} <- budgets,
        property not in @shield_properties,
        {:ok, entry} <- [Store.get(:unit_properties, property)],
        Bitwise.band(Map.get(entry, :flags, 0), @property_budgeted) != 0,
        into: %{},
        do: {property, amount * info.item_power * (Map.get(entry, :valuePerPoint, 0) / 1)}
  end

  # A crafted item's circuit data with the circuit info of its item (nil without either).
  defp circuit_info(_item_id, nil), do: nil

  defp circuit_info(item_id, data) when is_map(data) do
    case BezgelorWorld.Crafting.Circuit.item(item_id) do
      nil -> nil
      info -> {info, data}
    end
  end

  defp capped(power_level, nil), do: power_level
  defp capped(power_level, {:scale, factor}), do: round(power_level * factor)
  defp capped(power_level, max_power_level), do: min(power_level, max_power_level)

  defp circuit_level({_info, %{"level" => level}}) when is_integer(level) and level > 0, do: level
  defp circuit_level(_), do: nil
  defp circuit_support({info, data}), do: BezgelorWorld.Crafting.Circuit.support(info, data)
  defp circuit_support(_), do: nil

  # -- implicit properties ---------------------------------------------------------

  defp implicit(%{slot: nil}, properties, _budgets), do: properties
  defp implicit(%{power_level: 0}, properties, _budgets), do: properties

  defp implicit(info, properties, budgets) do
    shield_slot? = Bitwise.band(slot_flags(info.slot), Bitwise.bsl(1, @slot_shields)) != 0

    if shield_slot? and Bitwise.band(info.secondary_flags, @secondary_shield) != 0 do
      Map.merge(properties, shield(info, budgets))
    else
      properties
      |> Map.merge(primary(info))
      |> Map.merge(armor(info))
      |> Map.merge(max_health(info))
    end
  end

  # Assault and support rating (and PvP ratings for PvP items), for the items the client gives them to.
  defp primary(info), do: if(rated?(info), do: ratings(info), else: %{})

  # The client's test before any rating (0x14040dfe5, build 16042). The slots are the ItemSlot's and the
  # item's own, as its item loader puts them together (0x140444c72).
  defp rated?(%{family_id: @family_26}), do: false
  defp rated?(%{family_id: @family_armor}), do: true

  defp rated?(info) do
    slots = Bitwise.bor(slot_flags(info.slot), Map.get(info.item, :equipped_slot_flags) || 0)
    Bitwise.band(slots, @rated_slots) != 0
  end

  defp ratings(info) do
    value =
      power_curve(
        formula(if info.family_id == @family_weapon, do: 1288, else: 549),
        info.power_level
      )

    f2 = formula(1265)
    support = info.support

    v14 =
      ((1.0 - abs(support)) * f2.datafloat0 + 1.0) *
        (value * slot_value(info.slot, :armorModifier, 1.0))

    v19 = (support + 1.0) * 0.5

    # Only a PvP item gives up a share of its rating, for its PvP ratings: the client skips the
    # subtraction for the others (the 0x8000 test at 0x14040e14b, build 16042).
    {v22, pvp} =
      if Bitwise.band(Map.get(info.item, :flags, 0), @item_pvp) != 0 do
        v25 = f2.datafloat01 * v14

        {v14 - v25,
         %{
           @pvp_offensive_rating => v25 * f2.datafloat02,
           @pvp_defensive_rating => v25 * f2.datafloat03
         }}
      else
        {v14, %{}}
      end

    Map.merge(pvp, %{@assault_rating => (1.0 - v19) * v22, @support_rating => v19 * v22})
  end

  defp armor(%{family_id: @family_armor} = info) do
    f =
      cond do
        info.power_level < 50 -> formula(547)
        info.power_level < 120 -> formula(1286)
        true -> formula(1287)
      end

    armor =
      (f.datafloat0 * f.datafloat03 + f.datafloat02 * (info.power_level - f.dataint0)) *
        (Map.get(info.category, :armorModifier, 0) * slot_value(info.slot, :armorModifier, 1.0))

    %{@armor => armor}
  end

  defp armor(_info), do: %{}

  defp max_health(%{family_id: @family_armor} = info) do
    f = formula(67)

    health =
      (f.datafloat03 * f.datafloat0 + info.power_level * f.datafloat02) *
        (slot_value(info.slot, :armorModifier, 1.0) *
           slot_value(info.slot, :itemLevelModifier, 1.0))

    %{@base_health => health}
  end

  defp max_health(_info), do: %{}

  defp shield(info, budgets) do
    budget = fn property -> Map.get(budgets, property, 0.5) end
    f548 = formula(548)
    f1260 = formula(1260)
    f1261 = formula(1261)

    capacity =
      (f548.datafloat03 * f548.datafloat0 + info.power_level * f548.datafloat02) *
        ((f1260.datafloat01 - f1260.datafloat0) * budget.(@shield_capacity_max) + f1260.datafloat0)

    %{
      @shield_capacity_max => capacity,
      @shield_mitigation_max =>
        (f1261.datafloat01 - f1261.datafloat0) * budget.(@shield_mitigation_max) +
          f1261.datafloat0,
      @shield_regen_pct =>
        (f1260.datafloat03 - f1260.datafloat02) * budget.(@shield_regen_pct) + f1260.datafloat02,
      @shield_reboot_time =>
        (f1261.dataint0 - f1261.dataint01) * (1.0 - budget.(@shield_reboot_time)) +
          f1261.dataint01 +
          0.0000099999997
    }
  end

  # -- helpers -----------------------------------------------------------------------

  defp support_power(item_id) do
    case Store.get(:item_support_power, item_id) do
      {:ok, %{supportPowerPercentage: s}} -> s / 1
      :error -> 0.0
    end
  end

  defp formula(id) do
    {:ok, f} = Store.get_game_formula(id)
    f
  end

  defp slot_flags(nil), do: 0
  defp slot_flags(slot), do: Map.get(slot, :equippedSlotFlags) || 0

  defp slot_value(nil, _key, default), do: default
  defp slot_value(slot, key, default), do: (Map.get(slot, key) || default) / 1

  # C# MathF.Pow: a negative base with a fractional exponent is NaN; treat as 0.
  defp pow(base, exponent) when base < 0 and exponent != trunc(exponent), do: 0.0
  defp pow(base, exponent) when base == 0 and exponent < 0, do: 0.0
  defp pow(base, exponent), do: :math.pow(base, exponent)
end
