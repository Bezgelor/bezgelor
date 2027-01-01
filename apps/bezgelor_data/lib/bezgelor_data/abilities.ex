defmodule BezgelorData.Abilities do
  @moduledoc """
  The numbers behind the Limited Action Set (LAS) builder: ability tier
  points, tier costs and level requirements, LAS slot unlocks, AMP power and
  the AMP respec price. Pure functions over the client tables; the client does
  the same arithmetic itself (its Lua `AbilityBook` / `ActionSetLib` calls), so
  the server has to agree with it to the point.

  ## Sources

    * **Tier points** - `XpPerLevel.abilityPointsPerLevel` summed up to the
      character's level (1 for every level 10 to 50 and beyond), plus the
      points given by `GiveAbilityPointsToPlayer` effects (Spell4 67478
      "Class - Ability Tier Point Unlock"), which the caller passes as `bonus`.
      The client displays what ServerAbilityPoints says.
    * **Tier cost and level** - `Spell4.abilityPointCost` per tier row (1 per
      tier except the 4th and 8th upgrades, tier indexes 5 and 9, which cost
      5), `Spell4TierRequirements` for the level each tier index needs. A
      tier index is 1 for the base ability, 2 for its first upgrade; the
      builder labels upgrade N "Tier N".
    * **AMP power** - GameFormula 942, read by the client in
      `FUN_1403cdbf0`: from level 10, `7 + (level - 10) * 1.0` plus the bonus
      the server sends (ServerAmpPowerUpdate): the power given by
      `GiveAugmentPowerToPlayer` effects (Spell4 67476 "Class - A.M.P. Power
      Unlock").
    * **AMP respec cost** - GameFormula 1118 and 1190, read in
      `FUN_1403d16c0` (`price/3`).
    * **LAS slot unlocks** - `ActionSlotPrereq`: slots 0 to 7 open at the
      levels 1, 1, 1, 4, 5, 7, 9, 10 (`BezgelorData.Prerequisites.at_level/2`
      reads each slot's prerequisite); 8 (gadget) and 9 (path) need an item or a path, and 10 and 11
      are never open (level 100).
  """

  alias BezgelorData.{Prerequisites, Store}

  @max_specs 4
  @level_cap 50
  # LAS slots: eight abilities, a gadget, a path ability and two unused ones.
  @las_slots 12
  # The action set message carries 48 slots: 12 LAS slots, three 12-slot bars.
  @action_slots 48

  # Build 16042 GameFormula 942 values when the row is unavailable.
  @amp_start_level 10
  @amp_base_power 7
  @amp_per_level 1.0

  @doc "Action sets (specs) a character can have."
  def max_specs, do: @max_specs

  @doc "LAS slots (spell slots) per action set."
  def las_slots, do: @las_slots

  @doc "Slots in an action set message (LAS plus the three item/macro bars)."
  def action_slots, do: @action_slots

  # -- action sets -----------------------------------------------------------------------

  # Designed: the level the second action set opens at (the level the client's
  # level-up notices open Ability Tiering and the AMP system at); the third and
  # fourth open only through UnlockActionBar effects (the "Class - Action Set N
  # Unlock" spells) or the portal.
  @spec_levels %{1 => 10}

  @doc """
  Is action set `spec` open to a character of `level` with `granted` sets
  (`BezgelorDb.ActionSets` `unlocked_specs`)? Set 0 always is.
  """
  @spec spec_unlocked?(non_neg_integer(), non_neg_integer(), [non_neg_integer()]) :: boolean()
  def spec_unlocked?(0, _level, _granted), do: true

  def spec_unlocked?(spec, level, granted) do
    spec in granted or
      case Map.fetch(@spec_levels, spec) do
        {:ok, required} -> level >= required
        :error -> false
      end
  end

  @doc "The level an action set opens at without being granted (nil: only through a grant)."
  @spec spec_level(non_neg_integer()) :: non_neg_integer() | nil
  def spec_level(0), do: 0
  def spec_level(spec), do: Map.get(@spec_levels, spec)

  # -- ability tier points -------------------------------------------------------------

  @doc """
  Ability tier points earned by `level`: XpPerLevel's `abilityPointsPerLevel`
  summed over levels 1 to `level`. 0 below level 10, 6 at level 15.
  """
  @spec tier_points(pos_integer()) :: non_neg_integer()
  def tier_points(level) when is_integer(level) and level >= 1 do
    Enum.reduce(1..level, 0, fn l, acc ->
      case Store.get_xp_per_level(l) do
        {:ok, row} -> acc + Map.get(row, :abilityPointsPerLevel, 0)
        :error -> acc
      end
    end)
  end

  def tier_points(_level), do: 0

  @doc "Ability tier points left: `level`'s plus `bonus`, less what `tiers` (`%{base => tier}`) hold."
  @spec available_tier_points(pos_integer(), non_neg_integer(), %{non_neg_integer() => pos_integer()}) :: integer()
  def available_tier_points(level, bonus, tiers),
    do: tier_points(level) + bonus - spent_tier_points(tiers)

  @doc "Highest tier index an ability has (1 for single-tier abilities)."
  @spec max_tier(non_neg_integer()) :: pos_integer()
  def max_tier(spell4_base_id) do
    case Store.get_ability_tiers(spell4_base_id) do
      {:ok, tiers} -> tiers |> Enum.map(&hd/1) |> Enum.max()
      :error -> 1
    end
  end

  @doc "The ability points tier index `tier` costs on top of the tier below (0 for tier 1)."
  @spec tier_cost(non_neg_integer(), pos_integer()) :: non_neg_integer()
  def tier_cost(_spell4_base_id, tier) when tier <= 1, do: 0

  def tier_cost(spell4_base_id, tier) do
    with {:ok, tiers} <- Store.get_ability_tiers(spell4_base_id),
         [_, _, cost] <- Enum.find(tiers, fn [index, _, _] -> index == tier end) do
      cost
    else
      _ -> 0
    end
  end

  @doc "Ability points holding an ability at `tier` costs: its tier costs from 2 up to `tier`."
  @spec tier_total_cost(non_neg_integer(), pos_integer()) :: non_neg_integer()
  def tier_total_cost(spell4_base_id, tier) when tier > 1 do
    Enum.reduce(2..tier, 0, fn t, acc -> acc + tier_cost(spell4_base_id, t) end)
  end

  def tier_total_cost(_spell4_base_id, _tier), do: 0

  @doc "Points spent by a `%{spell4_base_id => tier}` map."
  @spec spent_tier_points(%{non_neg_integer() => pos_integer()}) :: non_neg_integer()
  def spent_tier_points(tiers) do
    Enum.reduce(tiers, 0, fn {base, tier}, acc -> acc + tier_total_cost(base, tier) end)
  end

  @doc "The Spell4 id of an ability at a tier index (nil when it has no such tier)."
  @spec tier_spell4(non_neg_integer(), pos_integer()) :: non_neg_integer() | nil
  def tier_spell4(spell4_base_id, tier) do
    case Store.get_spell4_for_tier(spell4_base_id, tier) do
      {:ok, spell4} -> spell4.id
      :error -> nil
    end
  end

  @doc """
  The character level tier index `tier` needs (Spell4TierRequirements). Tier
  index 1 (the base ability) has no requirement; unlisted indexes need none.
  """
  @spec tier_level(pos_integer()) :: non_neg_integer()
  def tier_level(tier) when tier <= 1, do: 0
  def tier_level(tier), do: Map.get(Store.spell_tier_levels(), tier, 0)

  @doc "The highest rank at or below the saved `tier` that the character's level allows."
  @spec tier_at_level(pos_integer(), pos_integer()) :: pos_integer()
  def tier_at_level(tier, _level) when tier <= 1, do: 1
  def tier_at_level(tier, level), do: Enum.find(tier..1//-1, &(tier_level(&1) <= level))

  # -- LAS slots ----------------------------------------------------------------------------

  @doc """
  When each LAS slot opens, from ActionSlotPrereq: `%{slot => level | :always | :never}`.
  The level is the first at which the slot's prerequisite is not refused
  (`BezgelorData.Prerequisites.at_level/2`). Slots whose prerequisite needs an item
  or a path (the gadget and path slots) are `:always` here (the gadget and path
  ability systems check their own requirements); one that no level up to the cap
  opens (level 100) is `:never`.
  """
  @spec slot_unlocks() :: %{non_neg_integer() => non_neg_integer() | :always | :never}
  def slot_unlocks do
    Map.new(Store.action_slot_prereqs(), fn row ->
      {row.slotIndex, slot_unlock(row.prerequisiteIdUnlock)}
    end)
  end

  defp slot_unlock(prerequisite_id) do
    case Enum.find(1..@level_cap, &open_at?(prerequisite_id, &1)) do
      nil -> :never
      1 -> if Prerequisites.at_level(prerequisite_id, 1) == :unknown, do: :always, else: 1
      level -> level
    end
  end

  # (`:unknown`: it asks for more than a level, and the level does not refuse it)
  defp open_at?(prerequisite_id, level), do: Prerequisites.at_level(prerequisite_id, level) != false

  @doc "Is LAS `slot` open for a character of `level`?"
  @spec slot_unlocked?(non_neg_integer(), non_neg_integer()) :: boolean()
  def slot_unlocked?(slot, level) do
    case Enum.find(Store.action_slot_prereqs(), &(&1.slotIndex == slot)) do
      nil -> false
      row -> open_at?(row.prerequisiteIdUnlock, level)
    end
  end

  # -- AMP power --------------------------------------------------------------------------------

  @doc """
  Total AMP power at `level` (the client's `FUN_1403cdbf0`): 0 below the
  start level (GameFormula 942 dataint0, 10), then `base + trunc((level -
  start) * perLevel) + bonus` (base is dataint01, 7).
  """
  @spec amp_power(pos_integer(), integer()) :: non_neg_integer()
  def amp_power(level, bonus \\ 0) do
    {start, base, per_level} = amp_formula()

    if level >= start,
      do: trunc(f32(level - start) * per_level) + bonus + base,
      else: 0
  end

  defp amp_formula do
    case Store.get_game_formula(942) do
      {:ok, row} ->
        {Map.get(row, :dataint0, @amp_start_level), Map.get(row, :dataint01, @amp_base_power),
         Map.get(row, :datafloat0, @amp_per_level)}

      :error ->
        {@amp_start_level, @amp_base_power, @amp_per_level}
    end
  end

  # -- AMP respec price ---------------------------------------------------------------------

  # GameFormula 1118 defaults (the client's constants when the row is missing).
  @respec_a 0.117692
  @respec_b -4.6
  @respec_e 4.0
  # GameFormula 1190: the single-AMP price multiplier.
  @respec_single 1.1

  @doc """
  The level factor of an AMP respec price: `max(1, trunc(((level + b) ^ e * a) /
  (level - 5)))` with a, b, e from GameFormula 1118 (0.117692, -4.6, 4.0). 20
  at level 10, 137 at 15, 11,111 at 50. Evaluated in single precision, as the
  client does.
  """
  @spec respec_factor(pos_integer()) :: pos_integer()
  def respec_factor(level) when level > 5 do
    {a, b, e} = respec_formula()
    power = f32(:math.pow(f32(level + b), e))
    max(1, trunc(f32(f32(power * a) / f32(level - 5))))
  end

  def respec_factor(_level), do: 1

  defp respec_formula do
    case Store.get_game_formula(1118) do
      {:ok, row} ->
        {Map.get(row, :datafloat0, @respec_a), Map.get(row, :datafloat01, @respec_b),
         Map.get(row, :datafloat02, @respec_e)}

      :error ->
        {@respec_a, @respec_b, @respec_e}
    end
  end

  @doc """
  The copper a respec costs the client's way (`FUN_1403d16c0`): `:full` and
  `{:section, category}` are the level factor times the AMP power in use in the
  whole spec or that category; `{:single, amp_power}` (one AMP and the ones
  that depend on it, `amp_power` their power summed) is the factor times 1.1
  (GameFormula 1190) times that power. `power` is what the respec removes.
  """
  @spec respec_price(:power | :single, pos_integer(), non_neg_integer()) :: non_neg_integer()
  def respec_price(:power, level, power), do: respec_factor(level) * power

  def respec_price(:single, level, power) do
    trunc(f32(f32(respec_factor(level) * single_multiplier()) * power))
  end

  defp single_multiplier do
    case Store.get_game_formula(1190) do
      {:ok, row} -> Map.get(row, :datafloat0, @respec_single)
      :error -> @respec_single
    end
  end

  # Round to single precision.
  defp f32(x) do
    <<v::float-32>> = <<x * 1.0::float-32>>
    v
  end
end
