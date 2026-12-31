defmodule BezgelorWorld.Ability.View do
  @moduledoc """
  A character's action sets as the portal shows them: names from the client
  tables and the point and power arithmetic worked out
  (`BezgelorData.Abilities`, `BezgelorData.Amps`). Pure; the input is the
  state `BezgelorDb.ActionSets` describes and the character's level and class.
  """

  alias BezgelorData.{Abilities, Amps, Store}
  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Loadout

  @shortcut_types %{1 => "Item", 2 => "Macro", 3 => "Game command", 4 => "Ability"}

  @doc "The character's progression, ready to render."
  @spec summary(ActionSets.state(), map()) :: map()
  def summary(state, %{level: level, class: class}) do
    sets = for spec <- 0..(Abilities.max_specs() - 1), do: set_view(state, spec, level)
    tier_total = Abilities.tier_points(level) + ActionSets.tier_point_bonus(state)
    amp_total = Abilities.amp_power(level, ActionSets.power_bonus(state))

    %{
      level: level,
      class: class,
      active: state.active,
      stance: state.innate,
      stances: Loadout.stance_count(class),
      tier_points_total: tier_total,
      tier_points_bonus: state.bonus_tier_points,
      amp_power_total: amp_total,
      amp_power_bonus: state.bonus_power,
      unlocked_amps: for(id <- state.unlocked_amps, do: %{id: id, name: amp_name(id)}),
      sets: sets
    }
  end

  defp set_view(state, spec, level) do
    set = Loadout.set(state, spec)

    abilities =
      for {slot, base} <- Enum.sort(set.slots) do
        tier = Map.get(set.tiers, base, 1)
        %{slot: slot, base: base, name: spell_name(base), tier: tier, max_tier: Abilities.max_tier(base)}
      end

    amps =
      for id <- set.amps do
        case Amps.get(id) do
          {:ok, amp} ->
            %{id: id, name: amp_name(id), category: category_name(amp.eldanAugmentationCategoryId), power: amp.powerCost, spell4: amp.spell4IdAugment}

          :error ->
            %{id: id, name: "AMP #{id} (unknown)", category: "?", power: 0, spell4: 0}
        end
      end

    tier_spent = Abilities.spent_tier_points(set.tiers)

    %{
      spec: spec,
      active?: state.active == spec,
      unlocked?: Abilities.spec_unlocked?(spec, level, state.unlocked_specs),
      granted?: spec in state.unlocked_specs,
      abilities: abilities,
      amps: amps,
      tier_spent: tier_spent,
      tier_available: Abilities.tier_points(level) + ActionSets.tier_point_bonus(state) - tier_spent,
      amp_used: Amps.power_used(set.amps),
      amp_available: Abilities.amp_power(level, ActionSets.power_bonus(state)) - Amps.power_used(set.amps),
      shortcuts:
        for {slot, {type, object_id}} <- Enum.sort(set.shortcuts) do
          %{slot: slot, type: Map.get(@shortcut_types, type, "type #{type}"), object_id: object_id}
        end
    }
  end

  @doc "An ability's name (its Spell4Base text), or its id."
  @spec spell_name(non_neg_integer()) :: String.t()
  def spell_name(base) do
    with {:ok, row} <- Store.get_spell4_base(base),
         {:ok, text} when is_binary(text) and text != "" <- BezgelorData.get_text(Map.get(row, :localizedTextIdName, 0)) do
      text
    else
      _ -> "Ability #{base}"
    end
  end

  @doc """
  An AMP's name: its title text, which the English language file leaves empty
  for all but a few test AMPs, so the name of the spell it applies
  (`spell4IdAugment`'s Spell4Base: "Critical Hit I"), else its id.
  """
  @spec amp_name(non_neg_integer()) :: String.t()
  def amp_name(id) do
    with {:ok, amp} <- Amps.get(id) do
      text(amp.localizedTextIdTitle) || augment_name(amp.spell4IdAugment) || "AMP #{id}"
    else
      _ -> "AMP #{id}"
    end
  end

  defp augment_name(0), do: nil

  defp augment_name(spell4_id) do
    with {:ok, %{base_spell_id: base}} <- Store.get(:spells, spell4_id),
         {:ok, row} <- Store.get_spell4_base(base) do
      text(Map.get(row, :localizedTextIdName, 0))
    else
      _ -> nil
    end
  end

  defp text(id) do
    case BezgelorData.get_text(id || 0) do
      {:ok, text} when is_binary(text) and text != "" -> text
      _ -> nil
    end
  end

  @doc "A category's name: Utility, Support, Assault, Hybrid, PvP Offense, PvP Defense."
  @spec category_name(non_neg_integer()) :: String.t()
  def category_name(1), do: "Utility"
  def category_name(2), do: "Support"
  def category_name(3), do: "Assault"
  def category_name(4), do: "Hybrid"
  def category_name(5), do: "PvP Offense"
  def category_name(6), do: "PvP Defense"
  def category_name(other), do: "Category #{other}"
end
